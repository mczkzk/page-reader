import AppKit
import Observation
import PageText
import PDFKit
import SwiftUI

/// Studying a passage with an AI outside this Mac. Only ever by the reader's own click: the app
/// copies pictures of the pages, opens the service in the browser with the question typed in, and
/// the reader pastes and sends. No request of its own, and no key.
@MainActor @Observable
final class AskOutside {
    /// `link` takes the question where the service can. These links are not promised by the services:
    /// ChatGPT's was seen working in December 2026, Claude's has been reported broken at times, and
    /// Gemini has none (Google's developer forum, November 2026).
    enum Service: String, CaseIterable {
        case chatGPT = "ChatGPT", claude = "Claude", gemini = "Gemini"
        var takesQuestion: Bool { self != .gemini }
        func link(_ question: String) -> URL {
            // Too long a link cannot be opened.
            let words = question.prefix(3000).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return switch self {
            case .chatGPT: URL(string: "https://chatgpt.com/?q=\(words)")!
            case .claude: URL(string: "https://claude.ai/new?q=\(words)")!
            case .gemini: URL(string: "https://gemini.google.com/app")!
            }
        }
    }

    /// A framed part of a page, in the page's own points.
    struct Part: Equatable {
        let page: Int
        let area: CGRect
    }

    enum What: Hashable { case page, range, parts }

    /// About as many pictures as a chat takes in one message.
    static let most = 10

    var isShown = false
    var what = What.page
    var first = 1
    var last = 1
    var parts: [Part] = []
    /// What is left for the reader to do, once the service has been opened.
    private(set) var asked: (service: Service, question: String)?
    private(set) var problem: String?

    /// A check looks at these instead of the browser and the reader's clipboard.
    @ObservationIgnored var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var clipboard = NSPasteboard.general

    func close() {
        (isShown, what, parts, asked, problem) = (false, .page, [], nil, nil)
    }

    /// Called whenever the window with the question comes up, or something else is chosen in it.
    func beginAnew() { (asked, problem) = (nil, nil) }

    func ask(_ service: Service, _ document: PDFDocument, book: String, chapter: String?, pages: [Int], selection: String?, withVisual: Bool) {
        let pieces: [Part] = switch what {
        case .page: pages.map { Part(page: $0, area: .null) }
        case .range: (min(first, last)...max(first, last)).map { Part(page: $0, area: .null) }
        case .parts: parts
        }
        let question = Self.question(book: book, chapter: chapter, pages: pieces.map(\.page), areParts: what == .parts, selection: what == .page ? selection : nil, withVisual: withVisual)
        do {
            try copy(pieces.compactMap { part in document.page(at: part.page - 1).flatMap { Self.picture(of: $0, part.area) }.map { (part.page, $0) } })
            open(service.link(question))
            asked = (service, question)
        } catch { problem = "ページの画像を用意できませんでした。\(error.localizedDescription)" }
    }

    func copyQuestion() {
        guard let asked else { return }
        clipboard.clearContents()
        clipboard.setString(asked.question, forType: .string)
    }

    // MARK: The question

    static func question(book: String, chapter: String?, pages: [Int], areParts: Bool, selection: String?, withVisual: Bool) -> String {
        let place = "「\(book)」" + (chapter.map { "の「\($0)」" } ?? ""), numbers = list(Array(Set(pages)).sorted()) + " ページ"
        let pictures = pages.count == 1 ? "貼り付けた画像 (この本の一部)" : areParts ? "貼り付けた \(pages.count) 枚の画像 (この本の \(numbers)の一部、順番どおり)" : "貼り付けた画像 (この本の \(numbers)、順番どおり)"
        var lines = ["本\(place) (\(numbers)) を読んでいます。\(pictures)について質問です。"]
        if let selection { lines.append("とくに、次の部分を知りたいです。\n> " + selection.prefix(1500)) }
        lines.append("これはどういうことか、何を言おうとしているのかを、初心者にも分かるように丁寧に解説してください。")
        if withVisual { lines.append("あわせて、仕組みが目で見て分かるように、自分で動かして確かめられるインタラクティブなビジュアルも作ってください。") }
        return lines.joined(separator: "\n\n")
    }

