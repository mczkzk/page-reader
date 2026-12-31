import PageText
import PDFKit
import SwiftUI

/// The pages of the book. PDFKit brings scrolling, zooming, selecting and copying.
struct BookView: NSViewRepresentable {
    let reader: Reader

    func makeNSView(context: Context) -> PointedPDFView {
        let view = PointedPDFView()
        view.reader = reader
        // Has to be there before the document, or pages already laid out get no layer.
        view.pageOverlayViewProvider = view
        view.delegate = view.links
        view.displaysAsBook = true
        view.autoScales = true
        view.backgroundColor = NSColor(name: nil) { NSColor(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "#262626" : "#e5e5e5") }
        view.minScaleFactor = 0.25 * printedSize
        view.maxScaleFactor = 5 * printedSize
        reader.view = view
        return view
    }

    func updateNSView(_ view: PointedPDFView, context: Context) {
        if view.document !== reader.document { view.open(reader.document, at: reader.beginning) }
        view.mark(reader.markedOnPage)
        view.show(reader.marks.all)
        view.showFound(reader.finder.hits, now: reader.finder.now)
        view.tool = reader.marks.tool
    }
}

/// PDFs measure in 1/72 inch and the screen in 1/96, so at 100% a page shows at its printed size.
let printedSize: CGFloat = 96 / 72
private let steps = [25, 33, 50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300, 400, 500]

final class PointedPDFView: PDFView {
    weak var reader: Reader?
    let links = Links()
    private var marked: (page: Int, boxes: [CGRect])?
    /// Where to begin, until the pages are laid out. Nothing is saved before that.
    private var beginning: Library.Position??

    // MARK: Position and zoom

    /// The page being read is the one crossing a line a little below the top of the view.
    private var readingLine: CGPoint { CGPoint(x: bounds.midX, y: isFlipped ? bounds.minY + 60 : bounds.maxY - 60) }

    func open(_ document: PDFDocument?, at position: Library.Position?) {
        layers = [:]
        beginning = .some(position)
        displayMode = mode(position?.arrangement ?? .continuous)
        linked = []
        self.document = document
        // Coming from a later page than this book has, PDFKit would know of no current page at all.
        if let first = document?.page(at: 0) { go(to: first) }
        needsLayout = true
        watch()
        // A layout asked for while one is going on may never come.
        begin()
    }

    /// Goes to where the book was left, once there is room for it.
    private func begin() {
        guard beginning != nil, document != nil, bounds.width > 50 else { return }
        // Once the first layout is over; PDFKit goes to the first page at its end.
        DispatchQueue.main.async { [self] in
            guard let position = beginning else { return }
            beginning = nil
            if let position { self.position = position }
            pagesMoved()
            // The keys act on the pages of a book just opened. Otherwise the window gives them to the
            // field for the page number, and a key for a tool would be typed into it.
            window?.makeFirstResponder(self)
        }
    }

