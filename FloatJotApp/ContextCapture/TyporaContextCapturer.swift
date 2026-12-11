import AppKit
import ApplicationServices
import Foundation

/// 前台 Markdown 编辑器（优先 Typora）采集结果。
public struct MarkdownDocumentContext: Equatable, Sendable {
    public var filePath: String?
    public var fileName: String?
    public var selectedText: String?
    public var isAccessibilityDenied: Bool
    public var isSupportedMarkdownEditor: Bool

    public init(
        filePath: String? = nil,
        fileName: String? = nil,
        selectedText: String? = nil,
        isAccessibilityDenied: Bool = false,
        isSupportedMarkdownEditor: Bool = false
    ) {
        self.filePath = filePath
        self.fileName = fileName
        self.selectedText = selectedText
        self.isAccessibilityDenied = isAccessibilityDenied
        self.isSupportedMarkdownEditor = isSupportedMarkdownEditor
    }
}

/// Markdown 编辑器上下文采集协议（供 FloatUI 注入 Mock 测试）。
public protocol MarkdownEditorContextProviding: Sendable {
    func currentMarkdownDocument() async throws -> MarkdownDocumentContext
}

/// 读取前台窗口 `kAXDocumentAttribute`、`kAXTitleAttribute` 与目标进程选区的可测试抽象。
public protocol AXDocumentReading: Sendable {
    func readDocumentPath(pid: pid_t) -> String?
    func readWindowTitle(pid: pid_t) -> String?
    func readSelectedText(pid: pid_t) -> String?
}

public extension AXDocumentReading {
    func readSelectedText(pid: pid_t) -> String? { nil }
}

/// 系统 AX 文档路径读取器（首选 `kAXDocumentAttribute`，自动解析 `file://` URL 与中文百分比编码）。
public struct SystemAXDocumentReader: AXDocumentReading, Sendable {
    public init() {}

    public func readDocumentPath(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        for window in collectCandidateWindows(from: appElement) {
            if let path = copyDocumentPathAttribute(window) {
                return path
            }
        }
        return nil
    }

    public func readWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        for window in collectCandidateWindows(from: appElement) {
            if let title = copyStringAttribute(window, attribute: kAXTitleAttribute as CFString) {
                return title
            }
        }
        return nil
    }

    /// 直接按目标应用 PID 读取其内部聚焦元素或 AXWebArea 的选中文本（不受 FloatJot 浮窗成为 keyWindow 影响）。
    public func readSelectedText(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)

        if let focused = copyElementAttribute(appElement, attribute: kAXFocusedUIElementAttribute as CFString),
           let selected = copySelectedText(from: focused) {
            return selected
        }

        for window in collectCandidateWindows(from: appElement) {
            if let webArea = findFirstElement(root: window, targetRole: "AXWebArea", maxVisited: 60),
               let selected = copySelectedText(from: webArea) {
                return selected
            }
        }
        return nil
    }

    // MARK: - Private Helpers

    private func copySelectedText(from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : text
    }

    private func findFirstElement(root: AXUIElement, targetRole: String, maxVisited: Int) -> AXUIElement? {
        var queue: [AXUIElement] = [root]
        var index = 0
        while index < queue.count && index < maxVisited {
            let current = queue[index]
            index += 1
            if copyStringAttribute(current, attribute: kAXRoleAttribute as CFString) == targetRole {
                return current
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children where queue.count < maxVisited {
                    queue.append(child)
                }
            }
        }
        return nil
    }

    private func collectCandidateWindows(from appElement: AXUIElement) -> [AXUIElement] {
        var windows: [AXUIElement] = []
        if let focused = copyElementAttribute(appElement, attribute: kAXFocusedWindowAttribute as CFString) {
            windows.append(focused)
        }
        if let main = copyElementAttribute(appElement, attribute: kAXMainWindowAttribute as CFString),
           !windows.contains(where: { CFEqual($0, main) }) {
            windows.append(main)
        }
        var rawWindows: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows) == .success,
           let list = rawWindows as? [AXUIElement] {
            for win in list where !windows.contains(where: { CFEqual($0, win) }) {
                windows.append(win)
            }
        }
        return windows
    }

    private func copyDocumentPathAttribute(_ window: AXUIElement) -> String? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &rawValue) == .success,
              let value = rawValue else {
            return nil
        }
        if let url = value as? URL, url.isFileURL {
            return url.path
        }
        if let str = value as? String {
            return Self.normalizeDocumentAttributeString(str)
        }
        return nil
    }

    public static func normalizeDocumentAttributeString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("file://") {
            if let url = URL(string: trimmed), url.isFileURL {
                return url.path
            }
            let stripped = String(trimmed.dropFirst("file://".count))
            return stripped.removingPercentEncoding ?? stripped
        }
        if trimmed.hasPrefix("/") {
            return trimmed
        }
        return nil
    }

    private func copyElementAttribute(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value else {
            return nil
        }
        return (raw as! AXUIElement)
    }

    private func copyStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let text = value as? String else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private final class TyporaContinuationGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}

/// Typora / Markdown 编辑器上下文采集器：
/// 1. 优先通过 AX `kAXDocumentAttribute` 读取完整路径；
/// 2. 不可用时降级 AppleScript `name of front window` 获取文件名（仅 Typora）；
/// 3. 选中文本直接复用 v1 `SelectionCapturer`（AX 直读 + `Cmd+C` 降级）。
public final class TyporaContextCapturer: MarkdownEditorContextProviding, @unchecked Sendable {
    public static let typoraBundleID = "abnerworks.Typora"
    public static let supportedMarkdownEditorBundleIDs: Set<String> = [
        "abnerworks.Typora",
        "md.obsidian",
        "pro.writer.mac",
        "com.ulyssesapp.mac",
        "com.brettterpstra.marked2"
    ]

