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

    /// The first one that runs on this Mac.
    public func model() async throws -> String {
        struct Models: Decodable { let models: [Listed]? }
        let found = try JSONDecoder().decode(Models.self, from: try await ask("tags", nil))
        guard let model = found.models?.first(where: { !$0.runsElsewhere })?.name else { throw Problem.noModel }
        return model
    }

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

    private func request(_ path: String, _ body: [String: Any]?) throws -> URLRequest {
        var request = URLRequest(url: address.appending(path: path))
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func ask(_ path: String, _ body: [String: Any]?) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request(path, body))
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

    // MARK: Notes

    /// Explains expressions in Japanese, each as it is meant in its sentence. `found` gets each as
    /// soon as it is written, because all of them take long.
    public func explain(_ picks: [HardWords.Pick], model: String, found: @MainActor (Note) -> Void) async throws {
        guard !picks.isEmpty else { return }
        let list = picks.enumerated().map { "\($0 + 1). \"\($1.expression)\" in: \(mendedWords($1.sentence))" }.joined(separator: "\n")
        let content = """
            A Japanese learner of English reads a book and does not know these \(picks.count) expressions:

            \(list)

            Explain each for this learner, in the same order.
            - "meaning": its Japanese meaning in that sentence, 1 to 3 words as in a dictionary, no sentence.
            - "easier": an easier English word or phrase that could stand in its place. English, never Japanese.

            For example, for "reluctant" in "She was reluctant to leave.":
            {"expression": "reluctant", "meaning": "気が進まない", "easier": "unwilling"}

            Return JSON {"notes": [...]} with exactly \(picks.count) entries.
            """
        let fields: [String: [String: String]] = ["expression": ["type": "string"], "meaning": ["type": "string"], "easier": ["type": "string", "pattern": "^[a-z][a-z ' -]{1,30}$"]]
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": "You are a Japanese teacher of English. You write short, correct, natural Japanese."],
                ["role": "user", "content": content],
            ],
            "format": [
                "type": "object", "required": ["notes"],
                "properties": ["notes": ["type": "array", "minItems": picks.count, "maxItems": picks.count, "items": [
                    "type": "object", "required": ["expression", "meaning", "easier"], "properties": fields,
                ] as [String: Any]] as [String: Any]],
            ] as [String: Any],
            // Ollama reads only the first 4096 tokens by default, which could silently cut the list.
            "options": ["num_ctx": 8192, "temperature": 0.2],
        ]
        if await canThink(model) { body["think"] = false }

        struct Piece: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message?
            let error: String?
        }
        var given = 0, answer = NoteStream()
        do {
            let (bytes, response) = try await session.bytes(for: request("chat", body))
            let isRight = (response as? HTTPURLResponse)?.statusCode == 200
            // One JSON object per line, each with the next piece of the answer.
            for try await line in bytes.lines {
                guard isRight else { throw Problem.refused(String(line.prefix(200))) }
                let piece = try JSONDecoder().decode(Piece.self, from: Data(line.utf8))
                if let error = piece.error { throw Problem.refused(error) }
                for note in answer.add(piece.message?.content ?? "") {
                    guard given < picks.count else { break }
                    // As it is in the text, whatever the AI made of it.
                    await found(Note(expression: picks[given].expression, meaning: note.meaning, explanation: note.explanation))
                    given += 1
                }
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
    /// No sentence of explanation is asked for: a small AI only says the meaning again in it.
    private struct Answer: Decodable {
        let expression, meaning, easier: String

        var note: Note {
            guard easier.contains(where: { $0.isASCII && $0.isLetter }), easier.lowercased() != expression.lowercased() else { return Note(expression: expression, meaning: meaning, explanation: "") }
            return Note(expression: expression, meaning: meaning, explanation: "≒ \(easier)")
        }
    }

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
                if depth == 1, let answer = try? JSONDecoder().decode(Answer.self, from: Data(object)) { notes.append(answer.note) }
                if depth == 0 { isWhole = true }
            default: break
            }
        }
        return notes
    }
}
