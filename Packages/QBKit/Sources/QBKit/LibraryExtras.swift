import Foundation

// QBB2-27 (branch library46): the logic behind the library extras - smart collections, trending searches, weekly
// stats, the annual goal, "Similar Vibe", the franchise order, new-episode countdowns and moment bookmarks. Pure
// values (no UI, no network), so all of it is tested on Linux.

// MARK: - Day stamps

public enum DayStamp {
    /// "2026-12-09" for the day `date` falls on in `calendar` (its own time zone).
    public static func of(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The start of the day a "yyyy-MM-dd" string names, in `calendar`; nil when it is not a date.
    public static func date(_ stamp: String?, calendar: Calendar) -> Date? {
        guard let stamp else { return nil }
        let parts = stamp.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        return calendar.date(from: c)
    }
}

// MARK: - Smart collections (item 67)

/// A collection in صندوقي: titles picked by rules (kind, genres, rating, not watched yet), titles he adds himself
/// (manual ids), or both. Rules only read what a saved card already knows, so a collection fills offline.
public struct SmartCollection: Codable, Hashable, Sendable, Identifiable {
    public struct Rules: Codable, Hashable, Sendable {
        public var kind: MediaKind?
        /// Any one of these genres (empty: any genre).
        public var genreIDs: [Int]
        public var minRating: Double?
        public var unwatchedOnly: Bool

        public init(kind: MediaKind? = nil, genreIDs: [Int] = [], minRating: Double? = nil, unwatchedOnly: Bool = false) {
            self.kind = kind; self.genreIDs = genreIDs; self.minRating = minRating; self.unwatchedOnly = unwatchedOnly
        }

        public func matches(_ item: MediaItem, watched: Set<String>) -> Bool {
            if let kind, item.kind != kind { return false }
            if !genreIDs.isEmpty, Set(genreIDs).isDisjoint(with: item.genreIDs) { return false }
            if let minRating, item.rating < minRating { return false }
            if unwatchedOnly, watched.contains(item.id) { return false }
            return true
        }
    }

    public let id: String
    public var name: String
    public var symbol: String
    public var rules: Rules?
    /// Titles he put in himself (MediaItem.id), oldest first.
    public var manualIDs: [String]

    public init(id: String, name: String, symbol: String = "square.stack", rules: Rules? = nil, manualIDs: [String] = []) {
        self.id = id; self.name = name; self.symbol = symbol; self.rules = rules; self.manualIDs = manualIDs
    }

    public var isManual: Bool { rules == nil }

    /// The titles in it, in the pool's order: those he added himself first, then those the rules pick.
    public func items(from pool: [MediaItem], watched: Set<String>) -> [MediaItem] {
        var seen = Set<String>()
        var out: [MediaItem] = []
        let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in manualIDs { if let i = byID[id], seen.insert(id).inserted { out.append(i) } }
        if let rules {
            for i in pool where rules.matches(i, watched: watched) && seen.insert(i.id).inserted { out.append(i) }
        }
        return out
    }

    public func contains(_ id: String) -> Bool { manualIDs.contains(id) }

    /// Adds the title, or takes it out when it is already in.
    public mutating func toggle(_ id: String) {
        if let i = manualIDs.firstIndex(of: id) { manualIDs.remove(at: i) } else { manualIDs.append(id) }
    }

    /// The three he starts with: أكشن وإثارة (rules: films, tense genres, rated 6.5+, not watched yet),
    /// أعيد مشاهدتها and أشوفها بـ 4K (his own picks).
    public static let presets: [SmartCollection] = [
        SmartCollection(id: "evening", name: "أكشن وإثارة", symbol: "moon.stars",
                        rules: Rules(kind: .movie, genreIDs: [28, 53, 27, 9648, 80, 878], minRating: 6.5, unwatchedOnly: true)),
        SmartCollection(id: "review", name: "أعيد مشاهدتها", symbol: "arrow.counterclockwise"),
        SmartCollection(id: "fav4k", name: "أشوفها بـ 4K", symbol: "sparkles.tv"),
    ]
}

// MARK: - Trending searches (item 59)

/// What people look up now: TMDB's daily trending list mixed with the most popular Arabic titles, ranked, with an
/// arrow against yesterday's list (kept on the phone; TMDB gives no history).
public struct TrendBoard: Codable, Equatable, Sendable {
    public struct Snapshot: Codable, Equatable, Sendable {
        public let day: String
        public let ids: [String]
        public init(day: String, ids: [String]) { self.day = day; self.ids = ids }
    }

