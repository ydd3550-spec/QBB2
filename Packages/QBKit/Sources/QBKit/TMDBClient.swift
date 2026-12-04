import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum TMDBError: Error, Equatable, Sendable {
    case missingKey
    case http(Int)
    case decoding
    case offline
}

/// One TMDB request: a path plus query (never the API key).
public struct Endpoint: Hashable, Sendable {
    public let path: String
    public let query: [String: String]
    public init(_ path: String, _ query: [String: String] = [:]) {
        self.path = path.hasPrefix("/") ? String(path.dropFirst()) : path
        self.query = query
    }
}

/// TMDB client with cache-first reads.
/// - `cachedX` reads only the cache (any age) and returns at once: used to paint the screen instantly.
/// - `x(…, maxAge:)` returns the cached copy when it is younger than `maxAge`, otherwise asks the network;
///   if the network fails, an older cached copy is returned instead of an error.
public final class TMDBClient: @unchecked Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)

    public let language: String   // "ar-SA"
    public let region: String     // "SA"
    private let apiKey: String
    private let cache: ResponseCache
    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private var inflight: [String: Task<Data, Error>] = [:]
    private let lock = NSLock()

    public init(apiKey: String, language: String = "ar-SA", region: String = "SA", cache: ResponseCache,
                fetch: Fetch? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.language = language
        self.region = region.uppercased()
        self.cache = cache
        self.now = now
        self.fetch = fetch ?? TMDBClient.urlSessionFetch
    }

    public var hasKey: Bool { !apiKey.isEmpty }
    /// "ar" from "ar-SA"
    public var languageCode: String { String(language.prefix(2)).lowercased() }

    // MARK: URLs

    /// Cache key: path + sorted query including the language, never the API key.
    public func cacheKey(_ e: Endpoint) -> String {
        var q = e.query
        if q["language"] == nil { q["language"] = language }
        let items = q.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return e.path + "?" + items
    }

    public func url(_ e: Endpoint) -> URL? {
        var parts = URLComponents(string: "https://api.themoviedb.org/3/" + e.path)
        var q = e.query
        if q["language"] == nil { q["language"] = language }
        q["api_key"] = apiKey
        parts?.queryItems = q.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts?.url
    }

    // MARK: raw data

    public func cachedData(_ e: Endpoint) -> ResponseCache.Entry? {
        cache.entry(for: cacheKey(e))
    }

    public func data(_ e: Endpoint, maxAge: TimeInterval) async throws -> Data {
        let key = cacheKey(e)
        let cached = cache.entry(for: key)
        if let cached, now().timeIntervalSince(cached.date) < maxAge { return cached.data }
        do {
            return try await network(e, key: key)
        } catch {
            if let cached { return cached.data }
            throw error
        }
    }

    private func network(_ e: Endpoint, key: String) async throws -> Data {
        guard hasKey else { throw TMDBError.missingKey }
        guard let url = url(e) else { throw TMDBError.http(0) }
        let fetch = self.fetch, cache = self.cache, now = self.now
        let task = sharedTask(for: key) {
            Task {
                var request = URLRequest(url: url, timeoutInterval: 10)
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, status) = try await fetch(request)
                guard (200..<300).contains(status) else { throw TMDBError.http(status) }
                cache.store(data, for: key, date: now())
                return data
            }
        }
        defer { finish(key) }
        return try await task.value
    }

    /// One running request per cache key: callers asking for the same thing share it.
    private func sharedTask(for key: String, make: () -> Task<Data, Error>) -> Task<Data, Error> {
        lock.lock(); defer { lock.unlock() }
        if let running = inflight[key] { return running }
        let t = make()
        inflight[key] = t
        return t
    }

    private func finish(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        inflight[key] = nil
    }

    static let urlSessionFetch: Fetch = { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw TMDBError.offline
        }
    }

    // MARK: decoding helpers

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw TMDBError.decoding }
    }

    public static func items(from data: Data, kind: MediaKind?) throws -> [MediaItem] {
        let page = try decode(RawPage.self, data)
        var seen = Set<String>()
        return (page.results ?? []).compactMap { $0.item(fallbackKind: kind) }.filter { seen.insert($0.id).inserted }
    }

    public static func totalPages(from data: Data) -> Int {
        (try? JSONDecoder().decode(RawPage.self, from: data))?.total_pages ?? 1
    }

    // MARK: lists

    public func cachedItems(_ e: Endpoint, kind: MediaKind?) -> [MediaItem]? {
        guard let entry = cachedData(e), let items = try? Self.items(from: entry.data, kind: kind) else { return nil }
        guard Self.needsEnglish(items, endpoint: e), let en = cachedData(Self.englishEndpoint(e)),
              let english = try? Self.items(from: en.data, kind: kind) else { return items }
        return Self.withEnglishTitles(items, english: english)
    }

    public func items(_ e: Endpoint, kind: MediaKind?, maxAge: TimeInterval) async throws -> [MediaItem] {
        await englishFilled(try Self.items(from: try await data(e, maxAge: maxAge), kind: kind), endpoint: e, kind: kind, maxAge: maxAge)
    }

    // MARK: titles: Arabic, else English (never French, Korean and so on)

    /// A title shown in neither Arabic nor English: TMDB has no Arabic title and fell back to the original one.
    public static func wantsEnglish(_ item: MediaItem) -> Bool {
        guard !SmartSearch.hasArabic(item.title) else { return false }
        let lang = item.originalLanguage ?? ""
        return lang != "en" && lang != "ar"
    }

    static func needsEnglish(_ items: [MediaItem], endpoint e: Endpoint) -> Bool {
        e.query["language"] == nil && items.contains(where: wantsEnglish)
    }

    static func englishEndpoint(_ e: Endpoint) -> Endpoint {
        var q = e.query
        q["language"] = "en-US"
        return Endpoint(e.path, q)
    }

    /// Titles TMDB only has in the original language get their English title from the same list in English.
    public static func withEnglishTitles(_ items: [MediaItem], english: [MediaItem]) -> [MediaItem] {
        var titles: [String: String] = [:]
        for i in english where !i.title.isEmpty { titles[i.id] = i.title }
        return items.map { i in
            guard wantsEnglish(i), let t = titles[i.id], t != i.title else { return i }
            return i.renamed(t)
        }
    }

    /// One extra request (cached like any other) only when a list has such titles; a failure keeps the list as is.
    func englishFilled(_ items: [MediaItem], endpoint e: Endpoint, kind: MediaKind?, maxAge: TimeInterval) async -> [MediaItem] {
        guard Self.needsEnglish(items, endpoint: e) else { return items }
        guard let d = try? await data(Self.englishEndpoint(e), maxAge: maxAge),
              let english = try? Self.items(from: d, kind: kind) else { return items }
        return Self.withEnglishTitles(items, english: english)
    }

    /// Items plus the page count, for paged grids.
    public func page(_ e: Endpoint, kind: MediaKind?, maxAge: TimeInterval) async throws -> (items: [MediaItem], totalPages: Int) {
        let d = try await data(e, maxAge: maxAge)
        let items = await englishFilled(try Self.items(from: d, kind: kind), endpoint: e, kind: kind, maxAge: maxAge)
        return (items, Self.totalPages(from: d))
    }

    // MARK: details

    public func detailsEndpoint(_ kind: MediaKind, _ id: Int) -> Endpoint {
        Endpoint("\(kind.rawValue)/\(id)", [
            "append_to_response": "credits,recommendations,similar,videos,images,translations," + (kind == .movie ? "release_dates" : "content_ratings"),
            "include_image_language": "\(languageCode),en,null",
            "include_video_language": "\(languageCode),en,null"
        ])
    }

    public func cachedDetails(_ kind: MediaKind, _ id: Int) -> MediaDetails? {
        guard let entry = cachedData(detailsEndpoint(kind, id)) else { return nil }
        return try? details(from: entry.data, kind: kind)
    }

    public func details(_ kind: MediaKind, _ id: Int, maxAge: TimeInterval) async throws -> MediaDetails {
        try details(from: try await data(detailsEndpoint(kind, id), maxAge: maxAge), kind: kind)
    }

    public func details(from data: Data, kind: MediaKind) throws -> MediaDetails {
        let r = try Self.decode(RawDetails.self, data)
        guard let id = r.id else { throw TMDBError.decoding }
        let lang = languageCode
        let regionCode = String(language.split(separator: "-").last ?? "").uppercased()
        let variants: [TextVariant] = (r.translations?.translations ?? []).compactMap { t in
            guard let l = t.iso_639_1 else { return nil }
            return TextVariant(language: l, region: t.iso_3166_1 ?? "",
                               title: (kind == .movie ? t.data?.title : t.data?.name) ?? "",
                               overview: t.data?.overview ?? "")
        }
        let primaryTitle = (kind == .movie ? r.title : r.name) ?? ""
        let title = TextPicker.title(primary: primaryTitle, primaryLanguage: lang, variants: variants, language: lang,
                                     region: regionCode, originalLanguage: r.original_language)
        let story = TextPicker.overview(primary: r.overview ?? "", primaryLanguage: lang, variants: variants,
                                        language: lang, region: regionCode, originalLanguage: r.original_language)
        let item = MediaItem(tmdbID: id, kind: kind, title: title.text.isEmpty ? primaryTitle : title.text,
                             originalTitle: (kind == .movie ? r.original_title : r.original_name) ?? primaryTitle,
                             overview: story.text, posterPath: r.poster_path.nonEmpty, backdropPath: r.backdrop_path.nonEmpty,
                             date: (kind == .movie ? r.release_date : r.first_air_date).nonEmpty,
                             rating: r.vote_average ?? 0, voteCount: r.vote_count ?? 0,
                             genreIDs: (r.genres ?? []).compactMap(\.id), originalLanguage: r.original_language)
        RatingBook.shared.record(item, fromDetails: true)
        let cast: [CastMember] = (r.credits?.cast ?? []).prefix(20).compactMap { p in
            guard let pid = p.id, let name = p.name.nonEmpty else { return nil }
            return CastMember(id: pid, name: name, role: p.character ?? "", profilePath: p.profile_path.nonEmpty)
        }
        let directors: [String] = kind == .tv
            ? (r.created_by ?? []).compactMap { $0.name.nonEmpty }
            : (r.credits?.crew ?? []).filter { $0.job == "Director" }.compactMap { $0.name.nonEmpty }
        var similar = (r.recommendations?.results ?? []).compactMap { $0.item(fallbackKind: kind) }
        if similar.count < 6 { similar += (r.similar?.results ?? []).compactMap { $0.item(fallbackKind: kind) } }
        var seen = Set<String>()
        similar = similar.filter { $0.tmdbID != id && seen.insert($0.id).inserted }
        let trailerList = Self.trailers(r.videos?.results ?? [], language: lang)
        let trailer = trailerList.first
        let seasons: [SeasonSummary] = (r.seasons ?? []).compactMap { s in
            guard let n = s.season_number, (s.episode_count ?? 0) > 0 else { return nil }
            return SeasonSummary(number: n, name: s.name ?? "", episodeCount: s.episode_count ?? 0,
                                 posterPath: s.poster_path.nonEmpty, airDate: s.air_date.nonEmpty)
        }.sorted { a, b in (a.number == 0 ? Int.max : a.number) < (b.number == 0 ? Int.max : b.number) }
        return MediaDetails(item: item, overview: story.text, overviewLanguage: story.language,
                            tagline: (r.tagline ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                            genres: (r.genres ?? []).compactMap { $0.name.nonEmpty }.map(GenreName.display),
                            runtime: r.runtime ?? r.episode_run_time?.first,
                            seasonCount: r.number_of_seasons, episodeCount: r.number_of_episodes,
                            seasons: seasons, cast: cast, directors: Array(directors.prefix(3)),
                            similar: Array(similar.prefix(18)), trailerKey: trailer?.key,
                            logoPath: Self.logoPath(r.images?.logos ?? [], language: lang), status: r.status,
                            trailer: trailer, certification: Self.certification(r, region: region),
                            gallery: Self.gallery(r.images?.backdrops ?? []),
                            logos: Self.logos(r.images?.logos ?? [], language: lang),
                            cinemaDate: kind == .movie ? Self.cinemaDate(r) : nil,
                            trailerKeys: trailerList.prefix(6).map(\.key))
    }

    /// The website's cinemaDate: earliest theatrical (type 3) date in SA, else in the US, else the main release date.
    static func cinemaDate(_ r: RawDetails) -> String? {
        for code in ["SA", "US"] {
            let rel = r.release_dates?.results?.first(where: { $0.iso_3166_1 == code })?.release_dates ?? []
            let theatrical = rel.filter { $0.type == 3 }.compactMap { $0.release_date.nonEmpty }.map { String($0.prefix(10)) }.sorted()
            if let first = theatrical.first { return first }
        }
        return r.release_date.nonEmpty
    }

    /// The trailer to play: YouTube only; a real Trailer beats a Teaser beats anything else;
    /// app language first, then English; official first; then the highest resolution (2160, then 1080).
    public static func pickTrailer(_ videos: [Trailer], site: (Trailer) -> Bool = { _ in true }, language: String) -> Trailer? {
        rankTrailers(videos.filter(site), language: language).first
    }

    /// Every trailer, best first (same scoring as `pickTrailer`; equal scores keep TMDB's order). The trailer window
    /// tries the next one when YouTube refuses one (embedding blocked for that video).
    public static func rankTrailers(_ videos: [Trailer], language: String) -> [Trailer] {
        func score(_ v: Trailer) -> Int {
            var s = 0
            switch v.type {
            case "Trailer": s += 1000
            case "Teaser": s += 400
            default: s += 0
            }
            if v.language == language { s += 300 } else if v.language == "en" { s += 150 }
            if v.official { s += 60 }
            switch v.size ?? 0 {
            case 2160...: s += 30
            case 1440..<2160: s += 20
            case 1080..<1440: s += 15
            case 720..<1080: s += 5
            default: break
            }
            return s
        }
        return videos.enumerated()
            .sorted { a, b in
                let sa = score(a.element), sb = score(b.element)
                return sa != sb ? sa > sb : a.offset < b.offset
            }
            .map(\.element)
    }

    static func trailer(_ videos: [RawVideo], language: String) -> Trailer? {
        trailers(videos, language: language).first
    }

    static func trailers(_ videos: [RawVideo], language: String) -> [Trailer] {
        let list: [Trailer] = videos.compactMap { v in
            guard v.site == "YouTube", let key = v.key.nonEmpty else { return nil }
            return Trailer(key: key, language: v.iso_639_1, size: v.size, official: v.official ?? false, type: v.type ?? "")
        }
        return rankTrailers(list, language: language)
    }

    static func certification(_ r: RawDetails, region: String) -> String? {
        for code in [region, "US"] {
            if let c = r.release_dates?.results?.first(where: { $0.iso_3166_1 == code })?
                .release_dates?.compactMap({ $0.certification.nonEmpty }).first { return c }
            if let c = r.content_ratings?.results?.first(where: { $0.iso_3166_1 == code })?.rating.nonEmpty { return c }
        }
        return nil
    }

    /// Backdrops for the gallery: no-language (clean art) first, then by votes. At most 30.
    static func gallery(_ images: [RawImage]) -> [GalleryImage] {
        let list = images.compactMap { i -> (GalleryImage, Double)? in
            guard let p = i.file_path.nonEmpty else { return nil }
            return (GalleryImage(path: p, width: i.width ?? 1920, height: i.height ?? 1080, language: i.iso_639_1), i.vote_average ?? 0)
        }
        var seen = Set<String>()
        return list.sorted { a, b in
            let na = a.0.language == nil, nb = b.0.language == nil
            return na != nb ? na : a.1 > b.1
        }
        .map(\.0)
        .filter { seen.insert($0.path).inserted }
        .prefix(30).map { $0 }
    }

    static func logos(_ images: [RawImage], language: String) -> [GalleryImage] {
        let list = images.compactMap { i -> (GalleryImage, Double)? in
            guard let p = i.file_path.nonEmpty else { return nil }
            return (GalleryImage(path: p, width: i.width ?? 500, height: i.height ?? 160, language: i.iso_639_1), i.vote_average ?? 0)
        }
        func rank(_ g: GalleryImage) -> Int { g.language == language ? 0 : (g.language == "en" ? 1 : (g.language == nil ? 2 : 3)) }
        return list.sorted { rank($0.0) != rank($1.0) ? rank($0.0) < rank($1.0) : $0.1 > $1.1 }.map(\.0).prefix(8).map { $0 }
    }

    /// Logo art: app language first, then English, then any language-free logo.
    static func logoPath(_ logos: [RawImage], language: String) -> String? {
        for lang in [language, "en", nil] as [String?] {
            let match = logos.filter { $0.iso_639_1 == lang && $0.file_path.nonEmpty != nil }
            if let best = match.max(by: { ($0.vote_average ?? 0) < ($1.vote_average ?? 0) }) { return best.file_path }
        }
        return nil
    }

    // MARK: hero art

    public func artEndpoint(_ kind: MediaKind, _ id: Int) -> Endpoint {
        Endpoint("\(kind.rawValue)/\(id)/images", ["include_image_language": "\(languageCode),en,null"])
    }

    public func cachedArt(_ kind: MediaKind, _ id: Int) -> HeroArt? {
        guard let entry = cachedData(artEndpoint(kind, id)) else { return nil }
        return Self.art(from: entry.data, language: languageCode)
    }

    public func art(_ kind: MediaKind, _ id: Int) async -> HeroArt? {
        guard let d = try? await data(artEndpoint(kind, id), maxAge: 7 * 86_400) else { return nil }
        return Self.art(from: d, language: languageCode)
    }

    static func art(from data: Data, language: String) -> HeroArt? {
        guard let r = try? JSONDecoder().decode(RawImages.self, from: data) else { return nil }
        let textless = (r.posters ?? []).filter { $0.iso_639_1 == nil && $0.file_path.nonEmpty != nil }
            .max { ($0.vote_average ?? 0) < ($1.vote_average ?? 0) }?.file_path
        return HeroArt(logoPath: logoPath(r.logos ?? [], language: language), textlessPosterPath: textless)
    }

    // MARK: seasons

    public func seasonEndpoint(_ id: Int, _ season: Int, language: String? = nil) -> Endpoint {
        var q: [String: String] = [:]
        if let language { q["language"] = language }
        return Endpoint("tv/\(id)/season/\(season)", q)
    }

    public static func episodes(from data: Data, season: Int) throws -> [Episode] {
        let r = try decode(RawSeason.self, data)
        return (r.episodes ?? []).compactMap { e in
            guard let n = e.episode_number else { return nil }
            return Episode(id: e.id ?? (season * 10_000 + n), season: e.season_number ?? season, number: n,
                           name: (e.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                           overview: (e.overview ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                           stillPath: e.still_path.nonEmpty, runtime: e.runtime, airDate: e.air_date.nonEmpty)
        }
    }

    public func cachedEpisodes(_ id: Int, _ season: Int) -> [Episode]? {
        guard let main = cachedData(seasonEndpoint(id, season)), var eps = try? Self.episodes(from: main.data, season: season) else { return nil }
        if let en = cachedData(seasonEndpoint(id, season, language: "en-US")), let fill = try? Self.episodes(from: en.data, season: season) {
            eps = Self.fillMissing(eps, from: fill)
        }
        return eps
    }

    /// Episodes in the app language; empty stories (common for Arabic) are filled from English.
    public func episodes(_ id: Int, _ season: Int, maxAge: TimeInterval) async throws -> [Episode] {
        var eps = try Self.episodes(from: try await data(seasonEndpoint(id, season), maxAge: maxAge), season: season)
        if languageCode != "en", eps.contains(where: { $0.overview.isEmpty }),
           let d = try? await data(seasonEndpoint(id, season, language: "en-US"), maxAge: maxAge),
           let fill = try? Self.episodes(from: d, season: season) {
            eps = Self.fillMissing(eps, from: fill)
        }
        return eps
    }

    static func fillMissing(_ eps: [Episode], from other: [Episode]) -> [Episode] {
        let byNumber = Dictionary(other.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        return eps.map { e in
            guard let o = byNumber[e.number] else { return e }
            return Episode(id: e.id, season: e.season, number: e.number,
                           name: e.name.isEmpty ? o.name : e.name,
                           overview: e.overview.isEmpty ? o.overview : e.overview,
                           stillPath: e.stillPath ?? o.stillPath, runtime: e.runtime ?? o.runtime, airDate: e.airDate ?? o.airDate)
        }
    }

    // MARK: genres and platforms

    public func genresEndpoint(_ kind: MediaKind) -> Endpoint { Endpoint("genre/\(kind.rawValue)/list") }

    public static func genres(from data: Data) -> [Genre] {
        ((try? JSONDecoder().decode(RawGenreList.self, from: data))?.genres ?? []).compactMap { g in
            guard let id = g.id, let n = g.name.nonEmpty else { return nil }
            return Genre(id: id, name: GenreName.display(n))
        }
    }

    public func cachedGenres(_ kind: MediaKind) -> [Genre]? {
        cachedData(genresEndpoint(kind)).map { Self.genres(from: $0.data) }
    }

    public func genres(_ kind: MediaKind) async -> [Genre] {
        guard let d = try? await data(genresEndpoint(kind), maxAge: 7 * 86_400) else { return [] }
        return Self.genres(from: d)
    }

    public func platformsEndpoint(_ kind: MediaKind = .movie) -> Endpoint {
        Endpoint("watch/providers/\(kind.rawValue)", ["watch_region": region])
    }

    public static func platforms(from data: Data, region: String, limit: Int = 12) -> [Platform] {
        let r = (try? JSONDecoder().decode(RawProviders.self, from: data))?.results ?? []
        let list: [Platform] = r.compactMap { p in
            guard let id = p.provider_id, let n = p.provider_name.nonEmpty, p.logo_path.nonEmpty != nil else { return nil }
            return Platform(id: id, name: n, logoPath: p.logo_path, priority: p.display_priorities?[region] ?? p.display_priority ?? 999)
        }
        // Cleaned and de-duplicated before the limit, so a dropped duplicate never costs a real platform its place.
        return Array(PlatformList.unique(list.sorted { $0.priority < $1.priority }).prefix(limit))
    }

    public func cachedPlatforms() -> [Platform]? {
        cachedData(platformsEndpoint()).map { Self.platforms(from: $0.data, region: region) }
    }

    public func platforms(maxAge: TimeInterval) async throws -> [Platform] {
        Self.platforms(from: try await data(platformsEndpoint(), maxAge: maxAge), region: region)
    }

    // MARK: recommendations ("because you liked")

    public func recommendationsEndpoint(_ item: MediaItem) -> Endpoint {
        Endpoint("\(item.kind.rawValue)/\(item.tmdbID)/recommendations")
    }

    // MARK: people

    /// People in a search/multi (or search/person) page, most popular first.
    public static func people(from data: Data) -> [PersonHit] {
        guard let page = try? JSONDecoder().decode(RawPage.self, from: data) else { return [] }
        return (page.results ?? []).compactMap { r -> PersonHit? in
            guard r.media_type == "person" || (r.media_type == nil && r.known_for != nil),
                  let id = r.id, let name = r.name.nonEmpty else { return nil }
            let known = (r.known_for ?? []).compactMap { $0.item(fallbackKind: nil) }
            return PersonHit(id: id, name: name, profilePath: r.profile_path.nonEmpty, department: r.known_for_department,
                             popularity: r.popularity ?? 0, knownFor: known)
        }
        .sorted { $0.popularity > $1.popularity }
    }

    public func personEndpoint(_ id: Int) -> Endpoint {
        Endpoint("person/\(id)", ["append_to_response": "combined_credits,translations,images"])
    }

    public func cachedPerson(_ id: Int) -> PersonDetails? {
        guard let e = cachedData(personEndpoint(id)) else { return nil }
        return try? person(from: e.data)
    }

    public func person(_ id: Int, maxAge: TimeInterval) async throws -> PersonDetails {
        try person(from: try await data(personEndpoint(id), maxAge: maxAge))
    }

    /// Biography in the app language, else English, else any. Credits deduplicated, best known first.
    public func person(from data: Data) throws -> PersonDetails {
        let r = try Self.decode(RawPersonDetails.self, data)
        guard let id = r.id else { throw TMDBError.decoding }
        let lang = languageCode
        let translations = r.translations?.translations ?? []
        func tr(_ code: String) -> String? { translations.first { $0.iso_639_1 == code }?.data?.biography.nonEmpty }
        var bio = (r.biography ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var bioLang = SmartSearch.hasArabic(bio) ? "ar" : lang
        if bio.isEmpty, let t = tr(lang) { bio = t; bioLang = lang }
        if bio.isEmpty, let t = tr("en") { bio = t; bioLang = "en" }
        if bio.isEmpty, let any = translations.compactMap({ $0.data?.biography.nonEmpty }).first {
            bio = any; bioLang = SmartSearch.hasArabic(any) ? "ar" : "en"
        }
        var seen = Set<String>()
        let credits = ((r.combined_credits?.cast ?? []) + (r.combined_credits?.crew ?? []))
            .compactMap { $0.item(fallbackKind: nil) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.voteCount > $1.voteCount }
        let photos = (r.images?.profiles ?? []).compactMap { i -> GalleryImage? in
            guard let p = i.file_path.nonEmpty else { return nil }
            return GalleryImage(path: p, width: i.width ?? 600, height: i.height ?? 900, language: nil)
        }
        return PersonDetails(id: id, name: r.name ?? "", biography: bio, biographyLanguage: bioLang,
                             profilePath: r.profile_path.nonEmpty, birthday: r.birthday.nonEmpty, placeOfBirth: r.place_of_birth.nonEmpty,
                             department: r.known_for_department, credits: Array(credits.prefix(60)), photos: Array(photos.prefix(20)))
    }
}

// MARK: external ids (IMDb id for add-on stream requests)

extension TMDBClient {
    private struct RawExternalIDs: Decodable { let imdb_id: String? }

    public func externalIDsEndpoint(_ kind: MediaKind, _ id: Int) -> Endpoint {
        Endpoint("\(kind.rawValue)/\(id)/external_ids", ["language": "en-US"])
    }

    /// "tt0944947", from cache when known (it never changes), else from TMDB. Nil when TMDB has none.
    public func imdbID(_ kind: MediaKind, _ id: Int) async throws -> String? {
        let data = try await data(externalIDsEndpoint(kind, id), maxAge: 90 * 86_400)
        let raw = try Self.decode(RawExternalIDs.self, data)
        guard let v = raw.imdb_id?.trimmingCharacters(in: .whitespaces), v.hasPrefix("tt") else { return nil }
        return v
    }
}

// MARK: find by IMDb id (titles from add-on catalogs)

extension TMDBClient {
    private struct RawFind: Decodable {
        let movie_results: [RawItem]?
        let tv_results: [RawItem]?
    }

    public func findEndpoint(imdb: String) -> Endpoint {
        Endpoint("find/\(imdb)", ["external_source": "imdb_id"])
    }

    /// The TMDB title behind an IMDb id ("tt0111161"); `kind` decides when the id matches both a film and a series.
    public func item(imdb: String, kind: MediaKind?) async throws -> MediaItem? {
        let data = try await data(findEndpoint(imdb: imdb), maxAge: 30 * 86_400)
        return try Self.found(data, kind: kind)
    }

    static func found(_ data: Data, kind: MediaKind?) throws -> MediaItem? {
        let raw = try decode(RawFind.self, data)
        let movies = (raw.movie_results ?? []).compactMap { $0.item(fallbackKind: .movie) }
        let shows = (raw.tv_results ?? []).compactMap { $0.item(fallbackKind: .tv) }
        if kind == .tv { return shows.first ?? movies.first }
        return movies.first ?? shows.first
    }
}
