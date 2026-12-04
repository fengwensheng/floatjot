import AppKit
import SwiftUI

/// 温暖、克制、书卷气的纸张文房色板（适配浅色/深色外观）。
public enum StationeryTheme {
    public static let paperBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.125, green: 0.118, blue: 0.106, alpha: 0.98)   // #201E1B 暖炭纸
            : NSColor(red: 0.984, green: 0.973, blue: 0.945, alpha: 0.98)   // #FBF8F1 宣纸米白
    })

    public static let surfaceElevated = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.165, green: 0.157, blue: 0.141, alpha: 1.0)
            : NSColor(red: 0.953, green: 0.925, blue: 0.878, alpha: 1.0)    // #F3ECE0 暖纸卡
    })

    public static let hairlineBorder = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.220, green: 0.204, blue: 0.180, alpha: 1.0)    // #38342E
            : NSColor(red: 0.867, green: 0.827, blue: 0.761, alpha: 1.0)    // #DDD3C2
    })

    public static let inkPrimary = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.925, green: 0.898, blue: 0.847, alpha: 1.0)
            : NSColor(red: 0.180, green: 0.165, blue: 0.145, alpha: 1.0)
    })

    public static let inkSecondary = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.651, green: 0.616, blue: 0.561, alpha: 1.0)
            : NSColor(red: 0.459, green: 0.424, blue: 0.373, alpha: 1.0)
    })

    /// 暖绛红书签与印章主强调色
    public static let bookmarkAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.788, green: 0.396, blue: 0.365, alpha: 1.0)
            : NSColor(red: 0.545, green: 0.227, blue: 0.227, alpha: 1.0)    // #8B3A3A
    })

    public static let nsInkPrimary = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.925, green: 0.898, blue: 0.847, alpha: 1.0)
            : NSColor(red: 0.180, green: 0.165, blue: 0.145, alpha: 1.0)
    }

    public static let nsPlaceholderInk = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.520, green: 0.490, blue: 0.445, alpha: 0.75)
            : NSColor(red: 0.520, green: 0.485, blue: 0.435, alpha: 0.75)
    }
}
