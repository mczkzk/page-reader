import CryptoKit
import Foundation

/// The books, where the reader is in each, and their translations.
/// It begins as a copy of PDF Reader's library, so nothing the reader made there is left behind.
/// The tables are the same up to version 10; PDF Reader's own file is only read, once.
public final class Library {
    public struct Book: Identifiable, Hashable, Sendable {
        public enum Language: String, Sendable { case english, japanese }
        public let id: Int
        public let path: String
        public let title: String
        public let author: String?
        public let pageCount: Int
        public let language: Language?
        /// Said by the reader, not guessed.
        public let isLanguageByReader: Bool
        /// From 0 to 1, `nil` when never opened.
        public let progress: Double?
        /// A picture of the first page, as JPEG.
        public let cover: Data?
        public var fileName: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    }

    /// How the pages are laid out. `spread` is two side by side, like an open book.
    public enum Arrangement: String, CaseIterable, Sendable { case continuous, single, spread }

    public struct Position: Equatable, Sendable {
        public var page: Int
        /// Where the reading line is on the page, from 0 (top) to 1 (bottom).
        public var scroll: Double
        /// 1 is the printed size.
        public var zoom: Double
        /// As large as the window allows, whatever `zoom` was then.
        public var fits: Bool
        public var arrangement: Arrangement
        public init(page: Int, scroll: Double, zoom: Double, fits: Bool, arrangement: Arrangement = .continuous) {
            (self.page, self.scroll, self.zoom, self.fits, self.arrangement) = (page, scroll, zoom, fits, arrangement)
        }
    }

    public struct Translation: Equatable, Sendable {
        public let text: String
        public let model: String
        public init(text: String, model: String) { (self.text, self.model) = (text, model) }
    }

    private static let support = NSHomeDirectory() + "/Library/Application Support/"
    public static let pdfReader = support + "io.github.mczkzk.pdf-reader/library.db"
    /// Only the app the reader reads with has their books. The one for trying things out, and the
    /// tools, have a library of their own, and a check is given one by `LIBRARY`.
    private static var isDaily: Bool { ProcessInfo.processInfo.environment["LIBRARY"] == nil && Bundle.main.bundleIdentifier == "io.github.mczkzk.page-reader" }
    public static var standard: String { ProcessInfo.processInfo.environment["LIBRARY"] ?? support + (isDaily ? "io.github.mczkzk.page-reader" : "io.github.mczkzk.page-reader.dev") + "/library.db" }
    /// What a library that is not there yet begins as.
    public static var beginning: String? { isDaily ? pdfReader : nil }

    let db: Database
    public let path: String

    /// Opens the library at `path`. If there is none yet, it is made from the one at `old`, or empty.
    public init(path: String = Library.standard, copying old: String? = Library.beginning) throws {
        // Opening it here would change it to a version PDF Reader refuses.
        precondition(path != Library.pdfReader, "PDF Reader's own library is only copied")
        try Library.copyOnce(old, to: path)
        self.path = path
        db = try Database(path: path)
        try migrate()
    }

    /// Leaves a file that is there alone, and makes the folder for one that is not.
    static func copyOnce(_ old: String?, to path: String) throws {
        let files = FileManager.default
        if !files.fileExists(atPath: path) {
            try files.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
            if let old, files.fileExists(atPath: old) {
                // Under another name until it is whole, so a copy that broke off is never used.
                let unfinished = path + ".copying-" + UUID().uuidString
                try Database(path: old, readOnly: true).rows("VACUUM INTO ?", unfinished)
                try files.moveItem(atPath: unfinished, toPath: path)
            }
        }
    }

