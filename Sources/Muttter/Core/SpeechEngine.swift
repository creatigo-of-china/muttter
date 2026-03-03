import Foundation
import AVFoundation
import CoreAudio
import WhisperKit

// WhisperKit AudioStreamTranscriber — 真流式识别，对标 F5 实时性
// 架构：流式边录边转 → 停止后最终精修转录
// 模型：large-v3-turbo（1.5GB，~0.5-1s 推理，比 large-v3 快 6x）
// 语言：zh 固定，Whisper zh 模式原生支持中英混合 code-switching
class SpeechEngine: NSObject {

    var onFinalResult: ((String) -> Void)?
    var onPartialResult: ((String) -> Void)?
    var onError: ((Error) -> Void)?
    var onAudioLevel: ((Float) -> Void)?
    var onModelReady: (() -> Void)?
    var onLoadingStatus: ((String?) -> Void)?

    private(set) var isRecording = false
    private(set) var isModelReady = false
    // Guards against starting a new recording while stopStreamTranscription() is still
    // running asynchronously (tap not yet removed → installTapOnBus crash)
    private var isFinalizingRecording = false

    private var whisperKit: WhisperKit?
    private var streamTranscriber: AudioStreamTranscriber?
    private var recordingTask: Task<Void, Never>?
    private var lastPartialText: String = ""

    // VAD: 静音自动停止（从 UserDefaults 读取，Settings 滑块可调，默认 3.0s）
    private var silenceTimer: Timer?
    private var hardTimeoutTimer: Timer?  // 绝对上限，防止无限录音
    private var silenceThreshold: TimeInterval {
        let v = UserDefaults.standard.double(forKey: "silence_threshold")
        return v > 0 ? v : 3.0
    }

    override init() {
        super.init()
    }

    // MARK: - Model Loading

    func loadModel() {
        Task {
            do {
                DispatchQueue.main.async { self.onLoadingStatus?("正在加载模型...") }

                // 直接用本地 modelFolder 路径，download: false — 完全跳过网络验证
                // 模型确认位于 ~/Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo
                let modelFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                    .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo")
                    .path

                NSLog("[SpeechEngine] loadModel start, modelFolder=\(modelFolder)")

                let config = WhisperKitConfig(
                    modelFolder: modelFolder,
                    verbose: false,
                    logLevel: .none,
                    prewarm: true,
                    load: true,
                    download: false
                )
                NSLog("[SpeechEngine] WhisperKit init starting...")
                let pipe = try await WhisperKit(config)
                whisperKit = pipe
                NSLog("[SpeechEngine] WhisperKit init done, tokenizer=\(pipe.tokenizer != nil)")

                DispatchQueue.main.async {
                    self.isModelReady = true
                    self.onLoadingStatus?(nil)
                    self.onModelReady?()
                    mlog("[SpeechEngine] isModelReady = true")
                }
            } catch {
                NSLog("[SpeechEngine] loadModel ERROR: \(error)")
                DispatchQueue.main.async {
                    self.onLoadingStatus?("模型加载失败: \(error.localizedDescription)")
                    self.onError?(error)
                }
            }
        }
    }

