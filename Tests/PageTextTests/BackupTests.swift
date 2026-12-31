import Foundation
import Testing
@testable import PageText

private func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("backup-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Test func aBackupBringsTheLibraryBack() throws {
    let place = try folder(), library = try Library(path: place.path + "/library.db", copying: nil)
    let book = try library.add(path: "/a.pdf")
    try library.save([Note(expression: "x", meaning: "", explanation: "")], of: book, page: 3, model: "m")
    let file = place.appendingPathComponent("mine.db")
    try Library.export(library.path, to: file)
    try library.remove(book)
    _ = try library.add(path: "/b.pdf")

    let incoming = try library.look(at: file)
    #expect(incoming.books == 1 && incoming.marks == 0)
    #expect(try library.books().map(\.path) == ["/b.pdf"], "nothing is replaced by looking")
    let kept = try library.restore(incoming)
    #expect(try library.books().map(\.path) == ["/a.pdf"])
    #expect(try library.notes(of: book, page: 3)?.count == 1)
    // Written to and opened again, it is a library like any other.
    _ = try library.add(path: "/c.pdf")
    #expect(try Library(path: library.path, copying: nil).books().count == 2)
    // And the way back.
    try library.restore(library.look(at: kept), now: .now + 5)
    #expect(try library.books().map(\.path) == ["/b.pdf"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).filter { $0.contains("restoring") || $0.contains("unfinished") }.isEmpty)
}

@Test func whatIsNoBackupChangesNothing() throws {
    let place = try folder(), library = try Library(path: place.path + "/library.db", copying: nil)
    _ = try library.add(path: "/a.pdf")
    let text = place.appendingPathComponent("text.db"), other = place.appendingPathComponent("other.db"), broken = place.appendingPathComponent("broken.db"), newer = place.appendingPathComponent("newer.db")
    try Data("not a database, only some words that are long enough".utf8).write(to: text)
    try Database(path: other.path).run("CREATE TABLE things (name TEXT)")
    for file in [broken, newer] { try Library.export(library.path, to: file) }
    try Database(path: broken.path).run("DROP TABLE annotations")
    try Database(path: newer.path).run("PRAGMA user_version = 99")
    for file in [text, other, broken, newer, place.appendingPathComponent("none.db")] {
        #expect(throws: DatabaseError.self, "\(file.lastPathComponent)") { try library.look(at: file) }
    }
    #expect(try library.books().count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.path).filter { $0.contains("restoring") }.isEmpty)
    #expect(throws: DatabaseError.self) { try Library.export(library.path, to: URL(fileURLWithPath: library.path)) }
}

@Test func sevenDaysAreKeptAndOtherFilesLeft() throws {
    let place = try folder(), backups = try folder(), library = try Library(path: place.path + "/library.db", copying: nil)
    for name in ["page-reader-auto-notes.db", "pdf-reader-auto-2020-01-01.db", "mine.db"] { try Data().write(to: backups.appendingPathComponent(name)) }
    let first = Date(timeIntervalSince1970: 1_800_000_000)
    for day in 0..<9 { try Library.backUp(library.path, into: backups, on: first + Double(day) * 86400) }
    try Library.backUp(library.path, into: backups, on: first + 8 * 86400)
    let names = try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted()
    #expect(names.count == 10 && names.contains("mine.db") && names.contains("page-reader-auto-notes.db") && names.contains("pdf-reader-auto-2020-01-01.db"), "\(names)")
    #expect(!names.contains(Library.automaticName(first + 86400)) && names.contains(Library.automaticName(first + 2 * 86400)))
    #expect(Library.automaticName(first).count == "page-reader-auto-2027-01-15.db".count)
    let before = library.changes
    _ = try library.add(path: "/a.pdf")
    #expect(library.changes > before)
}

@Test func aBackupOfPDFReaderIsBroughtUpToDate() throws {
    let place = try folder(), library = try Library(path: place.path + "/library.db", copying: nil), old = place.appendingPathComponent("pdf-reader-auto-2026-12-20.db")
    do {
        let db = try Database(path: old.path)
        try db.run(version10 + "PRAGMA user_version = 10;")
        try db.run("INSERT INTO documents (file_path, title, page_count) VALUES ('/old.pdf', 'Old', 3)")
    }
    let before = try Data(contentsOf: old)
    try library.restore(library.look(at: old))
    #expect(try library.books().map(\.path) == ["/old.pdf"])
    #expect(try Data(contentsOf: old) == before, "the backup itself is only read")
}
