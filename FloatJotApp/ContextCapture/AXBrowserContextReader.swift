import ApplicationServices
import Foundation

/// 通过 macOS 辅助功能（AXUIElement）读取浏览器窗口标题、AXWebArea URL 与微信读书章节标题。
/// 支持多窗口场景下按目标 URL host 或标题关键字匹配正确窗口（如 Chrome PWA 宿主窗口）。
public struct SystemAXBrowserContextReader: AXWindowContextReading, Sendable {
    private static let ignoredHeadingTexts: Set<String> = [
        "微信读书", "目录", "笔记", "设置", "书架", "想法", "热门划线", "点评"
    ]

    public init() {}

    public func readWindowContext(
        pid: pid_t,
        preferredTitleKeyword: String?,
        preferredURLHost: String?,
        extractWeReadHeading: Bool
    ) -> AXWindowContext {
        guard AXIsProcessTrusted() else {
            return AXWindowContext()
        }

        let appElement = AXUIElementCreateApplication(pid)
        let candidateWindows = collectCandidateWindows(from: appElement)
        guard !candidateWindows.isEmpty else {
            return AXWindowContext()
        }

        var selectedContext = AXWindowContext()

        for window in candidateWindows {
            let title = copyStringAttribute(window, attribute: kAXTitleAttribute as CFString)
            let webArea = findFirstElement(root: window, targetRole: "AXWebArea", maxVisited: 60)
            let pageURL = webArea.flatMap { copyURLStringAttribute($0, attribute: "AXURL" as CFString) }

            let matchesHost = preferredURLHost.map { host in
                !host.isEmpty && (pageURL?.localizedCaseInsensitiveContains(host) == true)
            } ?? false
            let matchesKeyword = preferredTitleKeyword.map { keyword in
                !keyword.isEmpty && (title?.localizedCaseInsensitiveContains(keyword) == true)
            } ?? false

            let isFirstCandidate = selectedContext.windowTitle == nil && selectedContext.pageURL == nil
            if matchesHost || matchesKeyword || isFirstCandidate {
                let isWeRead = extractWeReadHeading
                    || (pageURL?.localizedCaseInsensitiveContains("weread.qq.com") == true)
                    || (title?.localizedCaseInsensitiveContains("微信读书") == true)

                let headingChapter = (isWeRead && webArea != nil)
                    ? findFirstWeReadHeading(in: webArea!, maxVisited: 100)
                    : nil

                let ctx = AXWindowContext(
                    windowTitle: title,
                    pageURL: pageURL,
                    headingChapter: headingChapter
                )

                if matchesHost || matchesKeyword {
                    return ctx
                }
                if isFirstCandidate {
                    selectedContext = ctx
                }
            }

            if preferredURLHost == nil && preferredTitleKeyword == nil {
                break
            }
        }

        return selectedContext
    }

    // MARK: - Private Helpers

    private func collectCandidateWindows(from appElement: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        if let focused = copyElementAttribute(appElement, attribute: kAXFocusedWindowAttribute as CFString) {
            result.append(focused)
        }
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement] {
            for win in windows where !result.contains(where: { CFEqual($0, win) }) {
                result.append(win)
            }
        }
        return result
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

    private func copyURLStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value else {
            return nil
        }
        if let url = raw as? URL {
            return url.absoluteString
        }
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private func copyChildren(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else {
            return []
        }
        return children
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

            let children = copyChildren(of: current)
            for child in children where queue.count < maxVisited {
                queue.append(child)
            }
        }
        return nil
    }

    private func findFirstWeReadHeading(in webArea: AXUIElement, maxVisited: Int) -> String? {
        var queue: [AXUIElement] = [webArea]
        var index = 0

        while index < queue.count && index < maxVisited {
            let current = queue[index]
            index += 1

            let role = copyStringAttribute(current, attribute: kAXRoleAttribute as CFString)
            if role == "AXHeading" {
                if let candidate = extractHeadingText(from: current),
                   isValidWeReadChapterCandidate(candidate) {
                    return candidate
                }
            }

            let children = copyChildren(of: current)
            for child in children where queue.count < maxVisited {
                queue.append(child)
            }
        }
        return nil
    }

    private func extractHeadingText(from heading: AXUIElement) -> String? {
        if let title = copyStringAttribute(heading, attribute: kAXTitleAttribute as CFString) {
            return title
        }
        if let value = copyStringAttribute(heading, attribute: kAXValueAttribute as CFString) {
            return value
        }
        for child in copyChildren(of: heading) {
            if let text = copyStringAttribute(child, attribute: kAXValueAttribute as CFString)
                ?? copyStringAttribute(child, attribute: kAXTitleAttribute as CFString) {
                return text
            }
        }
        return nil
    }

    private func isValidWeReadChapterCandidate(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 && trimmed.count <= 40 else {
            return false
        }
        return !Self.ignoredHeadingTexts.contains(trimmed)
    }
}