    public enum Move: Equatable, Sendable {
        case up(Int), down(Int), same, new
    }

    public private(set) var previous: Snapshot?
    public private(set) var current: Snapshot?

    public init() {}

    /// Keeps today's order. The first list of a new day pushes the last kept day back to "previous".
    public mutating func update(ids: [String], day: String) {
        guard !ids.isEmpty else { return }
        if let cur = current, cur.day != day { previous = cur }
        current = Snapshot(day: day, ids: ids)
    }

    /// Where the title moved since the previous day (`new` when it was not on that list or there is none yet).
    public func move(for id: String) -> Move {
        guard let cur = current, let now = cur.ids.firstIndex(of: id) else { return .new }
        guard let prev = previous, let before = prev.ids.firstIndex(of: id) else { return .new }
        if before == now { return .same }
        return before > now ? .up(before - now) : .down(now - before)
    }

    /// Two from the trending list, then one Arabic title, and so on; each title once, at most `limit`.
    public static func merge(trending: [MediaItem], arabic: [MediaItem], limit: Int = 10) -> [MediaItem] {
        var out: [MediaItem] = []
        var seen = Set<String>()
        var t = trending.makeIterator(), a = arabic.makeIterator()
        var tDone = false, aDone = false
        func take(_ it: inout IndexingIterator<[MediaItem]>, _ done: inout Bool) {
            while let next = it.next() {
                if seen.insert(next.id).inserted { out.append(next); return }
            }
            done = true
        }
        while out.count < limit && !(tDone && aDone) {
            if !tDone { take(&t, &tDone) }
            if out.count < limit && !tDone { take(&t, &tDone) }
            if out.count < limit && !aDone { take(&a, &aDone) }
        }
        return Array(out.prefix(limit))
    }
}

// MARK: - Watch time (item 70)

/// How long he watched, per day and genre. Fed with the player's position each time it is saved: a forward step of
/// at most 90 s counts (a seek or a jump does not), so the total is real viewing time.
public struct WatchTimeLog: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var seconds: Double = 0
        /// Genre id (as text, for the JSON) → seconds.
        public var genres: [String: Double] = [:]
        public init() {}
    }

    public struct Week: Equatable, Sendable {
        public let seconds: Double
        /// Seconds for each of the 7 days, oldest first (the last is the given day).
        public let perDay: [Double]
        public let favoriteGenre: Int?
    }

    public static let maxStep: Double = 90
    /// Days kept (a little over a year, for the annual goal).
    public static let keepDays = 400

    public private(set) var days: [String: Day] = [:]
    private var last: [String: Double] = [:]

    public init() {}

    /// Counts the step from the last saved position of this film or episode. Returns the seconds added.
    @discardableResult
    public mutating func step(key: String, genreIDs: [Int], position: Double, at date: Date = Date(),
                              calendar: Calendar = .current) -> Double {
        guard position.isFinite, position >= 0 else { return 0 }
        let before = last[key]
        last[key] = position
        if last.count > 300 { last = [key: position] }
        guard let before else { return 0 }
        let delta = position - before
        guard delta > 0, delta <= Self.maxStep else { return 0 }
        let stamp = DayStamp.of(date, calendar: calendar)
        var d = days[stamp] ?? Day()
        d.seconds += delta
        for g in genreIDs { d.genres[String(g), default: 0] += delta }
        days[stamp] = d
        if days.count > Self.keepDays { prune(before: date, calendar: calendar) }
        return delta
    }

    public func week(ending date: Date = Date(), calendar: Calendar = .current) -> Week {
        var per: [Double] = []
        var genres: [String: Double] = [:]
        for back in stride(from: 6, through: 0, by: -1) {
            guard let d = calendar.date(byAdding: .day, value: -back, to: date) else { per.append(0); continue }
            let day = days[DayStamp.of(d, calendar: calendar)]
            per.append(day?.seconds ?? 0)
            for (g, s) in day?.genres ?? [:] { genres[g, default: 0] += s }
        }
        let fav = genres.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }
        return Week(seconds: per.reduce(0, +), perDay: per, favoriteGenre: fav.flatMap { Int($0.key) })
    }

    /// Seconds watched in a calendar year.
    public func seconds(year: Int) -> Double {
        let prefix = String(format: "%04ld-", year)
        return days.filter { $0.key.hasPrefix(prefix) }.reduce(0) { $0 + $1.value.seconds }
    }

    mutating func prune(before date: Date, calendar: Calendar) {
        guard let cut = calendar.date(byAdding: .day, value: -Self.keepDays, to: date) else { return }
        let stamp = DayStamp.of(cut, calendar: calendar)
        days = days.filter { $0.key >= stamp }
    }
}

