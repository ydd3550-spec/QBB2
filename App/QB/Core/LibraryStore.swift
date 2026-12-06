import Foundation
import UIKit
import QBKit

/// My Box watchlist (قائمتك), saved as a small JSON file. Logic lives in QBKit `Watchlist` (unit tested):
/// lossy read (a broken entry never empties the list), writes in order (quick taps never land backwards).
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    private var list = Watchlist()
    private let file: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("library.json")
    private let writer: OrderedFileWriter?

    init() {
        writer = file.map { OrderedFileWriter(url: $0, label: "qb.library") }
        if let file, let data = try? Data(contentsOf: file) {
            if let saved = Watchlist.decode(data) {
                list = saved
            } else {
                // Not readable at all: keep a copy so the next tap does not wipe what he saved.
                let backup = file.deletingLastPathComponent().appendingPathComponent("library.unreadable.json")
                try? data.write(to: backup, options: .atomic)
            }
        }
        items = list.items
        let w = writer
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { _ in w?.flush() }
    }

    func removeAll() {
        list = Watchlist()
        commit()
    }

    func contains(_ item: MediaItem) -> Bool { list.contains(item) }

    func toggle(_ item: MediaItem) {
        list.toggle(item)
        commit()
    }

    func shown(kind: MediaKind?) -> [MediaItem] { list.shown(kind: kind) }

    private func commit() {
        items = list.items
        writer?.write(list.encoded())
    }
}

/// Recent searches (last 8) and every title seen on screen, for instant suggestions while typing.
@MainActor
final class SearchMemory: ObservableObject {
    @Published private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []
    private var seen: [String: MediaItem] = [:]

    func remember(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return }
        recent.removeAll { $0.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        recent.insert(q, at: 0)
        recent = Array(recent.prefix(8))
        UserDefaults.standard.set(recent, forKey: "recentSearches")
    }

    func clearRecent() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recentSearches")
    }

    /// The query on screen; saved to recent searches when a result is opened.
    var pending: String = ""

    func commitPending() {
        remember(pending)
    }

    func index(_ items: [MediaItem]) {
        for i in items where seen.count < 3000 { seen[i.id] = i }
    }

    /// Forgiving local matches (typos, Arabic or Latin letters), shown before the network answers.
    func suggestions(_ query: String, limit: Int = 6) -> [MediaItem] {
        guard SmartSearch.fold(query).count >= 2 else { return [] }
        return SmartSearch.fuzzy(query, in: Array(seen.values), limit: limit)
    }

    /// Everything seen so far, for matching off the main thread.
    func snapshot() -> [MediaItem] { Array(seen.values) }

    static func fold(_ s: String) -> String { SmartSearch.fold(s) }
}
