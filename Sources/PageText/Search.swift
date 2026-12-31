import Foundation
import PDFKit

/// The text of a page made easy to search: upper and lower case, full and half width and joined
/// letters are the same, and a word broken over two lines is whole again. Every letter remembers
/// where it was in the page's own text.
public struct SearchText: Sendable {
    let letters: [UInt32]
    private let places: [Int32]
    private let original: String

    public init(_ text: String) {
        original = text
        var letters: [UInt32] = [], places: [Int32] = []
        letters.reserveCapacity(text.utf16.count)
        places.reserveCapacity(text.utf16.count)
        let scalars = Array(text.unicodeScalars)
        var at = 0, i = 0
        func isSpace(_ s: Unicode.Scalar) -> Bool { s.value == 32 || (9...13).contains(s.value) || s.value == 0xa0 || s.value == 0x3000 }
        while i < scalars.count {
            let scalar = scalars[i]
            if isSpace(scalar) {
                let start = at
                var newLine = false
                while i < scalars.count, isSpace(scalars[i]) {
                    newLine = newLine || (10...13).contains(scalars[i].value)
                    at += 1
                    i += 1
                }
                let before = letters.last, after = i < scalars.count ? scalars[i].value : nil
                // "infor-" at the end of a line, "mation" at the start of the next.
                if newLine, before == 0x2d, letters.count > 1, isLatin(letters[letters.count - 2]), let after, (0x61...0x7a).contains(after) {
                    letters.removeLast()
                    places.removeLast()
                    continue
                }
                // Japanese has no spaces between words; those in the page come from its lines.
                if before.map(isJapanese(letter:)) ?? true || after.map(isJapanese(letter:)) ?? true { continue }
                letters.append(32)
                places.append(Int32(start))
                continue
            }
            if scalar.value < 128 {
                letters.append((0x41...0x5a).contains(scalar.value) ? scalar.value + 32 : scalar.value)
                places.append(Int32(at))
            } else {
                for part in String(scalar).precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
                    letters.append(part.value)
                    places.append(Int32(at))
                }
            }
            at += scalar.utf16.count
            i += 1
        }
        (self.letters, self.places) = (letters, places)
    }

    /// Where the words are in the page's own text, in order, without overlaps.
    public func ranges(of query: SearchText) -> [NSRange] {
        let wanted = query.letters
        guard let first = wanted.first, wanted.count <= letters.count else { return [] }
        var found: [NSRange] = [], i = 0
        let whole = original as NSString
        while i <= letters.count - wanted.count {
            guard letters[i] == first, letters[i..<i + wanted.count].elementsEqual(wanted) else {
                i += 1
                continue
            }
            let start = Int(places[i]), last = Int(places[i + wanted.count - 1])
            found.append(NSRange(location: start, length: NSMaxRange(whole.rangeOfComposedCharacterSequence(at: last)) - start))
            i += wanted.count
        }
        return found
    }
}

/// Moves on to the next word when a place is in the middle of one. Japanese has no such places.
private func wordStart(from place: Int, before end: Int, in text: NSString) -> Int {
    func isLetter(_ at: Int) -> Bool { let letter = text.character(at: at); return letter < 0x250 && Character(UnicodeScalar(letter)!).isLetter }
    guard place > 0, place < end, isLetter(place - 1) else { return place }
    var at = place
    while at < end, isLetter(at) { at += 1 }
    while at < end, text.character(at: at) == 32 { at += 1 }
    return at < end ? at : place
}

private func isLatin(_ letter: UInt32) -> Bool { (0x61...0x7a).contains(letter) }
private func isJapanese(letter: UInt32) -> Bool { (0x3000...0x30ff).contains(letter) || (0x4e00...0x9fff).contains(letter) || (0xff00...0xffef).contains(letter) }

/// One place where the words were found.
public struct Hit: Identifiable, Hashable, Sendable {
    public let page: Int
    public let range: NSRange
    /// Some words before and after it, to tell it from the others.
    public let before, match, after: String
    public var id: String { "\(page)-\(range.location)" }
}

/// Searches a book away from the screen, with a copy of the PDF of its own: PDFKit's documents
/// must not be read from two sides at once.
public actor BookSearch {
    private let url: URL
    private var pdf: PDFDocument?
    private var pages: [Int: (text: String, search: SearchText)] = [:]

    public init(url: URL) { self.url = url }

    public func hits(_ query: String, onPages numbers: Range<Int>) -> [Hit] {
        let wanted = SearchText(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !wanted.letters.isEmpty else { return [] }
        return numbers.flatMap { number -> [Hit] in
            let (text, search) = read(number)
            let whole = text as NSString
            return search.ranges(of: wanted).map { range in
                let from = wordStart(from: max(0, range.location - 24), before: range.location, in: whole), to = min(whole.length, NSMaxRange(range) + 60)
                func words(_ start: Int, _ end: Int) -> String { joined(whole.substring(with: whole.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start)))) }
                return Hit(page: number, range: range, before: range.location > from ? words(from, range.location) : "", match: words(range.location, NSMaxRange(range)), after: to > NSMaxRange(range) ? words(NSMaxRange(range), to) : "")
            }
        }
    }

    private func read(_ number: Int) -> (text: String, search: SearchText) {
        if let page = pages[number] { return page }
        if pdf == nil { pdf = PDFDocument(url: url) }
        let text = pdf?.page(at: number - 1)?.string ?? ""
        let page = (text, SearchText(text))
        pages[number] = page
        return page
    }
}
