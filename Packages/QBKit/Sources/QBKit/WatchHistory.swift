import Foundation

/// What he watched, kept on the phone (QBB2-9; accounts and syncing come later). One entry per film or episode,
/// with the title's card data so صندوقي can draw it offline. Feeds "متابعة المشاهدة" (started, not finished) and
/// "شاهدته مؤخرًا" (finished, or marked by him).
public struct WatchHistory: Codable, Hashable, Sendable {
    public struct Entry: Codable, Hashable, Sendable, Identifiable {
        public var id: String { key.id }
        public let item: MediaItem
        public let season: Int?
        public let episode: Int?
        public let episodeName: String?
        public var position: Double
        public var duration: Double
        public var updated: Date
        /// He marked it as watched himself.
        public var marked: Bool

        public var key: PlaybackKey { PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode) }
        public var finished: Bool { marked || ResumePolicy.finished(position: position, duration: duration) }
        public var progress: Double { duration > 0 ? min(1, max(0, position / duration)) : 0 }
        public var remaining: Double { max(0, duration - position) }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// Saves where he is. A save older than the one kept never replaces it.
    public mutating func record(_ item: MediaItem, season: Int?, episode: Int?, episodeName: String?,
                                position: Double, duration: Double, at date: Date = Date()) {
        guard position.isFinite, duration.isFinite, position >= 0 else { return }
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let i = entries.firstIndex(where: { $0.key == key }) {
            guard entries[i].updated <= date else { return }
            entries[i].position = position
            entries[i].duration = duration
            entries[i].updated = date
            // Watching it again from the start takes it back to متابعة المشاهدة.
            if entries[i].marked && duration > 0 && !ResumePolicy.finished(position: position, duration: duration) && position >= ResumeStore.minimum {
                entries[i].marked = false
            }
        } else {
            entries.append(Entry(item: item, season: season, episode: episode, episodeName: episodeName,
                                 position: position, duration: duration, updated: date, marked: false))
        }
    }

    /// Started (30 s or more) and not finished; newest first; one card per series (its latest episode).
    public func continueWatching() -> [Entry] {
        latestPerTitle().filter { !$0.finished && $0.position >= ResumeStore.minimum && !isWatched($0.item) }
    }

    /// Finished or marked; newest first; one card per title.
    public func recent(limit: Int = 30) -> [Entry] {
        Array(latestPerTitle().filter { isWatched($0.item) || $0.finished }.prefix(limit))
    }

    /// The title counts as watched: marked by him, or (a film) watched to the end.
    public func isWatched(_ item: MediaItem) -> Bool {
        entries.contains { $0.item.id == item.id && $0.season == nil && $0.marked }
            || (item.kind == .movie && entries.contains { $0.item.id == item.id && $0.finished })
    }

    public mutating func markWatched(_ item: MediaItem, at date: Date = Date()) {
        if let i = entries.firstIndex(where: { $0.item.id == item.id && $0.season == nil && $0.episode == nil }) {
            entries[i].marked = true
            entries[i].updated = date
        } else {
            entries.append(Entry(item: item, season: nil, episode: nil, episodeName: nil, position: 0, duration: 0,
                                 updated: date, marked: true))
        }
    }

    /// Takes his mark away (a film watched to the end goes back to where he stopped, kept unfinished).
    public mutating func unmarkWatched(_ item: MediaItem) {
        entries.removeAll { $0.item.id == item.id && $0.season == nil && $0.marked && $0.position == 0 && $0.duration == 0 }
        for i in entries.indices where entries[i].item.id == item.id {
            entries[i].marked = false
            if ResumePolicy.finished(position: entries[i].position, duration: entries[i].duration) {
                entries[i].position = 0
            }
        }
    }

    // MARK: QBB2-27 (item 69): episode marks

    /// The episode counts as watched: he marked it (one by one or with its whole season) or watched it to the end.
    public func isWatched(key: PlaybackKey) -> Bool {
        entries.contains { $0.key == key && $0.finished }
    }

    /// Marks these episodes of one season as watched (an episode he is in the middle of keeps its place, marked).
    /// Returns how many were not marked before.
    @discardableResult
    public mutating func markEpisodes(_ item: MediaItem, season: Int, episodes: [(number: Int, name: String?)],
                                      at date: Date = Date()) -> Int {
        var added = 0
        for ep in episodes {
            let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: ep.number)
            if let i = entries.firstIndex(where: { $0.key == key }) {
                if !entries[i].finished { added += 1 }
                entries[i].marked = true
                entries[i].updated = date
            } else {
                entries.append(Entry(item: item, season: season, episode: ep.number, episodeName: ep.name,
                                     position: 0, duration: 0, updated: date, marked: true))
                added += 1
            }
        }
        return added
    }

    /// Puts back an earlier copy (the undo of "Mark Season as Watched").
    public mutating func restore(_ snapshot: WatchHistory) {
        entries = snapshot.entries
    }

    /// Takes the title out of the lists (the × on a card).
    public mutating func remove(_ item: MediaItem) {
        entries.removeAll { $0.item.id == item.id }
    }

    public mutating func clear() { entries = [] }

    private func latestPerTitle() -> [Entry] {
        var best: [String: Entry] = [:]
        for e in entries {
            if let b = best[e.item.id] {
                // A mark on the title wins over an older episode; otherwise the newest entry.
                if e.updated > b.updated { best[e.item.id] = e }
            } else {
                best[e.item.id] = e
            }
        }
        return best.values.sorted { $0.updated > $1.updated }
    }
}