    private func watch() {
        let center = NotificationCenter.default
        center.removeObserver(self)
        center.addObserver(self, selector: #selector(pagesMoved), name: .PDFViewScaleChanged, object: self)
        center.addObserver(self, selector: #selector(pagesMoved), name: .PDFViewPageChanged, object: self)
        center.addObserver(self, selector: #selector(selected), name: .PDFViewSelectionChanged, object: self)
        // PDFKit makes another one for another arrangement.
        guard let clip = documentView?.enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(pagesMoved), name: NSView.boundsDidChangeNotification, object: clip)
    }

    /// The place to go back to once the pages are laid out for another size of the window, which
    /// changes their scale when they fit it.
    private var resizing: Library.Position?

    override func setFrameSize(_ size: NSSize) {
        if size != frame.size, resizing == nil { resizing = position }
        super.setFrameSize(size)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if let place = resizing {
            scroll(to: place)
            resizing = nil
            pagesMoved()
        }
        begin()
    }

    @objc private func selected() {
        let words = currentSelection?.string.map(joined).flatMap { $0.isEmpty ? nil : $0 }
        if words != reader?.selectedText { reader?.selectedText = words }
    }

    /// The selected words in 【】, with some of the page before and after them.
    var selectionAround: String? {
        guard let selection = currentSelection, let page = selection.pages.first, let text = page.string as NSString?, selection.numberOfTextRanges(on: page) > 0 else { return nil }
        let range = selection.range(at: 0, on: page)
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        let from = max(0, range.location - 200), to = min(text.length, NSMaxRange(range) + 200)
        return joined(text.substring(with: NSRange(location: from, length: range.location - from)) + "【" + text.substring(with: range) + "】" + text.substring(with: NSRange(location: NSMaxRange(range), length: to - NSMaxRange(range))))
    }

    @objc private func pagesMoved() {
        guard beginning == nil, resizing == nil, let reader, let document, document === reader.document else { return }
        reader.percent = Int((scaleFactor / printedSize * 100).rounded())
        for page in visiblePages { linkAddresses(on: page) }
        if let page = pageBeingRead {
            let number = document.index(for: page) + 1
            reader.show((displayMode == .twoUp ? spread(of: number, pageCount: document.pageCount) : [number]).compactMap { document.page(at: $0 - 1) })
        }
        reader.moved()
    }

    private var linked: Set<ObjectIdentifier> = []

    /// Many books only print a web address. Only on the screen: the PDF itself is never changed.
    private func linkAddresses(on page: PDFPage) {
        guard linked.insert(ObjectIdentifier(page)).inserted, let text = page.string, text.contains("http") else { return }
        let made = page.annotations.filter { $0.type == "Link" }.map(\.bounds)
        for (range, url) in addresses(in: text) {
            for box in boxes(of: range, on: page) where !made.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(CGPoint(x: box.midX, y: box.midY)) }) {
                let link = PDFAnnotation(bounds: box, forType: .link, withProperties: nil), border = PDFBorder()
                border.lineWidth = 0
                (link.border, link.url) = (border, url)
                page.addAnnotation(link)
            }
        }
    }

    private var pageBeingRead: PDFPage? { displayMode == .singlePageContinuous ? page(for: readingLine, nearest: true) : currentPage }

    var position: Library.Position? {
        get {
            guard beginning == nil, let document, let page = pageBeingRead else { return nil }
            let box = page.bounds(for: displayBox)
            return .init(page: document.index(for: page) + 1, scroll: min(max((box.maxY - convert(readingLine, to: page).y) / box.height, 0), 1),
                         zoom: scaleFactor / printedSize, fits: autoScales, arrangement: arrangement)
        }
        set {
            guard let position = newValue else { return }
            if position.fits { autoScales = true } else { scaleFactor = position.zoom * printedSize }
            scroll(to: position)
        }
    }

