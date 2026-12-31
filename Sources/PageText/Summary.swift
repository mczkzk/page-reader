import Foundation

/// A chapter is mostly longer than a small AI can read at once, so it is read in pieces. The summary
/// has the main points of every piece: asked to choose among all of them, the AI kept only those of
/// the beginning. It writes the overview from them in the end.
public struct SummaryWork: Sendable {
    public let title: String
    public let pieces: [String]
    /// What was taken from each piece so far. Kept when the work is stopped for something more urgent.
    public private(set) var points: [[String]] = []
    /// Reading every piece, and writing the overview.
    public var steps: Int { pieces.count + 1 }

    /// `nil` if there is too little to read for a summary to be of use: a title page, or pictures.
    public init?(title: String, pages: [String]) {
        let text = pages.joined()
        guard text.filter({ !$0.isWhitespace }).count >= 600 else { return nil }
        self.title = title
        // A Japanese letter takes the AI about as much room as three English ones.
        pieces = Self.pieces(of: pages, size: isJapanese(text) ? 4500 : 12000)
    }

    static func pieces(of pages: [String], size: Int) -> [String] {
        var pieces: [String] = [], piece = ""
        for page in pages {
            var page = page.trimmingCharacters(in: .whitespacesAndNewlines)[...]
            if page.isEmpty { continue }
            if !piece.isEmpty, piece.count + page.count > size { pieces.append(piece); piece = "" }
            while page.count > size { pieces.append(String(page.prefix(size))); page = page.dropFirst(size) }
            piece += (piece.isEmpty ? "" : "\n\n") + page
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }

    /// Goes one step on, and returns the summary after the last.
    public mutating func next(_ ai: LocalAI, model: String) async throws -> String? {
        if points.count < pieces.count {
            points.append(try await ai.points(of: pieces[points.count], title: title, model: model))
            return nil
        }
        func lines(_ most: Int) -> String { points.flatMap { $0.prefix(most) }.map { "- " + $0 }.joined(separator: "\n") }
        // About seven are shown, but no part of the chapter is left out. The overview may see more,
        // as many as the AI can read at once.
        let overview = try await ai.overview(of: lines(max(1, 60 / pieces.count)), title: title, model: model)
        return overview + "\n\n" + lines(max(1, Int((7 / Double(pieces.count)).rounded())))
    }
}

extension LocalAI {
    func points(of piece: String, title: String, model: String) async throws -> [String] {
        struct Answer: Decodable { let points: [String] }
        let answer: Answer = try await answer("""
            <text>
            \(piece)
            </text>

            Above is a part of the chapter "\(title)" of a book. What are the 5 things a reader should remember from it? The most important first: how something works, why it is done so, what was decided and what for. Write each as one full Japanese sentence that can be understood without the book. State the thing itself, and never write that the text "explains" or "describes" something. Return JSON {"points": [...]}.
            """, #"{"type": "object", "required": ["points"], "properties": {"points": {"type": "array", "minItems": 1, "maxItems": 5, "items": {"type": "string"}}}}"#, model: model)
        return answer.points
    }

    func overview(of points: String, title: String, model: String) async throws -> String {
        struct Answer: Decodable { let overview: String }
        let answer: Answer = try await answer("""
            <notes>
            \(points)
            </notes>

            Above are notes on the whole chapter "\(title)" of a book, in its order. Write for a Japanese reader what the chapter is about, in 2 or 3 sentences: the question or problem it takes up, and how it answers it from beginning to end. Do not list the notes again. Return JSON {"overview": "..."}.
            """, #"{"type": "object", "required": ["overview"], "properties": {"overview": {"type": "string"}}}"#, model: model)
        return answer.overview
    }
}
