import AppKit
import PageText

/// Books made up on the spot, for the checks: nobody's copyright, and no need to touch the
/// reader's own books. Book 1 is in English, with contents and links; book 2 is in Japanese.
func makeTestBooks(in folder: URL) throws {
    let library = try Library(path: folder.appendingPathComponent("library.db").path, copying: nil)
    for (name, pages) in [("Harbor Systems, A Field Guide to Queues, Caches, Replicas and Everything Else That Keeps a Small Service Running", englishPages()), ("港の本", japanesePages())] {
        let file = folder.appendingPathComponent(name + ".pdf")
        let book = draw(pages)
        try (name.hasPrefix("Harbor") ? numbered(book) : book).write(to: file)
        _ = try library.add(path: file.path)
    }
}

private struct Page {
    /// The chapter or section that begins on this page: depth 0 or 1.
    var heading: (title: String, depth: Int)?
    var paragraphs: [String]
    /// Lines of the contents, with the pages they lead to.
    var links: [(title: String, page: Int)] = []
}

private let english = [
    "%@ keeps a queue between the web servers and the workers that resize pictures. When traffic surges, requests pile up in the queue instead of overwhelming the workers. The backlog shrinks again once the surge has subsided.",
    "A cache stores the answers that are asked for most often. %@ checks the cache first and only falls back to the database when the answer is missing. This cuts latency dramatically, but stale entries become a nuisance if nobody invalidates them.",
    "Replication copies every write to a second machine. If the primary crashes, the replica is promoted and takes over within seconds. The team behind %@ learned the hard way that a replica which lags behind may lose recent orders.",
    "The operators were reluctant to adopt sharding, because it makes joins cumbersome. They eventually split the customers of %@ by region. Each shard now holds a fraction of the data, and queries no longer compete for the same disk.",
    "A load balancer spreads requests evenly across identical servers. It probes each server every few seconds and quietly drops the ones that fail to respond. For the users of %@ an outage of a single machine goes unnoticed.",
    "Rate limiting protects a service from clients that send too much. %@ grants every client a bucket of tokens that is refilled at a steady pace. A request without a token is rejected at once, which is cheaper than serving it slowly.",
    "The first design of %@ was deliberately simple. One server ran everything, and a nightly backup was deemed sufficient. That held up for eleven months, until a corrupted disk wiped out an entire afternoon of bookings.",
    "Monitoring turned out to be indispensable. The engineers of %@ plot the slowest one percent of requests, since the average conceals the worst cases. An alert fires only when the trend persists, so that nobody is woken by a brief spike.",
    "Consistency has a price. When two copies of the data disagree, %@ prefers to answer slightly late over answering wrongly. Other teams weigh this differently, and a feed of photographs can tolerate a discrepancy for a while.",
]
private let japanese = [
    "%@では、朝になると漁船が次々と戻ってくる。魚は氷を詰めた箱に入れられ、すぐに市場へ運ばれる。値段は一時間ほどで決まり、昼前には町の店に並ぶ。",
    "荷物を積む順番は、船のつり合いを保つために大切だ。重い箱を下に置き、軽い箱を上に重ねる。%@の人たちは、長い経験からその加減をよく知っている。",
    "灯台は、夜の海を行く船に場所を知らせる。%@の灯台は百年以上前に建てられ、今は自動で明かりがともる。古い階段は、年に一度だけ見学できる。",
    "風が強い日は、船を出すかどうかを早めに決める。%@の組合は、天気の記録を毎日残してきた。その記録が、若い漁師の判断を助けている。",
]
private let places = ["Harbor", "Lantern", "Meadow", "Compass", "Willow", "Granite", "Juniper", "Orchard", "Beacon", "Thistle", "Marble"]

private func englishPages() -> [Page] {
    var pages = [Page(heading: ("Contents", 0), paragraphs: [])]
    for chapter in 1...4 {
        for page in 0..<6 {
            let number = pages.count, name = places[number % places.count]
            let heading = page == 0 ? ("Chapter \(chapter): The \(name) Service", 0) : page == 3 ? ("\(chapter).1 What \(name) Taught Us", 1) : nil
            // An order of its own on each page, so that no two pages read alike.
            pages.append(Page(heading: heading, paragraphs: (0..<7).map { String(format: english[(number * 2 + $0 * (chapter + 1) + $0 / 3) % english.count], places[(number + $0 * 3) % places.count]) }))
        }
    }
    // Only printed, not made a link.
    pages[1].paragraphs.append("The whole log is kept at https://example.com/harbor/log.")
    pages[0].links = pages.enumerated().dropFirst().compactMap { number, page in page.heading.map { ($0.title, number + 1) } }
    return pages
}

