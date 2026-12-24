import AppKit
import SwiftUI

/// 支持非激活态浮窗内快捷键路由与中文 IME 保护的 NSTextView 子类。
public final class KeyRoutingTextView: NSTextView {
    public var placeholderText: String = "写下此刻的想法…"

    /// `Cmd+V` 拦截回调（004 剪贴板图片粘贴）：
    /// 返回 `true` 表示已消费该快捷键（不插入任何文本）；返回 `false` / 未设置则回退既有纯文本粘贴。
    public var onPasteCommand: (() -> Bool)?

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        if flags == .command {
            switch key {
            case "a":
                selectAll(nil)
                return true
            case "c":
                copy(nil)
                return true
            case "v":
                if let onPasteCommand, onPasteCommand() {
                    return true
                }
                pasteAsPlainText(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "z":
                undoManager?.undo()
                return true
            default:
                break
            }
        } else if flags == [.command, .shift], key == "z" {
            undoManager?.redo()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            return
        }
        if let panel = window as? FloatingPanel {
            panel.onEscapePressed?()
            return
        }
        nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: StationeryTheme.nsPlaceholderInk
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: bounds.width - (inset.width + padding) * 2,
                height: 24
            )
            NSAttributedString(string: placeholderText, attributes: attrs).draw(in: rect)
        }
    }
}

/// 桥接 AppKit NSTextView 到 SwiftUI，确保中文输入法候选框与基础编辑快捷键稳定。
public struct NativeTextView: NSViewRepresentable {
    @Binding public var text: String
    public var selectedRange: Binding<NSRange>?
    public var focusToken: Int
    public var placeholder: String
    public var onPasteCommand: (() -> Bool)?

    public init(
        text: Binding<String>,
        selectedRange: Binding<NSRange>? = nil,
        focusToken: Int,
        placeholder: String = "写下此刻的想法…",
        onPasteCommand: (() -> Bool)? = nil
    ) {
        self._text = text
        self.selectedRange = selectedRange
        self.focusToken = focusToken
        self.placeholder = placeholder
        self.onPasteCommand = onPasteCommand
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = KeyRoutingTextView()
        textView.delegate = context.coordinator
        textView.placeholderText = placeholder
        textView.onPasteCommand = onPasteCommand
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = false
        textView.textColor = StationeryTheme.nsInkPrimary
        textView.insertionPointColor = StationeryTheme.nsInkPrimary
        textView.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        textView.textContainerInset = NSSize(width: 2, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.placeholderText = placeholder
        textView.onPasteCommand = onPasteCommand

        // 保护中文输入法拼音组合态不被外部状态刷新打断
        if !textView.hasMarkedText() && textView.string != text {
            textView.string = text
            if let desired = selectedRange?.wrappedValue {
                let clamped = Self.clamp(desired, to: text)
                textView.setSelectedRange(clamped)
            }
            textView.needsDisplay = true
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                guard let window = textView.window else { return }
                window.makeFirstResponder(textView)
                if let desired = selectedRange?.wrappedValue {
                    textView.setSelectedRange(Self.clamp(desired, to: textView.string))
                } else {
                    let end = (textView.string as NSString).length
                    textView.setSelectedRange(NSRange(location: end, length: 0))
                }
            }
        }
    }

    private static func clamp(_ range: NSRange, to text: String) -> NSRange {
        let maxLen = (text as NSString).length
        let loc = max(0, min(range.location, maxLen))
        let len = max(0, min(range.length, maxLen - loc))
        return NSRange(location: loc, length: len)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeTextView
        weak var textView: KeyRoutingTextView?
        var lastFocusToken: Int = -1

        init(_ parent: NativeTextView) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if !textView.hasMarkedText() {
                parent.text = textView.string
                parent.selectedRange?.wrappedValue = textView.selectedRange()
            }
            textView.needsDisplay = true
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            guard !textView.hasMarkedText() else { return }
            let range = textView.selectedRange()
            if parent.selectedRange?.wrappedValue != range {
                parent.selectedRange?.wrappedValue = range
            }
        }
    }
}
