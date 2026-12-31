import AppKit
import PageText
import PDFKit

/// The mouse and the keys, as they would come from the system.
@MainActor
struct Hand {
    let window: NSWindow

    func check(_ what: String, _ right: Bool, _ found: @autoclosure () -> Any = "") { print(right ? "ok    " : "FAILED", what, right ? "" : found()) }
    func wait(_ milliseconds: Int = 150) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
        NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!, atStart: false)
    }

    func click(_ point: CGPoint) async {
        mouse(.leftMouseDown, point)
        mouse(.leftMouseUp, point)
        await wait(400)
    }

    func key(_ character: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16 = 0) async {
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!, atStart: false)
        await wait()
    }

    /// Made by the system from the key itself, because what Shift does to the letter is easily got wrong.
    func realKey(_ code: CGKeyCode, _ flags: CGEventFlags = []) async {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        event.flags = flags
        NSApp.postEvent(NSEvent(cgEvent: event)!, atStart: false)
        await wait()
    }
}

/// `CHECK="find <book> <page> <picture>"`: goes through the book by its contents, by searching for
/// words of the page, and by a link, and back again each time.
extension SelfCheck {
    static func checkFinding(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let hand = Hand(window: window), finder = reader.finder, document = reader.document!
        func near(_ a: Library.Position?, _ b: Library.Position?) -> Bool { a != nil && a?.page == b?.page && abs(a!.scroll - b!.scroll) < 0.005 }
        func named(_ end: String) -> String { path.replacingOccurrences(of: ".png", with: "-\(end).png") }
        view.position = .init(page: number, scroll: 0.3, zoom: 1, fits: true)
        await hand.wait(400)
        let start = view.position

        reader.side = .contents
        await hand.wait(400)
        let chapters = reader.chapters
        if chapters.isEmpty { print("no contents in this book") } else {
            let first = chapters.map(\.page).min()!
            let isRight = reader.chapter.map { $0.page <= number && $0.parents.allSatisfy(reader.opened.contains) } ?? (first > number)
            hand.check("the chapter being read is marked", isRight, reader.chapter as Any)
            print("   on page \(number):", reader.chapter?.title.count ?? 0, "letters of title, page", reader.chapter?.page ?? 0, "of", chapters.count, "entries")
            await picture(of: window, to: named("contents"))
            var wrong: [Int] = []
            for chapter in chapters {
                reader.go(to: chapter)
                let there = view.position, box = document.page(at: chapter.page - 1)!.bounds(for: .cropBox)
                // The last pages cannot be scrolled up to the line, nor the first one down to it.
                let pages = view.documentView!, seen = pages.enclosingScrollView!.contentView.bounds
                let top = pages.isFlipped ? seen.minY <= 1 : seen.maxY >= pages.frame.maxY - 1, bottom = pages.isFlipped ? seen.maxY >= pages.frame.maxY - 1 : seen.minY <= 1
                let end = bottom || top && chapter.page == 1
                if reader.chapter != chapter || !end && (there?.page != chapter.page || abs(there!.scroll * box.height - chapter.top) > 4) {
                    wrong.append(chapter.id)
                    print("   \(chapter.id) begins on page \(chapter.page) at \(Int(chapter.top)), shown \(describe(there)), marked \(reader.chapter?.id ?? -1)")
                }
            }
            hand.check("each of the \(chapters.count) entries leads to its place and is marked", wrong.isEmpty, wrong)
            hand.check("only the parts being read are open", reader.opened == Set(reader.chapter?.parents ?? []), reader.opened)
            hand.check("only the place before the first is remembered", reader.behind.count == 1 && near(reader.behind.first, start), reader.behind.map { describe($0) })
            await hand.wait(300)
            let far = view.position
            await hand.realKey(33, .maskCommand)
            hand.check("⌘[ goes back", near(view.position, start), "\(describe(start)) -> \(describe(view.position))")
            await hand.realKey(30, .maskCommand)
            hand.check("⌘] goes forward", near(view.position, far), "\(describe(far)) -> \(describe(view.position))")
            await hand.realKey(33, .maskCommand)
        }

        // Words of the page itself, so that they are there.
        let sentences = reader.content!.places.map(\.sentence.text)
        let word: String
        if reader.content!.isJapanese {
            word = String((sentences.max { $0.count < $1.count } ?? "").prefix(4))
        } else {
            let words = sentences.flatMap { $0.split { !$0.isLetter } }
            word = String(words.first { $0.count > 6 } ?? "the")
        }
        await hand.realKey(3, .maskCommand)
        await hand.wait(300)
        let field = window.firstResponder as? NSTextView
        hand.check("⌘F puts the cursor in the search field", reader.side == .find && field?.isFieldEditor == true, "\(reader.side) \(String(describing: window.firstResponder))")
        field?.insertText(word.uppercased(), replacementRange: NSRange(location: NSNotFound, length: 0))
        let asked = Date()
        await hand.wait(50)
        while finder.isSearching, Date().timeIntervalSince(asked) < 10 { await hand.wait(20) }
        print(String(format: "   \"%@\": %d places in %.1f s", word, finder.hits.count, Date().timeIntervalSince(asked)))
        hand.check("what is typed is searched", finder.query.lowercased() == word.lowercased() && finder.hits.contains { $0.page == number }, "\(finder.query) \(finder.hits.count)")
        hand.check("typing does not move the page", near(view.position, start), describe(view.position))
        await hand.wait(300)
        let layer = view.layer(for: document.page(at: number - 1)!)
        hand.check("they are marked on the page", !layer.found.isEmpty && layer.window != nil)
        await hand.realKey(36)
        await hand.wait(300)
        hand.check("the place it began at is remembered", isAtHit(finder.now, start) || near(reader.behind.last, start), reader.behind.map { describe($0) })
        hand.check("Enter goes to the first on this page", finder.now?.page == number && !layer.foundNow.isEmpty, finder.now?.page as Any)
        await picture(of: window, to: named("found"))

        /// It was in sight already, so nothing moved.
        func isAtHit(_ hit: Hit?, _ place: Library.Position?) -> Bool { hit != nil && near(view.position, place) }
        func isInSight() -> Bool {
            guard let hit = finder.now, let page = document.page(at: hit.page - 1), let box = boxes(of: hit.range, on: page).first else { return false }
            let shown = view.convert(box, from: page)
            return view.bounds.insetBy(dx: -1, dy: 40).contains(CGPoint(x: shown.midX, y: shown.midY)) && reader.content!.pages.contains(page)
        }
        var lost: [String] = []
        for step in 1...min(40, finder.hits.count) {
            let before = finder.current!
            await hand.realKey(5, .maskCommand)
            if finder.current != (before + 1) % finder.hits.count || !isInSight() { lost.append("\(step): \(finder.current ?? -1) on page \(finder.now?.page ?? 0), shown \(describe(view.position))") }
        }
        hand.check("⌘G goes through them, each in sight", lost.isEmpty, lost)
        let there = finder.current!
        await hand.realKey(5, [.maskCommand, .maskShift])
        hand.check("⇧⌘G goes to the one before", finder.current == (there - 1 + finder.hits.count) % finder.hits.count && isInSight(), finder.current as Any)
        view.zoom(toPercent: 300)
        await hand.realKey(5, .maskCommand)
        hand.check("in sight when the page is larger than the window", isInSight(), describe(view.position))
        view.fitWidth()
        for arrangement in [Library.Arrangement.single, .spread] {
            reader.arrange(arrangement)
            await hand.wait(300)
            await hand.realKey(5, .maskCommand)
            await hand.wait(200)
            hand.check("\(arrangement): in sight", isInSight(), "\(finder.now?.page ?? 0) \(describe(view.position))")
        }
        reader.arrange(.continuous)
        await hand.wait(300)
        window.makeFirstResponder(field?.delegate as? NSView)
        await hand.realKey(53)
        await hand.wait(200)
        hand.check("Escape empties the search", finder.query.isEmpty && finder.hits.isEmpty && view.layer(for: view.currentPage!).found.isEmpty, finder.query)

        // A link to another page.
        var link: (PDFPage, PDFAnnotation, Int)?
        for index in 0..<document.pageCount where link == nil {
            let page = document.page(at: index)!, box = page.bounds(for: .cropBox)
            for note in page.annotations where note.type == "Link" && note.bounds.midY > box.minY + box.height * 0.4 {
                let destination = note.destination ?? (note.action as? PDFActionGoTo)?.destination
                guard let to = destination?.page.map({ document.index(for: $0) }), abs(to - index) > 1 else { continue }
                link = (page, note, to + 1)
                break
            }
        }
        if let (page, note, to) = link {
            view.go(to: document.index(for: page) + 1)
            await hand.wait(400)
            let left = view.position, count = reader.behind.count
            await hand.click(view.convert(view.convert(CGPoint(x: note.bounds.midX, y: note.bounds.midY), from: page), to: nil))
            await hand.wait(300)
            hand.check("a link leads to its page", reader.content?.pages.contains(document.page(at: to - 1)!) == true || view.currentPage == document.page(at: to - 1), "page \(to), shown \(describe(view.position))")
            hand.check("and leaves the way back", reader.behind.count == count + 1 && near(reader.behind.last, left) && reader.offersWayBack, "\(reader.behind.count - count), \(describe(left)) \(describe(reader.behind.last))")
            await picture(of: window, to: named("link"))
            reader.goBack()
            hand.check("back at the link", near(view.position, left), describe(view.position))
        } else { print("no links in this book") }
        reader.side = .books
    }
}
