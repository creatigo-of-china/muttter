import AppKit
import AVFoundation

// File logger — works regardless of how the app is launched (open, terminal, Xcode)
let mlogPath = "/Users/kx/Desktop/muttter_debug.txt"
func mlog(_ msg: String) {
    let entry = "\(Date()): \(msg)\n"
    guard let data = entry.data(using: .utf8) else { return }
    if FileManager.default.fileExists(atPath: mlogPath) {
        if let fh = FileHandle(forWritingAtPath: mlogPath) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        }
    } else {
        FileManager.default.createFile(atPath: mlogPath, contents: data)
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarManager: MenuBarManager!
    private var hotkeyManager: HotkeyManager!
    private var speechEngine: SpeechEngine!
    private var outputEngine: OutputEngine!
    private var audioRouter: AudioRouter!
    private var floatingPill: FloatingPillWindow!
    private var floatingMicButton: FloatingMicButton!
    private var personalAdapter: PersonalAdapter!

    func applicationDidFinishLaunching(_ notification: Notification) {
        mlog("[AppDelegate] applicationDidFinishLaunching START")
        requestMicrophonePermission()
        requestAccessibilityPermission()

        personalAdapter = PersonalAdapter()
        outputEngine = OutputEngine()
        audioRouter = AudioRouter()
        speechEngine = SpeechEngine()
        floatingPill = FloatingPillWindow()

        floatingMicButton = FloatingMicButton()
        floatingMicButton.onToggleRecording = { [weak self] in self?.toggleRecording() }
        floatingMicButton.show()

        speechEngine.onFinalResult = { [weak self] rawText in
            guard let self else { return }
            self.handleFinalRecognition(rawText)  // 主线程直接调用，保证 AppleScript 可用
        }

        speechEngine.onPartialResult = { [weak self] partialText in
            mlog("[AppDelegate] partial: '\(partialText.prefix(40))'")
        }

        speechEngine.onAudioLevel = { [weak self] level in
            self?.floatingPill.updateAudioLevel(level)
        }

        speechEngine.onError = { [weak self] error in
            self?.floatingPill.showError(error.localizedDescription)
            self?.menuBarManager?.setRecordingState(false)
            self?.floatingMicButton.setRecordingState(false)
            self?.floatingMicButton.setLoadingState(false)  // 加载失败也要解锁按钮
        }

        menuBarManager = MenuBarManager(
            onToggleRecording: { [weak self] in self?.toggleRecording() },
            onShowHistory: { [weak self] in self?.floatingPill.showHistory() },
            getIsRecording: { [weak self] in self?.speechEngine.isRecording ?? false },
            getCurrentDevice: { [weak self] in self?.audioRouter.currentDeviceName ?? "无麦克风" }
        )
        menuBarManager.onPasteLast = { [weak self] in
            guard let self else { return }
            if let last = personalAdapter.getHistory().first {
                outputEngine.paste(last)
            }
        }

        hotkeyManager = HotkeyManager()
        hotkeyManager.onToggleRecording = { [weak self] in self?.toggleRecording() }
        hotkeyManager.onPasteLast = { [weak self] in self?.outputEngine.pasteLast() }
        hotkeyManager.onCorrectLast = { [weak self] in self?.correctLast() }
        hotkeyManager.register()

        audioRouter.onDeviceChanged = { [weak self] deviceName in
            self?.menuBarManager.updateDeviceStatus(deviceName)
        }
        audioRouter.startWatching()

        // Whisper model loading — shows progress in menu bar, button dims but stays draggable
        floatingMicButton.setLoadingState(true)
        speechEngine.onLoadingStatus = { [weak self] status in
            if let status {
                self?.menuBarManager.updateDeviceStatus(status)
            } else {
                let device = self?.audioRouter.currentDeviceName ?? "就绪"
                self?.menuBarManager.updateDeviceStatus(device)
            }
        }
        speechEngine.onModelReady = { [weak self] in
            guard let self else { return }
            let device = self.audioRouter.currentDeviceName ?? "就绪"
            self.menuBarManager.updateDeviceStatus(device)
            self.floatingMicButton.setLoadingState(false)
            if !AXIsProcessTrusted() {
                self.menuBarManager.showAccessibilityWarning()
            }
        }

        outputEngine.onPasteFailed = { [weak self] in
            self?.menuBarManager.showAccessibilityWarning()
        }

        speechEngine.loadModel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
    }

    // MARK: - Recording Control

    func toggleRecording() {
        mlog("[AppDelegate] toggleRecording, isRecording=\(speechEngine.isRecording), isModelReady=\(speechEngine.isModelReady)")
        if speechEngine.isRecording {
            speechEngine.stopRecording()
            menuBarManager.setRecordingState(false)
            floatingMicButton.setRecordingState(false)
        } else {
            guard speechEngine.isModelReady else {
                NSLog("[AppDelegate] model not ready")
                floatingPill.showError("Whisper 模型加载中，请稍候...")
                return
            }
            // Play "Tink" — signals engine warmup complete, user knows when to start speaking
            NSSound(named: NSSound.Name("Tink"))?.play()
            outputEngine.cancelStream()
            let device = audioRouter.bestInputDevice()
            menuBarManager.setRecordingState(true)
            floatingMicButton.setRecordingState(true)
            speechEngine.startRecording(deviceID: device)
        }
    }

    // MARK: - Recognition Pipeline

    private func handleFinalRecognition(_ rawText: String) {
        mlog("[AppDelegate] handleFinalRecognition: '\(rawText)'")
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Empty recognition — erase any partial text at cursor, reset states
            outputEngine.cancelStream()
            menuBarManager.setRecordingState(false)
            floatingMicButton.setRecordingState(false)
            return
        }

        let finalText = personalAdapter.apply(rawText)
        mlog("[AppDelegate] finalText after personalAdapter: '\(finalText)'")
        menuBarManager.setRecordingState(false)
        floatingMicButton.setRecordingState(false)

        // Erase streaming partial, then paste corrected final text via clipboard
        outputEngine.finalizeStreamedText(finalText)
        personalAdapter.addToHistory(finalText)
        menuBarManager.addToHistory(finalText)
    }

    // MARK: - Correct Last (Cmd+Shift+Z)

    private func correctLast() {
        guard let lastText = personalAdapter.getHistory().first else { return }
        floatingPill.showPreview(
            lastText,
            onConfirm: { [weak self] text in
                self?.outputEngine.paste(text)
                self?.personalAdapter.addToHistory(text)
                self?.menuBarManager.addToHistory(text)
            },
            onCorrect: { [weak self] heard, meant in
                self?.personalAdapter.recordCorrection(heard: heard, meant: meant)
            }
        )
    }

    // MARK: - Permissions

    private func requestAccessibilityPermission() {
        if !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        mlog("[AppDelegate] Accessibility trusted: \(AXIsProcessTrusted())")
    }

    private func requestMicrophonePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        default:
            break
        }
    }
}
