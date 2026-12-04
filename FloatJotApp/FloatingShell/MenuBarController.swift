import AppKit

/// 菜单栏常驻入口控制器（LSUIElement 模式）。
@MainActor
public final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem?
    private let onTogglePanel: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    public init(
        onTogglePanel: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onTogglePanel = onTogglePanel
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
        setupStatusItem()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "book.pages", accessibilityDescription: "浮窗小记")
                ?? NSImage(systemSymbolName: "note.text", accessibilityDescription: "浮窗小记")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "浮窗小记（FloatJot）"
        }

        let menu = NSMenu()

        let toggleItem = NSMenuItem(title: "打开 / 隐藏浮窗", action: #selector(handleToggle), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(handleSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出浮窗小记", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func handleToggle() {
        onTogglePanel()
    }

    @objc private func handleSettings() {
        onOpenSettings()
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
