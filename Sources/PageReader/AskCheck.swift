import AppKit
import PageText

/// `CHECK="ask <book> <page> <picture>"`: asking an outside AI, up to the moment the browser would
/// open, and the AI on this Mac for real. The reader's own clipboard is left alone.
extension SelfCheck {
    static func checkAsking(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let hand = Hand(window: window), ask = reader.outside, talk = reader.conversation
        func named(_ end: String) -> String { path.replacingOccurrences(of: ".png", with: "-\(end).png") }
        func until(_ seconds: Double, _ isTrue: () -> Bool) async -> Bool {
            let start = Date()
            while !isTrue() { if Date().timeIntervalSince(start) > seconds { return false }; await hand.wait(20) }
            return true
        }
        var opened: URL?
        ask.open = { opened = $0 }
        ask.clipboard = NSPasteboard(name: .init("page-reader-check"))
        view.position = .init(page: number, scroll: 0.05, zoom: 1, fits: true)
        await hand.wait(400)
        let page = reader.document!.page(at: number - 1)!, box = page.bounds(for: view.displayBox)
        func onWindow(_ point: CGPoint) -> CGPoint { view.convert(view.convert(point, from: page), to: nil) }
        func send(_ service: AskOutside.Service) {
            opened = nil
            ask.ask(service, reader.document!, book: reader.book!.title, chapter: reader.chapter?.title, pages: ask.what == .several ? ask.picked ?? [] : [number], selection: reader.selectedText, withVisual: false)
        }

        // Words selected as the mouse does it.
        let sentence = reader.content!.places[4]
        hand.mouse(.leftMouseDown, onWindow(CGPoint(x: sentence.boxes[0].minX + 1, y: sentence.boxes[0].midY)))
        hand.mouse(.leftMouseDragged, onWindow(CGPoint(x: sentence.boxes[0].midX, y: sentence.boxes[0].midY)))
        hand.mouse(.leftMouseUp, onWindow(CGPoint(x: sentence.boxes[0].midX, y: sentence.boxes[0].midY)))
        await hand.wait(300)
        let words = reader.selectedText ?? ""
        hand.check("the selected words are known", words.count > 5 && sentence.sentence.text.hasPrefix(words.prefix(5)), words)
        hand.check("and what is around them", view.selectionAround?.contains("【\(words)】") == true, view.selectionAround ?? "")

        ask.isShown = true
        await hand.wait(500)
        hand.check("the window to ask from opens", NSApp.windows.contains { $0.isVisible && $0 !== window && $0.parent === window })
        await picture(of: window, to: named("outside"))
        hand.check("nothing is opened or copied before the click", opened == nil && ask.asked == nil)
        send(.chatGPT)
        let question = opened.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value } ?? ""
        hand.check("the question goes along in the link", opened?.host == "chatgpt.com" && question.contains(words) && question.contains("Harbor Systems") && question.contains("\(number) ページ"), question)
        let copied = ask.clipboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))
        hand.check("the page is copied as a picture", abs(Double(copied?.pixelsWide ?? 0) / Double(copied?.pixelsHigh ?? 1) - box.width / box.height) < 0.01 && copied!.pixelsHigh >= 1900, copied as Any)
        ask.what = .several
        await hand.wait(600)
        await picture(of: window, to: named("several"))
        ask.click(9, among: [9, 10], wholeRun: false)
        ask.click(10, among: ask.picked!, wholeRun: false)
        hand.check("a click lets a page go", ask.picked == [], ask.picked as Any)
        ask.click(3, among: ask.picked!, wholeRun: false)
        ask.click(20, among: ask.picked!, wholeRun: true)
        hand.check("with Shift all between, up to the most", ask.picked == Array(3...12), ask.picked as Any)
        ask.picked = [3, 4, 7]
        await hand.wait(300)
        send(.gemini)
        let files = (ask.clipboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.lastPathComponent) ?? []
        hand.check("several pages are copied as files", files == ["01-page-3.png", "02-page-4.png", "03-page-7.png"] && opened?.query == nil, files)
        ask.copyQuestion()
        hand.check("and the question by itself", ask.clipboard.string(forType: .string)?.contains("3〜4、7 ページ") == true, ask.clipboard.string(forType: .string) ?? "")
        ask.isShown = false
        await hand.wait(400)

        view.clearSelection()
        await hand.wait(100)
        hand.check("nothing selected any more", reader.selectedText == nil, reader.selectedText ?? "")
        window.makeFirstResponder(view)
        await hand.key("c")
        hand.check("C takes the frame", reader.marks.tool == .frame, reader.marks.tool)
        let from = CGPoint(x: box.midX - 120, y: box.maxY - 90), to = CGPoint(x: box.midX + 80, y: box.maxY - 190)
        hand.mouse(.leftMouseDown, onWindow(from))
        for step in 1...5 { hand.mouse(.leftMouseDragged, onWindow(CGPoint(x: from.x + (to.x - from.x) * Double(step) / 5, y: from.y + (to.y - from.y) * Double(step) / 5))) }
        await hand.wait(300)
        hand.check("the frame is drawn", view.layer(for: page).framed.map { abs($0.width - 200) < 2 && abs($0.height - 100) < 2 } == true, view.layer(for: page).framed as Any)
        await picture(of: window, to: named("frame"))
        hand.mouse(.leftMouseUp, onWindow(to))
        await hand.wait(500)
        hand.check("a framed part is kept and asked about", ask.parts.count == 1 && ask.isShown && ask.what == .parts && reader.marks.tool == .select && view.layer(for: page).framed == nil, ask.parts)
        send(.claude)
        let part = ask.clipboard.data(forType: .png)
        hand.check("only the part is copied", part.flatMap(NSBitmapImageRep.init(data:)).map { abs(Double($0.pixelsWide) / Double($0.pixelsHigh) - 2) < 0.05 } == true)
        reader.framed(.init(page: number - 1, area: CGRect(x: 60, y: 300, width: 90, height: 220)))
        hand.check("what was asked before is over", ask.asked == nil)
        hand.check("another goes in the order of the book", ask.parts.map(\.page) == [number - 1, number] && ask.parts.allSatisfy { $0.preview != nil }, ask.parts.map(\.page))
        await hand.wait(500)
        await picture(of: window, to: named("parts"))
        ask.close()
        await hand.wait(300)

        // The AI on this Mac.
        reader.showAsking(true)
        defer { reader.showAsking(false) }
        reader.explainAgain()
        _ = await until(20) { reader.noteWork == .writing }
        let start = Date()
        reader.ask("このページは、ざっくり何の話ですか？")
        hand.check("the first words come", await until(25) { talk.turns.last?.answer.isEmpty == false }, talk.turns.last as Any)
        print(String(format: "   after %.1f s", Date().timeIntervalSince(start)))
        hand.check("the answer is written", await until(40) { talk.turns.last?.state == .done }, talk.turns.last?.state as Any)
        print(String(format: "   after %.1f s:", Date().timeIntervalSince(start)), talk.turns.last?.answer ?? "")
        await hand.wait(300)
        await picture(of: window, to: path)
        hand.check("then the notes go on", await until(20) { !reader.explained.isEmpty }, "\(reader.noteWork), open \(reader.isTranslationOpen), page \(reader.content?.number ?? 0)")
        reader.ask("もっと詳しく")
        _ = await until(20) { talk.turns.last?.answer.isEmpty == false }
        talk.stop()
        hand.check("it can be stopped", await until(3) { talk.turns.last?.state == .stopped }, talk.turns.last?.state as Any)
        talk.clear()
        hand.check("and cleared", talk.turns.isEmpty)
    }
}
