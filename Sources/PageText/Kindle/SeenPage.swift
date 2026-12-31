import Foundation

/// A line of text as Vision found it in a picture, in pixels from its top left. One line on the
/// page can come in several pieces.
public struct SeenLine: Equatable, Sendable {
    public var text: String
    public var left, top, width, height: Double
    var right: Double { left + width }
    var middle: Double { top + height / 2 }
    public init(text: String, left: Double, top: Double, width: Double, height: Double) {
        (self.text, self.left, self.top, self.width, self.height) = (text, left, top, width, height)
    }
}

/// Everything read from one picture of the Kindle window.
public struct SeenPage: Equatable, Sendable {
    public let width: Double
    public let lines: [SeenLine]
    public init(width: Double, lines: [SeenLine]) { (self.width, self.lines) = (width, lines) }

    /// Where in the book Kindle says the page is, if it is set to show that.
    public struct Position: Equatable, Sendable {
        enum Unit: Sendable { case page, location }
        let unit: Unit
        let number: Int
    }

    public var position: Position? {
        for line in lines {
            let text = trimmed(line.text)
            guard isFurniture(text), let match = text.firstMatch(of: #/(?i)^(page|loc(?:ation)?\.?)\s+([\d,]+)/#), let number = Int(match.2.replacing(",", with: "")) else { continue }
            return Position(unit: match.1.lowercased() == "page" ? .page : .location, number: number)
        }
        return nil
    }

    /// Puts the lines back together into paragraphs.
    /// Kept apart from `segments(of:)`, which does this for PDFs: a PDF gives exact text sizes, but
    /// the heights read from a picture vary by half between lines of the same size (measured), and
    /// books in Kindle mark a paragraph by indenting its first line, often with no wider gap.
    public var paragraphs: [String] {
        let read = lines.map { line in
            var line = line
            line.text = trimmed(line.text)
            return line
        }.filter { !$0.text.isEmpty && !isFurniture($0.text) }
        let pieces = withoutRunningTitle(read)
        guard !pieces.isEmpty else { return [] }
        let height = median(pieces.map(\.height))

        var paragraphs: [String] = [], isUnfinished = false
        for column in columns(of: pieces, pageWidth: width) {
            for (i, group) in splitColumn(joinRows(column, height), height).enumerated() {
                let text = group.reduce("") { mended($0, $1.text) }
                // A paragraph cut off at the foot of a column goes on at the top of the next one.
                // Only when it goes on in the middle of a sentence: a column may as well begin with a figure.
                if i == 0, isUnfinished, beginsSmall(text), let last = paragraphs.popLast() { paragraphs.append(mended(last, text)) } else { paragraphs.append(text) }
            }
            isUnfinished = !endsSentence(paragraphs.last ?? "")
        }
        return paragraphs
    }
}

// Kindle's own words around the page: its name in the title bar, "Page 12 of 300", "Location 1234",
// "35%", "5 mins left in chapter".
private func isFurniture(_ text: String) -> Bool {
    text.wholeMatch(of: #/(?i)(?:kindle\b.{0,3}|(?:page|loc(?:ation)?\.?)\s+[\d,]+(?:\s+of\s+[\d,]+)?|\d{1,3}\s?%|.{0,24}\bleft in (?:chapter|book))(?:\s*[•·|\-]?\s*\d{1,3}\s?%)?/#) != nil
}

func endsSentence(_ text: String) -> Bool { text.range(of: #"[.!?:。！？]["'”’)\]]?$"#, options: .regularExpression) != nil }
func beginsSmall(_ text: String) -> Bool { text.unicodeScalars.first?.properties.generalCategory == .lowercaseLetter }
private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

/// Adds the next line, putting a word broken across the two back together.
func mended(_ text: String, _ line: String) -> String {
    if text.isEmpty { return line }
    if text.hasSuffix("-"), text.dropLast().unicodeScalars.last?.properties.generalCategory == .lowercaseLetter, beginsSmall(line) { return text.dropLast() + line }
    return text + " " + line
}

private func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

/// Leaves out the book's title that is printed small, in capitals, above the text of every page.
private func withoutRunningTitle(_ lines: [SeenLine]) -> [SeenLine] {
    let sorted = lines.sorted { $0.middle < $1.middle }
    guard sorted.count > 1 else { return lines }
    let first = sorted[0]
    let isSmall = first.height < median(lines.map(\.height)) * 0.9
    let isApart = sorted[1].middle - first.middle > first.height * 2
    let isCapitals = !first.text.unicodeScalars.contains { $0.properties.generalCategory == .lowercaseLetter }
    return isSmall && isApart && isCapitals ? lines.filter { $0 != first } : lines
}

/// The left column, then the right one, when the page has two; otherwise all of it as one.
private func columns(of lines: [SeenLine], pageWidth: Double) -> [[SeenLine]] {
    var best: (x: Double, crossing: [SeenLine])?
    // The gap between two columns is somewhere around the middle of the page.
    for share in stride(from: 0.4, through: 0.6, by: 0.01) {
        let x = pageWidth * share, crossing = lines.filter { $0.left < x && $0.right > x }
        if best == nil || crossing.count < best!.crossing.count { best = (x, crossing) }
    }
    guard let (x, crossing) = best else { return [lines] }
    let left = lines.filter { $0.right <= x }, right = lines.filter { $0.left >= x }
    // Side by side, both several lines long. A title or a footer may run across the gap.
    guard left.count >= 3, right.count >= 3, Double(crossing.count) <= Double(lines.count) * 0.1 else { return [lines] }
    let top = (left + right).map(\.top).min()!
    return [crossing.filter { $0.middle < top }, left, right, crossing.filter { $0.middle >= top }].filter { !$0.isEmpty }
}

/// One line on the page can be read as several pieces, side by side.
private func joinRows(_ pieces: [SeenLine], _ height: Double) -> [SeenLine] {
    var rows: [[SeenLine]] = []
    for piece in pieces.sorted(by: { $0.middle < $1.middle }) {
        if let row = rows.last, piece.middle - row[0].middle < height * 0.5 { rows[rows.count - 1].append(piece) } else { rows.append([piece]) }
    }
    return rows.map { row in
        let row = row.sorted { $0.left < $1.left }
        var whole = row[0]
        whole.text = row.map(\.text).joined(separator: " ")
        whole.width = row.map(\.right).max()! - whole.left
        return whole
    }
}

private func splitColumn(_ lines: [SeenLine], _ height: Double) -> [[SeenLine]] {
    // Line to line, measured between middles: tops and heights vary with the letters in the line.
    // On a page with only a few lines, set far apart, that would be the gap between paragraphs.
    let gaps = zip(lines.dropFirst(), lines).map { $0.middle - $1.middle }
    let pitch = gaps.isEmpty ? height * 2 : min(median(gaps), height * 2)
    // Runs of lines with no wider gap between them. How far a line could have gone is told from its
    // own run: a list or a box beside a figure can be narrower than the rest of the column.
    var runs: [[SeenLine]] = []
    for line in lines {
        if let last = runs.last?.last, line.middle - last.middle <= pitch * 1.4 { runs[runs.count - 1].append(line) } else { runs.append([line]) }
    }
    return runs.flatMap { splitRun($0, height) }
}

private func splitRun(_ run: [SeenLine], _ height: Double) -> [[SeenLine]] {
    let end = run.map(\.right).max() ?? 0
    var groups: [[SeenLine]] = []
    for line in run {
        if let group = groups.last, continues(group, line) { groups[groups.count - 1].append(line) } else { groups.append([line]) }
    }
    return groups

    func continues(_ group: [SeenLine], _ line: SeenLine) -> Bool {
        let first = group[0], previous = group[group.count - 1]
        if startsListItem(line.text, after: group.map(\.text).joined(separator: " ")) { return false }
        // A line is only broken where the next word no longer fits. If it would have, the line was
        // ended on purpose: a heading, an item of a list, the last line of a paragraph.
        let word = Double((line.text.split(separator: " ").first?.count ?? 0) + 1)
        if previous.right + line.width / Double(line.text.count) * word * 1.2 < end { return false }
        // The further lines of a list's item stand under its words, not under its bullet.
        if startsListItem(first.text, after: "") { return line.left > first.left + height * 0.5 }
        // After a finished sentence, an indented line begins a paragraph. In the middle of one it does
        // not: bullets are sometimes not read, and this is then the second line of an item.
        let isFinished = endsSentence(previous.text)
        if isFinished, line.left - previous.left > height * 0.6 { return false }
        // A passage that is all indented goes on until the lines move back out.
        return !(isFinished && group.count > 1 && previous.left - line.left > height * 0.6)
    }
}

/// The sentences of a text that is not a page of a PDF.
public func sentences(of text: String) -> [String] {
    splitSentences(text as NSString, in: NSRange(location: 0, length: (text as NSString).length), page: 1).map(\.text)
}
