import AppKit

// NSApplication 入口 — 菜单栏 App，不在 Dock 显示
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// AppDelegate 不标注 @MainActor，main thread 由 NSApplication 保证
let delegate = AppDelegate()
app.delegate = delegate
app.run()