// MARK: - Annual goal (item 96)

/// "قائمة التحدي السنوي": how many films and episodes he wants to finish this year, with badges at 25/50/75/100 %.
public struct AnnualGoal: Codable, Equatable, Sendable {
    public var year: Int
    public var target: Int

    public static let milestones: [Int] = [25, 50, 75, 100]

    public init(year: Int, target: Int = 50) {
        self.year = year
        self.target = max(1, target)
    }

    public func fraction(done: Int) -> Double { min(1, Double(max(0, done)) / Double(max(1, target))) }

    /// The milestones reached (whole numbers only, so 49 of 100 is not 50 %).
    public func reached(done: Int) -> [Int] {
        Self.milestones.filter { done * 100 >= $0 * max(1, target) }
    }

    /// Films and episodes finished (watched to the end or marked) in that year; a title marked as a whole counts once.
    public static func count(_ history: WatchHistory, year: Int, calendar: Calendar = .current) -> Int {
        history.entries.filter { e in
            e.finished && calendar.component(.year, from: e.updated) == year
        }.count
    }
}

// MARK: - Similar Vibe (item 58)

/// Ranks titles that share the mood of one title, from what TMDB really gives: its keywords (each searched with
/// discover), its genres and its own recommendations. Score = genre overlap (Jaccard) 45 % + keyword hits 35 % +
/// recommendation rank 20 %. No plot embeddings - the label says so.
public enum VibeRank {
    public struct Candidate: Equatable, Sendable {
        public let item: MediaItem
        public var keywordHits: Int
        /// Place in TMDB's recommendations (0 = first), nil when it is not there.
        public var recRank: Int?
        public init(item: MediaItem, keywordHits: Int = 0, recRank: Int? = nil) {
            self.item = item; self.keywordHits = keywordHits; self.recRank = recRank
        }
    }

    public static func jaccard(_ a: [Int], _ b: [Int]) -> Double {
        let x = Set(a), y = Set(b)
        let union = x.union(y).count
        return union == 0 ? 0 : Double(x.intersection(y).count) / Double(union)
    }

    public static func score(baseGenres: [Int], _ c: Candidate) -> Double {
        let kw = min(1, Double(c.keywordHits) / 3)
        let rec = c.recRank.map { max(0, 1 - Double($0) / 20) } ?? 0
        return 0.45 * jaccard(baseGenres, c.item.genreIDs) + 0.35 * kw + 0.2 * rec
    }

