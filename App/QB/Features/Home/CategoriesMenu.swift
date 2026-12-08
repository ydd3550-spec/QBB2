import SwiftUI
import QBKit

/// QBB2-19 (TryBox): the التصنيفات ▾ chip opens this drop-down list under the chips, at the chip's side (QBB2-20:
/// HomeView places it below the chips and clamps its height to the screen). Four groups:
/// the other Home pages and the language sections (red icons; a Home page opens in place and its name then shows on
/// the chip), صندوقي and بحث, التصنيفات (every genre once) and المنصات. Scrolls when taller than the screen allows.
/// The genre and platform pages open on Home's own stack.
struct CategoriesMenu: View {
    let selectedFeed: HomeFeed
    /// QBB2-20: the tallest it may be - the room Home has under the chips and above the tab bar (scrolls inside).
    var maxHeight: CGFloat = 520
    let pickFeed: (HomeFeed) -> Void
    let close: () -> Void
    @EnvironmentObject private var app: AppState
    @State private var genres: [MergedGenre] = []
    @State private var platforms: [Platform] = []

    /// Home pages that are not in the chip row.
    static let menuFeeds: [HomeFeed] = [.anime, .korean, .kids]
    private static let regions: [RegionCatalog] = [.turkish, .asian, .indian]

    static let width: CGFloat = 250

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.menuFeeds) { f in
                    Button { pickFeed(f) } label: {
                        row(f.title, icon: Self.icon(f), selected: f == selectedFeed)
                    }
                    .buttonStyle(MenuRowStyle())
                    .accessibilityIdentifier("pill.\(f.rawValue)")
                    .accessibilityAddTraits(f == selectedFeed ? .isSelected : [])
                }
                ForEach(Self.regions, id: \.self) { r in
                    link(.region(r, kind: r.defaultKind), id: "menu.region.\(r.rawValue)") {
                        row(r.title, icon: Self.icon(r))
                    }
                }
                divider
                Button { close(); app.tab = .mybox } label: { row(L("صندوقي"), icon: "bookmark") }
                    .buttonStyle(MenuRowStyle())
                    .accessibilityIdentifier("menu.mybox")
                Button { close(); app.tab = .search } label: { row(L("بحث"), icon: "magnifyingglass") }
                    .buttonStyle(MenuRowStyle())
                    .accessibilityIdentifier("menu.search")
                divider
                header(L("التصنيفات"))
                if genres.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonBox(width: CGFloat(120), height: CGFloat(12), radius: CGFloat(4))
                            .frame(height: 40)
                            .padding(.horizontal, 20)
                    }
                }
                ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                    if let r = route(g) {
                        link(r, id: "genre.panel.\(i)") { row(g.name) }
                    }
                }
                if !platforms.isEmpty {
                    divider
                    header(L("المنصات"))
                    ForEach(Array(platforms.enumerated()), id: \.element.id) { i, p in
                        link(.platform(p), id: "menu.platform.\(i)") { row(PlatformList.shortName(p.name)) }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.visible)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        // QBB2-19 (Liquid Glass UI Menu): dark Liquid Glass on iOS 26; the solid #262628 card with its light rim before.
        // QBB2-20: no glassEffectID morph with the chip any more (it took part in the freeze on opening the list).
        .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), style: .menu) {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 38 / 255, green: 38 / 255, blue: 40 / 255))
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: Theme.hair))
        // QBB2-21 (keep glass light): the big drop shadow only before iOS 26 - over system glass it forces an
        // off-screen pass every frame of the pour and flattens the glass; the system glass casts its own depth.
        .modifier(GlassFallbackShadow(radius: CGFloat(24), y: CGFloat(12)))
        .screenID("genres.panel")
        .task { await load() }
    }

    // MARK: pieces

    private func row(_ title: String, icon: String? = nil, selected: Bool = false) -> some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.red)
                    .frame(width: 22)
            }
            Text(title)
                .font(.system(size: 15, weight: selected ? .bold : .regular))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            if selected {
                // QBB2-19 (Liquid Glass UI Checkbox): the mark under a clear glass cap on iOS 26.
                GlassCheck(color: Theme.red, size: CGFloat(13))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 40)
        .contentShape(Rectangle())
    }

    private func link<L: View>(_ route: Route, id: String, @ViewBuilder label: () -> L) -> some View {
        NavigationLink(value: route) { label() }
            .buttonStyle(MenuRowStyle())
            .accessibilityIdentifier(id)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(height: Theme.hair)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.5))
            .padding(.horizontal, 20)
            .frame(height: 30, alignment: .center)
            .accessibilityAddTraits(.isHeader)
    }

    private func route(_ g: MergedGenre) -> Route? {
        g.movieID.map { .genre(id: $0, name: g.name, kind: .movie) } ?? g.tvID.map { .genre(id: $0, name: g.name, kind: .tv) }
    }

    static func icon(_ f: HomeFeed) -> String {
        switch f {
        case .anime: "sparkles"
        case .korean: "k.circle"
        case .kids: "balloon.2"
        default: "film"
        }
    }

    static func icon(_ r: RegionCatalog) -> String {
        switch r {
        case .turkish: "moon.stars"
        case .asian: "globe.asia.australia"
        case .indian: "sun.max"
        case .korean: "k.circle"
        case .arabic: "moon"
        }
    }

    private func load() async {
        let cm = app.tmdb.cachedGenres(.movie) ?? [], ct = app.tmdb.cachedGenres(.tv) ?? []
        if !cm.isEmpty || !ct.isEmpty { genres = GenreMerge.merge(movie: cm, tv: ct) }
        if let p = app.tmdb.cachedPlatforms() { platforms = PlatformList.unique(p) }
        async let m = app.tmdb.genres(.movie)
        async let t = app.tmdb.genres(.tv)
        let (mg, tg) = await (m, t)
        if !mg.isEmpty || !tg.isEmpty {
            let merged = GenreMerge.merge(movie: mg, tv: tg)
            if merged != genres { genres = merged }
        }
        if let p = try? await app.tmdb.platforms(maxAge: Services.Age.platforms), !p.isEmpty {
            let u = PlatformList.unique(p)
            if u != platforms { platforms = u }
        }
    }
}

/// A drop-down row: a light grey wash under the finger, no movement.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.08 : 0))
            .onChange(of: configuration.isPressed) { _, p in if p { Haptics.tick() } }
    }
}
