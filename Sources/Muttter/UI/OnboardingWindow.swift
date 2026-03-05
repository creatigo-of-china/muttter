import AppKit
import SwiftUI
import AVFoundation

// MARK: - OnboardingWindow

/// First-launch onboarding controller.
/// Shows a 5-step guided setup the very first time Muttter is opened.
/// Subsequent launches skip straight to normal operation.
class OnboardingWindow {

    static let shared = OnboardingWindow()

    private var window: NSWindow?
    private var hostingView: NSHostingView<OnboardingRootView>?

    /// Called when all onboarding steps are done.
    var onCompleted: (() -> Void)?

    static func shouldShow() -> Bool {
        !UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
    }

    @MainActor
    func present(
        onLoadingStatus: @escaping (@escaping (String?) -> Void) -> Void,
        onModelReady: @escaping (@escaping () -> Void) -> Void,
        onCompleted: @escaping () -> Void
    ) {
        self.onCompleted = onCompleted

        let vm = OnboardingViewModel(
            bindLoadingStatus: onLoadingStatus,
            bindModelReady: onModelReady,
            onFinish: { [weak self] in
                UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
                self?.window?.orderOut(nil)
                onCompleted()
            }
        )

        let rootView = OnboardingRootView(vm: vm)
        let hosting = NSHostingView(rootView: rootView)
        hosting.setFrameSize(NSSize(width: 520, height: 460))

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "欢迎使用喃喃"
        w.contentView = hosting
        w.center()
        w.isReleasedWhenClosed = false
        // Prevent closing during onboarding — user must complete steps
        w.standardWindowButton(.closeButton)?.isEnabled = false

        self.window = w
        self.hostingView = hosting

        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - ViewModel

@MainActor
final class OnboardingViewModel: ObservableObject {

    enum Step: Int, CaseIterable {
        case welcome = 1
        case microphone = 2
        case modelLoading = 3
        case hotkeys = 4
        case finish = 5
    }

    @Published var step: Step = .welcome
    @Published var micGranted: Bool = false
    @Published var modelStatus: String = "准备加载..."
    @Published var modelReady: Bool = false
    @Published var launchAtLogin: Bool = true

    private let onFinish: () -> Void

    init(
        bindLoadingStatus: @escaping (@escaping (String?) -> Void) -> Void,
        bindModelReady: @escaping (@escaping () -> Void) -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.onFinish = onFinish

        // Wire model loading callbacks into our observable state
        bindLoadingStatus { [weak self] status in
            guard let self else { return }
            Task { @MainActor in
                self.modelStatus = status ?? "加载完成"
            }
        }
        bindModelReady { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.modelReady = true
                self.modelStatus = "模型已就绪 ✓"
                // Auto-advance to hotkeys step after short delay
                try? await Task.sleep(nanoseconds: 800_000_000)
                if self.step == .modelLoading {
                    self.step = .hotkeys
                }
            }
        }

        // Check current mic status
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func requestMicrophoneAccess() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor [weak self] in
                self?.micGranted = granted
                if granted {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    self?.step = .modelLoading
                }
            }
        }
    }

    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    func complete() {
        LaunchAgentManager.shared.setEnabled(launchAtLogin)
        onFinish()
    }
}

// MARK: - Root View

struct OnboardingRootView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Progress dots
            HStack(spacing: 8) {
                ForEach(OnboardingViewModel.Step.allCases, id: \.self) { s in
                    Circle()
                        .fill(s.rawValue <= vm.step.rawValue ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 8, height: 8)
                        .animation(.easeInOut, value: vm.step)
                }
            }
            .padding(.top, 24)

            Spacer()

            // Step content
            Group {
                switch vm.step {
                case .welcome:      WelcomeStepView(vm: vm)
                case .microphone:   MicrophoneStepView(vm: vm)
                case .modelLoading: ModelLoadingStepView(vm: vm)
                case .hotkeys:      HotkeysStepView(vm: vm)
                case .finish:       FinishStepView(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal:   .move(edge: .leading).combined(with: .opacity)
            ))
            .animation(.easeInOut(duration: 0.25), value: vm.step)

            Spacer()
        }
        .frame(width: 520, height: 460)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

