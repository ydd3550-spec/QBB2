import Foundation

/// What the user opens, kept on the device only. Drives invisible personalisation:
/// "because you liked" and hiding already-seen titles in trending rows. Row order is fixed, never personal.
public struct UsageLog: Codable, Equatable, Sendable {
    /// Row id → decayed open count.
    public private(set) var rowScores: [String: Double] = [:]
    /// Most recent first, at most 40.
    public private(set) var recent: [MediaItem] = []
    public private(set) var lastDecay: Date?

    public init() {}

    /// Each open adds 1; older opens fade by half every 14 days so the order follows current taste.
    public mutating func opened(_ item: MediaItem, row: String?, at date: Date = Date()) {
        decay(to: date)
        if let row, !row.isEmpty { rowScores[row, default: 0] += 1 }
        recent.removeAll { $0.id == item.id }
        recent.insert(item, at: 0)
        if recent.count > 40 { recent.removeLast(recent.count - 40) }
    }

    public mutating func decay(to date: Date) {
        defer { lastDecay = date }
        guard let last = lastDecay else { return }
        let days = date.timeIntervalSince(last) / 86_400
        guard days > 0.01 else { return }
        let factor = pow(0.5, days / 14)
        for (k, v) in rowScores {
            let n = v * factor
            rowScores[k] = n < 0.05 ? nil : n
        }
    }

    public var openedIDs: Set<String> { Set(recent.map(\.id)) }

    /// The title to base "because you liked" on: the latest opened (or saved) title of that kind.
    public func seed(kind: MediaKind?, saved: [MediaItem]) -> MediaItem? {
        let pool = recent + saved
        return pool.first { kind == nil || $0.kind == kind }
    }
}

public enum SeenFilter {
    /// Removes titles already opened or saved, but never leaves fewer than `minimum` cards.
    public static func apply(_ items: [MediaItem], seen: Set<String>, minimum: Int = 8) -> [MediaItem] {
        let fresh = items.filter { !seen.contains($0.id) }
        if fresh.count >= minimum { return fresh }
        // Not enough new titles: keep order, add seen ones back at the end until the row is full.
        let back = items.filter { seen.contains($0.id) }
        return fresh + back.prefix(max(0, minimum - fresh.count))
    }
}

/// Time-of-day period for the Home greeting.
public enum DayPeriod: String, Sendable {
    case morning, afternoon, evening, night

    public static func at(hour: Int) -> DayPeriod {
        switch hour {
        case 5..<12: .morning
        case 12..<17: .afternoon
        case 17..<22: .evening
        default: .night
        }
    }
}

/// Picks the next pick for "اقتراحات لك" (Picks for you) without repeating the last few picks.
public enum Surprise {
    public static func pick(from pool: [MediaItem], avoiding recent: [String], random: Double) -> MediaItem? {
        let usable = pool.filter { $0.posterPath != nil }
        let fresh = usable.filter { !recent.contains($0.id) }
        let list = fresh.isEmpty ? usable : fresh
        guard !list.isEmpty else { return nil }
        // Better rated titles are a little more likely, still a surprise.
        let weights = list.map { 1 + max(0, $0.rating - 5) }
        let total = weights.reduce(0, +)
        var x = min(max(random, 0), 0.999_999) * total
        for (i, w) in weights.enumerated() {
            if x < w { return list[i] }
            x -= w
        }
        return list.last
    }
}

/// One screen's rule: each title shows once (`maxPerScreen` = 1) across all its rows (hero, Top 10,
/// carousels, rows). Rows are assembled in screen order; extra copies are skipped and the row is filled
/// from the rest of its results (next page included).
public struct ScreenDedupe: Sendable {
    public let maxPerScreen: Int
    private var counts: [String: Int] = [:]

    public init(maxPerScreen: Int = 1) { self.maxPerScreen = maxPerScreen }

    /// Records titles already shown elsewhere (the hero).
    public mutating func mark(_ items: [MediaItem]) {
        for i in items { counts[i.id, default: 0] += 1 }
    }

    /// The row as shown: at most `limit` titles, none past its per-screen limit, no repeats inside the row.
    public mutating func take(_ items: [MediaItem], limit: Int) -> [MediaItem] {
        var out: [MediaItem] = []
        var inRow = Set<String>()
        for i in items where out.count < limit {
            guard inRow.insert(i.id).inserted, counts[i.id, default: 0] < maxPerScreen else { continue }
            counts[i.id, default: 0] += 1
            out.append(i)
        }
        return out
    }

