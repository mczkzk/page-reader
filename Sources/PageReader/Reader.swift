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
    /// Remembered apart for books in English and in Japanese, which have nothing to translate.
    private(set) var isTranslationOpen = true
    private(set) var isAskingOpen = UserDefaults.standard.bool(forKey: "askingOpen")
    /// Whether the window has room for the translation and the AI together. Without it, opening one
    /// closes the other, but only for now.
    @ObservationIgnored var fitsBoth = true {
        didSet { if !fitsBoth, isTranslationOpen, isAskingOpen { showAsking(false, isRemembered: false) } }
    }
    /// A note on hard English and where its words are on the page.
    struct Explained: Equatable {
        let page: Int
        /// The one it is shown below, by its place among those of the page.
        let paragraph: Int
        let note: Note
        let boxes: [CGRect]
    }
    private(set) var explained: [Explained] = []
    let summary = ChapterSummary()
    let backups = Backups()
    /// A backup the reader is asked about.
    var incoming: Library.Incoming?
    /// Where the library is kept that a backup has just replaced.
    var replaced: URL?
    private(set) var noteWork = NoteWork.none
    /// The note pointed at, by its place in `explained`.
    var pointedNote: Int?
    var problem: String?
    var pointedAt: Sentence?
    let marks = Marks()
    let finder = Finder()
    let aloud = ReadAloud()
    let outside = AskOutside()
    let conversation = Conversation()
    /// The words selected on the pages.
    var selectedText: String?
    /// What the left column shows.
    enum Side: String, CaseIterable { case books = "本棚", pages = "ページ", contents = "目次", find = "検索", marks = "メモ" }
    var side = Side.books
    /// The page numbers printed in the book, where they are not what counting gives.
    private(set) var printed: [String]?
    private(set) var thumbnails: Thumbnails?
    /// The reader asked to type a page number.
    var wantsNumber = false
    var wantsQuestion = false
    /// Counts the times the left column was asked to open or close.
    private(set) var leftToggles = 0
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
    /// The rest of the book, translated ahead.
    let bookAhead = Ahead()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    /// Notes are still to be written for the page.
    @ObservationIgnored private var isNoting = false
    /// How often uncommon words are in the book.
    @ObservationIgnored private var wordCounts: Task<[String: Int], Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init() {
        attempt {
            library = try Library()
            books = try library!.books()
            backups.start(library!)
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

    // MARK: Backups

    func look(at backup: URL) { attempt { incoming = try library?.look(at: backup) } }

    func restore(_ incoming: Library.Incoming) {
        // What is open is about the library that goes away.
        close()
        attempt { replaced = try library?.restore(incoming) }
        refresh()
        backups.forget()
        if let last = books.first, last.progress != nil, !isMissing(last) { open(last) }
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
        printed = printedNumbers(of: opened)
        thumbnails = Thumbnails(URL(fileURLWithPath: book.path))
        summary.open(library.map { .init(book: book.id, document: opened, library: $0) })
        if book.language != .japanese {
            // With a copy of its own: PDFKit's documents must not be read from two sides at once.
            wordCounts = Task.detached(priority: .utility) {
                guard let pdf = PDFDocument(url: URL(fileURLWithPath: book.path)) else { return [:] }
                return HardWords.counts(in: (0..<pdf.pageCount).lazy.map { pdf.page(at: $0)?.string ?? "" })
            }
        }
        arrangement = beginning?.arrangement ?? .continuous
        isTranslationOpen = wantsTranslation
        openAhead()
        document = opened
    }

    /// A book in Japanese has nothing to translate.
    private func openAhead() {
        bookAhead.open(library.flatMap { library in book.flatMap { $0.language == .japanese ? nil : .init(book: $0, library: library, translate: translator.translate) } })
    }

    private func close() {
        view?.closeEditor()
        savePosition()
        work?.cancel()
        bookAhead.open(nil)
        noteTask?.cancel()
        wordCounts = nil
        aloud.stop()
        outside.close()
        conversation.clear()
        selectedText = nil
        (explained, noteWork, pointedNote) = ([], .none, nil)
        marks.close()
        finder.close()
        openedByItself = []
        summary.open(nil)
        (printed, thumbnails) = (nil, nil)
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

    /// What the reader says about the book is never replaced by a guess.
    func setLanguage(_ language: Library.Book.Language) {
        guard let book, let pages = content?.pages else { return }
        attempt { try library?.setLanguage(language, of: book.id) }
        refresh()
        isTranslationOpen = wantsTranslation
        openAhead()
        content = nil
        show(pages)
    }

    /// For the pages shown only, against what is so for the book.
    func setPageLanguage(_ language: Library.Book.Language) {
        guard let book, let document, let pages = content?.pages else { return }
        attempt { for page in pages { try library?.setLanguage(language, of: book.id, page: document.index(for: page) + 1) } }
        content = nil
        show(pages)
    }

    private var translationSetting: String { "translationOpen." + (book?.language ?? .english).rawValue }
    private var wantsTranslation: Bool { UserDefaults.standard.object(forKey: translationSetting) as? Bool ?? (book?.language != .japanese) }

    /// Closed, nothing is translated or explained.
    func showTranslation(_ isOpen: Bool, isRemembered: Bool = true) {
        guard isOpen != isTranslationOpen else { return }
        isTranslationOpen = isOpen
        if isRemembered { UserDefaults.standard.set(isOpen, forKey: translationSetting) }
        if isOpen, !fitsBoth { showAsking(false, isRemembered: false) }
        work?.cancel()
        isTranslating = false
        if let content, let book { translate(content, of: book) }
        explain()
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
        summary.show(chapter.map { chapterPages(around: $0, in: chapters, pageCount: document?.pageCount ?? 1) })
        // What opened by itself closes again; what the reader opened stays.
        let parents = Set(chapter?.parents ?? []), kept = opened.subtracting(openedByItself)
        openedByItself = parents.subtracting(kept)
        opened = kept.union(parents)
    }

    func toggleLeft() { leftToggles += 1 }

    func showAsking(_ isOpen: Bool, isRemembered: Bool = true) {
        guard isOpen != isAskingOpen else { return }
        isAskingOpen = isOpen
        if isRemembered { UserDefaults.standard.set(isOpen, forKey: "askingOpen") }
        wantsQuestion = isOpen
        if isOpen, !fitsBoth { showTranslation(false, isRemembered: false) }
    }

    func askForNumber() { wantsNumber = true }

    func find(_ step: Int) {
        Task { if let hit = await finder.step(step, from: content?.number ?? 1) { show(hit) } }
    }

    func go(to hit: Hit) {
        finder.choose(hit)
        show(hit)
    }

    private func show(_ hit: Hit) { jump { $0.reveal(hit) } }

    // MARK: Asking

    /// A part of a page was framed to ask an outside AI about.
    func framed(_ part: AskOutside.Part) {
        var part = part
        part.preview = document?.page(at: part.page - 1).flatMap { AskOutside.picture(of: $0, part.area) }.flatMap(NSImage.init(data:))
        outside.add(part)
        outside.what = .parts
        marks.tool = .select
        outside.isShown = true
    }

    /// Asks the AI on this Mac, which does one thing at a time: what it was writing waits.
    func ask(_ question: String) {
        guard let content, let page = view?.position?.page else { return }
        let sentences = content.paragraphs.map { $0.sentences.map(\.text).joined(separator: " ") }
        noteTask?.cancel()
        summary.hold()
        conversation.ask(question, page: page, text: sentences.joined(separator: "\n"), selection: selectedText, around: view?.selectionAround) { [weak self] in
            guard let self, !self.conversation.isWriting else { return }
            if self.isNoting { self.explain() } else { self.summary.goOn() }
        }
    }

    // MARK: Reading aloud

    func readAloud() {
        guard let view, let content, let place = view.position else { return }
        // The page follows the voice, but only when the sentence is out of sight.
        aloud.start(in: view, page: content.pages.count > 1 ? content.number : place.page) { [weak self] sentence, boxes in
            if let first = boxes.first { self?.view?.reveal(first, on: sentence.page) } else { self?.view?.go(to: sentence.page) }
        }
    }

    // MARK: Translation

    func show(_ pages: [PDFPage]) {
        guard let first = pages.first, let book, let document, pages != content?.pages else { return }
        work?.cancel()
        pointedAt = nil
        // A Japanese page of an English book is left out.
        let said = (try? library?.pageLanguages(of: book.id)) ?? [:]
        let read = pages.filter { page in said[document.index(for: page) + 1].map { $0 == .english } ?? (book.language != .japanese && !isJapanese(page.string ?? "")) }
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
        explain()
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
        explain()
    }

    // MARK: Notes on hard English

    /// Writes the notes on the page again.
    func explainAgain() {
        guard let content, let book else { return }
        attempt { for page in Set(content.places.map(\.sentence.page)) { try library?.forgetNotes(of: book.id, page: page) } }
        explain()
    }

    /// Shows the notes on the page, and writes them if there are none yet. Only for the page being
    /// read, because each takes the AI some seconds.
    func explain() {
        noteTask?.cancel()
        isNoting = false
        (explained, noteWork, pointedNote) = ([], .none, nil)
        // The page on the screen comes before the summary: the AI does one thing at a time.
        summary.hold()
        guard let content, let book, let document, !content.isJapanese, isTranslationOpen, NoteWork.isWanted else { return rest() }
        var waiting: [(page: Int, paragraphs: [(index: Int, sentences: [String])])] = []
        for page in Set(content.places.map(\.sentence.page)).sorted() {
            if let saved = (try? library?.notes(of: book.id, page: page)) ?? nil {
                explained += saved.map { explained($0, on: page, of: document, content) }
            } else {
                waiting.append((page, content.paragraphs.enumerated().compactMap { index, paragraph in
                    let sentences = paragraph.sentences.filter { $0.page == page }.map(\.text)
                    return sentences.isEmpty ? nil : (index, sentences)
                }))
            }
        }
        guard !waiting.isEmpty else { return rest() }
        isNoting = true
        let translating = work, asking = conversation.task
        noteTask = Task {
            // The translation comes first, and pages only passed by are left alone.
            await translating?.value
            try? await Task.sleep(for: .milliseconds(800))
            let counts = await wordCounts?.value ?? [:]
            await asking?.value
            do {
                for (page, paragraphs) in waiting {
                    if Task.isCancelled { return }
                    noteWork = .writing
                    let model = try await LocalAI.shared.model()
                    var notes: [Note] = []
                    try await LocalAI.shared.explain(paragraphs.map(\.sentences), terms: 5, words: 5, counts: counts, model: model) { _, note in
                        guard !Task.isCancelled else { return }
                        notes.append(note)
                        explained.append(explained(note, on: page, of: document, content))
                    }
                    if Task.isCancelled { return }
                    if books.contains(where: { $0.id == book.id }) { attempt { try library?.save(notes, of: book.id, page: page, model: model) } }
                }
                noteWork = .none
            } catch { if !Task.isCancelled { noteWork = .failed(error.localizedDescription) } }
            if !Task.isCancelled {
                isNoting = false
                rest()
            }
        }
    }

    /// Nothing more to do for the page: the AI may go on with the summary.
    private func rest() { if !conversation.isWriting { summary.goOn() } }

    private func explained(_ note: Note, on number: Int, of document: PDFDocument, _ content: PageContent) -> Explained {
        let wanted = SearchText(note.expression)
        let paragraph = content.paragraphs.firstIndex { paragraph in
            !SearchText(paragraph.sentences.filter { $0.page == number }.map(\.text).joined(separator: " ")).ranges(of: wanted).isEmpty
        } ?? content.paragraphs.count - 1
        guard let page = document.page(at: number - 1), let range = SearchText(page.string ?? "").ranges(of: wanted).first else { return Explained(page: number, paragraph: paragraph, note: note, boxes: []) }
        return Explained(page: number, paragraph: paragraph, note: note, boxes: boxes(of: range, on: page))
    }

    /// What is pointed at beside the page: a sentence, or the words of a note.
    var markedOnPage: (page: Int, boxes: [CGRect])? {
        if let pointedNote, explained.indices.contains(pointedNote) { return (explained[pointedNote].page, explained[pointedNote].boxes) }
        if let place = content?.places.first(where: { $0.sentence == pointedAt }) { return (place.sentence.page, place.boxes) }
        return aloud.spoken.map { ($0.sentence.page, $0.boxes) }
    }

    private func translate(_ content: PageContent, of book: Library.Book) {
        let missing = content.places.map(\.sentence).filter { translations[$0] == nil }
        isTranslating = isTranslationOpen && !content.isJapanese && !missing.isEmpty
        bookAhead.hold()
        guard isTranslating else {
            if isTranslationOpen { bookAhead.goOn(from: content.number) }
            return
        }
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
                    isTranslating = false
                    return
                }
            }
            isTranslating = false
            bookAhead.goOn(from: content.number)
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
