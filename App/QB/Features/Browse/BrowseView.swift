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
        BrowseGrid(source: source, tmdb: app.tmdb)
    }
}

@MainActor
private final class BrowseModel: ObservableObject {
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
            let col = floor((geo.size.width - Theme.pad * 2 - 16) / 3)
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
                                LazyHStack(alignment: .top, spacing: 10) {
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
                            .frame(height: RowMetrics.top10 * 1.5)
                        }
                        .transition(.opacity)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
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
                        HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                    }
                    TabBarSpacer()
                }
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("")
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .task { await model.loadNext() }
        .screenID("browse")
        .onChange(of: model.kind) { _, _ in
            model.reset()
            Task { await model.loadNext() }
        }
    }

    @ViewBuilder
    private var headerTitle: some View {
        HStack(spacing: 12) {
            if case .platform(let p) = source {
                PlatformLogo(path: p.logoPath, size: 40, radius: 12)
            }
            Text(title).font(Typo.largeTitle()).foregroundStyle(Theme.text).lineLimit(2)
        }
        .padding(.horizontal, Theme.pad)
    }
}
