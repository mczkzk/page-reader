import Foundation

/// An English expression a learner may not know, explained in Japanese.
public struct Note: Codable, Equatable, Sendable {
    public let expression, meaning, explanation: String
    public init(expression: String, meaning: String, explanation: String) { (self.expression, self.meaning, self.explanation) = (expression, meaning, explanation) }
}

/// Talks to Ollama, an app that runs AI models on this Mac. Only this local address is used:
/// nothing leaves the computer.
public actor LocalAI {
    public enum Problem: LocalizedError, Equatable {
        case notRunning, noModel
        case refused(String)
        public var errorDescription: String? {
            switch self {
            case .notRunning: "Ollama が動いていません。Ollama を起動してから、もう一度試してください。"
            case .noModel: "Ollama に、この Mac で動く AI モデルが入っていません。"
            case .refused(let why): "Ollama がエラーを返しました: \(why)"
            }
        }
    }

    public static let shared = LocalAI()
    private let address: URL
    private let session: URLSession
    /// Whether a model "thinks" before answering. The answer never changes, so it is asked once.
    private var thinks: [String: Bool] = [:]

    /// `OLLAMA` lets a check use another address on this Mac.
    public init(port: Int = ProcessInfo.processInfo.environment["OLLAMA"].flatMap(Int.init) ?? 11434) {
        address = URL(string: "http://127.0.0.1:\(port)/api/")!
        let settings = URLSessionConfiguration.ephemeral
        // Not even by way of a proxy set for the Mac.
        settings.connectionProxyDictionary = [:]
        // The first answer also waits for the model to be loaded.
        settings.timeoutIntervalForRequest = 180
        session = URLSession(configuration: settings)
    }

    // MARK: Models

    struct Listed: Decodable {
        let name: String
        var remote_host, remote_model: String?
        /// Ollama only passes these on to a server elsewhere, which would send the book's text off
        /// this Mac without the reader having asked for it. A signed-in Ollama lists them next to
        /// the installed ones.
        var runsElsewhere: Bool { remote_host?.isEmpty == false || remote_model?.isEmpty == false || name.hasSuffix("-cloud") || name.hasSuffix(":cloud") }
    }

    /// Those that run on this Mac.
    public func models() async throws -> [String] {
        struct Models: Decodable { let models: [Listed]? }
        let found = try JSONDecoder().decode(Models.self, from: try await ask("tags", nil))
        return found.models?.filter { !$0.runsElsewhere }.map(\.name) ?? []
    }

    /// Where the reader's choice is kept.
    public static let setting = "aiModel"

    /// The one the reader chose, or the first where that is not there (any more).
    public func model() async throws -> String {
        guard let model = Self.pick(UserDefaults.standard.string(forKey: Self.setting), from: try await models()) else { throw Problem.noModel }
        return model
    }

    static func pick(_ chosen: String?, from models: [String]) -> String? { models.first { $0 == chosen } ?? models.first }

    /// Answering right away cut the wait from about 20 seconds to under 1, with no visible loss.
    /// Models that do not think may not accept being told not to, so only the others are.
    private func canThink(_ model: String) async -> Bool {
        if let known = thinks[model] { return known }
        struct About: Decodable { let capabilities: [String]? }
        guard let data = try? await ask("show", ["model": model]), let about = try? JSONDecoder().decode(About.self, from: data) else { return false }
        let answer = about.capabilities?.contains("thinking") == true
        thinks[model] = answer
        return answer
    }

    private func request(_ path: String, _ body: [String: Any]?, format: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: address.appending(path: path))
        if let body {
            request.httpMethod = "POST"
            var data = try JSONSerialization.data(withJSONObject: body)
            // Put in as it is, to keep its order.
            if let format { data = Data(#"{"format": \#(format), "#.utf8) + data.dropFirst() }
            request.httpBody = data
        }
        return request
    }

    private func ask(_ path: String, _ body: [String: Any]?, format: String? = nil) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request(path, body, format: format))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.refused(String(decoding: data.prefix(200), as: UTF8.self)) }
            return data
        } catch let error as URLError { throw Self.readable(error) }
    }

    private static func readable(_ error: URLError) -> Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost: Problem.notRunning
        default: Problem.refused(error.localizedDescription)
        }
    }

    private struct Whole: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
    }

    /// The whole answer at once, in the form that `format` describes.
    func answer<Answer: Decodable>(_ content: String, _ format: String, model: String) async throws -> Answer {
        var body: [String: Any] = [
            "model": model, "stream": false,
            "messages": [
                ["role": "system", "content": "You summarize books for a Japanese reader. You write short, natural Japanese, and only what is in the text. Technical terms and names stay as they are written there."],
                ["role": "user", "content": content],
            ],
            "options": ["num_ctx": 8192, "temperature": 0.2, "num_predict": 1200],
        ]
        if await canThink(model) { body["think"] = false }
        let whole = try JSONDecoder().decode(Whole.self, from: try await ask("chat", body, format: format))
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(whole.message.content.utf8)) else { throw Problem.refused("答えが途中で終わりました") }
        return answer
    }

    // MARK: Questions

    public struct Message: Sendable {
        let role, content: String
        public init(role: String, content: String) { (self.role, self.content) = (role, content) }
    }

    /// Answers in Japanese, piece by piece as it is written.
    public func converse(_ messages: [Message], model: String, found: @MainActor (String) -> Void) async throws {
        let system = """
            You are a reading assistant inside a book reader. Always answer in Japanese, in plain words a non-specialist can follow. Keep technical terms in their original language and add a short Japanese explanation the first time they appear. Use only the text you are given and general knowledge; say so when the text does not contain the answer. Write plain text with short paragraphs or simple "- " lists. No tables.
            """
        var body: [String: Any] = [
            "model": model,
            "messages": ([Message(role: "system", content: system)] + messages).map { ["role": $0.role, "content": $0.content] },
            // Room for the page, the questions before, and the answer.
            "options": ["num_ctx": 16384, "temperature": 0.3, "num_predict": 1500],
        ]
        if await canThink(model) { body["think"] = false }
        do {
            let (bytes, response) = try await session.bytes(for: request("chat", body))
            let isRight = (response as? HTTPURLResponse)?.statusCode == 200
            for try await line in bytes.lines {
                guard isRight else { throw Problem.refused(String(line.prefix(200))) }
                let piece = try JSONDecoder().decode(Piece.self, from: Data(line.utf8))
                if let error = piece.error { throw Problem.refused(error) }
                if let content = piece.message?.content, !content.isEmpty { await found(content) }
            }
            try Task.checkCancellation()
            guard isRight else { throw Problem.refused("答えが途中で終わりました") }
        } catch let error as URLError { throw Self.readable(error) }
    }

    private struct Piece: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message?
        let error: String?
    }

    // MARK: Notes

    /// Explains in Japanese what a learner may not know in some paragraphs, each given as its
    /// sentences: the terms of the subject, picked by the AI, then hard English words, picked by
    /// `HardWords`. `found` gets each as soon as it is written, because all of them take long, with
    /// the paragraph that it is first in.
    public func explain(_ paragraphs: [[String]], terms: Int, words: Int, counts: [String: Int] = [:], model: String, found: @MainActor (Int, Note) -> Void) async throws {
        let texts = paragraphs.map { SearchText(mendedWords($0.joined(separator: " "))) }
        func place(of expression: String) -> Int? { texts.firstIndex { !$0.ranges(of: SearchText(expression)).isEmpty } }

        var given: [Note] = []
        try await write("""
            <text>
            \(paragraphs.map { mendedWords($0.joined(separator: " ")) }.joined(separator: "\n\n"))
            </text>

            Above is a part of a book. First tell its "kind": "technical" if it teaches a subject with terms of its own, such as computing, science or law, or "general" if it is a story or about daily life. A general text has no notes.

            Its Japanese reader is new to the subject. Pick the technical terms in it that this reader has to understand to follow it, at most \(terms), in the order of the text. Leave out names of people and companies, everyday words such as "email", "user" or "website", and phrases that are clear from their words. If there are none, return an empty list.

            - "expression": the term, copied exactly from the text, 1 to 4 words.
            - "meaning": what it is called in Japanese, only the name.
            - "explanation": 1 or 2 natural Japanese sentences: what it is, and what it is used for. Explain the term itself, without speaking of "this text".

            Return JSON {"kind": "...", "notes": [...]}.
            """, kinds: ["technical", "general"], count: 0...terms, model: model) { note in
            // The AI was told to copy, but now and then it makes one up, or gives one twice.
            guard let place = place(of: note.expression), !HardWords.isEveryday(note.expression), !given.contains(where: { $0.expression.lowercased() == note.expression.lowercased() }) else { return }
            given.append(note)
            found(place, note)
        }

        let picks = HardWords.pick(from: paragraphs.flatMap(\.self), most: words, counts: counts, besides: given)
        guard !picks.isEmpty else { return }
        var next = 0
        try await write("""
            A Japanese learner of English reads a book and does not know these \(picks.count) expressions:

            \(picks.enumerated().map { "\($0 + 1). \"\($1.expression)\" in: \(mendedWords($1.sentence))" }.joined(separator: "\n"))

            Explain each for this learner, in the same order.
            - "meaning": its Japanese meaning in that sentence, 1 to 3 words as in a dictionary, no sentence.
            - "explanation": 2 short, natural Japanese sentences. The first tells what the expression means in general, in other words than "meaning". The second tells what exactly it says in that sentence.

            For example, for "reluctant" in "The team was reluctant to change the old system.":
            {"expression": "reluctant", "meaning": "気が進まない", "explanation": "嫌だと断るほどではないが、できればやりたくない気持ちを言います。ここでは、チームが古いシステムを変えるのをためらっていたということです。"}

            Return JSON {"notes": [...]} with exactly \(picks.count) entries.
            """, count: picks.count...picks.count, model: model) { note in
            guard next < picks.count else { return }
            // As it is in the text, whatever the AI made of it.
            let expression = picks[next].expression
            found(place(of: expression) ?? 0, Note(expression: expression, meaning: note.meaning, explanation: note.explanation))
            next += 1
        }
    }

    private func write(_ content: String, kinds: [String] = [], count: ClosedRange<Int>, model: String, found: @MainActor (Note) -> Void) async throws {
        // The AI writes the fields in the order of this description, and thinks in that order: what an
        // expression means before the explanation. A Swift dictionary would shuffle them.
        let note = #"{"type": "object", "required": ["expression", "meaning", "explanation"], "properties": {"expression": {"type": "string"}, "meaning": {"type": "string"}, "explanation": {"type": "string"}}}"#
        let kind = kinds.isEmpty ? ("", "") : (#""kind", "#, #""kind": {"type": "string", "enum": ["\#(kinds.joined(separator: #"", ""#))"]}, "#)
        let format = #"{"type": "object", "required": [\#(kind.0)"notes"], "properties": {\#(kind.1)"notes": {"type": "array", "minItems": \#(count.lowerBound), "maxItems": \#(count.upperBound), "items": \#(note)}}}"#
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": "You are a Japanese teacher who explains books in English. You write short, correct, natural Japanese."],
                ["role": "user", "content": content],
            ],
            // Ollama reads only the first 4096 tokens by default, which could silently cut the text.
            // An answer that goes on and on is ended.
            "options": ["num_ctx": 8192, "temperature": 0.2, "num_predict": 1500],
        ]
        if await canThink(model) { body["think"] = false }

        var answer = NoteStream(), begun = ""
        do {
            let (bytes, response) = try await session.bytes(for: request("chat", body, format: format))
            let isRight = (response as? HTTPURLResponse)?.statusCode == 200
            // One JSON object per line, each with the next piece of the answer.
            for try await line in bytes.lines {
                guard isRight else { throw Problem.refused(String(line.prefix(200))) }
                let piece = try JSONDecoder().decode(Piece.self, from: Data(line.utf8))
                if let error = piece.error { throw Problem.refused(error) }
                let content = piece.message?.content ?? ""
                if !kinds.isEmpty, begun.count < 40 {
                    begun += content
                    if begun.contains("general") {
                        // Or Ollama would go on writing, and the next request wait for it.
                        bytes.task.cancel()
                        return
                    }
                }
                for note in answer.add(content) { await found(note) }
            }
            try Task.checkCancellation()
            // Cut off halfway, it must not be taken for all there is.
            guard isRight, answer.isWhole else { throw Problem.refused("答えが途中で終わりました") }
        } catch let error as URLError { throw Self.readable(error) }
    }
}

