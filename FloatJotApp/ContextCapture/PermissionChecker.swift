import AppKit
import ApplicationServices
import Foundation

/// 统一检测辅助功能与浏览器自动化权限状态，并提供直达系统设置的入口。
public final class PermissionChecker: @unchecked Sendable {
    private let lock = NSLock()
    private var deniedBrowsers: Set<String> = []
    private let accessibilityProvider: @Sendable () -> Bool

    public init(accessibilityProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() }) {
        self.accessibilityProvider = accessibilityProvider
    }

    public func recordAutomationDenied(bundleID: String) {
        lock.lock()
        deniedBrowsers.insert(bundleID)
        lock.unlock()
    }

    public func clearAutomationDenied(bundleID: String) {
        lock.lock()
        deniedBrowsers.remove(bundleID)
        lock.unlock()
    }

    public func snapshot() -> PermissionSnapshot {
        lock.lock()
        let denied = deniedBrowsers
        lock.unlock()
        return PermissionSnapshot(
            accessibilityGranted: accessibilityProvider(),
            automationDeniedBrowsers: denied
        )
    }

    public func openSystemSettings(for kind: PermissionKind) {
        let urlString: String
        switch kind {
        case .accessibility:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .automation:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        }
        guard let url = URL(string: urlString) else { return }
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }
}
