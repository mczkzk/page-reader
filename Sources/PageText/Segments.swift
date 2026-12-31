import Foundation
import PDFKit

/// A sentence, as a range of the page's text (`PDFPage.string`).
public struct Sentence: Hashable, Sendable {
    /// Counted from 1.
    public let page: Int
    public let range: NSRange
    /// The words on one line, without the line breaks of the page.
    public let text: String
}

public struct Paragraph: Hashable, Sendable {
    public let sentences: [Sentence]
}

public struct Line {
    public let range: NSRange
    public let text: String
    public let box: CGRect
    public let size: CGFloat
}

public func lines(of page: PDFPage) -> [Line] {
    guard let text = page.string as NSString?, text.length > 0 else { return [] }
    let styled = page.attributedString
    var result: [Line] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
        guard let line, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let box = page.selection(for: range)?.bounds(for: page) else { return }
        var size: CGFloat = 0
        if let styled, NSMaxRange(range) <= styled.length {
            styled.enumerateAttribute(.font, in: range) { font, _, _ in size = max(size, (font as? NSFont)?.pointSize ?? 0) }
        }
        result.append(Line(range: range, text: line, box: box, size: size > 1 ? size : box.height))
    }
    return result
}

/// Splits a page into paragraphs and sentences, for translating sentence by sentence.
/// A PDF stores only positioned pieces of text, so paragraphs are found from the layout: a new one
/// starts where the gap between lines grows, the text size changes, the text jumps up (a new
/// column), or an item of a list begins.
public func segments(of page: PDFPage) -> [Paragraph] {
    guard let text = page.string as NSString? else { return [] }
    let number = (page.document?.index(for: page) ?? 0) + 1
    var paragraphs: [[Line]] = []
    for line in lines(of: page) {
        if let paragraph = paragraphs.last, let previous = paragraph.last {
            // PDF y grows upward, so the gap is the previous line's y minus this one's.
            let gap = previous.box.minY - line.box.minY
            let before = text.substring(with: NSRange(location: paragraph[0].range.location, length: NSMaxRange(previous.range) - paragraph[0].range.location))
            let startsNew = startsListItem(line.text, after: before)
                || gap <= 0
                || gap > previous.size * 1.6
                || abs(line.size - previous.size) > previous.size * 0.15
            if !startsNew {
                paragraphs[paragraphs.count - 1].append(line)
                continue
            }
        }
        paragraphs.append([line])
    }
    return paragraphs.map { lines in
        let start = lines[0].range.location
        return Paragraph(sentences: splitSentences(text, in: NSRange(location: start, length: NSMaxRange(lines.last!.range) - start), page: number))
    }
}

/// Where a range of the page's text is drawn: one box for each line, in page points.
public func boxes(of range: NSRange, on page: PDFPage) -> [CGRect] {
    (page.selection(for: range)?.selectionsByLine() ?? []).map { $0.bounds(for: page) }.filter { !$0.isEmpty }
}

private func matches(_ pattern: String, _ text: String) -> Bool {
    text.range(of: pattern, options: .regularExpression) != nil
}

private let itemNumber = #"^\s*\(?\d{1,2}[.)]\s"#

/// Items of a list often follow each other without a wider gap and without periods, so nothing
/// else tells them apart.
func startsListItem(_ line: String, after paragraph: String) -> Bool {
    if matches(#"^\s*[•◦▪▫‣●○■□∙]"#, line) { return true }
    // A number can also just be where a sentence was broken ("... as in version / 2. Then ..."), so
    // it only counts after the end of a sentence, after a colon, or within a numbered list.
    return matches(itemNumber, line) && (matches(#"[.!?:;。！？：]["'”’)\]]?\s*$"#, paragraph) || matches(itemNumber, paragraph))
}

private let abbreviations = #"(?:\b(?:e\.g|i\.e|etc|vs|Mr|Mrs|Ms|Dr|Prof|Fig|Eq|No|Vol|al|cf|approx)|\b[A-Z])\.$"#
// A sentence ends at . ! ? (or their Japanese forms), maybe followed by a quote or bracket, then a
// space, and the next one starts with a capital, digit or opening quote.
private let boundary = try! NSRegularExpression(pattern: #"[.!?。！？]["'”’)\]]?(?=\s+["'“‘(\[]?[A-Z0-9])|[。！？]"#)

func splitSentences(_ text: NSString, in whole: NSRange, page: Int) -> [Sentence] {
    var sentences: [Sentence] = []
    var start = whole.location
    func push(to end: Int) {
        var range = NSRange(location: start, length: end - start)
        let space = CharacterSet.whitespacesAndNewlines
        while range.length > 0, let c = Unicode.Scalar(text.character(at: range.location)), space.contains(c) { range.location += 1; range.length -= 1 }
        while range.length > 0, let c = Unicode.Scalar(text.character(at: NSMaxRange(range) - 1)), space.contains(c) { range.length -= 1 }
        if range.length > 0 { sentences.append(Sentence(page: page, range: range, text: joined(text.substring(with: range)))) }
        start = end
    }
    for match in boundary.matches(in: text as String, range: whole) {
        let end = NSMaxRange(match.range)
        let sentence = text.substring(with: NSRange(location: start, length: end - start))
        // "2." alone is the number of a list item, and belongs to the words after it.
        if matches(abbreviations, sentence) || matches(#"^\s*\(?\d+\.$"#, sentence) { continue }
        push(to: end)
    }
    push(to: NSMaxRange(whole))
    return sentences
}

/// Puts the lines of a sentence together. Japanese has no spaces between words, so none is added there.
public func joined(_ text: String) -> String {
    let japanese = #"[\u3000-\u30ff\u4e00-\u9fff\uff00-\uffef]"#
    return text
        .replacingOccurrences(of: "(?<=\(japanese))\\s*\\R\\s*(?=\(japanese))", with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
}

/// The pages shown together as an open book: the cover alone, then 2 and 3, 4 and 5, and so on.
public func spread(of page: Int, pageCount: Int) -> [Int] {
    if page <= 1 { return [1] }
    let left = page - page % 2
    return left < pageCount ? [left, left + 1] : [left]
}
