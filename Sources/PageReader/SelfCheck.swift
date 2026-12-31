import AppKit
import PageText
import PDFKit

/// `CHECK="<book> <page> <picture>" PageReader` (not as arguments, which macOS takes for files to open): opens a book, moves the pointer over a sentence on
/// each side as the mouse would, checks the other side, and saves a picture of the window.
@MainActor
enum SelfCheck {
    static func runIfAsked(_ reader: Reader) async {
        let asked = (ProcessInfo.processInfo.environment["CHECK"] ?? "").split(separator: " ").map(String.init)
        guard asked.count == 3, let number = Int(asked[1]) else { return }
        Task {
            try? await Task.sleep(for: .seconds(40))
            print("FAILED: took too long")
            exit(1)
        }
        reader.book = reader.books.first { String($0.id) == asked[0] }
        try? await Task.sleep(for: .seconds(1))
        guard let window = NSApp.windows.first(where: { $0.contentView.flatMap { find(PointedPDFView.self, in: $0) } != nil }),
              let book = find(PointedPDFView.self, in: window.contentView!), let words = find(PointedTextView.self, in: window.contentView!),
              let page = reader.document?.page(at: number - 1) else { print("FAILED: no window"); exit(1) }
        window.makeKeyAndOrderFront(nil)
        let start = Date()
        book.go(to: page)
        while reader.content?.page !== page || reader.translations.count < reader.content!.places.filter({ !isJapanese($0.sentence.text) }).count {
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
        (right, tried) = (0, 0)
        for (sentence, rect) in words.places() {
            tried += 1
            words.mouseMoved(with: move(to: words.convert(rect, to: nil), window))
            if reader.pointedAt == sentence { right += 1 }
        }
        print("pointing at the translation: \(right) of \(tried) right")

        let middle = reader.content!.places[reader.content!.places.count / 2]
        reader.pointedAt = middle.sentence
        try? await Task.sleep(for: .seconds(1))
        let view = window.contentView!.superview!
        let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: asked[2]))
        // Where the mark really is on the window, against where the page says the words are.
        let layer = book.layer(for: page)
        let marked = zip(layer.boxes, middle.boxes).allSatisfy { mine, wanted in
            let drawn = layer.convert(mine.offsetBy(dx: -layer.origin.x, dy: -layer.origin.y), to: book), right = book.convert(wanted, from: page)
            return abs(drawn.minX - right.minX) < 1 && abs(drawn.minY - right.minY) < 1 && abs(drawn.width - right.width) < 1
        }
        print("marked: page", layer.window != nil && !layer.boxes.isEmpty && marked, "translation", words.isMarked(middle.sentence))
        exit(0)
    }


    private static func move(to point: CGPoint, _ window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}

extension PointedTextView {
    /// The middle of the first letters of every sentence.
    func places() -> [(Sentence, CGPoint)] {
        sentenceRanges.compactMap { sentence, range in
            guard let layoutManager, let textContainer, range.length > 0 else { return nil }
            let box = layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: NSRange(location: range.location, length: 1), actualCharacterRange: nil), in: textContainer)
            return (sentence, CGPoint(x: box.midX + textContainerOrigin.x, y: box.midY + textContainerOrigin.y))
        }
    }

    func isMarked(_ sentence: Sentence) -> Bool {
        guard let range = sentenceRanges.first(where: { $0.sentence == sentence })?.range else { return false }
        return layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: range.location, effectiveRange: nil) != nil
    }
}
