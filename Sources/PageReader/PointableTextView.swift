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

    /// The notes below each paragraph. A line at their left tells them from the text.
    var asides: [NSRange] = [] { didSet { needsDisplay = true } }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer else { return }
        NSColor(hex: "#facc15").setFill()
        for aside in asides where NSMaxRange(aside) <= textStorage?.length ?? 0 {
            let box = layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: aside, actualCharacterRange: nil), in: textContainer)
            CGRect(x: textContainerOrigin.x + textContainer.lineFragmentPadding, y: box.minY + textContainerOrigin.y, width: 2, height: box.height).fill()
        }
    }

    /// Puts in a new text and leaves the line being read where it is on the screen, though more was
    /// put in above it. `before` and `after` are the same pieces of text in the old and the new one.
    func replace(with text: NSAttributedString, before: [NSRange], after: [NSRange]) {
        let top = visibleRect.minY
        func height(_ range: NSRange) -> CGFloat? { range.length > 0 ? place(ofLetterAt: range.location)?.y : nil }
        var kept: (index: Int, height: CGFloat)?
        // At the very top the reader sees the beginning, and goes on seeing it.
        if top > 1, before.count == after.count, let index = before.firstIndex(where: { height($0) ?? 0 > top }) { kept = (index, height(before[index])!) }
        textStorage?.setAttributedString(text)
        guard let kept, let now = height(after[kept.index]) else { return }
        // The view must have its new height before it can scroll that far.
        sizeToFit()
        scroll(CGPoint(x: 0, y: top + now - kept.height))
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
        guard !EdgeView.isPointedAt else { return }
        super.mouseMoved(with: event)
        point(at: characterIndex(at: event))
    }

    override func cursorUpdate(with event: NSEvent) { if !EdgeView.isPointedAt { super.cursorUpdate(with: event) } }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        point(at: nil)
    }
}
