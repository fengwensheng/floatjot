import AppKit
import SwiftUI

@MainActor
public protocol PanelControlling: AnyObject {
    var isVisible: Bool { get }
    func showAndFocus()
    func hide()
    func toggle()
}

/// 纯几何布局：按停靠侧计算浮窗在屏幕上的默认位置。
public enum FloatingPanelLayout {
    public static func dockedFrame(
        size: CGSize,
        in screenFrame: CGRect,
        side: EdgeSide,
        margin: CGFloat = 36
    ) -> CGRect {
        let x: CGFloat
        switch side {
        case .left:
            x = screenFrame.minX + margin
        case .right:
            x = screenFrame.maxX - size.width - margin
        }
        let y = screenFrame.midY - size.height / 2
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// 预创建并复用 FloatingPanel，负责定位、显隐与位置记忆。
@MainActor
public final class FloatingPanelController: NSObject, NSWindowDelegate, PanelControlling {
    public private(set) var panel: FloatingPanel
    public var onPanelWillHide: (() -> Void)?
    public var onPanelDidShow: (() -> Void)?

    private let preferencesStore: PreferencesStoring
    private var observerID: UUID?
    private var lastEdgeSide: EdgeSide

    public init<Content: View>(
        preferencesStore: PreferencesStoring,
        rootView: Content
    ) {
        self.preferencesStore = preferencesStore
        let currentPrefs = preferencesStore.current
        self.lastEdgeSide = currentPrefs.edgeHandleSide
        let initialFrame = Self.resolvedInitialFrame(
            saved: currentPrefs.panelFrame,
            side: currentPrefs.edgeHandleSide
        )
        self.panel = FloatingPanel(contentRect: initialFrame)
        super.init()

        self.panel.delegate = self
        self.panel.onEscapePressed = { [weak self] in
            self?.hide()
        }

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.panel.contentView = hostingView

        self.observerID = preferencesStore.observeChanges { [weak self] updated in
            Task { @MainActor in
                self?.handlePreferencesChanged(updated)
            }
        }
    }

    deinit {
        if let observerID {
            preferencesStore.removeObserver(observerID)
        }
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public func showAndFocus() {
        ensureVisibleOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
        onPanelDidShow?()
    }

    public func hide() {
        guard panel.isVisible else { return }
        onPanelWillHide?()
        saveCurrentFrame()
        panel.orderOut(nil)
    }

    public func toggle() {
        if isVisible {
            hide()
        } else {
            showAndFocus()
        }
    }

    public func windowDidMove(_ notification: Notification) {
        saveCurrentFrame()
    }

    public func windowDidResize(_ notification: Notification) {
        saveCurrentFrame()
    }

    private func handlePreferencesChanged(_ updated: AppPreferences) {
        guard updated.edgeHandleSide != lastEdgeSide else { return }
        lastEdgeSide = updated.edgeHandleSide
        let screen = panel.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newFrame = FloatingPanelLayout.dockedFrame(
            size: panel.frame.size,
            in: screen,
            side: updated.edgeHandleSide
        )
        panel.setFrame(newFrame, display: panel.isVisible)
        saveCurrentFrame()
    }

    private func saveCurrentFrame() {
        let frame = panel.frame
        preferencesStore.update { prefs in
            prefs.panelFrame = frame
        }
    }

    private func ensureVisibleOnActiveScreen() {
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let screenFrame = targetScreen?.visibleFrame else { return }

        var frame = panel.frame
        if !screenFrame.intersects(frame) {
            frame = FloatingPanelLayout.dockedFrame(
                size: frame.size,
                in: screenFrame,
                side: preferencesStore.current.edgeHandleSide
            )
            panel.setFrame(frame, display: false)
        }
    }

    private static func resolvedInitialFrame(saved: CGRect?, side: EdgeSide) -> NSRect {
        let defaultSize = NSSize(width: 440, height: 420)
        if let saved, saved.width >= 360, saved.height >= 300 {
            return saved
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return FloatingPanelLayout.dockedFrame(size: defaultSize, in: screen, side: side)
    }
}
