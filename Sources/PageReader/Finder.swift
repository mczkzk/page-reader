import Foundation
import Observation
import PageText

/// The words looked for in the book, and where they are.
@MainActor @Observable
final class Finder {
    /// So common that no one would go through them all.
    static let most = 2000

    var query = "" { didSet { if query != oldValue { start() } } }
    private(set) var hits: [Hit] = []
    /// The one last gone to.
    private(set) var current: Int?
    private(set) var isSearching = false
    /// Raised to put the cursor in the search field.
    private(set) var focus = 0
    @ObservationIgnored private(set) var onPage: [Int: [Hit]] = [:]
    @ObservationIgnored private var search: BookSearch?
    @ObservationIgnored private var pageCount = 0
    @ObservationIgnored private var work: Task<Void, Never>?

    var now: Hit? { current.map { hits[$0] } }
    var isCut: Bool { hits.count >= Self.most }

    func open(_ url: URL, pageCount: Int) {
        close()
        search = BookSearch(url: url)
        self.pageCount = pageCount
    }

    func close() {
        query = ""
        search = nil
    }

    func ask() { focus += 1 }

    private func start() {
        work?.cancel()
        (hits, current, onPage) = ([], nil, [:])
        isSearching = false
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let search, !wanted.isEmpty else { return }
        isSearching = true
        work = Task {
            // Not for every letter while they are still being typed.
            try? await Task.sleep(for: .milliseconds(150))
            for first in stride(from: 1, through: pageCount, by: 25) {
                if Task.isCancelled { return }
                let found = await search.hits(wanted, onPages: first..<min(first + 25, pageCount + 1))
                if Task.isCancelled { return }
                if !found.isEmpty {
                    let kept = found.prefix(Self.most - hits.count)
                    onPage.merge(Dictionary(grouping: kept, by: \.page)) { $0 + $1 }
                    hits += kept
                }
                if isCut { break }
            }
            isSearching = false
        }
    }

    /// The next one, or the one before; the first time, the nearest from the page being read on.
    func step(_ step: Int, from page: Int) async -> Hit? {
        let asked = query
        await work?.value
        guard asked == query, !hits.isEmpty else { return nil }
        if let current {
            self.current = (current + step + hits.count) % hits.count
        } else if step > 0 {
            current = hits.firstIndex { $0.page >= page } ?? 0
        } else {
            current = hits.lastIndex { $0.page <= page } ?? hits.count - 1
        }
        return now
    }

    func choose(_ hit: Hit) { current = hits.firstIndex(of: hit) }
}
