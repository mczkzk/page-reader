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
        NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view, reader] _ in
            MainActor.assumeIsolated {
                if let page = view?.currentPage { reader.show(page) }
            }
        }
        return view
    }

    func updateNSView(_ view: PointedPDFView, context: Context) {
        if view.document !== reader.document { view.document = reader.document }
        view.mark(reader.pointedAt)
    }
}

final class PointedPDFView: PDFView {
    weak var reader: Reader?
    private var marked: Sentence?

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
