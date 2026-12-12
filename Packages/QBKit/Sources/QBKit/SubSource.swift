import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// QBB2-16: SubSource (subsource.net), the largest Arabic subtitle catalogue, asked first; OpenSubtitles v3 (the
// Stremio add-on) stays as the fallback. Verified live on 2026-12-07 against https://api.subsource.net/api/v1:
//   GET /movies/search?searchType=imdb&imdb=tt…   (or searchType=text&q=…)  → data[] {movieId, title,
//       alternateTitle, type "movie"/"tvseries", releaseYear, imdbId, season, subtitleCount}; a series has one
//       entry per season (season 0 = "unsorted").
//   GET /subtitles?movieId=…&language=arabic,english,turkish&limit=100 → data[] {subtitleId, language,
//       releaseInfo[], files, downloads, hearingImpaired, …}; many entries are season packs (one zip, many files).
//   GET /subtitles/{id}/download → a zip.
//   Header X-API-Key: his own key (entered in إضافاتي, kept in the Keychain; never in the app or the repo).
//   Limits: 60 a minute, 1,800 an hour, 7,200 a day (X-Ratelimit-* headers).
// Only listing happens on its own; a file is downloaded when he picks it or when the automatic pick turns it on,
// and a downloaded file is kept on the phone.

/// Reads season and episode numbers out of release names and subtitle file names ("The.Pit.S04E299-427",
/// "Kuruluş Osman 50. Bölüm", "Çukur S04 EP 01", "[HerokuSubs] Kuruluş Osman - 01", "1x05", "الحلقة 12").
public enum SubtitleEpisode {
    public struct Info: Equatable, Sendable {
        public var season: Int?
        public var episodes: ClosedRange<Int>?
        public var complete = false
    }

    /// Audit 8: no `try!`. The patterns are constants (a test checks each one compiles); a pattern that failed
    /// would only switch its rule off, never stop the app.
    static func regex(_ p: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }

