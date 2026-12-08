import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// QBB2-31: the content-advisory card at the start of a film (Netflix style): the age rating as a pill, then up to
// five rows "عنف · متوسط" from the IMDb Parents Guide. IMDb has no public key-free API, so this reads the GraphQL
// the IMDb site itself uses, and the parental-guide page as a fallback. Everything here is pure (no network): the
// app's provider does the requests with a short timeout and never holds playback for them.

/// The five IMDb Parents Guide categories.
public enum AdvisoryCategory: String, Codable, CaseIterable, Sendable {
    case violence, profanity, frightening, nudity, alcohol

    /// Ties in severity keep this order (the order of the reference card: عنف, ألفاظ بذيئة, رعب, عري, كحول/مخدرات).
    var tieOrder: Int {
        switch self {
        case .violence: return 0
        case .profanity: return 1
        case .frightening: return 2
        case .nudity: return 3
        case .alcohol: return 4
        }
    }

    /// From IMDb's category id ("NUDITY", "VIOLENCE", "PROFANITY", "ALCOHOL", "FRIGHTENING"; also the
    /// imdbapi.dev style "SEXUAL_CONTENT", "ALCOHOL_DRUGS", "FRIGHTENING_INTENSE_SCENES", and the page's section
    /// ids "nudity", "violence"…) or, failing that, its text ("Sex & Nudity", "Violence & Gore"…).
    public static func from(id: String?, text: String?) -> AdvisoryCategory? {
        for raw in [id, text] {
            guard let raw else { continue }
            let s = raw.lowercased()
            if s.contains("nudity") || s.contains("sex") { return .nudity }
            if s.contains("violence") || s.contains("gore") { return .violence }
            if s.contains("profan") || s.contains("language") { return .profanity }
            if s.contains("alcohol") || s.contains("drug") || s.contains("smok") { return .alcohol }
            if s.contains("frighten") || s.contains("intense") || s.contains("scary") { return .frightening }
        }
        return nil
    }
}

/// None / Mild / Moderate / Severe.
public enum AdvisorySeverity: Int, Codable, Comparable, CaseIterable, Sendable {
    case none = 0, mild, moderate, severe

    public static func < (a: AdvisorySeverity, b: AdvisorySeverity) -> Bool { a.rawValue < b.rawValue }

    /// From IMDb's severity id or text, any casing ("Moderate", "MODERATE", "moderateSeverity").
    public static func from(_ raw: String?) -> AdvisorySeverity? {
        guard let s = raw?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.contains("severe") { return .severe }
        if s.contains("moderate") { return .moderate }
        if s.contains("mild") { return .mild }
        if s.contains("none") || s == "no" { return AdvisorySeverity.none }
        return nil
    }
}

public struct AdvisoryRow: Codable, Equatable, Sendable {
    public let category: AdvisoryCategory
    public let severity: AdvisorySeverity

    public init(_ category: AdvisoryCategory, _ severity: AdvisorySeverity) {
        self.category = category
        self.severity = severity
    }
}

/// What the card shows: the age rating pill (nil = none) and the rows (already ordered, at most five).
public struct ContentAdvisory: Equatable, Sendable {
    public let rating: String?
    public let rows: [AdvisoryRow]

    public init(rating: String?, rows: [AdvisoryRow]) {
        self.rating = AdvisoryRating.pill(rating)
        self.rows = AdvisoryOrder.ordered(rows)
    }

    /// Nothing to show: no rating and no row.
    public var isEmpty: Bool { rating == nil && rows.isEmpty }
}

public enum AdvisoryOrder {
    public static let maxRows = 5

    /// None left out, one row per category (the strongest), strongest first, ties in the card's order, at most 5.
    public static func ordered(_ rows: [AdvisoryRow]) -> [AdvisoryRow] {
        var best: [AdvisoryCategory: AdvisorySeverity] = [:]
        for r in rows where r.severity != AdvisorySeverity.none {
            if let s = best[r.category], s >= r.severity { continue }
            best[r.category] = r.severity
        }
        let out = best.map { AdvisoryRow($0.key, $0.value) }.sorted { a, b in
            if a.severity != b.severity { return a.severity > b.severity }
            return a.category.tieOrder < b.category.tieOrder
        }
        return Array(out.prefix(maxRows))
    }
}

