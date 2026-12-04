import AppKit

public protocol ClipboardWriting: Sendable {
    func writePlainText(_ text: String)
}

/// 系统剪贴板写入薄封装，支持测试注入命名剪贴板。
public final class SystemClipboardAdapter: ClipboardWriting, @unchecked Sendable {
    private let pasteboardProvider: @Sendable () -> NSPasteboard

    public init(pasteboardProvider: @escaping @Sendable () -> NSPasteboard = { .general }) {
        self.pasteboardProvider = pasteboardProvider
    }

    public func writePlainText(_ text: String) {
        let pasteboard = pasteboardProvider()
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
