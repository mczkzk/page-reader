import PageText
import PDFKit
import SwiftUI

/// Small pictures of the pages, drawn from a copy of the book of their own: PDFKit's documents must
/// not be read from two sides at once.
actor Thumbnails {
    private let url: URL
    private var pdf: PDFDocument?
    private let drawn = NSCache<NSNumber, NSImage>()

    init(_ url: URL) { self.url = url }

    func picture(of number: Int) -> NSImage? {
        if let picture = drawn.object(forKey: number as NSNumber) { return picture }
        // Passed by already, in a fast scroll.
        if Task.isCancelled { return nil }
        if pdf == nil { pdf = PDFDocument(url: url) }
        guard let picture = pdf?.page(at: number - 1)?.thumbnail(of: CGSize(width: 200, height: 280), for: .cropBox) else { return nil }
        drawn.setObject(picture, forKey: number as NSNumber)
        return picture
    }
}

/// The page numbers printed in the book, in the order of the pages, or `nil` when they are what
/// counting gives anyway.
func printedNumbers(of pdf: PDFDocument) -> [String]? {
    let labels = (0..<pdf.pageCount).map { pdf.page(at: $0)?.label ?? "" }
    return labels.enumerated().allSatisfy { $1.isEmpty || $1 == String($0 + 1) } ? nil : labels
}

/// The number printed on the page, as the contents and the index give it. Nothing in a book where
/// it is what counting the pages gives.
struct PrintedNumber: View {
    let reader: Reader
    let label, after: String

    var body: some View {
        if let numbers = reader.printed {
            NumberField(name: "本に印刷されたページ番号", label: label, shown: numbers[(reader.content?.number ?? 1) - 1], after: after, width: 40) { typed in
                let wanted = (typed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? typed).lowercased()
                guard let index = numbers.firstIndex(where: { $0.lowercased() == wanted }) else { return false }
                reader.jump { $0.go(to: index + 1) }
                return true
            }
            .help("本に印刷されているページ番号 (目次や索引に書かれている番号)。打って Return で移動")
        }
    }
}

/// The pages of the book in small, and going to one by the number printed on it.
struct PageList: View {
    let reader: Reader

    var body: some View {
        if let document = reader.document, let thumbnails = reader.thumbnails {
            ScrollViewReader { list in
                VStack(alignment: .leading, spacing: 6) {
                    PrintedNumber(reader: reader, label: "本の番号", after: "紙面の番号")
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 10) {
                            ForEach(1...document.pageCount, id: \.self) { number in
                                PageThumbnail(number: number, printed: reader.printed?[number - 1], isRead: reader.content?.pages.contains { document.index(for: $0) == number - 1 } == true,
                                              isBookmarked: reader.marks.bookmarks.contains(number), thumbnails: thumbnails) { reader.jump { $0.go(to: number) } }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 10)
                .onAppear { list.scrollTo(reader.content?.number ?? 1, anchor: .center) }
                .onChange(of: reader.content?.number) { if let number = reader.content?.number { list.scrollTo(number) } }
            }
            // For another book, begin anew.
            .id(ObjectIdentifier(document))
        } else {
            ContentUnavailableView("本を開いてください", systemImage: "square.grid.2x2")
        }
    }
}

/// Shows where the reader is, and takes a number to go to with Return.
struct NumberField: View {
    let name: String
    let label: String?
    let shown, after: String
    var width = 58.0
    let go: (String) -> Bool
    @State private var typed = ""
    @State private var isWrong = false
    @FocusState private var isTyping: Bool
    /// Asked for from elsewhere: puts the cursor here.
    var isWanted: Binding<Bool>?

    var body: some View {
        HStack(spacing: 6) {
            if let label { Text(label).fixedSize() }
            TextField(name, text: $typed).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width)
                .focused($isTyping).foregroundStyle(isWrong ? .red : .primary)
                .onSubmit {
                    isWrong = !go(typed.trimmingCharacters(in: .whitespaces))
                    if !isWrong { typed = shown }
                }
            if isWrong || !after.isEmpty { Text(isWrong ? "ありません" : after).foregroundStyle(isWrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).monospacedDigit().lineLimit(1).fixedSize() }
        }
        .font(.callout)
        .onChange(of: shown, initial: true) { (typed, isWrong) = (shown, false) }
        .onChange(of: typed) { if typed != shown { isWrong = false } }
        // Left without Return: back to where the reader is.
        .onChange(of: isTyping) { if !isTyping { (typed, isWrong) = (shown, false) } }
        .onChange(of: isWanted?.wrappedValue) {
            guard isWanted?.wrappedValue == true else { return }
            isWanted?.wrappedValue = false
            isTyping = true
        }
    }
}

private struct PageThumbnail: View {
    let number: Int
    let printed: String?
    let isRead, isBookmarked: Bool
    let thumbnails: Thumbnails
    let go: () -> Void
    @State private var picture: NSImage?

    var body: some View {
        Button(action: go) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    if let picture { Image(nsImage: picture).resizable().scaledToFit() } else { Rectangle().fill(.quaternary) }
                    if isBookmarked { Image(systemName: "bookmark.fill").foregroundStyle(.red).padding(.trailing, 4) }
                }
                .frame(height: 124)
                .overlay { Rectangle().stroke(isRead ? Color.accentColor : .secondary.opacity(0.3), lineWidth: isRead ? 3 : 1) }
                Text(printed.map { $0 == String(number) || $0.isEmpty ? "\(number)" : "\(number) (\($0))" } ?? "\(number)").font(.caption).monospacedDigit().foregroundStyle(isRead ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(number) ページ")
        .task { picture = await thumbnails.picture(of: number) }
    }
}
