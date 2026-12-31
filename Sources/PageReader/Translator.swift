import Foundation
import PageText
import Translation

/// The Mac's own translation. Nothing leaves the Mac, and the languages are never downloaded from here.
actor Translator {
    enum Problem: LocalizedError {
        case notInstalled
        var errorDescription: String? {
            "英語と日本語の翻訳データが Mac にありません。システム設定の「一般」→「言語と地域」→「翻訳言語」でダウンロードしてください。"
        }
    }

    private let session: TranslationSession
    private let availability: LanguageAvailability

    init() {
        let english = Locale.Language(identifier: "en"), japanese = Locale.Language(identifier: "ja")
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .highFidelity)
            session = TranslationSession(installedSource: english, target: japanese, preferredStrategy: .highFidelity)
        } else {
            availability = LanguageAvailability()
            session = TranslationSession(installedSource: english, target: japanese)
        }
    }

    func translate(_ sentence: String) async throws -> String {
        guard await availability.status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "ja")) == .installed else { throw Problem.notInstalled }
        let first = try await ask(withJapaneseNumbers(sentence))
        if numbersAgree(sentence, first) { return first }
        // As it was written: it is seldom the same sentences that go wrong both ways.
        let second = try await ask(sentence)
        return numbersAgree(sentence, second) ? second : first
    }

    private func ask(_ sentence: String) async throws -> String {
        do {
            return try await session.translate(sentence).targetText
        } catch TranslationError.nothingToTranslate {
            // Only signs or digits.
            return sentence
        }
    }
}
