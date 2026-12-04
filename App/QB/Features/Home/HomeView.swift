import SwiftUI
import QBKit

/// Home: header with pills, full-bleed hero, اقتراحات لك (Picks for you) + moods, then rows in his order.
/// The header hides while scrolling down and returns at the top. Pull down to refresh: the Q draws itself.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("homeFeed") private var feedRaw = HomeFeed.all.rawValue
    @State private var headerVisible = true
    @State private var pull: CGFloat = 0
    @State private var refreshing = false
    /// Finished pull-to-refresh rounds (read by UI tests as the Home value; nothing on screen).
    @State private var refreshCount = 0
    @Namespace private var pillNS

    private var feed: HomeFeed { HomeFeed(rawValue: feedRaw) ?? .all }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            FeedPages(selected: feed, tmdb: app.tmdb, saved: library.items, headerVisible: $headerVisible,
                      pull: $pull, refreshing: $refreshing)
            header
                .opacity(headerVisible && pull < 8 && !refreshing ? 1 : 0)
                .offset(y: headerVisible ? 0 : -24)
                .allowsHitTesting(headerVisible && pull < 8)
                .animation(Motion.fade, value: headerVisible)
                .animation(Motion.fade, value: pull < 8)
            if pull > 4 || refreshing {
                QRefreshIndicator(pull: min(1, pull / 96), refreshing: refreshing)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .animation(Motion.fade, value: refreshing)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: refreshing) { was, now in if was && !now { refreshCount += 1 } }
        .onAppear { HomeChrome.shared.setAtTop(headerVisible) }
        .onChange(of: headerVisible) { _, top in HomeChrome.shared.setAtTop(top) }
        .screenID("home")
        .accessibilityValue(refreshCount == 0 ? "" : "refreshed \(refreshCount)")
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                // As on the website: the Q mark at 30 beside a 28 pt title, 10 apart.
                QLogoMark(progress: 1, size: 30)
                    .accessibilityHidden(true)
                Text(feed.title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .contentTransition(.opacity)
                    // Floats over the art: a soft, tight shadow keeps it readable on a light picture.
                    .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
                Spacer()
                Button { app.showSettings = true } label: {
                    Image(systemName: "person.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 36, height: 36)
                        .background(Color.white, in: Circle())
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("الإعدادات"))
                .accessibilityIdentifier("home.settings")
            }
            pills
        }
        .padding(.horizontal, Theme.pad)
        .padding(.bottom, 16)
        // No band behind the header: it floats over the hero, whose own thin top shade keeps it readable.
    }

    /// Genres live here once (التصنيفات, first), then one page per type.
    /// The strip starts at the leading edge (right in Arabic, left in English) and only moves when he scrolls it:
    /// a tap selects in place (the pill he tapped is already on screen), nothing scrolls by itself.
    private var pills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button {
                    Haptics.tick()
                    // Genres open as a card: a genre opened from it is pushed inside the card, so going back
                    // returns to the genre grid where it was, not to Home.
                    CardStack.shared.present(.genres)
                } label: {
                    CategoryPill(title: L("التصنيفات"), menu: true)
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityIdentifier("pill.categories")
                ForEach([HomeFeed.all] + HomeFeed.pills) { f in
                    Button {
                        Haptics.tick()
                        withAnimation(Motion.snappy) { feedRaw = (feed == f ? HomeFeed.all : f).rawValue }
                    } label: {
                        CategoryPill(title: f == .all ? L("الكل") : f.title, selected: feed == f, drawsSelection: false)
                            .background {
                                if feed == f {
                                    RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous)
                                        .fill(Color.white)
                                        .matchedGeometryEffect(id: "pill", in: pillNS)
                                }
                            }
                    }
                    .buttonStyle(PressStyle(haptic: false))
                    .accessibilityIdentifier("pill.\(f.rawValue)")
                    .accessibilityAddTraits(feed == f ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Theme.pad)
        .screenID("home.pills")
    }
}

/// Whether Home sits at its top (hero under the status bar). The status bar shade stays out of the way then, so the
/// hero runs to the very top of the glass. While the hero picture is still under the status bar (Home scrolled a
/// little), only a light shade is drawn there, so the picture shows up to the top; once the rows reach the status
/// bar, the full shade comes back over them.
@MainActor
final class HomeChrome: ObservableObject {
    static let shared = HomeChrome()
    @Published private(set) var atTop = true
    @Published private(set) var heroUnderBar = true

