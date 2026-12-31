import SwiftUI

/// The pages, the translation and the AI side by side. The last two open and close, and are drawn
/// wider or narrower, each on its own.
struct Columns<Pages: View, Translation: View, Asking: View>: View {
    let reader: Reader
    @Binding var pagesWidth: Double
    @ViewBuilder let pages: Pages
    @ViewBuilder let translation: Translation
    @ViewBuilder let asking: Asking
    @AppStorage("translationWidth") private var translationWidth = 440.0
    @AppStorage("askingWidth") private var askingWidth = 320.0
    static var least: Double { 240 }
    static var leastPages: Double { 400 }

    var body: some View {
        GeometryReader { room in
            // The pages keep their room; the translation gives way before the AI.
            let open = room.size.width - Self.leastPages - 2, least = Self.least
            let free = open - (reader.isTranslationOpen ? 0 : ColumnStrip.width) - (reader.isAskingOpen ? 0 : ColumnStrip.width)
            let mostAsking = max(least, free - (reader.isTranslationOpen ? least : 0))
            let asked = reader.isAskingOpen ? min(max(askingWidth, least), mostAsking) : 0
            let mostTranslation = max(least, free - asked)
            HStack(spacing: 0) {
                pages.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { pagesWidth = $0 }
                if reader.isTranslationOpen {
                    ColumnEdge(width: $translationWidth, limits: least...mostTranslation)
                    translation.frame(width: min(max(translationWidth, least), mostTranslation)).frame(maxHeight: .infinity).background(.background)
                } else {
                    ColumnStrip(title: "翻訳", symbol: "translate", hint: "このページの訳と英語の解説 (⌘T)") { reader.showTranslation(true) }
                }
                if reader.isAskingOpen {
                    ColumnEdge(width: $askingWidth, limits: least...mostAsking)
                    asking.frame(width: asked).frame(maxHeight: .infinity).background(.background)
                } else {
                    ColumnStrip(title: "AI", symbol: "bubble.left", hint: "この Mac の AI に、ページや選んだ文字について聞く (⌘J)") { reader.showAsking(true) }
                }
            }
            .onChange(of: open >= 2 * least, initial: true) { _, fits in reader.fitsBoth = fits }
        }
    }
}

/// A closed column stays in sight as a strip at the edge it opens from.
private struct ColumnStrip: View {
    static let width = 36.0
    let title, symbol, hint: String
    let open: () -> Void
    @State private var isPointedAt = false

    var body: some View {
        HStack(spacing: 0) {
            Divider()
            Button(action: open) {
                VStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 14))
                    // Top to bottom, except a name in Latin letters, whose "I" would read as a stroke.
                    if title.first?.isASCII == true { Text(title) } else { VStack(spacing: 0) { ForEach(Array(title.enumerated()), id: \.offset) { Text(String($1)) } } }
                }
                .font(.callout).foregroundStyle(isPointedAt ? .primary : .secondary).padding(.top, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(.primary.opacity(isPointedAt ? 0.06 : 0)).contentShape(.rect)
            }
            .buttonStyle(.plain).onHover { isPointedAt = $0 }.help(hint).accessibilityLabel("\(title)の欄を開く")
        }
        .frame(width: Self.width).background(.bar)
    }
}

/// The name of an open column, what else belongs there, and the button that folds it.
struct ColumnHeader<Actions: View>: View {
    let title, symbol, shortcut: String
    let close: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol).labelStyle(.titleAndIcon).font(.headline).fixedSize()
            Spacer(minLength: 0)
            actions
            Button("\(title)の欄を閉じる", systemImage: "chevron.right.2", action: close).buttonStyle(PageBarButton()).help("たたむ (\(shortcut))")
        }
        // The same height as the row above the pages, which it goes on from.
        .frame(height: 24).padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
        .background(.bar).overlay(alignment: .bottom) { Divider() }
    }
}

/// The line to the left of a column, which can be dragged.
private struct ColumnEdge: View {
    @Binding var width: Double
    let limits: ClosedRange<Double>
    @State private var before: Double?

    var body: some View {
        Divider().overlay {
            Color.clear.frame(width: 9).contentShape(.rect).pointerStyle(.columnResize)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = before ?? min(max(width, limits.lowerBound), limits.upperBound)
                        before = start
                        width = min(max(start - drag.translation.width, limits.lowerBound), limits.upperBound)
                    }
                    .onEnded { _ in before = nil })
        }
        .zIndex(1)
    }
}

/// A title cut to the width of the pages: the window would let it run on over the translation.
func fitted(_ title: String, width: Double) -> String {
    let font = NSFont.systemFont(ofSize: 13, weight: .bold)
    func isTooWide(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: font]).width > max(width, 60) }
    guard isTooWide(title) else { return title }
    var cut = title
    while !cut.isEmpty, isTooWide(cut + "…") { cut.removeLast() }
    return cut.trimmingCharacters(in: .whitespaces) + "…"
}
