import Foundation

private func count(_ text: String, _ ranges: ClosedRange<UInt32>...) -> Int {
    text.unicodeScalars.lazy.filter { scalar in ranges.contains { $0.contains(scalar.value) } }.count
}

// Hiragana and katakana: only Japanese uses them, so they tell it from Chinese.
private func kana(_ text: String) -> Int { count(text, 0x3040...0x30ff) }

/// A Japanese page about programming is full of English words and code, so a third of its letters
/// being Japanese is enough; an English page that quotes a Japanese word or two stays English.
public func isJapanese(_ text: String) -> Bool {
    let kana = kana(text)
    if kana == 0 { return false }
    let japanese = kana + count(text, 0x4e00...0x9fff)
    return Double(japanese) / Double(japanese + count(text, 0x41...0x5a, 0x61...0x7a)) >= 1.0 / 3
}

/// Which pages (from 1) to look at to tell a book's language: spread evenly, so that the cover or
/// one chapter of code cannot decide it alone.
public func pagesToSample(_ pageCount: Int) -> [Int] {
    let count = min(12, pageCount)
    return (0..<count).map { Int((Double($0) + 0.5) * Double(pageCount) / Double(count)) + 1 }
}

/// Judged for the book and not only page by page: a page of code in a Japanese book is nearly all
/// Latin letters.
public func isJapaneseBook(_ pages: [String]) -> Bool {
    let withText = pages.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    return !withText.isEmpty && withText.filter { kana($0) >= 20 }.count * 2 >= withText.count
}
