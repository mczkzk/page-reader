import Foundation
import NaturalLanguage

/// Picks the words of a text that would stop a learner who knows about the 3000 most common ones.
/// A list decides and not the AI: one that runs on this Mac mostly picked plain nouns ("log size",
/// "Email") and left out the hard words beside them, but explains well what it is asked about.
public enum HardWords {
    /// From the most common (0) on. Empty if the file is missing, and then nothing is picked.
    private static let ranks: [String: Int] = {
        guard let file = Bundle.main.url(forResource: "words", withExtension: "txt") ?? Bundle.module.url(forResource: "words", withExtension: "txt"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return [:] }
        var ranks: [String: Int] = [:]
        for (rank, line) in text.split(separator: "\n").filter({ !$0.hasPrefix("#") }).enumerated() {
            // A form can belong to two words; the more common one is enough to know it.
            for word in line.split(separator: " ") where ranks[String(word)] == nil { ranks[String(word)] = rank }
        }
        return ranks
    }()

    /// So many of the most common words the reader is taken to know.
    private static let known = 3000

    struct Word {
        let text: Substring
        let lemma: String
        let kind: NLTag?
        let isName: Bool
    }

    static func words(of text: String) -> [Word] {
        let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass, .nameType])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        var words: [Word] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace]) { kind, range in
            let word = text[range], lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased()
            let name = tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType).0
            words.append(Word(text: word, lemma: lemma.flatMap { $0.isEmpty ? nil : $0 } ?? word.lowercased(), kind: kind, isName: name == .personalName || name == .placeName || name == .organizationName))
            return true
        }
        return words
    }

    /// How often each uncommon word is in a book. Those met again and again are its subject.
    public static func counts(in texts: [String]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for text in texts { for word in words(of: text) where rank(word) ?? .max >= known { counts[word.lemma, default: 0] += 1 } }
        return counts
    }

    private static func rank(_ word: Word) -> Int? {
        [ranks[word.lemma], ranks[word.text.lowercased()]].compactMap(\.self).min()
    }

    /// Made of nothing but the most ordinary words: "email", "important information".
    static func isEveryday(_ term: String) -> Bool {
        let words = words(of: term).filter { $0.text.contains(where: \.isLetter) }
        return !words.isEmpty && words.allSatisfy { rank($0) ?? .max < 1250 }
    }

    /// Clear to who knows the word in it: "tightly", "unrealistic", "reconsider".
    private static func isMadeOfKnown(_ word: Word) -> Bool {
        func isKnown(_ word: some StringProtocol) -> Bool { ranks[String(word), default: .max] < known }
        for word in Set([word.lemma, word.text.lowercased()]) {
            var stems = [word]
            for start in ["un", "re", "in", "over"] where word.hasPrefix(start) && word.count > start.count + 3 { stems.append(String(word.dropFirst(start.count))) }
            for stem in stems {
                if stem != word, isKnown(stem) { return true }
                if stem.hasSuffix("ly"), [String(stem.dropLast(2)), stem.dropLast(3) + "y", stem.dropLast(1) + "e", stem.dropLast(4) + "ic"].contains(where: { isKnown($0) }) { return true }
                if stem.hasSuffix("able"), isKnown(stem.dropLast(4)) || isKnown(stem.dropLast(4) + "e") { return true }
            }
        }
        return false
    }

    /// An expression as it is in the text, and the sentence that it is in.
    public struct Pick: Equatable, Sendable {
        public let expression, sentence: String
    }

    // "to" is left out: it is mostly the one of "want to go".
    private static let particles: Set = ["up", "out", "off", "down", "over", "away", "back", "along", "through", "around", "apart", "aside", "ahead", "forward", "behind", "on", "in", "by"]

    /// At most `most` expressions, in the order of the text, without the words of `terms`, which are
    /// explained already.
    public static func pick(from sentences: [String], most: Int, counts: [String: Int] = [:], besides terms: [Note] = []) -> [Pick] {
        guard !ranks.isEmpty else { return [] }
        var found: [(pick: Pick, worth: Int)] = [], seen = Set(terms.flatMap { words(of: $0.expression).map(\.lemma) })
        for sentence in sentences {
            let words = words(of: sentence)
            for (i, word) in words.enumerated() {
                // Verbs with a small word that changes their meaning: "rule out", "come up with".
                if word.kind == .particle, i > 0, words[i - 1].kind == .verb, particles.contains(word.text.lowercased()) {
                    let goesOn = i + 1 < words.count && ["with", "for", "to", "of", "on"].contains(words[i + 1].text.lowercased())
                    // The verb alone may have been taken for a hard one already.
                    let expression = String(sentence[words[i - 1].text.startIndex..<words[goesOn ? i + 1 : i].text.endIndex])
                    found.removeAll { $0.pick == Pick(expression: String(words[i - 1].text), sentence: sentence) }
                    if seen.insert(words[i - 1].lemma + " " + word.lemma).inserted { found.append((Pick(expression: expression, sentence: sentence), 4)) }
                    continue
                }
                // Names, abbreviations and pieces of code are not words to learn.
                guard !word.isName, word.text.count > 3, word.text.dropFirst().allSatisfy(\.isLowercase), counts[word.lemma, default: 0] < 12 else { continue }
                let rank = rank(word), isNoun = word.kind == .noun
                guard isNoun || [.verb, .adjective, .adverb, .conjunction, .preposition].contains(word.kind) else { continue }
                // A noun that is not even in the list is a term of the subject ("timestamp").
                guard rank.map({ $0 >= known }) ?? !isNoun, !isMadeOfKnown(word), seen.insert(word.lemma).inserted else { continue }
                found.append((Pick(expression: String(word.text), sentence: sentence), (isNoun ? 1 : 2) + (rank ?? .max >= 5000 ? 1 : 0)))
            }
        }
        // Verbs, adjectives and adverbs before nouns, because they are met again in any book, and rare
        // words before those the reader may know.
        let kept = found.enumerated().sorted { ($1.element.worth, $0.offset) < ($0.element.worth, $1.offset) }.prefix(most)
        return kept.sorted { $0.offset < $1.offset }.map(\.element.pick)
    }
}