    /// Joins the keyword lists and the recommendations, drops the title itself and cards with no poster, best first.
    public static func rank(base: MediaItem, recommendations: [MediaItem], keywordLists: [[MediaItem]], limit: Int = 15) -> [MediaItem] {
        var cands: [String: Candidate] = [:]
        var order: [String] = []
        func add(_ i: MediaItem) -> String? {
            guard i.id != base.id, i.posterPath != nil else { return nil }
            if cands[i.id] == nil { cands[i.id] = Candidate(item: i); order.append(i.id) }
            return i.id
        }
        for list in keywordLists {
            var once = Set<String>()
            for i in list { if let id = add(i), once.insert(id).inserted { cands[id]?.keywordHits += 1 } }
        }
        for (n, i) in recommendations.enumerated() {
            if let id = add(i), cands[id]?.recRank == nil { cands[id]?.recRank = n }
        }
        let scored = order.enumerated().compactMap { idx, id -> (Double, Int, MediaItem)? in
            guard let c = cands[id] else { return nil }
            return (score(baseGenres: base.genreIDs, c), idx, c.item)
        }
        return scored.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.prefix(limit).map { $0.2 }
    }

    /// Keyword ids from movie/{id}/keywords ("keywords") or tv/{id}/keywords ("results"), in TMDB's order.
    public static func keywordIDs(from data: Data) -> [Int] {
        struct K: Decodable { let id: Int }
        struct R: Decodable { let keywords: [K]?; let results: [K]? }
        guard let r = try? JSONDecoder().decode(R.self, from: data) else { return [] }
        return (r.keywords ?? r.results ?? []).map(\.id)
    }
}

// MARK: - Franchise order (item 93)

/// A film's series (TMDB "collection"): its films in release order. TMDB has no story-order data, so only the
/// release order is shown.
public struct FranchiseOrder: Equatable, Sendable {
    public let id: Int
    public let name: String
    public let parts: [MediaItem]

    public init(id: Int, name: String, parts: [MediaItem]) { self.id = id; self.name = name; self.parts = parts }

    /// belongs_to_collection.id in a movie details answer.
    public static func collectionID(fromDetails data: Data) -> Int? {
        struct C: Decodable { let id: Int? }
        struct D: Decodable { let belongs_to_collection: C? }
        return (try? JSONDecoder().decode(D.self, from: data))?.belongs_to_collection?.id
    }

    /// collection/{id}: its films, released ones by date, then the ones with no date yet.
    public static func parse(_ data: Data) -> FranchiseOrder? {
        struct P: Decodable {
            let id: Int?; let title: String?; let original_title: String?; let overview: String?
            let poster_path: String?; let backdrop_path: String?; let release_date: String?
            let vote_average: Double?; let vote_count: Int?; let genre_ids: [Int]?; let original_language: String?
        }
        struct C: Decodable { let id: Int?; let name: String?; let parts: [P]? }
        guard let c = try? JSONDecoder().decode(C.self, from: data), let id = c.id else { return nil }
        let items = (c.parts ?? []).compactMap { p -> MediaItem? in
            guard let pid = p.id else { return nil }
            let date = (p.release_date ?? "").isEmpty ? nil : p.release_date
            return MediaItem(tmdbID: pid, kind: .movie, title: p.title ?? p.original_title ?? "", originalTitle: p.original_title ?? "",
                             overview: p.overview ?? "", posterPath: p.poster_path, backdropPath: p.backdrop_path, date: date,
                             rating: p.vote_average ?? 0, voteCount: p.vote_count ?? 0, genreIDs: p.genre_ids ?? [],
                             originalLanguage: p.original_language)
        }
        let sorted = items.enumerated().sorted { a, b in
            switch (a.element.date, b.element.date) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
        return FranchiseOrder(id: id, name: c.name ?? "", parts: sorted)
    }
}

// MARK: - New episodes (item 98)

public struct NextEpisode: Equatable, Sendable {
    public let season: Int
    public let episode: Int
    public let name: String
    public let airDate: String

    public init(season: Int, episode: Int, name: String, airDate: String) {
        self.season = season; self.episode = episode; self.name = name; self.airDate = airDate
    }

