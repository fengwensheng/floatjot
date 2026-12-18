import Foundation

/// 非读书条目归档读写协议（ADR-009）。
public protocol NonReadingNoteStoring: Sendable {
    func loadDocument(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument?

    func upsertEntry(
        _ entry: QuickNoteEntry,
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument

    func unorganizedEntries(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> [QuickNoteEntry]
}

/// 非读书条目的本地 Markdown 仓库：落点 `闪念.md` / `<主题>.md`。
/// 复用 `BookMarkdownCodec` 的无损解析与局部写回、`FilenameSanitizer` 清洗与
/// `NSFileCoordinator` 原子写入，永不写入历史 `未归类.md`。
public final class NonReadingNoteRepository: NonReadingNoteStoring, @unchecked Sendable {
    private let codec: BookMarkdownCodec
    private let lock = NSLock()

    public init(codec: BookMarkdownCodec = BookMarkdownCodec()) {
        self.codec = codec
    }

    public func loadDocument(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument? {
        try validateDirectoryForRead(directory)
        let fileURL = try resolvedFileURL(for: target, in: directory)

        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let content = try coordinatedRead(from: fileURL)
        let parsed = codec.parse(content, fallbackTitle: target.archiveName)
        return BookNoteDocument(
            frontmatter: parsed.frontmatter,
            entries: parsed.entries,
            fileURL: fileURL
        )
    }

    public func upsertEntry(
        _ entry: QuickNoteEntry,
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument {
        let archiveName = target.archiveName
        let fileURL = try resolvedFileURL(for: target, in: directory)

        // 空条目保护：不创建新文件、不追加空条目（AC-210）。
        if entry.isEmpty {
            if let existing = try loadDocument(target: target, in: directory) {
                return existing
            }
            return BookNoteDocument(
                frontmatter: BookFrontmatter(book: archiveName),
                entries: [],
                fileURL: fileURL
            )
        }

        try ensureDirectoryExists(directory)

        lock.lock()
        defer { lock.unlock() }

        let existingContent: String?
        if FileManager.default.fileExists(atPath: fileURL.path) {
            existingContent = try coordinatedRead(from: fileURL)
        } else {
            existingContent = nil
        }

        var parsed: BookMarkdownCodec.ParsedFile
        if let existingContent {
            parsed = codec.parse(existingContent, fallbackTitle: archiveName)
        } else {
            parsed = BookMarkdownCodec.ParsedFile(
                frontmatter: BookFrontmatter(
                    book: archiveName,
                    createdAt: entry.createdAt,
                    updatedAt: Date()
                ),
                extraFrontmatterLines: [],
                segments: []
            )
        }

        parsed = codec.upsert(entry, into: parsed, archiveName: archiveName)
        let output = codec.serialize(parsed)
        try coordinatedAtomicWrite(output, to: fileURL)

        return BookNoteDocument(
            frontmatter: parsed.frontmatter,
            entries: parsed.entries,
            fileURL: fileURL
        )
    }

    public func unorganizedEntries(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> [QuickNoteEntry] {
        guard let doc = try loadDocument(target: target, in: directory) else {
            return []
        }
        return doc.entries.filter { $0.status == .raw }
    }

    // MARK: - Private Helpers

    private func validateDirectoryForRead(_ directory: URL) throws(NoteStorageError) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw .directoryUnavailable(directory)
            }
        }
    }

    private func ensureDirectoryExists(_ directory: URL) throws(NoteStorageError) {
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

    /// 解析归档文件 URL，并做目录前缀校验防止路径穿越越出笔记目录。
    private func resolvedFileURL(
        for target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> URL {
        let baseDir = directory.standardizedFileURL
        let safeName = target.sanitizedFileName
        // 红线：永不写入历史兜底文件 `未归类.md`（REQ-205 / AC-206）。
        guard safeName != NonReadingArchiveTarget.legacyFallbackFileName,
              !safeName.isEmpty else {
            throw .writeFailed("非读书条目不能写入历史未归类文件")
        }
        let targetURL = baseDir
            .appendingPathComponent("\(safeName).md", isDirectory: false)
            .standardizedFileURL

        let basePath = baseDir.path.hasSuffix("/") ? baseDir.path : baseDir.path + "/"
        guard targetURL.path.hasPrefix(basePath), targetURL.lastPathComponent != ".md" else {
            throw .directoryUnavailable(directory)
        }
        return targetURL
    }

    private func coordinatedRead(from url: URL) throws(NoteStorageError) -> String {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var readResult: Result<String, NoteStorageError> = .failure(.readFailed("未能读取文件"))

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { actualURL in
            do {
                let text = try String(contentsOf: actualURL, encoding: .utf8)
                readResult = .success(text)
            } catch {
                readResult = .failure(.readFailed(error.localizedDescription))
            }
        }

        if let coordinationError {
            throw .readFailed(coordinationError.localizedDescription)
        }
        return try readResult.get()
    }

    private func coordinatedAtomicWrite(_ content: String, to url: URL) throws(NoteStorageError) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var writeResult: Result<Void, NoteStorageError> = .failure(.writeFailed("未能写入文件"))

        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { actualURL in
            do {
                try content.write(to: actualURL, atomically: true, encoding: .utf8)
                writeResult = .success(())
            } catch {
                writeResult = .failure(.writeFailed(error.localizedDescription))
            }
        }

        if let coordinationError {
            throw .writeFailed(coordinationError.localizedDescription)
        }
        try writeResult.get()
    }
}
