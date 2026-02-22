import Speech
import AVFoundation

// SFSpeechRecognizer — 实时流式中英混合识别
// 无需 Whisper 模型，内置于 macOS，延迟 <300ms
class SpeechEngine: NSObject {

    var onPartialResult: ((String) -> Void)?
    var onFinalResult: ((String) -> Void)?
    var onError: ((Error) -> Void)?
    var onAudioLevel: ((Float) -> Void)?

    private(set) var isRecording = false

    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var audioEngine = AVAudioEngine()

    // VAD：静音 1.5s 自动停止
    private var silenceTimer: Timer?
    private let silenceThreshold: TimeInterval = 1.5

    // 编程术语上下文提示
    private let contextualStrings = [
        "useState", "useEffect", "useCallback", "useMemo", "useRef",
        "React", "TypeScript", "JavaScript", "Next.js", "Tailwind",
        "CSS", "API", "REST", "GraphQL", "async", "await", "Promise",
        "component", "props", "hook", "context", "Redux",
        "Node.js", "npm", "yarn", "Docker", "Git", "GitHub",
        "Claude", "Claude Code", "Anthropic", "GPT",
        "Vercel", "AWS", "Supabase", "Prisma", "PostgreSQL",
        "interface", "type", "generic", "enum", "class",
        "重构", "组件", "函数", "变量", "接口", "部署", "测试"
    ]

    override init() {
        super.init()
        setupRecognizer()
    }

    private func setupRecognizer() {
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        if recognizer == nil || !(recognizer?.isAvailable ?? false) {
            recognizer = SFSpeechRecognizer()
        }
        recognizer?.delegate = self
    }

    func startRecording(deviceID: AudioDeviceID? = nil) {
        guard let recognizer, recognizer.isAvailable else {
            DispatchQueue.main.async { self.onError?(SpeechError.recognizerUnavailable) }
            return
        }

        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            DispatchQueue.main.async { self.onError?(SpeechError.notAuthorized) }
            return
        }

        isRecording = true

        if let deviceID { setPreferredInputDevice(deviceID) }

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let request = recognitionRequest else { return }

        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }

            if let error {
                let nsError = error as NSError
                // 301 = 正常取消，忽略
                if nsError.domain != "kAFAssistantErrorDomain" || nsError.code != 301 {
                    DispatchQueue.main.async { self.onError?(error) }
                }
                return
            }

            guard let result else { return }

            let text = result.bestTranscription.formattedString

            if result.isFinal {
                self.stopSilenceTimer()
                DispatchQueue.main.async { self.onFinalResult?(text) }
            } else {
                DispatchQueue.main.async {
                    self.onPartialResult?(text)
                    self.resetSilenceTimer()
                }
            }
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            self?.processAudioLevel(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            DispatchQueue.main.async { self.onError?(error) }
            isRecording = false
            return
        }

        DispatchQueue.main.async { self.startSilenceTimer() }
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false

        stopSilenceTimer()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
    }

    // MARK: - VAD

    private func startSilenceTimer() {
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.stopRecording()
        }
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        startSilenceTimer()
    }

    private func stopSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = nil
    }

    // MARK: - 音量分析

    private func processAudioLevel(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sum: Float = 0
        for i in 0..<frameLength { sum += abs(channelData[i]) }
        let normalized = min((sum / Float(frameLength)) * 20, 1.0)

        DispatchQueue.main.async { self.onAudioLevel?(normalized) }
    }

    // MARK: - 设备切换

    private func setPreferredInputDevice(_ deviceID: AudioDeviceID) {
        var mutableDeviceID = deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &mutableDeviceID
        )
    }
}

extension SpeechEngine: SFSpeechRecognizerDelegate {
    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        if !available {
            DispatchQueue.main.async { self.onError?(SpeechError.recognizerUnavailable) }
        }
    }
}

enum SpeechError: LocalizedError {
    case recognizerUnavailable
    case notAuthorized

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable: return "语音识别不可用，请检查网络连接"
        case .notAuthorized: return "请在系统设置中允许语音识别权限"
        }
    }
}
