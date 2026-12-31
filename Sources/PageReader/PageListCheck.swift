import AppKit
import PageText

/// `CHECK="pages <book> <page> <picture>"`: going to a page by its number and by its small picture,
/// changing the book's language, and a PDF opened from outside.
extension SelfCheck {
    static func checkPages(_ reader: Reader, _ view: PointedPDFView, _ window: NSWindow, _ number: Int, _ path: String) async {
        let hand = Hand(window: window)
        view.go(to: number)
        await hand.wait(300)
        func type(_ text: String) async {
            await hand.realKey(5, [.maskCommand, .maskAlternate])
            await hand.wait(500)
            let field = window.firstResponder as? NSTextView
            hand.check("⌥⌘G puts the cursor in the number", field?.isFieldEditor == true && field?.string == String(reader.content!.number), String(describing: window.firstResponder))
            field?.selectAll(nil)
            field?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            await hand.wait(100)
            await hand.realKey(36)
            await hand.wait(400)
        }
        for (step, name) in [(1, "next"), (-1, "previous")] {
            let before = reader.content!.number
            view.turn(by: step)
            await hand.wait(300)
            hand.check("the \(name) page", reader.content?.number == before + step && view.canTurn(by: step), reader.content?.number as Any)
        }
        view.go(to: 2)
        await hand.wait(300)
        let printed = reader.document!.page(at: 1)!.annotations.filter { $0.url?.absoluteString == "https://example.com/harbor/log" }
        hand.check("an address that is only printed is a link", printed.count == 1 && printed[0].bounds.width > 50, printed.map(\.bounds))
        view.go(to: number)
        await hand.wait(300)
        view.fitPage()
        await hand.wait(300)
        let whole = view.convert(reader.content!.pages[0].bounds(for: .cropBox), from: reader.content!.pages[0])
        hand.check("a whole page fits", whole.height <= view.bounds.height && whole.width <= view.bounds.width && whole.height > view.bounds.height * 0.8 || whole.width > view.bounds.width * 0.8, "\(whole.size) \(view.bounds.size)")
        view.fitWidth()
        await hand.wait(300)
        reader.side = .pages
        await type("14")
        hand.check("a number leads to its page", reader.content?.number == 14 && reader.behind.last?.page == number, reader.content?.number as Any)
        await type("１２")
        hand.check("also in full-width digits", reader.content?.number == 12, reader.content?.number as Any)
        await type("999")
        hand.check("one that is not there leads nowhere", reader.content?.number == 12, reader.content?.number as Any)
        if let numbers = reader.printed { print("   printed numbers:", numbers.prefix(4)) }
        await hand.wait(600)
        await picture(of: window, to: path)
        window.makeFirstResponder(view)

        guard let book = reader.book else { return }
        hand.check("the book is in English", book.language == .english && reader.content?.isJapanese == false)
        reader.setLanguage(.japanese)
        await hand.wait(300)
        hand.check("called Japanese, it is not translated", reader.content?.isJapanese == true && reader.translations.isEmpty && !reader.isTranslating && reader.book?.language == .japanese)
        await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-japanese.png"))
        reader.setPageLanguage(.english)
        await hand.wait(300)
        reader.showTranslation(true)
        await hand.wait(300)
        hand.check("one page of it can be translated all the same", reader.content?.isJapanese == false && (reader.isTranslating || !reader.translations.isEmpty) && reader.book?.language == .japanese)
        view.turn(by: 1)
        await hand.wait(300)
        hand.check("only that one", reader.content?.isJapanese == true)
        view.turn(by: -1)
        reader.setLanguage(.english)
        reader.setPageLanguage(.japanese)
        await hand.wait(300)
        hand.check("and one page of an English book left out", reader.content?.isJapanese == true && reader.book?.isLanguageByReader == true)
        reader.setPageLanguage(.english)
        await hand.wait(300)
        hand.check("called English, it is again", reader.content?.isJapanese == false && reader.book?.language == .english)

        let other = URL(fileURLWithPath: book.path).deletingLastPathComponent().appendingPathComponent("From outside.pdf")
        try? FileManager.default.copyItem(atPath: reader.books.first { $0.id != book.id }!.path, toPath: other.path)
        // The way the Finder does it.
        _ = try? await NSWorkspace.shared.open([other], withApplicationAt: Bundle.main.bundleURL, configuration: .init())
        await hand.wait(1500)
        hand.check("a PDF opened from the Finder is added and shown", reader.book?.path.hasSuffix("From outside.pdf") == true, reader.book?.path as Any)
        hand.check("in the same window", NSApp.windows.filter { $0.isVisible && $0.contentView.flatMap { find(PointedPDFView.self, in: $0) } != nil }.count == 1)
    }
}
