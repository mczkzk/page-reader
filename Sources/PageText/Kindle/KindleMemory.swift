import CryptoKit
import Foundation

/// Translations of paragraphs read from Kindle, so a page is worked on only once.
///
/// In a file of its own and not in the library, because the library is what gets backed up. The
/// English itself is not kept: a fingerprint of it is enough to find its translation again. Losing
/// the file only costs the time to translate again.
public final class KindleMemory {
    public static let pdfReader = Library.pdfReader.replacingOccurrences(of: "library.db", with: "kindle-translations.db")
    /// Beside the library, also when a check has one of its own.
    public static var standard: String { URL(fileURLWithPath: Library.standard).deletingLastPathComponent().appending(path: "kindle-translations.db").path }

    let db: Database

    /// If there is none yet, it begins as a copy of PDF Reader's.
    public init(path: String = KindleMemory.standard, copying old: String? = KindleMemory.pdfReader) throws {
        precondition(path != KindleMemory.pdfReader, "PDF Reader's own file is only copied")
        try Library.copyOnce(old, to: path)
        db = try Database(path: path)
        // As PDF Reader makes them. The notes wait there for when this app shows them.
        for (table, content) in [("paragraphs", "translations"), ("notes", "notes")] {
            try db.run("CREATE TABLE IF NOT EXISTS \(table) (fingerprint TEXT PRIMARY KEY, model TEXT NOT NULL, \(content) TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')))")
        }
    }

    private func fingerprint(_ paragraph: String) -> String { SHA256.hash(data: Data(letters(of: paragraph).utf8)).map { String(format: "%02x", $0) }.joined() }

    /// The translations of a paragraph, one per sentence, or `nil` if it is not known.
    public func recall(_ paragraph: String) throws -> [String]? {
        // Something unreadable is as good as nothing: it is translated again and replaced.
        try db.rows("SELECT translations FROM paragraphs WHERE fingerprint = ?", fingerprint(paragraph)).first?[0].flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }
    }

    public func keep(_ translations: [String], of paragraph: String, model: String) throws {
        try db.rows("INSERT OR REPLACE INTO paragraphs (fingerprint, model, translations) VALUES (?, ?, ?)", fingerprint(paragraph), model, String(decoding: JSONEncoder().encode(translations), as: UTF8.self))
    }
}
