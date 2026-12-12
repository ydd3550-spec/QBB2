import SwiftUI
import QBKit

/// A full grid for a row's "عرض الكل", a genre, or a platform. Pages load as you near the end.
struct BrowseView: View {
    enum Source: Hashable {
        case genre(id: Int, name: String, kind: MediaKind)
        case platform(Platform)
        case list(title: String, path: String, query: [String: String], kind: MediaKind?, ranked: Bool = false)
    }

    let source: Source
    @EnvironmentObject private var app: AppState

    var body: some View {
        if case .platform(let p) = source {
            // QBB2-17 (TryBox): a platform opens its own page of genre rows.
            PlatformPage(platform: p, tmdb: app.tmdb)
        } else {
            BrowseGrid(source: source, tmdb: app.tmdb)
        }
    }
}

@MainActor
fileprivate final class BrowseModel: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published var kind: MediaKind

    private let source: BrowseView.Source
    private let tmdb: TMDBClient
    private var page = 0
    private var totalPages = 1
    private var seen = Set<String>()

    init(source: BrowseView.Source, tmdb: TMDBClient) {
        self.source = source
        self.tmdb = tmdb
        switch source {
        case .genre(_, _, let k): kind = k
        case .platform: kind = .movie
        case .list(_, _, _, let k, _): kind = k ?? .movie
        }
        seedFromCache()
    }

    /// Opens filled: the first page from the cache, else the row Home already showed (same list without a page
    /// number), so "عرض الكل" never opens on empty boxes.
    private func seedFromCache() {
        if let cached = tmdb.cachedItems(endpoint(page: 1), kind: listKind), !cached.isEmpty {
            append(cached)
        } else if case .list(_, let path, let query, _, _) = source,
                  let row = tmdb.cachedItems(Endpoint(path, query), kind: listKind), !row.isEmpty {
            append(row)
        }
    }

    var canSwitchKind: Bool {
        if case .platform = source { return true }
        return false
    }

    /// Category pages (genre, platform) open with their own Top 10: the 10 most popular, then the rest once each.
    /// A "عرض الكل" list does too when it was opened from a Top 10 row (its title already says Top 10).
    var hasTop10: Bool {
        if case .list(_, _, _, _, let ranked) = source { return ranked }
        return true
    }

    /// The "أفضل 10" heading above the strip; a list opened from a Top 10 row has it in its page title already.
    var showsTop10Header: Bool {
        if case .list = source { return false }
        return true
    }

    private var listKind: MediaKind? {
        if case .list(_, _, _, let k, _) = source { return k }
        return kind
    }

    private func endpoint(page: Int) -> Endpoint {
        let p = "\(page)"
        switch source {
        case .genre(let id, _, let k):
            return Endpoint("discover/\(k.rawValue)", ["with_genres": "\(id)", "sort_by": "popularity.desc", "vote_count.gte": "20", "page": p])
        case .platform(let platform):
            return Endpoint("discover/\(kind.rawValue)", ["with_watch_providers": "\(platform.id)", "watch_region": tmdb.region,
                                                         "with_watch_monetization_types": "flatrate", "sort_by": "popularity.desc", "page": p])
        case .list(_, let path, let query, _, _):
            var q = query
            q["page"] = p
            return Endpoint(path, q)
        }
    }

    func reset() {
        items = []; seen = []; page = 0; totalPages = 1; error = nil
        seedFromCache()
    }

    func loadNext() async {
        guard !loading, page < totalPages, page < 20 else { return }
        loading = true
        defer { loading = false }
        let next = page + 1
        do {
            let result = try await tmdb.page(endpoint(page: next), kind: listKind, maxAge: Services.Age.list)
            if next == 1 { items = []; seen = [] }
            append(result.items)
            page = next
            totalPages = result.totalPages
            error = nil
        } catch {
            if items.isEmpty { self.error = Services.message(error) }
        }
    }

    private func append(_ list: [MediaItem]) {
        for i in list where seen.insert(i.id).inserted { items.append(i) }
    }
}

private struct BrowseGrid: View {
    let source: BrowseView.Source
    @StateObject private var model: BrowseModel

    init(source: BrowseView.Source, tmdb: TMDBClient) {
        self.source = source
        _model = StateObject(wrappedValue: BrowseModel(source: source, tmdb: tmdb))
    }