    public func count(_ id: String) -> Int { counts[id] ?? 0 }
}

/// A genre shown once, even when movies and series both have it.
public struct MergedGenre: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let movieID: Int?
    public let tvID: Int?
}

public enum GenreMerge {
    /// Series genres that are two movie genres in one ("Action & Adventure", "Sci-Fi & Fantasy", "War & Politics"):
    /// they join the movie genre instead of showing a second, near-identical tile.
    public static let seriesIntoMovie: [Int: [Int]] = [10759: [28, 12], 10765: [878, 14], 10768: [10752]]
    /// Series genres left out of the genre grid: news and talk shows (their art is channel logos and studio sets,
    /// not something to browse by).
    public static let hiddenSeries: Set<Int> = [10763, 10767]

    /// Movie and series genres in one list, each name once (Arabic letter variants and case ignored),
    /// movie order first, then series-only genres.
    public static func merge(movie: [Genre], tv: [Genre]) -> [MergedGenre] {
        var order: [String] = []
        var map: [String: (name: String, m: Int?, t: Int?)] = [:]
        var keyForMovie: [Int: String] = [:]
        for g in movie {
            let k = SmartSearch.fold(g.name)
            if map[k] == nil { order.append(k); map[k] = (g.name, g.id, nil) }
            keyForMovie[g.id] = k
        }
        for g in tv where !hiddenSeries.contains(g.id) {
            if let targets = seriesIntoMovie[g.id] {
                let keys = targets.compactMap { keyForMovie[$0] }
                if !keys.isEmpty {
                    for k in keys { if let e = map[k], e.t == nil { map[k] = (e.name, e.m, g.id) } }
                    continue
                }
            }
            let k = SmartSearch.fold(g.name)
            if let e = map[k] { map[k] = (e.name, e.m, e.t ?? g.id) } else { order.append(k); map[k] = (g.name, nil, g.id) }
        }
        return order.compactMap { k in map[k].map { MergedGenre(name: $0.name, movieID: $0.m, tvID: $0.t) } }
    }
}

public enum PlatformList {
    /// Each platform once: same id, same name, or the same service under a store or add-on name
    /// ("Apple TV Store" and "Apple TV", "Netflix Standard with Ads" and "Netflix"). Things that are not
    /// streaming services (JustWatch's own listing) are dropped. The first (best ranked) one stays.
    public static func unique(_ list: [Platform]) -> [Platform] {
        var ids = Set<Int>(), keys = Set<String>()
        return list.filter { p in
            guard !isNotAPlatform(p.name) else { return false }
            return ids.insert(p.id).inserted && keys.insert(key(p.name)).inserted
        }
    }

    static func isNotAPlatform(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.contains("justwatch") || n.hasSuffix(" channel") || n.contains("amazon channel")
            || n.contains("apple tv channel") || n.contains("roku premium")
    }

    /// The service a name belongs to, for spotting the same platform twice.
    public static func key(_ name: String) -> String {
        var n = SmartSearch.fold(name).lowercased()
        for suffix in [" standard with ads", " basic with ads", " with ads", " store", " plus", "+", " kids"] {
            if n.hasSuffix(suffix) { n = String(n.dropLast(suffix.count)) }
        }
        n = n.trimmingCharacters(in: .whitespaces)
        if n.hasPrefix("amazon") { return "amazon" }
        if n.hasPrefix("apple tv") || n == "apple itunes" || n == "itunes" { return "apple tv" }
        if n.hasPrefix("google play") { return "google play" }
        return n
    }

    /// Short name for the label under a logo.
    public static func shortName(_ name: String) -> String {
        switch key(name) {
        case "amazon": return name.lowercased().contains("prime") ? "Prime Video" : "Amazon"
        case "apple tv": return "Apple TV"
        case "google play": return "Google Play"
        default:
            var n = name
            for suffix in [" Standard with Ads", " Basic with Ads", " with Ads"] where n.hasSuffix(suffix) {
                n = String(n.dropLast(suffix.count))
            }
            return n
        }
    }
}
