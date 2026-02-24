import AppKit

// Loupe 风格浮动 Pill 窗口
// NSPanel: 始终置顶、不抢焦点、毛玻璃背景
// 纯 AppKit 实现，无 SwiftUI 依赖 — 避免 actor 隔离问题
class FloatingPillWindow {

    private var panel: NSPanel?
    private var pillController: PillViewController?
    private var autoConfirmTimer: Timer?

    var onConfirm: ((String) -> Void)?
    var onCorrect: ((String, String) -> Void)?

    // MARK: - Public Interface（主线程调用）

    func showRecording() {
        ensureMain { self.updatePanel(mode: .recording, text: "正在聆听...") }
    }

    func showRecognizing(_ partialText: String) {
        ensureMain { self.updatePanel(mode: .recognizing, text: partialText.isEmpty ? "识别中..." : partialText) }
    }

    func showProcessing(_ text: String = "") {
        ensureMain { self.updatePanel(mode: .processing, text: text.isEmpty ? "语义理解中..." : text) }
    }

    func showPreview(_ text: String, onConfirm: @escaping (String) -> Void, onCorrect: @escaping (String, String) -> Void) {
        ensureMain {
            self.onConfirm = onConfirm
            self.onCorrect = onCorrect
            self.updatePanel(mode: .preview, text: text)
            self.startAutoConfirmTimer(text: text)
        }
    }

    func showDone(_ text: String) {
        ensureMain {
            let preview = text.count > 40 ? String(text.prefix(40)) + "…" : text
            self.stopAutoConfirmTimer()
            self.updatePanel(mode: .done, text: preview)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.hide() }
        }
    }

    func showError(_ message: String) {
        ensureMain {
            self.updatePanel(mode: .error, text: message)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.hide() }
        }
    }

    func showHistory() { }

    func updateAudioLevel(_ level: Float) {
        ensureMain { self.pillController?.audioLevel = level }
    }

    func hide() {
        ensureMain {
            self.stopAutoConfirmTimer()
            guard let panel = self.panel, panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 0
            } completionHandler: { panel.orderOut(nil) }
        }
    }

    // MARK: - Private

    private func updatePanel(mode: PillMode, text: String) {
        if panel == nil { createPanel() }
        pillController?.update(mode: mode, text: text)

        let needsTall = mode == .preview && text.count > 50
        resizePanel(to: needsTall ? 90 : 62)

        if !(panel?.isVisible ?? false) { showPanel() }
    }

    private func createPanel() {
        let ctrl = PillViewController()
        ctrl.onConfirm = { [weak self] text in
            self?.stopAutoConfirmTimer()
            self?.hide()
            self?.onConfirm?(text)
        }
        ctrl.onCancel = { [weak self] in
            self?.stopAutoConfirmTimer()
            self?.hide()
        }
        pillController = ctrl

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 62),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.contentView = ctrl.view
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel = p

        positionPanel()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.positionPanel()
        }
    }

    private func showPanel() {
        guard let panel else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    private func positionPanel() {
        guard let screen = NSScreen.main, let panel else { return }
        let margin: CGFloat = 24
        let x = screen.visibleFrame.maxX - panel.frame.width - margin
        let y = screen.visibleFrame.minY + margin
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func resizePanel(to height: CGFloat) {
        guard let panel else { return }
        guard panel.frame.height != height else { return }
        var frame = panel.frame
        let diff = height - frame.height
        frame.size.height = height
        frame.origin.y -= diff
        panel.setFrame(frame, display: true, animate: true)
    }

    private func startAutoConfirmTimer(text: String) {
        stopAutoConfirmTimer()
        autoConfirmTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            guard let self, let ctrl = self.pillController, ctrl.mode == .preview else { return }
            let final = ctrl.currentText
            self.hide()
            self.onConfirm?(final)
        }
    }

    private func stopAutoConfirmTimer() {
        autoConfirmTimer?.invalidate()
        autoConfirmTimer = nil
    }

    private func ensureMain(_ block: @escaping () -> Void) {
        Thread.isMainThread ? block() : DispatchQueue.main.async(execute: block)
    }
}

// MARK: - Pill View Controller

class PillViewController: NSViewController {

    var onConfirm: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private(set) var mode: PillMode = .hidden
    private var keyMonitor: Any?
    var currentText: String { textField?.stringValue ?? "" }

    var audioLevel: Float = 0 {
        didSet { waveformView?.level = audioLevel }
    }

