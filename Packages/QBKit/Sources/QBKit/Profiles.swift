import Foundation

// QBB2-24: profiles on the phone only (no accounts, no iCloud). Up to 5. The default profile ("الرئيسي") OWNS the
// app's existing files and settings exactly where they already are, so an update moves, copies and deletes nothing:
// the "migration" is only that a default profile is written next to them. Every other profile has its own folder
// (Application Support/QBB2/profiles/<id>/) and its own namespaced settings keys.

/// Age level for a Kids profile. US certifications (TMDB's most complete set; Saudi ratings are too sparse there).
public enum KidsRating: String, Codable, CaseIterable, Sendable {
    /// Little ones: G films, TV-Y.
    case little
    /// Kids: up to PG.
    case kids
    /// Pre-teens: up to PG-13.
    case preteen

    /// TMDB `certification.lte` for films (US).
    public var movieCertification: String {
        switch self {
        case .little: return "G"
        case .kids: return "PG"
        case .preteen: return "PG-13"
        }
    }
}

public struct QBProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var emoji: String
    /// Index into the app's avatar palette.
    public var color: Int
    public var kids: Bool
    public var rating: KidsRating

    public init(id: String, name: String, emoji: String, color: Int, kids: Bool = false, rating: KidsRating = .kids) {
        self.id = id; self.name = name; self.emoji = emoji; self.color = color; self.kids = kids; self.rating = rating
    }

    public var isMain: Bool { id == ProfileBook.mainID }

    private enum CodingKeys: String, CodingKey { case id, name, emoji, color, kids, rating }

    /// Lossy: a missing or unknown field never drops the profile.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        emoji = (try? c.decode(String.self, forKey: .emoji)) ?? "🙂"
        color = (try? c.decode(Int.self, forKey: .color)) ?? 0
        kids = (try? c.decode(Bool.self, forKey: .kids)) ?? false
        rating = (try? c.decode(KidsRating.self, forKey: .rating)) ?? .kids
    }
}

/// The profiles and which one is watching. Always has the default profile, always a valid active one.
public struct ProfileBook: Codable, Hashable, Sendable {
    public static let mainID = "main"
    public static let limit = 5
    public static let nameLimit = 20

    public private(set) var profiles: [QBProfile]
    public private(set) var activeID: String
    /// "مين يشاهد؟" when the app opens (only shown with more than one profile).
    public var askOnLaunch: Bool

    public init(mainName: String = "الرئيسي") {
        profiles = [QBProfile(id: Self.mainID, name: mainName, emoji: "😀", color: 0)]
        activeID = Self.mainID
        askOnLaunch = false
    }

    private enum CodingKeys: String, CodingKey { case profiles, activeID, askOnLaunch }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var list: [QBProfile] = []
        if var arr = try? c.nestedUnkeyedContainer(forKey: .profiles) {
            while !arr.isAtEnd {
                if let p = try? arr.decode(QBProfile.self) { list.append(p) } else { _ = try? arr.decode(Skip.self) }
            }
        }
        let active = (try? c.decode(String.self, forKey: .activeID)) ?? Self.mainID
        let ask = (try? c.decode(Bool.self, forKey: .askOnLaunch)) ?? false
        self.init()
        profiles = Self.repaired(list, mainName: profiles[0].name)
        activeID = profiles.contains { $0.id == active } ? active : Self.mainID
        askOnLaunch = ask
    }

    private struct Skip: Decodable {}

    /// The default profile first and never Kids, ids unique, at most `limit`, names never empty.
    static func repaired(_ list: [QBProfile], mainName: String) -> [QBProfile] {
        var out: [QBProfile] = []
        var seen = Set<String>()
        var main = list.first { $0.id == mainID } ?? QBProfile(id: mainID, name: mainName, emoji: "😀", color: 0)
        main.kids = false
        if main.name.trimmingCharacters(in: .whitespaces).isEmpty { main.name = mainName }
        out.append(main); seen.insert(mainID)
        for var p in list where !seen.contains(p.id) && !p.id.isEmpty && out.count < limit {
            if p.name.trimmingCharacters(in: .whitespaces).isEmpty { p.name = "?" }
            out.append(p); seen.insert(p.id)
        }
        return out
    }

    public var active: QBProfile { profiles.first { $0.id == activeID } ?? profiles[0] }
    public var canAdd: Bool { profiles.count < Self.limit }
    public var shouldAskOnLaunch: Bool { askOnLaunch && profiles.count > 1 }
    public func profile(_ id: String) -> QBProfile? { profiles.first { $0.id == id } }

    public static func cleanName(_ s: String) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(nameLimit))
    }

    /// Adds a profile (nil when full or the name is empty).
    @discardableResult
    public mutating func add(name: String, emoji: String, color: Int, kids: Bool, rating: KidsRating = .kids,
                             id: String = "p" + String(UUID().uuidString.prefix(8)).lowercased()) -> QBProfile? {
        let n = Self.cleanName(name)
        guard canAdd, !n.isEmpty, profile(id) == nil, id != Self.mainID else { return nil }
        let p = QBProfile(id: id, name: n, emoji: emoji, color: color, kids: kids, rating: rating)
        profiles.append(p)
        return p
    }

    /// Name, avatar, Kids and age level. The default profile is never Kids.
    @discardableResult
    public mutating func update(_ p: QBProfile) -> Bool {
        guard let i = profiles.firstIndex(where: { $0.id == p.id }) else { return false }
        var q = p
        q.name = Self.cleanName(p.name)
        guard !q.name.isEmpty else { return false }
        if q.isMain { q.kids = false }
        profiles[i] = q
        return true
    }

    /// Removes a profile (never the default one). Removing the one watching goes back to the default.
    @discardableResult
    public mutating func remove(_ id: String) -> Bool {
        guard id != Self.mainID, let i = profiles.firstIndex(where: { $0.id == id }) else { return false }
        profiles.remove(at: i)
        if activeID == id { activeID = Self.mainID }
        return true
    }

    @discardableResult
    public mutating func activate(_ id: String) -> Bool {
        guard profile(id) != nil else { return false }
        activeID = id
        return true
    }
}

