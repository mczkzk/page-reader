import Observation
import PageText

/// The Kindle window being watched, and the translation of the page it shows, page after page.
/// Translations are saved by paragraph and not by page (Kindle's pages change with the size of the
/// window and the letters), so a page seen before is shown at once, and one left halfway goes on
/// where it was.
@MainActor @Observable
final class Kindle {
    enum Watching: Equatable { case off, choosing, on(title: String) }
    enum Work { case none, reading, translating }

    struct Paragraph: Equatable {
        let text: String
        let sentences: [String]
        /// One for each sentence, `nil` while it is waiting.
        var translations: [String?]

        init(_ text: String, _ saved: [String]?) {
            self.text = text
            sentences = PageText.sentences(of: text)
            translations = Array(repeating: nil, count: sentences.count)
            guard let saved, !sentences.isEmpty else { return }
            // Read a little differently this time, it can fall into other sentences than when it
            // was translated. The whole translation then goes with the first one.
            if saved.count == sentences.count { translations = saved } else { translations = [saved.joined()] + Array(repeating: "", count: sentences.count - 1) }
        }
    }

    private(set) var watching = Watching.off
    private(set) var work = Work.none
    private(set) var paragraphs: [Paragraph] = []
    /// The page that is shown, `nil` before the first.
    private(set) var page: WholePage?
    private(set) var message: String?
    /// The notes on hard English, by paragraph.
    private(set) var notes: [Int: [Note]] = [:]
    private(set) var noteWork = NoteWork.none
    /// Goes up with every new page.
    private(set) var turn = 0
    /// The paragraphs showing only their translation.
    var closed: Set<Int> = []

    @ObservationIgnored let watch = KindleWatch()
    @ObservationIgnored private let translator = Translator()
    // Without the file, translations are only remembered until the app quits.
    @ObservationIgnored private let memory = (try? KindleMemory()) ?? (try? KindleMemory(path: ":memory:", copying: nil))
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    /// Tells a look at the page from later ones, which are the ones that count.
    @ObservationIgnored private var lastLook = 0
    @ObservationIgnored private var lastRead: ReadPage?
    @ObservationIgnored private var edges = PageEdges()
    /// A page may have gone by unread, so the next one read need not follow the last.
    @ObservationIgnored private var missedOne = false
    /// How many sentences were given to the Mac's translation, for the check.
    @ObservationIgnored private(set) var asked = 0

    init() {
        watch.onTurn = { [weak self] in self?.look() }
        watch.onEnd = { [weak self] in
            self?.finishWatching()
            self?.message = "Kindle のウィンドウが閉じられたか、最小化されたか、共有が止められたため、読み取りを終えました。続けるには、もう一度選んでください。"
        }
    }

    func choose() {
        message = nil
        watching = .choosing
        Task {
            do {
                if let title = try await watch.pick() { begin(title) } else if watching == .choosing { watching = .off }
            } catch {
                watching = .off
                message = error.localizedDescription
            }
        }
    }

    func begin(_ title: String) {
        // Stopped while the stream was still starting.
        guard watch.isWatching else { return watching = .off }
        missedOne = true
        watching = .on(title: title)
        look()
    }

    /// Ends the watching. A page already read is still translated to its end.
    func stop() {
        watch.stop()
        finishWatching()
    }

    private func finishWatching() {
        // A look under way has nothing to look at any more.
        lastLook += 1
        if work == .reading { work = .none }
        watching = .off
    }

    /// Translates the page again, also what was translated before. After a failure, only the rest.
    func again() { look(fresh: message == nil) }

    /// Reads what Kindle shows now, and translates it if it is another page than the one shown.
    private func look(fresh: Bool = false) {
        lastLook += 1
        let mine = lastLook
        if page == nil { work = .reading }
        Task {
            do {
                let read = ReadPage(try await watch.read())
                // Turned again in the meantime: the later look is the one that counts.
                guard mine == lastLook else { return missedOne = true }
                let isSame = lastRead.map(read.isSame) ?? false
                if let lastRead, !isSame, !missedOne { edges.turned(from: lastRead, to: read) }
                missedOne = false
                let failed = message != nil && paragraphs.contains { $0.translations.contains(nil) }
                message = nil
                if work == .reading { work = .none }
                if isSame, !fresh, !failed, page != nil { return }
                lastRead = read
                translate(edges.whole(read), fresh: fresh)
            } catch {
                missedOne = true
                guard mine == lastLook else { return }
                if work == .reading { work = .none }
                message = error.localizedDescription
            }
        }
    }

    private func translate(_ page: WholePage, fresh: Bool) {
        job?.cancel()
        if self.page != page { closed = [] }
        self.page = page
        turn += 1
        paragraphs = page.texts.map { text in Paragraph(text, fresh ? nil : (try? memory?.recall(text)) ?? nil) }
        work = paragraphs.contains { $0.translations.contains(nil) } ? .translating : .none
        defer { explain() }
        guard work == .translating else { return }
        job = Task {
            do {
                for i in paragraphs.indices where paragraphs[i].translations.contains(nil) {
                    var whole: [String] = []
                    for (j, sentence) in paragraphs[i].sentences.enumerated() {
                        asked += 1
                        let translation = try await translator.translate(sentence)
                        if Task.isCancelled { return }
                        whole.append(translation)
                        paragraphs[i].translations[j] = translation
                    }
                    // Not being able to keep it only means translating again.
                    try? memory?.keep(whole, of: paragraphs[i].text, model: "macOS")
                }
            } catch {
                if Task.isCancelled { return }
                // What was translated before it failed stays readable, and the rest can be tried again.
                message = error.localizedDescription
            }
            work = .none
        }
    }

    /// Writes the notes on the page again.
    func explainAgain() { explain(fresh: true) }

    /// Shows the notes on every paragraph, and writes those that are not there yet.
    func explain(fresh: Bool = false) {
        noteTask?.cancel()
        (notes, noteWork) = ([:], .none)
        guard NoteWork.isWanted else { return }
        let paragraphs = paragraphs
        for (i, paragraph) in paragraphs.enumerated() where !fresh { notes[i] = (try? memory?.notes(on: paragraph.text)) ?? nil }
        let waiting = paragraphs.indices.filter { notes[$0] == nil }
        guard !waiting.isEmpty else { return }
        let translating = work == .translating ? job : nil
        noteTask = Task {
            // The translation comes first, and pages only passed by are left alone.
            await translating?.value
            try? await Task.sleep(for: .milliseconds(800))
            if Task.isCancelled { return }
            do {
                var model = "none"
                for i in waiting {
                    let picks = HardWords.pick(from: paragraphs[i].sentences, most: 3)
                    var written: [Note] = []
                    if !picks.isEmpty {
                        if noteWork != .writing {
                            noteWork = .writing
                            model = try await LocalAI.shared.model()
                        }
                        try await LocalAI.shared.explain(picks, model: model) { note in
                            guard !Task.isCancelled else { return }
                            written.append(note)
                            notes[i] = written
                        }
                    }
                    if Task.isCancelled { return }
                    try? memory?.keep(written, on: paragraphs[i].text, model: model)
                }
                noteWork = .none
            } catch { if !Task.isCancelled { noteWork = .failed(error.localizedDescription) } }
        }
    }
}
