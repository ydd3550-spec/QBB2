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

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .search: "magnifyingglass"
        case .mybox: "bookmark.fill"
        case .downloads: "arrow.down.circle.fill"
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
    /// Short confirmation shown at the bottom (one place for the whole app).
    @Published var toast: String?
    /// Genre names by id (movie + tv), for meta lines.
    @Published private(set) var genreNames: [Int: String] = [:]
    let library = LibraryStore()
    let searchMemory = SearchMemory()

    init() {
        let lang = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .arabic
        L10n.set(lang)
        language = lang
        tab = AppTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .home
        tmdb = Services.tmdb(lang)
        loadGenreNamesFromCache()
    }

    private func loadGenreNamesFromCache() {
        var map: [Int: String] = [:]
        for g in (tmdb.cachedGenres(.movie) ?? []) + (tmdb.cachedGenres(.tv) ?? []) { map[g.id] = g.name }
        genreNames = map
    }

    func loadGenreNames() async {
        async let m = tmdb.genres(.movie)
        async let t = tmdb.genres(.tv)
        let (mg, tg) = await (m, t)
        var map = genreNames
        for g in mg + tg { map[g.id] = g.name }
        if map != genreNames { genreNames = map }
    }

    /// Add or remove from My Box, with a short confirmation.
    func toggleLibrary(_ item: MediaItem) {
        let adding = !library.contains(item)
        library.toggle(item)
        toast = adding ? L("أُضيف إلى صندوقي") : L("أُزيل من صندوقي")
    }
}

/// Places you can push to from any tab.
enum Route: Hashable {
    case title(MediaItem)
    case genre(id: Int, name: String, kind: MediaKind)
    case platform(Platform)
    case list(title: String, path: String, query: [String: String], kind: MediaKind?)
}
