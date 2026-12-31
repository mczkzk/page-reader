import PageText
import SwiftUI

/// The search field and the places found, with a few words around each.
struct FindList: View {
    let reader: Reader
    @FocusState private var isWriting: Bool

    var body: some View {
        let finder = reader.finder
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("この本を検索", text: Bindable(finder).query)
                    .textFieldStyle(.plain).focused($isWriting)
                    .onSubmit { reader.find(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                    .onExitCommand { finder.query = "" }
                if !finder.query.isEmpty {
                    Button("消す", systemImage: "xmark.circle.fill") { finder.query = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(6).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7)).padding(.horizontal, 10)
            if !finder.query.isEmpty {
                HStack {
                    Text(count).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if finder.isSearching { ProgressView().controlSize(.mini) }
                    Button("前へ", systemImage: "chevron.up") { reader.find(-1) }.help("前へ (⇧⌘G)").disabled(finder.hits.isEmpty)
                    Button("次へ", systemImage: "chevron.down") { reader.find(1) }.help("次へ (⌘G、Enter)").disabled(finder.hits.isEmpty)
                }
                .font(.callout).labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 12)
            }
            ScrollViewReader { scroller in
                List(finder.hits) { hit in
                    Button { reader.go(to: hit) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            words(hit).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(hit.page)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.callout).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(RoundedRectangle(cornerRadius: 6).fill(hit == finder.now ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear)))
                }
                .onChange(of: finder.now) { if let hit = finder.now { scroller.scrollTo(hit.id) } }
            }
        }
        .onAppear { isWriting = true }
        .onChange(of: finder.focus) { isWriting = true }
    }

    private var count: String {
        let finder = reader.finder
        if finder.hits.isEmpty { return finder.isSearching ? "検索中…" : "見つかりません" }
        let all = "\(finder.hits.count)\(finder.isCut ? " 件以上" : " 件")"
        return finder.current.map { "\($0 + 1) / \(all)" } ?? all
    }

    private func words(_ hit: Hit) -> Text {
        Text("\(Text(hit.before).foregroundStyle(.secondary))\(Text(hit.match).bold())\(Text(hit.after).foregroundStyle(.secondary))")
    }
}

/// The book's table of contents. The chapter being read is marked, and the parts it lies in are open.
struct ContentsList: View {
    let reader: Reader

    var body: some View {
        if reader.chapters.isEmpty {
            ContentUnavailableView("目次がありません", systemImage: "list.bullet", description: Text(reader.document == nil ? "本を開くと出ます。" : "この PDF には目次が入っていません。"))
        } else {
            ScrollViewReader { scroller in
                List(reader.chapters.filter { $0.parents.allSatisfy(reader.opened.contains) }) { chapter in
                    row(chapter)
                        .listRowBackground(RoundedRectangle(cornerRadius: 6).fill(chapter == reader.chapter ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear)))
                }
                .onAppear { if let now = reader.chapter { scroller.scrollTo(now.id, anchor: .center) } }
                .onChange(of: reader.chapter) { if let now = reader.chapter { scroller.scrollTo(now.id) } }
            }
        }
    }

    private func row(_ chapter: Chapter) -> some View {
        let isOpen = reader.opened.contains(chapter.id)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Button(isOpen ? "閉じる" : "開く", systemImage: "chevron.right") { reader.toggle(chapter) }
                .labelStyle(.iconOnly).font(.caption2.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 12).opacity(chapter.hasParts ? 1 : 0).disabled(!chapter.hasParts)
            Button { reader.go(to: chapter) } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(chapter.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(chapter.page)").foregroundStyle(.secondary).monospacedDigit()
                }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain).font(.callout).padding(.leading, CGFloat(chapter.depth) * 12).help(chapter.title)
    }
}