    private func migrate() throws {
        let version = Int(try db.rows("PRAGMA user_version")[0][0] ?? "") ?? 0
        guard [0, 10, 11, 12, 13, 14].contains(version) else {
            throw DatabaseError(errorDescription: version > 14 ? "この本棚は、新しい版の Page Reader で作られています。" : "PDF Reader を最新の版で一度開いてから、もう一度試してください。")
        }
        try db.together {
            if version == 0 { try db.run(version10) }
            if version < 11 {
                // By sentence and not by page: a sentence keeps its translation when the way pages
                // are cut into paragraphs changes, and those of PDF Reader can be used.
                try db.run("""
                    CREATE TABLE sentence_translations (
                        document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE,
                        page_number INTEGER NOT NULL CHECK (page_number >= 1),
                        -- The sentence without its spaces (see sentenceKey).
                        sentence    TEXT    NOT NULL,
                        translation TEXT    NOT NULL,
                        model       TEXT    NOT NULL,
                        created_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                        PRIMARY KEY (document_id, page_number, sentence)
                    );
                    """)
                for row in try db.rows("""
                    SELECT t.document_id, t.page_number, json_extract(s.value, '$.source'), json_extract(s.value, '$.translation'), t.model, t.created_at
                    FROM page_translations t, json_each(t.data, '$.paragraphs') p, json_each(p.value, '$.sentences') s
                    """) {
                    guard let source = row[2], let translation = row[3], !translation.isEmpty else { continue }
                    try db.rows("INSERT OR IGNORE INTO sentence_translations VALUES (?, ?, ?, ?, ?, ?)", Int(row[0]!), Int(row[1]!), sentenceKey(source), translation, row[4], row[5])
                }
                try db.run("PRAGMA user_version = 11")
            }
            if version < 12 {
                // PDF Reader's notes stay where they are, with its translations, and are not used: the
                // AI chose the words itself there, and mostly chose plain ones.
                try db.run("""
                    CREATE TABLE page_notes (
                        document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE,
                        page_number INTEGER NOT NULL CHECK (page_number >= 1),
                        -- [{"expression", "meaning", "explanation"}, ...], empty when nothing was hard.
                        notes       TEXT    NOT NULL CHECK (json_valid(notes)),
                        model       TEXT    NOT NULL,
                        created_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                        PRIMARY KEY (document_id, page_number)
                    );
                    PRAGMA user_version = 12;
                    """)
            }
            if version < 13 {
                // The first notes were single words, without the explanation. They are written again.
                try db.run("DELETE FROM page_notes; PRAGMA user_version = 13")
            }
            if version < 14 {
                // What the reader said about a single page, against what is so for the book.
                try db.run("""
                    CREATE TABLE page_languages (
                        document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE,
                        page_number INTEGER NOT NULL CHECK (page_number >= 1),
                        language    TEXT    NOT NULL CHECK (language IN ('japanese', 'english')),
                        PRIMARY KEY (document_id, page_number)
                    );
                    PRAGMA user_version = 14;
                    """)
            }
        }
    }

    /// Most recently read first, then newest added.
    public func books() throws -> [Book] {
        try db.rows("""
            SELECT d.id, d.file_path, d.title, d.page_count, d.language, p.progress, c.image, d.author, d.language_by_reader
            FROM documents d LEFT JOIN reading_progress p ON p.document_id = d.id LEFT JOIN covers c ON c.document_id = d.id
            ORDER BY p.last_read_at IS NULL, p.last_read_at DESC, d.created_at DESC, d.id DESC
            """).map { row in
            Book(id: Int(row[0]!)!, path: row[1]!, title: row[2]!, author: row[7].flatMap { $0.isEmpty ? nil : $0 }, pageCount: Int(row[3]!)!, language: row[4].flatMap(Book.Language.init), isLanguageByReader: row[8] == "1",
                 progress: row[5].flatMap(Double.init), cover: row[6].flatMap { $0.split(separator: ",").last }.flatMap { Data(base64Encoded: String($0)) })
        }
    }

    /// Adding a file that is there already gives the same book, so its notes stay with it.
    public func add(path: String) throws -> Int {
        let title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        try db.rows("INSERT INTO documents (file_path, title, page_count) VALUES (?, ?, 0) ON CONFLICT (file_path) DO NOTHING", path, title)
        return Int(try db.rows("SELECT id FROM documents WHERE file_path = ?", path)[0][0]!)!
    }

    /// Removes the book and everything saved about it. The PDF itself is not touched.
    public func remove(_ book: Int) throws { try db.rows("DELETE FROM documents WHERE id = ?", book) }

    /// The pages the reader said something else about than what is so for the book.
    public func pageLanguages(of book: Int) throws -> [Int: Book.Language] {
        Dictionary(uniqueKeysWithValues: try db.rows("SELECT page_number, language FROM page_languages WHERE document_id = ?", book).map { (Int($0[0]!)!, Book.Language(rawValue: $0[1]!)!) })
    }

    public func setLanguage(_ language: Book.Language, of book: Int, page: Int) throws {
        try db.rows("INSERT INTO page_languages VALUES (?, ?, ?) ON CONFLICT (document_id, page_number) DO UPDATE SET language = excluded.language", book, page, language.rawValue)
    }

