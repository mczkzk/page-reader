// Measures on the reader's own books whether PDFKit can carry the app: the same sentences as the
// current app, and boxes that lie on the words they stand for.
import AppKit
import PageText
import PDFKit
import Vision

func bare(_ text: String) -> String {
    String(String.UnicodeScalarView(text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
}

/// How alike two texts are, 0 to 1, by the letters that would have to be changed.
func likeness(_ a: String, _ b: String) -> Double {
    let a = Array(a), b = Array(b)
    if a.isEmpty || b.isEmpty { return a.count == b.count ? 1 : 0 }
    var row = Array(0...b.count)
    for i in 1...a.count {
        var corner = row[0]
        row[0] = i
        for j in 1...b.count {
            let next = a[i - 1] == b[j - 1] ? corner : 1 + min(corner, row[j], row[j - 1])
            corner = row[j]
            row[j] = next
        }
    }
    return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
}

/// Draws only what lies in one box, on white, and reads it. A line is never read together with its
/// neighbors, so a box that is too tall or in the wrong place shows.
func readInside(_ box: CGRect, of page: PDFPage, japanese: Bool) -> String {
    let scale: CGFloat = 4, margin: CGFloat = 12
    let context = CGContext(data: nil, width: Int((box.width + 2 * margin) * scale), height: Int((box.height + 2 * margin) * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.scaleBy(x: scale, y: scale)
    let crop = page.bounds(for: .cropBox)
    context.translateBy(x: margin - box.minX + crop.minX, y: margin - box.minY + crop.minY)
    context.clip(to: box.offsetBy(dx: -crop.minX, dy: -crop.minY).insetBy(dx: -1, dy: 0))
    page.draw(with: .cropBox, to: context)
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = japanese ? ["ja-JP", "en-US"] : ["en-US"]
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: context.makeImage()!).perform([request])
    return (request.results ?? []).sorted { $0.boundingBox.minX < $1.boundingBox.minX }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
}

func checkBoxes(_ name: String, _ pdf: PDFDocument, pages: [Int], japanese: Bool) {
    var scores: [(Double, Int, String, String)] = []
    for number in pages {
        guard let page = pdf.page(at: number - 1) else { continue }
        for sentence in segments(of: page).flatMap(\.sentences) where bare(sentence.text).count >= 12 {
            let read = boxes(of: sentence.range, on: page).map { readInside($0, of: page, japanese: japanese) }.joined(separator: " ")
            scores.append((likeness(bare(sentence.text), bare(read)), number, sentence.text, read))
        }
    }
    let good = scores.filter { $0.0 >= 0.9 }.count
    print(String(format: "%@: boxes of %d sentences on %d pages, %d (%.1f%%) read back as the sentence", name, scores.count, pages.count, good, 100 * Double(good) / Double(max(scores.count, 1))))
    for (score, number, text, read) in scores.sorted(by: { $0.0 < $1.0 }).prefix(5) where score < 0.9 {
        print(String(format: "   p%d %.2f", number, score), "\n     text:", text.prefix(110), "\n     read:", read.prefix(110))
    }
}

/// Two columns with made-up text, so the right order is known.
func twoColumns() -> (PDFDocument, String) {
    let subjects = ["The gardener", "A quiet cat", "My neighbor", "The old clock", "Every sailor", "The baker"]
    let verbs = ["counts the clouds", "waits near the harbor", "paints a small wooden boat", "forgets the morning bread", "listens to the slow rain"]
    let ends = ["before the market opens.", "while the lamps are still warm.", "because the bridge is closed today.", "and nobody asks for a reason."]
    let text = (0..<44).map { "\(subjects[$0 % 6]) \(verbs[$0 % 5]) \(ends[$0 % 4])" }.joined(separator: " ")
    let data = NSMutableData()
    var media = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
    let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Times New Roman", size: 11)!]))
    context.beginPDFPage(nil)
    var from = 0
    for x in [50.0, 307.0] {
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: from, length: 0), CGPath(rect: CGRect(x: x, y: 460, width: 238, height: 320), transform: nil), nil)
        CTFrameDraw(frame, context)
        from += CTFrameGetVisibleStringRange(frame).length
    }
    context.endPDFPage()
    context.closePDF()
    return (PDFDocument(data: data as Data)!, (text as NSString).substring(to: from))
}

/// Against what the current app's own code makes of the same pages (a JSON file: page number to
/// paragraphs of sentences).
func compare(_ name: String, _ pdf: PDFDocument, with file: String) {
    let pages = try! JSONDecoder().decode([Int: [[String]]].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    var total = 0, same = 0, samePages = 0, sameText = 0
    var examples: [String] = []
    var letters = 0, lostLetters = 0, gainedLetters = 0
    var differing: [(Int, Int, Int)] = []
    let start = Date()
    let mineByPage = (1...pdf.pageCount).map { segments(of: pdf.page(at: $0 - 1)!) }
    let seconds = Date().timeIntervalSince(start)
    for number in 1...pdf.pageCount {
        let clean = { (paragraphs: [[String]]) in paragraphs.map { $0.map(bare).filter { !$0.isEmpty } }.filter { !$0.isEmpty } }
        let mine = clean(mineByPage[number - 1].map { $0.sentences.map(\.text) }), theirs = clean(pages[number] ?? [])
        let set = Set(mine.joined())
        let missing = theirs.joined().filter { !set.contains($0) }
        total += theirs.joined().count
        same += theirs.joined().count - missing.count
        if mine == theirs { samePages += 1 }
        let count = { (text: String) in Dictionary(text.map { ($0, 1) }, uniquingKeysWith: +) }
        let a = count(mine.joined().joined()), b = count(theirs.joined().joined())
        let lost = b.reduce(0) { $0 + max(0, $1.value - a[$1.key, default: 0]) }, gained = a.reduce(0) { $0 + max(0, $1.value - b[$1.key, default: 0]) }
        letters += b.values.reduce(0, +); lostLetters += lost; gainedLetters += gained
        if lost + gained > 0 { differing.append((lost, gained, number)) }
        if mine.joined().joined() == theirs.joined().joined() { sameText += 1 }
        if let first = missing.first {
            let near = mine.joined().first { $0.contains(first.prefix(12)) || first.contains($0.prefix(12)) } ?? "-"
            examples.append("p\(number) theirs: \(first.prefix(100))\n         mine: \(near.prefix(100))")
        }
    }
    print(String(format: "%@: %d of %d sentences the same (%.1f%%). Of %d pages, %d the same letters in the same order, %d also the same paragraphs. %.0f ms a page", name, same, total, 100 * Double(same) / Double(total), pdf.pageCount, sameText, samePages, 1000 * seconds / Double(pdf.pageCount)))
    print("   letters: \(letters), missing here \(lostLetters), only here \(gainedLetters). Worst pages (missing, extra, page):", differing.sorted { $0.0 + $0.1 > $1.0 + $1.1 }.prefix(6))
    for example in examples.shuffled().prefix(6) { print("  ", example) }
}

// Probe compare <book> <json> | Probe boxes <book> | Probe columns
let arguments = CommandLine.arguments
if arguments[1] == "books" {
    try makeTestBooks(in: URL(fileURLWithPath: arguments[2], isDirectory: true))
} else if arguments[1] == "columns" {
    let (columns, wanted) = twoColumns()
    let read = segments(of: columns.page(at: 0)!).flatMap(\.sentences).map(\.text).joined(separator: " ")
    print("two columns: read in the right order:", bare(read) == bare(wanted))
    checkBoxes("two columns", columns, pages: [1], japanese: false)
} else {
    let book = try! Library().books().first { $0.id == Int(arguments[2]) }!
    let pdf = PDFDocument(url: URL(fileURLWithPath: book.path))!
    if arguments[1] == "search" {
        // Time, and the number of places, against looking for the same letters without any spaces.
        let search = BookSearch(url: URL(fileURLWithPath: book.path))
        for query in arguments.dropFirst(3) {
            let start = Date()
            let hits = await search.hits(query, onPages: 1..<pdf.pageCount + 1)
            let seconds = Date().timeIntervalSince(start)
            var loose = 0, wrong = 0
            for number in 1...pdf.pageCount { loose += bare(pdf.page(at: number - 1)!.string ?? "").components(separatedBy: bare(query)).count - 1 }
            for hit in hits where boxes(of: hit.range, on: pdf.page(at: hit.page - 1)!).isEmpty || bare(pdf.page(at: hit.page - 1)!.selection(for: hit.range)?.string ?? "") != bare(query) { wrong += 1 }
            print(String(format: "book %d \"%@\": %d places in %.2f s, %d with all spaces ignored, %d whose box holds other words", book.id, query, hits.count, seconds, loose, wrong))
        }
        let chapters = contents(of: pdf)
        print("   contents: \(chapters.count) entries, depth \(chapters.map(\.depth).max() ?? 0), with a place on the page: \(chapters.filter { $0.top > 0 }.count)")
    } else if arguments[1] == "chapters" {
        // Whether PDF Reader's summaries are found by the same pages.
        let library = try! Library(), chapters = contents(of: pdf), book = Int(arguments[2])!
        let all = Set(chapters.map { chapterPages(around: $0, in: chapters, pageCount: pdf.pageCount) }).sorted { $0.first < $1.first }
        for pages in all { print(pages.first, pages.last, try! library.summary(of: book, pages) == nil ? "-" : "saved", pages.title.prefix(40)) }
    } else if arguments[1] == "summary" {
        let chapters = contents(of: pdf), model = try await LocalAI.shared.model()
        for number in arguments.dropFirst(3).compactMap({ Int($0) }) {
            guard let entry = chapter(at: number, top: 0, in: chapters) else { continue }
            let pages = chapterPages(around: entry, in: chapters, pageCount: pdf.pageCount), start = Date()
            guard var work = SummaryWork(title: pages.title, pages: (pages.first...pages.last).map { pdf.page(at: $0 - 1)?.string ?? "" }) else { print("too short:", pages); continue }
            print("\(pages.title), pages \(pages.first) to \(pages.last), \(work.pieces.count) pieces")
            var summary: String?
            while summary == nil { summary = try await work.next(.shared, model: model); print(String(format: "  %5.1f s", Date().timeIntervalSince(start))) }
            print(summary!)
        }
    } else if arguments[1] == "hard" {
        let start = Date(), counts = HardWords.counts(in: (0..<pdf.pageCount).map { pdf.page(at: $0)!.string ?? "" })
        print(String(format: "counted in %.1f s; met again and again:", Date().timeIntervalSince(start)), counts.filter { $0.value >= 12 }.sorted { $0.value > $1.value }.prefix(40).map(\.key).joined(separator: ", "))
        for number in arguments.dropFirst(3).compactMap({ Int($0) }) {
            print("page \(number):", HardWords.pick(from: segments(of: pdf.page(at: number - 1)!).flatMap { $0.sentences.map(\.text) }, most: 8, counts: counts).map(\.expression).joined(separator: ", "))
        }
    } else if arguments[1] == "notes" {
        // How long the reader waits for the first note on a page, and for all of them.
        let model = try await LocalAI.shared.model()
        for number in arguments.dropFirst(3).compactMap({ Int($0) }) {
            let start = Date()
            print("page \(number), \(model)")
            try await LocalAI.shared.explain(segments(of: pdf.page(at: number - 1)!).map { $0.sentences.map(\.text) }, terms: 5, words: 5, model: model) { print(String(format: "  %5.1f s  [%d] %@ … %@  %@", Date().timeIntervalSince(start), $0, $1.expression, $1.meaning, $1.explanation)) }
            print(String(format: "  %5.1f s  the end", Date().timeIntervalSince(start)))
        }
    } else if arguments[1] == "reuse" {
        // How many sentences find a translation made by PDF Reader, on pages that have any.
        let library = try! Library()
        var pages = 0, total = 0, found = 0, whole = 0
        for number in 1...pdf.pageCount {
            let saved = try! library.translations(of: book.id, page: number)
            if saved.isEmpty { continue }
            let sentences = segments(of: pdf.page(at: number - 1)!).flatMap(\.sentences)
            let here = sentences.filter { saved[sentenceKey($0.text)] != nil }.count
            pages += 1; total += sentences.count; found += here
            if here == sentences.count { whole += 1 }
        }
        print("book \(book.id): \(found) of \(total) sentences on \(pages) pages have a translation, \(whole) pages whole")
    } else if arguments[1] == "compare" {
        compare("book \(book.id)", pdf, with: arguments[3])
    } else {
        // Spread over the whole book.
        checkBoxes("book \(book.id)", pdf, pages: (1...8).map { max(1, pdf.pageCount * $0 / 9) }, japanese: (book.language == .japanese))
    }
}
