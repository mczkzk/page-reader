import PageText
import SwiftUI

/// Everything that acts on the pages, right above them and never above another column.
struct PageBar: View {
    let reader: Reader

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(isNarrow: false)
            row(isNarrow: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Where there is little room, what also has a key or is seldom needed goes into menus.
    private func row(isNarrow: Bool) -> some View {
        HStack(spacing: 8) {
            Picker("道具", selection: Bindable(reader.marks).tool) {
                ForEach(Tool.allCases) { tool in
                    Label(tool.name, systemImage: tool.symbol).help("\(tool.name) (\(tool.key.uppercased())): \(tool.hint)").tag(tool)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if !isNarrow {
                HStack(spacing: 2) {
                    Button("取り消す", systemImage: "arrow.uturn.backward") { reader.marks.undo() }.help("取り消す (⌘Z)").disabled(!reader.marks.canUndo)
                    Button("やり直す", systemImage: "arrow.uturn.forward") { reader.marks.redo() }.help("やり直す (⇧⌘Z)").disabled(!reader.marks.canRedo)
                }
            }
            HStack(spacing: 2) {
                let page = reader.content?.number ?? 0, on = reader.marks.bookmarks.contains(page), isReading = reader.aloud.state != .off
                Button(on ? "しおりを外す" : "しおりを付ける", systemImage: on ? "bookmark.fill" : "bookmark") { reader.marks.toggleBookmark(page) }
                    .help((on ? "しおりを外す" : "しおりを付ける") + " (⌘D)").disabled(reader.content == nil)
                Button(isReading ? "読み上げを終える" : "読み上げる", systemImage: isReading ? "speaker.wave.2.fill" : "speaker.wave.2") { if isReading { reader.aloud.stop() } else { reader.readAloud() } }
                    .help(isReading ? "読み上げを終える" : "見えている所から読み上げる。文字を選んでいれば、そこだけ")
                Button("外部の AI に聞く", systemImage: "sparkles") { reader.outside.isShown.toggle() }.help("ページの画像を、ChatGPT などの外部の AI に見せて聞く")
                    .popover(isPresented: Bindable(reader.outside).isShown, arrowEdge: .bottom) { AskOutsideView(reader: reader) }
            }
            Spacer(minLength: 0)
            Menu {
                Picker("ページの並べ方", selection: Binding(get: { reader.arrangement }, set: { reader.arrange($0) })) {
                    ForEach(Library.Arrangement.allCases, id: \.self) { Label($0.name, systemImage: $0.symbol) }
                }
                .pickerStyle(.inline)
            } label: { Image(systemName: reader.arrangement.symbol).accessibilityLabel("ページの並べ方") }
            .fixedSize().help("ページの並べ方")
            HStack(spacing: 2) {
                if !isNarrow { Button("縮小", systemImage: "minus.magnifyingglass") { reader.view?.smaller() }.help("縮小 (⌘-)") }
                Menu("\(reader.percent)%") {
                    Button("ウィンドウに合わせる") { reader.view?.fitWidth() }
                    if isNarrow {
                        Button("拡大") { reader.view?.larger() }
                        Button("縮小") { reader.view?.smaller() }
                    }
                    Divider()
                    ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { percent in Button("\(percent)%") { reader.view?.zoom(toPercent: percent) } }
                }
                .monospacedDigit().fixedSize().help("表示の大きさ")
                if !isNarrow { Button("拡大", systemImage: "plus.magnifyingglass") { reader.view?.larger() }.help("拡大 (⌘+)") }
            }
        }
        .labelStyle(.iconOnly).buttonStyle(PageBarButton()).menuStyle(.borderlessButton)
    }
}

/// Large enough to hit, and answering the pointer, without a frame around each.
private struct PageBarButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isPointedAt = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly)
            .frame(width: 26, height: 24)
            .background(.primary.opacity(configuration.isPressed ? 0.15 : isPointedAt && isEnabled ? 0.07 : 0), in: .rect(cornerRadius: 6))
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .contentShape(.rect)
            .onHover { isPointedAt = $0 }
    }
}
