import AppKit
import Foundation

/// 纯几何布局计算（可独立单测）。
public enum EdgeHandleLayout {
    public static let collapsedWidth: CGFloat = 6
    public static let expandedWidth: CGFloat = 12
    public static let handleHeight: CGFloat = 96

    public static func frame(
        in screenFrame: CGRect,
        side: EdgeSide,
        expanded: Bool
    ) -> CGRect {
        let width = expanded ? expandedWidth : collapsedWidth
        let y = screenFrame.midY - handleHeight / 2
        let x: CGFloat
        switch side {
        case .left:
            x = screenFrame.minX
        case .right:
            x = screenFrame.maxX - width
        }
        return CGRect(x: x, y: y, width: width, height: handleHeight)
    }
}

/// 边缘把手防误触状态机（180ms 悬停阈值）。
@MainActor
public final class EdgeHandleStateMachine {
    public private(set) var isHovering = false
    public private(set) var isExpanded = false

    private let hoverDelay: Duration
    private var hoverTask: Task<Void, Never>?
    private let onExpandedChanged: (Bool) -> Void

    public init(
        hoverDelay: Duration = .milliseconds(180),
        onExpandedChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.hoverDelay = hoverDelay
        self.onExpandedChanged = onExpandedChanged
    }

    public func mouseEntered() {
        isHovering = true
        hoverTask?.cancel()
        hoverTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.hoverDelay)
            guard !Task.isCancelled, self.isHovering else { return }
            self.setExpanded(true)
        }
    }

    public func mouseExited() {
        isHovering = false
        hoverTask?.cancel()
        hoverTask = nil
        setExpanded(false)
    }

    private func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        onExpandedChanged(expanded)
    }
}

/// 屏幕边缘隐形把手控制器：零高频轮询，响应偏好变化实时切换。
@MainActor
public final class EdgeHandleController {
    private let preferencesStore: PreferencesStoring
    private let onTriggerPanel: () -> Void
    private var observerID: UUID?

    private var window: EdgeHandleWindow?
    private var trackingView: EdgeHandleTrackingView?
    private lazy var stateMachine = EdgeHandleStateMachine(
        hoverDelay: .milliseconds(180)
    ) { [weak self] expanded in
        self?.applyExpandedState(expanded)
    }

    public private(set) var isEnabled: Bool = false
    public private(set) var currentSide: EdgeSide = .right

    public init(
        preferencesStore: PreferencesStoring,
        onTriggerPanel: @escaping () -> Void
    ) {
        self.preferencesStore = preferencesStore
        self.onTriggerPanel = onTriggerPanel

        let initial = preferencesStore.current
        applyPreferences(initial)

        self.observerID = preferencesStore.observeChanges { [weak self] updated in
            Task { @MainActor in
                self?.applyPreferences(updated)
            }
        }
    }

    deinit {
        if let observerID {
            preferencesStore.removeObserver(observerID)
        }
    }

    public func applyPreferences(_ prefs: AppPreferences) {
        isEnabled = prefs.edgeHandleEnabled
        currentSide = prefs.edgeHandleSide

        if prefs.edgeHandleEnabled {
            showHandle(side: prefs.edgeHandleSide)
        } else {
            hideHandle()
        }
    }

    private func showHandle(side: EdgeSide) {
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = EdgeHandleLayout.frame(in: screen, side: side, expanded: stateMachine.isExpanded)

        if window == nil {
            let win = EdgeHandleWindow(contentRect: frame)
            let view = EdgeHandleTrackingView(frame: NSRect(origin: .zero, size: frame.size))
            view.autoresizingMask = [.width, .height]
            view.onMouseEntered = { [weak self] in
                self?.stateMachine.mouseEntered()
            }
            view.onMouseExited = { [weak self] in
                self?.stateMachine.mouseExited()
            }
            view.onClicked = { [weak self] in
                self?.stateMachine.mouseExited()
                self?.onTriggerPanel()
            }
            win.contentView = view
            self.window = win
            self.trackingView = view
        }

        trackingView?.side = side
        window?.setFrame(frame, display: true)
        window?.orderFrontRegardless()
    }

    private func hideHandle() {
        stateMachine.mouseExited()
        window?.orderOut(nil)
    }

    private func applyExpandedState(_ expanded: Bool) {
        guard isEnabled, let window, let trackingView else { return }
        let screen = window.screen?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newFrame = EdgeHandleLayout.frame(in: screen, side: currentSide, expanded: expanded)
        trackingView.isExpanded = expanded
        window.setFrame(newFrame, display: true)
    }
}
