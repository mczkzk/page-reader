import Foundation
import SQLite3

/// The library of the current app (PDF Reader). Only ever opened for reading.
public final class Library {
    public struct Book: Identifiable, Hashable, Sendable {
        public let id: Int
        public let path: String
        public let title: String
        public let isJapanese: Bool
    }

    private var db: OpaquePointer?

    public init?() {
        let path = NSHomeDirectory() + "/Library/Application Support/io.github.mczkzk.pdf-reader/library.db"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        // The app may be writing just now.
        sqlite3_busy_timeout(db, 5000)
    }

    deinit { sqlite3_close(db) }

    public func books() -> [Book] {
        rows("SELECT id, file_path, title, coalesce(language, '') FROM documents ORDER BY updated_at DESC").map {
            Book(id: Int($0[0])!, path: $0[1], title: $0[2], isJapanese: $0[3] == "japanese")
        }
    }

    /// The sentences the current app saved, by page number.
    public func savedSentences(of book: Int) -> [Int: [[String]]] {
        struct Saved: Decodable {
            struct Paragraph: Decodable { let sentences: [Sentence] }
            struct Sentence: Decodable { let source: String }
            let paragraphs: [Paragraph]
        }
        var pages: [Int: [[String]]] = [:]
        for row in rows("SELECT page_number, data FROM page_translations WHERE document_id = \(book)") {
            guard let saved = try? JSONDecoder().decode(Saved.self, from: Data(row[1].utf8)), !saved.paragraphs.isEmpty else { continue }
            pages[Int(row[0])!] = saved.paragraphs.map { $0.sentences.map(\.source) }
        }
        return pages
    }

    private func rows(_ sql: String) -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            NSLog("The library could not be read: %@", String(cString: sqlite3_errmsg(db)))
            return []
        }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "" })
        }
        return result
    }
}
