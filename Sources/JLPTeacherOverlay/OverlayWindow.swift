import AppKit
import QuartzCore
import OverlayCore

/// A borderless, transparent, always-on-top panel that never takes focus from the whiteboard.
/// With click-through on, every click goes to the window underneath. With it off, the overlay can be dragged
/// anywhere (it snaps to a corner near one) and resized from its bottom-right handle.
final class OverlayWindow: NSPanel {
    let overlayView: OverlayView
    /// Called after the teacher drags or resizes the overlay.
    var onUserMovedOrResized: ((NSRect) -> Void)?

    init() {
        overlayView = OverlayView(frame: NSRect(x: 0, y: 0, width: 280, height: 373))
        super.init(contentRect: overlayView.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above normal windows, floating panels and a full-screen browser; below the menu bar's menus.
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .readOnly     // must stay visible to screen sharing
        isMovable = false           // OverlayView moves the window itself (so it can save where it ended)
        animationBehavior = .none
        title = "JLP Teacher Overlay"
        contentView = overlayView
        overlayView.window_ = self
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func apply(shape: OverlayShape, clickThrough: Bool, opacity: Double, backdrop: Bool) {
        ignoresMouseEvents = clickThrough
        alphaValue = CGFloat(opacity)
        overlayView.shape = shape
        overlayView.backdrop = backdrop && shape != .person
        overlayView.showsHandles = !clickThrough
    }
}

final class OverlayView: NSView {
    weak var window_: OverlayWindow?
    let imageLayer = CALayer()
    private let outline = CAShapeLayer()
    private let handle = CAShapeLayer()
    private let message = CATextLayer()
    private let backdropLayer = CALayer()
    var shape: OverlayShape = .person { didSet { needsLayout = true } }
    var backdrop = false { didSet { backdropLayer.isHidden = !backdrop } }
    var showsHandles = false { didSet { outline.isHidden = !showsHandles; handle.isHidden = !showsHandles } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // A calm, plain colour behind the person for the framed shapes (never the real room).
        backdropLayer.backgroundColor = NSColor(srgbRed: 0.88, green: 0.92, blue: 0.97, alpha: 1).cgColor
        backdropLayer.borderColor = NSColor.white.cgColor
        backdropLayer.borderWidth = 3
        backdropLayer.isHidden = true
        backdropLayer.actions = ["bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(backdropLayer)
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        imageLayer.isOpaque = false
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]
        layer?.addSublayer(imageLayer)
        outline.fillColor = nil
        outline.strokeColor = NSColor.systemBlue.withAlphaComponent(0.9).cgColor
        outline.lineWidth = 2
        outline.lineDashPattern = [6, 4]
        outline.isHidden = true
        layer?.addSublayer(outline)
        handle.fillColor = NSColor.systemBlue.cgColor
        handle.isHidden = true
        layer?.addSublayer(handle)
        message.isWrapped = true
        message.alignmentMode = .center
        message.fontSize = 13
        message.foregroundColor = NSColor.white.cgColor
        message.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        message.cornerRadius = 8
        message.isHidden = true
        layer?.addSublayer(message)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let scale = window?.backingScaleFactor ?? 2
        for l in [imageLayer, outline, handle, message] { l.contentsScale = scale }
        imageLayer.frame = bounds
        imageLayer.cornerRadius = bounds.width * shape.cornerFraction
        backdropLayer.frame = bounds
        backdropLayer.cornerRadius = imageLayer.cornerRadius
        let radius = bounds.width * shape.cornerFraction
        outline.path = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: max(0, radius - 1), cornerHeight: max(0, radius - 1), transform: nil)
        let h: CGFloat = 18
        handle.path = CGPath(ellipseIn: CGRect(x: bounds.maxX - h - 4, y: 4, width: h, height: h), transform: nil)
        message.frame = bounds.insetBy(dx: 12, dy: bounds.height * 0.35)
        CATransaction.commit()
    }

    func show(message text: String?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        message.string = text
        message.isHidden = text == nil
        CATransaction.commit()
    }

    // MARK: Drag to move, drag the bottom-right handle to resize (only while click-through is off)

    private enum Drag { case move(start: NSPoint, origin: NSPoint), resize(start: NSPoint, frame: NSRect) }
    private var drag: Drag?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let local = convert(event.locationInWindow, from: nil)
        let mouse = NSEvent.mouseLocation
        if local.x > bounds.maxX - 32 && local.y < 32 {
            drag = .resize(start: mouse, frame: window.frame)
        } else {
            drag = .move(start: mouse, origin: window.frame.origin)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        let mouse = NSEvent.mouseLocation
        switch drag {
        case .move(let start, let origin):
            window.setFrameOrigin(NSPoint(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y))
        case .resize(let start, let frame):
            // Keep the top-left corner where it is; keep the shape's aspect.
            let width = min(max(frame.width + mouse.x - start.x, CGFloat(OverlaySettings.minWidth)), CGFloat(OverlaySettings.maxWidth))
            let height = (width / shape.aspect).rounded()
            window.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: width, height: height), display: true)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil, let window = window_ else { return }
        drag = nil
        window.onUserMovedOrResized?(window.frame)
    }

    override func resetCursorRects() {
        guard showsHandles else { return }
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(NSRect(x: bounds.maxX - 32, y: 0, width: 32, height: 32), cursor: .crosshair)
    }
}
