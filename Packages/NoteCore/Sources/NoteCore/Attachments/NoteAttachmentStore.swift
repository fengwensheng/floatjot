import Foundation

/// 笔记同级 `assets/` 目录的附件落盘 / 定位 / 定向删除（零 UI / 系统依赖）。
public enum NoteAttachmentStore {
    /// 笔记文件同级的附件目录名。
    public static let assetsDirectoryName = "assets"

    private final class LockBox: @unchecked Sendable {
        let lock = NSLock()
    }

    private static let lockBox = LockBox()

    /// 将图片字节幂等落盘到目标 `assets/` 目录并返回附件引用。
    ///
    /// - 目录不存在时按需创建；目录不可建 / 非目录 → `.directoryUnavailable`；
    /// - 同字节复用既有文件（不重写）；哈希前缀碰撞追加 `-2` / `-3`… 且不覆盖既有文件；
    /// - 通过 `NSFileCoordinator` 协调 + 原子写落盘，写入失败 → `.writeFailed`。
    public static func materialize(
        data: Data,
        format: AttachmentFormat,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        into assetsDirectory: URL
    ) throws(NoteStorageError) -> AttachmentReference {
        try ensureAssetsDirectory(assetsDirectory)

        lockBox.lock.lock()
        defer { lockBox.lock.unlock() }

        var fileName = AttachmentFileNamePolicy.baseFileName(for: data, format: format)
        var attempts = 0

        while true {
            fileName = AttachmentFileNamePolicy.fileName(
                for: data,
                format: format,
                existingIn: assetsDirectory
            )
            guard let fileURL = fileURL(for: fileName, in: assetsDirectory) else {
                throw .writeFailed("非法附件文件名：\(fileName)")
            }

            if FileManager.default.fileExists(atPath: fileURL.path) {
                if let existingData = try? Data(contentsOf: fileURL), existingData == data {
                    // 同字节幂等复用：不重写既有文件。
                    break
                }
                // 极端并发下目标在选名后被外部写入不同字节：重试选名，绝不覆盖。
                attempts += 1
                if attempts >= 3 {
                    throw .writeFailed("附件文件名冲突且无法消解：\(fileName)")
                }
                continue
            }

            try coordinatedAtomicWrite(data, to: fileURL)
            break
        }

        return AttachmentReference(
            id: UUID().uuidString,
            fileName: fileName,
            format: format,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
    }

    /// 按白名单文件名定位 `assets/` 内文件；非法名 / 路径穿越返回 `nil`。
    public static func fileURL(for fileName: String, in assetsDirectory: URL) -> URL? {
        guard AttachmentFileNamePolicy.isValidFileName(fileName) else { return nil }

        let baseDirectory = assetsDirectory.standardizedFileURL
        let target = baseDirectory.appendingPathComponent(fileName, isDirectory: false).standardizedFileURL
        let basePath = baseDirectory.path.hasSuffix("/") ? baseDirectory.path : baseDirectory.path + "/"

        guard target.path.hasPrefix(basePath),
              target.deletingLastPathComponent().standardizedFileURL.path == baseDirectory.path else {
            return nil
        }
        return target
    }

    /// 定向删除单个附件文件（移除缩略图回滚用）；不存在或非法名则无操作。
    public static func removeFile(named fileName: String, in assetsDirectory: URL) {
        guard let fileURL = fileURL(for: fileName, in: assetsDirectory) else { return }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        coordinator.coordinate(writingItemAt: fileURL, options: .forDeleting, error: &coordinationError) { actualURL in
            try? FileManager.default.removeItem(at: actualURL)
        }
    }

    // MARK: - Private Helpers

    private static func ensureAssetsDirectory(_ directory: URL) throws(NoteStorageError) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw .directoryUnavailable(directory)
            }
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .directoryUnavailable(directory)
        }
    }

    private static func coordinatedAtomicWrite(_ data: Data, to url: URL) throws(NoteStorageError) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var writeErrorMessage: String?

        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { actualURL in
            do {
                try data.write(to: actualURL, options: .atomic)
            } catch {
                writeErrorMessage = error.localizedDescription
            }
        }

        if let coordinationError {
            throw .writeFailed(coordinationError.localizedDescription)
        }
        if let writeErrorMessage {
            throw .writeFailed(writeErrorMessage)
        }
    }
}
