import Foundation

/// 草稿图片暂存区（`Application Support/FloatJot/` 下）的目录解析与清理。
///
/// - 白板暂存：`Application Support/FloatJot/PromptBoard/assets/`（随白板草稿长期存在，按 sidecar 引用清理孤儿）；
/// - 速记暂存：`Application Support/FloatJot/QuickNote/assets/`（不跨重启恢复，启动 / 会话结束时清空）。
///
/// - Important: 目录枚举与删除涉及磁盘 IO，**应在后台线程 / Task 调用**，不得在主线程执行重活。
public struct DraftAttachmentStaging: Sendable {
    /// 应用数据根目录（默认 `Application Support/FloatJot/`）。
    public let baseDirectory: URL

    public init(baseDirectory: URL = DraftAttachmentStaging.defaultBaseDirectory()) {
        self.baseDirectory = baseDirectory
    }

    /// 白板草稿图片暂存目录：`<base>/PromptBoard/assets/`。
    public var promptBoardAssetsDirectory: URL {
        baseDirectory
            .appendingPathComponent("PromptBoard", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
    }

    /// 速记草稿图片暂存目录：`<base>/QuickNote/assets/`。
    public var quickNoteAssetsDirectory: URL {
        baseDirectory
            .appendingPathComponent("QuickNote", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
    }

    /// 默认应用数据根目录：`Application Support/FloatJot/`。
    public static func defaultBaseDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("FloatJot", isDirectory: true)
    }

    /// 清理白板暂存目录中未被白板 sidecar 引用的孤儿文件。
    ///
    /// - 仅删除 `promptBoardAssetsDirectory` 内的普通文件，保留 `referenced` 中列出的文件与目录本身；
    /// - 目录不存在时无操作（不创建目录）。
    ///
    /// - Important: 磁盘 IO，**应在后台线程 / Task 调用**。
    public func cleanupPromptBoardOrphans(referenced: Set<String>) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: promptBoardAssetsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return
        }

        for entry in entries {
            let fileName = entry.lastPathComponent
            if referenced.contains(fileName) {
                continue
            }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                continue
            }
            try? fileManager.removeItem(at: entry)
        }
    }

    /// 清空速记暂存目录（`QuickNote/assets/`）内容，保留目录本身，不触碰 `PromptBoard/`。
    ///
    /// - 目录不存在时无操作（不创建目录）。
    ///
    /// - Important: 磁盘 IO，**应在后台线程 / Task 调用**。
    public func resetQuickNoteStaging() {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: quickNoteAssetsDirectory,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }

        for entry in entries {
            try? fileManager.removeItem(at: entry)
        }
    }
}
