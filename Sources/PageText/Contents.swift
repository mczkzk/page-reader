import Foundation
import PDFKit

/// An entry of the book's table of contents, in the order of the book.
public struct Chapter: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String
    public let page: Int
    /// How far down the page it begins, in page points.
    public let top: Double
    /// 0 for the outermost.
    public let depth: Int
    /// The entries it lies in, outermost first.
    public let parents: [Int]
    public let hasParts: Bool
}

public func contents(of pdf: PDFDocument) -> [Chapter] {
    var chapters: [Chapter] = []
    func add(_ outline: PDFOutline, parents: [Int]) {
        for i in 0..<outline.numberOfChildren {
            guard let child = outline.child(at: i) else { continue }
            let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            guard let page = destination?.page, let title = child.label?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                // A heading that leads nowhere: its parts still do.
                add(child, parents: parents)
                continue
            }
            let y = destination!.point.y, box = page.bounds(for: .cropBox)
            // PDFKit writes "not said" as a huge number.
            let top = y > 0 && y <= box.maxY ? box.maxY - y : 0
            let id = chapters.count
            chapters.append(Chapter(id: id, title: title, page: pdf.index(for: page) + 1, top: top, depth: parents.count, parents: parents, hasParts: child.numberOfChildren > 0))
            add(child, parents: parents + [id])
        }
    }
    if let root = pdf.outlineRoot { add(root, parents: []) }
    return chapters
}

/// The entry a place belongs to: the last one that begins there or before it.
public func chapter(at page: Int, top: Double, in chapters: [Chapter]) -> Chapter? {
    // The contents may list a later page first, so the latest beginning counts, not the last entry.
    // A heading is a little taller than the point its entry leads to.
    chapters.filter { ($0.page, $0.top) <= (page, top + 4) }.max { ($0.page, $0.top, $0.id) < ($1.page, $1.top, $1.id) }
}

/// The pages of one chapter, for its summary.
public struct ChapterPages: Hashable, Sendable {
    public let title: String
    public let first, last: Int
    public init(title: String, first: Int, last: Int) { (self.title, self.first, self.last) = (title, first, last) }
}

/// The chapter an entry lies in: the outermost entry around it, or, where that is a "part" too long
/// to be a chapter, the next one inward. The same pages as in PDF Reader, whose summaries are kept.
public func chapterPages(around entry: Chapter, in chapters: [Chapter], pageCount: Int) -> ChapterPages {
    var last = pageCount, pages = ChapterPages(title: entry.title, first: entry.page, last: entry.page)
    for id in entry.parents + [entry.id] {
        let chapter = chapters[id]
        if let next = chapters.first(where: { $0.id > id && $0.parents == chapter.parents }) { last = next.page - 1 }
        last = max(last, chapter.page)
        pages = ChapterPages(title: chapter.title, first: chapter.page, last: last)
        if last - chapter.page + 1 <= 60 || !chapter.hasParts { return pages }
    }
    // The opening pages of a long part, before its first chapter.
    if let part = chapters.first(where: { $0.parents.last == entry.id }) { return ChapterPages(title: pages.title, first: pages.first, last: max(pages.first, part.page - 1)) }
    return pages
}