    private let frontmostProvider: FrontmostAppProviding
    private let axDocumentReader: AXDocumentReading
    private let selectionCapturer: SelectionCapturer
    private let scriptRunner: AppleScriptRunning
    private let permissionChecker: PermissionChecker
    private let timeout: Duration
    private let isSelfKeyWindow: @Sendable () async -> Bool
    private let activateTargetApp: @Sendable (pid_t) async -> Bool
    private let focusSettleDelay: Duration
    private let scriptQueue = DispatchQueue(label: "com.vincentfeng.FloatJot.TyporaContextCapturer", qos: .userInitiated)

    public init(
        frontmostProvider: FrontmostAppProviding = WorkspaceFrontmostAppProvider(),
        axDocumentReader: AXDocumentReading = SystemAXDocumentReader(),
        selectionCapturer: SelectionCapturer = SelectionCapturer(),
        scriptRunner: AppleScriptRunning = DefaultAppleScriptRunner(),
        permissionChecker: PermissionChecker = PermissionChecker(),
        timeout: Duration = .milliseconds(500),
        isSelfKeyWindow: @escaping @Sendable () async -> Bool = {
            await MainActor.run { NSApp.keyWindow != nil }
        },
        activateTargetApp: @escaping @Sendable (pid_t) async -> Bool = { pid in
            await MainActor.run {
                NSApp.keyWindow?.resignKey()
                return NSRunningApplication(processIdentifier: pid)?.activate() ?? false
            }
        },
        focusSettleDelay: Duration = .milliseconds(80)
    ) {
        self.frontmostProvider = frontmostProvider
        self.axDocumentReader = axDocumentReader
        self.selectionCapturer = selectionCapturer
        self.scriptRunner = scriptRunner
        self.permissionChecker = permissionChecker
        self.timeout = timeout
        self.isSelfKeyWindow = isSelfKeyWindow
        self.activateTargetApp = activateTargetApp
        self.focusSettleDelay = focusSettleDelay
    }

    public func currentMarkdownDocument() async throws -> MarkdownDocumentContext {
        let axGranted = permissionChecker.snapshot().accessibilityGranted

        guard let app = frontmostProvider.frontmostApp(),
              let bundleID = app.bundleIdentifier,
              Self.supportedMarkdownEditorBundleIDs.contains(bundleID) else {
            return MarkdownDocumentContext(
                filePath: nil,
                fileName: nil,
                selectedText: nil,
                isAccessibilityDenied: !axGranted,
                isSupportedMarkdownEditor: false
            )
        }

        var filePath: String?
        var fileName: String?

        // 1. 首选 AX kAXDocumentAttribute 读取完整文件路径
        if axGranted, let pid = app.pid {
            filePath = axDocumentReader.readDocumentPath(pid: pid)
            if let filePath, !filePath.isEmpty {
                fileName = URL(fileURLWithPath: filePath).lastPathComponent
            } else {
                fileName = axDocumentReader.readWindowTitle(pid: pid)
            }
        }

        // 2. Typora 降级：AppleScript 读取 front window 名称作为文件名提示
        if (fileName == nil || fileName?.isEmpty == true), bundleID == Self.typoraBundleID {
            fileName = await readTyporaFrontWindowName()
        }

        // 3. 选中文本采集：
        //    先按目标 PID 直读 AX 选区（不受 FloatJot 浮窗成为 keyWindow 影响）；
        //    若为空再走 SelectionCapturer（Cmd+C 降级）；若此时 FloatJot 自身持有焦点，先切回目标编辑器再复制。
        var selectedText: String?
        var selectionDenied = false

        if axGranted, let pid = app.pid,
           let pidSelected = axDocumentReader.readSelectedText(pid: pid),
           !pidSelected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedText = pidSelected
        } else {
            if let pid = app.pid, await isSelfKeyWindow() {
                if await activateTargetApp(pid) {
                    try? await Task.sleep(for: focusSettleDelay)
                }
            }
            let selectionResult = await selectionCapturer.captureSelectedText()
            switch selectionResult {
            case let .captured(text):
                selectedText = text
            case .empty:
                selectedText = nil
            case .permissionDenied:
                selectedText = nil
                selectionDenied = true
            }
        }

        return MarkdownDocumentContext(
            filePath: filePath,
            fileName: fileName,
            selectedText: selectedText,
            isAccessibilityDenied: !axGranted || selectionDenied,
            isSupportedMarkdownEditor: true
        )
    }

    // MARK: - Private

    private func readTyporaFrontWindowName() async -> String? {
        let script = """
        tell application id "\(Self.typoraBundleID)"
            if (count of windows) > 0 then
                return name of front window
            end if
        end tell
        return ""
        """

        return await withCheckedContinuation { continuation in
            let gate = TyporaContinuationGate(continuation)

            scriptQueue.async { [scriptRunner] in
                let output = scriptRunner.run(script: script)
                if output.errorNumber != nil {
                    gate.resume(returning: nil)
                    return
                }
                let trimmed = output.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                gate.resume(returning: trimmed.isEmpty ? nil : trimmed)
            }

            Task { [timeout] in
                try? await Task.sleep(for: timeout)
                gate.resume(returning: nil)
            }
        }
    }
}
