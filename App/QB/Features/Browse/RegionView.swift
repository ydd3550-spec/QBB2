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
            .buttonStyle(ColorOnPressStyle(haptic: false))
            .tapHaptic()
            .zoomSource(.region(r, kind: k))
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
        if items.isEmpty, let fresh = await QBLog.attempt("region", "tmdb.items", { try await tmdb.items(e, kind: kind, maxAge: 86_400) }) { items = fresh }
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
                PageHeaderRow(title: model.region.title)
                    // QBB2-26: the sort is a secondary filter - a small glass pill at the header's end that opens a
                    // compact popover (was a second full-width segmented control).
                    .overlay(alignment: .trailing) {
                        RegionSortPill(sort: $model.sort)
                            .padding(.horizontal, Theme.pad)
                    }
                Segmented(options: [MediaKind.movie, .tv], title: { $0 == .movie ? L("أفلام") : L("مسلسلات") },
                          selection: $model.kind, idPrefix: "region.kind")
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
        .toolbar(.hidden, for: .navigationBar)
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
            let col = floor((geo.size.width - Theme.pad * 2 - Theme.posterGap * 2) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = shelf.error, shelf.items.isEmpty {
                        ErrorRetry(message: error) { Task { await model.loadNext() } }
                    }
                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.headerGap) {
                            SectionHeader(title: L("أفضل 10"))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: RowMetrics.top10Gap) {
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
                            .frame(height: Top10Card.height(posterWidth: RowMetrics.top10))
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: Theme.posterGap), count: 3), spacing: Theme.posterGap) {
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
                    PageEndSpacer()
                }
                .padding(.top, 4)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// QBB2-26: الأشهر / الأحدث as a compact popover (plain near-black, no glass inside) from a 32 pt glass pill (iPhone keeps it a popover,
/// not a sheet). The two choices keep the old segment ids (region.sort.0 / region.sort.1); the popover closes on a pick.
private struct RegionSortPill: View {
    @Binding var sort: RegionSort
    @State private var open = false

    private static func title(_ s: RegionSort) -> String { s == .popular ? L("الأشهر") : L("الأحدث") }

    var body: some View {
        Button {
            Haptics.tick()
            open = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .bold))
                Text(Self.title(sort)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: Theme.headerIcon)
            .liquidGlass(Capsule(style: .continuous))
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressStyle(haptic: false, glass: true))
        .accessibilityLabel(L("ترتيب"))
        .accessibilityValue(sort.rawValue)
        .accessibilityIdentifier("region.sort")
        .popover(isPresented: $open, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(RegionSort.allCases.enumerated()), id: \.element) { i, s in
                    if i > 0 { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
                    Button {
                        Haptics.tick()
                        withAnimation(Motion.control) { sort = s }
                        open = false
                    } label: {
                        HStack(spacing: 10) {
                            Text(Self.title(s)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            Spacer(minLength: 12)
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.text).opacity(s == sort ? 1 : 0)
                        }
                        .padding(.horizontal, 16)
                        .frame(width: 200, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FlatPressStyle(haptic: false))
                    .accessibilityIdentifier("region.sort.\(i)")
                    .accessibilityAddTraits(s == sort ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
            .presentationCompactAdaptation(.popover)
            // The system popover already brings its own glass; a plain near-black fill avoids a second blur.
            .presentationBackground(Theme.Site.surface)
        }
    }
}