    static let sxe = regex(#"(?<![a-z0-9])s(\d{1,2})[ ._-]*(?:ep?|e)[ ._-]*(\d{1,4})(?:[ ._]*[-–~][ ._]*(?:ep?|e)?[ ._]*(\d{1,4}))?"#)
    static let nx = regex(#"(?<![a-z0-9])(\d{1,2})x(\d{1,3})(?![0-9])"#)
    static let seasonOnly = regex(#"(?<![a-z0-9])(?:s|season[ ._]?|sezon[ ._]?|الموسم[ ._]?)(\d{1,2})(?![0-9])"#)
    static let episodeWords = regex(#"(?:(?<![a-z0-9])(?:ep|episode|e)[ ._-]*(\d{1,4})(?![0-9])|(\d{1,4})[ .]*\.?[ ]*b[oö]l[uü]m|b[oö]l[uü]m[ ._]*(\d{1,4})|الحلقة[ ._]*(\d{1,4}))"#)
    static let dashNumber = regex(#"\s-\s(\d{1,4})(?![0-9p])"#)

    private static func groups(_ m: NSTextCheckingResult, in s: String) -> [Int?] {
        (1..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: s) else { return nil }
            return Int(s[r])
        }
    }

    public static func info(_ name: String) -> Info {
        let s = name
        let all = NSRange(s.startIndex..., in: s)
        var out = Info()
        let low = s.lowercased()
        out.complete = low.contains("complete") || low.contains("كامل")
        if let m = sxe?.firstMatch(in: s, range: all) {
            let g = groups(m, in: s)
            out.season = g[0]
            if let a = g[1] { out.episodes = a...max(a, g[2] ?? a) }
            return out
        }
        if let m = nx?.firstMatch(in: s, range: all) {
            let g = groups(m, in: s)
            out.season = g[0]
            if let e = g[1] { out.episodes = e...e }
            return out
        }
        if let m = seasonOnly?.firstMatch(in: s, range: all) { out.season = groups(m, in: s)[0] }
        if let m = episodeWords?.firstMatch(in: s, range: all), let e = groups(m, in: s).compactMap({ $0 }).first {
            out.episodes = e...e
        } else if let m = dashNumber?.firstMatch(in: s, range: all), let e = groups(m, in: s)[0] {
            out.episodes = e...e
        }
        return out
    }

    public enum Match: Int, Comparable, Sendable {
        /// Names this very episode.
        case exact = 0
        /// A pack of the season (or a range holding the episode).
        case pack
        /// Names nothing (could be anything of the title).
        case unknown
        /// Names another season or episode.
        case other

        public static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    /// How well one name fits the episode. `absolute`: the episode counted from the first one of the series (many
    /// Turkish releases number them that way: "50. Bölüm").
    public static func match(_ name: String, season: Int, episode: Int, absolute: Int? = nil) -> Match {
        let i = info(name)
        if let sn = i.season, sn != season {
            // "S02E50" for the 50th episode counted from the start still names it.
            if let r = i.episodes, let a = absolute, r == a...a { return .exact }
            return .other
        }
        if let r = i.episodes {
            if r.lowerBound == r.upperBound {
                if r.lowerBound == episode { return .exact }
                if let a = absolute, r.lowerBound == a { return .exact }
                return .other
            }
            if r.contains(episode) || absolute.map(r.contains) == true { return .pack }
            return .other
        }
        if i.season != nil || i.complete { return .pack }
        return .unknown
    }

    /// The best of several names (a release lists several).
    public static func match(_ names: [String], season: Int, episode: Int, absolute: Int? = nil) -> Match {
        names.map { match($0, season: season, episode: episode, absolute: absolute) }.min() ?? .unknown
    }

    public static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "vtt"]

    /// The file in a zip for this episode (nil = films, or the only subtitle file): the exact episode first, then
    /// the absolute number, then the only file when there is one. nil when the pack does not hold it.
    public static func pickFile(_ names: [String], season: Int?, episode: Int?, absolute: Int? = nil) -> Int? {
        let subs = names.indices.filter { i in
            let ext = (names[i] as NSString).pathExtension.lowercased()
            return subtitleExtensions.contains(ext) && !names[i].hasPrefix("__MACOSX")
        }
        guard !subs.isEmpty else { return nil }
        guard let s = season, let e = episode else {
            // A film: the largest-looking name is not knowable here; the first subtitle file.
            return subs.first
        }
        let base = names.map { ($0 as NSString).lastPathComponent }
        if let i = subs.first(where: { match(base[$0], season: s, episode: e, absolute: absolute) == .exact }) { return i }
        if subs.count == 1, match(base[subs[0]], season: s, episode: e, absolute: absolute) != .other { return subs[0] }
        return nil
    }
}

public enum SubSource {
    public static let providerID = "subsource"
    public static let name = "SubSource"
    public static let base = URL(string: "https://api.subsource.net/api/v1")!
    /// The made-up link a SubSource file carries in the player's list (downloaded only when picked):
    /// qbsub://subsource/<subtitleId>?s=<season>&e=<episode>&a=<absolute>.
    public static let scheme = "qbsub"

    public struct Movie: Decodable, Sendable, Equatable {
        public let movieId: Int
        public let title: String?
        public let alternateTitle: String?
        public let type: String?
        public let releaseYear: Int?
        public let imdbId: String?
        public let season: Int?
        public let subtitleCount: Int?
    }

    public struct Sub: Decodable, Sendable, Equatable {
        public let subtitleId: Int
        public let language: String?
        public let releaseInfo: [String]?
        public let files: Int?
        public let downloads: Int?
        public let hearingImpaired: Bool?
    }

    struct Page<T: Decodable>: Decodable {
        let data: [T]?
    }

    public static func decodeMovies(_ data: Data) -> [Movie] {
        (try? JSONDecoder().decode(Page<Movie>.self, from: data))?.data ?? []
    }

    public static func decodeSubs(_ data: Data) -> [Sub] {
        (try? JSONDecoder().decode(Page<Sub>.self, from: data))?.data ?? []
    }

    /// SubSource's language words ("arabic", "farsi_persian", "brazilian_portuguese") → ISO 639-1.
    public static func languageCode(_ word: String) -> String? {
        let w = word.lowercased()
        let special: [String: String] = ["farsi_persian": "fa", "brazilian_portuguese": "pt", "chinese_bg_code": "zh",
                                         "big_5_code": "zh", "kurdish": "ku", "serbian": "sr", "bosnian": "bs",
                                         "norwegian": "no", "malay": "ms", "swahili": "sw", "tagalog": "tl"]
        if let c = special[w] { return c }
        return TrackName.languageCode(w) ?? TrackName.languageCode(w.replacingOccurrences(of: "_", with: " "))
    }

    /// ISO codes → SubSource's words ("ar" → "arabic").
    public static func languageWord(_ code: String) -> String? {
        let map = ["ar": "arabic", "en": "english", "tr": "turkish", "fr": "french", "es": "spanish", "fa": "farsi_persian",
                   "de": "german", "it": "italian", "ru": "russian", "id": "indonesian", "ms": "malay", "ur": "urdu",
                   "hi": "hindi", "pt": "portuguese", "nl": "dutch", "pl": "polish", "ku": "kurdish"]
        return map[code.lowercased()]
    }

    /// Lowercased letters and digits only, Turkish letters and accents folded ("Çukur" → "cukur").
    public static func fold(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The SubSource entries to list for this title: for a film the entry itself; for a series the entry of this
    /// season, plus the "unsorted" ones (season 0 / none) that hold files too, at most `limit` in all.
    public static func entries(_ found: [Movie], kind: MediaKind, season: Int?, limit: Int = 2) -> [Movie] {
        if kind == .movie { return Array(found.filter { $0.type != "tvseries" }.prefix(1)) }
        let series = found.filter { $0.type != "movie" }
        var out = series.filter { $0.season == season && (season != nil) }
        let unsorted = series.filter { ($0.season ?? 0) == 0 && ($0.subtitleCount ?? 1) > 0 }
        out += unsorted
        return Array(out.prefix(limit))
    }

    /// Text-search hits that are this title: same kind, the year within one (when known), and the title or the other
    /// title equal to one of `titles` (folded), else containing it.
    public static func sameTitle(_ found: [Movie], titles: [String], year: Int?, kind: MediaKind) -> [Movie] {
        let wanted = titles.map(fold).filter { $0.count >= 2 }
        let typed = found.filter { kind == .movie ? $0.type != "tvseries" : $0.type != "movie" }
        let dated = typed.filter { m in
            guard let y = year, let r = m.releaseYear else { return true }
            return abs(r - y) <= 1
        }
        func names(_ m: Movie) -> [String] { [m.title, m.alternateTitle].compactMap { $0 }.map(fold) }
        let exact = dated.filter { m in names(m).contains { wanted.contains($0) } }
        if !exact.isEmpty {
            // One title (its seasons share the IMDb id).
            let id = exact.first?.imdbId
            return id == nil ? exact : dated.filter { $0.imdbId == id }
        }
        return dated.filter { m in names(m).contains { n in wanted.contains { n.contains($0) || $0.contains(n) } } }
    }

    /// The made-up link of one file.
    public static func link(_ id: Int, season: Int?, episode: Int?, absolute: Int?) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = providerID
        c.path = "/\(id)"
        var q: [URLQueryItem] = []
        if let season { q.append(URLQueryItem(name: "s", value: "\(season)")) }
        if let episode { q.append(URLQueryItem(name: "e", value: "\(episode)")) }
        if let absolute { q.append(URLQueryItem(name: "a", value: "\(absolute)")) }
        c.queryItems = q.isEmpty ? nil : q
        return c.url!
    }

    /// The parts of a made-up link (nil for any other link).
    public static func parse(_ url: URL) -> (id: Int, season: Int?, episode: Int?, absolute: Int?)? {
        guard url.scheme == scheme, url.host == providerID,
              let id = Int(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) else { return nil }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ n: String) -> Int? { q.first { $0.name == n }?.value.flatMap(Int.init) }
        return (id, v("s"), v("e"), v("a"))
    }

    /// The files of a list for this episode, best first: exact episode, then packs, then files naming nothing;
    /// files naming another episode are left out. Inside each class: the most downloaded first.
    public static func rank(_ subs: [Sub], season: Int?, episode: Int?, absolute: Int?) -> [Sub] {
        guard let s = season, let e = episode else {
            return subs.sorted { ($0.downloads ?? 0) > ($1.downloads ?? 0) }
        }
        let scored = subs.map { ($0, SubtitleEpisode.match($0.releaseInfo ?? [], season: s, episode: e, absolute: absolute)) }
        return scored.filter { $0.1 != .other }
            .sorted { a, b in a.1 != b.1 ? a.1 < b.1 : (a.0.downloads ?? 0) > (b.0.downloads ?? 0) }
            .map(\.0)
    }

    /// The list as the player's subtitle files (made-up links, ISO codes).
    public static func subtitles(_ subs: [Sub], season: Int?, episode: Int?, absolute: Int?) -> [AddonSubtitle] {
        subs.compactMap { s in
            guard let code = s.language.flatMap(languageCode) else { return nil }
            return AddonSubtitle(url: link(s.subtitleId, season: season, episode: episode, absolute: absolute), lang: code,
                                 addonID: providerID, addonName: name, release: s.releaseInfo?.first)
        }
    }

    public enum Failure: Error, Equatable { case noKey, badKey, rateLimited, unreachable, notFound, noFileForEpisode }
}

/// QBB2-16: at most `perMinute` requests a minute to one provider (SubSource allows 60).
public actor RequestGate {
    private var times: [Double] = []
    private let perMinute: Int
    public init(perMinute: Int) { self.perMinute = perMinute }

    /// Waits for a slot, then takes it.
    public func take() async {
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            times = times.filter { now - $0 < 60 }
            if times.count < perMinute { times.append(now); return }
            let wait = 60 - (now - (times.first ?? now)) + 0.05
            try? await Task.sleep(nanoseconds: UInt64(max(0.05, wait) * 1_000_000_000))
        }
    }
}

/// QBB2-16: SubSource over the network. The key is his own, given by the app (Keychain).
public struct SubSourceClient: Sendable {
    public let key: String
    public let session: URLSession
    public static let gate = RequestGate(perMinute: 50)

    public init(key: String, session: URLSession = .shared) {
        self.key = key
        self.session = session
    }

    private func get(_ path: String, _ query: [URLQueryItem], timeout: TimeInterval = 12) async throws -> Data {
        guard !key.isEmpty else { throw SubSource.Failure.noKey }
        // Audit 8: no force-unwrap; a link that cannot be built is reported as unreachable.
        guard var c = URLComponents(url: SubSource.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { throw SubSource.Failure.unreachable }
        c.queryItems = query.isEmpty ? nil : query
        guard let url = c.url else { throw SubSource.Failure.unreachable }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        await Self.gate.take()
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) } catch { throw SubSource.Failure.unreachable }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401, 403: throw SubSource.Failure.badKey
        case 404: throw SubSource.Failure.notFound
        case 429: throw SubSource.Failure.rateLimited
        default: throw SubSource.Failure.unreachable
        }
    }

