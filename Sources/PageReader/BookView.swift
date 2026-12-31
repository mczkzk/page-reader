import PageText
import PDFKit
import SwiftUI

let markColor = NSColor.systemYellow.withAlphaComponent(0.45)

/// The pages of the book. PDFKit brings scrolling, zooming, selecting and copying.
struct BookView: NSViewRepresentable {
    let reader: Reader

    func makeNSView(context: Context) -> PointedPDFView {
        let view = PointedPDFView()
        view.reader = reader
        // Has to be there before the document, or pages already laid out get no layer.
        view.pageOverlayViewProvider = view
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.minScaleFactor = 0.25 * printedSize
        view.maxScaleFactor = 5 * printedSize
        reader.view = view
        return view
    }

    func updateNSView(_ view: PointedPDFView, context: Context) {
        if view.document !== reader.document { view.open(reader.document, at: reader.beginning) }
        view.mark(reader.pointedAt)
    }
}

/// PDFs measure in 1/72 inch and the screen in 1/96, so at 100% a page shows at its printed size.
let printedSize: CGFloat = 96 / 72
private let steps = [25, 33, 50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300, 400, 500]

final class PointedPDFView: PDFView {
    weak var reader: Reader?
    private var marked: Sentence?
    /// Where to begin, until the pages are laid out. Nothing is saved before that.
    private var beginning: Library.Position??

    // MARK: Position and zoom

    /// The page being read is the one crossing a line a little below the top of the view.
    private var readingLine: CGPoint { CGPoint(x: bounds.midX, y: isFlipped ? bounds.minY + 60 : bounds.maxY - 60) }

    func open(_ document: PDFDocument?, at position: Library.Position?) {
        layers = [:]
        beginning = .some(position)
        self.document = document
        needsLayout = true
        guard let clip = documentView?.enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.removeObserver(self)
        center.addObserver(self, selector: #selector(pagesMoved), name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(pagesMoved), name: .PDFViewScaleChanged, object: self)
    }

    override func layout() {
        super.layout()
        guard let position = beginning, document != nil, bounds.width > 50 else { return }
        // Once the first layout is over; PDFKit goes to the first page at its end.
        DispatchQueue.main.async { [self] in
            guard beginning != nil else { return }
            beginning = nil
            if let position { self.position = position }
            pagesMoved()
        }
    }

    @objc private func pagesMoved() {
        guard beginning == nil, let reader, document === reader.document else { return }
        reader.percent = Int((scaleFactor / printedSize * 100).rounded())
        if let page = page(for: readingLine, nearest: true) { reader.show(page) }
        reader.moved()
    }

    var position: Library.Position? {
        get {
            guard beginning == nil, let document, let page = page(for: readingLine, nearest: true) else { return nil }
            let box = page.bounds(for: displayBox)
            return .init(page: document.index(for: page) + 1, scroll: min(max((box.maxY - convert(readingLine, to: page).y) / box.height, 0), 1),
                         zoom: scaleFactor / printedSize, fitsWidth: autoScales)
        }
        set {
            guard let position = newValue else { return }
            if position.fitsWidth { autoScales = true } else { scaleFactor = position.zoom * printedSize }
            scroll(to: position)
        }
    }

    private func scroll(to position: Library.Position) {
        guard let document, let page = document.page(at: min(position.page, document.pageCount) - 1),
              let pages = documentView, let scroll = pages.enclosingScrollView else { return }
        layoutDocumentView()
        let box = page.bounds(for: displayBox)
        let wanted = pages.convert(convert(CGPoint(x: box.midX, y: box.maxY - position.scroll * box.height), from: page), from: self)
        let now = pages.convert(readingLine, from: self)
        var origin = scroll.contentView.bounds.origin
        origin.y += wanted.y - now.y
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: origin, size: scroll.contentView.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Keeps the same words at the reading line.
    private func zoom(_ change: () -> Void) {
        guard let before = position else { return }
        change()
        scroll(to: before)
        pagesMoved()
    }

    func zoom(toPercent percent: Int) { zoom { scaleFactor = CGFloat(percent) / 100 * printedSize } }
    func fitWidth() { zoom { autoScales = true } }
    func larger() { if let next = steps.first(where: { $0 > reader?.percent ?? 100 }) { zoom(toPercent: next) } }
    func smaller() { if let next = steps.last(where: { $0 < reader?.percent ?? 100 }) { zoom(toPercent: next) } }

    // PDFKit has steps of its own, and does not keep the words in their place.
    override func zoomIn(_ sender: Any?) { larger() }
    override func zoomOut(_ sender: Any?) { smaller() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            // "+" needs Shift on most keyboards; the key alone gives "=" or, on a Japanese one, ";".
            case "+", "=", ";": larger(); return true
            case "-": smaller(); return true
            case "0": zoom(toPercent: 100); return true
            case "9": fitWidth(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Pointing

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["pointing"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["pointing": true]))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let reader, let page = page(for: point, nearest: false) else { return }
        let sentence = reader.sentence(at: convert(point, to: page), on: page)
        if sentence != reader.pointedAt { reader.pointedAt = sentence }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        reader?.pointedAt = nil
    }

    func mark(_ sentence: Sentence?) {
        guard sentence != marked else { return }
        marked = sentence
        for layer in layers.values { layer.boxes = [] }
        guard let sentence, let content = reader?.content else { return }
        layer(for: content.page).boxes = content.places.first { $0.sentence == sentence }?.boxes ?? []
    }

    private var layers: [ObjectIdentifier: MarkLayer] = [:]

    func layer(for page: PDFPage) -> MarkLayer {
        if let layer = layers[ObjectIdentifier(page)] { return layer }
        let layer = MarkLayer()
        layer.origin = page.bounds(for: displayBox).origin
        layers[ObjectIdentifier(page)] = layer
        return layer
    }
}

extension PointedPDFView: PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? { layer(for: page) }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        layers[ObjectIdentifier(page)] = nil
    }
}

/// Lies over one page and shows the mark, without the page itself being drawn again.
final class MarkLayer: NSView {
    /// In page points, as PDFKit gives them.
    var boxes: [CGRect] = [] { didSet { if boxes != oldValue { needsDisplay = true } } }
    var origin = CGPoint.zero

    override func draw(_ dirtyRect: NSRect) {
        markColor.setFill()
        for box in boxes { NSBezierPath(roundedRect: box.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill() }
    }

    // The page below takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
