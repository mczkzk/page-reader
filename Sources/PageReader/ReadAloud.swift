import AVFoundation
import Observation
import PageText
import PDFKit
import SwiftUI

/// Reads the book aloud with the voices that come with the Mac, sentence by sentence, so that the
/// one being read can be marked. Nothing leaves the Mac. After a page it goes on with the next.
@MainActor @Observable
final class ReadAloud: NSObject {
    enum State { case off, speaking, paused }
    private(set) var state = State.off
    /// The sentence being read and where it is on its page.
    private(set) var spoken: (sentence: Sentence, boxes: [CGRect])?

    static let rates = [0.7, 0.85, 1, 1.2, 1.5]
    private static let rateSetting = "readAloudRate", volumeSetting = "readAloudVolume"
    var rate = UserDefaults.standard.object(forKey: rateSetting) as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(rate, forKey: Self.rateSetting)
            // Heard at once, not from the next sentence on.
            if state == .speaking { speak() }
        }
    }
    var volume = UserDefaults.standard.object(forKey: volumeSetting) as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(volume, forKey: Self.volumeSetting)
            // A sentence keeps the loudness it began with. Once the slider is still, it begins again.
            settling?.cancel()
            guard state == .speaking else { return }
            settling = Task {
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled, state == .speaking { speak() }
            }
        }
    }

    @ObservationIgnored private weak var view: PDFView?
    /// Turns to a sentence that is out of sight.
    @ObservationIgnored private var follow: (Sentence, [CGRect]) -> Void = { _, _ in }
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    /// What is being said. Anything else that ends was stopped or skipped.
    @ObservationIgnored private var saying: AVSpeechUtterance?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var document: PDFDocument?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var sentences: [Sentence] = []
    @ObservationIgnored private var index = 0
    /// Words the reader selected, read alone.
    @ObservationIgnored private var selection: String?

    override init() {
        super.init()
        voice.delegate = self
    }

    /// From the first sentence in sight, or only the selected words if there are any.
    func start(in view: PointedPDFView, page: Int, follow: @escaping (Sentence, [CGRect]) -> Void) {
        guard let document = view.document else { return }
        (self.view, self.document, self.follow, self.page) = (view, document, follow, page)
        selection = view.currentSelection?.string.map(joined).flatMap { $0.isEmpty ? nil : $0 }
        guard selection == nil else { return speak() }
        sentences = read(page)
        // A sentence counts when its first line is as far in sight as `reveal` wants it.
        let top = view.isFlipped ? view.bounds.minY + 60 : view.bounds.maxY - 60
        index = sentences.firstIndex { sentence in
            guard let place = document.page(at: page - 1), let first = boxes(of: sentence.range, on: place).first else { return false }
            let y = view.convert(CGPoint(x: first.midX, y: first.midY), from: place).y
            return view.isFlipped ? y > top : y < top
        } ?? sentences.count
        speak()
    }

    private func read(_ page: Int) -> [Sentence] { document?.page(at: page - 1).map { segments(of: $0).flatMap(\.sentences) } ?? [] }

    private func speak() {
        if let selection { return say(selection) }
        // Pages without words are passed over.
        while index >= sentences.count {
            guard let document, page < document.pageCount else { return stop() }
            page += 1
            (sentences, index) = (read(page), 0)
        }
        let sentence = sentences[index], place = document?.page(at: page - 1).map { boxes(of: sentence.range, on: $0) } ?? []
        spoken = (sentence, place)
        follow(sentence, place)
        say(sentence.text)
    }

    private func say(_ text: String) {
        let next = AVSpeechUtterance(string: text)
        // The voice follows the sentence and not the book: books mix languages.
        next.voice = Self.voice(isJapanese(text) ? "ja-JP" : "en-US")
        // Not in proportion: twice the number is far more than twice as fast.
        next.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate <= 1 ? rate : 1 + (rate - 1) * 0.3)
        next.volume = Float(volume)
        saying = nil
        voice.stopSpeaking(at: .immediate)
        saying = next
        state = .speaking
        voice.speak(next)
    }

    /// The best one that is on this Mac.
    private static func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        let better = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue }
        return better ?? AVSpeechSynthesisVoice(language: language)
    }

    fileprivate func ended(_ utterance: AVSpeechUtterance) {
        guard saying === utterance else { return }
        if selection != nil { return stop() }
        index += 1
        speak()
    }

    /// Goes on from the beginning of the sentence: one heard whole is easier to follow.
    func pauseOrGoOn() {
        switch state {
        case .off: break
        case .paused: speak()
        case .speaking:
            saying = nil
            voice.stopSpeaking(at: .immediate)
            state = .paused
        }
    }

    func skip(_ step: Int) {
        guard state != .off, selection == nil else { return }
        index = max(index + step, 0)
        speak()
    }

    func go(to sentence: Sentence) {
        guard state != .off else { return }
        selection = nil
        page = sentence.page
        sentences = read(page)
        index = sentences.firstIndex { $0.range == sentence.range } ?? 0
        speak()
    }

    func stop() {
        saying = nil
        settling?.cancel()
        voice.stopSpeaking(at: .immediate)
        (state, spoken, selection, document) = (.off, nil, nil, nil)
    }
}

extension ReadAloud: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Kept alive until then, so that no later one can be taken for it.
        nonisolated(unsafe) let ended = utterance
        DispatchQueue.main.async { self.ended(ended) }
    }
}

/// Over the top of the pages while reading.
struct ReadAloudControls: View {
    @Bindable var aloud: ReadAloud

    var body: some View {
        HStack(spacing: 14) {
            Button("前の文", systemImage: "backward.fill") { aloud.skip(-1) }.help("前の文")
            Button(aloud.state == .paused ? "続ける" : "一時停止", systemImage: aloud.state == .paused ? "play.fill" : "pause.fill") { aloud.pauseOrGoOn() }
                .help(aloud.state == .paused ? "続ける (スペース)" : "一時停止 (スペース)").frame(width: 16)
            Button("次の文", systemImage: "forward.fill") { aloud.skip(1) }.help("次の文")
            Menu("\(aloud.rate.formatted()) 倍") {
                Picker("速さ", selection: $aloud.rate) { ForEach(ReadAloud.rates, id: \.self) { Text("\($0.formatted()) 倍") } }.pickerStyle(.inline)
            }
            .menuStyle(.borderlessButton).fixedSize().help("読む速さ").labelStyle(.titleOnly)
            HStack(spacing: 4) {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
                Slider(value: $aloud.volume, in: 0.1...1).frame(width: 70).controlSize(.mini).help("声の大きさ")
            }
            Button("読み上げを終える", systemImage: "xmark") { aloud.stop() }.help("読み上げを終える")
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: .capsule).shadow(radius: 2)
    }
}
