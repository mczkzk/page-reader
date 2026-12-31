import Foundation
import Testing
@testable import PageText

@Test func notesAreGivenAsSoonAsTheyAreWritten() {
    let answer = #"{"notes": [{"expression":"watch out","meaning":"気をつける","explanation":"\"{\" and } are text"}, {"expression":"give up","meaning":"あきらめる","explanation":"句動詞"}]}"#
    var stream = NoteStream(), given: [(Int, Note)] = []
    for (i, character) in answer.enumerated() { given += stream.add(String(character)).map { (i, $0) } }
    #expect(given.map(\.1.expression) == ["watch out", "give up"])
    #expect(given[0].1.explanation == "\"{\" and } are text")
    #expect(given[0].0 < answer.distance(from: answer.startIndex, to: answer.range(of: "give up")!.lowerBound), "before the rest is there")
    #expect(stream.isWhole)
    var nothing = NoteStream()
    #expect(nothing.add(#"{"notes": []}"#).isEmpty && nothing.isWhole)
    var broken = NoteStream()
    #expect(broken.add(#"{"notes": [{"expression":"give"#).isEmpty && !broken.isWhole)
}

@Test func modelsThatRunElsewhereAreNotUsed() {
    #expect(LocalAI.Listed(name: "big:cloud").runsElsewhere)
    #expect(LocalAI.Listed(name: "big:120b-cloud").runsElsewhere)
    #expect(LocalAI.Listed(name: "small", remote_host: "https://example.com").runsElsewhere)
    #expect(!LocalAI.Listed(name: "small:8b", remote_host: "").runsElsewhere)
    #expect(LocalAI.pick("b", from: ["a", "b"]) == "b")
    #expect(LocalAI.pick("gone", from: ["a", "b"]) == "a")
    #expect(LocalAI.pick("a", from: []) == nil)
}

@Test func withoutOllamaItIsSaid() async {
    // Nothing listens there.
    await #expect(throws: LocalAI.Problem.notRunning) { try await LocalAI(port: 9).model() }
}

@Test func notesAreKept() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let library = try Library(path: folder.appending(path: "l.db").path, copying: nil)
    let book = try library.add(path: "/a.pdf"), note = Note(expression: "give up", meaning: "あきらめる", explanation: "句動詞")
    #expect(try library.notes(of: book, page: 3) == nil)
    try library.save([note], of: book, page: 3, model: "m")
    try library.save([], of: book, page: 4, model: "m")
    #expect(try library.notes(of: book, page: 3) == [note] && library.notes(of: book, page: 4) == [])
    let memory = try KindleMemory(path: folder.appending(path: "k.db").path, copying: nil)
    try memory.keep([note], on: "They give up, at last.", model: "m")
    #expect(try memory.notes(on: "They give up at last") == [note] && memory.notes(on: "Something else") == nil)
}

@Test func hardWordsArePickedAndPlainOnesLeft() {
    let sentences = ["The capricious wind seldom boils down to one cause.", "She drove the driven cattle unhappily and quickly past London.", "They ruled out the timestamp of the log."]
    let picks = HardWords.pick(from: sentences, most: 8)
    let words = picks.map(\.expression)
    #expect(words.contains("capricious") && words.contains("seldom") && words.contains("ruled out"), "\(words)")
    #expect(Set(words).isDisjoint(with: ["wind", "driven", "drove", "quickly", "unhappily", "London", "timestamp", "log", "cause"]), "\(words)")
    #expect(picks.allSatisfy { $0.sentence.contains($0.expression) })
    // A word met again and again in the book is its subject.
    #expect(!HardWords.pick(from: sentences, most: 8, counts: ["capricious": 40]).map(\.expression).contains("capricious"))
    #expect(HardWords.pick(from: sentences, most: 1).count == 1)
    #expect(HardWords.pick(from: ["A cat is here."], most: 8).isEmpty)
}

@Test func everydayWordsAreNoTerms() {
    #expect(HardWords.isEveryday("email") && HardWords.isEveryday("important information"))
    #expect(!HardWords.isEveryday("load balancer") && !HardWords.isEveryday("WebSocket") && !HardWords.isEveryday("cache"))
    let term = Note(expression: "capricious", meaning: "", explanation: "")
    #expect(HardWords.pick(from: ["A capricious wind."], most: 3, besides: [term]).isEmpty)
}
