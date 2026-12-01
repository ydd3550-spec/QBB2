import SwiftUI
import QBKit

/// Home: header with pills, full-bleed hero, greeting + moods + اقتراحات لك (Picks for you), then rows in his order.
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
    @State private var showSettings = false
    @State private var showGenres = false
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
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showGenres) { GenrePanel() }
        .onChange(of: refreshing) { was, now in if was && !now { refreshCount += 1 } }
        .screenID("home")
        .accessibilityValue(refreshCount == 0 ? "" : "refreshed \(refreshCount)")
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                QLogoMark(progress: 1, size: 32)
                    .accessibilityHidden(true)
                Text(feed.title)
                    .font(Typo.title())
                    .foregroundStyle(Theme.text)
                    .contentTransition(.opacity)
                Spacer()
                Button { showSettings = true } label: {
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
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.92), .black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -40)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// Genres live here once (التصنيفات, first), then one page per type.
    private var pills: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button {
                    Haptics.tick()
                    showGenres = true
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
                    .id(f.rawValue)
                }
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Theme.pad)
        // The selected pill slides to the middle, so it is never half off the edge and its neighbours show.
        .onChange(of: feedRaw) { _, raw in
            withAnimation(Motion.snappy) { proxy.scrollTo(raw, anchor: .center) }
        }
        }
    }
}

/// "التصنيفات": every genre once (movie and series genres merged), as artwork tiles.
private struct GenrePanel: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var genres: [MergedGenre] = []
    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: cols, spacing: 8) {
                    if genres.isEmpty {
                        ForEach(0..<10, id: \.self) { _ in SkeletonBox(height: 96, radius: 16) }
                    }
                    ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                        Button {
                            let r: Route? = g.movieID.map { .genre(id: $0, name: g.name, kind: .movie) }
                                ?? g.tvID.map { .genre(id: $0, name: g.name, kind: .tv) }
                            guard let r else { return }
                            dismiss()
                            app.open(r, in: .home)
                        } label: {
                            GeometryReader { geo in
                                GenreTile(name: g.name, index: i, genreID: g.movieID ?? g.tvID,
                                          kind: g.movieID != nil ? .movie : .tv, width: geo.size.width, height: 96)
                            }
                            .frame(height: 96)
                        }
                        .buttonStyle(ColorOnPressStyle())
                        .accessibilityIdentifier("genre.panel.\(i)")
                        .riseIn(i)
                    }
                }
                .padding(Theme.pad)
            }
            .scrollIndicators(.hidden)
            .background(Theme.bg)
            .navigationTitle(L("التصنيفات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CircleButton(icon: "xmark", size: 32) { dismiss() }
                        .accessibilityIdentifier("genres.close")
                        .accessibilityLabel(L("إغلاق"))
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationBackground(Theme.bg)
        .screenID("genres.panel")
        .task {
            let cm = app.tmdb.cachedGenres(.movie) ?? [], ct = app.tmdb.cachedGenres(.tv) ?? []
            if !cm.isEmpty || !ct.isEmpty { genres = GenreMerge.merge(movie: cm, tv: ct) }
            async let m = app.tmdb.genres(.movie)
            async let t = app.tmdb.genres(.tv)
            let (mg, tg) = await (m, t)
            if !mg.isEmpty || !tg.isEmpty { genres = GenreMerge.merge(movie: mg, tv: tg) }
        }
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
                greeting
                if let mood, feed.allowsMoods {
                    HomeRow(spec: HomeFeed.moodRow(mood, kind: feed.moodKind), model: model, width: width)
                        .id("mood-\(mood.rawValue)")
                        .transition(.rise)
                }
                ForEach(model.specs) { spec in
                    HomeRow(spec: spec, model: model, width: width)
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

    // MARK: greeting, moods, surprise

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.greetingText())
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(.white)
                    Text(L("وش مزاجك اليوم؟"))
                        .font(Typo.secondary())
                        .foregroundStyle(Theme.text2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("greeting")
                Spacer(minLength: 8)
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
            .padding(.horizontal, Theme.pad)
            if feed.allowsMoods {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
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
            }
        }
    }

    static func greetingText() -> String {
        switch DayPeriod.at(hour: Calendar.current.component(.hour, from: Date())) {
        case .morning: L("صباح الخير")
        case .afternoon: L("طاب يومك")
        case .evening: L("مساء الخير")
        case .night: L("سهرة سعيدة")
        }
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
