import AppKit

/// 屏幕边缘隐形把手窗口：无边框、非激活、全屏空间可见，基于原生 NSTrackingArea 响应悬停与点击。
public final class EdgeHandleWindow: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

final class EdgeHandleTrackingView: NSView {
    var side: EdgeSide = .right {
        didSet { needsDisplay = true }
    }
    var isExpanded: Bool = false {
        didSet { needsDisplay = true }
    }

    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onClicked: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    override func mouseUp(with event: NSEvent) {
        onClicked?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let alpha: CGFloat = isExpanded ? 0.85 : 0.14
        let color = NSColor(red: 0.545, green: 0.227, blue: 0.227, alpha: alpha)
        color.setFill()

        let cornerRadius: CGFloat = 3
        let drawRect: NSRect
        if side == .right {
            let width: CGFloat = isExpanded ? bounds.width : 3
            drawRect = NSRect(x: bounds.maxX - width, y: 4, width: width, height: bounds.height - 8)
        } else {
            let width: CGFloat = isExpanded ? bounds.width : 3
            drawRect = NSRect(x: 0, y: 4, width: width, height: bounds.height - 8)
        }

        let path = NSBezierPath(roundedRect: drawRect, xRadius: cornerRadius, yRadius: cornerRadius)
        path.fill()
    }
}
