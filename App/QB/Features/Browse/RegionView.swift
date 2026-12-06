import SwiftUI
import QBKit

// "By country" sections shown with the genres: عربي / تركي / كوري / آسيوي / هندي. Each opens a page with a films / series switch.

extension RegionCatalog {
    /// The section name in the app language.
    var title: String {
        switch self {
        case .arabic: L("عربي")
        case .turkish: L("تركي")
        case .korean: L("كوري")
        case .asian: L("آسيوي")
        case .indian: L("هندي")
        }
    }
}

/// The section tiles (عربي، تركي، كوري، آسيوي، هندي), in the genre tiles' own look. `kind` nil (the التصنيفات
/// panel): each opens on its usual side (series for Arabic, Turkish, Korean; films for Asian, Indian); a Home genre
/// row passes its own kind.
struct RegionTiles: View {
    let kind: MediaKind?
    var width: CGFloat = RowMetrics.tile
    var height: CGFloat = 88
    var idPrefix: String = "region"
    @EnvironmentObject private var app: AppState

    var body: some View {
        let tmdb = app.tmdb
        ForEach(RegionCatalog.allCases, id: \.self) { r in
            let k = kind ?? r.defaultKind
            NavigationLink(value: Route.region(r, kind: k)) {
                GenreTile(name: r.title, index: 0, kind: k, width: width, height: height,
                          loadArt: { await RegionArt.backdrop(r, kind: k, tmdb: tmdb) })
            }
            .buttonStyle(ColorOnPressStyle())
            .accessibilityIdentifier("\(idPrefix).\(r.rawValue)")
        }
    }
}

/// One real backdrop per section (from its most popular titles), never the same picture for two sections.
/// The request is the page's own first page, so the page then opens already filled. Remembered for the session.
@MainActor
enum RegionArt {
    private static var cache: [String: String] = [:]
    private static var taken: Set<String> = []

    static func backdrop(_ r: RegionCatalog, kind: MediaKind, tmdb: TMDBClient) async -> String? {
        let key = "\(r.rawValue)-\(kind.rawValue)"
        if let hit = cache[key] { return hit }
        let e = r.endpoint(kind, page: 1)
        var items = tmdb.cachedItems(e, kind: kind) ?? []
        if items.isEmpty, let fresh = try? await tmdb.items(e, kind: kind, maxAge: 86_400) { items = fresh }
        if let hit = cache[key] { return hit }
        let ok = items.filter { r.accepts($0, kind: kind) }
        guard let path = RegionCatalog.pickBackdrop(ok, taken: taken) else { return nil }
        cache[key] = path
        taken.insert(path)
        return path
    }
}

// MARK: - Page

@MainActor
private final class RegionModel: ObservableObject {
    struct Shelf {
        var items: [MediaItem] = []
        var seen = Set<String>()
        var page = 0
        var totalPages = 1
        var loading = false
        var error: String?
    }

    struct Key: Hashable {
        let kind: MediaKind
        let sort: RegionSort
    }

    let region: RegionCatalog
    private let tmdb: TMDBClient
    @Published var kind: MediaKind
    @Published var sort: RegionSort = .popular
    /// Films / series and each order kept apart, so switching back is instant and keeps its pages.
    @Published private(set) var shelves: [Key: Shelf] = [:]
    /// Today, for the newest-first order (no titles that are not out yet).
    private let today: String = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }()

    init(region: RegionCatalog, kind: MediaKind, tmdb: TMDBClient) {
        self.region = region
        self.tmdb = tmdb
        self.kind = kind
        seed(key)
    }

    var key: Key { Key(kind: kind, sort: sort) }

    private func endpoint(_ k: Key, page: Int) -> Endpoint {
        region.endpoint(k.kind, page: page, sort: k.sort, today: today)
    }

    /// Opens filled from the cached first page when there is one (the tile already asked for the popular one).
    private func seed(_ k: Key) {
        guard shelves[k] == nil else { return }
        var s = Shelf()
        if let cached = tmdb.cachedItems(endpoint(k, page: 1), kind: k.kind), !cached.isEmpty {
            s.items = region.fresh(cached, kind: k.kind, seen: &s.seen)
        }
        shelves[k] = s
    }

    /// Next page, until TMDB has no more (at most its 500 pages).
    func loadNext() async {
        let k = key
        seed(k)
        guard var s = shelves[k], !s.loading, s.page < s.totalPages else { return }
        s.loading = true
        shelves[k] = s
        var added = 0
        // A page can be mostly filtered out (no poster, repeats); keep going a little so the grid always grows
        // past the Top 10 and its last cards can ask for more.
        repeat {
            let next = s.page + 1
            do {
                let result = try await tmdb.page(endpoint(k, page: next), kind: k.kind, maxAge: Services.Age.list)
                if next == 1 { s.items = []; s.seen = [] }
                let fresh = region.fresh(result.items, kind: k.kind, seen: &s.seen)
                s.items += fresh
                added += fresh.count
                s.page = next
                s.totalPages = RegionCatalog.pageLimit(result.totalPages)
                s.error = nil
            } catch {
                if s.items.isEmpty { s.error = Services.message(error) }
                break
            }
        } while (added < 9 || s.items.count < 22) && s.page < s.totalPages && added < 60
        s.loading = false
        shelves[k] = s
    }

    func switched() {
        seed(key)
    }
}

