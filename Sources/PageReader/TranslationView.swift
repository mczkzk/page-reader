import PageText
import SwiftUI

/// The translation of the page, flowing in paragraphs, with every sentence able to be pointed at.
struct TranslationView: NSViewRepresentable {
    let reader: Reader

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let text = PointedTextView(usingTextLayoutManager: false)
        text.reader = reader
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 14, height: 18)
        text.autoresizingMask = .width
        text.isVerticallyResizable = true
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? PointedTextView else { return }
        text.show(reader.content, reader.translations)
        text.mark(reader.pointedAt)
    }
}

final class PointedTextView: NSTextView {
    weak var reader: Reader?
    private(set) var sentenceRanges: [(sentence: Sentence, range: NSRange)] = []
    private var shownPage: ObjectIdentifier?
    private var shown: [Sentence: String] = [:]
    private var marked: Sentence?

    func show(_ content: Reader.PageContent?, _ translations: [Sentence: String]) {
        let page = content.map { ObjectIdentifier($0.page) }
        guard page != shownPage || translations != shown else { return }
        let turned = page != shownPage
        shownPage = page
        shown = translations
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.35
        style.paragraphSpacing = 12
        let whole = NSMutableAttributedString()
        sentenceRanges = []
        for paragraph in content?.paragraphs ?? [] {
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
        }
        textStorage?.setAttributedString(whole)
        marked = nil
        if turned { scroll(.zero) }
    }

    func mark(_ sentence: Sentence?) {
        guard sentence != marked, let layoutManager else { return }
        marked = sentence
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0))
        guard let sentence, let range = sentenceRanges.first(where: { $0.sentence == sentence })?.range else { return }
        layoutManager.addTemporaryAttribute(.backgroundColor, value: markColor, forCharacterRange: range)
        // Follow only when pointed at on the page, or the words would slip away under the pointer.
        if !isPointedAt { scrollRangeToVisible(range) }
    }

    private var isPointedAt: Bool {
        guard let window else { return false }
        return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.userInfo?["pointing"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["pointing": true]))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let layoutManager, let textContainer, let reader, layoutManager.numberOfGlyphs > 0 else { return }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        let onText = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(point)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        let sentence = onText ? sentenceRanges.first { NSLocationInRange(index, $0.range) }?.sentence : nil
        if sentence != reader.pointedAt { reader.pointedAt = sentence }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        reader?.pointedAt = nil
    }
}
