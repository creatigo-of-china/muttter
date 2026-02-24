import AppKit

// Loupe 风格悬浮麦克风按钮 — 高级 3D 外观
// 始终置顶、可拖拽、点击切换录音
// 待机：深蓝金属球形 + mic SF Symbol
// 录音中：红色脉冲背景 + 右上角 badge dot
class FloatingMicButton: NSPanel {

    var onToggleRecording: (() -> Void)?

    private let buttonView = MicButtonView()

    private var isRecording = false

    private let idleSize = NSSize(width: 56, height: 56)

    init() {
        let idleRect = NSRect(x: 20, y: 80, width: 56, height: 56)
        super.init(
            contentRect: idleRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        setupWindow()
        setupContent()
        positionAtBottomLeft()
    }

    private func setupWindow() {
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        ignoresMouseEvents = false

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func screensDidChange() {
        positionAtBottomLeft()
    }

    private func setupContent() {
        guard let contentView else { return }
        buttonView.frame = contentView.bounds
        buttonView.autoresizingMask = [.width, .height]
        buttonView.onToggleRecording = { [weak self] in self?.onToggleRecording?() }
        buttonView.onDrag = { [weak self] dx, dy in
            guard let self else { return }
            setFrameOrigin(NSPoint(x: frame.origin.x + dx, y: frame.origin.y + dy))
        }
        contentView.addSubview(buttonView)
    }

    private func positionAtBottomLeft() {
        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame
        setFrameOrigin(NSPoint(
            x: screenFrame.minX + 20,
            y: screenFrame.minY + 80
        ))
    }

    // MARK: - Public API

    func show() {
        positionAtBottomLeft()
        orderFrontRegardless()
    }

    func setLoadingState(_ loading: Bool) {
        DispatchQueue.main.async {
            // Dim visually during model load, but keep draggable at all times
            self.alphaValue = loading ? 0.55 : 1.0
            self.buttonView.setLoading(loading)
        }
    }

    func setRecordingState(_ recording: Bool) {
        guard recording != isRecording else { return }
        isRecording = recording
        buttonView.setRecording(recording, animated: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - MicButtonView (programmatic premium design)

// 3D 深蓝金属球 — 用 CoreGraphics 径向渐变实现立体感
// 录音中：切换为深红渐变 + 脉冲动画
private class MicButtonView: NSView {

    var onToggleRecording: (() -> Void)?
    var onDrag: ((_ dx: CGFloat, _ dy: CGFloat) -> Void)?

    private var isDragging = false
    private var dragStartPoint: NSPoint = .zero

    private var isRecording = false
    private var isLoading = false
    private var pulseLayer: CALayer?
    private var badgeLayer: CALayer?
    private var glowLayer: CALayer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupLayers() {
        guard let layer else { return }
        layer.masksToBounds = false

        // Outer drop shadow
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.55
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.shadowRadius = 8

        addBadgeLayer()
    }

    // Accept the first mouse-down even when the app is not active (nonactivatingPanel)
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        isDragging = false
        dragStartPoint = event.locationInWindow
        mlog("[FloatingMicButton] mouseDown")
    }

    override func mouseDragged(with event: NSEvent) {
        let current = event.locationInWindow
        let dx = current.x - dragStartPoint.x
        let dy = current.y - dragStartPoint.y
        // Require >5px movement before treating as a drag (prevents click misfire on slight tremor)
        if !isDragging && sqrt(dx * dx + dy * dy) > 5 {
            isDragging = true
        }
        if isDragging {
            // dragStartPoint intentionally NOT updated — window-relative coords require
            // cumulative delta from the original mouseDown point for correct math
            onDrag?(dx, dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        mlog("[FloatingMicButton] mouseUp, isDragging=\(isDragging)")
        if !isDragging {
            onToggleRecording?()
        }
        isDragging = false
    }

    private func addBadgeLayer() {
        let badge = CALayer()
        badge.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        badge.cornerRadius = 6
        badge.backgroundColor = NSColor.systemRed.cgColor
        badge.borderColor = NSColor.white.cgColor
        badge.borderWidth = 1.5
        badge.isHidden = true
        badgeLayer = badge
        layer?.addSublayer(badge)
    }

    override func layout() {
        super.layout()
        let size = bounds.size
        badgeLayer?.position = CGPoint(x: size.width - 8, y: size.height - 8)
    }

    func setLoading(_ loading: Bool) {
        isLoading = loading
        isRecording = false
        badgeLayer?.isHidden = true
        stopPulse()
        needsDisplay = true
    }

    func setRecording(_ recording: Bool, animated: Bool) {
        isRecording = recording
        isLoading = false
        needsDisplay = true

        if recording {
            badgeLayer?.isHidden = false
            startPulse()
            startGlow()
        } else {
            badgeLayer?.isHidden = true
            stopPulse()
            stopGlow()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let size = bounds.size
        let radius = min(size.width, size.height) / 2 - 1
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        // Clip to circle
        ctx.saveGState()
        let circlePath = CGPath(ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2
        ), transform: nil)
        ctx.addPath(circlePath)
        ctx.clip()

        // Background gradient (radial, slightly top-left offset for 3D illusion)
        let gradientColors: [CGColor]
        let lightPoint = CGPoint(x: center.x - radius * 0.25, y: center.y + radius * 0.3)

        if isLoading {
            // Loading: gray sphere
            gradientColors = [
                NSColor(white: 0.35, alpha: 1).cgColor,
                NSColor(white: 0.18, alpha: 1).cgColor,
            ]
        } else if isRecording {
            // Recording: dark crimson → deep red
            gradientColors = [
                NSColor(red: 0.55, green: 0.05, blue: 0.10, alpha: 1).cgColor,
                NSColor(red: 0.30, green: 0.02, blue: 0.05, alpha: 1).cgColor,
            ]
        } else {
            // Idle: midnight blue metallic sphere
            gradientColors = [
                NSColor(red: 0.22, green: 0.35, blue: 0.62, alpha: 1).cgColor,
                NSColor(red: 0.06, green: 0.10, blue: 0.24, alpha: 1).cgColor,
            ]
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: gradientColors as CFArray,
            locations: [0.0, 1.0]
        ) else { return }

        ctx.drawRadialGradient(
            gradient,
            startCenter: lightPoint,
            startRadius: 0,
            endCenter: center,
            endRadius: radius * 1.1,
            options: []
        )

        ctx.restoreGState()

        // Specular highlight (top-left bright arc — key to 3D look)
        ctx.saveGState()
        let highlightRect = CGRect(
            x: center.x - radius * 0.65,
            y: center.y + radius * 0.15,
            width: radius * 1.0,
            height: radius * 0.55
        )
        let highlightPath = NSBezierPath(ovalIn: highlightRect)
        let specularGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor.white.withAlphaComponent(0.32).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        )!
        ctx.addPath(highlightPath.cgPath)
        ctx.clip()
        let hlCenter = CGPoint(x: highlightRect.midX, y: highlightRect.midY)
        ctx.drawRadialGradient(
            specularGradient,
            startCenter: hlCenter,
            startRadius: 0,
            endCenter: hlCenter,
            endRadius: max(highlightRect.width, highlightRect.height) / 2,
            options: []
        )
        ctx.restoreGState()

        // Edge ring (subtle chrome rim)
        ctx.saveGState()
        ctx.addPath(circlePath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()

        // Mic SF Symbol, centered
        drawMicSymbol(in: ctx, center: center, radius: radius)
    }

    private func drawMicSymbol(in ctx: CGContext, center: CGPoint, radius: CGFloat) {
        let symbolSize = radius * 0.9
        let symbolRect = CGRect(
            x: center.x - symbolSize / 2,
            y: center.y - symbolSize / 2,
            width: symbolSize,
            height: symbolSize
        )

        let config = NSImage.SymbolConfiguration(pointSize: symbolSize * 0.68, weight: .medium)
        let symbolName: String
        if isLoading {
            symbolName = "ellipsis"
        } else if isRecording {
            symbolName = "waveform"
        } else {
            symbolName = "mic.fill"
        }
        guard let symbol = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(config) else { return }

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3,
                      color: NSColor.black.withAlphaComponent(0.5).cgColor)

        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = nsCtx
        symbol.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1.0,
                    respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()

        ctx.restoreGState()
    }

    // MARK: - Glow halo (red ring around button when recording)

    private func startGlow() {
        stopGlow()
        guard let layer else { return }

        let diameter = bounds.width + 16
        let glow = CALayer()
        glow.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        glow.cornerRadius = diameter / 2
        glow.position = CGPoint(x: bounds.midX, y: bounds.midY)
        glow.backgroundColor = NSColor.clear.cgColor
        glow.borderColor = NSColor.systemRed.cgColor
        glow.borderWidth = 1.5
        glow.shadowColor = NSColor.systemRed.cgColor
        glow.shadowOpacity = 0.9
        glow.shadowRadius = 10
        glow.shadowOffset = .zero

        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.9
        pulse.toValue = 0.2
        pulse.duration = 0.85
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(pulse, forKey: "glowPulse")

        layer.addSublayer(glow)
        glowLayer = glow
    }

    private func stopGlow() {
        glowLayer?.removeFromSuperlayer()
        glowLayer = nil
    }

    // MARK: - Pulse animation

    private func startPulse() {
        stopPulse()

        let pulse = CALayer()
        pulse.bounds = layer!.bounds.insetBy(dx: 4, dy: 4)
        pulse.cornerRadius = pulse.bounds.width / 2
        pulse.position = CGPoint(x: bounds.midX, y: bounds.midY)
        pulse.backgroundColor = NSColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 0.45).cgColor

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 1.15
        scale.duration = 0.7
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.6
        fade.toValue = 0.0
        fade.duration = 0.7
        fade.autoreverses = true
        fade.repeatCount = .infinity

        pulse.add(scale, forKey: "scale")
        pulse.add(fade, forKey: "fade")

        layer?.insertSublayer(pulse, at: 0)
        pulseLayer = pulse
    }

    private func stopPulse() {
        pulseLayer?.removeFromSuperlayer()
        pulseLayer = nil
    }
}

// NSBezierPath → CGPath helper
private extension NSBezierPath {
    var cgPath: CGPath {
        let path = CGMutablePath()
        var points = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<elementCount {
            let type = element(at: i, associatedPoints: &points)
            switch type {
            case .moveTo: path.move(to: points[0])
            case .lineTo: path.addLine(to: points[0])
            case .curveTo: path.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .closePath: path.closeSubpath()
            default: break
            }
        }
        return path
    }
}
