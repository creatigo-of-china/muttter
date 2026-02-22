import AppKit
import Speech
import AVFoundation

class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarManager: MenuBarManager!
    private var hotkeyManager: HotkeyManager!
    private var speechEngine: SpeechEngine!
    private var semanticCorrector: SemanticCorrector!
    private var outputEngine: OutputEngine!
    private var audioRouter: AudioRouter!
    private var floatingPill: FloatingPillWindow!
    private var personalAdapter: PersonalAdapter!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 请求麦克风 + 语音识别权限
        requestPermissions()

        // 初始化核心组件
        personalAdapter = PersonalAdapter()
        semanticCorrector = SemanticCorrector()
        outputEngine = OutputEngine()
        audioRouter = AudioRouter()
        speechEngine = SpeechEngine()
        floatingPill = FloatingPillWindow()

        // 绑定语音引擎回调
        speechEngine.onPartialResult = { [weak self] text in
            self?.floatingPill.showRecognizing(text)
        }

        speechEngine.onFinalResult = { [weak self] rawText in
            guard let self else { return }
            Task {
                await self.handleFinalRecognition(rawText)
            }
        }

        speechEngine.onError = { [weak self] error in
            self?.floatingPill.showError(error.localizedDescription)
        }

        // 初始化菜单栏
        menuBarManager = MenuBarManager(
            onToggleRecording: { [weak self] in self?.toggleRecording() },
            onShowHistory: { [weak self] in self?.floatingPill.showHistory() },
            getIsRecording: { [weak self] in self?.speechEngine.isRecording ?? false },
            getCurrentDevice: { [weak self] in self?.audioRouter.currentDeviceName ?? "无麦克风" }
        )

        // 注册全局热键
        hotkeyManager = HotkeyManager()
        hotkeyManager.onToggleRecording = { [weak self] in
            self?.toggleRecording()
        }
        hotkeyManager.onPasteLast = { [weak self] in
            self?.outputEngine.pasteLast()
        }
        hotkeyManager.register()

        // 监听音频设备变化（AirPods 热插拔）
        audioRouter.onDeviceChanged = { [weak self] deviceName in
            self?.menuBarManager.updateDeviceStatus(deviceName)
        }
        audioRouter.startWatching()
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
            let device = audioRouter.bestInputDevice()
            guard device != nil || true else {
                floatingPill.showError("无可用麦克风")
                return
            }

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

        // 本地词典纠错（极快，0ms）
        let localCorrected = personalAdapter.apply(rawText)

        // Claude 语义纠错（~200ms）
        let finalText: String
        if semanticCorrector.isEnabled {
            floatingPill.showProcessing(localCorrected)
            finalText = await semanticCorrector.correct(localCorrected) ?? localCorrected
        } else {
            finalText = localCorrected
        }

        menuBarManager.setRecordingState(false)

        // 显示预览，等待用户确认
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

    // MARK: - Permissions

    private func requestPermissions() {
        // 麦克风
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        default:
            break
        }

        // 语音识别
        SFSpeechRecognizer.requestAuthorization { _ in }
    }
}
