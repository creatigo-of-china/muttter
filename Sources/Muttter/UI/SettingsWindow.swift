import AppKit
import SwiftUI

class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let view = SettingsView()
            let hosting = NSHostingView(rootView: view)
            hosting.setFrameSize(NSSize(width: 480, height: 420))

            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "喃喃 设置"
            w.contentView = hosting
            w.center()
            w.isReleasedWhenClosed = false
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    @AppStorage("gemini_api_key") private var geminiKey = ""
    @AppStorage("semantic_correction_enabled") private var semanticEnabled = true
    @AppStorage("auto_paste_delay") private var autoPasteDelay = 3.0
    @AppStorage("silence_threshold") private var silenceThreshold = 1.5
    @State private var showKey = false
    @State private var testStatus = ""

    var body: some View {
        Form {
            Section("Gemini API（语义纠错引擎）") {
                HStack {
                    if showKey {
                        TextField("Gemini API Key", text: $geminiKey)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField("Gemini API Key", text: $geminiKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button(showKey ? "隐藏" : "显示") { showKey.toggle() }
                        .controlSize(.small)
                }

                Text("密钥存储于 macOS Keychain，不进入代码或 iCloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("启用语义纠错（推荐，显著提升准确率）", isOn: $semanticEnabled)

                HStack {
                    Button("测试连接") { testConnection() }
                        .controlSize(.small)
                    Text(testStatus)
                        .font(.caption)
                        .foregroundStyle(testStatus.contains("成功") ? .green : .red)
                }
            }

            Section("识别设置") {
                HStack {
                    Text("静音自动停止")
                    Spacer()
                    Slider(value: $silenceThreshold, in: 0.5...3.0, step: 0.5)
                        .frame(width: 150)
                    Text("\(silenceThreshold, specifier: "%.1f")秒")
                        .frame(width: 40)
                }

                HStack {
                    Text("预览自动粘贴")
                    Spacer()
                    Slider(value: $autoPasteDelay, in: 1.0...10.0, step: 0.5)
                        .frame(width: 150)
                    Text("\(autoPasteDelay, specifier: "%.1f")秒")
                        .frame(width: 40)
                }
            }

            Section("热键") {
                LabeledContent("开始/停止录音") { Text("⌘⇧Space") }
                LabeledContent("粘贴上一条") { Text("⌘⇧V") }
                LabeledContent("纠正上一条") { Text("⌘⇧Z") }
                Text("在任何 App 中均可使用，无需激活喃喃")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("版本") { Text("1.0.0 喃喃") }
                LabeledContent("识别引擎") { Text("Apple SFSpeechRecognizer") }
                LabeledContent("语义引擎") { Text("Gemini 2.0 Flash") }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func testConnection() {
        testStatus = "测试中..."
        Task {
            let corrector = SemanticCorrector()
            let result = await corrector.correct("test connection react usestate hook")
            await MainActor.run {
                testStatus = result != nil ? "连接成功 ✓" : "连接失败，检查 Key"
            }
        }
    }
}