    /// One cheap call that tells whether the key works (for إضافاتي's connect button).
    public func check() async throws {
        _ = try await get("movies/search", [URLQueryItem(name: "searchType", value: "imdb"), URLQueryItem(name: "imdb", value: "tt0111161")])
    }

    public func search(imdb: String) async throws -> [SubSource.Movie] {
        SubSource.decodeMovies(try await get("movies/search", [URLQueryItem(name: "searchType", value: "imdb"),
                                                               URLQueryItem(name: "imdb", value: imdb)]))
    }

    public func search(text: String) async throws -> [SubSource.Movie] {
        SubSource.decodeMovies(try await get("movies/search", [URLQueryItem(name: "searchType", value: "text"),
                                                               URLQueryItem(name: "q", value: text)]))
    }

    public func list(movieId: Int, languages: [String]) async throws -> [SubSource.Sub] {
        var q = [URLQueryItem(name: "movieId", value: "\(movieId)"), URLQueryItem(name: "limit", value: "100")]
        let words = languages.compactMap(SubSource.languageWord)
        if !words.isEmpty { q.append(URLQueryItem(name: "language", value: words.joined(separator: ","))) }
        return SubSource.decodeSubs(try await get("subtitles", q))
    }

    public func download(_ id: Int) async throws -> Data {
        try await get("subtitles/\(id)/download", [], timeout: 25)
    }