    private var iconImageView: NSImageView?
    private var textField: NSTextField?
    private var waveformView: WaveformNSView?
    private var spinner: NSProgressIndicator?
    private var hintLabel: NSTextField?

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 62))
        view.wantsLayer = true
        setupUI()
    }

    private func setupUI() {
        // 毛玻璃背景
        let blur = NSVisualEffectView(frame: view.bounds)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 16
        blur.layer?.masksToBounds = true
        blur.autoresizingMask = [.width, .height]
        view.addSubview(blur)

        // 边框
        let border = NSView(frame: view.bounds)
        border.wantsLayer = true
        border.layer?.cornerRadius = 16
        border.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        border.layer?.borderWidth = 0.5
        border.autoresizingMask = [.width, .height]
        view.addSubview(border)

        // 图标 (16×16, 左边距16, 垂直居中)
        let icon = NSImageView(frame: NSRect(x: 14, y: 23, width: 18, height: 18))
        icon.imageScaling = .scaleProportionallyUpOrDown
        view.addSubview(icon)
        iconImageView = icon

        // 波形（录音时替换图标）
        let wave = WaveformNSView(frame: NSRect(x: 10, y: 23, width: 28, height: 18))
        wave.isHidden = true
        view.addSubview(wave)
        waveformView = wave

        // Spinner
        let spin = NSProgressIndicator(frame: NSRect(x: 14, y: 23, width: 18, height: 18))
        spin.style = .spinning
        spin.controlSize = .small
        spin.isIndeterminate = true
        spin.isHidden = true
        view.addSubview(spin)
        spinner = spin

        // 文字
        let tf = NSTextField(frame: NSRect(x: 44, y: 6, width: 282, height: 50))
        tf.isBordered = false
        tf.drawsBackground = false
        tf.textColor = .white
        tf.font = .systemFont(ofSize: 14, weight: .regular)
        tf.isEditable = false
        tf.isSelectable = true
        tf.maximumNumberOfLines = 3
        tf.cell?.wraps = true
        tf.cell?.isScrollable = false
        tf.autoresizingMask = [.width]
        view.addSubview(tf)
        textField = tf

        // 提示
        let hint = NSTextField(labelWithString: "Enter 粘贴 · Esc 取消")
        hint.frame = NSRect(x: 44, y: 2, width: 200, height: 12)
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .white.withAlphaComponent(0.35)
        hint.isHidden = true
        view.addSubview(hint)
        hintLabel = hint

        // 局部键盘监听（保存 token 以便 deinit 时清理）
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event)
        }
    }

    func update(mode: PillMode, text: String) {
        self.mode = mode

        iconImageView?.isHidden = true
        waveformView?.isHidden = true
        spinner?.isHidden = true
        spinner?.stopAnimation(nil)
        hintLabel?.isHidden = true
        textField?.isEditable = false
        textField?.isSelectable = false

        switch mode {
        case .recording:
            waveformView?.isHidden = false
            setTextStyle(text, color: .white.withAlphaComponent(0.6))

        case .recognizing:
            setIcon("waveform", color: .white.withAlphaComponent(0.7))
            setTextStyle(text, color: .white)

        case .processing:
            spinner?.isHidden = false
            spinner?.startAnimation(nil)
            setTextStyle(text, color: .white.withAlphaComponent(0.65))

        case .preview:
            setIcon("checkmark.circle.fill", color: .systemGreen)
            setTextStyle(text, color: .white)
            textField?.isEditable = true
            textField?.isSelectable = true
            hintLabel?.isHidden = false
            view.window?.makeFirstResponder(textField)

        case .done:
            setIcon("checkmark.circle.fill", color: .systemGreen)
            setTextStyle(text, color: .white.withAlphaComponent(0.85))

        case .error:
            setIcon("exclamationmark.circle.fill", color: .systemRed)
            setTextStyle(text, color: .systemRed)

        case .hidden:
            break
        }
    }

    private func setIcon(_ name: String, color: NSColor) {
        iconImageView?.isHidden = false
        iconImageView?.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        iconImageView?.contentTintColor = color
    }

    private func setTextStyle(_ text: String, color: NSColor) {
        textField?.stringValue = text
        textField?.textColor = color
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard mode == .preview else { return event }
        switch event.keyCode {
        case 36: onConfirm?(textField?.stringValue ?? ""); return nil  // Return
        case 53: onCancel?(); return nil                               // Esc
        default: return event
        }
    }
}

// MARK: - Waveform NSView（纯 AppKit）

class WaveformNSView: NSView {
    var level: Float = 0 { didSet { needsDisplay = true } }

    private var phase: Double = 0
    private var displayTimer: Timer?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            displayTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                self?.phase += 0.25
                self?.needsDisplay = true
            }
        } else {
            displayTimer?.invalidate()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        let n = 5
        let bw: CGFloat = 2
        let gap: CGFloat = 2
        var x: CGFloat = (bounds.width - CGFloat(n) * (bw + gap) + gap) / 2

        for i in 0..<n {
            let wave = (sin(phase + Double(i) * 0.55) + 1) / 2
            let minH: CGFloat = 3
            let maxH = bounds.height - 4
            let h = level > 0.02
                ? minH + (maxH - minH) * CGFloat(wave) * CGFloat(level) * 2.2
                : minH + 1.5

            let finalH = min(max(h, minH), maxH)
            let y = (bounds.height - finalH) / 2
            let rect = NSRect(x: x, y: y, width: bw, height: finalH)
            let path = NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1)

            let dist = abs(i - n / 2)
            let alpha: CGFloat = dist == 0 ? 1.0 : dist == 1 ? 0.75 : 0.45
            NSColor.white.withAlphaComponent(alpha).setFill()
            path.fill()
            x += bw + gap
        }
    }
}

// MARK: - Pill Mode

enum PillMode {
    case hidden, recording, recognizing, processing, preview, done, error
}
