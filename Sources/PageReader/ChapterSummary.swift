import Observation
import PageText
import PDFKit
import SwiftUI

/// The summary of the chapter being read. It is written when the AI has nothing to do for the page
/// on the screen, and goes on where it was when that comes in between.
@MainActor @Observable
final class ChapterSummary {
    enum Work: Equatable {
        case none, waiting, writing(step: Int, of: Int), tooShort, tooLong, failed(String)
    }

    private(set) var pages: ChapterPages?
    private(set) var text: String?
    private(set) var work = Work.none

    /// What a summary is of and where it is kept.
    struct Source {
        let book: Int
        let document: PDFDocument
        let library: Library
    }
    @ObservationIgnored private var source: Source?
    /// A book's summaries that were begun.
    @ObservationIgnored private var begun: [ChapterPages: SummaryWork] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The page on the screen needs the AI.
    @ObservationIgnored private var isHeld = false

    func open(_ source: Source?) {
        task?.cancel()
        self.source = source
        (pages, text, work, begun, isHeld) = (nil, nil, .none, [:], false)
    }

    func show(_ pages: ChapterPages?) {
        guard pages != self.pages else { return }
        task?.cancel()
        self.pages = pages
        (text, work) = (nil, .none)
        guard let pages, let source else { return }
        text = (try? source.library.summary(of: source.book, pages)) ?? nil
        if text == nil { write() }
    }

    func hold() {
        isHeld = true
        task?.cancel()
        if case .writing = work { work = .waiting }
    }

    func goOn() {
        isHeld = false
        if work == .waiting { write() }
    }

    /// Asked for by the reader: again, after a failure, or though it is very long.
    func writeNow() {
        if let pages, text != nil { begun[pages] = nil }
        write(isAsked: true)
    }

    private func write(isAsked: Bool = false) {
        task?.cancel()
        guard let pages, let source else { return }
        work = .waiting
        if isHeld { return }
        task = Task {
            // Chapters only passed by are left alone.
            if !isAsked { try? await Task.sleep(for: .seconds(1.5)) }
            if Task.isCancelled { return }
            guard var summary = begun[pages] ?? SummaryWork(title: pages.title, pages: (pages.first...pages.last).map { source.document.page(at: $0 - 1)?.string ?? "" }) else { return work = .tooShort }
            // Would keep the AI busy for many minutes.
            if !isAsked, begun[pages] == nil, summary.pieces.count > 15 { return work = .tooLong }
            begun[pages] = summary
            do {
                let model = try await LocalAI.shared.model()
                while true {
                    if Task.isCancelled { return }
                    work = .writing(step: summary.points.count + 1, of: summary.steps)
                    let whole = try await summary.next(.shared, model: model)
                    if Task.isCancelled { return }
                    begun[pages] = summary
                    if let whole {
                        begun[pages] = nil
                        try source.library.save(whole, of: source.book, pages, model: model)
                        (text, work) = (whole, .none)
                        return
                    }
                }
            } catch { if !Task.isCancelled { work = .failed(error.localizedDescription) } }
        }
    }
}

/// At the top of the table of contents: for a look ahead before reading, or to go over a chapter again.
struct ChapterSummaryView: View {
    let summary: ChapterSummary
    @AppStorage("showsSummary") private var isOpen = true
    @State private var height: CGFloat = 0

    var body: some View {
        if let pages = summary.pages {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Button { isOpen.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
                            Text("この章の要約").font(.callout.bold())
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    if isOpen, summary.text != nil, summary.work == .none {
                        Button("要約を作り直す", systemImage: "arrow.clockwise") { summary.writeNow() }.labelStyle(.iconOnly).foregroundStyle(.secondary).help("要約を作り直す")
                    }
                }
                .buttonStyle(.plain)
                if isOpen {
                    Text(pages.title).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(pages.title)
                    if let text = summary.text {
                        // As tall as it needs to be, up to where the contents below would get too little room.
                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, line in row(String(line).trimmingCharacters(in: .whitespaces)) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                        }
                        .frame(height: min(height, 300))
                    }
                    status
                }
            }
            .padding(10).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8)).padding(.horizontal, 10).padding(.bottom, 4)
        }
    }

    @ViewBuilder private func row(_ line: String) -> some View {
        if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("•").foregroundStyle(.secondary)
                Text(line.dropFirst(2))
            }
            .font(.callout)
        } else if !line.isEmpty {
            Text(line).font(.callout)
        }
    }

    @ViewBuilder private var status: some View {
        Group {
            switch summary.work {
            case .none: EmptyView()
            case .waiting: Text("このあと作ります…")
            case .writing(let step, let all):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("作っています… \(step) / \(all)").monospacedDigit()
                }
            case .tooShort: Text("要約するほどの文章がありません。")
            case .tooLong:
                Text("とても長い章なので、自動では作りません。")
                Button("要約を作る") { summary.writeNow() }
            case .failed(let why):
                Text("要約を作れませんでした。\(why)").foregroundStyle(.red).textSelection(.enabled)
                Button("もう一度試す") { summary.writeNow() }
            }
        }
        .font(.caption).foregroundStyle(.secondary).controlSize(.small)
    }
}
