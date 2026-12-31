import Observation
import PageText
import SwiftUI

/// Questions about the page, answered by the AI on this Mac.
@MainActor @Observable
final class Conversation {
    struct Turn: Identifiable, Equatable {
        enum State: Equatable { case writing, done, stopped, failed(String) }
        let id = UUID()
        let question: String
        let page: Int
        let selection: String?
        var answer = ""
        var state = State.writing
    }

    private(set) var turns: [Turn] = []
    var isWriting: Bool { turns.last?.state == .writing }
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// Questions and answers sent along, so that one can ask further. Few, for each has a page of text.
    @ObservationIgnored private var history: [LocalAI.Message] = []

    /// `text` is all of the page; `around` the selected words in 【】 among those before and after.
    func ask(_ question: String, page: Int, text: String, selection: String?, around: String?, done: @escaping () -> Void) {
        guard !isWriting else { return }
        var turn = Turn(question: question, page: page, selection: selection)
        turns.append(turn)
        // The page goes along with a few selected words too: what they refer to is around them.
        var request = "The text of page \(page):\n\"\"\"\n\(text.prefix(9000))\n\"\"\"\n\n"
        if let selection { request += "On that page the reader selected \(around == nil ? "this" : "the part between 【 and 】"):\n\"\"\"\n\(around ?? selection)\n\"\"\"\nThe question is about the selected part. Answer briefly and to the point.\n\n" }
        request += "Question: \(question)"
        let messages = history.suffix(4) + [.init(role: "user", content: request)]
        task = Task {
            do {
                let model = try await LocalAI.shared.model()
                try await LocalAI.shared.converse(Array(messages), model: model) { [self] piece in
                    guard !Task.isCancelled else { return }
                    turn.answer += piece
                    update(turn)
                }
                turn.state = .done
                history += [messages.last!, .init(role: "assistant", content: turn.answer)]
            } catch { turn.state = Task.isCancelled || error is CancellationError ? .stopped : .failed(error.localizedDescription) }
            update(turn)
            done()
        }
    }

    private func update(_ turn: Turn) { if let index = turns.firstIndex(where: { $0.id == turn.id }) { turns[index] = turn } }

    func stop() { task?.cancel() }

    func clear() {
        stop()
        (turns, history) = ([], [])
    }
}

/// Below the translation: a line to ask in, and the answers above it once there are any.
struct ConversationView: View {
    let reader: Reader
    @State private var question = ""
    @State private var height: CGFloat = 0
    private var talk: Conversation { reader.conversation }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !talk.turns.isEmpty {
                HStack {
                    Text("AI の答え").font(.headline)
                    Text("この Mac の中で答えています").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("閉じる", systemImage: "xmark") { talk.clear() }.labelStyle(.iconOnly).buttonStyle(.borderless).help("やり取りを消して閉じる")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ForEach(talk.turns) { TurnView(turn: $0) } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .frame(height: min(height, 320))
            }
            if let selection = reader.selectedText { Text("選んだ文字について: 「\(selection)」").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            HStack(alignment: .bottom) {
                TextField("このページについて AI に聞く", text: $question, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder).onSubmit(send)
                if talk.isWriting {
                    Button("止める", systemImage: "stop.fill") { talk.stop() }.labelStyle(.iconOnly).help("止める")
                } else {
                    Button("聞く", systemImage: "arrow.up") { send() }.labelStyle(.iconOnly).help("聞く (Return)").disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .overlay(alignment: .top) { Divider() }
    }

    private func send() {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty, !talk.isWriting else { return }
        question = ""
        reader.ask(asked)
    }
}

private struct TurnView: View {
    let turn: Conversation.Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(turn.question).bold()
            Text("\(turn.page) ページ" + (turn.selection.map { "「\($0)」" } ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if !turn.answer.isEmpty { Text((try? AttributedString(markdown: turn.answer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(turn.answer)).lineSpacing(4) }
            switch turn.state {
            case .writing: ProgressView().controlSize(.small)
            case .done: EmptyView()
            case .stopped: Text("ここで止めました。").font(.caption).foregroundStyle(.secondary)
            case .failed(let why): Text(why).foregroundStyle(.red)
            }
        }
        .textSelection(.enabled)
    }
}
