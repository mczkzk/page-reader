import AppKit
import Observation
import PageText

enum Tool: String, CaseIterable, Identifiable {
    case select, highlight, pen, note, eraser, frame

    var id: Self { self }
    var name: String { ["選択", "マーカー", "ペン", "付箋", "消しゴム", "囲んで聞く"][index] }
    var hint: String { ["文字を選んでコピー", "文字をなぞって色を付ける", "手書き", "ページをクリックして貼る", "印をクリックかなぞって消す", "図や文を囲んで、外部の AI に聞く"][index] }
    var symbol: String { ["cursorarrow", "highlighter", "pencil.tip", "note.text", "eraser", "rectangle.dashed"][index] }
    var key: String { ["v", "h", "p", "n", "e", "c"][index] }
    /// Empty for the tools that leave nothing on the page.
    var colors: [String] {
        switch self {
        case .highlight, .note: ["#facc15", "#4ade80", "#f472b6", "#60a5fa"]
        case .pen: ["#dc2626", "#2563eb", "#111827", "#16a34a"]
        case .select, .eraser, .frame: []
        }
    }
    private var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// The marks and bookmarks of the open book, the tool in hand, and what can be undone.
@MainActor @Observable
final class Marks {
    private enum Change {
        case added(Mark), removed(Mark), changed(from: Mark, to: Mark)
        var id: Int {
            switch self {
            case .added(let mark), .removed(let mark), .changed(let mark, _): mark.id
            }
        }
    }

    /// Oldest first, so later ones lie on top.
    private(set) var all: [Mark] = []
    private(set) var bookmarks: [Int] = []
    var tool = Tool.select
    private var chosen: [Tool: String] = [:]
    private var undoable: [Change] = []
    private var redoable: [Change] = []
    var problem: String?

    @ObservationIgnored private var library: Library?
    @ObservationIgnored private var book = 0

    var canUndo: Bool { !undoable.isEmpty }
    var canRedo: Bool { !redoable.isEmpty }
    var color: String {
        get { chosen[tool] ?? tool.colors.first ?? "#facc15" }
        set { chosen[tool] = newValue }
    }
    var inReadingOrder: [Mark] { all.map { ($0, $0.top) }.sorted { ($0.0.page, $0.1, $0.0.id) < ($1.0.page, $1.1, $1.0.id) }.map(\.0) }

    func open(_ book: Int, in library: Library) {
        close()
        (self.book, self.library) = (book, library)
        attempt {
            all = try library.marks(in: book)
            bookmarks = try library.bookmarks(in: book)
        }
    }

    func close() {
        library = nil
        (all, bookmarks, undoable, redoable, problem) = ([], [], [], [], nil)
    }

    @discardableResult
    func add(_ mark: Mark) -> Mark? { record { .added(try insert(mark)) }.flatMap { if case .added(let mark) = $0 { mark } else { nil } } }

    func remove(_ mark: Mark) {
        record {
            try erase(mark)
            return .removed(mark)
        }
    }

    func change(_ mark: Mark) {
        guard let before = all.first(where: { $0.id == mark.id }), before != mark else { return }
        record {
            try replace(mark)
            return .changed(from: before, to: mark)
        }
    }

    /// For a note placed and left empty: as if it had never been there.
    func forget(_ mark: Mark) {
        attempt { try erase(mark) }
        undoable.removeAll { $0.id == mark.id }
    }

    func undo() {
        guard let change = undoable.last else { return }
        attempt {
            switch change {
            case .added(let mark): try erase(mark)
            case .removed(let mark): _ = try insert(mark)
            case .changed(let before, _): try replace(before)
            }
            redoable.append(undoable.removeLast())
        }
    }

    func redo() {
        guard let change = redoable.last else { return }
        attempt {
            switch change {
            case .added(let mark): _ = try insert(mark)
            case .removed(let mark): try erase(mark)
            case .changed(_, let after): try replace(after)
            }
            undoable.append(redoable.removeLast())
        }
    }

    func toggleBookmark(_ page: Int) {
        attempt {
            try library?.setBookmark(!bookmarks.contains(page), page: page, in: book)
            bookmarks = try library?.bookmarks(in: book) ?? []
        }
    }

    // Saved first, shown only when that worked.

    private func insert(_ mark: Mark) throws -> Mark {
        guard let library else { throw CancellationError() }
        let added = try library.add(mark, to: book)
        // One brought back lies where it was among the others.
        all.insert(added, at: all.firstIndex { $0.id > added.id } ?? all.count)
        return added
    }

    private func erase(_ mark: Mark) throws {
        try library?.delete(mark)
        all.removeAll { $0.id == mark.id }
    }

    private func replace(_ mark: Mark) throws {
        try library?.update(mark)
        if let at = all.firstIndex(where: { $0.id == mark.id }) { all[at] = mark }
    }

    @discardableResult
    private func record(_ work: () throws -> Change) -> Change? {
        var change: Change?
        attempt {
            change = try work()
            undoable.append(change!)
            if undoable.count > 200 { undoable.removeFirst() }
            redoable = []
        }
        return change
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "変更を保存できませんでした。\(error.localizedDescription)" }
    }
}

extension NSColor {
    /// "#facc15"
    convenience init(hex: String) {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0xfacc15
        self.init(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}
