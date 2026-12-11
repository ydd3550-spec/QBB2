import SwiftUI
import QBKit

enum AppTab: String, CaseIterable, Identifiable {
    case home, search, mybox, downloads
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: L("الرئيسية")
        case .search: L("بحث")
        case .mybox: L("صندوقي")
        case .downloads: L("التنزيلات")
        }
    }

    /// Base symbol; the tab bar adds the .fill variant when selected.
    var icon: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .mybox: "bookmark"
        case .downloads: "arrow.down.circle"
        }
    }
}

/// App-wide state: language, selected tab (remembered), shared stores.
@MainActor
final class AppState: ObservableObject {
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            L10n.set(language)
            tmdb = Services.tmdb(language)
        }
    }
    @Published var tab: AppTab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }
    @Published private(set) var tmdb: TMDBClient
    /// Full-screen trailer (chrome-less), opened from Details, a peek menu or the hero.
    @Published var trailer: TrailerRequest?
    /// Full-screen photo viewer.
    @Published var gallery: GalleryRequest?
    /// The settings panel over everything.
    @Published var showSettings = false
    /// The sources page (his add-ons), full screen.
    @Published var showSources = false
    /// The outside players list (item 38).
    @Published var showPlayers = false
    /// The player (preparing screen first), full screen.
    @Published var playback: PlaybackRequest?
    /// The surprise slot machine over everything.
    @Published var surprise: SurpriseRequest?
    /// A page to push in a tab (from overlays that live above the tabs).
    @Published var pendingRoute: PendingRoute?
    /// Tapping the selected tab again returns that tab to its first page.
    @Published var rootSignal: [AppTab: Int] = [:]
    /// Genre names by id (movie + tv), for meta lines.
    @Published private(set) var genreNames: [Int: String] = [:]
    let library = LibraryStore()
    let searchMemory = SearchMemory()
    let addons = AddonsStore()

    /// The one app state, for views that only read it now and then and must not redraw on every change.
    static weak var current: AppState?

    init() {
        if ProcessInfo.processInfo.arguments.contains("-QBUITestReset") {
            for k in ["tab", "homeFeed", "myboxFilter", "recentSearches"] { UserDefaults.standard.removeObject(forKey: k) }
        }
        let lang = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .arabic
        L10n.set(lang)
        language = lang
        var startTab = AppTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .home
        // QBB2-24: a Kids profile has no search tab.
        if !ProfileManager.shared.tabs.contains(startTab) { startTab = .home }
        tab = startTab
        tmdb = Services.tmdb(lang)
        if ProcessInfo.processInfo.arguments.contains("-QBUITestReset") {
            library.removeAll()
            searchMemory.clearRecent()
            UsageStore.shared.reset()
            addons.removeAll()
            PlaybackServices.resume.removeAll()
            HistoryStore.shared.clear()
            DownloadManager.shared.removeAll()
            SubtitlePrefs.shared.reset()
        }
        loadGenreNamesFromCache()
        AppState.current = self
    }

    func reselect(_ t: AppTab) {
        rootSignal[t, default: 0] += 1
    }

    func open(_ route: Route, in t: AppTab) {
        tab = t
        pendingRoute = PendingRoute(tab: t, route: route)
    }

    private func loadGenreNamesFromCache() {
        var map: [Int: String] = [:]
        for g in (tmdb.cachedGenres(.movie) ?? []) + (tmdb.cachedGenres(.tv) ?? []) { map[g.id] = g.name }
        genreNames = Self.localized(map)
    }

    func loadGenreNames() async {
        async let m = tmdb.genres(.movie)
        async let t = tmdb.genres(.tv)
        let (mg, tg) = await (m, t)
        var map = genreNames
        for g in mg + tg { map[g.id] = g.name }
        map = Self.localized(map)
        if map != genreNames { genreNames = map }
    }

    /// QBB2-45: in Arabic, every known genre gets its Arabic name (TMDB sometimes answers in English).
    private static func localized(_ map: [Int: String]) -> [Int: String] {
        guard L10n.language == .arabic else { return map }
        var out = map
        for (id, name) in GenreName.arabic { out[id] = name }
        return out
    }

    /// Add or remove from My Box. The button itself shows the change (no toast).
    func toggleLibrary(_ item: MediaItem) {
        library.toggle(item)
    }

    /// Opens the full-screen trailer for a title (uses the Details data, from cache when possible).
    func playTrailer(_ item: MediaItem) async -> Bool {
        let d: MediaDetails?
        if let c = tmdb.cachedDetails(item.kind, item.tmdbID) { d = c } else { d = try? await tmdb.details(item.kind, item.tmdbID, maxAge: Services.Age.details) }
        guard let t = d?.trailer else { return false }
        trailer = TrailerRequest(key: t.key, title: item.title, fallbacks: d?.trailerKeys ?? [])
        return true
    }
}

/// Play a film, or one episode of a series.
struct PlaybackRequest: Identifiable {
    let id = UUID()
    let item: MediaItem
    let details: MediaDetails?
    let season: Int?
    let episode: Int?
    /// Episode name for the badge ("م1 ح2 · Pilot").
    let episodeName: String?
    /// One link to play directly (from the website's "open in our app" button): no add-ons are asked.
    var direct: AddonStream? = nil
    /// The subtitle files saved with a download (played from the phone; QBB2-16: every one of them is listed).
    var localSubtitles: [AddonSubtitle] = []

    var key: PlaybackKey { PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode) }
}

struct TrailerRequest: Identifiable, Equatable {
    var id: String { key }
    let key: String
    let title: String
    /// The title's other trailers, best first: tried in turn when YouTube refuses one.
    var fallbacks: [String] = []

    /// The keys to try, the chosen one first, each once, at most three (so a window that cannot play closes
    /// within about 40 s at worst, usually at once when YouTube refuses).
    var keys: [String] {
        var out = [key]
        for k in fallbacks where !out.contains(k) && out.count < 3 { out.append(k) }
        return out
    }
}

struct GalleryRequest: Identifiable {
    let id = UUID()
    let images: [GalleryImage]
    let start: Int
    let kind: TMDBImage.Kind
    let title: String
}

struct SurpriseRequest: Identifiable {
    let id = UUID()
    let pool: [MediaItem]
}

struct PendingRoute: Equatable {
    let id = UUID()
    let tab: AppTab
    let route: Route
}

/// Places you can push to from any tab.
enum Route: Hashable {
    /// `source` = "rowID|itemID": the row the title was opened from (usage stats).
    case title(MediaItem, source: String? = nil)
    case person(id: Int, name: String, profilePath: String?)
    case genre(id: Int, name: String, kind: MediaKind)
    case platform(Platform)
    /// `ranked`: opened from a Top 10 row, so the page starts with the same ranked Top 10.
    case list(title: String, path: String, query: [String: String], kind: MediaKind?, ranked: Bool = false)
    /// The genre grid (التصنيفات), opened as a card from the Home pill.
    case genres
    /// A "by country" section (تركي / كوري / آسيوي), opened on films or series.
    case region(RegionCatalog, kind: MediaKind)
}
