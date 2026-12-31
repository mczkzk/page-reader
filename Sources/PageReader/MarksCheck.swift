import AppKit
import PageText
import PDFKit

/// `CHECK="marks <book> <page> <picture>"`: uses every tool on a page with the mouse and the keys,
/// as they would come from the system, and looks at what was saved.
extension SelfCheck {
    static func checkMarks(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let page = reader.document!.page(at: number - 1)!, box = page.bounds(for: view.displayBox), marks = reader.marks
        func check(_ what: String, _ right: Bool, _ found: @autoclosure () -> Any = "") { print(right ? "ok    " : "FAILED", what, right ? "" : found()) }
        func wait(_ milliseconds: Int = 150) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func onWindow(_ point: CGPoint) -> CGPoint { view.convert(view.convert(CGPoint(x: point.x + box.minX, y: box.maxY - point.y), from: page), to: nil) }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: onWindow(point), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!, atStart: false)
        }
        func drag(_ points: [CGPoint]) async {
            mouse(.leftMouseDown, points[0])
            for point in points.dropFirst() { mouse(.leftMouseDragged, point) }
            mouse(.leftMouseUp, points.last!)
            await wait(300)
        }
        func key(_ character: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16 = 0) async {
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!, atStart: false)
            await wait()
        }
        /// Made by the system from the key itself, because what Shift does to the letter is easily got wrong.
        func realKey(_ code: CGKeyCode, _ flags: CGEventFlags) async {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            event.flags = flags
            NSApp.postEvent(NSEvent(cgEvent: event)!, atStart: false)
            await wait()
        }
        let before = marks.all.count
        view.position = .init(page: number, scroll: 0.12, zoom: 1, fits: true)
        await wait(400)

        // Highlight one sentence that lies on a single line or more.
        // In sight: not the line at the very top, which lies under the toolbar, nor where the pen will draw.
        guard let target = reader.content!.places.first(where: { place in
            place.sentence.text.count > 15 && place.boxes.allSatisfy { box.maxY - $0.maxY > box.height * 0.13 && box.maxY - $0.minY < box.height * 0.4 }
        }) else { return check("a sentence to try on", false) }
        let first = target.boxes.first!, last = target.boxes.last!
        func down(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - box.minX, y: box.maxY - point.y) }
        await key("h")
        check("H takes the marker", marks.tool == .highlight, marks.tool)
        await drag([down(CGPoint(x: first.minX + 1, y: first.midY)), down(CGPoint(x: first.midX, y: first.midY)), down(CGPoint(x: last.maxX - 1, y: last.midY))])
        // Without it the rest has nothing to look at.
        guard marks.all.count > before, let highlight = marks.all.last else {
            return check("the marker marks the words dragged over", false, "nothing marked. Active: \(NSApp.isActive), key window: \(window.isKeyWindow), tool: \(marks.tool), selected: \(view.currentSelection?.string ?? "-"), from \(onWindow(down(CGPoint(x: first.minX + 1, y: first.midY)))) in \(window.frame.size), wanted: \(target.sentence.text)")
        }
        check("the marker marks the words dragged over", marks.all.count == before + 1 && sentenceKey(highlight.text ?? "") == sentenceKey(target.sentence.text), "\(marks.all.count - before) marks: \(highlight.text ?? "none") / \(target.sentence.text)")
        check("and nothing stays selected", view.currentSelection?.string?.isEmpty != false)

        // A wave where the page is blank or not: the pen draws over anything.
        await key("p")
        let wave = (0...40).map { CGPoint(x: 100 + Double($0) * 6, y: box.height * 0.45 + 18 * sin(Double($0) / 3)) }
        await drag(wave)
        if case .ink(let points, _)? = marks.all.last?.shape {
            check("the pen follows the mouse", points.count == wave.count && zip(points, wave).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 1.5 }, "\(points.count) points, \(points.prefix(3))")
        } else { check("the pen follows the mouse", false, "no stroke") }

        await key("n")
        let spot = CGPoint(x: box.width - 60, y: box.height * 0.3)
        await drag([spot])
        check("a note opens to be written in", view.openDraft?.mark.isNote == true)
        view.openDraft?.text = "確認用のメモ"
        await wait(300)
        await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-note.png"))
        view.closeEditor()
        check("the note is kept", marks.all.last?.isNote == true && marks.all.last?.text == "確認用のメモ", marks.all.last as Any)
        await wait(400)
        await drag([CGPoint(x: spot.x, y: spot.y + 80)])
        view.closeEditor()
        check("a note left empty is not", marks.all.count == before + 3, marks.all.count - before)

        await key("", code: 53)
        check("Escape puts the tool away", marks.tool == .select, marks.tool)
        await drag([down(CGPoint(x: first.midX, y: first.midY))])
        check("a click on a highlight opens it", view.openDraft?.mark.id == highlight.id, view.openDraft?.mark as Any)
        view.openDraft?.text = "コメント"
        view.openDraft?.color = "#4ade80"
        view.closeEditor()
        let changed = marks.all.first { $0.id == highlight.id }
        if case .highlight(_, let comment)? = changed?.shape { check("its comment and color are kept", comment == "コメント" && changed?.color == "#4ade80", changed as Any) }

        await key("e")
        await drag([CGPoint(x: wave[20].x, y: wave[20].y + 12), CGPoint(x: wave[20].x, y: wave[20].y + 2)])
        check("the eraser takes the stroke only", marks.all.count == before + 2 && !marks.all.contains { $0.shape.isInk }, marks.all.count - before)
        await realKey(6, .maskCommand)
        check("⌘Z brings it back", marks.all.contains { $0.shape.isInk })
        await realKey(6, .maskCommand)
        check("⌘Z again takes the comment back", marks.all.first { $0.id == highlight.id }?.color == highlight.color)
        await realKey(6, [.maskCommand, .maskShift])
        check("⇧⌘Z puts it there again", marks.all.first { $0.id == highlight.id } == changed)
        await key("v")
        let bookmarked = marks.bookmarks.contains(number)
        await key("d", .command)
        check("⌘D sets or takes the bookmark", marks.bookmarks.contains(number) != bookmarked)
        await wait(300)
        await picture(of: window, to: path)
        let frame = window.frame, place = view.position
        window.setContentSize(NSSize(width: 1180, height: 760))
        NotificationCenter.default.post(name: .showMarks, object: nil)
        await wait(500)
        func stayed() -> Bool { view.position.map { $0.page == place!.page && abs($0.scroll - place!.scroll) < 0.01 } ?? false }
        check("a smaller window shows the same place", stayed(), "\(describe(place)) -> \(describe(view.position))")
        await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-small.png"))
        window.setFrame(frame, display: true)
        await wait(300)
        check("and so does the larger one again", stayed(), "\(describe(place)) -> \(describe(view.position))")

        for arrangement in [Library.Arrangement.single, .spread] {
            reader.arrange(arrangement)
            await wait(600)
            let shown = arrangement == .spread ? spread(of: number, pageCount: 10_000) : [number]
            check("\(arrangement): the same page", reader.content?.pages.map { reader.document!.index(for: $0) + 1 } == shown, reader.content?.number as Any)
            while reader.isTranslating { await wait(100) }
            check("\(arrangement): translated, all shown pages", Set(reader.translations.keys.map(\.page)) == (reader.content!.isJapanese ? [] : Set(shown)), Set(reader.translations.keys.map(\.page)))
            await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-\(arrangement).png"))
            await key("\u{F703}", code: 124)
            check("\(arrangement): → turns", reader.content?.number == shown.last! + 1, reader.content?.number as Any)
            await key("\u{F702}", code: 123)
            check("\(arrangement): ← turns back", reader.content?.number == shown[0], reader.content?.number as Any)
        }
        let kept = (marks.all, marks.bookmarks, view.position)
        let book = reader.book!
        reader.open(reader.books.first { $0.id != book.id }!)
        await wait(800)
        check("another book has its own marks", marks.all != kept.0 && !marks.canUndo)
        reader.open(reader.books.first { $0.id == book.id }!)
        await wait(800)
        check("all is there when the book is opened again", marks.all == kept.0 && marks.bookmarks == kept.1, marks.all.count)
        check("in the same arrangement", reader.arrangement == .spread && view.position?.page == kept.2?.page, "\(reader.arrangement) \(describe(view.position))")
        reader.arrange(.continuous)
        await wait(500)
        reader.go(to: highlight.page, top: highlight.top)
        await wait(400)
        check("going to a mark shows its page", reader.content?.number == number, reader.content?.number as Any)
    }
}

extension Notification.Name {
    /// Only for the check: shows the list of marks.
    static let showMarks = Notification.Name("showMarks")
}

private extension Mark.Shape {
    var isInk: Bool { if case .ink = self { true } else { false } }
}
