import Foundation
import AVFoundation
import CoreAudio
import WhisperKit

// WhisperKit — Whisper large-v3 本地识别，ANE 加速，零 API 成本
// 替代 Apple SFSpeechRecognizer + Gemini API 方案
// 中英文混合识别，编程术语直接准确
class SpeechEngine: NSObject {

    var onFinalResult: ((String) -> Void)?
    var onError: ((Error) -> Void)?
    var onAudioLevel: ((Float) -> Void)?
    var onModelReady: (() -> Void)?
    var onLoadingStatus: ((String?) -> Void)?

    private(set) var isRecording = false
    private(set) var isModelReady = false

    private var whisperKit: WhisperKit?
    private var audioEngine = AVAudioEngine()
    private var nativeSampleRate: Double = 44100

    // Thread-safe audio buffer (written from audio thread, read atomically)
    private let bufferQueue = DispatchQueue(label: "com.creatigo.muttter.audiobuffer")
    private var _audioBuffer: [Float] = []

    // VAD: 1.5s 静音自动停止
    private var silenceTimer: Timer?
    private let silenceThreshold: TimeInterval = 1.5
    private let speechRMSThreshold: Float = 0.015

    override init() {
        super.init()
    }

    // MARK: - Model Loading

    func loadModel() {
        Task {
            do {
                DispatchQueue.main.async { self.onLoadingStatus?("正在加载 Whisper 模型...") }

                let config = WhisperKitConfig(
                    model: "openai_whisper-large-v3",
                    verbose: false,
                    logLevel: .none,
                    prewarm: true,
                    load: true,
                    download: true
                )
                let pipe = try await WhisperKit(config)
                whisperKit = pipe

                DispatchQueue.main.async {
                    self.isModelReady = true
                    self.onLoadingStatus?(nil)
                    self.onModelReady?()
                }
            } catch {
                DispatchQueue.main.async {
                    self.onLoadingStatus?("模型加载失败")
                    self.onError?(error)
                }
            }
        }
    }

    // MARK: - Recording

    func startRecording(deviceID: AudioDeviceID? = nil) {
        guard isModelReady else {
            DispatchQueue.main.async { self.onError?(SpeechError.modelNotReady) }
            return
        }
        guard !isRecording else { return }

        isRecording = true
        bufferQueue.sync { _audioBuffer = [] }

        if let deviceID { setPreferredInputDevice(deviceID) }

        let inputNode = audioEngine.inputNode
        nativeSampleRate = inputNode.outputFormat(forBus: 0).sampleRate
        let format = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self,
                  let channelData = buffer.floatChannelData?[0] else { return }

            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            let samples = Array(UnsafeBufferPointer(start: channelData, count: count))

            self.bufferQueue.async { self._audioBuffer.append(contentsOf: samples) }

            // RMS for VAD and waveform visualization
            let sumSq = samples.reduce(Float(0)) { $0 + $1 * $1 }
            let rms = sqrt(sumSq / Float(count))

            DispatchQueue.main.async {
                self.onAudioLevel?(min(rms * 12, 1.0))
                if rms > self.speechRMSThreshold {
                    self.resetSilenceTimer()
                }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                // Max 30s fallback timer
                self.silenceTimer = Timer.scheduledTimer(
                    withTimeInterval: 30.0, repeats: false
                ) { [weak self] _ in
                    self?.stopAndTranscribe()
                }
            }
        } catch {
            isRecording = false
            audioEngine.inputNode.removeTap(onBus: 0)
            DispatchQueue.main.async { self.onError?(error) }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        stopAndTranscribe()
    }

    // MARK: - Transcription

    private func stopAndTranscribe() {
        guard isRecording else { return }
        isRecording = false

        silenceTimer?.invalidate()
        silenceTimer = nil

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)

        let capturedBuffer = bufferQueue.sync {
            let copy = _audioBuffer
            _audioBuffer = []
            return copy
        }

        // Need at least 0.5s of audio
        let minSamples = Int(nativeSampleRate * 0.5)
        guard capturedBuffer.count > minSamples else { return }

        Task {
            do {
                let whisperSamples = try downsample(capturedBuffer, from: nativeSampleRate, to: 16000)

                var options = DecodingOptions()
                options.task = .transcribe
                options.language = "zh"
                options.temperature = 0.0
                options.usePrefillPrompt = true
                options.skipSpecialTokens = true
                options.withoutTimestamps = true

                guard let results = try await whisperKit?.transcribe(
                    audioArray: whisperSamples,
                    decodeOptions: options
                ), !results.isEmpty else { return }

                let text = results.compactMap { $0.text }
                    .joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                guard !text.isEmpty else { return }

                DispatchQueue.main.async { self.onFinalResult?(text) }

            } catch {
                DispatchQueue.main.async { self.onError?(error) }
            }
        }
    }

    // MARK: - Audio Downsampling (native rate → 16kHz for Whisper)

    private func downsample(_ samples: [Float], from srcRate: Double, to dstRate: Double) throws -> [Float] {
        guard srcRate != dstRate else { return samples }

        let srcFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: srcRate, channels: 1, interleaved: false)!
        let dstFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: dstRate, channels: 1, interleaved: false)!

        guard let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else {
            throw SpeechError.audioSetupFailed
        }

        let frameCount = AVAudioFrameCount(samples.count)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else {
            throw SpeechError.audioSetupFailed
        }
        inBuffer.frameLength = frameCount
        samples.withUnsafeBufferPointer { ptr in
            inBuffer.floatChannelData![0].update(from: ptr.baseAddress!, count: samples.count)
        }

        let outFrames = AVAudioFrameCount(Double(samples.count) * dstRate / srcRate) + 1
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: outFrames) else {
            throw SpeechError.audioSetupFailed
        }

        var inputProvided = false
        let status = converter.convert(to: outBuffer, error: nil) { _, outStatus in
            if inputProvided {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputProvided = true
            outStatus.pointee = .haveData
            return inBuffer
        }

        guard status != .error, let channelData = outBuffer.floatChannelData?[0] else {
            throw SpeechError.audioSetupFailed
        }

        return Array(UnsafeBufferPointer(start: channelData, count: Int(outBuffer.frameLength)))
    }

    // MARK: - VAD Helpers

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            self?.stopAndTranscribe()
        }
    }

    // MARK: - Device Selection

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