    /// The title's entries: by IMDb id first, then by its titles and year (original Turkish title, English title).
    public func titleEntries(imdb: String?, titles: [String], year: Int?, kind: MediaKind) async throws -> [SubSource.Movie] {
        if let imdb, imdb.hasPrefix("tt") {
            let byID = try await search(imdb: imdb)
            if !byID.isEmpty { return byID }
        }
        var seen = Set<String>()
        for t in titles where seen.insert(SubSource.fold(t)).inserted && SubSource.fold(t).count >= 2 {
            let hits = SubSource.sameTitle(try await search(text: t), titles: titles, year: year, kind: kind)
            if !hits.isEmpty { return hits }
        }
        return []
    }

    /// Every file for this film or episode in these languages, best first (list calls only: nothing downloaded).
    public func find(imdb: String?, titles: [String], year: Int?, kind: MediaKind, season: Int?, episode: Int?,
                     absolute: Int?, languages: [String]) async throws -> [AddonSubtitle] {
        let entries = SubSource.entries(try await titleEntries(imdb: imdb, titles: titles, year: year, kind: kind),
                                        kind: kind, season: season)
        var subs: [SubSource.Sub] = []
        var ids = Set<Int>()
        for e in entries {
            for s in try await list(movieId: e.movieId, languages: languages) where ids.insert(s.subtitleId).inserted { subs.append(s) }
        }
        return SubSource.subtitles(SubSource.rank(subs, season: season, episode: episode, absolute: absolute),
                                   season: season, episode: episode, absolute: absolute)
    }

