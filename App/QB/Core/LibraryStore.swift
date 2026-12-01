import Foundation
import QBKit

/// My Box watchlist, saved as a small JSON file.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    private let file: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("library.json")

    init() {
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([MediaItem].self, from: data) {
            items = saved
        }
    }

    func contains(_ item: MediaItem) -> Bool { items.contains { $0.id == item.id } }

    func toggle(_ item: MediaItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: i)
        } else {
            items.insert(item, at: 0)
        }
        save()
    }

    private func save() {
        guard let file else { return }
        let snapshot = items
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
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

    func index(_ items: [MediaItem]) {
        for i in items where seen.count < 3000 { seen[i.id] = i }
    }

    /// Local matches, shown before the network answers.
    func suggestions(_ query: String, limit: Int = 5) -> [MediaItem] {
        let q = Self.fold(query)
        guard q.count >= 2 else { return [] }
        return seen.values
            .filter { Self.fold($0.title).contains(q) || Self.fold($0.originalTitle).contains(q) }
            .sorted { $0.voteCount > $1.voteCount }
            .prefix(limit).map { $0 }
    }

    /// Lowercase, no diacritics, Arabic letter variants unified (أ إ آ → ا، ة → ه، ى → ي).
    static func fold(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        for (a, b) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ة", "ه"), ("ى", "ي"), ("ـ", "")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