// MARK: - Step 1: Welcome

struct WelcomeStepView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            VStack(spacing: 6) {
                Text("欢迎使用喃喃")
                    .font(.largeTitle.bold())
                Text("程序员的语音输入工具")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 32) {
                FeaturePill(icon: "cpu.fill",       label: "完全本地")
                FeaturePill(icon: "wifiSlash",      label: "零 API 费用")
                FeaturePill(icon: "lock.fill",       label: "隐私安全")
            }
            .padding(.top, 4)

            Button("开始设置 →") { vm.advance() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }
}

struct FeaturePill: View {
    let icon: String
    let label: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 80, height: 60)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Step 2: Microphone

struct MicrophoneStepView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: vm.micGranted ? "mic.fill" : "mic.slash.fill")
                .font(.system(size: 64))
                .foregroundStyle(vm.micGranted ? Color.green : Color.accentColor)
                .symbolRenderingMode(.hierarchical)
                .animation(.easeInOut, value: vm.micGranted)

            VStack(spacing: 8) {
                Text("麦克风权限")
                    .font(.title.bold())
                Text("所有录音在本地处理，不上传任何服务器")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if vm.micGranted {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("麦克风已授权").foregroundStyle(.green)
                }
                .font(.headline)

                Button("继续 →") { vm.advance() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                Button("允许麦克风访问") { vm.requestMicrophoneAccess() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                Text("若弹窗未出现，请前往 系统设置 → 隐私与安全性 → 麦克风 手动开启")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
        }
        .padding(.horizontal, 40)
    }
}

// MARK: - Step 3: Model Loading

struct ModelLoadingStepView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                if vm.modelReady {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    ProgressView()
                        .scaleEffect(2.5)
                        .tint(.accentColor)
                }
            }
            .frame(height: 80)
            .animation(.easeInOut, value: vm.modelReady)

            VStack(spacing: 8) {
                Text("加载语音模型")
                    .font(.title.bold())
                Text(vm.modelStatus)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .animation(.easeInOut, value: vm.modelStatus)

                Text("Whisper large-v3 · 约 1.5GB · 首次启动需要加载\n之后完全离线，零 API 费用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }

            if vm.modelReady {
                Button("继续 →") { vm.advance() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 40)
    }
}

// MARK: - Step 4: Hotkeys

struct HotkeysStepView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "keyboard.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            Text("三个全局热键")
                .font(.title.bold())

            VStack(spacing: 12) {
                HotkeyRow(keys: ["⌘", "⇧", "Space"], desc: "开始 / 停止录音", color: .blue)
                HotkeyRow(keys: ["⌘", "⇧", "V"],     desc: "重复粘贴上一条",  color: .purple)
                HotkeyRow(keys: ["⌘", "⇧", "Z"],     desc: "重新编辑 / 纠正上一条", color: .orange)
            }
            .padding(.horizontal, 20)

            Text("在任何 App 中均可触发，无需切换到喃喃")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("下一步 →") { vm.advance() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .padding(.horizontal, 40)
    }
}

struct HotkeyRow: View {
    let keys: [String]
    let desc: String
    let color: Color

    var body: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { k in
                    Text(k)
                        .font(.system(.body, design: .monospaced).bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.3), lineWidth: 1))
                }
            }
            Spacer()
            Text(desc)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Step 5: Finish

struct FinishStepView: View {
    @ObservedObject var vm: OnboardingViewModel

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "party.popper.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
                .symbolRenderingMode(.hierarchical)

            VStack(spacing: 8) {
                Text("准备就绪！")
                    .font(.largeTitle.bold())
                Text("按下 ⌘⇧Space 开始你的第一次录音")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            Toggle("开机自动启动喃喃", isOn: $vm.launchAtLogin)
                .toggleStyle(.switch)
                .padding(.horizontal, 60)
                .padding(.top, 8)

            Text("喃喃会安静地运行在菜单栏，不占用 Dock 空间")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("开始使用！") { vm.complete() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }
}