    /// The text of one file: downloaded, unzipped, the episode's file picked from a season pack.
    public func fetchText(_ link: URL) async throws -> (name: String, data: Data) {
        guard let p = SubSource.parse(link) else { throw SubSource.Failure.notFound }
        let zip = try await download(p.id)
        return try SubSourceClient.unpack(zip, season: p.season, episode: p.episode, absolute: p.absolute)
    }

    /// The subtitle file out of a download (a zip, or sometimes the file itself).
    public static func unpack(_ data: Data, season: Int?, episode: Int?, absolute: Int?) throws -> (name: String, data: Data) {
        guard data.count > 4, data.starts(with: [0x50, 0x4B, 0x03, 0x04]) else { return ("subtitle.srt", data) }
        let entries = try ZipReader.entries(data)
        guard let i = SubtitleEpisode.pickFile(entries.map(\.name), season: season, episode: episode, absolute: absolute) else {
            throw SubSource.Failure.noFileForEpisode
        }
        return (entries[i].name, try ZipReader.read(entries[i], in: data))
    }
}

/// QBB2-16: subtitle lists and files kept on the phone, per title / episode / language:
/// <root>/<movie|tv>-<tmdb>[-s<S>-e<E>]/index-<provider>.json (the list, 7 days) and <lang>/<provider>-<id>.<ext>
/// (the file, until iOS clears the caches). A replay or a resume asks nothing again.
public struct SubtitleDiskCache: Sendable {
    public let root: URL
    public static let listFreshFor: TimeInterval = 7 * 24 * 3600

    public init(root: URL) { self.root = root }

    public func folder(kind: MediaKind, tmdb: Int, season: Int?, episode: Int?) -> URL {
        var name = "\(kind == .movie ? "movie" : "tv")-\(tmdb)"
        if let s = season, let e = episode { name += "-s\(s)-e\(e)" }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    struct Saved: Codable {
        let at: Double
        let items: [Item]
        struct Item: Codable { let url: String; let lang: String; let addonID: String; let addonName: String; var release: String? = nil }
    }

    public func saveList(_ list: [AddonSubtitle], provider: String, in folder: URL, now: Date = Date()) {
        let s = Saved(at: now.timeIntervalSince1970, items: list.map {
            Saved.Item(url: $0.url.absoluteString, lang: $0.lang, addonID: $0.addonID, addonName: $0.addonName, release: $0.release)
        })
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("index-\(provider).json"), options: .atomic)
    }

    /// The saved list while fresh (nil when missing or older than 7 days).
    public func list(provider: String, in folder: URL, now: Date = Date()) -> [AddonSubtitle]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("index-\(provider).json")),
              let s = try? JSONDecoder().decode(Saved.self, from: data),
              now.timeIntervalSince1970 - s.at < Self.listFreshFor else { return nil }
        return s.items.compactMap { i in
            URL(string: i.url).map { AddonSubtitle(url: $0, lang: i.lang, addonID: i.addonID, addonName: i.addonName, release: i.release) }
        }
    }

    public func fileURL(_ id: String, provider: String, lang: String, ext: String, in folder: URL) -> URL {
        folder.appendingPathComponent(lang.isEmpty ? "und" : lang, isDirectory: true)
            .appendingPathComponent("\(provider)-\(id).\(ext.isEmpty ? "srt" : ext)")
    }

    /// A file saved before for this id (any extension).
    public func savedFile(_ id: String, provider: String, lang: String, in folder: URL) -> URL? {
        let dir = folder.appendingPathComponent(lang.isEmpty ? "und" : lang, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.first { $0.hasPrefix("\(provider)-\(id).") }.map { dir.appendingPathComponent($0) }
    }

    @discardableResult
    public func saveFile(_ data: Data, id: String, provider: String, lang: String, ext: String, in folder: URL) -> URL? {
        let url = fileURL(id, provider: provider, lang: lang, ext: ext, in: folder)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }
}
