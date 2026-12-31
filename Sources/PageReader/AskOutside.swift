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
    struct Part: Equatable, Identifiable {
        let id = UUID()
        let page: Int
        let area: CGRect
        var preview: NSImage?
    }

    enum What: Hashable { case page, several, parts }

    /// About as many pictures as a chat takes in one message.
    static let most = 10

    var isShown = false
    var what = What.page
    /// The pages the reader picked, in the order of the book. Until then, the one being read and the
    /// next, which follow the reader.
    var picked: [Int]?
    @ObservationIgnored private var clicked: Int?
    var parts: [Part] = []
    /// What is left for the reader to do, once the service has been opened.
    private(set) var asked: (service: Service, question: String)?
    private(set) var problem: String?

    /// A check looks at these instead of the browser and the reader's clipboard.
    @ObservationIgnored var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var clipboard = NSPasteboard.general

    func close() {
        (isShown, what, picked, clicked, parts, asked, problem) = (false, .page, nil, nil, [], nil, nil)
    }

    /// Picks a page or lets it go. `wholeRun`: all from the one clicked before.
    func click(_ page: Int, among shown: [Int], wholeRun: Bool) {
        let from = clicked
        clicked = page
        beginAnew()
        if shown.contains(page), !wholeRun { return picked = shown.filter { $0 != page } }
        var wanted = [page]
        if wholeRun, let from { wanted = from <= page ? Array(from...page) : Array((page...from).reversed()) }
        // Past the most a chat takes, the ones nearest the page clicked before are kept.
        picked = (shown + wanted.filter { !shown.contains($0) }.prefix(Self.most - shown.count)).sorted()
    }

    /// They go in the order they are read, whatever order they were framed in.
    func add(_ part: Part) {
        beginAnew()
        guard parts.count < Self.most else { return }
        parts.insert(part, at: parts.firstIndex { $0.page > part.page } ?? parts.count)
    }

    /// Called whenever the window with the question comes up, or something else is chosen in it.
    func beginAnew() { (asked, problem) = (nil, nil) }

    func ask(_ service: Service, _ document: PDFDocument, book: String, chapter: String?, pages: [Int], selection: String?, withVisual: Bool) {
        let pieces: [Part] = switch what {
        case .page, .several: pages.map { Part(page: $0, area: .null) }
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
    @AppStorage("askWithVisual") private var withVisual = true

    var body: some View {
        @Bindable var ask = reader.outside
        VStack(alignment: .leading, spacing: 12) {
            Text("外部の AI に聞く").font(.headline)
            Picker("聞く相手", selection: $service) { ForEach(AskOutside.Service.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
            Picker("見せる所", selection: $ask.what) {
                Text(pagesShown.count > 1 ? "今の見開き (\(AskOutside.list(pagesShown)) ページ)" : "今のページ (\(pagesShown.first ?? 1) ページ)").tag(AskOutside.What.page)
                Text("何ページか選ぶ").tag(AskOutside.What.several)
                Text(ask.parts.isEmpty ? "囲んだ所" : "囲んだ所 (\(ask.parts.count) か所)").tag(AskOutside.What.parts)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            // Of one height, so that nothing below moves when something else is chosen.
            VStack(alignment: .leading, spacing: 6) { preview }.frame(height: 130, alignment: .top)
            Toggle("動かせる図も作ってもらう", isOn: $withVisual)
            Divider()
            if let problem = ask.problem { Text(problem).foregroundStyle(.red) }
            if let asked = ask.asked { next(asked.service) } else {
                Text("題名、章の名前、選んだ文字は、\(service.takesQuestion ? "開くと" : "貼ると")\(service.rawValue) に渡ります。ページの画像は、貼るまで渡りません。").font(.caption).foregroundStyle(.secondary)
                Button("画像をコピーして \(service.rawValue) を開く") {
                    guard let document = reader.document, let book = reader.book else { return }
                    ask.ask(service, document, book: book.title, chapter: reader.chapter?.title, pages: ask.what == .several ? pagesPicked : pagesShown, selection: reader.selectedText, withVisual: withVisual)
                }
                .buttonStyle(.borderedProminent).disabled(ask.what == .several && pagesPicked.isEmpty || ask.what == .parts && ask.parts.isEmpty)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340, alignment: .leading).padding(16)
        .onAppear { ask.beginAnew() }
        .onChange(of: ask.what) { ask.beginAnew() }
        .onChange(of: service) { ask.beginAnew() }
    }

    private var pagesShown: [Int] { reader.content.map { content in content.pages.indices.map { content.number + $0 } } ?? [] }

    private var pagesPicked: [Int] {
        reader.outside.picked ?? pagesShown.first.map { [$0, $0 + 1].filter { $0 <= reader.document?.pageCount ?? 1 } } ?? []
    }

    /// What the AI will be shown.
    @ViewBuilder private var preview: some View {
        let ask = reader.outside
        switch ask.what {
        case .page:
            HStack(spacing: 8) { ForEach(pagesShown, id: \.self) { page in reader.thumbnails.map { PagePreview(number: page, thumbnails: $0).id(page) } } }.frame(height: 88)
            Text(reader.selectedText.map { "選んだ文字も伝えます: 「\($0)」" } ?? "このページを画像で渡します").lineLimit(1).font(.caption).foregroundStyle(.secondary)
        case .several:
            PagePicker(reader: reader, picked: pagesPicked)
            HStack {
                Text(pagesPicked.isEmpty ? "渡すページをクリックで選んでください" : "\(AskOutside.list(pagesPicked)) ページを \(pagesPicked.count) 枚で渡します" + (pagesPicked.count == AskOutside.most ? " (最大)" : "")).lineLimit(1)
                Spacer()
                if ask.picked != nil { Button("選び直す") { ask.picked = nil; ask.beginAnew() }.buttonStyle(.link) }
            }
            .font(.caption).foregroundStyle(.secondary)
        case .parts:
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(ask.parts) { part in PartPreview(part: part) { ask.parts.removeAll { $0.id == part.id }; ask.beginAnew() } }
                    if ask.parts.count < AskOutside.most {
                        Button {
                            ask.isShown = false
                            reader.marks.tool = .frame
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: Tool.frame.symbol).font(.title3)
                                Text(ask.parts.isEmpty ? "ページの上で囲む" : "もう 1 か所囲む").font(.caption)
                            }
                            .frame(width: 104, height: 70).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6)).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8).padding(.trailing, 8)
            }
            .defaultScrollAnchor(.trailing).defaultScrollAnchor(.leading, for: .alignment).frame(height: 102)
            Text(ask.parts.isEmpty ? "図や文をドラッグで囲むと、ここに並びます" : "\(ask.parts.count) か所を \(ask.parts.count) 枚で渡します").font(.caption).foregroundStyle(.secondary)
        }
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

private struct PagePreview: View {
    let number: Int
    let thumbnails: Thumbnails
    @State private var picture: NSImage?

    var body: some View {
        Group { if let picture { Image(nsImage: picture).resizable().scaledToFit() } else { Rectangle().fill(.quaternary).aspectRatio(0.7, contentMode: .fit) } }
            .overlay { Rectangle().stroke(.secondary.opacity(0.4)) }
            .accessibilityLabel("\(number) ページ")
            .task { picture = await thumbnails.picture(of: number) }
    }
}

/// Every page in one row. A click picks a page or lets it go; with Shift, all from the last one on.
private struct PagePicker: View {
    let reader: Reader
    let picked: [Int]

    var body: some View {
        let isFull = picked.count >= AskOutside.most
        ScrollViewReader { row in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(1...(reader.document?.pageCount ?? 1), id: \.self) { number in
                        let isPicked = picked.contains(number)
                        Button { reader.outside.click(number, among: picked, wholeRun: NSEvent.modifierFlags.contains(.shift)) } label: {
                            VStack(spacing: 2) {
                                if let thumbnails = reader.thumbnails {
                                    PagePreview(number: number, thumbnails: thumbnails).frame(width: 58, height: 80)
                                        .overlay { if isPicked { Rectangle().stroke(Color.accentColor, lineWidth: 3) } }
                                        .overlay(alignment: .topTrailing) { if isPicked { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Color.accentColor).padding(3) } }
                                }
                                Text("\(number)").font(.caption2).monospacedDigit().foregroundStyle(isPicked ? .primary : .secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).disabled(isFull && !isPicked).opacity(isFull && !isPicked ? 0.4 : 1)
                        .accessibilityAddTraits(isPicked ? .isSelected : [])
                        .help(isFull && !isPicked ? "一度に渡せるのは \(AskOutside.most) ページまでです" : "クリックで選ぶ、外す。Shift を押しながらで続けて選ぶ")
                    }
                }
                // Room for the frame around a picked page.
                .padding(.horizontal, 2).padding(.top, 2)
            }
            .frame(height: 108)
            .onAppear { row.scrollTo(picked.first ?? reader.content?.number ?? 1, anchor: .leading) }
        }
    }
}

private struct PartPreview: View {
    let part: AskOutside.Part
    let remove: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            Group { if let preview = part.preview { Image(nsImage: preview).resizable().scaledToFit() } }
                .frame(maxWidth: 130).frame(height: 70).fixedSize(horizontal: true, vertical: false)
                .overlay { Rectangle().stroke(.secondary.opacity(0.4)) }
                .overlay(alignment: .topTrailing) {
                    Button("この部分を外す", systemImage: "xmark.circle.fill", action: remove).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.white, .black.opacity(0.6)).help("この部分を外す").offset(x: 7, y: -7)
                }
            Text("\(part.page) ページ").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
