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
    let finder = Finder()
    /// What the left column shows.
    enum Side: String, CaseIterable { case books = "本棚", contents = "目次", marks = "印", find = "検索" }
    var side = Side.books
    private(set) var chapters: [Chapter] = []
    /// The one being read.
    private(set) var chapter: Chapter?
    /// The entries whose parts are shown.
    private(set) var opened: Set<Int> = []
    @ObservationIgnored private var openedByItself: Set<Int> = []
    /// The places left by jumping, and those gone back from; the nearest is the last.
    private(set) var behind: [Library.Position] = []
    private(set) var ahead: [Library.Position] = []
    /// Where the last jump led.
    private var landed: Library.Position?
    /// The same, unless it was going back: a place gone back to is one to remember again.
    @ObservationIgnored private var wandered: Library.Position?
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
        finder.open(URL(fileURLWithPath: book.path), pageCount: opened.pageCount)
        chapters = contents(of: opened)
        arrangement = beginning?.arrangement ?? .continuous
        document = opened
    }

    private func close() {
        view?.closeEditor()
        savePosition()
        work?.cancel()
        marks.close()
        finder.close()
        openedByItself = []
        (chapters, chapter, opened, behind, ahead, landed, wandered) = ([], nil, [], [], [], nil, nil)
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
        if let position = view?.position, !isAt(landed) { read(chapterAt(position)) }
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

    // MARK: Getting around

    private func isAt(_ place: Library.Position?) -> Bool {
        guard let place, let now = view?.position else { return false }
        return now.page == place.page && abs(now.scroll - place.scroll) < 0.003
    }

    /// Goes somewhere far away and remembers the place left. Not when nothing was read since the
    /// last jump: going through a list of places leaves only the one it began at.
    func jump(_ go: (PointedPDFView) -> Void) {
        guard let view, let left = view.position else { return }
        let wandering = isAt(wandered)
        go(view)
        if isAt(left) { return }
        if !wandering { leave(left) }
        land()
        wandered = landed
    }

    /// A link in the book was followed by PDFKit itself.
    func followed(from left: Library.Position) {
        if isAt(left) { return }
        leave(left)
        land()
    }

    private func leave(_ place: Library.Position) {
        behind.append(place)
        ahead = []
    }

    private func land() {
        landed = view?.position
        if let landed { read(chapterAt(landed)) }
    }

    func goBack() { retrace(\.behind, \.ahead) }
    func goForward() { retrace(\.ahead, \.behind) }

    private func retrace(_ from: ReferenceWritableKeyPath<Reader, [Library.Position]>, _ to: ReferenceWritableKeyPath<Reader, [Library.Position]>) {
        guard let view, let now = view.position, let place = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(now)
        view.go(to: place.page, scroll: place.scroll)
        land()
        wandered = nil
    }

    /// Within a page or two of where the jump led.
    var offersWayBack: Bool {
        guard let landed, let content, !behind.isEmpty || !ahead.isEmpty else { return false }
        return abs(content.number - landed.page) <= 2
    }

    func go(to chapter: Chapter) {
        jump { $0.go(to: chapter.page, top: chapter.top) }
        // Several may begin at one place, or on a page that is shown whole.
        (landed, wandered) = (view?.position, view?.position)
        read(chapter)
    }

    func toggle(_ chapter: Chapter) {
        openedByItself.remove(chapter.id)
        if opened.remove(chapter.id) == nil { opened.insert(chapter.id) }
    }

    private func chapterAt(_ place: Library.Position) -> Chapter? {
        guard let page = document?.page(at: place.page - 1) else { return nil }
        return PageText.chapter(at: place.page, top: place.scroll * page.bounds(for: .cropBox).height, in: chapters)
    }

    private func read(_ chapter: Chapter?) {
        guard chapter != self.chapter else { return }
        self.chapter = chapter
        // What opened by itself closes again; what the reader opened stays.
        let parents = Set(chapter?.parents ?? []), kept = opened.subtracting(openedByItself)
        openedByItself = parents.subtracting(kept)
        opened = kept.union(parents)
    }

    func find(_ step: Int) {
        Task { if let hit = await finder.step(step, from: content?.number ?? 1) { show(hit) } }
    }

    func go(to hit: Hit) {
        finder.choose(hit)
        show(hit)
    }

    private func show(_ hit: Hit) { jump { $0.reveal(hit) } }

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
