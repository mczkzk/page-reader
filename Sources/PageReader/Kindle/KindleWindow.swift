import PageText
import SwiftUI

/// Opens the window; for the menu and the shelf.
struct KindleButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("Kindle の画面を訳す…", systemImage: "text.viewfinder") { openWindow(id: "kindle") } }
}

/// A narrow window to stand beside Kindle, with the translation of the page Kindle shows.
struct KindleWindow: View {
    let kindle: Kindle

    var body: some View {
        VStack(spacing: 0) {
            if case .on(let title) = kindle.watching {
                HStack {
                    Circle().fill(.green).frame(width: 8, height: 8)
                    Text("接続中: \(title.isEmpty ? "Kindle" : title)").lineLimit(1).help(title)
                    if kindle.work == .translating { ProgressView().controlSize(.mini) }
                    Spacer()
                    PageMenu(translateAgain: kindle.again, explainAgain: kindle.explainAgain, showNotes: { kindle.explain() }) {}.disabled(kindle.work != .none)
                    Button("停止", systemImage: "stop.fill") { kindle.stop() }.help("Kindle の読み取りをやめる")
                }
                .font(.callout).padding(10)
                Divider()
            }
            if let message = kindle.message { Text(message).foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
            if kindle.watching == .off || kindle.watching == .choosing {
                VStack(alignment: .leading, spacing: 12) {
                    if kindle.page == nil {
                        Text("Kindle for Mac で開いている英語のページを読み取り、このウィンドウに訳を出します。ページをめくると、続けて訳します。")
                        Text("読み取るのは、選んだ Kindle のウィンドウだけです。画像と英文は保存しません。訳はこの Mac に残し、同じページをまた開いたときに使います。外には何も送りません。").foregroundStyle(.secondary)
                    }
                    Button { kindle.choose() } label: {
                        Text(kindle.watching == .choosing ? "選択画面で Kindle を選んでください" : "Kindle のウィンドウを選ぶ…").frame(maxWidth: .infinity)
                    }
                    .controlSize(.large).buttonStyle(.borderedProminent).disabled(kindle.watching == .choosing)
                }
                .padding(14)
            }
            if kindle.work == .reading {
                Label { Text("文字を読み取っています… (初回だけ 30 秒ほどかかります)") } icon: { ProgressView().controlSize(.small) }.foregroundStyle(.secondary).padding()
            } else if kindle.page?.texts.isEmpty == true {
                Text("このページには、読み取れる文字がありませんでした。").foregroundStyle(.secondary).padding()
            }
            KindleText(kindle: kindle).frame(maxWidth: .infinity, maxHeight: .infinity)
            NoteStatus(work: kindle.noteWork) { kindle.explain() }
        }
        .frame(minWidth: 320, minHeight: 360)
        .background(.background)
        // Nothing goes on looking at Kindle without this window.
        .onDisappear { kindle.stop() }
    }
}

/// The translation of every paragraph with its English below. Pointing at a sentence on either
/// marks the other. Words are now and then misread from the picture, and the English is where a
/// strange translation can be checked.
struct KindleText: NSViewRepresentable {
    let kindle: Kindle

    func makeNSView(context: Context) -> NSScrollView {
        let text = KindleTextView(usingTextLayoutManager: false)
        text.kindle = kindle
        return text.inScrollView()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? KindleTextView)?.show(kindle.paragraphs, kindle.page, kindle.notes, closed: kindle.closed, turn: kindle.turn)
    }
}

final class KindleTextView: PointableTextView {
    struct Place: Hashable { let paragraph, sentence: Int }
    weak var kindle: Kindle?
    private(set) var places: [(place: Place, range: NSRange)] = []
    /// Each note, and the words that it is about in the English above it.
    private(set) var notePlaces: [(paragraph: Int, note: NSRange, words: NSRange?)] = []
    private var shown: (paragraphs: [Kindle.Paragraph], notes: [Int: [Note]], closed: Set<Int>, turn: Int)?
    private var pointed: [NSRange] = []