    /// As a reader would say them: "2〜4、7".
    static func list(_ pages: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for page in pages { if let last = runs.last, last.upperBound == page - 1 { runs[runs.count - 1] = last.lowerBound...page } else { runs.append(page...page) } }
        return runs.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)〜\($0.upperBound)" }.joined(separator: "、")
    }

    // MARK: The pictures

    /// A page as it is printed, or a part of it, large enough to read small letters.
    static func picture(of page: PDFPage, _ area: CGRect) -> Data? {
        let box = page.bounds(for: .cropBox), part = area.isNull ? box : area.intersection(box)
        guard part.width > 1, part.height > 1 else { return nil }
        let scale = min(3, 2000 / max(part.width, part.height)), size = CGSize(width: (part.width * scale).rounded(), height: (part.height * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        context.scaleBy(x: scale, y: scale)
        // PDFKit draws the crop box with its corner at the origin.
        context.translateBy(x: box.minX - part.minX, y: box.minY - part.minY)
        page.draw(with: .cropBox, to: context)
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "page-reader")/pages-to-ask")

    /// One picture is copied as such. Several cannot be, so they are copied as files, as the Finder
    /// does it. Without the question: a chat that is given both takes only the pictures.
    private func copy(_ pictures: [(page: Int, data: Data)]) throws {
        guard !pictures.isEmpty else { throw CocoaError(.fileReadUnknown) }
        let files = FileManager.default
        // Those of the last question.
        for old in (try? files.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where old.pathExtension == "png" { try? files.removeItem(at: old) }
        if pictures.count == 1 {
            clipboard.clearContents()
            clipboard.setData(pictures[0].data, forType: .png)
            return
        }
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let urls = try pictures.enumerated().map { index, picture in
            let url = Self.folder.appendingPathComponent(String(format: "%02d-page-%d.png", index + 1, picture.page))
            try picture.data.write(to: url)
            return url as NSURL
        }
        clipboard.clearContents()
        clipboard.writeObjects(urls)
    }
}

/// What the button above the pages opens.
struct AskOutsideView: View {
    let reader: Reader
    @AppStorage("askService") private var service = AskOutside.Service.chatGPT
    @AppStorage("askWithVisual") private var withVisual = false

    var body: some View {
        @Bindable var ask = reader.outside
        let count = reader.document?.pageCount ?? 1
        VStack(alignment: .leading, spacing: 12) {
            Text("外部の AI に聞く").font(.headline)
            Picker("聞く相手", selection: $service) { ForEach(AskOutside.Service.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
            Picker("見せる所", selection: $ask.what) {
                Text(pagesShown.count > 1 ? "今の見開き (\(AskOutside.list(pagesShown)) ページ)" : "今のページ (\(pagesShown.first ?? 1) ページ)").tag(AskOutside.What.page)
                Text("何ページか続けて").tag(AskOutside.What.range)
                Text(ask.parts.isEmpty ? "囲んだ所" : "囲んだ所 (\(ask.parts.count) か所)").tag(AskOutside.What.parts)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            switch ask.what {
            case .page:
                if let selection = reader.selectedText { Text("選んだ文字も伝えます: 「\(selection)」").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            case .range:
                HStack {
                    TextField("はじめ", value: $ask.first, format: .number.grouping(.never)).frame(width: 60)
                    Text("から")
                    TextField("おわり", value: $ask.last, format: .number.grouping(.never)).frame(width: 60)
                    Text("ページまで")
                }
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).labelsHidden()
                if !isRangeRight(count) { Text("1 から \(count) までで、一度に \(AskOutside.most) ページまでです。").font(.caption).foregroundStyle(.red) }
            case .parts:
                HStack {
                    Button(ask.parts.isEmpty ? "ページの上で囲む" : "もう 1 か所囲む", systemImage: Tool.frame.symbol) {
                        ask.isShown = false
                        reader.marks.tool = .frame
                    }
                    .disabled(ask.parts.count >= AskOutside.most)
                    if !ask.parts.isEmpty { Button("やり直す") { ask.parts = [] } }
                }
            }
            Toggle("動かせる図も作ってもらう", isOn: $withVisual)
            Divider()
            if let problem = ask.problem { Text(problem).foregroundStyle(.red) }
            if let asked = ask.asked { next(asked.service) } else {
                Text("題名、章の名前、選んだ文字は、\(service.takesQuestion ? "開くと" : "貼ると")\(service.rawValue) に渡ります。ページの画像は、貼るまで渡りません。").font(.caption).foregroundStyle(.secondary)
                Button("画像をコピーして \(service.rawValue) を開く") {
                    guard let document = reader.document, let book = reader.book else { return }
                    ask.ask(service, document, book: book.title, chapter: reader.chapter?.title, pages: pagesShown, selection: reader.selectedText, withVisual: withVisual)
                }
                .buttonStyle(.borderedProminent).disabled(ask.what == .range && !isRangeRight(count) || ask.what == .parts && ask.parts.isEmpty)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 300, alignment: .leading).padding(16)
        .onAppear {
            ask.beginAnew()
            if ask.what != .range { (ask.first, ask.last) = (pagesShown.first ?? 1, min((pagesShown.first ?? 1) + 1, count)) }
        }
        .onChange(of: ask.what) { ask.beginAnew() }
        .onChange(of: service) { ask.beginAnew() }
    }

    private var pagesShown: [Int] { reader.content.map { content in content.pages.indices.map { content.number + $0 } } ?? [] }

    private func isRangeRight(_ count: Int) -> Bool {
        let ask = reader.outside, range = min(ask.first, ask.last)...max(ask.first, ask.last)
        return range.lowerBound >= 1 && range.upperBound <= count && range.count <= AskOutside.most
    }

    @ViewBuilder private func next(_ service: AskOutside.Service) -> some View {
        if service.takesQuestion {
            Text("\(service.rawValue) を開きました。質問文は入力済みです。**⌘V で画像を貼って**、送信してください。")
            Button("質問文をコピー") { reader.outside.copyQuestion() }.help("質問文が入っていなかったときに")
        } else {
            Text("\(service.rawValue) を開きました。質問文を自動で入れられないので、2 回貼ります。\n1. ⌘V で画像を貼る\n2. 下のボタンで質問文をコピーする\n3. もう一度 ⌘V で貼って送信する")
            Button("質問文をコピー") { reader.outside.copyQuestion() }.buttonStyle(.borderedProminent)
        }
    }
}
