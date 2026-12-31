import Foundation

// Large numbers are where translations go wrong unnoticed: English counts in thousands, Japanese
// in ten thousands, and "100 million" came out as 1000万 (10 million) now and then. The sentence
// still reads well, so it is checked here.

private let units: [String: Double] = ["thousand": 1e3, "million": 1e6, "billion": 1e9, "trillion": 1e12]
private let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]

private func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: .caseInsensitive) }
private let withUnitPattern = regex(#"(?<![\w.,])(\d[\d,]*(?:\.\d+)?|"# + words.joined(separator: "|") + #")[ -](thousand|million|billion|trillion)\b"#)
// In "10 to 20 million" the unit belongs to both numbers, and either may be written out.
private let sharedUnit = regex(#"\d\s*(?:-|–|—|~|to|or|and)\s*$"#)
// Smaller ones are not checked: they are rarely wrong, and often written otherwise ("twice").
private let long = regex(#"(?<![\w.,])(?:\d{1,3}(?:,\d{3})+|\d{5,})(?![\w,]|\.\d)(?![ -](?:thousand|million|billion|trillion)\b)"#)
private let japaneseNumber = regex(#"(?:\d+(?:\.\d+)?|[一二三四五六七八九十百千万億兆])+"#)
private let numberPart = regex(#"\d+(?:\.\d+)?|."#)

private func all(_ regex: NSRegularExpression, in text: String) -> [NSTextCheckingResult] {
    regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
}

private func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: "")) ?? 0 }

private func withUnit(_ text: String) -> [(range: NSRange, value: Double)] {
    let whole = text as NSString
    return all(withUnitPattern, in: text).compactMap { match in
        let count = whole.substring(with: match.range(at: 1)), unit = whole.substring(with: match.range(at: 2)).lowercased()
        let before = whole.substring(to: match.range.location)
        if !all(sharedUnit, in: before).isEmpty { return nil }
        let value = words.firstIndex(of: count.lowercased()).map { Double($0 + 1) } ?? number(count)
        return (match.range, (value * units[unit]!).rounded())
    }
}

/// 250000000 → "2億5000万"
private func inJapanese(_ value: Double) -> String {
    var rest = value, written = ""
    for (size, unit) in [(1e12, "兆"), (1e8, "億"), (1e4, "万")] {
        if rest >= size { written += "\(Int(rest / size))\(unit)" }
        rest = rest.truncatingRemainder(dividingBy: size)
    }
    return written + (rest > 0 ? "\(Int(rest))" : "")
}

/// Writes "100 million" as "1億" in an English sentence, so that the translation only has to copy
/// it. The Mac's translation got 23 of 24 test sentences right this way, and 20 without.
public func withJapaneseNumbers(_ sentence: String) -> String {
    let written = NSMutableString(string: sentence)
    for (range, value) in withUnit(sentence).reversed() { written.replaceCharacters(in: range, with: inJapanese(value)) }
    return written as String
}

/// The numbers in a Japanese text, however they are written: 1億, 100百万, 二億, 100,000,000.
private func values(in translation: String) -> [Double] {
    let text = translation.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: #"(\d),(?=\d{3})"#, with: "$1", options: .regularExpression)
    let small: [String: Double] = ["十": 10, "百": 100, "千": 1000], large: [String: Double] = ["万": 1e4, "億": 1e8, "兆": 1e12]
    return withUnit(text).map(\.value) + all(japaneseNumber, in: text).map { match in
        let written = (text as NSString).substring(with: match.range)
        var total = 0.0, section = 0.0, count: Double?
        for found in all(numberPart, in: written) {
            let part = (written as NSString).substring(with: found.range)
            if let size = small[part] {
                section += (count ?? 1) * size
                count = nil
            } else if let size = large[part] {
                let sum = section + (count ?? 0)
                total += (sum == 0 ? 1 : sum) * size
                section = 0
                count = nil
            } else {
                count = Array("一二三四五六七八九").firstIndex(of: Character(String(part.prefix(1)))).map { Double($0 + 1) } ?? number(part)
            }
        }
        return total + section + (count ?? 0)
    }
}

/// Whether every large number of the English sentence is in its translation, with the same value.
public func numbersAgree(_ sentence: String, _ translation: String) -> Bool {
    let wanted = withUnit(sentence).map(\.value) + all(long, in: sentence).map { number((sentence as NSString).substring(with: $0.range)) }
    if wanted.isEmpty { return true }
    let found = values(in: translation)
    return wanted.allSatisfy { value in found.contains { abs($0 - value) <= value * 1e-6 } }
}
