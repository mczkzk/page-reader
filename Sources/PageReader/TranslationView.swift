import PageText
import PDFKit
import SwiftUI

/// The translation of the page, flowing in paragraphs, with every sentence able to be pointed at.
struct TranslationView: NSViewRepresentable {
    let reader: Reader

    func makeNSView(context: Context) -> NSScrollView {
        let text = PointedTextView(usingTextLayoutManager: false)
        text.reader = reader
        return text.inScrollView()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? PointedTextView else { return }
        text.show(reader.content, reader.translations, reader.explained)
        text.mark(reader.pointedAt ?? reader.aloud.spoken?.sentence)
        text.markNote(reader.pointedNote)
    }
}

final class PointedTextView: PointableTextView {
    weak var reader: Reader?
    private(set) var sentenceRanges: [(sentence: Sentence, range: NSRange)] = []
    private var shownPage: [PDFPage]?
    private var shown: [Sentence: String] = [:]
    private(set) var noteRanges: [NSRange] = []
    private var shownNotes: [Reader.Explained] = []
    private var markedNote: Int?
    private var marked: Sentence?

    func show(_ content: Reader.PageContent?, _ translations: [Sentence: String], _ notes: [Reader.Explained]) {
        let page = content?.pages
        guard page != shownPage || translations != shown || notes != shownNotes else { return }
        shownNotes = notes
        let turned = page != shownPage
        shownPage = page
        shown = translations
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.35
        style.paragraphSpacing = 12
        let tight = style.mutableCopy() as! NSMutableParagraphStyle
        tight.paragraphSpacing = 5
        let whole = NSMutableAttributedString()
        let before = turned ? [] : sentenceRanges.map(\.range)
        sentenceRanges = []
        noteRanges = Array(repeating: NSRange(), count: notes.count)
        var asides: [NSRange] = []
        for (i, paragraph) in (content?.paragraphs ?? []).enumerated() {
            let below = notes.indices.filter { notes[$0].paragraph == i }
            let style = below.isEmpty ? style : tight
            for sentence in paragraph.sentences {
                let translation = translations[sentence]
                // A sentence still waiting shows its original in gray.
                let piece = NSMutableAttributedString(string: translation ?? sentence.text + " ", attributes: [
                    .font: NSFont.systemFont(ofSize: 14),
                    .foregroundColor: translation == nil ? NSColor.tertiaryLabelColor : .labelColor,
                    .paragraphStyle: style,
                ])
                if let translation, !numbersAgree(sentence.text, translation) {
                    piece.append(NSAttributedString(string: "(数字は原文で確認)", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.systemOrange, .paragraphStyle: style]))
                }
                // Japanese needs no space between sentences, but a web address or a name left in English does.
                if translation?.last?.isASCII == true { piece.append(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 14), .paragraphStyle: style])) }
                sentenceRanges.append((sentence, NSRange(location: whole.length, length: piece.length)))
                whole.append(piece)
            }
            whole.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
            let start = whole.length
            for index in below {
                let written = notes[index].note.written(isLast: index == below.last)
                noteRanges[index] = NSRange(location: whole.length, length: written.length - 1)
                whole.append(written)
            }
            if whole.length > start { asides.append(NSRange(location: start, length: whole.length - start - 1)) }
        }
        replace(with: whole, before: before, after: sentenceRanges.map(\.range))
        self.asides = asides
        (marked, markedNote) = (nil, nil)
        if turned { scroll(.zero) }
    }

    func mark(_ sentence: Sentence?) {
        guard sentence != marked else { return }
        marked = sentence
        let range = sentenceRanges.first { $0.sentence == sentence }?.range
        mark(range.map { [$0] } ?? [])
        guard let range else { return }
        // Follow only when pointed at on the page, or the words would slip away under the pointer.
        if !isPointedAt { scrollRangeToVisible(range) }
    }

    private var isPointedAt: Bool {
        guard let window else { return false }
        return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func point(at index: Int?) {
        let sentence = index.flatMap { index in sentenceRanges.first { NSLocationInRange(index, $0.range) }?.sentence }
        if sentence != reader?.pointedAt { reader?.pointedAt = sentence }
        let note = index.flatMap { index in noteRanges.firstIndex { NSLocationInRange(index, $0) } }
        if note != reader?.pointedNote { reader?.pointedNote = note }
    }

    func markNote(_ note: Int?) {
        guard note != markedNote else { return }
        markedNote = note
        if let note, noteRanges.indices.contains(note) { mark([noteRanges[note]]) } else if marked == nil { mark([NSRange]()) }
    }
}
