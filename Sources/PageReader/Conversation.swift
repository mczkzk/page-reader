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

/// A column of its own: the answers, and below them the line to ask in.
struct ConversationView: View {
    let reader: Reader
    @State private var question = ""
    @FocusState private var isAsking: Bool
    /// The models on this Mac, `nil` until they are known.
    @State private var found: Result<[String], Error>?
    @State private var tries = 0
    @AppStorage(LocalAI.setting) private var chosen = ""

    private var problem: String? {
        switch found {
        case .failure(let error): error.localizedDescription
        case .success(let models) where models.isEmpty: LocalAI.Problem.noModel.localizedDescription
        default: nil
        }
    }
    /// What a reader most often wants to know about a few words, one press each.
    private static let quick = ["何を指してる？", "どういう意味？", "なぜそう言える？"]
    private var talk: Conversation { reader.conversation }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ColumnHeader(title: "AI", symbol: "bubble.left", shortcut: "⌘J") { reader.showAsking(false) } actions: {}
            HStack(spacing: 8) {
                Text("この Mac の AI").fixedSize()
                if case .success(let models) = found, !models.isEmpty {
                    // Also the one that writes the notes and the summaries.
                    Picker("AI モデル", selection: Binding(get: { models.contains(chosen) ? chosen : models[0] }, set: { chosen = $0 })) { ForEach(models, id: \.self) { Text($0) } }
                        .labelsHidden().help("答える AI のモデル。英語の解説と章の要約にも使います")
                }
                Spacer(minLength: 0)
                Button("やり取りを消す", systemImage: "trash") { talk.clear() }.buttonStyle(PageBarButton()).help("やり取りを消す").disabled(talk.turns.isEmpty)
            }
            .font(.callout).padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
            .task(id: tries) {
                do { found = .success(try await LocalAI.shared.models()) } catch { if !Task.isCancelled { found = .failure(error) } }
            }
            if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem).foregroundStyle(.red)
                    Text("ollama.com から入れて起動し、ターミナルでモデルを入れてください。例:")
                    Text("ollama pull qwen3:8b").font(.callout.monospaced()).padding(.horizontal, 8).padding(.vertical, 4).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 5))
                    Button("もう一度つなぐ", systemImage: "arrow.clockwise") { tries += 1 }
                }
                .font(.callout).textSelection(.enabled).padding(14)
            }
            if talk.turns.isEmpty {
                Text(problem == nil ? "下の欄で、選んだ文字 (なければ今のページ) について聞けます。すべてこの Mac の中で動き、外には何も送りません。章の要約は、左の「目次」にあります。" : "")
                    .font(.callout).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ForEach(talk.turns) { TurnView(turn: $0) } }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges).frame(maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 8) {
            if let selection = reader.selectedText { Text("選んだ文字について: 「\(selection)」").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if reader.selectedText != nil {
                HStack(spacing: 6) { ForEach(Self.quick, id: \.self) { asked in Button(asked) { reader.ask(asked) } } }.controlSize(.small).disabled(talk.isWriting)
            }
            HStack(alignment: .bottom) {
                TextField("このページについて AI に聞く", text: $question, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder).focused($isAsking).onSubmit(send)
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
        .onChange(of: reader.wantsQuestion, initial: true) {
            guard reader.wantsQuestion else { return }
            reader.wantsQuestion = false
            isAsking = true
        }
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
