import Carbon
import AppKit

// 全局热键管理 — 使用 Carbon RegisterEventHotKey
// 无需 Accessibility 权限，系统级拦截
class HotkeyManager {

    var onToggleRecording: (() -> Void)?
    var onPasteLast: (() -> Void)?
    var onCorrectLast: (() -> Void)?

    private var recordHotKeyRef: EventHotKeyRef?
    private var pasteHotKeyRef: EventHotKeyRef?
    private var correctHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    // 热键 ID
    private let kRecordHotKeyID: UInt32 = 1
    private let kPasteLastHotKeyID: UInt32 = 2
    private let kCorrectLastHotKeyID: UInt32 = 3

    // 用于从 C 回调找回 Swift 实例
    private static weak var shared: HotkeyManager?

    // 防抖：避免快速连按多次触发
    private static var lastToggleTime: Date = .distantPast

    func register() {
        HotkeyManager.shared = self
        installEventHandler()

        // Cmd+Shift+Space — 开始/停止录音
        registerHotKey(
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(cmdKey | shiftKey),
            id: kRecordHotKeyID,
            ref: &recordHotKeyRef
        )

        // Cmd+Shift+V — 粘贴上一条
        registerHotKey(
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(cmdKey | shiftKey),
            id: kPasteLastHotKeyID,
            ref: &pasteHotKeyRef
        )

        // Cmd+Shift+Z — 纠正上一条
        registerHotKey(
            keyCode: UInt32(kVK_ANSI_Z),
            modifiers: UInt32(cmdKey | shiftKey),
            id: kCorrectLastHotKeyID,
            ref: &correctHotKeyRef
        )
    }

    func unregister() {
        if let ref = recordHotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = pasteHotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = correctHotKeyRef { UnregisterEventHotKey(ref) }
        if let ref = eventHandlerRef { RemoveEventHandler(ref) }
    }

    private func registerHotKey(keyCode: UInt32, modifiers: UInt32, id: UInt32, ref: inout EventHotKeyRef?) {
        let signature = OSType(0x4D555454) // 'MUTT'
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ -> OSStatus in
            guard let event else { return noErr }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )

            DispatchQueue.main.async {
                switch hotKeyID.id {
                case 1:
                    let now = Date()
                    guard now.timeIntervalSince(HotkeyManager.lastToggleTime) > 0.5 else { break }
                    HotkeyManager.lastToggleTime = now
                    HotkeyManager.shared?.onToggleRecording?()
                case 2: HotkeyManager.shared?.onPasteLast?()
                case 3: HotkeyManager.shared?.onCorrectLast?()
                default: break
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }
}