/// Where each profile keeps its things. The default profile = the app's original paths and keys (untouched).
public enum ProfileStorage {
    public enum File: String, CaseIterable, Sendable {
        case library, history, resume, usage

        /// The original place inside Application Support (what the default profile keeps using).
        public var legacyPath: String {
            switch self {
            case .library: return "library.json"
            case .history: return "QBB2/history.json"
            case .resume: return "QBB2/resume.json"
            case .usage: return "usage.json"
            }
        }
    }

    /// Settings kept per profile (subtitle look and language, sound language, Arabic dub first, per-title track
    /// choices, recent searches). The app reads them from these keys; the profile watching owns them and the
    /// others' copies wait under `stashKey`.
    public static let scopedKeys = ["subtitles.v1", "playback.audio", "playback.arabicDubFirst", "playback.titles", "recentSearches"]

    public static func folder(appSupport: URL, id: String) -> URL {
        appSupport.appendingPathComponent("QBB2/profiles/\(safe(id))", isDirectory: true)
    }

    public static func url(_ f: File, appSupport: URL, id: String) -> URL {
        if id == ProfileBook.mainID { return appSupport.appendingPathComponent(f.legacyPath) }
        return folder(appSupport: appSupport, id: id).appendingPathComponent("\(f.rawValue).json")
    }

    public static func bookURL(appSupport: URL) -> URL { appSupport.appendingPathComponent("QBB2/profiles.json") }

    public static func stashKey(_ key: String, id: String) -> String { "profile.\(safe(id)).\(key)" }

    /// Only letters, digits, - and _ (an id can never climb out of the profiles folder).
    static func safe(_ id: String) -> String {
        let ok = id.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
        let s = String(String.UnicodeScalarView(ok))
        return s.isEmpty ? "x" : s
    }

    /// Switching from `old` to `new`: the settings in the live keys are put away under `old`, then `new`'s copies
    /// are put in the live keys (a profile with no copy yet starts from `seed`, else the app's defaults).
    /// Writes the stash first, so a crash half-way never loses the old profile's settings.
    public static func swapSettings(_ d: UserDefaults, from old: String, to new: String,
                                    keys: [String] = scopedKeys, seed: [String: Any] = [:]) {
        guard old != new else { return }
        for k in keys {
            if let v = d.object(forKey: k) { d.set(v, forKey: stashKey(k, id: old)) } else { d.removeObject(forKey: stashKey(k, id: old)) }
        }
        for k in keys {
            if let v = d.object(forKey: stashKey(k, id: new)) {
                d.set(v, forKey: k)
            } else if let s = seed[k] {
                d.set(s, forKey: k)
            } else {
                d.removeObject(forKey: k)
            }
        }
    }

