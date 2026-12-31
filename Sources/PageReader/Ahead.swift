import Observation
import PageText
import PDFKit
import SwiftUI

/// Translates the rest of the book while the reader has all of the page on the screen, so that the
/// next ones are there at once.
@MainActor @Observable
final class Ahead {
    struct Source {
        let book: Library.Book
        let library: Library
        let translate: (String) async throws -> String
    }

    /// Cuts the pages into sentences away from the window, with a copy of its own: PDFKit's documents
    /// must not be read from two sides at once.
    private actor Pages {
        private let url: URL
        private var pdf: PDFDocument?
        init(_ url: URL) { self.url = url }

        func sentences(of number: Int) -> (all: [String], isJapanese: Bool) {
            if pdf == nil { pdf = PDFDocument(url: url) }
            guard let page = pdf?.page(at: number - 1) else { return ([], false) }
            return (segments(of: page).flatMap(\.sentences).map(\.text), isJapanese(page.string ?? ""))
        }
    }

    private static let setting = "pausesAhead"
    private(set) var isPaused = UserDefaults.standard.bool(forKey: setting)
    private(set) var isWorking = false
    private(set) var count = 0
    private(set) var finished: Set<Int> = []
    var isFinished: Bool { count > 0 && finished.count == count }
    var percent: Int { count == 0 ? 0 : min(finished.count * 100 / count, isFinished ? 100 : 99) }

    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var pages: Pages?
    @ObservationIgnored private var from = 1
    /// The page on the screen is being translated, or the translation is closed.
    @ObservationIgnored private var isHeld = true
    @ObservationIgnored private var task: Task<Void, Never>?

    func open(_ source: Source?) {
        task?.cancel()
        self.source = source
        pages = source.map { Pages(URL(fileURLWithPath: $0.book.path)) }
        (isWorking, isHeld, finished, count) = (false, true, [], source?.book.pageCount ?? 0)
    }

    func hold() {
        isHeld = true
        task?.cancel()
        isWorking = false
    }

    func goOn(from page: Int) {
        (isHeld, from) = (false, page)
        work()
    }

    func pause(_ isPaused: Bool) {
        self.isPaused = isPaused
        UserDefaults.standard.set(isPaused, forKey: Self.setting)
        if isPaused { task?.cancel(); isWorking = false } else { work() }
    }

    private func work() {
        task?.cancel()
        isWorking = false
        guard !isHeld, !isPaused, !isFinished, let source, let pages else { return }
        isWorking = true
        task = Task(priority: .utility) {
            // Pages that only pass by are left alone.
            try? await Task.sleep(for: .seconds(1))
            for page in pagesAhead(from: from, of: count) where !finished.contains(page) {
                if Task.isCancelled { return }
                let (sentences, isJapanese) = await pages.sentences(of: page)
                if Task.isCancelled { return }
                let said = ((try? source.library.pageLanguages(of: source.book.id)) ?? [:])[page]
                if said.map({ $0 == .english }) ?? !isJapanese {
                    let saved = (try? source.library.translations(of: source.book.id, page: page)) ?? [:]
                    for sentence in sentences where saved[sentenceKey(sentence)] == nil {
                        // Whatever is wrong is told on the page being read, and tried again from there.
                        guard let translation = try? await source.translate(sentence), !Task.isCancelled else {
                            if !Task.isCancelled { isWorking = false }
                            return
                        }
                        try? source.library.save(.init(text: translation, model: "macOS"), of: sentence, in: source.book.id, page: page)
                    }
                }
                finished.insert(page)
            }
            isWorking = false
        }
    }
}

/// How far the book is translated, in the row above the translation.
struct AheadStatus: View {
    let ahead: Ahead
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Label(ahead.isFinished ? "翻訳完了" : ahead.isPaused ? "停止中 \(ahead.percent)%" : "\(ahead.percent)%", systemImage: ahead.isFinished ? "checkmark.circle" : ahead.isPaused ? "pause" : "book")
                .labelStyle(.titleAndIcon).font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize().contentShape(.rect)
        }
        .buttonStyle(.plain).help("この本の翻訳の進み具合")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("この本の翻訳 (この Mac の中で)").font(.headline)
                Text("\(ahead.finished.count) / \(ahead.count) ページ").monospacedDigit()
                Text(ahead.isFinished ? "全ページを翻訳しました。" : ahead.isPaused ? "一時停止中です。開いているページの翻訳だけは続きます。" : "開いているページを先に訳し、そのあと続きのページを訳しておきます。")
                if !ahead.isFinished {
                    Text("アプリを開いている間だけ進み、次に開いたときは続きから進めます。動いている間は電力を使うので、電池が気になるときは止めてください。").foregroundStyle(.secondary)
                    Button(ahead.isPaused ? "再開する" : "一時停止する", systemImage: ahead.isPaused ? "play.fill" : "pause.fill") { ahead.pause(!ahead.isPaused) }
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 270, alignment: .leading).padding(14)
        }
    }
}
