import Foundation
import PageText
import Testing

@Test func addressesInATextAreFound() {
    let text = "See https://example.com/a-\nlong/page. Or (http://example.org), not https:// alone."
    let found = addresses(in: text)
    #expect(found.map(\.url.absoluteString) == ["https://example.com/a-long/page", "http://example.org"])
    #expect(found.map { (text as NSString).substring(with: $0.range) } == ["https://example.com/a-\nlong/page", "http://example.org"])
}

@Test func thePagesAheadComeFirst() {
    #expect(pagesAhead(from: 3, of: 5) == [3, 4, 5, 1, 2])
    #expect(pagesAhead(from: 1, of: 1) == [1])
}