    /// As the reader says, not as it was guessed.
    public func setLanguage(_ language: Book.Language, of book: Int) throws {
        try db.rows("UPDATE documents SET language = ?, language_by_reader = 1, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?", language.rawValue, book)
    }

    /// What is only known once the PDF was opened.
    public func describe(_ book: Int, title: String?, author: String?, pageCount: Int, language: Book.Language) throws {
        try db.rows("""
            UPDATE documents SET title = COALESCE(?, title), author = ?, page_count = ?,
                language = CASE WHEN language_by_reader THEN language ELSE ? END, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
            WHERE id = ?
            """, title, author, pageCount, language.rawValue, book)
    }

    public func setCover(_ jpeg: Data, of book: Int) throws {
        try db.rows("INSERT OR REPLACE INTO covers (document_id, image) VALUES (?, ?)", book, "data:image/jpeg;base64," + jpeg.base64EncodedString())
    }

    /// The notes on a page's hard English, or `nil` if none were written yet.
    public func notes(of book: Int, page: Int) throws -> [Note]? {
        try db.rows("SELECT notes FROM page_notes WHERE document_id = ? AND page_number = ?", book, page).first?[0].flatMap { try? JSONDecoder().decode([Note].self, from: Data($0.utf8)) }
    }

    public func forgetNotes(of book: Int, page: Int) throws { try db.rows("DELETE FROM page_notes WHERE document_id = ? AND page_number = ?", book, page) }

    public func save(_ notes: [Note], of book: Int, page: Int, model: String) throws {
        try db.rows("INSERT OR REPLACE INTO page_notes (document_id, page_number, notes, model) VALUES (?, ?, ?, ?)", book, page, String(decoding: JSONEncoder().encode(notes), as: UTF8.self), model)
    }

    public func summary(of book: Int, _ pages: ChapterPages) throws -> String? {
        try db.rows("SELECT text FROM summaries WHERE document_id = ? AND first_page = ? AND last_page = ?", book, pages.first, pages.last).first?[0]
    }

    public func save(_ summary: String, of book: Int, _ pages: ChapterPages, model: String) throws {
        try db.rows("INSERT OR REPLACE INTO summaries (document_id, first_page, last_page, title, model, text) VALUES (?, ?, ?, ?, ?, ?)", book, pages.first, pages.last, pages.title, model, summary)
    }

    // The fingerprint of the file's bytes tells whether a file chosen for a book that was moved
    // is the same one: its notes would lie on the wrong pages of another.

    public func fingerprint(of book: Int) throws -> String? { try db.rows("SELECT content_hash FROM documents WHERE id = ?", book).first?[0] }
    public func setFingerprint(_ fingerprint: String, of book: Int) throws { try db.rows("UPDATE documents SET content_hash = ? WHERE id = ?", fingerprint, book) }
    public static func fingerprint(path: String) throws -> String {
        SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }

    /// Points a book at a file that was moved, keeping everything about it.
    public func move(_ book: Int, to path: String) throws {
        if let other = try db.rows("SELECT id FROM documents WHERE file_path = ?", path).first?[0], Int(other) != book {
            throw DatabaseError(errorDescription: "そのファイルは、すでに別の本として本棚にあります。")
        }
        try db.together {
            // Page count 0: looked at again when it is opened, as it may be another edition.
            try db.rows("UPDATE documents SET file_path = ?, page_count = 0, content_hash = NULL WHERE id = ?", path, book)
            try db.rows("DELETE FROM covers WHERE document_id = ?", book)
        }
    }

    public func position(in book: Int) throws -> Position? {
        try db.rows("SELECT current_page, scroll_position, zoom_level, zoom_fit, display_mode FROM reading_progress WHERE document_id = ?", book).first.map {
            Position(page: Int($0[0]!)!, scroll: Double($0[1]!)!, zoom: Double($0[2]!)!, fits: $0[3] != nil, arrangement: Arrangement(rawValue: $0[4]!) ?? .continuous)
        }
    }

    /// Also marks the book as read just now.
    public func save(_ position: Position, in book: Int, pageCount: Int) throws {
        let scroll = min(max(position.scroll, 0), 1)
        try db.rows("""
            INSERT INTO reading_progress (document_id, current_page, scroll_position, zoom_level, zoom_fit, display_mode, progress, last_read_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
            ON CONFLICT (document_id) DO UPDATE SET current_page = excluded.current_page, scroll_position = excluded.scroll_position,
                zoom_level = excluded.zoom_level, zoom_fit = excluded.zoom_fit, display_mode = excluded.display_mode, progress = excluded.progress, last_read_at = excluded.last_read_at
            """, book, position.page, scroll, position.zoom, position.fits ? "width" : nil, position.arrangement.rawValue, min(1, (Double(position.page - 1) + scroll) / Double(max(pageCount, 1))))
    }

