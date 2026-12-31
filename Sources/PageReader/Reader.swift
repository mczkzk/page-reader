import Observation
import PageText
import PDFKit

/// The book that is open: the page being read, its sentences, their translations, and the sentence
/// pointed at on either side.
@MainActor @Observable
final class Reader {
    struct PageContent {
        let page: PDFPage
        let paragraphs: [Paragraph]
        /// Where each sentence is drawn, in the order of the page.
        let places: [(sentence: Sentence, boxes: [CGRect])]
    }

    let books = Library()?.books() ?? []
    private(set) var document: PDFDocument?
    private(set) var content: PageContent?
    private(set) var translations: [Sentence: String] = [:]
    private(set) var problem: String?
    var book: Library.Book? { didSet { if let book, book != oldValue { open(URL(fileURLWithPath: book.path)) } } }
    var pointedAt: Sentence?

    @ObservationIgnored private let translator = Translator()
    @ObservationIgnored private var saved: [ObjectIdentifier: [Sentence: String]] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?

    func open(_ url: URL) {
        saved = [:]
        problem = nil
        document = PDFDocument(url: url)
        guard let page = document?.page(at: 0) else {
            content = nil
            problem = "この PDF は開けませんでした。"
            return
        }
        show(page)
    }

    func show(_ page: PDFPage) {
        guard page !== content?.page else { return }
        work?.cancel()
        pointedAt = nil
        let paragraphs = segments(of: page)
        content = PageContent(page: page, paragraphs: paragraphs, places: paragraphs.flatMap(\.sentences).map { ($0, boxes(of: $0.range, on: page)) })
        translations = saved[ObjectIdentifier(page)] ?? [:]
        work = Task {
            // Pages that only pass by while scrolling are left alone.
            try? await Task.sleep(for: .milliseconds(200))
            await translate(page, paragraphs)
        }
    }

    func sentence(at point: CGPoint, on page: PDFPage) -> Sentence? {
        guard let content, content.page === page else { return nil }
        // A little taller than the letters, so the mark does not flicker between two lines.
        return content.places.first { $0.boxes.contains { $0.insetBy(dx: -1, dy: -2).contains(point) } }?.sentence
    }

    private func translate(_ page: PDFPage, _ paragraphs: [Paragraph]) async {
        for sentence in paragraphs.flatMap(\.sentences) where translations[sentence] == nil && !isJapanese(sentence.text) {
            if Task.isCancelled { return }
            do {
                let translation = try await translator.translate(sentence.text)
                saved[ObjectIdentifier(page), default: [:]][sentence] = translation
                if Task.isCancelled { return }
                translations[sentence] = translation
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
                return
            }
        }
    }
}

func isJapanese(_ text: String) -> Bool {
    text.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) || (0x4e00...0x9fff).contains($0.value) }
}