    private func scroll(to position: Library.Position) {
        guard let document, let page = document.page(at: min(position.page, document.pageCount) - 1) else { return }
        layoutDocumentView()
        // Only the pages shown have a place when they are turned one by one.
        if displayMode != .singlePageContinuous {
            go(to: page)
            layoutDocumentView()
        }
        guard let pages = documentView, let scroll = pages.enclosingScrollView else { return }
        let box = page.bounds(for: displayBox)
        let wanted = pages.convert(convert(CGPoint(x: box.midX, y: box.maxY - position.scroll * box.height), from: page), from: self)
        let now = pages.convert(readingLine, from: self)
        var origin = scroll.contentView.bounds.origin
        origin.y += wanted.y - now.y
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: origin, size: scroll.contentView.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Pages

    private var arrangement: Library.Arrangement { displayMode == .twoUp ? .spread : displayMode == .singlePage ? .single : .continuous }
    private func mode(_ arrangement: Library.Arrangement) -> PDFDisplayMode { [.continuous: .singlePageContinuous, .single: .singlePage, .spread: .twoUp][arrangement]! }

    func arrange(_ arrangement: Library.Arrangement) {
        guard var position, displayMode != mode(arrangement) else { return }
        // What was at the reading line may be out of sight in the other arrangement, and the page
        // is what matters: from its top, and as large as it fits.
        if arrangement != .continuous { (position.scroll, position.fits) = (0, true) }
        displayMode = mode(arrangement)
        watch()
        self.position = position
        pagesMoved()
    }

    /// `top`: how far down the page, in page points.
    func go(to number: Int, top: Double = 0) {
        guard let page = document?.page(at: number - 1) else { return }
        go(to: number, scroll: top / page.bounds(for: displayBox).height)
    }

    func go(to number: Int, scroll: Double) {
        guard var position else { return }
        (position.page, position.scroll) = (number, scroll)
        self.scroll(to: position)
        pagesMoved()
    }

    /// Shows words that were found, and leaves the page alone when they are in sight already.
    func reveal(_ hit: Hit) {
        guard let page = document?.page(at: hit.page - 1), let first = boxes(of: hit.range, on: page).first else { return go(to: hit.page) }
        reveal(first, on: hit.page)
    }

    func reveal(_ first: CGRect, on number: Int) {
        guard let page = document?.page(at: number - 1) else { return }
        let box = page.bounds(for: displayBox)
        // Clear of the toolbar above and the buttons below.
        let clear = bounds.insetBy(dx: 0, dy: 60)
        if reader?.content?.pages.contains(page) != true || !(clear.minY...clear.maxY).contains(convert(first, from: page).midY) {
            // With some lines above them, but not so many that the page before counts as the one read.
            go(to: number, top: max(0, box.maxY - first.maxY - bounds.height / 4 / scaleFactor))
        }
        // Sideways, when the page is larger than the window.
        guard let pages = documentView, let scroll = pages.enclosingScrollView else { return }
        let shown = convert(first, from: page)
        guard shown.minX < bounds.minX || shown.maxX > bounds.maxX else { return }
        var origin = scroll.contentView.bounds.origin
        origin.x += pages.convert(CGPoint(x: shown.midX, y: 0), from: self).x - pages.convert(CGPoint(x: bounds.midX, y: 0), from: self).x
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: origin, size: scroll.contentView.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func turn(by step: Int) {
        guard let document, let position else { return }
        let shown = displayMode == .twoUp ? spread(of: position.page, pageCount: document.pageCount) : [position.page]
        let next = step > 0 ? shown.last! + 1 : shown[0] - 1
        if (1...document.pageCount).contains(next) { go(to: next) }
    }

    func canTurn(by step: Int) -> Bool {
        guard let document, let first = reader?.content?.number else { return false }
        return step < 0 ? first > 1 : first + (reader?.content?.pages.count ?? 1) <= document.pageCount
    }

    var turnsPages: Bool { displayMode != .singlePageContinuous }

    /// Keeps the same words at the reading line.
    private func zoom(_ change: () -> Void) {
        guard let before = position else { return }
        change()
        scroll(to: before)
        pagesMoved()
    }

    func zoom(toPercent percent: Int) { zoom { scaleFactor = CGFloat(percent) / 100 * printedSize } }
    /// PDFKit's own way fits the width while scrolling, and the whole page when pages are turned.
    func fitWidth() { if turnsPages { fit { $0.width / $1.width } } else { fitWindow() } }
    func fitPage() { if turnsPages { fitWindow() } else { fit { min($0.width / $1.width, $0.height / $1.height) } } }
    func fitWindow() { zoom { autoScales = true } }

    private func fit(_ scale: (CGSize, CGSize) -> CGFloat) {
        guard let page = pageBeingRead else { return }
        let box = page.bounds(for: displayBox), isTurned = page.rotation % 180 != 0, across = displayMode == .twoUp ? 2.0 : 1
        let size = CGSize(width: (isTurned ? box.height : box.width) * across, height: isTurned ? box.width : box.height)
        // The gaps around the pages and the scroll bar.
        let wanted = scale(CGSize(width: bounds.width - 30, height: bounds.height - 20), size)
        zoom { scaleFactor = min(max(wanted, minScaleFactor), maxScaleFactor) }
    }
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
            case "9": fitWindow(); return true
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
        guard !EdgeView.isPointedAt else { return }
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

    func mark(_ place: (page: Int, boxes: [CGRect])?) {
        guard place?.page != marked?.page || place?.boxes != marked?.boxes else { return }
        marked = place
        for layer in layers.values { layer.boxes = [] }
        guard let place, let page = document?.page(at: place.page - 1) else { return }
        layer(for: page).boxes = place.boxes
    }

    // MARK: Words looked for

    private var foundCount = 0
    private var foundNow: Hit?

    func showFound(_ hits: [Hit], now: Hit?) {
        // They are only added to, or begun anew, so their number tells whether they changed.
        guard hits.count != foundCount || now != foundNow || hits.first != firstFound, let document else { return }
        (foundCount, foundNow, firstFound) = (hits.count, now, hits.first)
        for index in 0..<document.pageCount {
            if let page = document.page(at: index), let layer = layers[ObjectIdentifier(page)] { showFound(on: page, layer) }
        }
    }
    private var firstFound: Hit?

    private func showFound(on page: PDFPage, _ layer: PageLayer) {
        let hits = reader?.finder.onPage[number(of: page)] ?? []
        layer.found = hits.filter { $0 != foundNow }.flatMap { boxes(of: $0.range, on: page) }
        layer.foundNow = hits.contains { $0 == foundNow } ? boxes(of: foundNow!.range, on: page) : []
    }

    // MARK: Marks

    private var layers: [ObjectIdentifier: PageLayer] = [:]
    private var marks: [Mark] = []

    func layer(for page: PDFPage) -> PageLayer {
        if let layer = layers[ObjectIdentifier(page)] { return layer }
        let layer = PageLayer(page: page.bounds(for: displayBox))
        layer.marks = marks(on: page)
        showFound(on: page, layer)
        layers[ObjectIdentifier(page)] = layer
        return layer
    }

    private func marks(on page: PDFPage) -> [Mark] {
        let number = number(of: page)
        return marks.filter { $0.page == number }
    }

    private func number(of page: PDFPage) -> Int { (document?.index(for: page) ?? -1) + 1 }

    func show(_ marks: [Mark]) {
        guard marks != self.marks, let document else { return }
        self.marks = marks
        for index in 0..<document.pageCount {
            if let page = document.page(at: index), let layer = layers[ObjectIdentifier(page)] { layer.marks = self.marks(on: page) }
        }
    }

    var tool = Tool.select {
        didSet {
            guard tool != oldValue else { return }
            (stroke, frameStart) = (nil, nil)
            if tool != .highlight, tool != .select { clearSelection() }
            window?.invalidateCursorRects(for: self)
        }
    }
    private var stroke: (page: PDFPage, mark: Mark)?
    /// Where a part being framed was begun, in the page's own points.
    private var frameStart: (page: PDFPage, point: CGPoint)?
    private var pressedAt: CGPoint?
    /// Where the reader was when a link was pressed.
    private var pressedLinkFrom: Library.Position?
    private var editor: (popover: NSPopover, draft: Draft)?
    private var editorClosed = 0.0

    /// Where a point of the window is on its page, from the top left as marks count.
    private func place(_ event: NSEvent, on wanted: PDFPage? = nil) -> (page: PDFPage, point: CGPoint)? {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = wanted ?? page(for: point, nearest: false) else { return nil }
        let there = convert(point, to: page), box = page.bounds(for: displayBox)
        return (page, CGPoint(x: there.x - box.minX, y: box.maxY - there.y))
    }

    // Pen, note and eraser take the mouse themselves; PDFKit would select words with it.
    private var takesMouse: Bool { [.pen, .note, .eraser, .frame].contains(tool) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard takesMouse, let hit, !(hit is NSScroller) else { return hit }
        return self
    }

    override func setCursorFor(_ area: PDFAreaOfInterest) {
        guard !EdgeView.isPointedAt else { return }
        if takesMouse { (tool == .eraser ? NSCursor.disappearingItem : .crosshair).set() } else { super.setCursorFor(area) }
    }

    override func mouseDown(with event: NSEvent) {
        pressedAt = event.locationInWindow
        let point = convert(event.locationInWindow, from: nil), link = page(for: point, nearest: false).flatMap { $0.annotation(at: convert(point, to: $0)) }
        pressedLinkFrom = !takesMouse && link?.type == "Link" ? position : nil
        guard takesMouse else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
        guard let reader, let (page, point) = place(event) else { return }
        switch tool {
        case .pen:
            stroke = (page, Mark(page: number(of: page), color: reader.marks.color, shape: .ink([point], width: 2)))
            layer(for: page).stroke = stroke?.mark
        case .eraser: erase(at: point, on: page)
        case .note:
            // The click that closes an open note does not also place another.
            guard event.timestamp - editorClosed > 0.3 else { return }
            if let note = marks(on: page).last(where: { $0.isNote && $0.touches(point, slack: 0) }) { return edit(note) }
            let half = Mark.noteSize / 2
            if let note = reader.marks.add(Mark(page: number(of: page), color: reader.marks.color, shape: .note(CGPoint(x: point.x - half, y: point.y - half)), text: "")) { edit(note) }
        case .frame:
            let point = convert(event.locationInWindow, from: nil)
            if let page = self.page(for: point, nearest: false) { frameStart = (page, convert(point, to: page)) }
        case .select, .highlight: break
        }
    }

    private func framed(_ event: NSEvent) -> CGRect? {
        guard let (page, start) = frameStart else { return nil }
        let end = convert(convert(event.locationInWindow, from: nil), to: page)
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(page.bounds(for: displayBox))
    }

    override func mouseDragged(with event: NSEvent) {
        guard takesMouse else { return super.mouseDragged(with: event) }
        if tool == .eraser, let (page, point) = place(event) { erase(at: point, on: page) }
        if let frameStart { layer(for: frameStart.page).framed = framed(event) }
        // A stroke stays on the page it began on.
        guard let (page, mark) = stroke, case .ink(var points, let width) = mark.shape, let (_, point) = place(event, on: page), let last = points.last else { return }
        // Points too close to the last one add size without changing the line.
        guard hypot(point.x - last.x, point.y - last.y) >= 0.75 else { return }
        points.append(point)
        stroke?.mark.shape = .ink(points, width: width)
        layer(for: page).stroke = stroke?.mark
    }

    override func mouseUp(with event: NSEvent) {
        if let (page, mark) = stroke {
            stroke = nil
            layer(for: page).stroke = nil
            reader?.marks.add(mark)
        }
        if let (page, _) = frameStart {
            let area = framed(event)
            frameStart = nil
            layer(for: page).framed = nil
            // Not for a mere click.
            if let area, area.width > 8, area.height > 8 { reader?.framed(.init(page: number(of: page), area: area)) }
        }
        guard !takesMouse else { return }
        super.mouseUp(with: event)
        if let from = pressedLinkFrom {
            pressedLinkFrom = nil
            // PDFKit goes there by itself, in its own time.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.reader?.followed(from: from) }
            if tool == .select { return }
        }
        released(event)
    }

    /// After a drag over words, or a click.
    private func released(_ event: NSEvent) {
        let selected = currentSelection?.string?.isEmpty == false
        if tool == .highlight, selected { return highlightSelection() }
        guard !selected, let pressedAt, hypot(pressedAt.x - event.locationInWindow.x, pressedAt.y - event.locationInWindow.y) < 3, let (page, point) = place(event) else { return }
        if let reader, reader.aloud.state != .off, tool == .select, let pressed = self.page(for: convert(event.locationInWindow, from: nil), nearest: false),
           let sentence = reader.sentence(at: convert(convert(event.locationInWindow, from: nil), to: pressed), on: pressed) { return reader.aloud.go(to: sentence) }
        // Notes lie on top.
        let hit = marks(on: page).filter { $0.touches(point, slack: 3 / scaleFactor) }
        if let mark = hit.last(where: \.isNote) ?? hit.last { edit(mark) }
    }

    private func highlightSelection() {
        guard let reader, let selection = currentSelection else { return }
        for page in selection.pages {
            let box = page.bounds(for: displayBox)
            var boxes: [CGRect] = [], words: [String] = []
            for line in selection.selectionsByLine() where line.pages.contains(page) {
                let there = line.bounds(for: page)
                guard !there.isEmpty else { continue }
                boxes.append(CGRect(x: there.minX - box.minX, y: box.maxY - there.maxY, width: there.width, height: there.height))
                words.append(line.string ?? "")
            }
            if !boxes.isEmpty { reader.marks.add(Mark(page: number(of: page), color: reader.marks.color, shape: .highlight(boxes, comment: nil), text: joined(words.joined(separator: "\n")))) }
        }
        clearSelection()
    }

    private func erase(at point: CGPoint, on page: PDFPage) {
        guard let reader else { return }
        for mark in reader.marks.all where mark.page == number(of: page) && mark.touches(point, slack: 6 / scaleFactor) { reader.marks.remove(mark) }
    }

    /// Opens a small window at the mark, to write in it, change its color or delete it.
    private func edit(_ mark: Mark) {
        closeEditor()
        guard let page = document?.page(at: mark.page - 1) else { return }
        let place: CGRect
        switch mark.shape {
        case .highlight(let boxes, _): place = boxes.last ?? .zero
        case .note(let corner): place = CGRect(origin: corner, size: CGSize(width: Mark.noteSize, height: Mark.noteSize))
        case .ink(let points, _): place = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: CGSize(width: 1, height: 1))) }
        }
        let box = page.bounds(for: displayBox), draft = Draft(mark), popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MarkEditor(draft: draft, remove: { [weak self] in
            self?.editor = nil
            popover.close()
            self?.reader?.marks.remove(mark)
        }, close: { [weak self] in self?.closeEditor() }))
        editor = (popover, draft)
        let shown = convert(CGRect(x: place.minX + box.minX, y: box.maxY - place.maxY, width: place.width, height: place.height), from: page)
        popover.show(relativeTo: shown.intersection(bounds).isEmpty ? CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1) : shown.intersection(bounds), of: self, preferredEdge: isFlipped ? .maxY : .minY)
    }

    /// Saves what was written.
    func closeEditor() {
        guard let (popover, draft) = editor else { return }
        editor = nil
        editorClosed = ProcessInfo.processInfo.systemUptime
        popover.close()
        // A note left empty is taken away, so a stray click leaves nothing behind.
        if draft.mark.isNote, draft.result.text?.isEmpty != false {
            if draft.mark.text?.isEmpty != false { reader?.marks.forget(draft.mark) } else { reader?.marks.remove(draft.mark) }
        } else {
            reader?.marks.change(draft.result)
        }
    }

    var openDraft: Draft? { editor?.draft }
}

extension Mark {
    var isNote: Bool { if case .note = shape { true } else { false } }
}

/// Apart from the view, which would otherwise ask itself again and again: it has methods of the same names.
final class Links: NSObject, PDFViewDelegate {
    /// A book must not be able to open files or start other programs.
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        if ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
    }
}

extension PointedPDFView: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === editor?.popover { closeEditor() }
    }
}

extension PointedPDFView: PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? { layer(for: page) }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        layers[ObjectIdentifier(page)] = nil
    }
}
