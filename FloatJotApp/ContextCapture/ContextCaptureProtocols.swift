import Foundation
import NoteCore

public enum SelectionCaptureResult: Equatable, Sendable {
    case captured(String)
    case empty
    case permissionDenied
}

public enum PermissionKind: Equatable, Sendable {
    case accessibility
    case automation(browserBundleID: String)
}

public struct PermissionSnapshot: Equatable, Sendable {
    public var accessibilityGranted: Bool
    public var automationDeniedBrowsers: Set<String>

    public init(accessibilityGranted: Bool, automationDeniedBrowsers: Set<String> = []) {
        self.accessibilityGranted = accessibilityGranted
        self.automationDeniedBrowsers = automationDeniedBrowsers
    }
}

public protocol ContextCapturing: Sendable {
    func captureActiveReadingContext() async -> ReadingContext
    func captureSelectedText() async -> SelectionCaptureResult
    func checkPermissions() -> PermissionSnapshot
    func openSystemPermissionSettings(_ kind: PermissionKind)
}

/// 前台应用上下文判定结果：受支持的阅读上下文 / 非阅读应用降级 / 取不到前台应用。
/// `.nonReading` 只携带来源应用名与可得的 bundle id，绝不携带任何窗口标题。
public enum ResolvedContext: Equatable, Sendable {
    case reading(ReadingContext)
    case nonReading(appName: String, bundleIdentifier: String?)
    case none
}

/// 前台上下文降级判定协议（供 FloatUI 注入 Mock 测试）。
/// 「闪念」模式绝不调用本协议，零 AX / AppleScript 调用。
public protocol ForegroundContextResolving: Sendable {
    func resolveForegroundContext() async -> ResolvedContext
}

// MARK: - Testable Internal Abstractions

public protocol AXSelectionReading: Sendable {
    func readSelectedText() -> String?
}

public protocol CopyKeyPosting: Sendable {
    func postCmdC() -> Bool
}

public struct PasteboardItemSnapshot: Sendable {
    public var typesAndData: [(typeRawValue: String, data: Data)]

    public init(typesAndData: [(typeRawValue: String, data: Data)]) {
        self.typesAndData = typesAndData
    }
}

public protocol PasteboardSnapshotting: Sendable {
    var changeCount: Int { get }
    func currentString() -> String?
    func snapshotItems() -> [PasteboardItemSnapshot]
    func restoreItems(_ items: [PasteboardItemSnapshot])
}

public struct AppleScriptOutput: Equatable, Sendable {
    public var value: String?
    public var errorNumber: Int?

    public init(value: String? = nil, errorNumber: Int? = nil) {
        self.value = value
        self.errorNumber = errorNumber
    }
}

public protocol AppleScriptRunning: Sendable {
    func run(script: String) -> AppleScriptOutput
}

public struct FrontmostAppInfo: Equatable, Sendable {
    public var name: String
    public var bundleIdentifier: String?
    public var pid: pid_t?
    public var shortcutURLHost: String?
    public var shortcutName: String?

    public init(
        name: String,
        bundleIdentifier: String?,
        pid: pid_t? = nil,
        shortcutURLHost: String? = nil,
        shortcutName: String? = nil
    ) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.shortcutURLHost = shortcutURLHost
        self.shortcutName = shortcutName
    }
}

public protocol FrontmostAppProviding: Sendable {
    func frontmostApp() -> FrontmostAppInfo?
}

public struct AXWindowContext: Equatable, Sendable {
    public var windowTitle: String?
    public var pageURL: String?
    public var headingChapter: String?

    public init(
        windowTitle: String? = nil,
        pageURL: String? = nil,
        headingChapter: String? = nil
    ) {
        self.windowTitle = windowTitle
        self.pageURL = pageURL
        self.headingChapter = headingChapter
    }
}

public protocol AXWindowContextReading: Sendable {
    func readWindowContext(
        pid: pid_t,
        preferredTitleKeyword: String?,
        preferredURLHost: String?,
        extractWeReadHeading: Bool
    ) -> AXWindowContext
}

public extension AXWindowContextReading {
    func readWindowContext(pid: pid_t, extractWeReadHeading: Bool) -> AXWindowContext {
        readWindowContext(
            pid: pid,
            preferredTitleKeyword: nil,
            preferredURLHost: nil,
            extractWeReadHeading: extractWeReadHeading
        )
    }
}
