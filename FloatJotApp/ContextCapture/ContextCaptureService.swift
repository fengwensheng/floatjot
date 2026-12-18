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

/// ContextCapture 对外总入口，实现 ContextCapturing 与 ForegroundContextResolving 协议。
public final class ContextCaptureService: ContextCapturing, ForegroundContextResolving, @unchecked Sendable {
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
            if isSupportedReadingSource(bundleID: bundleID),
               let pid = targetAXPID,
               let fallback = captureViaAX(pid: pid, app: app) {
                return fallback
            }
            return .unclassified(sourceApp: app.name, bundleIdentifier: deniedHostBundleID)

        case .unsupportedApp, .unavailable:
            // 仅对受支持的阅读 / 文档应用白名单才允许用 AX 窗口标题解析书名；
            // 非阅读应用（ChatGPT / Claude / Finder / IDE 等）直接未归类，由 `resolveForegroundContext()`
            // 降级为 `.nonReading(appName:bundleIdentifier:)` 并丢弃窗口标题（AC-203 / REQ-202）。
            if isSupportedReadingSource(bundleID: bundleID),
               let pid = targetAXPID,
               let fallback = captureViaAX(pid: pid, app: app) {
                return fallback
            }
            return .unclassified(sourceApp: app.name, bundleIdentifier: bundleID)
        }
    }

    public func captureSelectedText() async -> SelectionCaptureResult {
        await selectionCapturer.captureSelectedText()
    }

    /// 前台上下文降级判定：复用既有 `captureActiveReadingContext()` 单次采集，不新增 AX / AppleScript 调用或权限探测。
    /// - 非兜底结果（受支持的阅读上下文）→ `.reading`，`bookTitle` 与既有一致；
    /// - 兜底未归类结果（`isFallbackUnclassified`）→ 丢弃窗口标题，只返回来源应用名与 bundle id 的 `.nonReading`；
    /// - 取不到前台应用 → `.none`。
    public func resolveForegroundContext() async -> ResolvedContext {
        let reading = await captureActiveReadingContext()
        guard reading.isFallbackUnclassified else {
            return .reading(reading)
        }
        guard let app = frontmostProvider.frontmostApp() else {
            return .none
        }
        return .nonReading(
            appName: app.name,
            bundleIdentifier: app.bundleIdentifier ?? reading.bundleIdentifier
        )
    }

    public func checkPermissions() -> PermissionSnapshot {
        permissionChecker.snapshot()
    }

    public func openSystemPermissionSettings(_ kind: PermissionKind) {
        permissionChecker.openSystemSettings(for: kind)
    }

    // MARK: - Private

    /// 明确受支持的阅读 / 文档应用白名单：只有这些来源的 AX 窗口标题才允许交给 `BookTitleParser` 解析书名。
    /// - 浏览器与 Chromium PWA：复用 `BrowserTabReader.hostBrowserBundleID(for:)` 既有路由表；
    /// - Markdown 编辑器（Typora 等）：复用 `TyporaContextCapturer.supportedMarkdownEditorBundleIDs` 既有支持集合。
    /// 白名单之外的应用（ChatGPT / Claude / Finder / IDE 等）绝不读取 AX 窗口标题当书名。
    private func isSupportedReadingSource(bundleID: String) -> Bool {
        if BrowserTabReader.hostBrowserBundleID(for: bundleID) != nil {
            return true
        }
        return TyporaContextCapturer.supportedMarkdownEditorBundleIDs.contains(bundleID)
    }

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
