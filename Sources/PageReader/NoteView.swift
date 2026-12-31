import PageText
import SwiftUI

/// Whether notes on hard English are being written.
enum NoteWork: Equatable {
    case none, writing, failed(String)

    static let setting = "showsNotes"
    /// The reader can do without them; writing them keeps the Mac busy.
    static var isWanted: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }
}

/// What can be done about the page's translation and notes.
struct PageMenu<More: View>: View {
    let translateAgain, explainAgain, showNotes: () -> Void
    var isTranslated = true
    @ViewBuilder var more: More
    @AppStorage(NoteWork.setting) private var isWanted = true

    var body: some View {
        Menu("訳と解説", systemImage: "ellipsis.circle") {
            Button("このページを訳し直す", action: translateAgain).disabled(!isTranslated)
            Button("英語の解説を作り直す", action: explainAgain).disabled(!isWanted || !isTranslated)
            Divider()
            Toggle("英語の解説を出す", isOn: $isWanted)
            Divider()
            more
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("訳し直す、英語の解説、翻訳するかどうか")
        .onChange(of: isWanted) { showNotes() }
    }
}

/// In sight below the translation, however far it is scrolled.
struct NoteStatus: View {
    let work: NoteWork
    let retry: () -> Void

    var body: some View {
        switch work {
        case .none: EmptyView()
        case .writing:
            HStack {
                ProgressView().controlSize(.mini)
                Text("英語の解説を作っています…").foregroundStyle(.secondary)
                Spacer()
            }
            .font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
        case .failed(let why):
            HStack(alignment: .firstTextBaseline) {
                Text("英語の解説を作れませんでした。\(why)").foregroundStyle(.red).textSelection(.enabled)
                Spacer()
                Button("もう一度試す", action: retry)
            }
            .font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

extension Note {
    /// The expression and its meaning on a line, the explanation below.
    func written(isLast: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        (style.lineHeightMultiple, style.paragraphSpacing, style.firstLineHeadIndent, style.headIndent) = (1.25, isLast ? 16 : 6, 16, 16)
        func piece(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]) }
        let whole = NSMutableAttributedString(attributedString: piece(expression, .boldSystemFont(ofSize: 12), .labelColor))
        whole.append(piece(" … \(meaning)", .systemFont(ofSize: 12), .secondaryLabelColor))
        // Within the paragraph, so that no gap comes between them.
        if !explanation.isEmpty { whole.append(piece("\u{2028}\(explanation)", .systemFont(ofSize: 12), .secondaryLabelColor)) }
        whole.append(piece("\n", .systemFont(ofSize: 12), .labelColor))
        return whole
    }
}
