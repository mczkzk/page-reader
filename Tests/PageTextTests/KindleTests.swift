import Foundation
import Testing
@testable import PageText

/// A line as Vision gives it: heights differ from line to line although the letters do not.
private func line(_ text: String, _ row: Int, left: Double = 100, right: Double = 1700, height: Double? = nil) -> SeenLine {
    let height = height ?? [28, 36, 24, 33][row % 4]
    return SeenLine(text: text, left: left, top: 100 + Double(row) * 40 - height / 2, width: right - left, height: height)
}
private func page(_ lines: SeenLine...) -> SeenPage { SeenPage(width: 1800, lines: lines) }

@Test func paragraphsComeFromIndentsAndNotFromUnevenLineHeights() {
    let read = page(
        line("One long paragraph goes on over several lines of", 0, left: 150),
        line("the page. Its lines end at the edge of the page.", 1),
        line("Even a sentence that ends at the very edge there.", 2),
        line("does not end it, and a bro-", 3),
        line("ken word is put back together at the end.", 4),
        line("Only the indent says that this line begins a new", 5, left: 150),
        line("paragraph of the book.", 6, right: 600)).paragraphs
    #expect(read.count == 2)
    #expect(read[0].contains("and a broken word is put back"))
    #expect(read[1] == "Only the indent says that this line begins a new paragraph of the book.")
}

@Test func aListKeepsItsItemsApartAndWhole() {
    #expect(page(
        line("A SAMPLE BOOK: VOLUME 2", 0, left: 700, right: 1100, height: 18),
        line("• The first item is long enough to need a second", 4, left: 120),
        line("line, which stands under its words.", 5, left: 150, right: 900),
        line("The bullet of this item was not read, and it goes", 6, left: 125),
        line("on as well.", 7, left: 150, right: 350),
        line("• A short one", 8, left: 120, right: 400),
        line("Text right after the list, which fills its line and", 9),
        line("ends on the next.", 10, right: 450),
        line("A heading", 11, right: 300),
        line("The text under the heading, with no wider gap there", 12),
        line("than anywhere else.", 13, right: 500)).paragraphs == [
            "• The first item is long enough to need a second line, which stands under its words.",
            "The bullet of this item was not read, and it goes on as well.",
            "• A short one",
            "Text right after the list, which fills its line and ends on the next.",
            "A heading",
            "The text under the heading, with no wider gap there than anywhere else.",
        ])
}

@Test func aLineInTwoPiecesStaysOneAndKindlesOwnWordsAreLeftOut() {
    let read = page(
        line("which most readers would notice. It removed", 0),
        line("and the", 1, left: 1210),
        line("almost all of it,", 1, right: 1200),
        line("implementation needed fewer lines.", 2, right: 900),
        line("Page 12 of 300 • 4%", 20, left: 800, right: 1000),
        line("Location 1,234", 21, right: 300))
    #expect(read.paragraphs == ["which most readers would notice. It removed almost all of it, and the implementation needed fewer lines."])
    #expect(read.position == .init(unit: .page, number: 12))
    #expect(page(line("Location 1,234", 21)).position == .init(unit: .location, number: 1234))
    #expect(page(line("Page 12 tells more about it", 21)).position == nil)
}

@Test func twoColumnsAreReadOneAfterTheOther() {
    #expect(page(
        line("The left column has a first line", 0, right: 850),
        line("the words of the right column", 0, left: 950),
        line("and a second one, and its last", 1, right: 850),
        line("finish that sentence. The rest", 1, left: 950),
        line("sentence goes on at the top.", 2, right: 840),
        line("follows below, line after line", 2, left: 950),
        line("This one has no end yet but", 3, right: 850),
        line("until the page is over.", 3, left: 950, right: 1300)).paragraphs == [
            "The left column has a first line and a second one, and its last sentence goes on at the top. This one has no end yet but "
                + "the words of the right column finish that sentence. The rest follows below, line after line until the page is over.",
        ])
    #expect(page().paragraphs.isEmpty)
}

