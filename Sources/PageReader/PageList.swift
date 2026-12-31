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

/// The pages of the book in small, and going to one by its number.
struct PageList: View {
    let reader: Reader
    @FocusState private var isTyping: Bool

    var body: some View {
        if let document = reader.document, let thumbnails = reader.thumbnails {
            ScrollViewReader { list in
                VStack(alignment: .leading, spacing: 6) {
                    NumberField(name: "ページ", shown: String(reader.content?.number ?? 1), after: "/ \(document.pageCount)", focus: $isTyping) { typed in
                        guard let number = Int(typed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? typed), (1...document.pageCount).contains(number) else { return false }
                        reader.jump { $0.go(to: number) }
                        return true
                    }
                    if let numbers = reader.printed {
                        NumberField(name: "本の番号", shown: numbers[(reader.content?.number ?? 1) - 1], after: "紙面の番号", focus: nil) { typed in
                            let wanted = (typed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? typed).lowercased()
                            guard let index = numbers.firstIndex(where: { $0.lowercased() == wanted }) else { return false }
                            reader.jump { $0.go(to: index + 1) }
                            return true
                        }
                        .help("目次や索引に書かれている番号で移動します")
                    }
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
            .onChange(of: reader.wantsNumber, initial: true) {
                guard reader.wantsNumber else { return }
                reader.wantsNumber = false
                // The field is there only a moment after this column is.
                Task { isTyping = true }
            }
            // For another book, begin anew.
            .id(ObjectIdentifier(document))
        } else {
            ContentUnavailableView("本を開いてください", systemImage: "square.grid.2x2")
        }
    }
}

/// Shows where the reader is, and takes a number to go to with Return.
private struct NumberField: View {
    let name, shown, after: String
    let focus: FocusState<Bool>.Binding?
    let go: (String) -> Bool
    @State private var typed = ""
    @State private var isWrong = false
    @FocusState private var own: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(name).frame(width: 52, alignment: .leading)
            TextField(name, text: $typed).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 58)
                .focused(focus ?? $own)
                .onSubmit { if go(typed.trimmingCharacters(in: .whitespaces)) { isWrong = false; typed = shown } else { isWrong = true } }
            Text(isWrong ? "ありません" : after).foregroundStyle(isWrong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .onChange(of: shown, initial: true) { (typed, isWrong) = (shown, false) }
        .onChange(of: typed) { if typed != shown { isWrong = false } }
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
