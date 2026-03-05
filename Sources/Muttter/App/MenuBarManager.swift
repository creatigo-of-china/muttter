import AppKit

class MenuBarManager {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var historyItems: [NSMenuItem] = []
    private var deviceMenuItem: NSMenuItem!

    var onPasteLast: (() -> Void)?

    private let onToggleRecording: () -> Void
    private let onShowHistory: () -> Void
    private let getIsRecording: () -> Bool
    private let getCurrentDevice: () -> String

    private var history: [String] = []

    init(
        onToggleRecording: @escaping () -> Void,
        onShowHistory: @escaping () -> Void,
        getIsRecording: @escaping () -> Bool,
        getCurrentDevice: @escaping () -> String
    ) {
        self.onToggleRecording = onToggleRecording
        self.onShowHistory = onShowHistory
        self.getIsRecording = getIsRecording
        self.getCurrentDevice = getCurrentDevice

        setupStatusItem()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "喃喃")
            button.image?.isTemplate = true
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        buildMenu()
        statusItem.menu = menu
    }

    private func buildMenu() {
        menu = NSMenu()

        // 设备状态
        deviceMenuItem = NSMenuItem(title: "麦克风：\(getCurrentDevice())", action: nil, keyEquivalent: "")
        deviceMenuItem.isEnabled = false
        menu.addItem(deviceMenuItem)

        menu.addItem(NSMenuItem.separator())

        // 开始录音
        let recordItem = NSMenuItem(title: "开始录音  ⌘⇧Space", action: #selector(toggleRecording), keyEquivalent: "")
        recordItem.target = self
        menu.addItem(recordItem)

        // 粘贴上一条
        let pasteItem = NSMenuItem(title: "粘贴上一条  ⌘⇧V", action: #selector(pasteLast), keyEquivalent: "")
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(NSMenuItem.separator())

        // 历史记录标题
        let historyHeader = NSMenuItem(title: "最近识别", action: nil, keyEquivalent: "")
        historyHeader.isEnabled = false
        menu.addItem(historyHeader)

        menu.addItem(NSMenuItem.separator())

        // 设置
        let settingsItem = NSMenuItem(title: "设置...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出喃喃", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    func setRecordingState(_ isRecording: Bool) {
        DispatchQueue.main.async {
            if let button = self.statusItem.button {
                if isRecording {
                    button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "录音中")
                    button.image?.isTemplate = false
                    // 脉冲动画
                    self.startPulseAnimation(button)
                } else {
                    self.stopPulseAnimation(button)
                    button.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "喃喃")
                    button.image?.isTemplate = true
                }
            }
        }
    }

    func showAccessibilityWarning() {
        DispatchQueue.main.async {
            self.deviceMenuItem.title = "⚠ 需授权辅助功能权限 → 系统设置 → 隐私 → 辅助功能"
        }
    }

    private var retryModelItem: NSMenuItem?

    func showRetryModelLoad(action: @escaping () -> Void) {
        DispatchQueue.main.async {
            // Remove previous retry item if any
            if let old = self.retryModelItem {
                self.menu.removeItem(old)
            }
            let item = NSMenuItem(
                title: "重新加载模型 ↺",
                action: #selector(self.retryModelLoad),
                keyEquivalent: ""
            )
            item.target = self
            // Store action for dispatch
            objc_setAssociatedObject(item, &MenuBarManager.retryKey, action, .OBJC_ASSOCIATION_COPY)
            // Insert before Quit
            if let quitIndex = self.menu.items.lastIndex(where: { $0.title == "退出喃喃" }) {
                self.menu.insertItem(item, at: quitIndex)
            } else {
                self.menu.addItem(item)
            }
            self.retryModelItem = item
        }
    }

    private static var retryKey = "retryKey"

    @objc private func retryModelLoad(_ sender: NSMenuItem) {
        if let action = objc_getAssociatedObject(sender, &MenuBarManager.retryKey) as? () -> Void {
            // Remove the retry item once triggered
            if let item = retryModelItem {
                menu.removeItem(item)
                retryModelItem = nil
            }
            action()
        }
    }

    func updateDeviceStatus(_ deviceName: String) {
        DispatchQueue.main.async {
            self.deviceMenuItem.title = "麦克风：\(deviceName)"
            if deviceName == "无麦克风" {
                self.statusItem.button?.image = NSImage(systemSymbolName: "mic.slash", accessibilityDescription: "无麦克风")
            } else {
                self.statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "喃喃")
            }
        }
    }

    func addToHistory(_ text: String) {
        DispatchQueue.main.async {
            self.history.insert(text, at: 0)
            if self.history.count > 10 {
                self.history.removeLast()
            }
            self.refreshHistoryMenu()
        }
    }

    private func refreshHistoryMenu() {
        // 清除旧历史
        for item in historyItems {
            menu.removeItem(item)
        }
        historyItems.removeAll()

        // 找到历史标题位置，从那里开始插入
        guard let headerIndex = menu.items.firstIndex(where: { $0.title == "最近识别" }) else { return }

        for (i, text) in history.prefix(8).enumerated() {
            let truncated = String(text.prefix(40)) + (text.count > 40 ? "..." : "")
            let item = NSMenuItem(title: truncated, action: #selector(copyHistoryItem(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.representedObject = text
            menu.insertItem(item, at: headerIndex + 1 + i)
            historyItems.append(item)
        }
    }

    private func startPulseAnimation(_ button: NSStatusBarButton) {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.3
        anim.duration = 0.6
        anim.autoreverses = true
        anim.repeatCount = .infinity
        button.layer?.add(anim, forKey: "pulse")
    }

    private func stopPulseAnimation(_ button: NSStatusBarButton) {
        button.layer?.removeAnimation(forKey: "pulse")
    }

    @objc private func statusItemClicked() { }

    @objc private func toggleRecording() {
        onToggleRecording()
    }

    @objc private func pasteLast() {
        onPasteLast?()
    }

    @objc private func openSettings() {
        SettingsWindow.shared.show()
    }

    @objc private func copyHistoryItem(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension Notification.Name {
    static let mutterPasteLast = Notification.Name("mutterPasteLast")
    static let mutterToggleRecording = Notification.Name("mutterToggleRecording")
}
