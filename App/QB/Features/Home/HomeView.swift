import SwiftUI
import QBKit

/// Home: header with pills, full-bleed rotating hero, then lazy rows. The header hides while scrolling
/// down and returns at the top.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @AppStorage("homeFeed") private var feedRaw = HomeFeed.all.rawValue
    @State private var headerVisible = true
    @State private var showSettings = false

    private var feed: HomeFeed { HomeFeed(rawValue: feedRaw) ?? .all }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            // One page per feed, created on first use and kept, so switching back is instant.
            FeedPages(selected: feed, tmdb: app.tmdb, headerVisible: $headerVisible)
            header
                .opacity(headerVisible ? 1 : 0)
                .offset(y: headerVisible ? 0 : -24)
                .allowsHitTesting(headerVisible)
                .animation(Motion.fade, value: headerVisible)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSettings) { SettingsView() }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image("Logo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)
                Text(feed.title)
                    .font(Typo.title())
                    .foregroundStyle(Theme.text)
                    .contentTransition(.opacity)
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "person.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Theme.red, in: Circle())
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(PressStyle(scale: 0.94))
                .accessibilityLabel(L("الإعدادات"))
            }
            pills
        }
        .padding(.horizontal, Theme.pad)
        .padding(.bottom, 14)
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.92), .black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -40)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    private var pills: some View {
        HStack(spacing: 7) {
            ForEach([HomeFeed.movies, .series, .arabic]) { f in
                Button {
                    withAnimation(Motion.fade) { feedRaw = (feed == f ? HomeFeed.all : f).rawValue }
                } label: {
                    CategoryPill(title: f.title, selected: feed == f)
                }
                .buttonStyle(PressStyle())
            }
            CategoriesMenu()
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
        }
    }
}

/// "التصنيفات ▾": genres and platforms in one menu.
private struct CategoriesMenu: View {
    @EnvironmentObject private var app: AppState
    @State private var movieGenres: [Genre] = []
    @State private var tvGenres: [Genre] = []
    @State private var platforms: [Platform] = []
    @State private var route: Route?

    var body: some View {
        Menu {
            if !platforms.isEmpty {
                Section(L("المنصات")) {
                    ForEach(platforms) { p in
                        Button(p.name) { route = .platform(p) }
                    }
                }
            }
            Section(L("تصنيفات الأفلام")) {
                ForEach(movieGenres) { g in
                    Button(g.name) { route = .genre(id: g.id, name: g.name, kind: .movie) }
                }
            }
            Section(L("تصنيفات المسلسلات")) {
                ForEach(tvGenres) { g in
                    Button(g.name) { route = .genre(id: g.id, name: g.name, kind: .tv) }
                }
            }
        } label: {
            CategoryPill(title: L("التصنيفات"), menu: true)
        }
        .menuOrder(.fixed)
        .navigationDestination(item: $route) { r in
            switch r {
            case .genre(let id, let name, let kind): BrowseView(source: .genre(id: id, name: name, kind: kind))
            case .platform(let p): BrowseView(source: .platform(p))
            default: EmptyView()
            }
        }
        .task {
            movieGenres = app.tmdb.cachedGenres(.movie) ?? []
            tvGenres = app.tmdb.cachedGenres(.tv) ?? []
            platforms = app.tmdb.cachedPlatforms() ?? []
            async let m = app.tmdb.genres(.movie)
            async let t = app.tmdb.genres(.tv)
            let (mg, tg) = await (m, t)
            if !mg.isEmpty { movieGenres = mg }
            if !tg.isEmpty { tvGenres = tg }
            if let p = try? await app.tmdb.platforms(maxAge: Services.Age.platforms), !p.isEmpty { platforms = p }
        }
    }
}

/// Keeps every visited feed alive and shows the selected one.
private struct FeedPages: View {
    let selected: HomeFeed
    let tmdb: TMDBClient
    @Binding var headerVisible: Bool
    @State private var visited: Set<HomeFeed> = []

    var body: some View {
        ZStack {
            ForEach(HomeFeed.allCases) { f in
                if visited.contains(f) || f == selected {
                    FeedPage(feed: f, tmdb: tmdb, active: f == selected, headerVisible: $headerVisible)
                        .opacity(f == selected ? 1 : 0)
                        .allowsHitTesting(f == selected)
                        .accessibilityHidden(f != selected)
                }
            }
        }
        .onAppear { visited.insert(selected) }
        .onChange(of: selected) { _, f in
            visited.insert(f)
            headerVisible = true
        }
    }
}

private struct FeedPage: View {
    let feed: HomeFeed
    let active: Bool
    @Binding var headerVisible: Bool
    @StateObject private var model: HomeModel
    @EnvironmentObject private var memory: SearchMemory

    init(feed: HomeFeed, tmdb: TMDBClient, active: Bool, headerVisible: Binding<Bool>) {
        self.feed = feed
        self.active = active
        _headerVisible = headerVisible
        _model = StateObject(wrappedValue: HomeModel(feed: feed, tmdb: tmdb))
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Theme.rowGap) {
                HeroCarousel(model: model, active: active)
                ForEach(feed.rows) { spec in
                    HomeRow(spec: spec, model: model)
                }
                TabBarSpacer()
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top < 60
        } action: { _, atTop in
            if active, atTop != headerVisible { headerVisible = atTop }
        }
        .refreshable { await model.refresh() }
        .task {
            model.attach(memory)
            await model.loadHero()
        }
    }
}
