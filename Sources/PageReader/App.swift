import PageText
import SwiftUI
import UniformTypeIdentifiers

@main
struct PageReaderApp: App {
    @State private var reader = Reader()
    @State private var kindle = Kindle()

    var body: some Scene {
        Window("Page Reader", id: "main") {
            ReaderWindow(reader: reader)
                .task { await SelfCheck.runIfAsked(reader, kindle) }
        }
        .defaultSize(width: 1280, height: 860)
        .commands {
            CommandGroup(after: .newItem) { KindleButton().keyboardShortcut("k", modifiers: [.command, .shift]) }
            CommandGroup(replacing: .undoRedo) {
                Button("取り消す") { undo(redo: false) }.keyboardShortcut("z")
                Button("やり直す") { undo(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("この本を検索…") { reader.finder.ask() }.keyboardShortcut("f").disabled(reader.document == nil)
                Button("次を検索") { reader.find(1) }.keyboardShortcut("g").disabled(reader.finder.hits.isEmpty)
                Button("前を検索") { reader.find(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(reader.finder.hits.isEmpty)
            }
            CommandMenu("ページ") {
                Button("前にいた所へ戻る") { reader.goBack() }.keyboardShortcut("[").disabled(reader.behind.isEmpty)
                Button("戻る前の所へ進む") { reader.goForward() }.keyboardShortcut("]").disabled(reader.ahead.isEmpty)
                Divider()
                Button("しおりを付ける / 外す") { if let page = reader.content?.number { reader.marks.toggleBookmark(page) } }.keyboardShortcut("d")
                Divider()
                Button("ページ番号へ移動…") { reader.askForNumber() }.keyboardShortcut("g", modifiers: [.command, .option]).disabled(reader.document == nil)
                Button("前のページ") { reader.view?.turn(by: -1) }
                Button("次のページ") { reader.view?.turn(by: 1) }
                Divider()
                ForEach(Library.Arrangement.allCases, id: \.self) { arrangement in Button(arrangement.name) { reader.arrange(arrangement) } }
            }
            // The keys are taken by the pages themselves (PointedPDFView), which know "+" on every keyboard.
            CommandGroup(after: .toolbar) {
                Button("拡大") { reader.view?.larger() }.keyboardShortcut("+")
                Button("縮小") { reader.view?.smaller() }.keyboardShortcut("-")
                Button("実寸 (100%)") { reader.view?.zoom(toPercent: 100) }.keyboardShortcut("0")
                Button("ウィンドウに合わせる") { reader.view?.fitWidth() }.keyboardShortcut("9")
                Divider()
            }
        }

        Window("Kindle の翻訳", id: "kindle") { KindleWindow(kindle: kindle) }
            .defaultSize(width: 440, height: 820)
            // Only when asked for: it is of no use without Kindle.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }

    /// While writing in a note, the writing is what is undone.
    private func undo(redo: Bool) {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable {
            if redo { text.undoManager?.redo() } else { text.undoManager?.undo() }
        } else if redo { reader.marks.redo() } else { reader.marks.undo() }
    }
}

extension Library.Arrangement {
    var name: String {
        switch self {
        case .continuous: "縦にスクロール"
        case .single: "1 ページずつ"
        case .spread: "見開き (2 ページ並べて)"
        }
    }
    var symbol: String {
        switch self {
        case .continuous: "scroll"
        case .single: "doc"
        case .spread: "book.pages"
        }
    }
}

/// The keys without Command: the tools, and turning pages. They work wherever the reader clicked
/// last, except while writing.
@MainActor
func press(_ event: NSEvent, _ reader: Reader) -> Bool {
    guard reader.document != nil, let window = event.window ?? NSApp.keyWindow, window === reader.view?.window, window.attachedSheet == nil,
          event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) else { return false }
    if let text = window.firstResponder as? NSText, text.isEditable { return false }
    switch event.specialKey {
    case .leftArrow: reader.view?.turn(by: -1); return true
    case .rightArrow: reader.view?.turn(by: 1); return true
    case .pageUp where reader.view?.turnsPages == true: reader.view?.turn(by: -1); return true
    case .pageDown where reader.view?.turnsPages == true: reader.view?.turn(by: 1); return true
    default: break
    }
    if event.keyCode == 53 { // Escape
        reader.marks.tool = .select
        return true
    }
    guard let tool = Tool.allCases.first(where: { $0.key == event.charactersIgnoringModifiers?.lowercased() }) else { return false }
    reader.marks.tool = tool
    return true
}

struct ReaderWindow: View {
    let reader: Reader
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var keys: Any?
    @State private var adding = false
    @State private var removing: Library.Book?
    @State private var moving: Library.Book?
    @State private var choosingMoved = false
    @State private var unsure: (book: Library.Book, url: URL, isOther: Bool)?

    var body: some View {
        questions(files(window))
    }

    private var window: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                switch reader.side {
                case .books: shelf
                case .contents:
                    VStack(spacing: 0) {
                        ChapterSummaryView(summary: reader.summary)
                        ContentsList(reader: reader)
                    }
                case .pages: PageList(reader: reader)
                case .marks: MarkList(reader: reader)
                case .find: FindList(reader: reader)
                }
            }
            .frame(maxHeight: .infinity)
            .safeAreaInset(edge: .top) {
                Picker("左の欄", selection: Bindable(reader).side) { ForEach(Reader.Side.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.bottom, 6)
            }
            .safeAreaInset(edge: .bottom) {
                if reader.side == .books {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("PDF を追加…", systemImage: "plus") { adding = true }
                        KindleButton()
                        Divider()
                        BackupBar(reader: reader)
                    }
                    .buttonStyle(.borderless).padding(8)
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 250)
        } detail: {
            detail
        }
        .navigationTitle(reader.book?.title ?? "Page Reader")
        .navigationSubtitle(reader.content.map { "\($0.number) / \(reader.document?.pageCount ?? 0) ページ" + ((reader.printed?[$0.number - 1]).flatMap { $0.isEmpty ? nil : " (本の番号 \($0))" } ?? "") } ?? "")
        .toolbar { tools }
        .onChange(of: reader.finder.focus) {
            columns = .all
            reader.side = .find
        }
        .onChange(of: reader.wantsNumber) { if reader.wantsNumber { columns = .all } }
        // From the Finder, or dropped on the app's icon.
        .onOpenURL { url in if url.isFileURL { reader.add([url]) } }
        .onAppear {
            keys = keys ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                MainActor.assumeIsolated { press(event, reader) } ? nil : event
            }
        }
    }

    private var shelf: some View {
        List(selection: Binding(get: { reader.book?.id }, set: { id in
            // A moment later: opening a book changes the list, which is still busy with the click.
            Task { if let book = reader.books.first(where: { $0.id == id }), id != reader.book?.id { reader.open(book) } }
        })) {
            ForEach(reader.books) { book in
                BookRow(book: book).tag(book.id).contextMenu {
                    Button("ファイルを選び直す…") { chooseMoved(book) }
                    Button("本棚から削除…", role: .destructive) { removing = book }
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if reader.document != nil {
            HSplitView {
                BookView(reader: reader).frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) { colors }
                    .overlay(alignment: .bottom) { wayBack }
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

    /// Over the top of the page, so nothing in the toolbar moves when the tool changes.
    @ViewBuilder private var colors: some View {
        if !reader.marks.tool.colors.isEmpty {
            Swatches(colors: reader.marks.tool.colors, chosen: Bindable(reader.marks).color)
                .padding(8).background(.regularMaterial, in: .capsule).shadow(radius: 2).padding(8)
        }
    }

    /// Offered near where a jump landed, and gone once the reader goes on from there.
    @ViewBuilder private var wayBack: some View {
        if reader.offersWayBack {
            HStack(spacing: 14) {
                if let place = reader.behind.last { Button("\(place.page) ページに戻る", systemImage: "chevron.backward") { reader.goBack() }.help("前にいた所へ戻る (⌘[)") }
                if let place = reader.ahead.last { Button("\(place.page) ページへ進む", systemImage: "chevron.forward") { reader.goForward() }.help("戻る前の所へ進む (⌘])") }
            }
            .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: .capsule).shadow(radius: 2).padding(12)
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem {
            Picker("道具", selection: Bindable(reader.marks).tool) {
                ForEach(Tool.allCases) { tool in
                    Label(tool.name, systemImage: tool.symbol).help("\(tool.name) (\(tool.key.uppercased())): \(tool.hint)").tag(tool)
                }
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly).disabled(reader.document == nil)
        }
        ToolbarItemGroup {
            Button("取り消す", systemImage: "arrow.uturn.backward") { reader.marks.undo() }.help("取り消す (⌘Z)").disabled(!reader.marks.canUndo)
            Button("やり直す", systemImage: "arrow.uturn.forward") { reader.marks.redo() }.help("やり直す (⇧⌘Z)").disabled(!reader.marks.canRedo)
        }
        ToolbarItem {
            let page = reader.content?.number ?? 0, on = reader.marks.bookmarks.contains(page)
            Button(on ? "しおりを外す" : "しおりを付ける", systemImage: on ? "bookmark.fill" : "bookmark") { reader.marks.toggleBookmark(page) }
                .help((on ? "しおりを外す" : "しおりを付ける") + " (⌘D)").disabled(reader.content == nil)
        }
        ToolbarItemGroup {
            Menu {
                Picker("ページの並べ方", selection: Binding(get: { reader.arrangement }, set: { reader.arrange($0) })) {
                    ForEach(Library.Arrangement.allCases, id: \.self) { Label($0.name, systemImage: $0.symbol) }
                }
                .pickerStyle(.inline)
            } label: { Label("ページの並べ方", systemImage: reader.arrangement.symbol) }
            .help("ページの並べ方").disabled(reader.document == nil)
            Button("縮小", systemImage: "minus.magnifyingglass") { reader.view?.smaller() }.help("縮小 (⌘-)").disabled(reader.document == nil)
            Menu("\(reader.percent)%") {
                Button("ウィンドウに合わせる") { reader.view?.fitWidth() }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { percent in Button("\(percent)%") { reader.view?.zoom(toPercent: percent) } }
            }
            .help("表示の大きさ").disabled(reader.document == nil)
            Button("拡大", systemImage: "plus.magnifyingglass") { reader.view?.larger() }.help("拡大 (⌘+)").disabled(reader.document == nil)
        }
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
            .confirmationDialog("このバックアップに戻しますか？", isPresented: Binding(get: { reader.incoming != nil }, set: { if !$0 { reader.incoming = nil } }), presenting: reader.incoming) { incoming in
                Button("戻す", role: .destructive) { reader.restore(incoming) }
                Button("キャンセル", role: .cancel) { incoming.discard() }
            } message: { incoming in
                Text("本 \(incoming.books) 冊、マーカー・付箋・しおりなど \(incoming.marks) 個" + (incoming.lastRead.map { "、最後に読んだのは \($0.formatted(date: .long, time: .shortened))" } ?? "") + "。\n今の本棚はこの内容に置き換わります。今の本棚も別のファイルに残すので、あとで元に戻せます。")
            }
            .alert("バックアップから戻しました", isPresented: Binding(get: { reader.replaced != nil }, set: { if !$0 { reader.replaced = nil } }), presenting: reader.replaced) { kept in
                Button("OK") {}
                Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([kept]) }
            } message: { kept in
                Text("戻す前の本棚は「\(kept.lastPathComponent)」に残してあります。元に戻すときは、「バックアップから戻す」でこのファイルを選んでください。")
            }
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
            if reader.content?.isJapanese == false {
                HStack {
                    Text("訳").font(.headline)
                    if reader.isTranslating { ProgressView().controlSize(.small) }
                    Spacer()
                    PageMenu(translateAgain: reader.translateAgain, explainAgain: reader.explainAgain, showNotes: reader.explain) {
                        Divider()
                        Button("この本は日本語 (訳さない)") { reader.setLanguage(.japanese) }
                    }
                }
                .padding(.horizontal, 14).padding(.top, 10)
            }
            if let problem = reader.marks.problem ?? reader.problem {
                HStack(alignment: .top) {
                    Text(problem).foregroundStyle(.red).textSelection(.enabled)
                    Spacer()
                    Button("閉じる", systemImage: "xmark") { (reader.problem, reader.marks.problem) = (nil, nil) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                .padding()
            }
            if reader.content?.isJapanese == true {
                ContentUnavailableView("日本語のページです", systemImage: "character.book.closed.ja", description: Text("訳すものはありません。"))
                // Only where the whole book was taken for Japanese, not for one page of an English one.
                if reader.book?.language == .japanese { Button("この本を英語の本として訳す") { reader.setLanguage(.english) }.padding(.bottom, 24) }
            } else if reader.content?.paragraphs.isEmpty == true {
                ContentUnavailableView("文字のないページです", systemImage: "photo", description: Text("図や写真だけのページや、スキャンしたページは訳せません。"))
            } else {
                TranslationView(reader: reader)
                NoteStatus(work: reader.noteWork, retry: reader.explain)
            }
        }
    }
}

/// The book's bookmarks, then every highlight, note and stroke, in reading order.
struct MarkList: View {
    let reader: Reader

    var body: some View {
        let marks = reader.marks.inReadingOrder
        if marks.isEmpty && reader.marks.bookmarks.isEmpty {
            ContentUnavailableView("まだありません", systemImage: "highlighter", description: Text("上の道具でマーカー、付箋、手書きを付けるか、⌘D でしおりを付けられます。"))
        } else {
            List {
                if !reader.marks.bookmarks.isEmpty {
                    Section("しおり") {
                        ForEach(reader.marks.bookmarks, id: \.self) { page in
                            row { Label("\(page) ページ", systemImage: "bookmark.fill") } go: { reader.jump { $0.go(to: page) } }
                                .contextMenu { Button("しおりを外す") { reader.marks.toggleBookmark(page) } }
                        }
                    }
                }
                if !marks.isEmpty {
                    Section("マーカー、付箋、手書き") {
                        ForEach(marks) { mark in
                            row { MarkRow(mark: mark) } go: { reader.jump { $0.go(to: mark.page, top: mark.top) } }
                                .contextMenu { Button("削除", role: .destructive) { reader.marks.remove(mark) } }
                        }
                    }
                }
            }
        }
    }

    private func row(@ViewBuilder _ content: () -> some View, go: @escaping () -> Void) -> some View {
        Button(action: go) { content().frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
    }
}

struct MarkRow: View {
    let mark: Mark

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: symbol).foregroundStyle(.black.opacity(0.7)).frame(width: 20, height: 20).background(Color(nsColor: NSColor(hex: mark.color)), in: .rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                switch mark.shape {
                case .highlight(_, let comment):
                    Text(mark.text ?? "").lineLimit(3)
                    if let comment { Text(comment).foregroundStyle(.secondary).lineLimit(3) }
                case .note: Text(mark.text ?? "").lineLimit(4)
                case .ink: Text("手書き").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(mark.page)").foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
    }

    private var symbol: String {
        switch mark.shape {
        case .highlight: Tool.highlight.symbol
        case .ink: Tool.pen.symbol
        case .note: Tool.note.symbol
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
        // All of one height, so the list need not measure rows while they change places.
        .frame(height: 62)
        .help(book.path)
    }
}