/// Words broken across lines ("transla- tion") are joined again.
private func mendedWords(_ text: String) -> String { text.replacingOccurrences(of: #"(\p{Ll})- (\p{Ll})"#, with: "$1$2", options: .regularExpression) }

/// Takes the answer `{"notes": [{...}, ...]}` in pieces and gives each note once it is complete.
struct NoteStream {
    private var object: [UInt8] = []
    private var depth = 0
    private var isInString = false, isEscaped = false
    private(set) var isWhole = false

    mutating func add(_ piece: String) -> [Note] {
        var notes: [Note] = []
        for byte in piece.utf8 {
            // Within the outermost braces, each pair of braces is a note.
            if depth >= 2 { object.append(byte) }
            if isInString {
                if isEscaped { isEscaped = false } else if byte == UInt8(ascii: "\\") { isEscaped = true } else if byte == UInt8(ascii: "\"") { isInString = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): isInString = true
            case UInt8(ascii: "{"):
                depth += 1
                if depth == 2 { object = [byte] }
            case UInt8(ascii: "}"):
                depth -= 1
                if depth == 1, let note = try? JSONDecoder().decode(Note.self, from: Data(object)) { notes.append(note) }
                if depth == 0 { isWhole = true }
            default: break
            }
        }
        return notes
    }
}