    private func isModelCached() -> Bool {
        // WhisperKit 0.15+ downloads to ~/Documents/huggingface/
        let docsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml")
        if let path = docsPath, FileManager.default.fileExists(atPath: path.path) {
            return true
        }
        // Legacy path (older WhisperKit versions)
        let cachePath = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("huggingface/hub/models--argmaxinc--whisperkit-coreml")
        return cachePath.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    // MARK: - Recording

    func startRecording(deviceID: AudioDeviceID? = nil) {
        mlog("[SpeechEngine] startRecording called, isModelReady=\(isModelReady), isRecording=\(isRecording)")
        guard isModelReady else {
            NSLog("[SpeechEngine] BLOCKED: model not ready")
            DispatchQueue.main.async { self.onError?(SpeechError.modelNotReady) }
            return
        }
        guard !isRecording, !isFinalizingRecording else {
            mlog("[SpeechEngine] startRecording BLOCKED: isRecording=\(isRecording) isFinalizingRecording=\(isFinalizingRecording)")
            return
        }
        guard let wk = whisperKit, let tokenizer = wk.tokenizer else {
            NSLog("[SpeechEngine] BLOCKED: whisperKit or tokenizer nil")
            DispatchQueue.main.async { self.onError?(SpeechError.modelNotReady) }
            return
        }

        isRecording = true
        lastPartialText = ""

        // 构建解码选项
        var options = DecodingOptions()
        options.task = .transcribe
        options.language = "zh"          // 固定中文，支持中英混合 code-switching
        options.temperature = 0.0
        options.skipSpecialTokens = true
        options.usePrefillPrompt = true
        // promptTokens 引导 Whisper 输出带标点的中文技术内容
        options.promptTokens = tokenizer.encode(
            text: "以下是中英文混合的技术讨论，包含代码和编程术语。"
        )

        // 创建 AudioStreamTranscriber（WhisperKit 真流式 API）
        let transcriber = AudioStreamTranscriber(
            audioEncoder: wk.audioEncoder,
            featureExtractor: wk.featureExtractor,
            segmentSeeker: wk.segmentSeeker,
            textDecoder: wk.textDecoder,
            tokenizer: tokenizer,
            audioProcessor: wk.audioProcessor,
            decodingOptions: options,
            silenceThreshold: 0.3,
            useVAD: true,
            stateChangeCallback: { [weak self] oldState, newState in
                guard let self else { return }

                // 拼接已确认 + 待确认片段为当前部分结果
                let confirmed = newState.confirmedSegments.map { $0.text }.joined()
                let unconfirmed = newState.unconfirmedSegments.map { $0.text }.joined()
                let partial = (confirmed + unconfirmed).trimmingCharacters(in: .whitespacesAndNewlines)

                // 从 bufferEnergy 提取音频电平（用于波形动画）
                let energySlice = newState.bufferEnergy.suffix(4)
                let avgEnergy = energySlice.isEmpty ? Float(0) :
                    energySlice.reduce(0, +) / Float(energySlice.count)

                DispatchQueue.main.async {
                    self.onAudioLevel?(min(avgEnergy * 12, 1.0))

                    let hasNewText = !partial.isEmpty && partial != self.lastPartialText
                    if hasNewText {
                        self.lastPartialText = partial
                        self.onPartialResult?(partial)
                    }

                    // Reset silence timer only on actual speech activity:
                    // new text arrived (definitive speech) OR energy clearly above ambient noise floor.
                    // Unconditional reset was wrong — callbacks fire during ambient noise too,
                    // causing the timer to never expire.
                    if hasNewText || avgEnergy > 0.03 {
                        self.resetSilenceTimer()
                    }
                }
            }
        )

        streamTranscriber = transcriber

        // 如果 AudioRouter 选定了外部设备，将其设为系统默认输入，
        // 确保 WhisperKit 内部 AVAudioEngine 录制该设备而非内置麦克风。
        if let deviceID = deviceID {
            setDefaultInputDevice(deviceID)
        }

        // 在后台任务中启动流式转录
        mlog("[SpeechEngine] starting AudioStreamTranscriber...")
        recordingTask = Task {
            do {
                try await transcriber.startStreamTranscription()
                mlog("[SpeechEngine] startStreamTranscription ended normally")
            } catch {
                mlog("[SpeechEngine] startStreamTranscription ERROR: \(error)")
                DispatchQueue.main.async { self.onError?(error) }
            }
        }

        // 立即启动 3s 静音检测（按下即开始倒计时，说话会持续重置）
        // + 120s 绝对上限（支持 1 分钟以上长句）
        DispatchQueue.main.async {
            self.resetSilenceTimer()
            self.hardTimeoutTimer = Timer.scheduledTimer(
                withTimeInterval: 300.0, repeats: false  // 5 min hard cap
            ) { [weak self] _ in
                self?.stopAndFinalize()
            }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        stopAndFinalize()
    }

    // MARK: - Stop & Final Transcription

    private func stopAndFinalize() {
        guard isRecording else { return }
        isRecording = false
        isFinalizingRecording = true  // block new recordings until tap is removed

        silenceTimer?.invalidate()
        silenceTimer = nil
        hardTimeoutTimer?.invalidate()
        hardTimeoutTimer = nil

        guard let wk = whisperKit, let transcriber = streamTranscriber else {
            isFinalizingRecording = false
            return
        }
        streamTranscriber = nil
        let capturedTask = recordingTask
        recordingTask = nil

        Task {
            // Capture streaming result before stopping.
            // lastPartialText = confirmedSegments + unconfirmedSegments (grows over full recording).
            // audioSamples may be trimmed for long recordings (only tail survives).
            let streamingResult = self.lastPartialText

            // 停止流式录音（audioProcessor.stopRecording 内部调用），tap 在此之后移除
            await transcriber.stopStreamTranscription()
            capturedTask?.cancel()

            // tap 已移除，现在可以安全地允许新录音
            DispatchQueue.main.async { self.isFinalizingRecording = false }

            let samples = Array(wk.audioProcessor.audioSamples)
            let minSamples = Int(Float(WhisperKit.sampleRate) * 0.5)
            mlog("[SpeechEngine] stopAndFinalize: samples=\(samples.count) streaming='\(streamingResult.prefix(60))'")

            // Also transcribe available audio buffer (captures last unprocessed chunk / full
            // audio for short recordings)
            var tailText = ""
            if samples.count > minSamples {
                var finalOptions = DecodingOptions()
                finalOptions.task = .transcribe
                finalOptions.language = "zh"
                finalOptions.temperature = 0.0
                finalOptions.skipSpecialTokens = true
                finalOptions.usePrefillPrompt = true
                finalOptions.chunkingStrategy = .vad  // process all chunks, not just last 30s
                if let tok = wk.tokenizer {
                    finalOptions.promptTokens = tok.encode(
                        text: "以下是中英文混合的技术讨论，包含代码和编程术语。"
                    )
                }
                if let results = try? await wk.transcribe(audioArray: samples, decodeOptions: finalOptions),
                   !results.isEmpty {
                    let t = results.compactMap { $0.text }.joined()
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    mlog("[SpeechEngine] tailText: '\(t.prefix(60))'")
                    if !self.isHallucination(t) { tailText = t }
                }
            }

            // Pick whichever has more content:
            //   tailText longer     → audioSamples has full audio (short/medium recording) ✓
            //   streamingResult longer → buffer was trimmed, streaming covers full duration ✓
            let finalText: String
            if tailText.isEmpty && streamingResult.isEmpty {
                finalText = ""
            } else if tailText.count >= streamingResult.count {
                mlog("[SpeechEngine] using tailText (\(tailText.count) chars >= streaming \(streamingResult.count))")
                finalText = tailText
            } else {
                mlog("[SpeechEngine] using streamingResult (\(streamingResult.count) chars > tail \(tailText.count))")
                finalText = streamingResult
            }

            if !finalText.isEmpty && !self.isHallucination(finalText) {
                DispatchQueue.main.async { self.onFinalResult?(finalText) }
            } else {
                DispatchQueue.main.async { self.onFinalResult?("") }
            }
        }
    }

    // MARK: - Hallucination Filter

    // Whisper often hallucinates subtitle/caption text on short or silent audio.
    // These are common patterns that should be discarded.
    private func isHallucination(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }

        // Known Whisper hallucination substrings for Chinese/silent audio
        let patterns = [
            "中文字幕", "字幕翻译", "翻译字幕", "制作字幕",
            "谢谢观看", "请订阅", "感谢观看", "敬请期待",
            "Subtitles by", "Translated by", "Subtitle", "www.",
            "请不吝", "打赏支持", "敬请关注", "明镜与点点",  // 自媒体 CTA
            "字幕志愿者", "翻译志愿者", "听译志愿者",         // 字幕制作人员
            "以下是中英文混合",                               // promptTokens 回声
        ]
        for p in patterns {
            if t.localizedCaseInsensitiveContains(p) { return true }
        }

        // Repeated identical comma-separated tokens (e.g. "Xia, Xia, Xia,")
        let tokens = t.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if tokens.count >= 3 {
            let unique = Set(tokens)
            if unique.count == 1 { return true }
        }

        // Inline CJK word repetition (e.g. "丰富丰富丰富", "国际国际国际")
        // Any 2-4 CJK character sequence repeated 3+ times consecutively
        if let regex = try? NSRegularExpression(pattern: "([\\u4E00-\\u9FFF]{2,4})\\1{2,}"),
           regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil {
            return true
        }

        // All-punctuation / no real letters
        let hasLetter = t.unicodeScalars.contains { CharacterSet.letters.contains($0) }
        if !hasLetter { return true }

        return false
    }

    // MARK: - Device Helpers

    // WhisperKit 0.15 AudioStreamTranscriber.startStreamTranscription() 内部固定用
    // audioProcessor.startRecordingLive(inputDeviceID: nil)，无法从外部传设备 ID。
    // 唯一可靠的方式是在 AVAudioEngine 创建前，通过 CoreAudio 把目标设备设为系统默认输入。
    private func setDefaultInputDevice(_ deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID = deviceID
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &devID
        )
        mlog("[SpeechEngine] setDefaultInputDevice: \(deviceID), status=\(status)")
    }

    // MARK: - VAD Helpers

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            self?.stopAndFinalize()
        }
    }
}

enum SpeechError: LocalizedError {
    case modelNotReady
    case audioSetupFailed

    var errorDescription: String? {
        switch self {
        case .modelNotReady: return "Whisper 模型尚未加载，请稍候..."
        case .audioSetupFailed: return "音频设备初始化失败"
        }
    }
}
