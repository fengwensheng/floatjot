import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    public static let toggleFloatJot = Self(
        "toggleFloatJot",
        default: .init(.n, modifiers: [.option, .shift])
    )
    public static let quickExcerpt = Self(
        "quickExcerpt",
        default: .init(.e, modifiers: [.option, .shift])
    )
}

/// 封装 KeyboardShortcuts 全局热键监听。
@MainActor
public final class GlobalHotkeyManager {
    private var isRegistered = false

    public init() {}

    public func register(
        onTogglePanel: @escaping @MainActor () -> Void,
        onQuickExcerpt: @escaping @MainActor () -> Void
    ) {
        guard !isRegistered else { return }
        isRegistered = true

        KeyboardShortcuts.onKeyDown(for: .toggleFloatJot) {
            Task { @MainActor in
                onTogglePanel()
            }
        }

        // 一键摘录使用 onKeyUp，避免用户按住修饰键时与降级模拟 Cmd+C 产生冲突
        KeyboardShortcuts.onKeyUp(for: .quickExcerpt) {
            Task { @MainActor in
                onQuickExcerpt()
            }
        }
    }
}
