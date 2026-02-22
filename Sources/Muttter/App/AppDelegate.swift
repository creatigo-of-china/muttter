import AppKit
import AVFoundation

class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarManager: MenuBarManager!
    private var hotkeyManager: HotkeyManager!
    private var speechEngine: SpeechEngine!
    private var outputEngine: OutputEngine!
    private var audioRouter: AudioRouter!
    private var floatingPill: FloatingPillWindow!
    private var personalAdapter: PersonalAdapter!

    func applicationDidFinishLaunching(_ notification: Notification) {
        requestMicrophonePermission()

        personalAdapter = PersonalAdapter()
        outputEngine = OutputEngine()
        audioRouter = AudioRouter()
        speechEngine = SpeechEngine()
        floatingPill = FloatingPillWindow()

        speechEngine.onFinalResult = { [weak self] rawText in
            guard let self else { return }
            Task { await self.handleFinalRecognition(rawText) }
        }

        speechEngine.onError = { [weak self] error in
            self?.floatingPill.showError(error.localizedDescription)
            self?.menuBarManager?.setRecordingState(false)
        }

        menuBarManager = MenuBarManager(
            onToggleRecording: { [weak self] in self?.toggleRecording() },
            onShowHistory: { [weak self] in self?.floatingPill.showHistory() },
            getIsRecording: { [weak self] in self?.speechEngine.isRecording ?? false },
            getCurrentDevice: { [weak self] in self?.audioRouter.currentDeviceName ?? "无麦克风" }
        )

        hotkeyManager = HotkeyManager()
        hotkeyManager.onToggleRecording = { [weak self] in self?.toggleRecording() }
        hotkeyManager.onPasteLast = { [weak self] in self?.outputEngine.pasteLast() }
        hotkeyManager.onCorrectLast = { [weak self] in self?.correctLast() }
        hotkeyManager.register()

        audioRouter.onDeviceChanged = { [weak self] deviceName in
            self?.menuBarManager.updateDeviceStatus(deviceName)
        }
        audioRouter.startWatching()

        // Whisper model loading — shows progress in menu bar device label
        speechEngine.onLoadingStatus = { [weak self] status in
            if let status {
                self?.menuBarManager.updateDeviceStatus(status)
            } else {
                let device = self?.audioRouter.currentDeviceName ?? "就绪"
                self?.menuBarManager.updateDeviceStatus(device)
            }
        }
        speechEngine.onModelReady = { [weak self] in
            let device = self?.audioRouter.currentDeviceName ?? "就绪"
            self?.menuBarManager.updateDeviceStatus(device)
        }
        speechEngine.loadModel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregister()
    }

    // MARK: - Recording Control

    func toggleRecording() {
        if speechEngine.isRecording {
            speechEngine.stopRecording()
            floatingPill.showProcessing()
            menuBarManager.setRecordingState(false)
        } else {
            guard speechEngine.isModelReady else {
                floatingPill.showError("Whisper 模型加载中，请稍候...")
                return
            }
            let device = audioRouter.bestInputDevice()
            floatingPill.showRecording()
            menuBarManager.setRecordingState(true)
            speechEngine.startRecording(deviceID: device)
        }
    }

    // MARK: - Recognition Pipeline

    private func handleFinalRecognition(_ rawText: String) async {
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            floatingPill.hide()
            menuBarManager.setRecordingState(false)
            return
        }

        let finalText = personalAdapter.apply(rawText)
        menuBarManager.setRecordingState(false)

        floatingPill.showPreview(
            finalText,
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

    private func requestMicrophonePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        default:
            break
        }
    }
}