    /// next_episode_to_air in a tv details answer (nil when none is announced, or it has no date).
    public static func parse(_ data: Data) -> NextEpisode? {
        struct N: Decodable { let air_date: String?; let season_number: Int?; let episode_number: Int?; let name: String? }
        struct D: Decodable { let next_episode_to_air: N? }
        guard let n = (try? JSONDecoder().decode(D.self, from: data))?.next_episode_to_air,
              let air = n.air_date, !air.isEmpty, let s = n.season_number, let e = n.episode_number else { return nil }
        return NextEpisode(season: s, episode: e, name: n.name ?? "", airDate: air)
    }

    /// Whole days from today to the air day (0 today, 1 tomorrow, negative when it is past).
    public func daysLeft(from now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let air = DayStamp.date(airDate, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: air)).day
    }
}

// MARK: - Moment bookmarks (item 99)

/// "ملاحظات اللحظة": a second in a film or episode he wants to come back to.
public struct MomentBookmark: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let key: PlaybackKey
    public let second: Double
    public let duration: Double
    public let created: Date

    public init(id: String = UUID().uuidString, key: PlaybackKey, second: Double, duration: Double, created: Date = Date()) {
        self.id = id; self.key = key; self.second = second; self.duration = duration; self.created = created
    }
}

public struct MomentBookmarks: Codable, Equatable, Sendable {
    public private(set) var list: [MomentBookmark] = []
    public static let maxCount = 500

    public init() {}

    /// Saves the second; a second within 3 s of one already saved for the same film or episode is not saved twice.
    @discardableResult
    public mutating func add(_ key: PlaybackKey, second: Double, duration: Double, at date: Date = Date()) -> Bool {
        guard second.isFinite, second >= 0 else { return false }
        if list.contains(where: { $0.key == key && abs($0.second - second) < 3 }) { return false }
        list.append(MomentBookmark(key: key, second: second.rounded(.down), duration: duration, created: date))
        if list.count > Self.maxCount { list.removeFirst(list.count - Self.maxCount) }
        return true
    }

    public mutating func remove(_ id: String) { list.removeAll { $0.id == id } }

    /// One title's bookmarks (all its episodes), by season, episode and second.
    public func forTitle(tmdbID: Int, kind: MediaKind) -> [MomentBookmark] {
        list.filter { $0.key.tmdbID == tmdbID && $0.key.kind == kind }.sorted { a, b in
            let x = (a.key.season ?? 0, a.key.episode ?? 0), y = (b.key.season ?? 0, b.key.episode ?? 0)
            return x == y ? a.second < b.second : x < y
        }
    }
}

// MARK: - The saved file

/// Everything the extras keep, in one JSON file (Application Support/QBB2/extras/extras.json). Each part is read on
/// its own, so a part that fails to read (or is missing in an older file) starts empty without losing the rest.
public struct LibraryExtrasData: Codable, Equatable, Sendable {
    public var collections: [SmartCollection] = SmartCollection.presets
    public var trends = TrendBoard()
    public var watchTime = WatchTimeLog()
    public var goal: AnnualGoal?
    public var bookmarks = MomentBookmarks()
    /// Films and episodes already on Trakt (pulled from it or sent to it): PlaybackKey ids.
    public var traktSynced: Set<String> = []
    public var traktLastSync: Date?

    public init() {}

    enum CodingKeys: String, CodingKey { case collections, trends, watchTime, goal, bookmarks, traktSynced, traktLastSync }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collections = (try? c.decodeIfPresent([SmartCollection].self, forKey: .collections)) ?? SmartCollection.presets
        trends = (try? c.decodeIfPresent(TrendBoard.self, forKey: .trends)) ?? TrendBoard()
        watchTime = (try? c.decodeIfPresent(WatchTimeLog.self, forKey: .watchTime)) ?? WatchTimeLog()
        goal = (try? c.decodeIfPresent(AnnualGoal.self, forKey: .goal))
        bookmarks = (try? c.decodeIfPresent(MomentBookmarks.self, forKey: .bookmarks)) ?? MomentBookmarks()
        traktSynced = (try? c.decodeIfPresent(Set<String>.self, forKey: .traktSynced)) ?? []
        traktLastSync = (try? c.decodeIfPresent(Date.self, forKey: .traktLastSync))
    }
}
