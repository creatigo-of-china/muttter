import AppKit

// 输出引擎：将识别文字输出到当前光标位置
// 流式：每次 partial → 用 NSAppleScript (主线程) 删旧字 + 打新字
// 最终：删流式临时字 → 剪贴板粘贴 (Cmd+V，最可靠)
// 权限说明：NSAppleScript 复用 App 已有的 Automation 权限，无需额外弹窗
class OutputEngine {

    private var lastText: String = ""
    var onPasteFailed: (() -> Void)?

    // 当前流式打到光标的字符数（Swift String.count），只在主线程读写
    private var streamedPartialCount = 0

    // MARK: - Final Paste

    func paste(_ text: String) {
        guard !text.isEmpty else { return }
        mlog("[OutputEngine] paste('\(text.prefix(40))')")
        lastText = text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        simulateCmdV()
    }

    func pasteLast() {
        guard !lastText.isEmpty else { return }
        paste(lastText)
    }

    func copyOnly(_ text: String) {
        lastText = text
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Streaming to Cursor (called on main thread)

    // Partial result: erase previous partial, type new partial at cursor
    func typePartialAtCursor(_ text: String) {
        let countToErase = streamedPartialCount
        streamedPartialCount = text.count
        // Defer to next run loop cycle so current callback returns first
        DispatchQueue.main.async {
            self.appleScriptEraseAndType(delete: countToErase, type: text)
        }
    }

    // Final result: erase partial, paste corrected text via clipboard
    func finalizeStreamedText(_ text: String) {
        let countToErase = streamedPartialCount
        streamedPartialCount = 0
        DispatchQueue.main.async {
            if countToErase > 0 { self.appleScriptErase(countToErase) }
            if !text.isEmpty { self.paste(text) }
        }
    }

    // Cancel streaming (error or empty result)
    func cancelStream() {
        let countToErase = streamedPartialCount
        streamedPartialCount = 0
        if countToErase > 0 {
            DispatchQueue.main.async { self.appleScriptErase(countToErase) }
        }
    }

    // MARK: - Paste Implementation

    private func simulateCmdV() {
        let script = NSAppleScript(source: """
            tell application "System Events"
                keystroke "v" using command down
            end tell
        """)
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error {
            mlog("[OutputEngine] AppleScript paste error: \(error), falling back to CGEvent")
            if !AXIsProcessTrusted() {
                mlog("[OutputEngine] Accessibility not granted — text is in clipboard, manual Cmd+V will work")
                onPasteFailed?()
            }
            pasteViaCGEvent()
        } else {
            mlog("[OutputEngine] paste via AppleScript OK")
        }
    }

    private func pasteViaCGEvent() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        down?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        up?.flags = .maskCommand
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - NSAppleScript helpers (main thread only)

    // Combine erase + type into one AppleScript call for minimal latency
    private func appleScriptEraseAndType(delete: Int, type: String) {
        guard delete > 0 || !type.isEmpty else { return }
        var lines = ["tell application \"System Events\""]
        if delete > 0 {
            lines += [
                "    repeat \(delete) times",
                "        key code 51",
                "    end repeat"
            ]
        }
        if !type.isEmpty {
            lines.append("    type text \(appleScriptString(type))")
        }
        lines.append("end tell")
        runAppleScript(lines.joined(separator: "\n"))
    }

    private func appleScriptErase(_ count: Int) {
        guard count > 0 else { return }
        runAppleScript("""
            tell application "System Events"
                repeat \(count) times
                    key code 51
                end repeat
            end tell
        """)
    }

    // Build a valid AppleScript string literal, handling embedded double quotes
    // e.g. `say "hi"` → `"say " & quote & "hi" & quote & ""`
    private func appleScriptString(_ text: String) -> String {
        let parts = text.components(separatedBy: "\"")
        if parts.count == 1 { return "\"\(text)\"" }
        return parts.map { "\"\($0)\"" }.joined(separator: " & quote & ")
    }

    private func runAppleScript(_ source: String) {
        let script = NSAppleScript(source: source)
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error {
            mlog("[OutputEngine] AppleScript error: \(error)")
        }
    }
}
