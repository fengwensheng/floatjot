import AppKit
import Foundation
import NoteCore

/// 记录最近一个非 FloatJot 自身的外部活跃应用（含 Chrome PWA Info.plist 元数据解析）。
public final class WorkspaceFrontmostAppProvider: FrontmostAppProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var lastExternalApp: FrontmostAppInfo?
    private var observer: NSObjectProtocol?

    public init() {
        let selfBundle = Bundle.main.bundleIdentifier
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != selfBundle {
            lastExternalApp = Self.makeInfo(from: front)
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            if app.bundleIdentifier == Bundle.main.bundleIdentifier {
                return
            }
            let info = Self.makeInfo(from: app)
            self?.lock.lock()
            self?.lastExternalApp = info
            self?.lock.unlock()
        }
    }

    deinit {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    public func frontmostApp() -> FrontmostAppInfo? {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            return Self.makeInfo(from: app)
        }
        lock.lock()
        defer { lock.unlock() }
        return lastExternalApp
    }

    private static func makeInfo(from app: NSRunningApplication) -> FrontmostAppInfo {
        var shortcutHost: String?
        var shortcutName: String?

        if let bundleID = app.bundleIdentifier,
           bundleID.contains(".app."),
           let bundleURL = app.bundleURL {
            let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
            if let dict = NSDictionary(contentsOf: plistURL) {
                if let urlStr = dict["CrAppModeShortcutURL"] as? String,
                   let host = URL(string: urlStr)?.host {
                    shortcutHost = host
                }
                if let name = dict["CrAppModeShortcutName"] as? String, !name.isEmpty {
                    shortcutName = name
                }
            }
        }

        return FrontmostAppInfo(
            name: app.localizedName ?? "",
            bundleIdentifier: app.bundleIdentifier,
            pid: app.processIdentifier,
            shortcutURLHost: shortcutHost,
            shortcutName: shortcutName
        )
    }
}

/// ContextCapture 对外总入口，实现 ContextCapturing 协议。
public final class ContextCaptureService: ContextCapturing, @unchecked Sendable {
    private let frontmostProvider: FrontmostAppProviding
    private let browserReader: BrowserTabReader
    private let axWindowReader: AXWindowContextReading
    private let selectionCapturer: SelectionCapturer
    private let permissionChecker: PermissionChecker
    private let titleParser: BookTitleParsing
    private let hostPIDResolver: @Sendable (String) -> pid_t?

    public init(
        frontmostProvider: FrontmostAppProviding = WorkspaceFrontmostAppProvider(),
        browserReader: BrowserTabReader = BrowserTabReader(),
        axWindowReader: AXWindowContextReading = SystemAXBrowserContextReader(),
        selectionCapturer: SelectionCapturer = SelectionCapturer(),
        permissionChecker: PermissionChecker = PermissionChecker(),
        titleParser: BookTitleParsing = BookTitleParser(),
        hostPIDResolver: @escaping @Sendable (String) -> pid_t? = { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        }
    ) {
        self.frontmostProvider = frontmostProvider
        self.browserReader = browserReader
        self.axWindowReader = axWindowReader
        self.selectionCapturer = selectionCapturer
        self.permissionChecker = permissionChecker
        self.titleParser = titleParser
        self.hostPIDResolver = hostPIDResolver
    }

    public func captureActiveReadingContext() async -> ReadingContext {
        guard let app = frontmostProvider.frontmostApp(),
              let bundleID = app.bundleIdentifier else {
            return .unclassified()
        }

        let result = await browserReader.readActiveTab(
            bundleIdentifier: bundleID,
            preferredURLHost: app.shortcutURLHost,
            preferredTitleKeyword: app.shortcutName
        )

        let targetAXPID = resolveAXTargetPID(for: app, bundleID: bundleID)

        switch result {
        case let .captured(tab):
            if let hostID = BrowserTabReader.hostBrowserBundleID(for: bundleID) {
                permissionChecker.clearAutomationDenied(bundleID: hostID)
            }
            var parsed = titleParser.parse(
                windowTitle: tab.title,
                url: tab.url,
                appName: app.name,
                bundleIdentifier: bundleID
            )
            // 若是微信读书但标题未拆出章节，尝试通过 AXWebArea 补全章节
            if (parsed.chapter ?? "").isEmpty,
               let pid = targetAXPID,
               isWeRead(url: tab.url, rawTitle: tab.title) {
                let axCtx = axWindowReader.readWindowContext(
                    pid: pid,
                    preferredTitleKeyword: app.shortcutName,
                    preferredURLHost: app.shortcutURLHost,
                    extractWeReadHeading: true
                )
                if let heading = axCtx.headingChapter, !heading.isEmpty {
                    parsed.chapter = heading
                }
            }
            return parsed

        case let .permissionDenied(deniedHostBundleID):
            permissionChecker.recordAutomationDenied(bundleID: deniedHostBundleID)
            if let pid = targetAXPID,
               let fallback = captureViaAX(pid: pid, app: app) {
                return fallback
            }
            return .unclassified(sourceApp: app.name, bundleIdentifier: deniedHostBundleID)

        case .unsupportedApp, .unavailable:
            if let pid = targetAXPID,
               let fallback = captureViaAX(pid: pid, app: app) {
                return fallback
            }
            return .unclassified(sourceApp: app.name, bundleIdentifier: bundleID)
        }
    }

    public func captureSelectedText() async -> SelectionCaptureResult {
        await selectionCapturer.captureSelectedText()
    }

    public func checkPermissions() -> PermissionSnapshot {
        permissionChecker.snapshot()
    }

    public func openSystemPermissionSettings(_ kind: PermissionKind) {
        permissionChecker.openSystemSettings(for: kind)
    }

    // MARK: - Private

    private func resolveAXTargetPID(for app: FrontmostAppInfo, bundleID: String) -> pid_t? {
        if let hostBundleID = BrowserTabReader.hostBrowserBundleID(for: bundleID),
           hostBundleID != bundleID,
           let hostPID = hostPIDResolver(hostBundleID) {
            return hostPID
        }
        return app.pid
    }

    private func captureViaAX(pid: pid_t, app: FrontmostAppInfo) -> ReadingContext? {
        let axCtx = axWindowReader.readWindowContext(
            pid: pid,
            preferredTitleKeyword: app.shortcutName,
            preferredURLHost: app.shortcutURLHost,
            extractWeReadHeading: true
        )
        guard let rawTitle = axCtx.windowTitle, !rawTitle.isEmpty else {
            return nil
        }
        var parsed = titleParser.parse(
            windowTitle: rawTitle,
            url: axCtx.pageURL,
            appName: app.name,
            bundleIdentifier: app.bundleIdentifier
        )
        if parsed.isFallbackUnclassified {
            return nil
        }
        if (parsed.chapter ?? "").isEmpty,
           let heading = axCtx.headingChapter,
           !heading.isEmpty {
            parsed.chapter = heading
        }
        return parsed
    }

    private func isWeRead(url: String?, rawTitle: String) -> Bool {
        if let url, url.localizedCaseInsensitiveContains("weread.qq.com") {
            return true
        }
        return rawTitle.localizedCaseInsensitiveContains("微信读书")
    }
}
