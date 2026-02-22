import AppKit
import Carbon

// 输出引擎：将识别文字粘贴到当前光标位置
// 适用于：浏览器/VS Code/终端/任何输入框
class OutputEngine {

    private var lastText: String = ""

    // 粘贴文字到当前焦点 App
    func paste(_ text: String) {
        guard !text.isEmpty else { return }
        lastText = text

        // 写入剪贴板
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)

        // 模拟 Cmd+V — 适用所有 App
        simulateCmdV()
    }

    // 重复粘贴上一条（热键 Cmd+Shift+V 触发）
    func pasteLast() {
        guard !lastText.isEmpty else { return }
        paste(lastText)
    }

    // 仅复制到剪贴板，不粘贴
    func copyOnly(_ text: String) {
        lastText = text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Paste Implementation

    private func simulateCmdV() {
        // 方法1: AppleScript（最兼容，适用几乎所有 App）
        pasteViaAppleScript()
    }

    private func pasteViaAppleScript() {
        let script = NSAppleScript(source: """
            tell application "System Events"
                keystroke "v" using command down
            end tell
        """)

        var error: NSDictionary?
        script?.executeAndReturnError(&error)

        if let error {
            print("[OutputEngine] AppleScript error: \(error)")
            // 降级：CGEvent 模拟
            pasteViaCGEvent()
        }
    }

    private func pasteViaCGEvent() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        // Cmd+V keydown
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        keyDown?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)

        // Cmd+V keyup
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyUp?.flags = .maskCommand
        keyUp?.post(tap: .cghidEventTap)
    }
}
