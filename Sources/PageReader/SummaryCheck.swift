import AppKit
import PageText

/// `CHECK="summary <book> <page> <picture>"`: a chapter's summary, with the real AI; `summary-off`:
/// what is shown when it is not running. Best in a chapter that is short.
extension SelfCheck {
    static func checkSummary(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String, isOff: Bool) async {
        let hand = Hand(window: window), summary = reader.summary
        func until(_ seconds: Double, _ isTrue: () -> Bool) async -> Bool {
            let start = Date()
            while !isTrue() { if Date().timeIntervalSince(start) > seconds { return false }; await hand.wait(20) }
            return true
        }
        func isWriting() -> Bool { if case .writing = summary.work { true } else { false } }
        reader.side = .contents
        // The page's notes are left out, to wait for the summary alone, until they are asked for below.
        UserDefaults.standard.setVolatileDomain([NoteWork.setting: false], forName: UserDefaults.argumentDomain)
        view.position = .init(page: number, scroll: 0.1, zoom: 1, fits: true)
        await hand.wait(600)
        guard let pages = summary.pages else { return hand.check("the page is in a chapter", false) }
        hand.check("the page is in the chapter", pages.first <= number && number <= pages.last, pages)
        // One may be saved from PDF Reader.
        let old = summary.text
        summary.writeNow()
        if isOff {
            hand.check("without Ollama it is said", await until(10) { if case .failed = summary.work { true } else { false } }, summary.work)
            await picture(of: window, to: path)
            reader.showAsking(true)
            await hand.wait(1000)
            await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-asking.png"))
            return
        }
        let start = Date()
        hand.check("it is begun", await until(10, isWriting), summary.work)
        // A page that needs notes comes first.
        UserDefaults.standard.setVolatileDomain([NoteWork.setting: true], forName: UserDefaults.argumentDomain)
        guard case .writing(2, _) = summary.work else {
            _ = await until(40) { if case .writing(2, _) = summary.work { true } else { false } }
            reader.explainAgain()
            hand.check("it makes way for the page", summary.work == .waiting, summary.work)
            hand.check("the page's notes are written", await until(10) { reader.noteWork == .writing } && summary.work == .waiting, reader.noteWork)
            hand.check("and it goes on where it was", await until(120) { if case .writing(2, _) = summary.work { true } else { false } }, summary.work)
            print(String(format: "   after %.1f s", Date().timeIntervalSince(start)))
            hand.check("to the end", await until(90) { summary.work == .none } && summary.text != nil && summary.text != old, summary.work)
            print(String(format: "   after %.1f s, with the notes between, %d letters, %d points", Date().timeIntervalSince(start), summary.text?.count ?? 0, summary.text?.components(separatedBy: "\n- ").count ?? 0))
            await hand.wait(300)
            await picture(of: window, to: path)
            let text = summary.text
            // On the first page of a chapter the one before may still be read, above the heading.
            view.go(to: pages.last + 2)
            await hand.wait(300)
            hand.check("another chapter has its own", summary.pages != pages && summary.text != text, summary.pages as Any)
            view.go(to: number)
            await hand.wait(300)
            hand.check("back in the chapter it is there at once", summary.pages == pages && summary.text == text && summary.work == .none, summary.work)
            return
        }
        hand.check("it began with the first step", false, summary.work)
    }
}