    /// The saved translations of a page, by `sentenceKey`.
    public func translations(of book: Int, page: Int) throws -> [String: Translation] {
        Dictionary(uniqueKeysWithValues: try db.rows("SELECT sentence, translation, model FROM sentence_translations WHERE document_id = ? AND page_number = ?", book, page).map { ($0[0]!, Translation(text: $0[1]!, model: $0[2]!)) })
    }

    public func save(_ translation: Translation, of sentence: String, in book: Int, page: Int) throws {
        try db.rows("INSERT OR REPLACE INTO sentence_translations (document_id, page_number, sentence, translation, model) VALUES (?, ?, ?, ?, ?)", book, page, sentenceKey(sentence), translation.text, translation.model)
    }

    public func forgetTranslations(of book: Int, page: Int) throws {
        try db.rows("DELETE FROM sentence_translations WHERE document_id = ? AND page_number = ?", book, page)
    }
}

/// The same for a sentence however its lines, spaces and joined letters (ﬁ) were read.
public func sentenceKey(_ sentence: String) -> String {
    sentence.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
}

/// The tables as PDF Reader 0.3.0 has them, for a Mac without it.
let version10 = """
    CREATE TABLE documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT, file_path TEXT NOT NULL UNIQUE, title TEXT NOT NULL, author TEXT,
        page_count INTEGER NOT NULL CHECK (page_count >= 0),
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        content_hash TEXT, language TEXT CHECK (language IN ('japanese', 'english')), language_by_reader INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE annotations (
        id INTEGER PRIMARY KEY AUTOINCREMENT, document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE,
        page_number INTEGER NOT NULL CHECK (page_number >= 1), kind TEXT NOT NULL CHECK (kind IN ('highlight', 'ink', 'note')),
        color TEXT NOT NULL, data TEXT NOT NULL CHECK (json_valid(data)), text TEXT,
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')));
    CREATE INDEX idx_annotations_document_page ON annotations (document_id, page_number);
    CREATE TABLE bookmarks (
        id INTEGER PRIMARY KEY AUTOINCREMENT, document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE,
        page_number INTEGER NOT NULL CHECK (page_number >= 1),
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), UNIQUE (document_id, page_number));
    CREATE TABLE page_translations (
        document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE, page_number INTEGER NOT NULL CHECK (page_number >= 1),
        model TEXT NOT NULL, data TEXT NOT NULL CHECK (json_valid(data)),
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), PRIMARY KEY (document_id, page_number));
    CREATE TABLE summaries (
        document_id INTEGER NOT NULL REFERENCES documents (id) ON DELETE CASCADE, first_page INTEGER NOT NULL CHECK (first_page >= 1),
        last_page INTEGER NOT NULL CHECK (last_page >= first_page), title TEXT NOT NULL, model TEXT NOT NULL, text TEXT NOT NULL,
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')), PRIMARY KEY (document_id, first_page, last_page));
    CREATE TABLE covers (
        document_id INTEGER PRIMARY KEY REFERENCES documents (id) ON DELETE CASCADE, image TEXT NOT NULL,
        created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')));
    CREATE TABLE reading_progress (
        document_id INTEGER PRIMARY KEY REFERENCES documents (id) ON DELETE CASCADE,
        current_page INTEGER NOT NULL DEFAULT 1 CHECK (current_page >= 1),
        scroll_position REAL NOT NULL DEFAULT 0 CHECK (scroll_position BETWEEN 0 AND 1),
        zoom_level REAL NOT NULL DEFAULT 1 CHECK (zoom_level > 0),
        display_mode TEXT NOT NULL DEFAULT 'continuous' CHECK (display_mode IN ('single', 'continuous', 'spread')),
        progress REAL NOT NULL DEFAULT 0 CHECK (progress BETWEEN 0 AND 1), last_read_at TEXT,
        zoom_fit TEXT CHECK (zoom_fit IN ('width', 'page')));
    CREATE INDEX idx_reading_progress_last_read_at ON reading_progress (last_read_at);
    """

/// The order to prepare a book in: from the page being read to the end, then what lies before.
public func pagesAhead(from page: Int, of count: Int) -> [Int] { Array(page...max(page, count)) + Array(1..<max(page, 1)) }
