import Foundation

/// What tells a paragraph from others: its letters and digits. Spaces and marks come out a little
/// differently from picture to picture.
public func letters(of text: String) -> String {
    text.unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }.map(\.properties.lowercaseMapping).joined()
}

/// A page as it was read from the picture.
public struct ReadPage: Sendable {
    public let texts: [String]
    public let position: SeenPage.Position?
    public init(_ page: SeenPage) { (texts, position) = (page.paragraphs, page.position) }
    fileprivate var first: String { letters(of: texts.first ?? "") }
    fileprivate var last: String { letters(of: texts.last ?? "") }

    /// Whether nearly all of it is the same: only a menu came or went.
    public func isSame(as other: ReadPage) -> Bool {
        let known = Set(other.texts.map(letters))
        func length(_ texts: [String]) -> Double { Double(texts.reduce(0) { $0 + $1.count }) }
        return length(texts.filter { known.contains(letters(of: $0)) }) >= 0.8 * max(length(texts), length(other.texts))
    }

    /// The beginning of a sentence that the page ends in the middle of.
    fileprivate var cutOff: String? {
        // Fewer words without a full stop are a label in a figure or a heading.
        guard let last = texts.last, !endsSentence(last), let sentence = sentences(of: last).last, sentence.split(separator: " ").count >= 4 else { return nil }
        return sentence
    }

    /// The rest of a sentence that the page begins in the middle of.
    fileprivate var rest: String? {
        // With a capital it may as well be a heading or a new sentence.
        texts.first.flatMap { beginsSmall($0) ? sentences(of: $0).first : nil }
    }
}

/// A page's paragraphs with the sentences at its edges made whole, and which edges that was.
public struct WholePage: Equatable, Sendable {
    public var texts: [String]
    public var fromPrevious = false
    public var intoNext = false
}

/// Remembers which pages follow each other, from how the reader turned them, so that a sentence
/// running over from one to the next can be translated as a whole on both. Only the pages seen since
/// the window was opened are known: the English is not saved.
public struct PageEdges {
    // By the last paragraph of a page, and by the first one of the page after it.
    private var after: [String: (rest: String, page: String)] = [:]
    private var before: [String: String] = [:]
    public init() {}

    /// The reader went from one page to the other, without a page in between.
    public mutating func turned(from: ReadPage, to: ReadPage) {
        var distance = 0
        if let a = from.position, let b = to.position, a.unit == b.unit {
            distance = b.number - a.number
            // How far the next page can be. The two pages of an open book are turned together, and
            // a page of Kindle's covers some ten to forty of its "locations".
            if abs(distance) > (a.unit == .page ? 2 : 100) { return }
        }
        // Where Kindle does not say, the reader is taken to read on, unless the page is known to
        // come before this one.
        if distance == 0, after[to.last]?.page == from.first { return }
        let (first, second) = distance < 0 ? (to, from) : (from, to)
        guard let beginning = first.cutOff, let rest = second.rest else { return }
        after[first.last] = (rest, second.first)
        before[second.first] = beginning
    }

    public func whole(_ page: ReadPage) -> WholePage {
        var whole = WholePage(texts: page.texts)
        if let rest = after[page.last]?.rest, let last = whole.texts.popLast() {
            whole.texts.append(mended(last, rest))
            whole.intoNext = true
        }
        if let beginning = before[page.first], !whole.texts.isEmpty {
            whole.texts[0] = mended(beginning, whole.texts[0])
            whole.fromPrevious = true
        }
        return whole
    }
}
