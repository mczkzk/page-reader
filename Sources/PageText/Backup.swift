import Foundation
import SQLite3

extension Database {
    /// Goes up with every row written through this connection.
    var changes: Int { Int(sqlite3_total_changes64(handle)) }

    /// Makes this database the same as another one, in one step: it is never half of each.
    func become(_ other: Database) throws {
        guard let copying = sqlite3_backup_init(handle, "main", other.handle, "main") else { throw problem() }
        let ended = sqlite3_backup_step(copying, -1)
        guard sqlite3_backup_finish(copying) == SQLITE_OK, ended == SQLITE_DONE else { throw problem() }
    }
}

/// Copies of the library in files, and going back to one.
extension Library {
    /// How many days of automatic backups are kept.
    static let daysKept = 7
    nonisolated(unsafe) private static let automatic = #/page-reader-auto-\d{4}-\d{2}-\d{2}\.db/#

    public static func automaticName(_ day: Date) -> String {
        "page-reader-auto-" + day.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian))) + ".db"
    }

    /// Goes up when something in the library was changed.
    public var changes: Int { db.changes }

    /// Writes a whole copy of the library at `library` to `file`. With a connection of its own, so
    /// that it can work beside the app while a slow disk takes its time.
    public static func export(_ library: String, to file: URL) throws {
        let files = FileManager.default
        guard file.resolvingSymlinksInPath() != URL(fileURLWithPath: library).resolvingSymlinksInPath() else { throw DatabaseError(errorDescription: "使っている本棚そのものには書き出せません。") }
        // Under another name until it is whole, so a disk pulled out halfway never costs the older backup.
        let unfinished = file.appendingPathExtension("unfinished")
        try? files.removeItem(at: unfinished)
        do {
            try Database(path: library, readOnly: true).rows("VACUUM INTO ?", unfinished.path)
            _ = try files.replaceItemAt(file, withItemAt: unfinished)
        } catch {
            try? files.removeItem(at: unfinished)
            throw error
        }
    }

    /// Writes the backup of a day into a folder, over an earlier one of that day, and removes the
    /// oldest ones. Files with other names are left alone.
    public static func backUp(_ library: String, into folder: URL, on day: Date) throws {
        try export(library, to: folder.appendingPathComponent(automaticName(day)))
        let files = FileManager.default
        // The date in the name sorts like the date itself.
        let own = try files.contentsOfDirectory(atPath: folder.path).filter { $0.wholeMatch(of: automatic) != nil }.sorted()
        for name in own.dropLast(daysKept) { try files.removeItem(at: folder.appendingPathComponent(name)) }
    }

    /// A backup that was read and brought up to date on a copy, and has not replaced anything yet.
    public struct Incoming {
        public let books, marks: Int
        /// As the database writes it, in universal time.
        public let lastRead: Date?
        let copy: String

        /// For when it is not wanted after all.
        public func discard() { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: copy + end) } }
    }

    /// Reads a backup of this app or of PDF Reader. The file itself is only read.
    public func look(at backup: URL) throws -> Incoming {
        let copy = path + ".restoring-" + UUID().uuidString
        let incoming = Incoming(books: 0, marks: 0, lastRead: nil, copy: copy)
        do {
            do {
                let source = try Database(path: backup.path, readOnly: true)
                guard try !source.rows("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'documents'").isEmpty else { throw DatabaseError(errorDescription: "") }
                try source.rows("VACUUM INTO ?", copy)
            } catch { throw DatabaseError(errorDescription: "このファイルは、Page Reader や PDF Reader のバックアップではないか、壊れています。") }
            let library = try Library(path: copy, copying: nil)
            // A file may carry the right version number and still lack a table.
            func tables(_ db: Database) throws -> Set<String> { Set(try db.rows("SELECT name FROM sqlite_master WHERE type = 'table'").compactMap { $0[0] }) }
            guard try library.db.rows("PRAGMA quick_check")[0][0] == "ok", try tables(library.db).isSuperset(of: tables(db)) else { throw DatabaseError(errorDescription: "このバックアップは壊れているので、戻せません。今の本棚はそのままです。") }
            func count(_ sql: String) throws -> Int { Int(try library.db.rows(sql)[0][0] ?? "") ?? 0 }
            let read = try library.db.rows("SELECT MAX(last_read_at) FROM reading_progress")[0][0]
            return Incoming(books: try count("SELECT COUNT(*) FROM documents"), marks: try count("SELECT (SELECT COUNT(*) FROM annotations) + (SELECT COUNT(*) FROM bookmarks)"),
                            lastRead: read.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }, copy: copy)
        } catch {
            incoming.discard()
            throw error
        }
    }

    /// Replaces the library. Gives the file in which the library is kept as it was just before.
    @discardableResult
    public func restore(_ incoming: Incoming, now: Date = .now) throws -> URL {
        defer { incoming.discard() }
        // Named by the moment: a second restoring must not write over the copy made by the first.
        let kept = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("before-restore-\(Int(now.timeIntervalSince1970)).bak.db")
        try Library.export(path, to: kept)
        try db.become(Database(path: incoming.copy))
        return kept
    }
}