    private var title: String {
        switch source {
        case .genre(_, let name, _): name
        case .platform(let p): PlatformList.shortName(p.name)
        case .list(let t, _, _, _, _): t
        }
    }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - Theme.posterGap * 2) / 3)
            let top = model.hasTop10 ? Array(model.items.prefix(10)) : []
            let grid = model.hasTop10 ? Array(model.items.dropFirst(10)) : model.items
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    headerTitle
                    if model.canSwitchKind {
                        Segmented(options: [MediaKind.movie, .tv], title: { $0 == .movie ? L("أفلام") : L("مسلسلات") }, selection: $model.kind, idPrefix: "browse.kind")
                            .padding(.horizontal, Theme.pad)
                    }
                    if let error = model.error, model.items.isEmpty {
                        ErrorRetry(message: error) { Task { await model.loadNext() } }
                    }
                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.headerGap) {
                            if model.showsTop10Header {
                                SectionHeader(title: L("أفضل 10"))
                            }
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: RowMetrics.top10Gap) {
                                    ForEach(Array(top.enumerated()), id: \.element.id) { i, item in
                                        CardLink(item: item, source: "browse-top|\(item.id)", identifier: "browse.top.\(i)") {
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
                        .transition(.opacity)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: Theme.posterGap), count: 3), spacing: Theme.posterGap) {
                        if model.items.isEmpty && model.error == nil {
                            ForEach(0..<12, id: \.self) { _ in SkeletonBox(width: col, height: col * 1.5) }
                        }
                        ForEach(Array(grid.enumerated()), id: \.element.id) { i, item in
                            CardLink(item: item, source: "browse|\(item.id)", identifier: "browse.item.\(i)") {
                                PosterCard(item: item, width: col)
                            }
                            .onAppear {
                                if i >= grid.count - 9 { Task { await model.loadNext() } }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    if model.loading && !model.items.isEmpty {
                        HStack { Spacer(); SiteSpinner(size: .lg); Spacer() }
                    }
                    PageEndSpacer()
                }
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.loadNext() }
        .screenID("browse")
        .onChange(of: model.kind) { _, _ in
            model.reset()
            Task { await model.loadNext() }
        }
    }

    private var headerTitle: some View {
        if case .platform(let p) = source {
            return PageHeaderRow(title: title, logoPath: p.logoPath, showsLogo: true)
        }
        return PageHeaderRow(title: title)
    }
}

// MARK: - Platform page (QBB2-17, TryBox look)

/// One genre row on a platform page: a TMDB discover list limited to what the platform streams in his region.
private struct PlatformRowSpec: Identifiable {
    let id: String
    let title: String
    let kind: MediaKind
    let query: [String: String]
}

@MainActor
private final class PlatformRowsModel: ObservableObject {
    @Published private(set) var rows: [String: [MediaItem]] = [:]
    @Published private(set) var done: Set<String> = []
    let specs: [PlatformRowSpec]
    private let platform: Platform
    private let tmdb: TMDBClient
    private var started = false

    init(platform: Platform, tmdb: TMDBClient) {
        self.platform = platform
        self.tmdb = tmdb
        let name = PlatformList.shortName(platform.name)
        let voted = ["vote_count.gte": "150", "sort_by": "vote_average.desc"]
        specs = [
            PlatformRowSpec(id: "tv-popular", title: L("مسلسلات %@", name), kind: .tv, query: [:]),
            PlatformRowSpec(id: "tv-drama", title: L("دراما"), kind: .tv, query: ["with_genres": "18"]),
            PlatformRowSpec(id: "tv-animation", title: L("أنمي ورسوم متحركة"), kind: .tv, query: ["with_genres": "16"]),
            PlatformRowSpec(id: "movie-new", title: L("أحدث الأفلام"), kind: .movie,
                            query: ["sort_by": "primary_release_date.desc", "vote_count.gte": "10"]),
            PlatformRowSpec(id: "movie-thriller", title: L("أفلام تشويق"), kind: .movie, query: ["with_genres": "53"]),
            PlatformRowSpec(id: "movie-action", title: L("أفلام أكشن"), kind: .movie, query: ["with_genres": "28"]),
            PlatformRowSpec(id: "movie-comedy", title: L("أفلام كوميدية"), kind: .movie, query: ["with_genres": "35"]),
            PlatformRowSpec(id: "tv-top", title: L("مسلسلات مميزة"), kind: .tv, query: voted),
            PlatformRowSpec(id: "movie-top", title: L("أفلام مميزة"), kind: .movie, query: voted)
        ]
        for s in specs {
            if let hit = tmdb.cachedItems(endpoint(s), kind: s.kind), !hit.isEmpty {
                rows[s.id] = hit
                done.insert(s.id)
            }
        }
    }

    func endpoint(_ s: PlatformRowSpec) -> Endpoint {
        var q = ["with_watch_providers": "\(platform.id)", "watch_region": tmdb.region,
                 "with_watch_monetization_types": "flatrate", "sort_by": "popularity.desc"]
        for (k, v) in s.query { q[k] = v }
        return Endpoint("discover/\(s.kind.rawValue)", q)
    }

    func load() async {
        guard !started else { return }
        started = true
        await withTaskGroup(of: (String, [MediaItem]).self) { group in
            for s in specs {
                let e = endpoint(s)
                let tmdb = tmdb
                group.addTask { (s.id, (await QBLog.attempt("browse", "tmdb.items", { try await tmdb.items(e, kind: s.kind, maxAge: Services.Age.list) })) ?? []) }
            }
            for await (id, items) in group {
                if !items.isEmpty || rows[id] == nil { rows[id] = items }
                done.insert(id)
            }
        }
    }
}

