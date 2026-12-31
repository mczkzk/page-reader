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
    }
}

struct ReaderWindow: View {
    @Bindable var reader: Reader
    @State private var choosing = false

    var body: some View {
        NavigationSplitView {
            List(reader.books, selection: Binding(get: { reader.book }, set: { reader.book = $0 })) { book in
                Text(book.title).lineLimit(2).tag(book)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 220)
        } detail: {
            if reader.document == nil {
                ContentUnavailableView("本を選んでください", systemImage: "book", description: Text(reader.problem ?? "左の一覧から選ぶか、「PDF を開く」で選べます。"))
            } else {
                HSplitView {
                    BookView(reader: reader).frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 0) {
                        if let problem = reader.problem { Text(problem).foregroundStyle(.red).padding() }
                        TranslationView(reader: reader)
                    }
                    .frame(minWidth: 260, idealWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
        }
        .toolbar {
            Button("PDF を開く", systemImage: "folder") { choosing = true }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                reader.book = nil
                reader.open(url)
            }
        }
    }
}
