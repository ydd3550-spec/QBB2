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
            .frame(height: rowHeight, alignment: .topLeading)
            .animation(Motion.reveal, value: stateKey(state))
        }
        .screenID("row.\(spec.id)")
        .task { await model.load(spec) }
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
        default: .list(title: spec.title, path: spec.path, query: spec.query, kind: spec.kind)
        }
    }

    private func source(_ item: MediaItem) -> String { "\(spec.id)|\(item.id)" }

    // MARK: content per style

    @ViewBuilder
    private func content(_ items: [MediaItem]) -> some View {
        if spec.style == .featured {
            featured(items)
        } else if spec.style == .coverflow {
            coverflow(items)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: spec.style == .top10 ? 4 : 12) {
                    ForEach(Array(items.prefix(spec.style == .top10 ? 10 : 20).enumerated()), id: \.element.id) { i, item in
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
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(Array(items.dropFirst().prefix(15).enumerated()), id: \.element.id) { i, item in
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
            .frame(height: 144)
        }
    }

    /// Cover flow: the centre poster faces you, side posters turn away and shrink (scroll transition).
    private func coverflow(_ items: [MediaItem]) -> some View {
        let card: CGFloat = 168
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(Array(items.prefix(20).enumerated()), id: \.element.id) { i, item in
                    CardLink(item: item, source: source(item), identifier: "card.\(spec.id).\(i)") {
                        PosterCard(item: item, width: card)
                            .shadow(color: .black.opacity(0.6), radius: 14, x: 0, y: 10)
                    }
                    .frame(width: card + 16)
                    .scrollTransition(axis: .horizontal) { content, phase in
                        content
                            .rotation3DEffect(.degrees(phase.value * -30), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                            .scaleEffect(1 - abs(phase.value) * 0.14)
                            .opacity(1 - abs(phase.value) * 0.3)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, max(0, (width - card - 16) / 2), for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
    }

    private var rowHeight: CGFloat {
        switch spec.style {
        case .top10: RowMetrics.top10 * 1.5 + 8
        case .wide, .seriesWide: (RowMetrics.wide * 9 / 16).rounded() + 48
        case .logoWide: (RowMetrics.logoWide * 9 / 16).rounded()
        case .bigPoster, .upcoming: RowMetrics.bigPoster * 1.5
        case .platforms: RowMetrics.platform + 28
        case .poster: RowMetrics.poster * 1.5
        case .genreTiles: 88 * 2 + 8
        case .featured: (max(200, width - Theme.pad * 2) * 9 / 16).rounded() + 12 + 144
        case .coverflow: 168 * 1.5 + 24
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
                case .coverflow:
                    SkeletonBox(width: 168, height: 252)
                case .top10:
                    SkeletonBox(width: RowMetrics.top10, height: RowMetrics.top10 * 1.5).padding(.leading, 56)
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
                                RemoteImage(path: p.logoPath, kind: .logo, width: RowMetrics.platform, height: RowMetrics.platform, aspect: 1)
                                    .frame(width: RowMetrics.platform, height: RowMetrics.platform)
                                    .saturation(0)
                                    .contrast(1.1)
                                    .background(Theme.cardHigh)
                                    .sheenOnce()
                                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.4), radius: 8, x: 0, y: 4)
                                Text(p.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                                    .frame(width: RowMetrics.platform)
                            }
                        }
                        .buttonStyle(CardPressStyle())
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
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, g in
                        NavigationLink(value: Route.genre(id: g.id, name: g.name, kind: kind)) {
                            GenreTile(name: g.name, index: i, genreID: g.id, kind: kind)
                        }
                        .buttonStyle(ColorOnPressStyle())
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
                HStack(spacing: 4) {
                    Image(systemName: "tv").font(.system(size: 10, weight: .bold))
                    Text(badge ?? [L("مسلسل"), item.year].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Color.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                .padding(8)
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

/// Genre: a rounded card with a representative backdrop from that genre (grey, color while pressed) and a
/// bold title.
struct GenreTile: View {
    let name: String
    let index: Int
    var genreID: Int? = nil
    var kind: MediaKind = .movie
    var width: CGFloat = RowMetrics.tile
    var height: CGFloat = 88
    @EnvironmentObject private var app: AppState
    @State private var art: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(index % 2 == 0 ? Theme.layer2 : Theme.card)
            if let art {
                RemoteImage(path: art, kind: .backdrop, width: width, height: height)
                    .frame(width: width, height: height)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            Text(name)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(12)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        .task(id: genreID) {
            guard let genreID, art == nil else { return }
            let path = await GenreArt.backdrop(genreID, kind: kind, tmdb: app.tmdb)
            withAnimation(Motion.fade) { art = path }
        }
    }
}

/// One representative backdrop per genre (the most popular title with art), remembered for the session.
@MainActor
enum GenreArt {
    private static var cache: [String: String] = [:]

    static func backdrop(_ id: Int, kind: MediaKind, tmdb: TMDBClient) async -> String? {
        let key = "\(kind.rawValue)-\(id)"
        if let hit = cache[key] { return hit }
        let e = Endpoint("discover/\(kind.rawValue)", Q.genre(id))
        let items = tmdb.cachedItems(e, kind: kind) ?? ((try? await tmdb.items(e, kind: kind, maxAge: 86_400)) ?? [])
        let path = items.first { $0.backdropPath != nil }?.backdropPath
        if let path { cache[key] = path }
        return path
    }
}
