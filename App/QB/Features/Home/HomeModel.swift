import SwiftUI
import QBKit

enum RowState: Equatable {
    case loading
    case loaded([MediaItem])
    case failed(String)
}

/// Data for one Home feed: cache first (instant), then a quiet network refresh.
@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var hero: [MediaItem] = []
    @Published private(set) var heroArt: [String: HeroArt] = [:]
    /// True once the art lookup finished (with or without art), so the hero knows whether to wait.
    @Published private(set) var heroArtDone = false
    @Published private(set) var heroFailed: String?
    @Published private(set) var rows: [String: RowState] = [:]
    @Published private(set) var platforms: [Platform] = []

    let feed: HomeFeed
    private var tmdb: TMDBClient
    private weak var memory: SearchMemory?
    private var started: Set<String> = []

    init(feed: HomeFeed, tmdb: TMDBClient) {
        self.feed = feed
        self.tmdb = tmdb
        // Paint instantly from the cache, before the first frame.
        let (endpoint, kind) = feed.hero
        if let cached = tmdb.cachedItems(endpoint, kind: kind) { hero = Self.heroPick(cached) }
        for item in hero { if let art = tmdb.cachedArt(item.kind, item.tmdbID) { heroArt[item.id] = art } }
        for spec in feed.rows.prefix(3) where spec.style != .platforms {
            if let cached = tmdb.cachedItems(spec.endpoint, kind: spec.kind), !cached.isEmpty { rows[spec.id] = .loaded(cached) }
        }
        if let p = tmdb.cachedPlatforms() { platforms = p }
    }

    func attach(_ memory: SearchMemory) { self.memory = memory }

    func state(_ spec: RowSpec) -> RowState {
        if let s = rows[spec.id] { return s }
        if let cached = tmdb.cachedItems(spec.endpoint, kind: spec.kind), !cached.isEmpty { return .loaded(cached) }
        return .loading
    }

    // MARK: hero

    func loadHero(force: Bool = false) async {
        let (endpoint, kind) = feed.hero
        do {
            let items = try await tmdb.items(endpoint, kind: kind, maxAge: force ? 0 : Services.Age.list)
            let picked = Self.heroPick(items)
            if picked != hero { withAnimation(Motion.fade) { hero = picked } }
            heroFailed = nil
            memory?.index(items)
            await loadArt(picked)
        } catch {
            heroArtDone = true
            if hero.isEmpty { heroFailed = Services.message(error) }
        }
    }

    /// Titles with a backdrop, best first, at most 6.
    static func heroPick(_ items: [MediaItem]) -> [MediaItem] {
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

    // MARK: rows

    /// Called when a row comes near the screen. Shows cached data, refreshes if old,
    /// then warms the next row so scrolling finds it ready.
    func load(_ spec: RowSpec, force: Bool = false) async {
        if started.contains(spec.id) && !force { return }
        started.insert(spec.id)
        if spec.style == .platforms {
            await loadPlatforms()
        } else {
            if case .some(.loaded) = rows[spec.id] {} else if let cached = tmdb.cachedItems(spec.endpoint, kind: spec.kind), !cached.isEmpty {
                rows[spec.id] = .loaded(cached)
            }
            do {
                let items = try await tmdb.items(spec.endpoint, kind: spec.kind, maxAge: force ? 0 : Services.Age.list)
                if rows[spec.id] != .loaded(items) { rows[spec.id] = items.isEmpty ? .failed(L("ما فيه أعمال هنا الحين")) : .loaded(items) }
                memory?.index(items)
                prefetchImages(spec, items)
            } catch {
                if case .some(.loaded) = rows[spec.id] {} else { rows[spec.id] = .failed(Services.message(error)) }
            }
        }
        if let i = feed.rows.firstIndex(of: spec), i + 1 < feed.rows.count {
            let next = feed.rows[i + 1]
            if next.style != .platforms, !started.contains(next.id) {
                let tmdb = self.tmdb
                Task.detached(priority: .utility) { _ = try? await tmdb.data(next.endpoint, maxAge: Services.Age.list) }
            }
        }
    }

    func retry(_ spec: RowSpec) async {
        rows[spec.id] = .loading
        started.remove(spec.id)
        await load(spec, force: true)
    }

    private func loadPlatforms() async {
        if let p = try? await tmdb.platforms(maxAge: Services.Age.platforms), !p.isEmpty, p != platforms {
            platforms = p
        }
    }

    private func prefetchImages(_ spec: RowSpec, _ items: [MediaItem]) {
        let first = items.prefix(6)
        switch spec.style {
        case .wide:
            let urls = first.compactMap { TMDBImage.url($0.backdropPath, .backdrop, pixelWidth: Screen.pixels(RowMetrics.wide)) }
            ImagePipeline.shared.prefetch(urls, pixel: Screen.pixels(RowMetrics.wide))
        case .poster, .top10, .bigPoster:
            let w = spec.style == .bigPoster ? RowMetrics.bigPoster : RowMetrics.poster
            let urls = first.compactMap { TMDBImage.url($0.posterPath, .poster, pixelWidth: Screen.pixels(w)) }
            ImagePipeline.shared.prefetch(urls, pixel: Screen.pixels(w * 1.5))
        case .platforms:
            break
        }
    }

    /// Full refresh (pull to refresh).
    func refresh() async {
        started.removeAll()
        await loadHero(force: true)
    }
}

enum RowMetrics {
    static let poster: CGFloat = 118
    static let bigPoster: CGFloat = 150
    static let top10: CGFloat = 112
    static let wide: CGFloat = 256
    static let platform: CGFloat = 84
}
