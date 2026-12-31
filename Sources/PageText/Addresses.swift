import Foundation

/// Web addresses that are only printed in a text, where a reader expects a link.
public func addresses(in text: String) -> [(range: NSRange, url: URL)] {
    let whole = text as NSString
    let address = try! NSRegularExpression(pattern: #"https?://[^\s<>"]+"#), word = try! NSRegularExpression(pattern: #"[^\s<>"]+"#)
    return address.matches(in: text, range: NSRange(location: 0, length: whole.length)).compactMap { match in
        var written = whole.substring(with: match.range), end = NSMaxRange(match.range)
        // A long one is broken over lines at a hyphen, and goes on with the first word of the next.
        while written.hasSuffix("-"), end + 1 < whole.length, whole.substring(with: NSRange(location: end, length: 1)).first?.isNewline == true,
              let more = word.firstMatch(in: text, options: .anchored, range: NSRange(location: end + 1, length: whole.length - end - 1)) {
            written += whole.substring(with: more.range)
            end = NSMaxRange(more.range)
        }
        // A full stop or bracket after it belongs to the sentence.
        let trimmed = written.replacingOccurrences(of: #"[.,;:!?)\]}'"。、」）]+$"#, with: "", options: .regularExpression)
        end -= (written as NSString).length - (trimmed as NSString).length
        guard let url = URL(string: trimmed), url.host()?.isEmpty == false else { return nil }
        return (NSRange(location: match.range.location, length: end - match.range.location), url)
    }
}
