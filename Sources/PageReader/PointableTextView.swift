import AppKit

/// Text to read, that tells which letter the pointer is on and can mark some of it.
class PointableTextView: NSTextView {
    /// The letter under the pointer, or `nil` when it is not on any.
    func point(at index: Int?) {}

    func inScrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        isEditable = false
        drawsBackground = false
        textContainerInset = NSSize(width: 14, height: 18)
        autoresizingMask = .width
        isVerticallyResizable = true
        scroll.documentView = self
        return scroll
    }

    func mark(_ ranges: [NSRange]) {
        guard let layoutManager else { return }
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0))
        for range in ranges { layoutManager.addTemporaryAttribute(.backgroundColor, value: pointedInText, forCharacterRange: range) }
    }

    func isMarked(_ range: NSRange) -> Bool { layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: range.location, effectiveRange: nil) != nil }

    func characterIndex(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return nil }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(point) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    /// The middle of a letter, in this view.
    func place(ofLetterAt index: Int) -> CGPoint? {
        guard let layoutManager, let textContainer else { return nil }
        let box = layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil), in: textContainer)
        return CGPoint(x: box.midX + textContainerOrigin.x, y: box.midY + textContainerOrigin.y)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.userInfo?["pointing"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["pointing": true]))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        point(at: characterIndex(at: event))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        point(at: nil)
    }
}