@Test func aSentenceThatRunsOverIsMadeWholeOnBothPages() {
    let first = ReadPage(page(line("This page is finished here. But the idea sheds some", 0)))
    let second = ReadPage(page(line("light on the design. A new sentence follows it.", 0, right: 900), line("The end of the sec-", 5)))
    let third = ReadPage(page(line("Here a page begins with a capital.", 0)))
    var edges = PageEdges()
    #expect(edges.whole(first).texts == first.texts)
    edges.turned(from: first, to: second)
    #expect(edges.whole(second) == WholePage(texts: ["But the idea sheds some light on the design. A new sentence follows it.", "The end of the sec-"], fromPrevious: true))
    // Back again: known to come before, although Kindle does not say so.
    edges.turned(from: second, to: first)
    #expect(edges.whole(first) == WholePage(texts: ["This page is finished here. But the idea sheds some light on the design."], intoNext: true))
    // A capital may as well begin something new.
    edges.turned(from: second, to: third)
    #expect(edges.whole(third).texts == third.texts)
}

@Test func pagesAreJoinedInTheOrderKindleGivesAndNotAcrossAJump() {
    func at(_ number: Int, _ text: String) -> ReadPage { ReadPage(page(line(text, 0), line("Page \(number) of 300 • 4%", 25, right: 500))) }
    let eleven = "goes on from page ten. This one runs over to", twelve = "the page after it. That one runs over to"
    var edges = PageEdges()
    edges.turned(from: at(12, twelve), to: at(11, eleven))
    #expect(edges.whole(at(11, eleven)).texts == ["\(eleven) the page after it."])
    #expect(edges.whole(at(12, twelve)).texts == ["This one runs over to \(twelve)"])
    edges.turned(from: at(12, twelve), to: at(80, "another chapter is here."))
    #expect(edges.whole(at(80, "another chapter is here.")).texts == ["another chapter is here."])
}

@Test func aMenuOverThePageIsStillTheSamePage() {
    let text = line("A long enough sentence that fills the only line of this page.", 5)
    let shown = ReadPage(page(text))
    #expect(ReadPage(page(line("Aa Search", 0, left: 1500), text)).isSame(as: shown))
    #expect(!ReadPage(page(line("Quite another sentence that fills the only line.", 5))).isSame(as: shown))
}

@Test func kindlesEnglishIsNotSaved() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let memory = try KindleMemory(path: folder.appending(path: "k.db").path, copying: nil)
    try memory.keep(["古い"], of: "The first page, has one.", model: "m")
    try memory.keep(["訳"], of: "The first page, has one.", model: "m")
    // Its marks were read differently this time.
    #expect(try memory.recall("The first page has  one") == ["訳"])
    #expect(try memory.recall("The second page has one") == nil)
    #expect(try memory.db.rows("SELECT count(*) FROM paragraphs WHERE lower(fingerprint || model || translations) LIKE '%first%'")[0][0] == "0")
    // The same fingerprint as PDF Reader's, or nothing saved there would be found.
    #expect(try memory.db.rows("SELECT fingerprint FROM paragraphs")[0][0] == "2133d647ac8ff4727b1226432266d29a3aee641889c6be4e0ace7a8de2477c33")
}

@Test func aTurnIsToldOnceAfterItCameToRest() {
    let width = 600, height = 400
    // Rows of pixels are often padded.
    let stride = width * 4 + 32
    func picture(_ darkRows: Int) -> Sketch {
        var pixels = [UInt8](repeating: 255, count: stride * height)
        for i in 0..<stride * darkRows { pixels[i] = 0 }
        return pixels.withUnsafeBytes { Sketch($0, width: width, height: height, stride: stride) }
    }
    var turns = Turns()
    // `nil`: word that nothing changed, which also means it came to rest.
    let shown: [Int?] = [0, 0, 100, 200, 200, 200, 300, nil, nil, 302, 302]
    var told: [Bool] = []
    for rows in shown { told.append(turns.next(rows.map(picture))) }
    #expect(told == [false, false, false, false, true, false, false, true, false, false, false], "and a tiny change at the end is no turn")
    #expect([UInt8](repeating: 9, count: 400).withUnsafeBytes { Sketch($0, width: 10, height: 10, stride: 40) }.spots.count == Sketch.columns * Sketch.rows)
}
