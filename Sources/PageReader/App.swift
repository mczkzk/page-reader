import PageText
import SwiftUI
import UniformTypeIdentifiers

@main
struct PageReaderApp: App {
    @State private var reader = Reader()

    var body: some Scene {
        Window("Page Reader", id: "main") {
            ReaderWindow(reader: reader)
                .task { await SelfCheck.runIfAsked(reader) }
        }
        .defaultSize(width: 1280, height: 860)
        .commands {
            // The keys are taken by the pages themselves (PointedPDFView), which know "+" on every keyboard.
            CommandGroup(after: .toolbar) {
                Button("拡大") { reader.view?.larger() }.keyboardShortcut("+")
                Button("縮小") { reader.view?.smaller() }.keyboardShortcut("-")
                Button("実寸 (100%)") { reader.view?.zoom(toPercent: 100) }.keyboardShortcut("0")
                Button("幅に合わせる") { reader.view?.fitWidth() }.keyboardShortcut("9")
                Divider()
            }
        }
    }
}

struct ReaderWindow: View {
    let reader: Reader
    @State private var adding = false
    @State private var removing: Library.Book?
    @State private var moving: Library.Book?
    @State private var choosingMoved = false
    @State private var unsure: (book: Library.Book, url: URL, isOther: Bool)?

    var body: some View {
        questions(files(window))
    }

    private var window: some View {
        NavigationSplitView {
            shelf
        } detail: {
            detail
        }
        .navigationTitle(reader.book?.title ?? "Page Reader")
        .navigationSubtitle(reader.content.map { "\($0.number) / \(reader.document?.pageCount ?? 0) ページ" } ?? "")
        .toolbar { tools }
    }

    private var shelf: some View {
        List(selection: Binding(get: { reader.book?.id }, set: { id in
            if let book = reader.books.first(where: { $0.id == id }) { reader.open(book) }
        })) {
            ForEach(reader.books) { book in
                BookRow(book: book).tag(book.id).contextMenu {
                    Button("ファイルを選び直す…") { chooseMoved(book) }
                    Button("本棚から削除…", role: .destructive) { removing = book }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 240)
    }

    @ViewBuilder private var detail: some View {
        if reader.document != nil {
            HSplitView {
                BookView(reader: reader).frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                translation.frame(minWidth: 260, idealWidth: 420, maxWidth: .infinity, maxHeight: .infinity).background(.background)
            }
        } else {
            ContentUnavailableView {
                Label(reader.book?.title ?? "本を選んでください", systemImage: "book")
            } description: {
                Text(reader.problem ?? "左の本棚から選ぶか、PDF をここに落としてください。")
            } actions: {
                if let book = reader.book { Button("ファイルを選び直す…") { chooseMoved(book) } }
            }
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup {
            Button("縮小", systemImage: "minus.magnifyingglass") { reader.view?.smaller() }.help("縮小 (⌘-)").disabled(reader.document == nil)
            Menu("\(reader.percent)%") {
                Button("幅に合わせる") { reader.view?.fitWidth() }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { percent in Button("\(percent)%") { reader.view?.zoom(toPercent: percent) } }
            }
            .help("表示の大きさ").disabled(reader.document == nil)
            Button("拡大", systemImage: "plus.magnifyingglass") { reader.view?.larger() }.help("拡大 (⌘+)").disabled(reader.document == nil)
        }
        ToolbarItem {
            Button("訳し直す", systemImage: "arrow.clockwise") { reader.translateAgain() }
                .help("このページを訳し直す")
                .disabled(reader.content?.isJapanese ?? true)
        }
        ToolbarItem { Button("PDF を追加", systemImage: "plus") { adding = true }.help("PDF を本棚に追加") }
    }

    private func files(_ view: some View) -> some View {
        view
            .fileImporter(isPresented: $adding, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { if case .success(let urls) = $0 { reader.add(urls) } }
            // On a view of its own: two of them on one view cancel each other.
            .background(Color.clear.fileImporter(isPresented: $choosingMoved, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result, let book = moving else { return }
                let same = reader.isSame(url, as: book)
                if same == true { reader.move(book, to: url) } else { unsure = (book, url, same == false) }
            })
            .dropDestination(for: URL.self) { urls, _ in
                reader.add(urls)
                return urls.contains { $0.pathExtension.lowercased() == "pdf" }
            }
    }

    private func questions(_ view: some View) -> some View {
        view
            .confirmationDialog("「\(removing?.title ?? "")」を本棚から削除しますか？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { book in
                Button("削除", role: .destructive) { reader.remove(book) }
            } message: { _ in
                Text("PDF ファイル自体は残りますが、読んだ位置、訳、マーカー、付箋、しおりなどは削除されます。")
            }
            .confirmationDialog("「\(unsure?.book.title ?? "")」をこのファイルに付け替えますか？", isPresented: Binding(get: { unsure != nil }, set: { if !$0 { unsure = nil } })) {
                Button("付け替える") { if let unsure { reader.move(unsure.book, to: unsure.url) } }
            } message: {
                Text((unsure?.isOther == true ? "選んだファイルは、この本を登録したときの PDF と中身が違います。" : "選んだファイルが、登録したときの PDF と同じかどうかを確かめられません。") + "別の本や別の版だと、訳やマーカーがずれたページに付きます。")
            }
    }

    private func chooseMoved(_ book: Library.Book) {
        moving = book
        choosingMoved = true
    }

    private var translation: some View {
        VStack(spacing: 0) {
            if let problem = reader.problem {
                HStack(alignment: .top) {
                    Text(problem).foregroundStyle(.red).textSelection(.enabled)
                    Spacer()
                    Button("閉じる", systemImage: "xmark") { reader.problem = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                .padding()
            }
            if reader.content?.isJapanese == true {
                ContentUnavailableView("日本語のページです", systemImage: "character.book.closed.ja", description: Text("訳すものはありません。"))
            } else if reader.content?.paragraphs.isEmpty == true {
                ContentUnavailableView("文字のないページです", systemImage: "photo", description: Text("図や写真だけのページや、スキャンしたページは訳せません。"))
            } else {
                TranslationView(reader: reader)
                    .overlay(alignment: .topTrailing) { if reader.isTranslating { ProgressView().controlSize(.small).padding(8) } }
            }
        }
    }
}

struct BookRow: View {
    let book: Library.Book

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let cover = book.cover.flatMap(NSImage.init(data:)) { Image(nsImage: cover).resizable().scaledToFit() } else { Image(systemName: "book.closed").foregroundStyle(.secondary) }
            }
            .frame(width: 36, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).lineLimit(2)
                if book.fileName != book.title { Text(book.fileName).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                if let progress = book.progress { Text("\(Int((progress * 100).rounded()))%").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
        .help(book.path)
    }
}
