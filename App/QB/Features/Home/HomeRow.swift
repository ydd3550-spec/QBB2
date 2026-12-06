import SwiftUI
import QBKit

/// One Home row. Loads when it comes near the screen (LazyVStack) and shows a same-size skeleton until then.
/// Each row style has its own card shape.
struct HomeRow: View {
    let spec: RowSpec
    @ObservedObject var model: HomeModel
    let width: CGFloat

    var body: some View {
        let state = model.state(spec)
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: spec.title, route: seeAll, id: spec.id)
            ZStack(alignment: .topLeading) {
                switch spec.style {
                case .platforms:
                    platforms
                case .genreTiles:
                    genreTiles
                default:
                    switch state {
                    case .loading:
                        skeleton.transition(.opacity)
                    case .failed(let message):
                        failed(message).transition(.opacity)
                    case .loaded(let items):
                        content(model.shown(spec, items)).transition(.opacity)
                    }
                }
            }
            // A failed row is only as tall as its retry card (no empty band under it).
            .frame(height: isFailed(state) ? nil : rowHeight, alignment: .topLeading)
            .animation(Motion.reveal, value: stateKey(state))
        }
        .screenID("row.\(spec.id)")
        .task { await model.load(spec) }
    }

    private func isFailed(_ s: RowState) -> Bool {
        if case .failed = s, spec.style != .platforms, spec.style != .genreTiles { return true }
        return false
    }

    private func stateKey(_ s: RowState) -> Int {
        switch s {
        case .loading: 0
        case .failed: 1
        case .loaded(let items): 2 + items.count
        }
    }

    private var seeAll: Route? {
        switch spec.style {
        case .platforms, .genreTiles: nil
        default: .list(title: spec.title, path: spec.path, query: spec.query, kind: spec.kind, ranked: spec.style == .top10)
        }
    }

    private func source(_ item: MediaItem) -> String { "\(spec.id)|\(item.id)" }

    /// QBB2-15: the row's scroll spot, kept in the model (a row rebuilt after scrolling far off screen opens where he
    /// left it). Read once when the row is built; written as it scrolls, without redrawing anything.
    private func remembered(_ key: String, ids: [String]) -> Binding<String?> {
        let m = model
        return Binding(get: { m.rowScroll.position(row: key, in: ids) },
                       set: { m.rowScroll.set($0, row: key) })
    }

    // MARK: content per style

    @ViewBuilder
    private func content(_ items: [MediaItem]) -> some View {
        if spec.style == .featured {
            featured(items)
        } else {
            let shown = Array(items.prefix(spec.style == .top10 ? 10 : 20))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: spec.style == .top10 ? 10 : 12) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                        CardLink(item: item, source: source(item), identifier: "card.\(spec.id).\(i)") {
                            card(item, rank: i + 1)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: remembered(spec.id, ids: shown.map(\.id)), anchor: .leading)
        }
    }

    @ViewBuilder
    private func card(_ item: MediaItem, rank: Int) -> some View {
        switch spec.style {
        case .top10: Top10Card(item: item, rank: rank, posterWidth: RowMetrics.top10)
        case .wide: WideCard(item: item, width: RowMetrics.wide)
        case .logoWide: LogoWideCard(item: item, art: model.cardArt[item.id], width: RowMetrics.logoWide)
        case .seriesWide: SeriesWideCard(item: item, badge: spec.id == "s-air" ? L("يُعرض الآن") : nil, width: RowMetrics.wide)
        case .upcoming: UpcomingCard(item: item, width: RowMetrics.bigPoster)
        case .bigPoster: PosterCard(item: item, width: RowMetrics.bigPoster)
        default: PosterCard(item: item, width: RowMetrics.poster)
        }
    }

    /// "Because you liked": one large featured card, then small posters.
    private func featured(_ items: [MediaItem]) -> some View {
        let bigW = max(200, width - Theme.pad * 2)
        let bigH = (bigW * 9 / 16).rounded()
        return VStack(alignment: .leading, spacing: 12) {
            if let first = items.first {
                CardLink(item: first, source: source(first), identifier: "card.\(spec.id).0") {
                    FeaturedCard(item: first, width: bigW, height: bigH)
                }
                .padding(.horizontal, Theme.pad)
            }
            let small = Array(items.dropFirst().prefix(15))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(Array(small.enumerated()), id: \.element.id) { i, item in
                        CardLink(item: item, source: source(item), identifier: "card.\(spec.id).\(i + 1)") {
                            PosterCard(item: item, width: 96)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: remembered(spec.id + ".small", ids: small.map(\.id)), anchor: .leading)
            .frame(height: 144)
        }
    }

    private var rowHeight: CGFloat {
        switch spec.style {
        case .top10: RowMetrics.top10 * 1.5
        case .wide, .seriesWide: (RowMetrics.wide * 9 / 16).rounded() + 48
        case .logoWide: (RowMetrics.logoWide * 9 / 16).rounded()
        case .bigPoster, .upcoming: RowMetrics.bigPoster * 1.5
        case .platforms: RowMetrics.platform + 8 + 32
        case .poster: RowMetrics.poster * 1.5
        case .genreTiles: 88 * 2 + 8
        case .featured: (max(200, width - Theme.pad * 2) * 9 / 16).rounded() + 12 + 144
        }
    }

    // MARK: skeleton / error

    private var skeleton: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                switch spec.style {
                case .wide, .seriesWide:
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBox(width: RowMetrics.wide, height: (RowMetrics.wide * 9 / 16).rounded(), radius: Theme.Radius.card)
                        SkeletonBox(width: 136, height: 12, radius: 4)
                        SkeletonBox(width: 88, height: 10, radius: 4)
                    }
                case .logoWide:
                    SkeletonBox(width: RowMetrics.logoWide, height: (RowMetrics.logoWide * 9 / 16).rounded(), radius: Theme.Radius.card)
                case .featured:
                    SkeletonBox(width: max(200, width - Theme.pad * 2), height: (max(200, width - Theme.pad * 2) * 9 / 16).rounded(), radius: Theme.Radius.card)
                case .bigPoster, .upcoming:
                    SkeletonBox(width: RowMetrics.bigPoster, height: RowMetrics.bigPoster * 1.5)
                case .top10:
                    SkeletonBox(width: RowMetrics.top10, height: RowMetrics.top10 * 1.5).padding(.leading, Top10Card.numberWidth(rank: 1, posterWidth: RowMetrics.top10))
                default:
                    SkeletonBox(width: RowMetrics.poster, height: RowMetrics.poster * 1.5)
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: rowHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }

    private func failed(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text2)
            Text(message).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(2)
            Spacer(minLength: 8)
            Button {
                Task { await model.retry(spec) }
            } label: {
                Text(L("إعادة المحاولة"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 16)
        .frame(height: 72)
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
    }

    // MARK: platforms (logo tiles)

    private var platforms: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                if model.platforms.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonBox(width: RowMetrics.platform, height: RowMetrics.platform, radius: 20)
                    }
                } else {
                    ForEach(Array(model.platforms.enumerated()), id: \.element.id) { i, p in
                        NavigationLink(value: Route.platform(p)) {
                            VStack(spacing: 8) {
                                PlatformLogo(path: p.logoPath, size: RowMetrics.platform, radius: 24)
                                Text(PlatformList.shortName(p.name))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.text2)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(width: RowMetrics.platform + 8, height: 32, alignment: .top)
                            }
                        }
                        .buttonStyle(CardPressStyle(haptic: false))
                        .tapHaptic()
                        .zoomSource(.platform(p))
                        .accessibilityLabel(p.name)
                        .accessibilityIdentifier("platform.\(i)")
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .animation(Motion.reveal, value: model.platforms.count)
    }

    // MARK: genre tiles (bold typography)

    private var genreTiles: some View {
        let kind = spec.kind ?? .movie
        let list = model.genres[kind] ?? []
        return ScrollView(.horizontal) {
            LazyHGrid(rows: [GridItem(.fixed(88), spacing: 8), GridItem(.fixed(88), spacing: 8)], spacing: 8) {
                if list.isEmpty {
                    ForEach(0..<8, id: \.self) { _ in SkeletonBox(width: RowMetrics.tile, height: 88, radius: 16) }
                } else {
                    RegionTiles(kind: kind, height: 88, idPrefix: "region.\(spec.id)")
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, g in
                        NavigationLink(value: Route.genre(id: g.id, name: g.name, kind: kind)) {
                            GenreTile(name: g.name, index: i, genreID: g.id, kind: kind)
                        }
                        .buttonStyle(ColorOnPressStyle(haptic: false))
                        .tapHaptic()
                        .zoomSource(.genre(id: g.id, name: g.name, kind: kind))
                        .accessibilityIdentifier("genre.\(spec.id).\(i)")
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Card shapes

/// Trending: a wide backdrop with the title logo (or a bold title) on it.
struct LogoWideCard: View {
    let item: MediaItem
    let art: HeroArt?
    var width: CGFloat = 296

    var body: some View {
        let h = (width * 9 / 16).rounded()
        ZStack(alignment: .bottomLeading) {
            RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                        width: width, height: h, quality: .row)
                .frame(width: width, height: h)
                .background(Theme.placeholder)
            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Group {
                if let logo = art?.logoPath {
                    RemoteImage(path: logo, kind: .logo, width: 168, height: 52, mode: .fit)
                        .frame(width: 168, height: 52, alignment: .leading)
                } else {
                    Text(item.title)
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .frame(maxWidth: width - 32, alignment: .leading)
                }
            }
            .padding(16)
            .transition(.opacity)
        }
        .frame(width: width, height: h)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .animation(Motion.fade, value: art?.logoPath)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
    }
}

/// Series: backdrop with a badge, title and meta under it.
struct SeriesWideCard: View {
    let item: MediaItem
    let badge: String?
    var width: CGFloat = 256

    var body: some View {
        let h = (width * 9 / 16).rounded()
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                            width: width, height: h, quality: .row)
                    .frame(width: width, height: h)
                    .background(Theme.placeholder)
                // Type and year are already in the line under the card; the badge only carries something new
                // (such as "on air now").
                if let badge {
                    HStack(spacing: 4) {
                        Image(systemName: "tv").font(.system(size: 10, weight: .bold))
                        Text(badge).font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                    .padding(8)
                }
            }
            .frame(width: width, height: h)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(MetaLine.short(item)).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Coming soon: tall poster with its release date.
struct UpcomingCard: View {
    let item: MediaItem
    var width: CGFloat = 152

    var body: some View {
        ZStack(alignment: .bottom) {
            PosterCard(item: item, width: width)
            if let day = Format.day(item.date) {
                Text(day)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Color.white, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The large card of "because you liked".
struct FeaturedCard: View {
    let item: MediaItem
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                        width: width, height: height, quality: .row)
                .frame(width: width, height: height)
                .background(Theme.placeholder)
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.9), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 22, weight: .heavy)).foregroundStyle(.white).lineLimit(1)
                Text(MetaLine.short(item)).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
                if !item.overview.isEmpty {
                    Text(item.overview)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(2)
                        .textDirection(SmartSearch.hasArabic(item.overview) ? "ar" : "en")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
    }
}

/// Genre: a rounded card with its own backdrop in full color, a dark fade at the bottom only, and a bold white title.
struct GenreTile: View {
    let name: String
    let index: Int
    var genreID: Int? = nil
    var kind: MediaKind = .movie
    var width: CGFloat = RowMetrics.tile
    var height: CGFloat = 88
    /// Picture for a tile that is not a TMDB genre (the country sections); used instead of `genreID`.
    var loadArt: (@MainActor () async -> String?)? = nil
    @State private var art: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.layer2)
            if let art {
                RemoteImage(path: art, kind: .backdrop, width: width, height: height)
                    .frame(width: width, height: height)
                    .transition(.opacity)
            }
            // Only the bottom is darkened, as much as the white title needs; the picture keeps its own colors.
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.3),
                                   .init(color: .black.opacity(0.72), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Text(name)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(12)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        .task(id: genreID) {
            guard art == nil else { return }
            let path: String?
            if let loadArt { path = await loadArt() }
            // QBB2-14: the app state is read here, not watched (every tile redrew on any app change; tmdb only
            // changes with the language, which rebuilds every screen anyway).
            else if let genreID, let tmdb = AppState.current?.tmdb { path = await GenreArt.backdrop(genreID, kind: kind, tmdb: tmdb) }
            else { return }
            withAnimation(Motion.fade) { art = path }
        }
    }
}

/// One backdrop per genre, never the same picture for two genres: each genre takes the first popular title that
/// truly belongs to it (its first listed genre, when possible) whose picture no other genre has taken yet.
/// Remembered for the session.
@MainActor
enum GenreArt {
    private static var cache: [String: String] = [:]
    private static var used: Set<String> = []
    private static var titlesUsed: Set<String> = []

    static func backdrop(_ id: Int, kind: MediaKind, tmdb: TMDBClient) async -> String? {
        let key = "\(kind.rawValue)-\(id)"
        if let hit = cache[key] { return hit }
        let e = Endpoint("discover/\(kind.rawValue)", Q.genre(id))
        var items = tmdb.cachedItems(e, kind: kind) ?? []
        if items.isEmpty, let fresh = try? await tmdb.items(e, kind: kind, maxAge: 86_400) { items = fresh }
        if let hit = cache[key] { return hit }
        let free = items.filter { $0.backdropPath != nil && !used.contains($0.backdropPath ?? "") && !titlesUsed.contains("\($0.tmdbID)") }
        let pick = free.first { $0.genreIDs.first == id } ?? free.first
        guard let pick, let path = pick.backdropPath else { return nil }
        cache[key] = path
        used.insert(path)
        titlesUsed.insert("\(pick.tmdbID)")
        return path
    }
}
