import AppKit
import PageText

/// `CHECK="notes <book> <page> <picture>"`: the notes on hard English, with the real AI.
/// `notes-off` instead: what is shown when it is not running.
extension SelfCheck {
    static func checkNotes(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String, isOff: Bool) async {
        let hand = Hand(window: window)
        view.position = .init(page: number, scroll: 0.1, zoom: 1, fits: true)
        let start = Date()
        func until(_ seconds: Double, _ isTrue: () -> Bool) async -> Bool {
            let start = Date()
            while !isTrue() { if Date().timeIntervalSince(start) > seconds { return false }; await hand.wait(50) }
            return true
        }
        if isOff {
            await hand.wait(300)
            // They may be saved from another check.
            reader.explainAgain()
            let failed = await until(15) { if case .failed = reader.noteWork { true } else { false } }
            hand.check("without Ollama it is said, and the translation is there", failed && !reader.translations.isEmpty && reader.problem == nil, reader.noteWork)
            await picture(of: window, to: path)
            return
        }
        guard await until(25, { !reader.explained.isEmpty }) else { return hand.check("a note comes", false, reader.noteWork) }
        print(String(format: "   the first after %.1f s, with the translation of the page", Date().timeIntervalSince(start)))
        hand.check("while the others are still written", reader.noteWork == .writing, reader.noteWork)
        hand.check("all of them come", await until(60) { reader.noteWork == .none }, reader.noteWork)
        print(String(format: "   %d after %.1f s:", reader.explained.count, Date().timeIntervalSince(start)), reader.explained.map { "\($0.note.expression) [\($0.paragraph)]" }.joined(separator: ", "))
        let words = find(PointedTextView.self, in: window.contentView!)!
        hand.check("each is in the text, with its words on the page", words.noteRanges.count == reader.explained.count && reader.explained.allSatisfy { !$0.boxes.isEmpty && $0.page == number })
        hand.check("below the paragraph they are in", zip(reader.explained, words.noteRanges).allSatisfy { explained, range in
            let paragraph = reader.content!.paragraphs[explained.paragraph].sentences, places = words.sentenceRanges
            let own = places.last { $0.sentence == paragraph.last }!.range, next = places.first { $0.range.location > own.location }?.range.location ?? .max
            return range.location > own.location && range.location < next
        })
        words.scrollRangeToVisible(words.noteRanges[0])
        await hand.wait(200)
        words.mouseMoved(with: move(to: words.convert(words.place(ofLetterAt: words.noteRanges[0].location + 1)!, to: nil), window))
        await hand.wait(200)
        let layer = view.layer(for: reader.document!.page(at: number - 1)!)
        hand.check("pointing at one marks its words on the page", layer.boxes == reader.explained[0].boxes && words.isMarked(words.noteRanges[0]), layer.boxes)
        await picture(of: window, to: path)
        words.point(at: nil)
        await hand.wait(200)
        hand.check("and no longer when the pointer has left", layer.boxes.isEmpty && !words.isMarked(words.noteRanges[0]))

        // A note that comes in above must not push away the line being read.
        let all = reader.explained, low = words.sentenceRanges.last!.range.location
        words.scroll(CGPoint(x: 0, y: max(0, words.place(ofLetterAt: low)!.y - 60)))
        let height = words.place(ofLetterAt: low)!.y - words.visibleRect.minY
        words.show(reader.content, reader.translations, all.filter { $0.paragraph != all.map(\.paragraph).min() })
        let after = words.place(ofLetterAt: words.sentenceRanges.last!.range.location)!.y - words.visibleRect.minY
        hand.check("the line being read stays where it is", abs(after - height) < 2 || words.visibleRect.minY <= 1 || words.visibleRect.maxY >= words.bounds.maxY - 1, (height, after, words.visibleRect, words.bounds.height))
        words.show(reader.content, reader.translations, all)

        let notes = reader.explained
        view.go(to: number + 3)
        await hand.wait(300)
        hand.check("another page does not show them", reader.explained != notes)
        view.go(to: number)
        await hand.wait(300)
        hand.check("back on the page they are there at once", reader.explained == notes && reader.noteWork == .none, reader.explained.count)
    }
}