    func show(_ paragraphs: [Kindle.Paragraph], _ page: WholePage?, _ notes: [Int: [Note]], closed: Set<Int>, turn: Int) {
        guard shown == nil || shown! != (paragraphs, notes, closed, turn) else { return }
        let turned = shown?.turn != turn
        shown = (paragraphs, notes, closed, turn)
        let whole = NSMutableAttributedString()
        let before = turned ? [] : places.map(\.range)
        (places, notePlaces) = ([], [])
        var asides: [NSRange] = []
        func style(indent: CGFloat, after: CGFloat) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            (style.lineHeightMultiple, style.paragraphSpacing, style.firstLineHeadIndent, style.headIndent) = (1.3, after, indent, indent)
            return style
        }
        func add(_ text: String, _ size: CGFloat, _ color: NSColor, _ style: NSParagraphStyle, _ place: Place? = nil) {
            if let place { places.append((place, NSRange(location: whole.length, length: (text as NSString).length))) }
            whole.append(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: style]))
        }
        let plain = style(indent: 0, after: 4), last = style(indent: 0, after: 14)
        // Otherwise the reader would look for these words on the page in vain.
        if page?.fromPrevious == true { add("↑ 前のページから続く文を、つなげて訳しています\n", 11, .secondaryLabelColor, plain) }
        for (i, paragraph) in paragraphs.enumerated() {
            let isOpen = !closed.contains(i), isWaiting = paragraph.translations.allSatisfy { $0 == nil }
            let first = isOpen && !isWaiting ? plain : last
            for (j, sentence) in paragraph.sentences.enumerated() {
                let translation = paragraph.translations[j]
                add(translation ?? sentence + " ", 14, translation == nil ? .tertiaryLabelColor : .labelColor, first, Place(paragraph: i, sentence: j))
                // Without a translation of its own, it is in the one of the first sentence.
                if let translation, !paragraph.translations.contains(""), !numbersAgree(sentence, translation) { add("(数字は原文で確認)", 11, .systemOrange, first) }
                if translation?.last?.isASCII == true { add(" ", 14, .labelColor, first) }
            }
            add("\n", 14, .labelColor, first)
            // Until it is translated, the English stands in its place already.
            guard isOpen, !isWaiting else { continue }
            let start = whole.length, explained = notes[i] ?? [], below = style(indent: 0, after: explained.isEmpty ? 14 : 5)
            for (j, sentence) in paragraph.sentences.enumerated() { add(sentence + " ", 12, .secondaryLabelColor, below, Place(paragraph: i, sentence: j)) }
            let english = SearchText(whole.attributedSubstring(from: NSRange(location: start, length: whole.length - start)).string)
            add("\n", 12, .labelColor, below)
            let notesStart = whole.length
            for (j, note) in explained.enumerated() {
                let written = note.written(isLast: j == explained.count - 1)
                let words = english.ranges(of: SearchText(note.expression)).first.map { NSRange(location: start + $0.location, length: $0.length) }
                notePlaces.append((i, NSRange(location: whole.length, length: written.length - 1), words))
                whole.append(written)
            }
            if !explained.isEmpty { asides.append(NSRange(location: notesStart, length: whole.length - notesStart - 1)) }
        }
        if page?.intoNext == true { add("↓ 次のページへ続く文を、つなげて訳しています\n", 11, .secondaryLabelColor, plain) }
        replace(with: whole, before: before, after: places.map(\.range))
        self.asides = asides
        pointed = []
        // A new page is read from its beginning.
        if turned { scroll(.zero) }
    }

    override func point(at index: Int?) {
        var ranges: [NSRange] = []
        if let index {
            if let place = places.first(where: { NSLocationInRange(index, $0.range) })?.place {
                ranges = places.filter { $0.place == place }.map(\.range)
                // On the translation alone a mark would mean nothing.
                if ranges.count < 2 { ranges = [] }
            } else if let place = notePlaces.first(where: { NSLocationInRange(index, $0.note) }) {
                ranges = [place.note] + (place.words.map { [$0] } ?? [])
            }
        }
        guard ranges != pointed else { return }
        pointed = ranges
        mark(ranges)
    }

    /// A click closes or opens the English of a paragraph.
    override func mouseDown(with event: NSEvent) {
        let index = characterIndex(at: event)
        // Comes back when the mouse is let go.
        super.mouseDown(with: event)
        // Selecting some words to copy is not a click on the paragraph.
        guard selectedRange().length == 0, let index, let paragraph = places.first(where: { NSLocationInRange(index, $0.range) })?.place.paragraph else { return }
        if kindle?.closed.remove(paragraph) == nil { kindle?.closed.insert(paragraph) }
    }
}
