import Foundation

public enum NoteStorageError: Error, Equatable, Sendable {
    case directoryUnavailable(URL)
    case readFailed(String)
    case writeFailed(String)
}

public protocol NoteStoring: Sendable {
    func loadDocument(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> BookNoteDocument?
    func upsertEntry(_ entry: QuickNoteEntry, context: ReadingContext, in directory: URL) throws(NoteStorageError) -> BookNoteDocument
    func unorganizedEntries(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> [QuickNoteEntry]
}
