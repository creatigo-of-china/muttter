import AppKit
import AVFoundation

// File logger — Debug builds only; release builds are silent no-ops
#if DEBUG
private let _mlogDir: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/Muttter")
private let _mlogPath: String = {
    let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Muttter")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("debug.log").path
}()
func mlog(_ msg: String) {
    let entry = "\(Date()): \(msg)\n"
    guard let data = entry.data(using: .utf8) else { return }
    if FileManager.default.fileExists(atPath: _mlogPath) {
        if let fh = FileHandle(forWritingAtPath: _mlogPath) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        }
    } else {
        FileManager.default.createFile(atPath: _mlogPath, contents: data)
    }
}
#else
@inline(__always) func mlog(_ msg: String) {}
#endif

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

        // Initialize all engines first (non-blocking)
        personalAdapter = PersonalAdapter()
        outputEngine = OutputEngine()
        audioRouter = AudioRouter()
        speechEngine = SpeechEngine()
        floatingPill = FloatingPillWindow()

        // Wire speech engine callbacks (works for both onboarding and normal paths)
        setupSpeechEngineCallbacks()

        // Start model loading immediately (runs in background regardless of path)
        speechEngine.loadModel()

        if OnboardingWindow.shouldShow() {
            // First launch: show guided onboarding.
            // Onboarding monitors model loading progress internally.
            // Normal launch (floatingMicButton, menuBar, hotkeys) deferred until onboarding completes.
            OnboardingWindow.shared.present(
                onLoadingStatus: { [weak self] (callback: @escaping (String?) -> Void) in
                    self?.speechEngine.onLoadingStatus = callback
                },
                onModelReady: { [weak self] (callback: @escaping () -> Void) in
                    let existing = self?.speechEngine.onModelReady
                    self?.speechEngine.onModelReady = {
                        existing?()
                        callback()
                    }
                },
                onCompleted: { [weak self] in
                    self?.finishNormalLaunch()
                }
            )
        } else {
            finishNormalLaunch()
        }
    }

    // MARK: - Normal Launch (called directly or after onboarding)

    private func finishNormalLaunch() {
        requestMicrophonePermission()
        requestAccessibilityPermission()

        floatingMicButton = FloatingMicButton()
        floatingMicButton.onToggleRecording = { [weak self] in self?.toggleRecording() }
        floatingMicButton.show()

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

        // Mic button loading state + model status in menubar
        floatingMicButton.setLoadingState(!speechEngine.isModelReady)

        // Patch loading status callbacks to also update menuBar + mic button
        let existingLoadingStatus = speechEngine.onLoadingStatus
        speechEngine.onLoadingStatus = { [weak self] status in
            existingLoadingStatus?(status)
            if let status {
                self?.menuBarManager.updateDeviceStatus(status)
            } else {
                let device = self?.audioRouter.currentDeviceName ?? "初始化中..."
                self?.menuBarManager.updateDeviceStatus(device)
            }
        }

        let existingModelReady = speechEngine.onModelReady
        speechEngine.onModelReady = { [weak self] in
            existingModelReady?()
            guard let self else { return }
            let device = self.audioRouter.currentDeviceName
            self.menuBarManager.updateDeviceStatus(device)
            self.floatingMicButton.setLoadingState(false)
            if !AXIsProcessTrusted() {
                self.menuBarManager.showAccessibilityWarning()
            }
        }

        outputEngine.onPasteFailed = { [weak self] in
            self?.menuBarManager.showAccessibilityWarning()
        }

        // If model already loaded before finishNormalLaunch was called (e.g. post-onboarding)
        if speechEngine.isModelReady {
            floatingMicButton.setLoadingState(false)
            let device = audioRouter.currentDeviceName
            menuBarManager.updateDeviceStatus(device)
            if !AXIsProcessTrusted() {
                menuBarManager.showAccessibilityWarning()
            }
        }
    }

    // MARK: - Speech Engine Callbacks (wired early, before onboarding/normal branch)

    private func setupSpeechEngineCallbacks() {
        speechEngine.onFinalResult = { [weak self] rawText in
            guard let self else { return }
            self.handleFinalRecognition(rawText)
        }

        speechEngine.onPartialResult = { [weak self] partialText in
            mlog("[AppDelegate] partial: '\(partialText.prefix(40))'")
        }

        speechEngine.onAudioLevel = { [weak self] level in
            self?.floatingPill.updateAudioLevel(level)
        }

        speechEngine.onError = { [weak self] error in
            guard let self else { return }
            self.floatingPill.showError(error.localizedDescription)
            self.menuBarManager?.setRecordingState(false)
            self.floatingMicButton?.setRecordingState(false)
            self.floatingMicButton?.setLoadingState(false)

            // If model never loaded, offer retry from menu bar
            if !self.speechEngine.isModelReady {
                self.menuBarManager?.showRetryModelLoad { [weak self] in
                    self?.floatingMicButton?.setLoadingState(true)
                    self?.speechEngine.loadModel()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.unregister()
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