/// TryBox's platform page: a large title that shrinks into the top bar on scroll, grey skeletons while the rows
/// load, then one row per genre (only rows TMDB can fill). The page's Top 10 and the full grid (أفلام / مسلسلات)
/// stay underneath, with the ids they had (browse.top.*, browse.kind.*, browse.item.*).
private struct PlatformPage: View {
    let platform: Platform
    @StateObject private var rows: PlatformRowsModel
    @StateObject private var model: BrowseModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var pushed
    @State private var offset: CGFloat = 0

    init(platform: Platform, tmdb: TMDBClient) {
        self.platform = platform
        _rows = StateObject(wrappedValue: PlatformRowsModel(platform: platform, tmdb: tmdb))
        _model = StateObject(wrappedValue: BrowseModel(source: .platform(platform), tmdb: tmdb))
    }

    private var name: String { PlatformList.shortName(platform.name) }
    /// 0 = big title fully shown, 1 = folded into the bar.
    private var fold: CGFloat { min(1, max(0, offset / 56)) }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - Theme.posterGap * 2) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    HStack(spacing: 10) {
                        PlatformLogo(path: platform.logoPath, size: 34, radius: 9)
                        Text(name)
                            .font(.system(size: 32, weight: .heavy))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 52)
                    .opacity(Double(1 - fold))
                    .scaleEffect(1 - fold * 0.12, anchor: .leading)

                    ForEach(rows.specs) { s in
                        if !rows.done.contains(s.id) {
                            skeletonRow
                        } else if let items = rows.rows[s.id], !items.isEmpty {
                            genreRow(s, items: items)
                        }
                    }

                    let top = Array(model.items.prefix(10))
                    let grid = Array(model.items.dropFirst(10))
                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.headerGap) {
                            SectionHeader(title: L("أفضل 10"))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: RowMetrics.top10Gap) {
                                    ForEach(Array(top.enumerated()), id: \.element.id) { i, item in
                                        CardLink(item: item, source: "browse-top|\(item.id)", identifier: "browse.top.\(i)") {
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
                    SectionHeader(title: L("كل الأعمال"))
                    Segmented(options: [MediaKind.movie, .tv], title: { $0 == .movie ? L("أفلام") : L("مسلسلات") },
                              selection: $model.kind, idPrefix: "browse.kind")
                        .padding(.horizontal, Theme.pad)
                    if let error = model.error, model.items.isEmpty {
                        ErrorRetry(message: error) { Task { await model.loadNext() } }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: Theme.posterGap), count: 3), spacing: Theme.posterGap) {
                        if model.items.isEmpty && model.error == nil {
                            ForEach(0..<6, id: \.self) { _ in SkeletonBox(width: col, height: col * 1.5) }
                        }
                        ForEach(Array(grid.enumerated()), id: \.element.id) { i, item in
                            CardLink(item: item, source: "browse|\(item.id)", identifier: "browse.item.\(i)") {
                                PosterCard(item: item, width: col)
                            }
                            .onAppear {
                                if i >= grid.count - 9 { Task { await model.loadNext() } }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    if model.loading && !model.items.isEmpty {
                        HStack { Spacer(); SiteSpinner(size: .lg); Spacer() }
                    }
                    PageEndSpacer()
                }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                offset = y
            }
            .overlay(alignment: .top) { topBar }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .task { await rows.load() }
        .task { await model.loadNext() }
        .onChange(of: model.kind) { _, _ in
            model.reset()
            Task { await model.loadNext() }
        }
        .screenID("browse")
    }

    /// Back button and the small centred title, which fades in as the big one folds away.
    private var topBar: some View {
        ZStack {
            Text(name)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
                .opacity(Double(fold))
            HStack {
                if pushed {
                    CircleButton(icon: "chevron.backward", size: Theme.headerIcon, solid: true) { dismiss() }
                        .frame(width: Theme.headerIcon, height: Theme.headerIcon)
                        .accessibilityLabel(L("رجوع"))
                        .accessibilityIdentifier("page.back")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: 44)
        .background {
            Theme.bg.opacity(Double(fold))
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair).opacity(Double(fold)) }
        }
    }

    private func genreRow(_ s: PlatformRowSpec, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: s.title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.posterGap) {
                    ForEach(Array(items.prefix(20).enumerated()), id: \.element.id) { i, item in
                        CardLink(item: item, source: "platform-\(s.id)|\(item.id)", identifier: "prow.\(s.id).\(i)") {
                            PosterCard(item: item, width: RowMetrics.poster)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .frame(height: RowMetrics.poster * 1.5)
        }
        .screenID("prow.\(s.id)")
    }

    private var skeletonRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBox(width: 140, height: 16, radius: 5).padding(.horizontal, Theme.pad)
            HStack(spacing: Theme.posterGap) {
                ForEach(0..<4, id: \.self) { _ in SkeletonBox(width: RowMetrics.poster, height: RowMetrics.poster * 1.5) }
            }
            .padding(.horizontal, Theme.pad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}
