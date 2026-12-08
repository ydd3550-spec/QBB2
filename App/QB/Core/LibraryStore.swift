import Foundation
import UIKit
import QBKit

/// My Box watchlist (قائمتك), saved as a small JSON file. Logic lives in QBKit `Watchlist` (unit tested):
/// lossy read (a broken entry never empties the list), writes in order (quick taps never land backwards).
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    private var list = Watchlist()
    /// QBB2-24: the watching profile's file (the default profile keeps Application Support/library.json).
    private var file: URL? = ProfileLocation.shared.url(.library)
    private var writer: OrderedFileWriter?

    init() {
        writer = file.map { OrderedFileWriter(url: $0, label: "qb.library") }
        if let file { list = Self.read(file) ?? Watchlist() }
        items = list.items
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.writer?.flush() }
        }
    }

    /// Reads a saved list (any thread). Not readable at all: a copy is kept beside it so the next tap does not wipe
    /// what he saved.
    nonisolated static func read(_ file: URL) -> Watchlist? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let saved = Watchlist.decode(data) { return saved }
        let backup = file.deletingLastPathComponent().appendingPathComponent("library.unreadable.json")
        try? data.write(to: backup, options: .atomic)
        return nil
    }

    /// QBB2-24: everything asked for is on disk (before a profile switch).
    func flush() { writer?.flush() }

    /// QBB2-24: another profile's list, already read off the main thread. The old file was flushed first.
    func adopt(file newFile: URL, list newList: Watchlist?) {
        writer?.flush()
        file = newFile
        writer = OrderedFileWriter(url: newFile, label: "qb.library")
        list = newList ?? Watchlist()
        if items != list.items { items = list.items }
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

    /// QBB2-24: the watching profile's recent searches (its key was swapped in by ProfileManager).
    func reloadRecent() {
        let r = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []
        if r != recent { recent = r }
    }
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