public enum AdvisoryRating {
    /// The pill text for TMDB's certification: a bare age becomes "+15"; ratings that say nothing ("NR",
    /// "Not Rated", "Unrated", "0") are left out; others stay as they are ("PG-13", "R15", "TV-MA").
    public static func pill(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        let low = s.lowercased()
        if ["nr", "not rated", "unrated", "0", "-", "n/a", "na"].contains(low) { return nil }
        if s.allSatisfy({ $0.isASCII && $0.isNumber }) { return "+" + s }
        if s.hasSuffix("+"), s.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }) { return "+" + s.dropLast() }
        return s
    }
}

// MARK: - parsing

public enum ParentsGuideParse {
    /// IMDb GraphQL: {"data":{"title":{"parentsGuide":{"categories":[{"category":{"id","text"},"severity":{"id","text"}}]}}}}.
    /// Nil when the answer is not that shape (an error, a block page); an empty list when IMDb has no votes yet.
    public static func graphQL(_ data: Data) -> [AdvisoryRow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let title = d["title"] as? [String: Any] else { return nil }
        guard let guide = title["parentsGuide"] as? [String: Any] else { return [] }
        guard let cats = guide["categories"] as? [[String: Any]] else { return [] }
        var out: [AdvisoryRow] = []
        for c in cats {
            if let row = row(c) { out.append(row) }
        }
        return out
    }

    /// The parental-guide page: first its __NEXT_DATA__ JSON (any object holding a category and a severity),
    /// then the page's own sections (id="nudity" … followed by its None / Mild / Moderate / Severe chip).
    /// Nil when nothing in the page looks like a parents guide.
    public static func html(_ page: String) -> [AdvisoryRow]? {
        if let json = nextData(page), let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) {
            var found: [AdvisoryRow] = []
            walk(obj, into: &found, depth: 0)
            if !found.isEmpty { return dedupe(found) }
        }
        let sections = sectionScan(page)
        return sections.isEmpty ? nil : sections
    }

    // A category object: category {id, text} or a string, severity {id, text} / severitySummary {text} or a string.
    static func row(_ c: [String: Any]) -> AdvisoryRow? {
        var catID: String?, catText: String?
        if let cat = c["category"] as? [String: Any] {
            catID = cat["id"] as? String
            catText = (cat["text"] as? String) ?? (cat["title"] as? String)
        } else if let cat = c["category"] as? String {
            catID = cat
        } else {
            return nil
        }
        guard let category = AdvisoryCategory.from(id: catID, text: catText) else { return nil }
        var sev: AdvisorySeverity?
        for key in ["severity", "severitySummary", "overallSeverity"] {
            if let s = c[key] as? [String: Any] {
                sev = AdvisorySeverity.from(s["text"] as? String) ?? AdvisorySeverity.from(s["id"] as? String)
            } else if let s = c[key] as? String {
                sev = AdvisorySeverity.from(s)
            }
            if sev != nil { break }
        }
        guard let sev else { return nil }
        return AdvisoryRow(category, sev)
    }

    private static func walk(_ node: Any, into out: inout [AdvisoryRow], depth: Int) {
        guard depth < 40 else { return }
        if let d = node as? [String: Any] {
            if d["category"] != nil, let r = row(d) {
                out.append(r)
                return
            }
            for (_, v) in d { walk(v, into: &out, depth: depth + 1) }
        } else if let a = node as? [Any] {
            for v in a { walk(v, into: &out, depth: depth + 1) }
        }
    }

    private static func dedupe(_ rows: [AdvisoryRow]) -> [AdvisoryRow] {
        var seen = Set<AdvisoryCategory>()
        return rows.filter { seen.insert($0.category).inserted }
    }

    static func nextData(_ page: String) -> String? {
        guard let tag = page.range(of: "id=\"__NEXT_DATA__\"") else { return nil }
        guard let open = page.range(of: ">", range: tag.upperBound..<page.endIndex),
              let close = page.range(of: "</script>", range: open.upperBound..<page.endIndex) else { return nil }
        return String(page[open.upperBound..<close.lowerBound])
    }

    /// The visible page: each section id, then the first severity word in the next stretch of markup (tags stripped).
    static func sectionScan(_ page: String) -> [AdvisoryRow] {
        let ids: [(String, AdvisoryCategory)] = [("nudity", .nudity), ("violence", .violence), ("profanity", .profanity),
                                                 ("alcohol", .alcohol), ("frightening", .frightening)]
        var out: [AdvisoryRow] = []
        for (id, cat) in ids {
            guard let r = page.range(of: "id=\"\(id)\"") else { continue }
            let end = page.index(r.upperBound, offsetBy: 4000, limitedBy: page.endIndex) ?? page.endIndex
            let text = stripTags(String(page[r.upperBound..<end]))
            if let sev = firstSeverityWord(text) { out.append(AdvisoryRow(cat, sev)) }
        }
        return out
    }

    private static func stripTags(_ s: String) -> String {
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; out.append(" "); continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        return out
    }

    private static func firstSeverityWord(_ text: String) -> AdvisorySeverity? {
        let words = text.split(whereSeparator: { !$0.isLetter })
        for w in words {
            switch w {
            case "None": return AdvisorySeverity.none
            case "Mild": return .mild
            case "Moderate": return .moderate
            case "Severe": return .severe
            default: continue
            }
        }
        return nil
    }
}