    func setAtTop(_ on: Bool) {
        if atTop != on { atTop = on }
    }

    func setHeroUnderBar(_ on: Bool) {
        if heroUnderBar != on { heroUnderBar = on }
    }
}

/// "التصنيفات": every genre once (movie and series genres merged, two-in-one series genres joined to their movie
/// genre), as artwork tiles. Shown in a card under a solid black header; a genre opens inside the same card.
struct GenrePanel: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.closeCard) private var closeCard
    @State private var genres: [MergedGenre] = []

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(L("التصنيفات"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Spacer(minLength: 0)
                    CircleButton(icon: "xmark", size: 32) { closeCard() }
                        .accessibilityIdentifier("genres.close")
                        .accessibilityLabel(L("إغلاق"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .background(Theme.bg)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
            .zIndex(1)
            GeometryReader { geo in
                let tileW = floor((geo.size.width - Theme.pad * 2 - 8) / 2)
                ScrollView(.vertical) {
                    let cols = [GridItem(.fixed(tileW), spacing: 8), GridItem(.fixed(tileW), spacing: 8)]
                    LazyVGrid(columns: cols, spacing: 8) {
                        if genres.isEmpty {
                            ForEach(0..<10, id: \.self) { _ in SkeletonBox(width: tileW, height: 96, radius: 16) }
                        }
                        ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                            if let r = route(g) {
                                NavigationLink(value: r) {
                                    GenreTile(name: g.name, index: i, genreID: g.movieID ?? g.tvID,
                                              kind: g.movieID != nil ? .movie : .tv, width: tileW, height: 96)
                                }
                                .buttonStyle(ColorOnPressStyle())
                                .accessibilityIdentifier("genre.panel.\(i)")
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 12)
                    TabBarSpacer()
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg)
        .screenID("genres.panel")
        .task {
            let cm = app.tmdb.cachedGenres(.movie) ?? [], ct = app.tmdb.cachedGenres(.tv) ?? []
            if !cm.isEmpty || !ct.isEmpty { genres = GenreMerge.merge(movie: cm, tv: ct) }
            async let m = app.tmdb.genres(.movie)
            async let t = app.tmdb.genres(.tv)
            let (mg, tg) = await (m, t)
            if !mg.isEmpty || !tg.isEmpty {
                let merged = GenreMerge.merge(movie: mg, tv: tg)
                if merged != genres { genres = merged }
            }
        }
    }

    private func route(_ g: MergedGenre) -> Route? {
        g.movieID.map { .genre(id: $0, name: g.name, kind: .movie) } ?? g.tvID.map { .genre(id: $0, name: g.name, kind: .tv) }
    }
}

/// Keeps the main feed and the last two other feeds he visited alive (instant switching back) and shows the
/// selected one. Every visited feed used to stay alive: after a tour of all the pills Home carried seven full
/// pages (each with its own hero, rows and pictures) that were laid out again on every header change, which made
/// Home heavier and heavier the longer it was used.
private struct FeedPages: View {
    let selected: HomeFeed
    let tmdb: TMDBClient
    let saved: [MediaItem]
    @Binding var headerVisible: Bool
    @Binding var pull: CGFloat
    @Binding var refreshing: Bool
    /// Feeds kept alive, oldest first.
    @State private var alive: [HomeFeed] = []

    var body: some View {
        ZStack {
            ForEach(HomeFeed.allCases) { f in
                if alive.contains(f) || f == selected {
                    FeedPage(feed: f, tmdb: tmdb, saved: saved, active: f == selected, headerVisible: $headerVisible,
                             pull: $pull, refreshing: $refreshing)
                        .opacity(f == selected ? 1 : 0)
                        .allowsHitTesting(f == selected)
                        .accessibilityHidden(f != selected)
                }
            }
        }
        .onAppear { keep(selected) }
        .onChange(of: selected) { _, f in
            keep(f)
            headerVisible = true
        }
    }

    private func keep(_ f: HomeFeed) {
        var list = alive.filter { $0 != f }
        list.append(f)
        let others = list.filter { $0 != .all }
        let kept = Set(others.suffix(2)).union(list.contains(.all) ? [HomeFeed.all] : [])
        alive = list.filter { kept.contains($0) }
    }
}

private struct FeedPage: View {
    let feed: HomeFeed
    let active: Bool
    @Binding var headerVisible: Bool
    @Binding var pull: CGFloat
    @Binding var refreshing: Bool
    @StateObject private var model: HomeModel
    @EnvironmentObject private var memory: SearchMemory
    @EnvironmentObject private var app: AppState
    @State private var mood: Mood?
    @State private var atTop = true
    @State private var width: CGFloat = 393
    @State private var armed = false
    @State private var scrolling = false

    init(feed: HomeFeed, tmdb: TMDBClient, saved: [MediaItem], active: Bool, headerVisible: Binding<Bool>,
         pull: Binding<CGFloat>, refreshing: Binding<Bool>) {
        self.feed = feed
        self.active = active
        _headerVisible = headerVisible
        _pull = pull
        _refreshing = refreshing
        _model = StateObject(wrappedValue: HomeModel(feed: feed, tmdb: tmdb, saved: saved))
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Theme.rowGap) {
                HeroCarousel(model: model, active: active && app.tab == .home, onScreen: atTop, scrolling: scrolling)
                picksRow
                    .padding(.top, -16)
                if let mood, feed.allowsMoods {
                    HomeRow(spec: HomeFeed.moodRow(mood, kind: feed.moodKind), model: model, width: width)
                        .id("mood-\(mood.rawValue)")
                        .transition(.rise)
                }
                ForEach(model.visibleSpecs) { spec in
                    HomeRow(spec: spec, model: model, width: width)
                }
                // Lists from the catalog add-ons he added (on the main page only).
                if feed == .all {
                    AddonCatalogRows(store: app.addons)
                }
                TabBarSpacer()
            }
            .animation(Motion.snappy, value: mood)
        }
        .onChange(of: mood) { _, m in
            model.moodSpec = m.map { HomeFeed.moodRow($0, kind: feed.moodKind) }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, y in
            guard active else { return }
            let top = y < 60
            if top != headerVisible { headerVisible = top }
            let heroVisible = y < 260
            if heroVisible != atTop { atTop = heroVisible }
            // The hero's picture (not yet its black fade) still fills the space under the status bar.
            HomeChrome.shared.setHeroUnderBar(y < width * HeroCarousel.aspect - 150)
            let p = max(0, -y)
            if abs(p - pull) > 0.5 || (p == 0 && pull != 0) { pull = p }
            if p > 96, !armed, !refreshing { armed = true; Haptics.thud() }
            if p < 96, armed, p < 40 { armed = false }
        }
        .onScrollPhaseChange { old, new in
            guard active else { return }
            let moving = new != .idle
            if moving != scrolling { scrolling = moving }
            if old == .interacting, new != .interacting, armed, !refreshing {
                armed = false
                Task { await runRefresh() }
            }
        }
        .task {
            model.attach(memory)
            await model.loadHero()
        }
    }

    private func runRefresh() async {
        refreshing = true
        let start = Date()
        await model.refresh()
        let spent = Date().timeIntervalSince(start)
        if spent < 0.8 { try? await Task.sleep(nanoseconds: UInt64((0.8 - spent) * 1_000_000_000)) }
        Haptics.confirm()
        refreshing = false
    }

    // MARK: اقتراحات لك + moods (no greeting: one row under the hero)

    /// اقتراحات لك first, then the mood chips, in one row that slides sideways on the pages that have moods.
    private var picksRow: some View {
        Group {
            if feed.allowsMoods {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        picksButton
                        ForEach(Mood.allCases) { m in
                            MoodChip(mood: m, selected: mood == m) {
                                Haptics.tick()
                                mood = (mood == m) ? nil : m
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
            } else {
                HStack {
                    picksButton
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.pad)
            }
        }
        .frame(height: 40)
    }

    private var picksButton: some View {
        Button {
            let pool = model.surprisePool(mood: mood)
            guard pool.count >= 2 else { Haptics.error(); return }
            app.surprise = SurpriseRequest(pool: pool)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "dice.fill").font(.system(size: 14, weight: .bold))
                Text(L("اقتراحات لك")).font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("surprise.button")
    }
}

/// Mood chip: icon + word; selected turns white with black ink (spring), with a light tick.
private struct MoodChip: View {
    let mood: Mood
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: mood.icon)
                    .font(.system(size: 14, weight: .bold))
                    .symbolEffect(.bounce, value: selected)
                Text(mood.title).font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.layer2),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(selected ? 0 : 0.2), lineWidth: 1))
            .animation(Motion.snappy, value: selected)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityIdentifier("mood.\(mood.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
