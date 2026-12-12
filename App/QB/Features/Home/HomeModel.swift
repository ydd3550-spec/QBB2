import SwiftUI
import QBKit

enum RowState: Equatable {
    case loading
    case loaded([MediaItem])
    case failed(String)
}

/// Data for one Home feed: cache first (instant), then a quiet network refresh.
/// Row order is fixed per feed (content refreshes, order never changes).
@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var hero: [MediaItem] = [] { didSet { version += 1 } }
    @Published private(set) var heroArt: [String: HeroArt] = [:]
    @Published private(set) var heroArtDone = false
    @Published private(set) var heroFailed: String?
    /// YouTube key of each hero title's trailer (only looked up when autoplay is allowed).
    @Published private(set) var heroTrailers: [String: String] = [:]
    @Published var heroIndex = 0
    /// Trailers already played this session (each plays once).
    var playedTrailers: Set<String> = []
    @Published private(set) var rows: [String: RowState] = [:] { didSet { version += 1 } }
    /// Page 2 of each row, used to refill a row after titles shown higher up were removed.
    @Published private(set) var extra: [String: [MediaItem]] = [:] { didSet { version += 1 } }
    /// The mood row on screen (set by the page), part of the once-per-screen pass.
    var moodSpec: RowSpec? { didSet { version += 1 } }
    @Published private(set) var platforms: [Platform] = []
    @Published private(set) var genres: [MediaKind: [Genre]] = [:]
    /// Title-logo art for trending cards.
    @Published private(set) var cardArt: [String: HeroArt] = [:]
    /// The rows, in his order.
    private(set) var specs: [RowSpec]
    /// QBB2-15: where each horizontal row was scrolled. Not published: a scroll never redraws Home.
    var rowScroll = RowScrollMemory()

    let feed: HomeFeed
    private var tmdb: TMDBClient
    private weak var memory: SearchMemory?
    private var started: Set<String> = []
    /// Titles he opened or saved when the feed was built.
    private let seen: Set<String>
    private var version = 0
    private var displayVersion = -1
    private var display: [String: [MediaItem]] = [:]
    /// Rows left with fewer than three cards after the once-per-screen pass: hidden instead of showing a lonely
    /// poster and an empty strip.
    private var thin: Set<String> = []

    init(feed: HomeFeed, tmdb: TMDBClient, saved: [MediaItem]) {
        self.feed = feed
        self.tmdb = tmdb
        let log = UsageStore.shared.log
        var list = feed.rows
        // Fixed order; "because you liked" has one fixed place, right after Top 10 and genres.
        if feed.allowsBecause, let seed = log.seed(kind: feed.seedKind, saved: saved) {
            let at = list.firstIndex { $0.style != .top10 && $0.style != .genreTiles } ?? list.count
            list.insert(HomeFeed.becauseRow(seed), at: at)
        }
        specs = list
        seen = log.openedIDs.union(saved.map(\.id))
        // Paint from the cache first. Perf (redesign): the disk read and the JSON decode run off the main thread
        // (they ran here, on the main thread, before the first frame); the cached lists land a frame or two later.
        let (endpoint, kind) = feed.hero
        let firstRows: [CacheRow] = specs.prefix(3).filter(\.endpointBacked).map { CacheRow(id: $0.id, endpoint: $0.endpoint, kind: $0.kind) }
        let client = tmdb
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                HomeModel.readCache(client, heroEndpoint: endpoint, heroKind: kind, rows: firstRows)
            }.value
            self?.paint(snapshot)
        }
    }

    /// One row to read from the cache (Sendable, so it can cross to the background read).
    private struct CacheRow: Sendable {
        let id: String
        let endpoint: Endpoint
        let kind: MediaKind?
    }

    /// What the cache held for the first paint, read and decoded off the main thread.
    private struct CacheSnapshot: Sendable {
        var hero: [MediaItem] = []
        var art: [String: HeroArt] = [:]
        var rows: [String: [MediaItem]] = [:]
        var platforms: [Platform]? = nil
        var genres: [MediaKind: [Genre]] = [:]
    }

    private nonisolated static func readCache(_ tmdb: TMDBClient, heroEndpoint: Endpoint, heroKind: MediaKind?,
                                              rows: [CacheRow]) -> CacheSnapshot {
        var s = CacheSnapshot()
        if let cached = tmdb.cachedItems(heroEndpoint, kind: heroKind) { s.hero = heroPick(cached) }
        for item in s.hero { if let art = tmdb.cachedArt(item.kind, item.tmdbID) { s.art[item.id] = art } }
        for row in rows {
            if let cached = tmdb.cachedItems(row.endpoint, kind: row.kind), !cached.isEmpty { s.rows[row.id] = cached }
        }
        s.platforms = tmdb.cachedPlatforms()
        for k in [MediaKind.movie, .tv] { if let g = tmdb.cachedGenres(k) { s.genres[k] = g } }
        return s
    }

    /// Paints the cached snapshot, never over anything a load already put there.
    private func paint(_ c: CacheSnapshot) {
        if hero.isEmpty, !c.hero.isEmpty { hero = c.hero }
        for (id, art) in c.art where heroArt[id] == nil { heroArt[id] = art }
        for (id, items) in c.rows where rows[id] == nil { rows[id] = .loaded(items) }
        if platforms.isEmpty, let p = c.platforms { platforms = PlatformList.unique(p) }
        for (k, g) in c.genres where genres[k] == nil { genres[k] = g }
    }

    /// A row's cached list, read and decoded off the main thread.
    private func cachedOffMain(_ spec: RowSpec) async -> [MediaItem]? {
        let client = tmdb, endpoint = spec.endpoint, kind = spec.kind
        return await Task.detached(priority: .userInitiated) { client.cachedItems(endpoint, kind: kind) }.value
    }

    func attach(_ memory: SearchMemory) { self.memory = memory }

    /// The cached list a row shows before its own load answers, looked up once per row. Perf (redesign): the body
    /// asks for the state on every redraw, and the disk read and JSON decode used to run right here on the main
    /// thread while scrolling; now the first ask starts a background read, the row shows its skeleton meanwhile,
    /// and the cached list is put into `rows` (which redraws the row) when it lands.
    private var peeking: Set<String> = []
    private var peekMissed: Set<String> = []

    func state(_ spec: RowSpec) -> RowState {
        if let s = rows[spec.id] { return s }
        if !peekMissed.contains(spec.id) && !peeking.contains(spec.id) { peek(spec) }
        return .loading
    }

    private func peek(_ spec: RowSpec) {
        let id = spec.id
        peeking.insert(id)
        Task { [weak self] in
            guard let self else { return }
            let cached = await self.cachedOffMain(spec)
            self.peeking.remove(id)
            if let cached, !cached.isEmpty {
                if self.rows[id] == nil { self.rows[id] = .loaded(cached) }
            } else {
                self.peekMissed.insert(id)
            }
        }
    }

    /// The cards a row shows: each title once per screen (hero, mood row and rows in screen order), titles he
    /// already opened hidden in trending rows, refilled from page 2.
    func shown(_ spec: RowSpec, _ items: [MediaItem]) -> [MediaItem] {
        if displayVersion != version { rebuildDisplay() }
        return display[spec.id] ?? items
    }

    private func rebuildDisplay() {
        displayVersion = version
        var d = ScreenDedupe()
        d.mark(hero)
        var next: [String: [MediaItem]] = [:]
        var few: Set<String> = []
        for spec in ([moodSpec].compactMap { $0 } + specs) where spec.endpointBacked {
            guard case .some(.loaded(let items)) = rows[spec.id] else { continue }
            var list = items + (extra[spec.id] ?? [])
            if spec.hidesSeen { list = SeenFilter.apply(list, seen: seen, minimum: 8) }
            let shown = d.take(list, limit: spec.style == .top10 ? 10 : 20)
            next[spec.id] = shown
            // A row only waits for page 2 when page 1 was short; once both are in, a thin row is hidden.
            let done = extra[spec.id] != nil || spec.style == .top10 || items.count < 20
            if shown.count < 3 && done { few.insert(spec.id) }
        }
        display = next
        thin = few
    }

    /// The rows to draw, in order, without the ones too thin to show.
    var visibleSpecs: [RowSpec] {
        if displayVersion != version { rebuildDisplay() }
        return specs.filter { !thin.contains($0.id) }
    }

    // MARK: hero

    func loadHero(force: Bool = false) async {
        let (endpoint, kind) = feed.hero
        do {
            let items = try await Self.retrying { [tmdb] in
                try await tmdb.items(endpoint, kind: kind, maxAge: force ? 0 : Services.Age.list)
            }
            let picked = Self.heroPick(items)
            if picked != hero {
                withAnimation(Motion.fade) {
                    hero = picked
                    if heroIndex >= picked.count { heroIndex = 0 }
                }
            }
            heroFailed = nil
            memory?.index(items)
            await loadArt(picked)
            await loadTrailers(picked)
        } catch {
            heroArtDone = true
            if hero.isEmpty { heroFailed = Services.message(error) }
        }
    }

    /// Titles with a backdrop and a poster, best first, at most 6.
    nonisolated static func heroPick(_ items: [MediaItem]) -> [MediaItem] {
        Array(items.filter { $0.backdropPath != nil && $0.posterPath != nil }.prefix(6))
    }

    private func loadArt(_ items: [MediaItem]) async {
        await withTaskGroup(of: (String, HeroArt?).self) { group in
            for item in items where heroArt[item.id] == nil {
                let tmdb = self.tmdb
                group.addTask { (item.id, await tmdb.art(item.kind, item.tmdbID)) }
            }
            for await (id, art) in group {
                if let art { heroArt[id] = art }
            }
        }
        heroArtDone = true
    }

    private func loadTrailers(_ items: [MediaItem]) async {
        guard AutoplayPolicy.shared.allowed else { return }
        for item in items where heroTrailers[item.id] == nil {
            let d: MediaDetails?
            if let c = tmdb.cachedDetails(item.kind, item.tmdbID) { d = c }
            else { d = await QBLog.attempt("home", "tmdb.details", { try await tmdb.details(item.kind, item.tmdbID, maxAge: Services.Age.details) }) }
            if let key = d?.trailer?.key { heroTrailers[item.id] = key }
        }
    }

    // MARK: rows

    /// Called when a row comes near the screen. Shows cached data, refreshes if old,
    /// then warms the next row so scrolling finds it ready.
    func load(_ spec: RowSpec, force: Bool = false) async {
        if started.contains(spec.id) && !force { return }
        started.insert(spec.id)
        switch spec.style {
        case .platforms:
            await loadPlatforms()
        case .genreTiles:
            if let k = spec.kind { let g = await tmdb.genres(k); if !g.isEmpty { genres[k] = g } }
        default:
            if case .some(.loaded) = rows[spec.id] {} else if let cached = await cachedOffMain(spec), !cached.isEmpty {
                if case .some(.loaded) = rows[spec.id] {} else { rows[spec.id] = .loaded(cached) }
            }
            do {
                let items = try await Self.retrying { [tmdb] in
                    try await tmdb.items(spec.endpoint, kind: spec.kind, maxAge: force ? 0 : Services.Age.list)
                }
                if rows[spec.id] != .loaded(items) { rows[spec.id] = items.isEmpty ? .failed(L("ما فيه أعمال هنا الحين")) : .loaded(items) }
                memory?.index(items)
                prefetchImages(spec, items)
                if spec.style == .logoWide { await loadCardArt(Array(shown(spec, items).prefix(6))) }
                if spec.style != .top10, extra[spec.id] == nil {
                    var q = spec.query
                    q["page"] = "2"
                    if let more = await QBLog.attempt("home", "tmdb.items", { try await tmdb.items(Endpoint(spec.path, q), kind: spec.kind, maxAge: Services.Age.list) }), !more.isEmpty {
                        extra[spec.id] = more
                    }
                }
            } catch {
                // A row that scrolled away (or a page rebuilt by a language switch) cancels its load: it must load
                // again when it comes back, never stay empty or show an error (item 23: rows vanished in English).
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    started.remove(spec.id)
                    return
                }
                if case .some(.loaded) = rows[spec.id] {} else { rows[spec.id] = .failed(Services.message(error)) }
            }
        }
        if let i = specs.firstIndex(of: spec), i + 1 < specs.count {
            let next = specs[i + 1]
            if next.endpointBacked, !started.contains(next.id) {
                let tmdb = self.tmdb
                Task.detached(priority: .utility) { _ = try? await tmdb.data(next.endpoint, maxAge: Services.Age.list) }
            }
        }
    }

    /// A first load that finds no connection (the network still waking up after launch or unlock) tries again by
    /// itself a few times, 1, 2 and 4 seconds apart, before showing an error. Only connection failures are retried.
    static func retrying<T>(_ work: @escaping () async throws -> T) async throws -> T {
        var wait: UInt64 = 1_000_000_000
        for _ in 0..<3 {
            do { return try await work() } catch TMDBError.offline {
                try? await Task.sleep(nanoseconds: wait)
                if Task.isCancelled { throw TMDBError.offline }
                wait *= 2
            }
        }
        return try await work()
    }

    func retry(_ spec: RowSpec) async {
        rows[spec.id] = .loading
        started.remove(spec.id)
        await load(spec, force: true)
    }

    private func loadPlatforms() async {
        if let p = await QBLog.attempt("home", "tmdb.platforms", { try await tmdb.platforms(maxAge: Services.Age.platforms) }), !p.isEmpty, PlatformList.unique(p) != platforms {
            platforms = PlatformList.unique(p)
        }
    }

    private func loadCardArt(_ items: [MediaItem]) async {
        for item in items where cardArt[item.id] == nil {
            if let c = tmdb.cachedArt(item.kind, item.tmdbID) { cardArt[item.id] = c; continue }
            if let a = await tmdb.art(item.kind, item.tmdbID) { cardArt[item.id] = a }
        }
    }

    private func prefetchImages(_ spec: RowSpec, _ items: [MediaItem]) {
        let first = items.prefix(6)
        switch spec.style {
        case .wide, .logoWide, .seriesWide, .featured:
            // The exact file and decode size the card asks for (RemoteImage .row picks the smallest served width).
            let w = spec.style == .logoWide ? RowMetrics.logoWide : RowMetrics.wide
            let plans = first.map { RemoteImage.plan(path: $0.backdropPath, kind: .backdrop, width: w, height: (w * 9 / 16).rounded(), quality: .row) }
            let urls = plans.compactMap(\.url)
            if let px = plans.first?.pixel { ImagePipeline.shared.prefetch(urls, pixel: px) }
        case .poster, .top10, .bigPoster, .upcoming:
            let w = (spec.style == .bigPoster || spec.style == .upcoming) ? RowMetrics.bigPoster : RowMetrics.poster
            let urls = first.compactMap { TMDBImage.url($0.posterPath, .poster, pixelWidth: Screen.pixels(w)) }
            ImagePipeline.shared.prefetch(urls, pixel: Screen.pixels(w * 1.5))
        case .platforms, .genreTiles:
            break
        }
    }

    /// Everything loaded on this feed, for اقتراحات لك (optionally only one mood).
    func surprisePool(mood: Mood?) -> [MediaItem] {
        var seenIDs = Set<String>()
        var all: [MediaItem] = []
        for item in hero where seenIDs.insert(item.id).inserted { all.append(item) }
        for spec in specs {
            if case .some(.loaded(let items)) = rows[spec.id] {
                for item in items where seenIDs.insert(item.id).inserted { all.append(item) }
            }
        }
        guard let mood else { return all }
        var picked = all.filter { $0.genreIDs.contains(mood.genre($0.kind)) }
        for (id, state) in rows where id.hasPrefix("mood-\(mood.rawValue)") {
            if case .loaded(let items) = state {
                for item in items where !picked.contains(where: { $0.id == item.id }) { picked.append(item) }
            }
        }
        return picked.count >= 6 ? picked : all
    }

    /// Full refresh (no longer wired to a gesture: pull to refresh was removed in QBB2-9). The hero shows a new pick: the next slide (it never moves on by itself).
    func refresh() async {
        started.removeAll()
        await loadHero(force: true)
        if hero.count > 1 { withAnimation(Motion.hero) { heroIndex = (heroIndex + 1) % hero.count } }
        for spec in specs.prefix(4) { await load(spec, force: true) }
    }
}

extension RowSpec {
    /// Rows backed by a TMDB list (not platforms or genre tiles).
    var endpointBacked: Bool { style != .platforms && style != .genreTiles }
}

enum RowMetrics {
    static let poster: CGFloat = 120
    static let bigPoster: CGFloat = 152
    /// Mix: the Top 10 poster is 150 × 225 (s_home.py top10card).
    static let top10: CGFloat = 150
    /// Mix: 14 pt between Top 10 cards.
    static let top10Gap: CGFloat = 14
    static let wide: CGFloat = 256
    static let logoWide: CGFloat = 296
    static let platform: CGFloat = 88
    /// QBB2-17: width of the wide platform tile.
    static let platformWide: CGFloat = 150
    static let tile: CGFloat = 152
}