// MARK: - requests

public enum ParentsGuideRequest {
    public static let graphQLURL = URL(string: "https://caching.graphql.imdb.com/")!
    public static let query = "query QBParentsGuide($id: ID!) { title(id: $id) { parentsGuide { categories { category { id text } severity { id text } } } } }"

    /// A real IMDb title id ("tt" and digits) or nil.
    public static func validID(_ id: String?) -> String? {
        guard let id, id.hasPrefix("tt"), id.count > 2, id.dropFirst(2).allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return id
    }

    public static func graphQL(imdb: String, timeout: TimeInterval) -> URLRequest? {
        guard let id = validID(imdb) else { return nil }
        var r = URLRequest(url: graphQLURL, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/graphql+json, application/json", forHTTPHeaderField: "Accept")
        r.setValue("https://www.imdb.com", forHTTPHeaderField: "Origin")
        r.setValue("https://www.imdb.com/", forHTTPHeaderField: "Referer")
        r.setValue("imdb-web-next", forHTTPHeaderField: "x-imdb-client-name")
        r.setValue("en-US", forHTTPHeaderField: "x-imdb-user-language")
        r.setValue("US", forHTTPHeaderField: "x-imdb-user-country")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": ["id": id]])
        return r
    }

    public static func page(imdb: String, timeout: TimeInterval) -> URLRequest? {
        guard let id = validID(imdb), let url = URL(string: "https://www.imdb.com/title/\(id)/parentalguide/") else { return nil }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue("text/html", forHTTPHeaderField: "Accept")
        r.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        return r
    }
}

// MARK: - disk cache (30 days per IMDb id)

public struct ParentsGuideCache {
    public static let maxAge: TimeInterval = 30 * 86_400

    private struct Entry: Codable {
        let savedAt: Date
        let rows: [AdvisoryRow]
    }

    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    private func file(_ imdb: String) -> URL? {
        guard let id = ParentsGuideRequest.validID(imdb) else { return nil }
        return directory.appendingPathComponent("\(id).json")
    }

    /// The saved rows when younger than 30 days (an empty list is a real answer: IMDb has no votes).
    public func load(_ imdb: String, now: Date = Date()) -> [AdvisoryRow]? {
        guard let f = file(imdb), let data = try? Data(contentsOf: f),
              let e = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        let age = now.timeIntervalSince(e.savedAt)
        guard age >= 0, age < Self.maxAge else {
            try? FileManager.default.removeItem(at: f)
            return nil
        }
        return e.rows
    }

    public func save(_ rows: [AdvisoryRow], for imdb: String, now: Date = Date()) {
        guard let f = file(imdb), let data = try? JSONEncoder().encode(Entry(savedAt: now, rows: rows)) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: f, options: .atomic)
    }
}

// MARK: - show once

/// When the card shows: once per opened film, the first time it starts playing on a fresh open. Not on a player
/// taken back from the mini player, not after a source switch or a return from the background (the film already
/// played once), and not when the Settings switch is off.
public struct AdvisoryGate: Equatable, Sendable {
    public private(set) var armed = false
    public private(set) var consumed = false

    public init() {}

    /// The player screen appeared: `fresh` is true when it starts this film now (false: taken back running).
    public mutating func opened(fresh: Bool) {
        armed = fresh && !consumed
    }

    /// The film reached .playing: true exactly once, on the first time after a fresh open, when allowed.
    public mutating func playing(enabled: Bool) -> Bool {
        guard armed, !consumed else { return false }
        consumed = true
        armed = false
        return enabled
    }
}
