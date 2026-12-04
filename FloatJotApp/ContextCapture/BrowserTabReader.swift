import AppKit
import Foundation

public struct DefaultAppleScriptRunner: AppleScriptRunning, Sendable {
    public init() {}

    public func run(script: String) -> AppleScriptOutput {
        guard let appleScript = NSAppleScript(source: script) else {
            return AppleScriptOutput(value: nil, errorNumber: -1)
        }
        var errorDict: NSDictionary?
        let descriptor = appleScript.executeAndReturnError(&errorDict)
        if let errorDict {
            let code = errorDict[NSAppleScript.errorNumber] as? Int
            return AppleScriptOutput(value: nil, errorNumber: code)
        }
        return AppleScriptOutput(value: descriptor.stringValue, errorNumber: nil)
    }
}

public struct BrowserTabInfo: Equatable, Sendable {
    public var title: String
    public var url: String?

    public init(title: String, url: String?) {
        self.title = title
        self.url = url
    }
}

public enum BrowserTabReadResult: Equatable, Sendable {
    case captured(BrowserTabInfo)
    case unsupportedApp
    case permissionDenied(bundleID: String)
    case unavailable
}

private final class ContinuationGate<T: Sendable>: @unchecked Sendable {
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

/// 读取 Safari 与 Chromium 系列浏览器（含 Chrome/Edge/Brave PWA 应用）当前活动标签页的标题与 URL。
public final class BrowserTabReader: @unchecked Sendable {
    public static let supportedBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",   // Arc
        "com.microsoft.edgemac",
        "com.brave.Browser"
    ]

    private static let fieldSeparator = "\u{1F}"
    private let scriptRunner: AppleScriptRunning
    private let timeout: Duration
    private let queue = DispatchQueue(label: "com.vincentfeng.FloatJot.BrowserTabReader", qos: .userInitiated)

    public init(
        scriptRunner: AppleScriptRunning = DefaultAppleScriptRunner(),
        timeout: Duration = .milliseconds(500)
    ) {
        self.scriptRunner = scriptRunner
        self.timeout = timeout
    }

    /// 将 Chromium PWA 包装应用的 Bundle ID 映射到其宿主浏览器。
    public static func hostBrowserBundleID(for bundleID: String) -> String? {
        if supportedBundleIDs.contains(bundleID) {
            return bundleID
        }
        if bundleID.hasPrefix("com.google.Chrome.app.") {
            return "com.google.Chrome"
        }
        if bundleID.hasPrefix("com.microsoft.edgemac.app.") {
            return "com.microsoft.edgemac"
        }
        if bundleID.hasPrefix("com.brave.Browser.app.") {
            return "com.brave.Browser"
        }
        return nil
    }

    public func readActiveTab(
        bundleIdentifier: String,
        preferredURLHost: String? = nil,
        preferredTitleKeyword: String? = nil
    ) async -> BrowserTabReadResult {
        guard let hostBundleID = Self.hostBrowserBundleID(for: bundleIdentifier) else {
            return .unsupportedApp
        }

        guard let script = Self.scriptSource(
            for: hostBundleID,
            preferredURLHost: preferredURLHost,
            preferredTitleKeyword: preferredTitleKeyword
        ) else {
            return .unsupportedApp
        }

        return await withCheckedContinuation { continuation in
            let gate = ContinuationGate(continuation)

            queue.async { [scriptRunner] in
                let output = scriptRunner.run(script: script)
                if output.errorNumber == -1743 {
                    gate.resume(returning: .permissionDenied(bundleID: hostBundleID))
                    return
                }
                guard let raw = output.value, !raw.isEmpty else {
                    gate.resume(returning: .unavailable)
                    return
                }
                let parts = raw.components(separatedBy: Self.fieldSeparator)
                let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let url = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
                if title.isEmpty {
                    gate.resume(returning: .unavailable)
                } else {
                    gate.resume(returning: .captured(BrowserTabInfo(title: title, url: (url?.isEmpty == true) ? nil : url)))
                }
            }

            Task { [timeout] in
                try? await Task.sleep(for: timeout)
                gate.resume(returning: .unavailable)
            }
        }
    }

    public static func scriptSource(
        for hostBundleID: String,
        preferredURLHost: String? = nil,
        preferredTitleKeyword: String? = nil
    ) -> String? {
        switch hostBundleID {
        case "com.apple.Safari":
            return """
            tell application id "com.apple.Safari"
                if (count of documents) > 0 then
                    set docTitle to name of front document
                    set docURL to URL of front document
                    return docTitle & (ASCII character 31) & docURL
                end if
            end tell
            return ""
            """
        case "com.google.Chrome",
             "company.thebrowser.Browser",
             "com.microsoft.edgemac",
             "com.brave.Browser":
            let escapedHost = escapeAppleScriptString(preferredURLHost ?? "")
            let escapedKeyword = escapeAppleScriptString(preferredTitleKeyword ?? "")
            if !escapedHost.isEmpty || !escapedKeyword.isEmpty {
                return """
                tell application id "\(hostBundleID)"
                    if (count of windows) > 0 then
                        repeat with w in windows
                            try
                                set tabTitle to title of active tab of w
                                set tabURL to URL of active tab of w
                                if (("\(escapedHost)" is not "") and (tabURL contains "\(escapedHost)")) or (("\(escapedKeyword)" is not "") and (tabTitle contains "\(escapedKeyword)")) then
                                    return tabTitle & (ASCII character 31) & tabURL
                                end if
                            end try
                        end repeat
                        set fallbackTitle to title of active tab of front window
                        set fallbackURL to URL of active tab of front window
                        return fallbackTitle & (ASCII character 31) & fallbackURL
                    end if
                end tell
                return ""
                """
            }
            return """
            tell application id "\(hostBundleID)"
                if (count of windows) > 0 then
                    set tabTitle to title of active tab of front window
                    set tabURL to URL of active tab of front window
                    return tabTitle & (ASCII character 31) & tabURL
                end if
            end tell
            return ""
            """
        default:
            return nil
        }
    }

    private static func escapeAppleScriptString(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
