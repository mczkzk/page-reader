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
            hand.check("⌥⌘G puts the cursor in the number", reader.side == .pages && field?.isFieldEditor == true, String(describing: window.firstResponder))
            field?.selectAll(nil)
            field?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            await hand.wait(100)
            await hand.realKey(36)
            await hand.wait(400)
        }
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
        reader.setLanguage(.english)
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
