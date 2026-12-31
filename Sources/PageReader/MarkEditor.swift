import PageText
import SwiftUI

/// What is being written about a mark. Saved when the small window over the page closes,
/// however that happens.
@MainActor @Observable
final class Draft {
    let mark: Mark
    var color: String
    var text: String

    init(_ mark: Mark) {
        self.mark = mark
        color = mark.color
        if case .highlight(_, let comment) = mark.shape { text = comment ?? "" } else { text = mark.text ?? "" }
    }

    var result: Mark {
        var result = mark
        result.color = color
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mark.shape {
        case .highlight(let boxes, _): result.shape = .highlight(boxes, comment: written.isEmpty ? nil : written)
        case .note: result.text = written
        case .ink: break
        }
        return result
    }
}

struct MarkEditor: View {
    @Bindable var draft: Draft
    let remove: () -> Void
    let close: () -> Void
    @FocusState private var writing: Bool

    private var tool: Tool {
        switch draft.mark.shape {
        case .highlight: .highlight
        case .ink: .pen
        case .note: .note
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tool == .highlight, let words = draft.mark.text { Text("“\(words)”").font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            if tool != .pen {
                TextEditor(text: $draft.text)
                    .font(.body)
                    .focused($writing)
                    .frame(minHeight: 80, maxHeight: 200)
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty { Text(tool == .note ? "メモを書く…" : "コメントを書く…").foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false) }
                    }
                    .accessibilityLabel(tool == .note ? "付箋" : "コメント")
            }
            HStack {
                Swatches(colors: tool.colors, chosen: $draft.color)
                Spacer()
                Button("削除", systemImage: "trash", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).help("削除")
                Button("完了", action: close).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(12)
        .frame(width: 270)
        .onAppear { writing = tool == .note }
    }
}

struct Swatches: View {
    let colors: [String]
    @Binding var chosen: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(colors.enumerated()), id: \.element) { index, color in
                Button { chosen = color } label: {
                    Circle().fill(Color(nsColor: NSColor(hex: color))).frame(width: 16, height: 16)
                        .padding(2)
                        .overlay { if chosen == color { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("色 \(index + 1)")
                .accessibilityAddTraits(chosen == color ? .isSelected : [])
            }
        }
    }
}