    /// A deleted profile's stashed settings.
    public static func forgetSettings(_ d: UserDefaults, id: String, keys: [String] = scopedKeys) {
        guard id != ProfileBook.mainID else { return }
        for k in keys { d.removeObject(forKey: stashKey(k, id: id)) }
    }
}

/// Kids Safe Mode: what a Kids profile may open, and its few cheerful rows.
public enum KidsGate {
    /// Animation, Family, Kids (TV).
    public static let kidGenres: Set<Int> = [16, 10751, 10762]
    /// Horror, Thriller, Crime, War, War & Politics: never in a Kids profile.
    public static let blockedGenres: Set<Int> = [27, 53, 80, 10752, 10768]
    /// Animation alone is not enough when it is also Action, Drama, Sci-Fi or TV Action / Sci-Fi (adult anime).
    public static let cautionGenres: Set<Int> = [28, 18, 878, 10759, 10765]

    /// A title not seen in a certified Kids row: allowed only by its genres (conservative; no genres = no).
    public static func allowsByGenre(_ item: MediaItem) -> Bool {
        let g = Set(item.genreIDs)
        guard !g.isEmpty, g.isDisjoint(with: blockedGenres) else { return false }
        if g.contains(10751) || g.contains(10762) { return true }
        if g.contains(16) { return g.isDisjoint(with: cautionGenres) }
        return false
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public let id: String
        /// Arabic title (the app's L("…") key).
        public let title: String
        public let path: String
        public let query: [String: String]
        public let kind: MediaKind
    }

    /// Four rows at most: Arabic first (Arabic-language kids shows; TMDB has no dub data), then cartoon films and
    /// family films under the chosen certification, then kids series. Never adult.
    public static func rows(_ level: KidsRating) -> [Row] {
        let cert = level.movieCertification
        let film: [String: String] = [
            "include_adult": "false", "certification_country": "US", "certification.lte": cert,
            "without_genres": "27,53,80,10752", "sort_by": "popularity.desc", "vote_count.gte": "50"
        ]
        var cartoon = film; cartoon["with_genres"] = "16"
        var family = film; family["with_genres"] = "10751"
        let tvBlock = "80,10768,10759,10765,9648,18"
        return [
            Row(id: "kids.arabic", title: "عربي للأطفال", path: "discover/tv",
                query: ["include_adult": "false", "with_original_language": "ar", "with_genres": "10762|16",
                        "without_genres": tvBlock, "sort_by": "popularity.desc"], kind: .tv),
            Row(id: "kids.cartoon", title: "أفلام كرتون", path: "discover/movie", query: cartoon, kind: .movie),
            Row(id: "kids.family", title: "أفلام عائلية", path: "discover/movie", query: family, kind: .movie),
            Row(id: "kids.tv", title: "مسلسلات أطفال", path: "discover/tv",
                query: ["include_adult": "false", "with_genres": "10762", "without_genres": tvBlock,
                        "sort_by": "popularity.desc"], kind: .tv)
        ]
    }

    /// Arabic titles first, keeping each group's order.
    public static func arabicFirst(_ items: [MediaItem]) -> [MediaItem] {
        items.filter { $0.originalLanguage == "ar" } + items.filter { $0.originalLanguage != "ar" }
    }

    /// Settings a new Kids profile starts with: Arabic sound and Arabic dub picked first.
    public static let seedSettings: [String: Any] = ["playback.audio": "arabic", "playback.arabicDubFirst": true]
}

/// Parent PIN rules (the PIN itself lives only in the Keychain, hashed with a salt).
public struct ParentPIN: Sendable {
    public static let length = 4
    public static let maxTries = 5
    public static let lockSeconds: Double = 30

    public static func isValid(_ s: String) -> Bool {
        s.count == length && s.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    /// Only digits, at most four (what the keypad field keeps).
    public static func typed(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }).prefix(length))
    }

    public private(set) var failures = 0
    public private(set) var lockedUntil: Date?

    public init() {}

    public func locked(at now: Date = Date()) -> Bool { (lockedUntil ?? .distantPast) > now }

    public func secondsLeft(at now: Date = Date()) -> Int {
        guard let u = lockedUntil, u > now else { return 0 }
        return Int(u.timeIntervalSince(now).rounded(.up))
    }

    /// Records one try; five wrong in a row lock the keypad for 30 s.
    public mutating func record(success: Bool, at now: Date = Date()) {
        if success { failures = 0; lockedUntil = nil; return }
        failures += 1
        if failures >= Self.maxTries { lockedUntil = now.addingTimeInterval(Self.lockSeconds); failures = 0 }
    }
}
