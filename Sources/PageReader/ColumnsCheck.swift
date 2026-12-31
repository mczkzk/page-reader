import AppKit
import PageText

/// `CHECK="columns <book> <page> <picture>"`: closing and opening the translation, for a book in
/// English and one in Japanese, each of which remembers its own.
extension SelfCheck {
    static func checkColumns(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let hand = Hand(window: window), book = reader.book!
        func named(_ end: String) -> String { path.replacingOccurrences(of: ".png", with: "-\(end).png") }
        func isShown() -> Bool { find(PointedTextView.self, in: window.contentView!) != nil }
        reader.showAsking(false)
        let kept = ["english", "japanese"].map { UserDefaults.standard.object(forKey: "translationOpen." + $0) }
        for language in ["english", "japanese"] { UserDefaults.standard.removeObject(forKey: "translationOpen." + language) }
        defer { for (language, value) in zip(["english", "japanese"], kept) { UserDefaults.standard.set(value, forKey: "translationOpen." + language) } }

        view.position = .init(page: number, scroll: 0.2, zoom: 1, fits: true)
        reader.showTranslation(true)
        await hand.wait(500)
        let place = view.position!, width = view.frame.width
        hand.check("open for a book in English", isShown() && reader.isTranslationOpen)
        await hand.realKey(17, .maskCommand)
        await hand.wait(500)
        hand.check("⌘T closes it", !isShown() && !reader.isTranslationOpen && view.frame.width > width + 200, "\(width) \(view.frame.width)")
        hand.check("the same place is shown", view.position.map { $0.page == place.page && abs($0.scroll - place.scroll) < 0.01 } == true, "\(describe(place)) \(describe(view.position))")
        view.go(to: number + 1)
        await hand.wait(1500)
        hand.check("closed, nothing is translated or explained", reader.translations.isEmpty && !reader.isTranslating && reader.noteWork == .none)
        await picture(of: window, to: named("closed"))
        hand.check("nor anything ahead", !reader.bookAhead.isWorking)
        // The strips at the edge, and the button that folds a column.
        let top = view.convert(CGPoint(x: 0, y: view.bounds.maxY), to: nil).y + 18
        func strip(_ fromRight: Double) -> CGPoint { CGPoint(x: window.frame.width - 18 - 36 * fromRight, y: top - 60) }
        await hand.click(strip(1))
        await hand.wait(2500)
        hand.check("a click on its strip opens it, and the page is translated", isShown() && !reader.translations.isEmpty, reader.translations.count)
        hand.check("as wide as it was", abs(view.frame.width - width) < 2, "\(width) \(view.frame.width)")

        await picture(of: window, to: named("open"))
        await hand.click(CGPoint(x: window.frame.width - 36 - 21, y: top))
        await hand.wait(300)
        hand.check("the button in its header folds it", !isShown())
        reader.showTranslation(true)
        await hand.wait(300)
        await hand.click(strip(0))
        await hand.wait(500)
        hand.check("the AI opens beside it, ready to type", isShown() && reader.isAskingOpen && (window.firstResponder as? NSTextView)?.isFieldEditor == true && view.frame.width >= 399, view.frame.width)
        await picture(of: window, to: named("asking"))
        reader.showTranslation(false)
        await hand.wait(300)
        hand.check("and stays when the translation is closed", !isShown() && reader.isAskingOpen)
        await hand.realKey(38, .maskCommand)
        await hand.wait(300)
        hand.check("⌘J closes it", !reader.isAskingOpen)
        reader.showTranslation(true)
        window.makeFirstResponder(view)
        for _ in 0..<350 where reader.isTranslating || !reader.bookAhead.finished.contains(number + 2) { await hand.wait(100) }
        hand.check("the next page is translated ahead", reader.bookAhead.finished.contains(number + 2), "\(reader.isTranslating) \(reader.bookAhead.finished.sorted())")
        view.go(to: number + 2)
        await hand.wait(100)
        hand.check("and is there at once", !reader.translations.isEmpty && !reader.isTranslating, reader.translations.count)
        reader.bookAhead.pause(true)
        let done = reader.bookAhead.finished
        await hand.wait(1500)
        hand.check("paused, no more are", reader.bookAhead.finished == done && !reader.bookAhead.isWorking)
        reader.bookAhead.pause(false)
        view.go(to: number + 1)
        await hand.wait(300)
        // The left column, by the key.
        let pagesLeft = view.convert(CGPoint.zero, to: nil).x
        await hand.realKey(42, .maskCommand)
        await hand.wait(700)
        hand.check("⌘\\ closes the left column", view.convert(CGPoint.zero, to: nil).x < 20 && pagesLeft > 200, view.convert(CGPoint.zero, to: nil).x)
        await picture(of: window, to: named("left-closed"))
        await hand.realKey(42, .maskCommand)
        await hand.wait(700)
        hand.check("and opens it", abs(view.convert(CGPoint.zero, to: nil).x - pagesLeft) < 2, view.convert(CGPoint.zero, to: nil).x)
        // The edges, found by the pointer and dragged. The left one also from the column's own side.
        reader.showAsking(true)
        await hand.wait(500)
        for (name, x, by) in [("left", { onPages(0) + 6 }, 50.0), ("left, from within", { onPages(0) - 3 }, -50.0), ("translation", { onPages(view.bounds.width) - 3 }, 30.0), ("translation, from within", { onPages(view.bounds.width) + 7 }, -30.0), ("AI", { window.frame.width - onAsking() + 6 }, 30.0)] as [(String, () -> Double, Double)] {
            let from = CGPoint(x: x(), y: top - 200), sizes = widths()
            // Entering a view is only told by the real mouse, so it is told here; then the views below hear of the move, as they would.
            // By its place, as the system's own handle of the left column lies over a part of it.
            let edge = edges(in: window.contentView!).first { $0.convert($0.bounds, to: nil).contains(from) }
            let move = NSEvent.mouseEvent(with: .mouseMoved, location: from, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            edge?.mouseEntered(with: move)
            view.mouseMoved(with: move)
            find(PointedTextView.self, in: window.contentView!)?.mouseMoved(with: move)
            await hand.wait(300)
            hand.check("edge, \(name): the pointer shows it can be dragged", EdgeView.isPointedAt && NSCursor.current == .resizeLeftRight, "\(EdgeView.isPointedAt) \(NSCursor.current)")
            if by == 50 || by == 30 { await picture(of: window, to: named("edge-\(name)")) }
            hand.mouse(.leftMouseDown, from)
            for step in 1...5 { hand.mouse(.leftMouseDragged, CGPoint(x: from.x + by * Double(step) / 5, y: from.y)); await hand.wait(30) }
            hand.mouse(.leftMouseUp, CGPoint(x: from.x + by, y: from.y))
            await hand.wait(300)
            hand.check("edge, \(name): it follows", zip(sizes, widths()).contains { abs(abs($0 - $1) - abs(by)) < 3 }, "\(sizes) \(widths())")
            edge?.mouseExited(with: move)
            await hand.wait(200)
            hand.check("edge, \(name): and is let go", !EdgeView.isPointedAt)
        }
        func edges(in view: NSView) -> [EdgeView] { (view as? EdgeView).map { [$0] } ?? view.subviews.flatMap(edges) }
        func onPages(_ x: Double) -> Double { view.convert(CGPoint(x: x, y: 0), to: nil).x }
        func onAsking() -> Double { UserDefaults.standard.object(forKey: "askingWidth") as? Double ?? 320 }
        func widths() -> [Double] { [onPages(0), window.frame.width - onPages(view.bounds.width), onAsking()] }
        for edge in edges(in: window.contentView!) {
            let press = NSEvent.mouseEvent(with: .leftMouseDown, location: edge.convert(CGPoint(x: 2, y: 200), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
            edge.mouseDown(with: press)
        }
        await hand.wait(400)
        hand.check("a double click gives each its first width back", abs(onPages(0) - LeftEdge.first) < 12 && onAsking() == 320 && UserDefaults.standard.double(forKey: "translationWidth") == 440, widths())
        reader.showAsking(false)
        guard let japanese = reader.books.first(where: { $0.id != book.id }) else { return }
        reader.open(japanese)
        await hand.wait(1000)
        hand.check("a book in Japanese begins with it closed", reader.book?.language == .japanese && !isShown() && !reader.isTranslationOpen)
        reader.showTranslation(true)
        await hand.wait(500)
        await picture(of: window, to: named("japanese"))
        reader.showTranslation(false)
        reader.open(reader.books.first { $0.id == book.id }!)
        await hand.wait(1000)
        hand.check("back in the English one it is open", isShown())
        let frame = window.frame
        window.setContentSize(NSSize(width: 980, height: 700))
        await hand.wait(500)
        hand.check("in a small window the pages keep their room", view.frame.width >= 390, view.frame.width)
        await picture(of: window, to: named("small"))
        reader.showAsking(true)
        await hand.wait(400)
        hand.check("where both have no room, one takes the place of the other", !reader.isTranslationOpen && reader.isAskingOpen && view.frame.width >= 390)
        await picture(of: window, to: named("small-asking"))
        reader.showTranslation(true)
        await hand.wait(300)
        hand.check("and back", reader.isTranslationOpen && !reader.isAskingOpen)
        window.setFrame(frame, display: true)
        window.appearance = NSAppearance(named: .darkAqua)
        await hand.wait(400)
        await picture(of: window, to: named("dark"))
    }
}