/// A section's page: its name, the films / series switch and the most popular / newest switch (fixed at the top,
/// they never scroll away), the Top 10 (most popular order only), then every other title once, in pages as he
/// scrolls until TMDB has no more.
struct RegionView: View {
    let region: RegionCatalog
    let kind: MediaKind
    @EnvironmentObject private var app: AppState

    var body: some View {
        RegionPage(region: region, kind: kind, tmdb: app.tmdb)
    }
}

private struct RegionPage: View {
    @StateObject private var model: RegionModel

    init(region: RegionCatalog, kind: MediaKind, tmdb: TMDBClient) {
        _model = StateObject(wrappedValue: RegionModel(region: region, kind: kind, tmdb: tmdb))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.region.title)
                    .font(Typo.largeTitle())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, Theme.pad)
                    .accessibilityAddTraits(.isHeader)
                Segmented(options: [MediaKind.movie, .tv], title: { $0 == .movie ? L("أفلام") : L("مسلسلات") },
                          selection: $model.kind, idPrefix: "region.kind")
                    .padding(.horizontal, Theme.pad)
                Segmented(options: RegionSort.allCases, title: { $0 == .popular ? L("الأشهر") : L("الأحدث") },
                          selection: $model.sort, idPrefix: "region.sort")
                    .padding(.horizontal, Theme.pad)
            }
            .padding(.bottom, 12)
            .background(Theme.bg)
            // The titles keep their pages per side; the list starts at the top after a switch.
            RegionGrid(model: model, key: model.key)
                .id(model.key)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("")
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .task { await model.loadNext() }
        .screenID("region.\(model.region.rawValue)")
        .onChange(of: model.key) { _, _ in
            model.switched()
            Task { await model.loadNext() }
        }
    }
}

private struct RegionGrid: View {
    @ObservedObject var model: RegionModel
    let key: RegionModel.Key

    var body: some View {
        let shelf = model.shelves[key] ?? RegionModel.Shelf()
        // Top 10 only means something in the popular order; newest first is one plain grid.
        let ranked = key.sort == .popular
        let top = ranked ? Array(shelf.items.prefix(10)) : []
        let grid = ranked ? Array(shelf.items.dropFirst(10)) : shelf.items
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - 16) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = shelf.error, shelf.items.isEmpty {
                        ErrorRetry(message: error) { Task { await model.loadNext() } }
                    }
                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.headerGap) {
                            SectionHeader(title: L("أفضل 10"))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 10) {
                                    ForEach(Array(top.enumerated()), id: \.element.id) { i, item in
                                        CardLink(item: item, source: "region-top|\(item.id)", identifier: "region.top.\(i)") {
                                            Top10Card(item: item, rank: i + 1, posterWidth: RowMetrics.top10)
                                        }
                                    }
                                }
                                .scrollTargetLayout()
                                .padding(.horizontal, Theme.pad)
                            }
                            .scrollIndicators(.hidden)
                            .scrollTargetBehavior(.viewAligned)
                            .frame(height: RowMetrics.top10 * 1.5)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
                        if shelf.items.isEmpty && shelf.error == nil {
                            ForEach(0..<12, id: \.self) { _ in SkeletonBox(width: col, height: col * 1.5) }
                        }
                        ForEach(Array(grid.enumerated()), id: \.element.id) { i, item in
                            CardLink(item: item, source: "region|\(item.id)", identifier: "region.item.\(i)") {
                                PosterCard(item: item, width: col)
                            }
                            .onAppear {
                                if i >= grid.count - 9 { Task { await model.loadNext() } }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    if shelf.loading && !shelf.items.isEmpty {
                        HStack { Spacer(); SiteSpinner(size: .lg); Spacer() }
                    }
                    TabBarSpacer()
                }
                .padding(.top, 4)
                .noBounce()
            }
            .scrollIndicators(.hidden)
        }
    }
}
