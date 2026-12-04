import Foundation

/// 按书归档的本地 Markdown 仓库，支持原子写入与并发安全。
public final class BookNoteRepository: NoteStoring, @unchecked Sendable {
    private let codec: BookMarkdownCodec
    private let lock = NSLock()

    public init(codec: BookMarkdownCodec = BookMarkdownCodec()) {
        self.codec = codec
    }

    public func loadDocument(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> BookNoteDocument? {
        let fileURL = try resolvedFileURL(forBookTitle: title, in: directory)
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let content = try coordinatedRead(from: fileURL)
        let parsed = codec.parse(content, fallbackTitle: title)
        return BookNoteDocument(
            frontmatter: parsed.frontmatter,
            entries: parsed.entries,
            fileURL: fileURL
        )
    }

    public func upsertEntry(
        _ entry: QuickNoteEntry,
        context: ReadingContext,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument {
        let effectiveTitle = context.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "未归类"
            : context.bookTitle
        let fileURL = try resolvedFileURL(forBookTitle: effectiveTitle, in: directory)

        // 空条目保护：不创建新文件，不追加垃圾条目
        if entry.isEmpty {
            if let existing = try loadDocument(forBookTitle: effectiveTitle, in: directory) {
                return existing
            }
            return BookNoteDocument(
                frontmatter: BookFrontmatter(book: effectiveTitle, sourceURL: context.sourceURL),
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
            parsed = codec.parse(existingContent, fallbackTitle: effectiveTitle)
        } else {
            parsed = BookMarkdownCodec.ParsedFile(
                frontmatter: BookFrontmatter(
                    book: effectiveTitle,
                    author: context.author,
                    sourceURL: context.sourceURL,
                    createdAt: entry.createdAt,
                    updatedAt: Date()
                ),
                extraFrontmatterLines: [],
                segments: []
            )
        }

        parsed = codec.upsert(entry, into: parsed, context: context)
        let output = codec.serialize(parsed)
        try coordinatedAtomicWrite(output, to: fileURL)

        return BookNoteDocument(
            frontmatter: parsed.frontmatter,
            entries: parsed.entries,
            fileURL: fileURL
        )
    }

    public func unorganizedEntries(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> [QuickNoteEntry] {
        guard let doc = try loadDocument(forBookTitle: title, in: directory) else {
            return []
        }
        return doc.entries.filter { $0.status == .raw }
    }

    // MARK: - Private Helpers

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

    private func resolvedFileURL(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> URL {
        let baseDir = directory.standardizedFileURL
        let safeName = FilenameSanitizer.sanitize(title)
        let target = baseDir.appendingPathComponent("\(safeName).md", isDirectory: false).standardizedFileURL

        let basePath = baseDir.path.hasSuffix("/") ? baseDir.path : baseDir.path + "/"
        guard target.path.hasPrefix(basePath) else {
            throw .directoryUnavailable(directory)
        }
        return target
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
