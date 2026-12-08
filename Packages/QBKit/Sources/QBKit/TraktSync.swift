import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// QBB2-27 (item 68): Trakt watch-state sync with HIS OWN Trakt app (client id and secret he creates at
/// trakt.tv/oauth/applications; nothing is built into the app). Device sign-in, then: pull what Trakt says he watched
/// (films and episodes) and mark it here, push what he finished here that Trakt does not have. Never removes anything
/// on either side. IMDb has no public watch-state API, so it is not part of this.
public enum Trakt {
    public static let base = "https://api.trakt.tv"
    public static let redirect = "urn:ietf:wg:oauth:2.0:oob"

    public struct DeviceCode: Decodable, Equatable, Sendable {
        public let device_code: String
        public let user_code: String
        public let verification_url: String
        public let expires_in: Int
        public let interval: Int
    }

    public struct Token: Codable, Equatable, Sendable {
        public let access_token: String
        public let refresh_token: String
        public let expires_in: Int
        public let created_at: Int

        public init(access_token: String, refresh_token: String, expires_in: Int, created_at: Int) {
            self.access_token = access_token; self.refresh_token = refresh_token
            self.expires_in = expires_in; self.created_at = created_at
        }

        public var expiresAt: Date { Date(timeIntervalSince1970: TimeInterval(created_at + expires_in)) }
        /// Refreshed a day before it runs out.
        public func needsRefresh(now: Date = Date()) -> Bool { expiresAt.timeIntervalSince(now) < 86_400 }
    }

    public enum Poll: Equatable, Sendable {
        case token(Token), pending, slowDown, denied, expired, failed(Int)
    }

    /// The answer to POST /oauth/device/token (Trakt's codes: 400 waiting, 429 too fast, 418 denied, 410/404 expired).
    public static func poll(status: Int, data: Data) -> Poll {
        switch status {
        case 200:
            if let t = try? JSONDecoder().decode(Token.self, from: data) { return .token(t) }
            return .failed(status)
        case 400: return .pending
        case 429: return .slowDown
        case 418: return .denied
        case 404, 409, 410: return .expired
        default: return .failed(status)
        }
    }

    // MARK: requests (the key and token go only in headers, never in a URL or a log)

    public static func request(_ path: String, method: String = "GET", clientID: String, token: String? = nil,
                               body: Data? = nil) -> URLRequest? {
        guard let url = URL(string: base + path) else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("2", forHTTPHeaderField: "trakt-api-version")
        r.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        r.httpBody = body
        return r
    }

    public static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    // MARK: what Trakt says he watched

    public struct WatchedMovie: Equatable, Sendable {
        public let tmdbID: Int
        public let title: String
        public let year: Int?
        public let at: Date?
    }

    public struct WatchedEpisode: Equatable, Sendable {
        public let showTmdbID: Int
        public let showTitle: String
        public let season: Int
        public let episode: Int
        public let at: Date?

        public var key: PlaybackKey { PlaybackKey(tmdbID: showTmdbID, kind: .tv, season: season, episode: episode) }
    }

    private struct IDs: Decodable { let tmdb: Int? }
    private struct Item: Decodable { let title: String?; let year: Int?; let ids: IDs? }

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func stamp(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    /// GET /sync/watched/movies. Films with no TMDB id are skipped.
    public static func watchedMovies(_ data: Data) -> [WatchedMovie] {
        struct Row: Decodable { let last_watched_at: String?; let movie: Item? }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.compactMap { r in
            guard let m = r.movie, let id = m.ids?.tmdb else { return nil }
            return WatchedMovie(tmdbID: id, title: m.title ?? "", year: m.year, at: date(r.last_watched_at))
        }
    }

    /// GET /sync/watched/shows: one entry per watched episode. Shows with no TMDB id are skipped.
    public static func watchedEpisodes(_ data: Data) -> [WatchedEpisode] {
        struct Ep: Decodable { let number: Int?; let last_watched_at: String? }
        struct Season: Decodable { let number: Int?; let episodes: [Ep]? }
        struct Row: Decodable { let show: Item?; let seasons: [Season]? }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        var out: [WatchedEpisode] = []
        for r in rows {
            guard let s = r.show, let id = s.ids?.tmdb else { continue }
            for season in r.seasons ?? [] {
                guard let sn = season.number else { continue }
                for ep in season.episodes ?? [] {
                    guard let en = ep.number else { continue }
                    out.append(WatchedEpisode(showTmdbID: id, showTitle: s.title ?? "", season: sn, episode: en,
                                              at: date(ep.last_watched_at)))
                }
            }
        }
        return out
    }

    // MARK: what to send

    /// Finished films and episodes here that are not on Trakt yet (not pulled from it, not sent before). A series
    /// marked as a whole is not sent (Trakt needs the episodes).
    public static func toPush(_ history: WatchHistory, synced: Set<String>) -> [WatchHistory.Entry] {
        var seen = Set<String>()
        return history.entries.filter { e in
            guard e.finished, !synced.contains(e.key.id) else { return false }
            if e.item.kind == .tv && (e.season == nil || e.episode == nil) { return false }
            return seen.insert(e.key.id).inserted
        }
    }

    /// The body of POST /sync/history.
    public static func historyBody(_ entries: [WatchHistory.Entry]) -> Data {
        var movies: [[String: Any]] = []
        var shows: [Int: [Int: [[String: Any]]]] = [:]
        for e in entries {
            let at = stamp(e.updated)
            if e.item.kind == .movie {
                movies.append(["watched_at": at, "ids": ["tmdb": e.item.tmdbID]])
            } else if let s = e.season, let n = e.episode {
                shows[e.item.tmdbID, default: [:]][s, default: []].append(["number": n, "watched_at": at])
            }
        }
        let showList: [[String: Any]] = shows.keys.sorted().map { id in
            let seasons: [[String: Any]] = (shows[id] ?? [:]).keys.sorted().map { s in
                ["number": s, "episodes": (shows[id]?[s] ?? []).sorted { ($0["number"] as? Int ?? 0) < ($1["number"] as? Int ?? 0) }]
            }
            return ["ids": ["tmdb": id], "seasons": seasons]
        }
        return json(["movies": movies, "shows": showList])
    }

    /// Pulled films and episodes not yet watched here (the ones to mark).
    public static func newMovies(_ pulled: [WatchedMovie], history: WatchHistory) -> [WatchedMovie] {
        var seen = Set<Int>()
        return pulled.filter { m in
            let item = MediaItem(tmdbID: m.tmdbID, kind: .movie, title: m.title)
            return seen.insert(m.tmdbID).inserted && !history.isWatched(item)
        }
    }

    public static func newEpisodes(_ pulled: [WatchedEpisode], history: WatchHistory) -> [WatchedEpisode] {
        var seen = Set<String>()
        return pulled.filter { e in seen.insert(e.key.id).inserted && !history.isWatched(key: e.key) }
    }
}
