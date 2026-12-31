import AppKit
import PageText
import ScreenCaptureKit

/// `CHECK="kindle <picture>"`: a window of this app plays Kindle, and is watched just as Kindle's
/// would be. A program may always watch its own windows. Only macOS's chooser is left out, which
/// needs the reader's own click.
extension SelfCheck {
    /// White, with a page of a book on it.
    private final class Pretended: NSView {
        var page = [""] { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.setFill()
            bounds.fill()
            let style = NSMutableParagraphStyle()
            (style.firstLineHeadIndent, style.lineSpacing, style.paragraphSpacing) = (24, 6, 0)
            NSAttributedString(string: page.joined(separator: "\n"), attributes: [.font: NSFont(name: "Georgia", size: 18)!, .foregroundColor: NSColor.black, .paragraphStyle: style])
                .draw(in: bounds.insetBy(dx: 60, dy: 50))
        }
    }

    static func checkKindle(_ kindle: Kindle, _ path: String, part: String) async {
        guard ProcessInfo.processInfo.environment["LIBRARY"] != nil else { print("FAILED: set LIBRARY"); exit(1) }
        Task {
            try? await Task.sleep(for: .seconds(130))
            print("FAILED: took too long:", kindle.work, kindle.watching, kindle.message ?? "")
            exit(1)
        }
        // Sentences of our own. The first page ends in the middle of one.
        let first = ["The gardener opens the gate early in the morning. The tomatoes need water before the sun gets too hot, and the beans have to be tied to their poles.",
                     "About 2 million people in this country grow vegetables at home. Most of them began with a single pot on the balcony, and some of them now feed a whole"]
        let second = ["street with what they grow. Nobody would have believed it ten years ago.",
                      "The market opens on Saturday. Everyone brings what is ripe, and the children sell flowers beside the fountain."]
        let pretended = Pretended(frame: CGRect(x: 0, y: 0, width: 760, height: 560))
        pretended.page = first
        func open() -> NSWindow {
            let window = NSWindow(contentRect: pretended.frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "A Garden Book"
            window.titleVisibility = .hidden
            window.contentView = pretended
            window.setFrameOrigin(CGPoint(x: 40, y: 200))
            window.orderFront(nil)
            return window
        }
        var window = open()

        func press(_ title: String, in menu: NSMenu?) -> Bool {
            for (i, item) in (menu?.items ?? []).enumerated() {
                if item.title == title { menu!.performActionForItem(at: i); return true }
                if press(title, in: item.submenu) { return true }
            }
            return false
        }
        NSApp.activate()
        try? await Task.sleep(for: .seconds(1))
        let opened = press("Kindle の画面を翻訳…", in: NSApp.mainMenu)
        try? await Task.sleep(for: .seconds(1))
        guard let beside = NSApp.windows.first(where: { $0.isVisible && $0.contentView.flatMap { find(KindleTextView.self, in: $0) } != nil }), let words = find(KindleTextView.self, in: beside.contentView!) else {
            print("FAILED no window beside Kindle, menu found:", opened)
            exit(1)
        }
        let hand = Hand(window: beside)
        hand.check("the menu opens the window", opened)
        await picture(of: beside, to: path.replacingOccurrences(of: ".png", with: "-start.png"))

        func filter() async -> SCContentFilter? {
            guard let own = try? await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return nil }
            return SCContentFilter(desktopIndependentWindow: own)
        }
        func watchIt() async -> Bool {
            guard let filter = await filter() else { print("FAILED no window to watch"); return false }
            hand.check("a window that is not Kindle's is turned down", KindleWatch.kindleWindow(in: filter) == nil)
            do { try await kindle.watch.watch(filter) } catch { print("FAILED to watch:", error.localizedDescription); return false }
            kindle.begin(window.title)
            return true
        }
        /// Until the page beginning with these words is translated.
        func shows(_ words: String, within seconds: Double = 12) async -> Bool {
            let start = Date()
            while Date().timeIntervalSince(start) < seconds {
                if let text = kindle.paragraphs.first?.text, letters(of: text).contains(letters(of: words)), kindle.work == .none, !kindle.paragraphs.contains(where: { $0.translations.contains(nil) }) {
                    print(String(format: "      after %.1f s", Date().timeIntervalSince(start)))
                    return true
                }
                await hand.wait(50)
            }
            return false
        }
        if part == "kindle-close" {
            // However soon after the beginning.
            for wait in [0, 50, 100, 200, 400, 800, 1600] {
                window = open()
                await hand.wait(700)
                _ = await watchIt()
                await hand.wait(wait)
                window.close()
                window.contentView = nil
                window = NSWindow()
                let start = Date()
                while kindle.watch.isWatching, Date().timeIntervalSince(start) < 4 { await hand.wait(20) }
                hand.check("closed after \(wait) ms, it ends", !kindle.watch.isWatching && kindle.watching == .off, kindle.watching)
                print(String(format: "      in %.1f s", Date().timeIntervalSince(start)))
                kindle.stop()
            }
            // Longer out of sight than the reader's patience, but not when it comes back in time.
            kindle.watch.patience = 5
            window = open()
            await hand.wait(700)
            _ = await watchIt()
            await hand.wait(8000)
            hand.check("a page that never changes stays watched", kindle.watch.isWatching)
            for (how, hide, show) in [("hidden", { window.orderOut(nil) }, { window.orderFront(nil) }), ("in the Dock", { window.miniaturize(nil) }, { window.deminiaturize(nil) })] as [(String, () -> Void, () -> Void)] {
                hide()
                await hand.wait(3000)
                show()
                // With another app over the whole screen, or another desktop shown, it stays out of sight, and then it is right to end.
                var seen = 0
                for _ in 0..<40 { await hand.wait(100); if window.isOnActiveSpace && window.isVisible { seen += 1 } }
                if seen < 30 { print("NOT IN SIGHT: the window could not be shown again, so what follows may fail") }
                hand.check("\(how) for a moment, it goes on", kindle.watch.isWatching)
            }
            window.orderOut(nil)
            await hand.wait(8000)
            hand.check("hidden for long, it ends", !kindle.watch.isWatching && kindle.watching == .off, kindle.watching)
            exit(0)
        }
        guard await watchIt() else { exit(1) }
        hand.check("the page is read and translated", await shows("The gardener opens", within: 60), "\(kindle.work) \(kindle.paragraphs) \(kindle.message ?? "")")
        hand.check("word for word, in its paragraphs", kindle.paragraphs.map { letters(of: $0.text) } == first.map(letters), kindle.paragraphs.map(\.text))
        guard kindle.paragraphs.count == 2 else { exit(1) }
        await hand.wait(300)
        beside.makeKeyAndOrderFront(nil)
        await picture(of: beside, to: path)

        let place = KindleTextView.Place(paragraph: 0, sentence: 1), both = words.places.filter { $0.place == place }.map(\.range)
        for range in both {
            words.mouseMoved(with: move(to: words.convert(words.place(ofLetterAt: range.location + 1)!, to: nil), beside))
            hand.check("pointing at a sentence marks both sides", both.count == 2 && both.allSatisfy(words.isMarked) && !words.isMarked(words.places[0].range), both)
        }
        let click = words.convert(words.place(ofLetterAt: both[0].location + 1)!, to: nil)
        await hand.click(click)
        hand.check("a click closes the English of the paragraph", kindle.closed == [0] && words.places.filter { $0.place == place }.count == 1, kindle.closed)
        await hand.click(click)
        hand.check("and another opens it", kindle.closed.isEmpty && words.places.filter { $0.place == place }.count == 2, kindle.closed)

        pretended.page = second
        hand.check("a turned page is followed", await shows("street with what they grow"), kindle.paragraphs.map(\.text))
        hand.check("the sentence that began on the page before is whole", kindle.page?.fromPrevious == true && kindle.paragraphs[0].sentences[0].hasPrefix("Most of them began"), kindle.paragraphs.map(\.text))
        await hand.wait(300)
        let waiting = Date()
        // Long, because an app in use beside this check shares the one AI with it.
        while kindle.noteWork == .none && kindle.notes.values.allSatisfy(\.isEmpty) || kindle.noteWork == .writing, Date().timeIntervalSince(waiting) < 60 { await hand.wait(50) }
        print(String(format: "   notes on the page after %.1f s", Date().timeIntervalSince(waiting)))
        hand.check("the notes are written to the end", kindle.noteWork == .none, kindle.noteWork)
        let notes = kindle.notes
        print("   notes:", notes.sorted { $0.key < $1.key }.flatMap(\.value).map(\.expression).joined(separator: ", "), kindle.noteWork)
        hand.check("hard words are explained below their paragraph", !words.notePlaces.isEmpty && words.notePlaces.allSatisfy { $0.words != nil }, notes)
        if let note = words.notePlaces.first, let wanted = note.words {
            words.mouseMoved(with: move(to: words.convert(words.place(ofLetterAt: note.note.location + 1)!, to: nil), beside))
            hand.check("pointing at a note marks its words", words.isMarked(note.note) && words.isMarked(wanted))
        }
        await picture(of: beside, to: path.replacingOccurrences(of: ".png", with: "-second.png"))

        pretended.page = first
        _ = await shows("The gardener opens")
        let asked = kindle.asked
        pretended.page = second
        hand.check("a page seen before", await shows("street with what they grow"))
        pretended.page = first
        hand.check("and another", await shows("The gardener opens"))
        pretended.page = second
        _ = await shows("street with what they grow")
        hand.check("and the notes are there at once", kindle.notes == notes, kindle.notes)
        pretended.page = first
        _ = await shows("The gardener opens")
        hand.check("are not translated again", kindle.asked == asked, kindle.asked - asked)
        kindle.again()
        await hand.wait(300)
        hand.check("asked for, the page is", await shows("The gardener opens") && kindle.asked > asked, kindle.asked - asked)

        window.miniaturize(nil)
        await hand.wait(5000)
        if case .on = kindle.watching {
            kindle.again()
            await hand.wait(800)
            hand.check("a window put away is explained", kindle.message == KindleWatch.Problem.notShown.errorDescription, kindle.message ?? "nothing")
            window.deminiaturize(nil)
            await hand.wait(2000)
            kindle.again()
            await hand.wait(500)
            hand.check("and read again when it is back", await shows("The gardener opens") && kindle.message == nil, kindle.message ?? "")
        } else {
            hand.check("a window put away ends the watching", kindle.message != nil)
            window.deminiaturize(nil)
            await hand.wait(1000)
            _ = await watchIt()
            _ = await shows("The gardener opens")
        }

        kindle.stop()
        pretended.page = second
        await hand.wait(2500)
        hand.check("stopped, nothing is read any more, and the translation stays", !kindle.watch.isWatching && kindle.watching == .off && kindle.paragraphs.first?.text.hasPrefix("The gardener") == true, kindle.watching)

        _ = await watchIt()
        _ = await shows("street with what they grow")
        kindle.watch.patience = 2
        window.close()
        await hand.wait(5000)
        kindle.watch.patience = 60
        hand.check("closing Kindle ends it and says so", !kindle.watch.isWatching && kindle.watching == .off && kindle.message?.contains("読み取りを終えました") == true, "\(kindle.watching) \(kindle.message ?? "")")
        hand.check("with the translation still there", !kindle.paragraphs.isEmpty)

        window.orderFront(nil)
        await hand.wait(500)
        _ = await watchIt()
        await hand.wait(1000)
        beside.performClose(nil)
        await hand.wait(1000)
        hand.check("closing the translation stops the watching", !kindle.watch.isWatching && kindle.watching == .off, kindle.watching)

        let folder = URL(fileURLWithPath: KindleMemory.standard).deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let kept = files.filter { $0.lastPathComponent.hasPrefix("kindle-translations.db") }.compactMap { try? Data(contentsOf: $0) }
        // Notes quote the words they are about, and nothing around them.
        hand.check("the English is not saved", !kept.isEmpty && !kept.contains { $0.range(of: Data("gardener opens".utf8)) != nil || $0.range(of: Data("the fountain".utf8)) != nil })
        NSApp.terminate(nil)
    }
}
