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
