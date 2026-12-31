import Foundation
import SQLite3

public struct DatabaseError: LocalizedError {
    public let errorDescription: String?
}

/// The few things needed of SQLite. Values go in and come out as text, numbers or nothing.
final class Database {
    private var handle: OpaquePointer?

    init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else { throw problem() }
        sqlite3_busy_timeout(handle, 5000)
        if !readOnly { try run("PRAGMA foreign_keys = ON"); try rows("PRAGMA journal_mode = WAL") }
    }

    deinit { sqlite3_close_v2(handle) }

    /// Several statements without values, for making tables.
    func run(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw problem() }
    }

    @discardableResult
    func rows(_ sql: String, _ values: Any?...) throws -> [[String?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw problem() }
        defer { sqlite3_finalize(statement) }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            let at = Int32(i + 1)
            switch value {
            case let number as Int: sqlite3_bind_int64(statement, at, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, at, number)
            case let text as String: sqlite3_bind_text(statement, at, text, -1, copied)
            default: sqlite3_bind_null(statement, at)
            }
        }
        var result: [[String?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } })
            case SQLITE_DONE: return result
            default: throw problem()
            }
        }
    }

    func together(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func problem() -> DatabaseError {
        DatabaseError(errorDescription: "本棚のデータを読み書きできませんでした (\(String(cString: sqlite3_errmsg(handle))))。")
    }
}
