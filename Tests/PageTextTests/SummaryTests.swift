import Testing
@testable import PageText

@Test func aChapterIsTheOutermostEntryUnlessThatIsLong() {
    func entry(_ id: Int, _ page: Int, _ parents: [Int], _ hasParts: Bool) -> Chapter { Chapter(id: id, title: "\(id)", page: page, top: 0, depth: parents.count, parents: parents, hasParts: hasParts) }
    let chapters = [entry(0, 1, [], false), entry(1, 5, [], true), entry(2, 8, [1], false), entry(3, 40, [], true), entry(4, 45, [3], true), entry(5, 50, [3, 4], false), entry(6, 80, [3], false)]
    func pages(_ id: Int) -> [Int] { let pages = chapterPages(around: chapters[id], in: chapters, pageCount: 200); return [pages.first, pages.last] }
    #expect(pages(0) == [1, 4])
    #expect(pages(1) == [5, 39] && pages(2) == [5, 39], "a part of a short chapter belongs to it")
    #expect(pages(3) == [40, 44], "the opening pages of a long part")
    #expect(pages(4) == [45, 79] && pages(5) == [45, 79])
    #expect(pages(6) == [80, 200], "a long chapter without parts stays whole")
}

@Test func aChapterIsReadInPieces() {
    #expect(SummaryWork.pieces(of: ["aaa", " ", "bbb", "cccc"], size: 8) == ["aaa\n\nbbb", "cccc"])
    #expect(SummaryWork.pieces(of: [String(repeating: "x", count: 25)], size: 10).map(\.count) == [10, 10, 5], "nothing of a long page is left out")
    #expect(SummaryWork(title: "", pages: ["Title page"]) == nil)
    let english = String(repeating: "word ", count: 4000), japanese = String(repeating: "本を読む。", count: 4000)
    #expect(SummaryWork(title: "", pages: [english])!.pieces.count == 2)
    #expect(SummaryWork(title: "", pages: [japanese])!.pieces.count == 5)
}
