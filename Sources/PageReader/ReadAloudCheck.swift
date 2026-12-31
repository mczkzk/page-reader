import AppKit
import PageText

/// `CHECK="aloud <book> <page> <picture>"`: reading aloud, with the real voice but without a sound.
extension SelfCheck {
    static func checkReadingAloud(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let hand = Hand(window: window), aloud = reader.aloud
        UserDefaults.standard.setVolatileDomain(["readAloudVolume": 0.0, "readAloudRate": 1.5], forName: UserDefaults.argumentDomain)
        (aloud.volume, aloud.rate) = (0, 1.5)
        func until(_ seconds: Double, _ isTrue: () -> Bool) async -> Bool {
            let start = Date()
            while !isTrue() { if Date().timeIntervalSince(start) > seconds { return false }; await hand.wait(20) }
            return true
        }
        view.position = .init(page: number, scroll: 0.3, zoom: 1, fits: true)
        await hand.wait(300)
        let place = view.position
        reader.readAloud()
        await hand.wait(200)
        guard let first = aloud.spoken else { return hand.check("it reads", false, aloud.state) }
        let page = reader.document!.page(at: number - 1)!, shown = view.convert(first.boxes[0], from: page)
        hand.check("from the first sentence in sight", first.sentence.page == number && view.bounds.contains(shown) && first.sentence != reader.content!.places[0].sentence, first.sentence.text)
        hand.check("the page stays where it was", describe(view.position) == describe(place), describe(view.position))
        let words = find(PointedTextView.self, in: window.contentView!)
        hand.check("it is marked on both sides", view.layer(for: page).boxes == first.boxes && words?.isMarked(first.sentence) != false)
        await picture(of: window, to: path)
        let start = Date(), next = reader.content!.places.firstIndex { $0.sentence == first.sentence }! + 1
        hand.check("the next sentence follows", await until(25) { aloud.spoken?.sentence == reader.content!.places[next].sentence }, aloud.spoken?.sentence.text ?? "")
        print(String(format: "   after %.1f s, %d letters", Date().timeIntervalSince(start), first.sentence.text.count))
        await hand.key(" ")
        hand.check("space pauses", aloud.state == .paused)
        await hand.wait(1000)
        hand.check("and it stays", aloud.spoken?.sentence == reader.content!.places[next].sentence)
        await hand.key(" ")
        hand.check("space goes on", aloud.state == .speaking)
        let other = reader.content!.places[next + 3]
        await hand.click(view.convert(view.convert(CGPoint(x: other.boxes[0].midX, y: other.boxes[0].midY), from: page), to: nil))
        hand.check("a click on a sentence goes on from there", aloud.spoken?.sentence == other.sentence, "\(aloud.spoken?.sentence.text ?? "") instead of \(other.sentence.text)")
        aloud.go(to: reader.content!.places.last!.sentence)
        aloud.skip(1)
        await hand.wait(400)
        hand.check("after the page comes the next, turned to", aloud.spoken?.sentence.page == number + 1 && reader.content?.number == number + 1, "\(aloud.spoken?.sentence.page ?? 0) \(reader.content?.number ?? 0)")
        hand.check("without leaving a way back", reader.behind.isEmpty)
        reader.arrange(.spread)
        await hand.wait(300)
        aloud.go(to: reader.content!.places.last!.sentence)
        aloud.skip(1)
        await hand.wait(400)
        hand.check("also in the open book", aloud.spoken.map { spoken in reader.content!.pages.contains { reader.document!.index(for: $0) + 1 == spoken.sentence.page } } == true, aloud.spoken?.sentence.page as Any)
        reader.arrange(.continuous)
        aloud.stop()
        await hand.wait(200)
        hand.check("stopped, nothing is marked", aloud.state == .off && view.layer(for: view.currentPage!).boxes.isEmpty)
        view.go(to: reader.document!.pageCount)
        await hand.wait(200)
        reader.readAloud()
        aloud.go(to: reader.content!.places.last!.sentence)
        aloud.skip(1)
        hand.check("it ends with the book", aloud.state == .off)
        reader.readAloud()
        reader.open(reader.books.first { $0.id != reader.book!.id }!)
        hand.check("and when another is opened", aloud.state == .off)
        await hand.wait(1000)
        reader.readAloud()
        await hand.wait(200)
        hand.check("a Japanese book is read too", aloud.state == .speaking && aloud.spoken != nil, "\(aloud.state) \(describe(view.position)) \(reader.content?.number ?? 0) \(reader.book?.title ?? "")")
        aloud.stop()
    }
}
