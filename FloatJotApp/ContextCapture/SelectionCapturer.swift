import AppKit
import ApplicationServices
import Foundation

public struct SystemAXSelectionReader: AXSelectionReading, Sendable {
    public init() {}

    public func readSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedObj
        )
        guard focusErr == .success, let focusedElement = focusedObj else {
            return nil
        }

        var selectedObj: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(
            focusedElement as! AXUIElement,
            kAXSelectedTextAttribute as CFString,
            &selectedObj
        )
        guard selErr == .success, let selectedText = selectedObj as? String else {
            return nil
        }
        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : selectedText
    }
}

public struct SystemCopyKeyPoster: CopyKeyPosting, Sendable {
    public init() {}

    public func postCmdC() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            return false
        }
        // virtual key 8 = 'c'
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}

public final class SystemPasteboardSnapshotter: PasteboardSnapshotting, @unchecked Sendable {
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private let pasteboardProvider: @Sendable () -> NSPasteboard

    public init(pasteboardProvider: @escaping @Sendable () -> NSPasteboard = { .general }) {
        self.pasteboardProvider = pasteboardProvider
    }

    public var changeCount: Int {
        pasteboardProvider().changeCount
    }

    public func currentString() -> String? {
        pasteboardProvider().string(forType: .string)
    }

    public func snapshotItems() -> [PasteboardItemSnapshot] {
        let pb = pasteboardProvider()
        guard let items = pb.pasteboardItems else { return [] }
        return items.map { item in
            let pairs: [(String, Data)] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type.rawValue, data)
            }
            return PasteboardItemSnapshot(typesAndData: pairs)
        }
    }

    public func restoreItems(_ items: [PasteboardItemSnapshot]) {
        let pb = pasteboardProvider()
        pb.clearContents()
        guard !items.isEmpty else { return }

        let restored: [NSPasteboardItem] = items.map { snap in
            let item = NSPasteboardItem()
            for (rawType, data) in snap.typesAndData {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            item.setData(Data(), forType: Self.transientType)
            return item
        }
        pb.writeObjects(restored)
    }
}

/// 选中文本采集器：AXUIElement 优先直读，读空时降级模拟 Cmd+C 并还原原剪贴板。
public final class SelectionCapturer: @unchecked Sendable {
    private let axReader: AXSelectionReading
    private let pasteboard: PasteboardSnapshotting
    private let keyPoster: CopyKeyPosting
    private let isAccessibilityGranted: @Sendable () -> Bool
    private let maxWait: Duration
    private let pollInterval: Duration

    public init(
        axReader: AXSelectionReading = SystemAXSelectionReader(),
        pasteboard: PasteboardSnapshotting = SystemPasteboardSnapshotter(),
        keyPoster: CopyKeyPosting = SystemCopyKeyPoster(),
        isAccessibilityGranted: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        maxWait: Duration = .milliseconds(150),
        pollInterval: Duration = .milliseconds(10)
    ) {
        self.axReader = axReader
        self.pasteboard = pasteboard
        self.keyPoster = keyPoster
        self.isAccessibilityGranted = isAccessibilityGranted
        self.maxWait = maxWait
        self.pollInterval = pollInterval
    }

    public func captureSelectedText() async -> SelectionCaptureResult {
        // 1. 优先无痕 AXUIElement 直读
        if let direct = axReader.readSelectedText(),
           !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .captured(direct)
        }

        // 2. 降级模拟 Cmd+C 前检查辅助功能权限
        guard isAccessibilityGranted() else {
            return .permissionDenied
        }

        let snapshot = pasteboard.snapshotItems()
        let initialChangeCount = pasteboard.changeCount

        guard keyPoster.postCmdC() else {
            return .empty
        }

        var capturedText: String?
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: maxWait)

        while clock.now < deadline {
            if pasteboard.changeCount != initialChangeCount {
                if let str = pasteboard.currentString(),
                   !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    capturedText = str
                }
                break
            }
            try? await Task.sleep(for: pollInterval)
        }

        // 3. 无论是否拿到选区，都立即恢复原剪贴板
        if pasteboard.changeCount != initialChangeCount {
            pasteboard.restoreItems(snapshot)
        }

        if let capturedText {
            return .captured(capturedText)
        }
        return .empty
    }
}
