import AppKit
import Observation
import PageText
import PDFKit

/// The library and the book that is open: the page being read, its sentences, their translations,
/// and the sentence pointed at on either side.
@MainActor @Observable
final class Reader {
    /// The page being read, or both pages of the open book.
    struct PageContent {
        let pages: [PDFPage]
        /// The number of the first one.
        let number: Int
        let paragraphs: [Paragraph]
        /// Where each sentence is drawn, in the order of the page.
        let places: [(sentence: Sentence, boxes: [CGRect])]
        /// All in Japanese already, so there is nothing to translate.
        let isJapanese: Bool
    }

    private(set) var books: [Library.Book] = []
    private(set) var book: Library.Book?
    private(set) var document: PDFDocument?
    private(set) var content: PageContent?
    private(set) var translations: [Sentence: String] = [:]
    private(set) var isTranslating = false
    var problem: String?
    var pointedAt: Sentence?
    let marks = Marks()
    private(set) var arrangement = Library.Arrangement.continuous
    /// What the pages show now, as a percentage of the printed size.
    var percent = 100
    /// Where to begin when the pages come up.
    @ObservationIgnored private(set) var beginning: Library.Position?
    @ObservationIgnored weak var view: PointedPDFView?

    @ObservationIgnored private var library: Library?
    @ObservationIgnored private let translator = Translator()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init() {
        attempt {
            library = try Library()
            books = try library!.books()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.view?.closeEditor()
                self?.savePosition()
            }
        }
        // Back to the book that was read last.
        if let last = books.first, last.progress != nil, FileManager.default.fileExists(atPath: last.path) { open(last) }
    }

    // MARK: Books

    func add(_ urls: [URL]) {
        var last: Int?
        for url in urls where url.pathExtension.lowercased() == "pdf" { attempt { last = try library?.add(path: url.path) } }
        refresh()
        if let added = books.first(where: { $0.id == last }) { open(added) }
    }

    func remove(_ book: Library.Book) {
        if book.id == self.book?.id { close() }
        attempt { try library?.remove(book.id) }
        refresh()
    }

    func isMissing(_ book: Library.Book) -> Bool { !FileManager.default.fileExists(atPath: book.path) }

    /// Whether a file is the one the book was added with, or `nil` when that cannot be told.
    func isSame(_ url: URL, as book: Library.Book) -> Bool? {
        guard let known = try? library?.fingerprint(of: book.id) else { return nil }
        return (try? Library.fingerprint(path: url.path)) == known
    }

    func move(_ book: Library.Book, to url: URL) {
        if book.id == self.book?.id { close() }
        attempt { try library?.move(book.id, to: url.path) }
        refresh()
        if let moved = books.first(where: { $0.id == book.id }) { open(moved) }
    }

    func open(_ book: Library.Book) {
        guard book.id != self.book?.id || document == nil else { return }
        close()
        problem = nil
        self.book = book
        guard !isMissing(book) else {
            problem = "PDF が見つかりません。動かしたか、名前を変えた場合は、選び直してください。\n\(book.path)"
            return
        }
        guard let opened = PDFDocument(url: URL(fileURLWithPath: book.path)), !opened.isLocked, opened.pageCount > 0 else {
            problem = "この PDF は開けませんでした。壊れているか、パスワードがかかっています。"
            return
        }
        attempt { beginning = try library?.position(in: book.id) }
        if book.pageCount == 0 || book.language == nil { describe(book, opened) }
        if book.cover == nil { drawCover(book, opened) }
        keepFingerprint(book)
        if let library { marks.open(book.id, in: library) }
        arrangement = beginning?.arrangement ?? .continuous
        document = opened
    }

    private func close() {
        view?.closeEditor()
        savePosition()
        work?.cancel()
        marks.close()
        (book, document, content, beginning, pointedAt) = (nil, nil, nil, nil, nil)
        translations = [:]
        isTranslating = false
    }

    private func refresh() {
        attempt { books = try library?.books() ?? [] }
        if let id = book?.id { book = books.first { $0.id == id } }
    }

    private func describe(_ book: Library.Book, _ pdf: PDFDocument) {
        let text = { (key: PDFDocumentAttribute) in
            (pdf.documentAttributes?[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        // Often left over from the tool that made the file ("Microsoft Word - draft.docx").
        let title = text(.titleAttribute).flatMap {
            $0.range(of: #"\.(pdf|docx?|indd|tex|dvi|ps|pptx?)$|^(untitled|microsoft word)"#, options: [.regularExpression, .caseInsensitive]) == nil ? $0 : nil
        }
        let japanese = isJapaneseBook(pagesToSample(pdf.pageCount).map { pdf.page(at: $0 - 1)?.string ?? "" })
        attempt { try library?.describe(book.id, title: title, author: text(.authorAttribute), pageCount: pdf.pageCount, language: japanese ? .japanese : .english) }
        refresh()
    }

    private func drawCover(_ book: Library.Book, _ pdf: PDFDocument) {
        guard let picture = pdf.page(at: 0)?.thumbnail(of: CGSize(width: 240, height: 320), for: .cropBox).tiffRepresentation,
              let jpeg = NSBitmapImageRep(data: picture)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return }
        attempt { try library?.setCover(jpeg, of: book.id) }
        refresh()
    }

    private func keepFingerprint(_ book: Library.Book) {
        guard let library, (try? library.fingerprint(of: book.id)) == .some(nil) else { return }
        Task {
            let fingerprint = await Task.detached { try? Library.fingerprint(path: book.path) }.value
            if let fingerprint { attempt { try library.setFingerprint(fingerprint, of: book.id) } }
        }
    }

    // MARK: Position

    /// Called whenever the pages were scrolled or zoomed.
    func moved() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { savePosition() }
        }
    }

    func savePosition() {
        saving?.cancel()
        guard let book, let document, let position = view?.position, view?.document === document else { return }
        attempt { try library?.save(position, in: book.id, pageCount: document.pageCount) }
        refresh()
    }

    // MARK: Translation

    func show(_ pages: [PDFPage]) {
        guard let first = pages.first, let book, let document, pages != content?.pages else { return }
        work?.cancel()
        pointedAt = nil
        // A Japanese page of an English book is left out.
        let read = book.language == .japanese ? [] : pages.filter { !isJapanese($0.string ?? "") }
        let paragraphs = (read.isEmpty ? pages : read).flatMap(segments(of:))
        let content = PageContent(pages: pages, number: document.index(for: first) + 1, paragraphs: paragraphs,
                                  places: paragraphs.flatMap(\.sentences).map { sentence in (sentence, document.page(at: sentence.page - 1).map { boxes(of: sentence.range, on: $0) } ?? []) },
                                  isJapanese: read.isEmpty)
        self.content = content
        translations = [:]
        if !content.isJapanese {
            attempt {
                for (page, places) in Dictionary(grouping: content.places, by: \.sentence.page) {
                    let saved = try library?.translations(of: book.id, page: page) ?? [:]
                    for (sentence, _) in places { translations[sentence] = saved[sentenceKey(sentence.text)]?.text }
                }
            }
        }
        translate(content, of: book)
    }

    func arrange(_ arrangement: Library.Arrangement) {
        guard arrangement != self.arrangement else { return }
        self.arrangement = arrangement
        view?.arrange(arrangement)
    }

    /// Goes to a place in the book.
    func go(to page: Int, top: Double = 0) { view?.go(to: page, top: top) }

    func translateAgain() {
        guard let content, let book else { return }
        work?.cancel()
        attempt { for page in Set(content.places.map(\.sentence.page)) { try library?.forgetTranslations(of: book.id, page: page) } }
        translations = [:]
        translate(content, of: book)
    }

    private func translate(_ content: PageContent, of book: Library.Book) {
        let missing = content.places.map(\.sentence).filter { translations[$0] == nil }
        isTranslating = !content.isJapanese && !missing.isEmpty
        guard isTranslating else { return }
        work = Task {
            // Pages that only pass by while scrolling are left alone.
            try? await Task.sleep(for: .milliseconds(200))
            for sentence in missing {
                if Task.isCancelled { return }
                do {
                    let translation = try await translator.translate(sentence.text)
                    // Kept even when the page was turned meanwhile: the work is done. Not when
                    // the book is gone, or was removed.
                    if books.contains(where: { $0.id == book.id }) {
                        attempt { try library?.save(.init(text: translation, model: "macOS"), of: sentence.text, in: book.id, page: sentence.page) }
                    }
                    if Task.isCancelled { return }
                    translations[sentence] = translation
                } catch {
                    if Task.isCancelled { return }
                    problem = error.localizedDescription
                    break
                }
            }
            isTranslating = false
        }
    }

    func sentence(at point: CGPoint, on page: PDFPage) -> Sentence? {
        guard let content, let document, content.pages.contains(page) else { return nil }
        let number = document.index(for: page) + 1
        // A little taller than the letters, so the mark does not flicker between two lines.
        return content.places.first { $0.sentence.page == number && $0.boxes.contains { $0.insetBy(dx: -1, dy: -2).contains(point) } }?.sentence
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}
