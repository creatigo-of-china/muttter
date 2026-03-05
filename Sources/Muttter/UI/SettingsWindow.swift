import AppKit
import SwiftUI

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
    @AppStorage("auto_paste_delay") private var autoPasteDelay = 3.0
    @AppStorage("silence_threshold") private var silenceThreshold = 2.0
    @State private var launchAtLogin = LaunchAgentManager.shared.isEnabled

    var modelCacheSize: String {
        guard let cacheURL = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("huggingface/hub") else { return "未知" }
        let size = (try? FileManager.default.allocatedSizeOfDirectory(at: cacheURL)) ?? 0
        guard size > 0 else { return "未下载" }
        return String(format: "%.1f GB", Double(size) / 1_073_741_824)
    }

    var body: some View {
        Form {
            Section("识别引擎") {
                LabeledContent("模型") { Text("Whisper large-v3（本地）") }
                LabeledContent("加速") { Text("Apple Neural Engine") }
                LabeledContent("模型缓存") { Text(modelCacheSize) }
                Text("首次启动需下载约 3GB，之后完全离线运行，无 API 费用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

            Section("系统") {
                Toggle("开机自启动", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        LaunchAgentManager.shared.setEnabled(newValue)
                    }
            }

            Section("热键") {
                LabeledContent("开始/停止录音") { Text("⌘⇧Space") }
                LabeledContent("粘贴上一条") { Text("⌘⇧V") }
                LabeledContent("重新编辑上一条") { Text("⌘⇧Z") }
                Text("在任何 App 中均可使用，无需激活喃喃")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("版本") {
                    let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                    let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                    Text("v\(v) (\(b)) 喃喃")
                }
                LabeledContent("识别引擎") { Text("Whisper large-v3 (OpenAI)") }
                LabeledContent("运行方式") { Text("完全本地，离线，零成本") }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - FileManager helper

extension FileManager {
    func allocatedSizeOfDirectory(at url: URL) throws -> Int {
        var totalSize = 0
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let enumerator = enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
            return 0
        }
        for case let fileURL as URL in enumerator {
            let rv = try fileURL.resourceValues(forKeys: keys)
            if rv.isDirectory == false {
                totalSize += rv.totalFileAllocatedSize ?? 0
            }
        }
        return totalSize
    }
}
