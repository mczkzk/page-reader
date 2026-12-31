import AppKit
import Foundation
import Testing
@testable import PageText

private func temporary() -> String { NSTemporaryDirectory() + "page-reader-test-\(UUID().uuidString)/library.db" }

@Test func largeNumbersAreWrittenTheJapaneseWay() {
    for (english, japanese) in [
        ("Assume 100 million users and 2.5 billion requests.", "Assume 1億 users and 25億 requests."),
        ("The limit is 250 million rows.", "The limit is 2億5000万 rows."),
        ("It has 1.5 million customers and 20 thousand jobs.", "It has 150万 customers and 2万 jobs."),
        ("Two billion people and a 5-million-dollar bill.", "20億 people and a 500万-dollar bill."),
        ("Between 10 and 20 million, or 5-10 million, or 3 to 4 billion.", "Between 10 and 20 million, or 5-10 million, or 3 to 4 billion."),
        ("Half a million users, 334,000 per second, in 2026.", "Half a million users, 334,000 per second, in 2026."),
    ] { #expect(withJapaneseNumbers(english) == japanese) }
}

@Test func aNumberWithAnotherValueIsNoticed() {
    for (english, japanese) in [
        ("100 million users", "1億人のユーザー"), ("100 million users", "100百万のユーザー"), ("100 million users", "一億人のユーザー"),
        ("100 million users", "100,000,000人のユーザー"), ("100 million users", "100 million のユーザー"), ("one million users", "百万人のユーザー"),
        ("250 million rows", "2億5,000万行"), ("1.5 billion rows", "15億行"), ("334,000 updates", "33万4000回の更新"),
        ("12,000 updates", "1万2千回の更新"), ("from 1 million to 100 million", "100万から1億"), ("twice in 10 years, in 2026", "十年で二度"),
    ] { #expect(numbersAgree(english, japanese), "\(english) / \(japanese)") }
    for (english, japanese) in [
        ("100 million users", "1000万人のユーザー"), ("500 million photos", "50億枚の写真"), ("from 1 million to 100 million", "100万件から1000万件"),
        ("334,000 updates", "33,400回の更新"), ("one million users", "多くのユーザー"),
    ] { #expect(!numbersAgree(english, japanese), "\(english) / \(japanese)") }
}

@Test func theLanguageOfABookIsTold() {
    #expect(isJapanese("これは API の設計についての本です。"))
    #expect(!isJapanese("The word 猫 means cat, and ねこ too, in this long English sentence."))
    #expect(pagesToSample(3) == [1, 2, 3])
    #expect(pagesToSample(240).count == 12)
    let japanese = "この本では、画面の作り方を最初から順番に、ひとつずつていねいに説明していきます。"
    #expect(isJapaneseBook([japanese, japanese, "let x = 1", ""]))
    #expect(!isJapaneseBook(["All of it is English.", "And so is this.", japanese]))
    #expect(!isJapaneseBook(["", ""]))
}

@Test func aBookIsKeptWithItsPositionAndTranslations() throws {
    let path = temporary()
    var library = try Library(path: path, copying: nil)
    let book = try library.add(path: "/books/one.pdf")
    #expect(try library.add(path: "/books/one.pdf") == book)
    #expect(try library.position(in: book) == nil)
    let position = Library.Position(page: 7, scroll: 0.25, zoom: 1.5, fits: false, arrangement: .spread)
    try library.save(position, in: book, pageCount: 10)
    try library.save(.init(text: "猫。", model: "macOS"), of: "A  cat\nsleeps.", in: book, page: 7)
    try library.describe(book, title: "One", author: nil, pageCount: 10, language: .english)

    library = try Library(path: path, copying: nil)
    #expect(try library.position(in: book) == position)
    #expect(try library.books().map(\.title) == ["One"])
    #expect(abs(try library.books()[0].progress! - 0.625) < 1e-9)
    #expect(try library.translations(of: book, page: 7)[sentenceKey("A cat sleeps.")]?.text == "猫。")
    try library.forgetTranslations(of: book, page: 7)
    #expect(try library.translations(of: book, page: 7).isEmpty)

    let other = try library.add(path: "/books/two.pdf")
    #expect(try library.books().map(\.id) == [book, other], "a book never read comes after one that was")
    #expect(throws: DatabaseError.self) { try library.move(other, to: "/books/one.pdf") }
    try library.move(book, to: "/moved/one.pdf")
    #expect(try library.position(in: book) == position)
    try library.save(.init(text: "猫。", model: "macOS"), of: "A cat.", in: book, page: 1)
    try library.remove(book)
    #expect(try library.translations(of: book, page: 1).isEmpty && library.position(in: book) == nil)
}

@Test func theLibraryOfPDFReaderIsCopiedAndLeftAlone() throws {
    let old = temporary(), new = temporary()
    try FileManager.default.createDirectory(atPath: (old as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    // As PDF Reader leaves it: version 10, translations by page.
    let db = try Database(path: old)
    try db.run(version10)
    try db.run("""
        PRAGMA user_version = 10;
        INSERT INTO documents (id, file_path, title, page_count) VALUES (4, '/b.pdf', 'B', 3);
        INSERT INTO annotations (document_id, page_number, kind, color, data) VALUES (4, 2, 'note', 'yellow', '{"x":1,"y":2}');
        INSERT INTO page_translations (document_id, page_number, model, data) VALUES
            (4, 2, 'qwen3:8b', '{"paragraphs":[{"sentences":[{"start":0,"end":5,"source":"The ﬁrst cat.","translation":"最初の猫。"}]},{"sentences":[{"start":6,"end":9,"source":"Two.","translation":"二。"}]}],"notes":[{"expression":"first","meaning":"最初の","explanation":"","start":4,"end":9}]}'),
            (4, 3, 'qwen3:8b', '{"paragraphs":[],"alreadyJapanese":true}');
        """)
    let library = try Library(path: new, copying: old)
    #expect(try library.books().map(\.id) == [4])
    #expect(try library.translations(of: 4, page: 2) == [sentenceKey("The first cat."): .init(text: "最初の猫。", model: "qwen3:8b"), "Two.": .init(text: "二。", model: "qwen3:8b")])
    #expect(try library.notes(of: 4, page: 2) == nil, "those of PDF Reader are not used")
    #expect(try Database(path: new).rows("SELECT count(*) FROM annotations")[0][0] == "1")
    try library.remove(4)
    #expect(try db.rows("SELECT count(*) FROM documents")[0][0] == "1")
    #expect(try db.rows("PRAGMA user_version")[0][0] == "10")
    // Not copied again over what the reader did since.
    #expect(try Library(path: new, copying: old).books().isEmpty)
}


@Test func marksAreKeptAsPDFReaderKeepsThem() throws {
    let library = try Library(path: temporary(), copying: nil)
    let book = try library.add(path: "/b.pdf")
    try library.db.rows("INSERT INTO annotations (document_id, page_number, kind, color, data, text) VALUES (?, 4, 'highlight', '#facc15', '{\"rects\":[{\"height\":13.5,\"width\":446.48,\"x\":71.95,\"y\":204.07}]}', 'words')", book)
    let old = try library.marks(in: book)[0]
    #expect(old.shape == .highlight([CGRect(x: 71.95, y: 204.07, width: 446.48, height: 13.5)], comment: nil) && old.text == "words")

    let shapes: [Mark.Shape] = [.highlight([CGRect(x: 1, y: 2, width: 3, height: 4)], comment: "なるほど"), .ink([CGPoint(x: 1.5, y: 2), CGPoint(x: 3, y: 4)], width: 2), .note(CGPoint(x: 5, y: 6))]
    let added = try shapes.map { try library.add(Mark(page: 2, color: "#dc2626", shape: $0, text: "t"), to: book) }
    #expect(try library.marks(in: book) == [old] + added)
    #expect(try library.db.rows("SELECT data FROM annotations WHERE kind = 'note'")[0][0]?.contains("\"x\":5") == true)

    var changed = added[0]
    (changed.color, changed.shape) = ("#4ade80", .highlight([CGRect(x: 1, y: 2, width: 3, height: 4)], comment: nil))
    try library.update(changed)
    try library.delete(added[1])
    #expect(try library.marks(in: book) == [old, changed, added[2]])
    // Undone: with the id it had, although others were added since.
    _ = try library.add(Mark(page: 1, color: "#111827", shape: .note(.zero)), to: book)
    #expect(try library.add(added[1], to: book) == added[1])

    try library.setBookmark(true, page: 9, in: book)
    try library.setBookmark(true, page: 3, in: book)
    try library.setBookmark(true, page: 3, in: book)
    #expect(try library.bookmarks(in: book) == [3, 9])
    try library.setBookmark(false, page: 9, in: book)
    #expect(try library.bookmarks(in: book) == [3])
    try library.remove(book)
    #expect(try library.marks(in: book).isEmpty && library.bookmarks(in: book).isEmpty)
}

@Test func aPointTouchesAMark() {
    let line = Mark(page: 1, color: "", shape: .ink([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], width: 2))
    #expect(line.touches(CGPoint(x: 50, y: 4), slack: 4))
    #expect(!line.touches(CGPoint(x: 50, y: 6), slack: 4))
    #expect(!line.touches(CGPoint(x: 110, y: 0), slack: 4))
    #expect(Mark(page: 1, color: "", shape: .ink([CGPoint(x: 5, y: 5)], width: 2)).touches(CGPoint(x: 6, y: 5), slack: 1), "a dot")
    #expect(Mark(page: 1, color: "", shape: .note(CGPoint(x: 10, y: 10))).touches(CGPoint(x: 27, y: 27), slack: 0))
}

@Test func wordsAreFoundHoweverThePageHasThem() {
    func found(_ query: String, in text: String) -> [String] { SearchText(text).ranges(of: SearchText(query)).map { (text as NSString).substring(with: $0) } }
    #expect(found("load balancer", in: "A Load\nBalancer and a load  balancer.") == ["Load\nBalancer", "load  balancer"])
    #expect(found("information", in: "All the infor-\nmation is here.") == ["infor-\nmation"])
    #expect(found("well-known", in: "A well-known one.") == ["well-known"])
    #expect(found("API", in: "ＡＰＩ と api") == ["ＡＰＩ", "api"])
    #expect(found("first", in: "The ﬁrst one") == ["ﬁrst"])
    #expect(found("設計方法", in: "この設計\n方法は、設 計 方 法") == ["設計\n方法", "設 計 方 法"])
    #expect(found("ガイド", in: "ｶﾞｲﾄﾞ ガイド").last == "ガイド")
    // Not over the end of a word: that would find words that are not there.
    #expect(found("there", in: "Put the red one here.").isEmpty)
    #expect(found("aa", in: "aaaa") == ["aa", "aa"])
    #expect(found("猫", in: "🐈‍⬛と猫") == ["猫"])
    #expect(found(" ", in: "a b").isEmpty)
}

@Test func thePlaceTellsTheChapter() {
    func chapter(_ id: Int, _ page: Int, _ top: Double) -> Chapter { Chapter(id: id, title: "\(id)", page: page, top: top, depth: 0, parents: [], hasParts: false) }
    let chapters = [chapter(0, 3, 0), chapter(1, 10, 50), chapter(2, 10, 400), chapter(3, 25, 0)]
    func at(_ page: Int, _ top: Double) -> Int? { PageText.chapter(at: page, top: top, in: chapters)?.id }
    #expect(at(1, 700) == nil)
    #expect(at(10, 0) == 0)
    #expect(at(10, 50) == 1)
    #expect(at(10, 399) == 2)
    #expect(at(24, 0) == 2)
    #expect(at(400, 0) == 3)
}

@Test func theWordsAroundAreWhole() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pdf")
    defer { try? FileManager.default.removeItem(at: url) }
    var box = CGRect(x: 0, y: 0, width: 600, height: 200)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x: 20, y: 100)
    let words = NSAttributedString(string: "Every gardener in the northern village waters the tomatoes early in the morning.", attributes: [.font: NSFont.systemFont(ofSize: 12)])
    CTLineDraw(CTLineCreateWithAttributedString(words), context)
    context.endPDFPage()
    context.closePDF()
    let hits = await BookSearch(url: url).hits("TOMATOES", onPages: 1..<2)
    #expect(hits.map(\.match) == ["tomatoes"])
    #expect(hits.first?.before.hasPrefix("village") == true || hits.first?.before.hasPrefix("northern") == true, "\(hits.first?.before ?? "")")
}
