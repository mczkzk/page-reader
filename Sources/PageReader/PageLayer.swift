import AppKit
import PageText

// Blue as in PDF Reader. Not yellow: that is what the marker looks like.
let pointedOnPage = NSColor(hex: "#3b82f6").withAlphaComponent(0.25)
let pointedInText = NSColor(hex: "#3b82f6").withAlphaComponent(0.2)

/// Lies over one page and shows the marks and the sentence pointed at, without the page itself
/// being drawn again. The page below takes the clicks.
final class PageLayer: NSView {
    /// Where the sentence pointed at is, in the page's own points (from the bottom left).
    var boxes: [CGRect] = [] { didSet { if boxes != oldValue { inks.needsDisplay = true } } }
    /// Where the words looked for are, in the page's own points, and which of them was gone to.
    var found: [CGRect] = [] { didSet { if found != oldValue { inks.needsDisplay = true } } }
    var foundNow: [CGRect] = [] { didSet { if foundNow != oldValue { inks.needsDisplay = true } } }
    var marks: [Mark] = [] {
        didSet {
            guard marks != oldValue else { return }
            inks.needsDisplay = true
            notes.needsDisplay = true
        }
    }
    /// The stroke being drawn.
    var stroke: Mark? { didSet { inks.needsDisplay = true } }
    /// The part being framed, in the page's own points.
    var framed: CGRect? { didSet { inks.needsDisplay = true } }
    /// The visible part of the page.
    let page: CGRect

    private lazy var inks = Drawing { [unowned self] in drawInks() }
    private lazy var notes = Drawing { [unowned self] in drawNotes() }

    init(page: CGRect) {
        self.page = page
        super.init(frame: CGRect(origin: .zero, size: page.size))
        for view in [inks, notes] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        // Like ink on paper: the letters stay black under a highlight.
        inks.wantsLayer = true
        inks.layerUsesCoreImageFilters = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        inks.layer?.compositingFilter = "multiplyBlendMode"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// From a mark's points (from the top left) to this view's.
    private func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: page.height - point.y) }
    private func flipped(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: page.height - box.maxY, width: box.width, height: box.height) }

    private func drawInks() {
        pointedOnPage.setFill()
        for box in boxes { NSBezierPath(roundedRect: box.offsetBy(dx: -page.minX, dy: -page.minY).insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill() }
        for (places, color) in [(found, NSColor(hex: "#fde68a")), (foundNow, NSColor(hex: "#fb923c"))] {
            color.setFill()
            for box in places { NSBezierPath(roundedRect: box.offsetBy(dx: -page.minX, dy: -page.minY).insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill() }
        }
        if let framed {
            let path = NSBezierPath(rect: framed.offsetBy(dx: -page.minX, dy: -page.minY))
            NSColor(hex: "#3b82f6").withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor(hex: "#3b82f6").setStroke()
            path.lineWidth = 1.5
            path.setLineDash([5, 3], count: 2, phase: 0)
            path.stroke()
        }
        for mark in marks + (stroke.map { [$0] } ?? []) {
            let color = NSColor(hex: mark.color)
            switch mark.shape {
            case .highlight(let boxes, let comment):
                color.withAlphaComponent(0.45).setFill()
                for box in boxes { NSBezierPath(roundedRect: flipped(box), xRadius: 2, yRadius: 2).fill() }
                // A dot at the end of a highlight that has a comment.
                if comment != nil, let last = boxes.last {
                    let corner = flipped(CGPoint(x: last.maxX, y: last.minY))
                    let dot = NSBezierPath(ovalIn: CGRect(x: corner.x - 3, y: corner.y - 3, width: 6, height: 6))
                    color.setFill()
                    dot.fill()
                    NSColor.black.withAlphaComponent(0.45).setStroke()
                    dot.lineWidth = 0.75
                    dot.stroke()
                }
            case .ink(let points, let width):
                guard let first = points.first else { continue }
                let path = NSBezierPath()
                path.move(to: flipped(first))
                // A single point is drawn as a dot: a line of no length with round ends.
                for point in points.count == 1 ? points : Array(points.dropFirst()) { path.line(to: flipped(point)) }
                path.lineWidth = width
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                color.setStroke()
                path.stroke()
            case .note: break
            }
        }
    }

    private func drawNotes() {
        for mark in marks {
            guard case .note(let corner) = mark.shape else { continue }
            let box = flipped(CGRect(origin: corner, size: CGSize(width: Mark.noteSize, height: Mark.noteSize)))
            let paper = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
            NSColor(hex: mark.color).setFill()
            paper.fill()
            NSColor.black.withAlphaComponent(0.25).setStroke()
            paper.lineWidth = 0.5
            paper.stroke()
            NSColor.black.withAlphaComponent(0.65).setFill()
            for (row, width) in [(0.72, 0.6), (0.5, 0.6), (0.28, 0.35)] {
                CGRect(x: box.minX + box.width * 0.2, y: box.minY + box.height * row - 0.6, width: box.width * width, height: 1.2).fill()
            }
        }
    }

    private final class Drawing: NSView {
        let work: () -> Void
        init(_ work: @escaping () -> Void) {
            self.work = work
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) { work() }
    }
}
