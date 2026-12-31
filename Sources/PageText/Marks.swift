import Foundation

/// Something the reader put on a page: a highlight, a pen stroke or a sticky note.
/// Places are in page points from the top left of the page, so marks stay put at any zoom.
/// Saved in the same form as PDF Reader does.
public struct Mark: Identifiable, Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        /// `comment`: what the reader wrote about the highlighted words.
        case highlight([CGRect], comment: String?)
        case ink([CGPoint], width: Double)
        /// The top left corner of the note.
        case note(CGPoint)
    }

    /// 0 until it is saved.
    public var id = 0
    public let page: Int
    public var color: String
    public var shape: Shape
    /// The highlighted words, or what the note says.
    public var text: String?
    var created: String?

    public init(page: Int, color: String, shape: Shape, text: String? = nil) {
        (self.page, self.color, self.shape, self.text) = (page, color, shape, text)
    }

    public static let noteSize = 18.0

    /// How far down its page it begins.
    public var top: Double {
        switch shape {
        case .highlight(let boxes, _): Double(boxes.map(\.minY).min() ?? 0)
        case .ink(let points, _): Double(points.map(\.y).min() ?? 0)
        case .note(let corner): Double(corner.y)
        }
    }

    /// Whether a point touches it, with `slack` points around it.
    public func touches(_ point: CGPoint, slack: Double) -> Bool {
        switch shape {
        case .highlight(let boxes, _): return boxes.contains { $0.insetBy(dx: -slack, dy: -slack).contains(point) }
        case .note(let corner): return CGRect(origin: corner, size: CGSize(width: Self.noteSize, height: Self.noteSize)).insetBy(dx: -slack, dy: -slack).contains(point)
        case .ink(let points, let width):
            guard let first = points.first else { return false }
            return zip(points, points.dropFirst() + [points.last ?? first]).contains { distance(point, $0, $1) <= width / 2 + slack }
        }
    }
}

private func distance(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
    let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
    // Where along the line the closest point lies, from 0 (start) to 1 (end).
    let t = length == 0 ? 0 : min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / length, 0), 1)
    return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
}

private struct Saved: Codable {
    struct Box: Codable { let x, y, width, height: Double }
    var rects: [Box]?, comment: String?
    var width: Double?, points: [[Double]]?
    var x: Double?, y: Double?
}

private func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

extension Mark.Shape {
    var kind: String {
        switch self {
        case .highlight: "highlight"
        case .ink: "ink"
        case .note: "note"
        }
    }

    func json() throws -> String {
        var saved = Saved()
        switch self {
        case .highlight(let boxes, let comment):
            saved.rects = boxes.map { .init(x: rounded($0.minX), y: rounded($0.minY), width: rounded($0.width), height: rounded($0.height)) }
            saved.comment = comment
        case .ink(let points, let width): (saved.points, saved.width) = (points.map { [rounded($0.x), rounded($0.y)] }, width)
        case .note(let corner): (saved.x, saved.y) = (rounded(corner.x), rounded(corner.y))
        }
        return String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
    }

    init?(kind: String, json: String) {
        guard let saved = try? JSONDecoder().decode(Saved.self, from: Data(json.utf8)) else { return nil }
        switch kind {
        case "highlight": self = .highlight((saved.rects ?? []).map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }, comment: saved.comment)
        case "ink": self = .ink((saved.points ?? []).filter { $0.count == 2 }.map { CGPoint(x: $0[0], y: $0[1]) }, width: saved.width ?? 2)
        case "note": self = .note(CGPoint(x: saved.x ?? 0, y: saved.y ?? 0))
        default: return nil
        }
    }
}

extension Library {
    /// In reading order.
    public func marks(in book: Int) throws -> [Mark] {
        try db.rows("SELECT id, page_number, kind, color, data, text, created_at FROM annotations WHERE document_id = ? ORDER BY id", book).compactMap { row in
            guard let shape = Mark.Shape(kind: row[2]!, json: row[4]!) else { return nil }
            var mark = Mark(page: Int(row[1]!)!, color: row[3]!, shape: shape, text: row[5])
            (mark.id, mark.created) = (Int(row[0]!)!, row[6])
            return mark
        }
    }

    /// Returns it with its id. One that was deleted comes back with the id it had, so that what
    /// the reader can still undo keeps pointing at it.
    public func add(_ mark: Mark, to book: Int) throws -> Mark {
        let json = try mark.shape.json()
        let id = try db.rows("""
            INSERT INTO annotations (id, document_id, page_number, kind, color, data, text, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, COALESCE(?, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))) RETURNING id, created_at
            """, mark.id == 0 ? nil : mark.id, book, mark.page, mark.shape.kind, mark.color, json, mark.text, mark.created)[0]
        var added = mark
        (added.id, added.created) = (Int(id[0]!)!, id[1])
        // As it will be read back: places are rounded when saved.
        added.shape = Mark.Shape(kind: mark.shape.kind, json: json) ?? mark.shape
        return added
    }

    public func update(_ mark: Mark) throws {
        try db.rows("UPDATE annotations SET color = ?, data = ?, text = ?, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?", mark.color, try mark.shape.json(), mark.text, mark.id)
    }

    public func delete(_ mark: Mark) throws { try db.rows("DELETE FROM annotations WHERE id = ?", mark.id) }

    /// The numbers of the pages with a bookmark.
    public func bookmarks(in book: Int) throws -> [Int] {
        try db.rows("SELECT page_number FROM bookmarks WHERE document_id = ? ORDER BY page_number", book).map { Int($0[0]!)! }
    }

    public func setBookmark(_ on: Bool, page: Int, in book: Int) throws {
        try db.rows(on ? "INSERT OR IGNORE INTO bookmarks (document_id, page_number) VALUES (?, ?)" : "DELETE FROM bookmarks WHERE document_id = ? AND page_number = ?", book, page)
    }
}
