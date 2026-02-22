import AppKit
import SwiftUI

// 设置窗口：API Key、模型、热键配置
class SettingsWindow {
    static let shared = SettingsWindow()

    private var window: NSWindow?

    func show() {
        if window == nil {
            let view = SettingsView()
            let hosting = NSHostingView(rootView: view)
            hosting.setFrameSize(NSSize(width: 480, height: 400))

            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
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
    @AppStorage("anthropic_api_key") private var apiKey = ""
    @AppStorage("semantic_correction_enabled") private var semanticEnabled = true
    @AppStorage("auto_paste_delay") private var autoPasteDelay = 3.0
    @AppStorage("silence_threshold") private var silenceThreshold = 1.5

    var body: some View {
        Form {
            Section("Claude API") {
                SecureField("Anthropic API Key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)

                Text("用于语义纠错，大幅提升中英混合识别准确率")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("启用语义纠错（推荐）", isOn: $semanticEnabled)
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

                Text("热键在任何应用中均可使用，无需激活喃喃窗口")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("版本") { Text("1.0.0 喃喃") }
                LabeledContent("识别引擎") { Text("Apple SFSpeechRecognizer") }
                LabeledContent("语义引擎") { Text("Claude claude-haiku-4-5") }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
