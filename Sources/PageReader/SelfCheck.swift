import AppKit
import PageText
import PDFKit
import ScreenCaptureKit

/// `CHECK="<book> <page> <picture>" PageReader` (not as arguments, which macOS takes for files to open): opens a book, moves the pointer over a sentence on
/// each side as the mouse would, checks the other side, zooms, goes to another book and back, and
/// saves a picture of the window. Only with `LIBRARY` set, so the reader's own place is not moved.
@MainActor
enum SelfCheck {
    static func runIfAsked(_ reader: Reader, _ kindle: Kindle) async {
        var asked = (ProcessInfo.processInfo.environment["CHECK"] ?? "").split(separator: " ").map(String.init)
        // Whatever happens, what was found so far is written.
        setlinebuf(stdout)
        if let part = asked.first, part.hasPrefix("kindle"), asked.count == 2 { return await checkKindle(kindle, asked[1], part: part) }
        let part = asked.count == 4 ? asked.removeFirst() : nil
        guard asked.count == 3, let number = Int(asked[1]) else { return }
        guard ProcessInfo.processInfo.environment["LIBRARY"] != nil else { print("FAILED: set LIBRARY"); exit(1) }
        try? await Task.sleep(for: .seconds(1))
        print("at start: \(describe(reader.view?.position)) in book \(reader.book?.id ?? 0)")
        Task {
            try? await Task.sleep(for: .seconds(part == "summary" ? 280 : part == "notes" || part == "ask" ? 150 : part == "columns" ? 100 : 40))
            print("FAILED: took too long")
            exit(1)
        }
        guard let wanted = reader.books.first(where: { String($0.id) == asked[0] }) else { print("FAILED: no such book"); exit(1) }
        // As on the first day, whatever the check before left behind.
        for language in ["english", "japanese"] { UserDefaults.standard.removeObject(forKey: "translationOpen." + language) }
        reader.showAsking(false)
        reader.open(wanted)
        try? await Task.sleep(for: .seconds(1))
        guard let window = NSApp.windows.first(where: { $0.contentView.flatMap { find(PointedPDFView.self, in: $0) } != nil }),
              let book = find(PointedPDFView.self, in: window.contentView!),
              let page = reader.document?.page(at: number - 1) else { print("FAILED: no window"); exit(1) }
        NSApp.activate()
        print("opened as it was left: \(reader.arrangement)")
        reader.arrange(.continuous)
        try? await Task.sleep(for: .milliseconds(500))
        window.makeKeyAndOrderFront(nil)
        // Someone else using the Mac keeps the window from the front, and then keys and drags fail for no fault of the app.
        for _ in 0..<20 where !(NSApp.isActive && window.isKeyWindow) { try? await Task.sleep(for: .milliseconds(100)) }
        if !(NSApp.isActive && window.isKeyWindow) { print("NOT IN FRONT: another app is in use, so keys and drags may fail") }
        print("keys go to: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing")")
        if window.firstResponder is NSText { print("FAILED a field takes the keys when a book is opened") }
        if let part {
            switch part {
            case "find": await checkFinding(reader, book, window, number, asked[2])
            case "pages": await checkPages(reader, book, window, number, asked[2])
            case "aloud": await checkReadingAloud(reader, book, window, number, asked[2])
            case "ask": await checkAsking(reader, book, window, number, asked[2])
            case "columns": await checkColumns(reader, book, window, number, asked[2])
            case "backup": await checkBackups(reader, window, wanted, asked[2])
            case "summary", "summary-off": await checkSummary(reader, book, window, number, asked[2], isOff: part == "summary-off")
            case "notes", "notes-off": await checkNotes(reader, book, window, number, asked[2], isOff: part == "notes-off")
            default: await checkMarks(reader, book, window, number, asked[2])
            }
            return NSApp.terminate(nil)
        }
        let start = Date()
        book.position = .init(page: number, scroll: 0.1, zoom: 1, fits: true)
        try? await Task.sleep(for: .milliseconds(20))
        print("saved before: \(reader.translations.count) of \(reader.content?.places.count ?? 0) translations")
        while reader.content?.pages != [page] || reader.isTranslating {
            if Date().timeIntervalSince(start) > 30 { print("not everything was translated:", reader.translations.count, reader.problem ?? ""); break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        print(String(format: "page %d: %d sentences in %.1f s", number, reader.content!.places.count, Date().timeIntervalSince(start)))

        var right = 0, tried = 0
        for (sentence, boxes) in reader.content!.places {
            guard let box = boxes.first else { continue }
            let point = book.convert(CGPoint(x: box.midX, y: box.midY), from: page)
            guard book.bounds.contains(point) else { continue }
            tried += 1
            book.mouseMoved(with: move(to: book.convert(point, to: nil), window))
            if reader.pointedAt == sentence { right += 1 } else { print("   page side wrong at:", sentence.text.prefix(60), "->", reader.pointedAt?.text.prefix(60) ?? "nothing") }
        }
        print("pointing at the page: \(right) of \(tried) right")
        try? await Task.sleep(for: .milliseconds(200))
        // A Japanese page has no translation beside it.
        let words = find(PointedTextView.self, in: window.contentView!)
        if (words == nil) != reader.content!.isJapanese { print("FAILED: translation shown:", words != nil, "page in Japanese:", reader.content!.isJapanese) }
        (right, tried) = (0, 0)
        for (sentence, rect) in words?.places() ?? [] {
            tried += 1
            words?.mouseMoved(with: move(to: words!.convert(rect, to: nil), window))
            if reader.pointedAt == sentence { right += 1 }
        }
        print("pointing at the translation: \(right) of \(tried) right")

        let middle = reader.content!.places[reader.content!.places.count / 2]
        reader.pointedAt = middle.sentence
        try? await Task.sleep(for: .seconds(1))
        await picture(of: window, to: asked[2])
        // Where the mark really is on the window, against where the page says the words are.
        let layer = book.layer(for: page)
        let marked = zip(layer.boxes, middle.boxes).allSatisfy { mine, wanted in
            let drawn = layer.convert(mine.offsetBy(dx: -layer.page.minX, dy: -layer.page.minY), to: book), right = book.convert(wanted, from: page)
            return abs(drawn.minX - right.minX) < 1 && abs(drawn.minY - right.minY) < 1 && abs(drawn.width - right.width) < 1
        }
        print("marked: page", layer.window != nil && !layer.boxes.isEmpty && marked, "translation", words?.isMarked(middle.sentence) ?? true)
        await checkPosition(reader, book, wanted, number)
        NSApp.terminate(nil)
    }

    /// What is really on the screen. A program may always see its own windows.
    static func picture(of window: NSWindow, to path: String) async {
        do {
            guard let own = try await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return print("FAILED: no picture") }
            let settings = SCStreamConfiguration(), filter = SCContentFilter(desktopIndependentWindow: own)
            // A small window comes along with the one it belongs to.
            settings.width = Int(filter.contentRect.width)
            settings.height = Int(filter.contentRect.height)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        } catch { print("FAILED: no picture:", error.localizedDescription) }
    }

    static func describe(_ position: Library.Position?) -> String {
        position.map { String(format: "page %d %.3f at %.0f%%%@", $0.page, $0.scroll, $0.zoom * 100, $0.fits ? " (fits)" : "") } ?? "nowhere"
    }

    private static func checkPosition(_ reader: Reader, _ view: PointedPDFView, _ wanted: Library.Book, _ number: Int) async {
        func near(_ a: Library.Position?, _ b: Library.Position?, zoom: Bool = true) -> Bool {
            guard let a, let b else { return false }
            return a.page == b.page && abs(a.scroll - b.scroll) < 0.005 && (!zoom || abs(a.zoom - b.zoom) < 0.01 && a.fits == b.fits)
        }
        func key(_ character: String) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0)!
            NSApp.sendEvent(event)
        }
        view.position = .init(page: number, scroll: 0.4, zoom: 1, fits: true)
        let start = view.position
        var steps: [String] = []
        for press in ["=", ";", "+", "-", "0", "9"] {
            let before = reader.percent
            key(press)
            steps.append("\(press): \(before)→\(reader.percent)%\(near(view.position, start, zoom: false) ? "" : " MOVED to " + describe(view.position))")
        }
        print("zoom keys:", steps.joined(separator: ", "))
        view.zoom(toPercent: 150)
        let left = view.position
        guard let other = reader.books.first(where: { $0.id != wanted.id }) else { return }
        reader.open(other)
        try? await Task.sleep(for: .seconds(1))
        reader.open(reader.books.first { $0.id == wanted.id }!)
        try? await Task.sleep(for: .seconds(1))
        print("back in the book: left \(describe(left)), now \(describe(view.position)):", near(left, view.position) ? "same" : "FAILED")
    }


    static func move(to point: CGPoint, _ window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}

extension PointedTextView {
    /// The middle of the first letters of every sentence.
    func places() -> [(Sentence, CGPoint)] {
        sentenceRanges.compactMap { sentence, range in range.length > 0 ? place(ofLetterAt: range.location).map { (sentence, $0) } : nil }
    }

    func isMarked(_ sentence: Sentence) -> Bool { sentenceRanges.first { $0.sentence == sentence }.map { isMarked($0.range) } ?? false }
}