private func japanesePages() -> [Page] {
    (0..<8).map { number in
        Page(heading: number % 4 == 0 ? ("第\(number / 4 + 1)章 港の一日", 0) : nil,
             paragraphs: (0..<4).map { String(format: japanese[($0 + number) % 4], ["北の港", "南の港", "東の港"][(number + $0) % 3]) })
    }
}

private func draw(_ pages: [Page]) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 440, height: 660)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    var headings: [(title: String, depth: Int, page: Int)] = []
    for (index, page) in pages.enumerated() {
        context.beginPDFPage(nil)
        context.addDestination("page \(index + 1)" as CFString, at: CGPoint(x: 0, y: 640))
        var y = 610.0
        func write(_ text: String, _ size: Double, gap: Double) -> CGRect {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Hiragino Mincho ProN", size: size).flatMap { text.first!.isASCII ? NSFont(name: "Times New Roman", size: size) : $0 }!, .paragraphStyle: style]))
            let height = ceil(CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: 340, height: 1000), nil).height) + 2
            let area = CGRect(x: 50, y: y - height, width: 340, height: height)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: area, transform: nil), nil), context)
            y -= height + gap
            return area
        }
        // A section begins in the middle of its page, a chapter at the top.
        let before = page.heading?.depth == 1 ? 3 : 0
        for paragraph in page.paragraphs.prefix(before) { _ = write(paragraph, 11, gap: 9) }
        if let (title, depth) = page.heading { 
            headings.append((title, depth, index))
            _ = write(title, depth == 0 ? 18 : 14, gap: 12)
        }
        for paragraph in page.paragraphs.dropFirst(before) { _ = write(paragraph, 11, gap: 9) }
        for (title, to) in page.links { context.setDestination("page \(to)" as CFString, for: write(title, 11, gap: 6)) }
        context.endPDFPage()
    }
    // Written by the drawing itself: what PDFKit adds to a finished document it leaves out on saving.
    var outline: [[CFString: Any]] = []
    for heading in headings {
        let entry: [CFString: Any] = [kCGPDFOutlineTitle: heading.title, kCGPDFOutlineDestination: heading.page + 1]
        if heading.depth == 1, !outline.isEmpty {
            outline[outline.count - 1][kCGPDFOutlineChildren] = (outline[outline.count - 1][kCGPDFOutlineChildren] as? [[CFString: Any]] ?? []) + [entry]
        } else { outline.append(entry) }
    }
    CGPDFContextSetOutline(context, [kCGPDFOutlineChildren: outline] as CFDictionary)
    context.closePDF()
    return data as Data
}

/// The contents become page "i", and the text begins at page 1. Drawing cannot say that, so it is
/// written behind the finished file, as an update of its first object of all, the catalog.
private func numbered(_ book: Data) -> Data {
    let text = String(data: book, encoding: .isoLatin1)!
    guard let type = text.range(of: "/Type /Catalog"), let start = text.range(of: " 0 obj", options: .backwards, range: text.startIndex..<type.lowerBound),
          let end = text.range(of: "endobj", range: type.upperBound..<text.endIndex), let old = text.range(of: "startxref\n", options: .backwards), let trailer = text.range(of: "trailer", options: .backwards) else { return book }
    let id = text[..<start.lowerBound].split(separator: "\n").last!
    let object = "\(id) 0 obj" + text[start.upperBound..<end.upperBound].replacingOccurrences(of: "/Type /Catalog", with: "/Type /Catalog /PageLabels << /Nums [0 << /S /r >> 1 << /S /D >>] >>") + "\n"
    let before = text[old.upperBound...].prefix { $0.isNumber }
    let words = text[trailer.upperBound..<old.lowerBound].replacingOccurrences(of: "/Size", with: "/Prev \(before) /Size")
    let update = "\n" + object, table = "xref\n\(id) 1\n" + String(format: "%010d", book.count + 1) + " 00000 n \ntrailer" + words + "startxref\n\(book.count + update.utf8.count)\n%%EOF\n"
    return book + Data((update + table).utf8)
}
