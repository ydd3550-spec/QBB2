import SwiftUI
import QBKit

/// Home: header with pills, full-bleed hero, اقتراحات لك (Picks for you) + moods, then rows in his order.
/// The header hides while scrolling down and returns at the top. No pull to refresh (Home refreshes quietly on its
/// own). QBB2-14: the natural iPhone rubber-band bounce is back at the edges (it was off since QBB2-9).
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @AppStorage("homeFeed") private var feedRaw = HomeFeed.all.rawValue
    @State private var headerVisible = true
    /// QBB2-19: the التصنيفات drop-down is open.
    @State private var showCategories = false
    @Namespace private var pillNS
    /// QBB2-19 (Liquid Glass UI Tabs): the chip selection travels as a clear lens on iOS 26.
    @StateObject private var lens = LensTravel()
    /// QBB2-19 (Liquid Glass UI Menu): where the التصنيفات chip is, in the header's space, so the list grows out of
    /// the chip and folds back into it. QBB2-20: kept in a plain box (writing it never redraws Home), read once when
    /// the list opens; the list's own frame is no longer measured (see layoutForMenu).
    @State private var chipGeometry = ChipGeometry()
    /// QBB2-20: where the list sits (its top under the chips, its tallest height, the point it grows from), worked
    /// out once when it opens from the chip's place and the screen's size - never recomputed while it moves.
    @State private var menuLayout = MenuLayout()
    /// QBB2-53: press-and-slide over the list (kept in a plain box: only the list watches it, Home never redraws).
    @State private var menuDrag = MenuDrag()
    @Environment(\.layoutDirection) private var direction

    private var feed: HomeFeed { HomeFeed(rawValue: feedRaw) ?? .all }

    /// QBB2-17: header height (title row + chips); the hero card starts under it.
    /// QBB2-26 (compact): 40 pt title row + 44 pt chip row (36 pt chips) + gaps = 96 (was 104).
    static let headerHeight: CGFloat = 96

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            // QBB2-14: My Box is read here, not watched: each feed uses it once, when its page is first built (a
            // My Box tap used to redraw all of Home for nothing). A page built later still gets the list of that time.
            FeedPages(selected: feed, tmdb: app.tmdb, saved: app.library.items, headerVisible: $headerVisible)
            if showCategories {
                // A tap anywhere outside the drop-down closes it.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { closeCategories() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("genres.close")
            }
            header
                .zIndex(1)
            // QBB2-20: the التصنيفات list drops DOWN from the chips. It used to hang in the header's bottom overlay,
            // pushed under it only by an explicit .bottom alignment guide; with the padding and the pour-out
            // transition around it the guide was lost, so the list's own bottom sat on the header's bottom and it
            // grew upward over the title, the clock and off the top of the screen (its top rows unreachable). Now it
            // is laid out in Home's own space: a fixed gap the height of the header, then the list at the chip's
            // side, its height clamped to the room left above the tab bar (it scrolls inside).
            VStack(alignment: .trailing, spacing: 0) {
                Color.clear.frame(height: menuLayout.top).allowsHitTesting(false)
                if showCategories {
                    CategoriesMenu(selectedFeed: feed, maxHeight: menuLayout.maxHeight, drag: menuDrag, pickFeed: { f in
                        Haptics.tick()
                        pick(f)
                        closeCategories()
                    }, close: { closeCategories() })
                    // QBB2-19: it pours out of the chip (the edge facing it leads) and folds back into it.
                    .transition(.pourOut(from: menuLayout.anchor))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, Theme.pad)
            .allowsHitTesting(showCategories)
            .zIndex(2)
        }
        .coordinateSpace(.named("homeRoot"))
        // Home's size, kept in the plain box (never redraws Home); read once when the list opens.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { chipGeometry.rootSize = $0 }
        .onChange(of: headerVisible) { _, v in if !v { closeCategories() } }
        .onChange(of: app.tab) { _, _ in closeCategories() }
        // A genre, platform or section opened from the list: the list is closed when he comes back.
        .onDisappear { showCategories = false }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { HomeChrome.shared.setAtTop(headerVisible) }
        .onChange(of: headerVisible) { _, top in HomeChrome.shared.setAtTop(top) }
        .screenID("home")
    }

    /// QBB2-17 (TryBox look): a solid black header pinned at the top - the logo and the page title stay, the chips
    /// fold away while scrolling down and come back at the top.
    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                QLogoMark(progress: 1, size: 24)
                    .accessibilityHidden(true)
                // Mix: a 1 x 18 hairline between the mark and the page title.
                Rectangle().fill(Theme.hairline2).frame(width: Theme.hair, height: 18)
                    .accessibilityHidden(true)
                Text(feed.title)
                    .typeStyle(.title2)
                    .foregroundStyle(Theme.text)
                    .contentTransition(.opacity)
                Spacer()
                // QBB2-40: profiles removed from the app (his request); the app stays on the main profile.
                // Redesign: the profile button is a round Liquid Glass button (solid when glass is off).
                GlassButton(icon: "person.fill", size: Theme.headerIcon, style: .chrome) { app.showSettings = true }
                    .frame(height: 40)
                    .accessibilityLabel(L("الإعدادات"))
                    .accessibilityIdentifier("home.settings")
            }
            .frame(height: 40)
            if headerVisible {
                pills
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.bottom, 6)
        .background {
            // QBB2-19: see-through at the top so the hero's glow shows behind the chips (TryBox); solid once scrolled.
            Theme.bg.opacity(headerVisible ? 0 : 1)
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.hairline).frame(height: Theme.hair).opacity(headerVisible ? 0 : 1)
                }
        }
        .animation(Motion.fade, value: headerVisible)
        // QBB2-20: no GlassEffectContainer / glassEffectID morph between the chip (inside the sideways ScrollView)
        // and the list any more - with the list measuring its own moving frame it never settled and froze Home on a
        // tap on التصنيفات. The list is still dark Liquid Glass and still pours out of the chip.
    }

    /// QBB2-20: a chip (or a Home page in the list) picked. The page swaps at once - FeedPages takes this change
    /// with no animation - and only the white chip slides over in 0.18 s. A tap on the selected chip goes back to
    /// the main page (everything). No travelling glass lens here any more: it held the white chip back for about
    /// 0.6 s and, with its 0.36 s spring carried into the page swap, the new page faded in like slow motion.
    private func pick(_ f: HomeFeed) {
        let next: HomeFeed = feed == f ? .all : f
        // QBB2-21: the white chip glides on the control spring (retargets if he taps another chip mid-slide); the
        // page itself still swaps at once (FeedPages drops the animation).
        // QBB2-50: a short, firm curve (0.18 s) so the white chip lands right away, like a system segmented control.
        withAnimation(Motion.reduceMotion ? nil : .easeOut(duration: 0.18)) { feedRaw = next.rawValue }
    }

    private func openCategories() {
        guard !showCategories else { return }
        menuLayout = layoutForMenu()
        withAnimation(GlassMotion.pour) { showCategories = true }
    }

    private func closeCategories() {
        guard showCategories else { return }
        withAnimation(GlassMotion.fold) { showCategories = false }
    }

    /// أفلام / مسلسلات / عربي, then التصنيفات ▾ (QBB2-19 order). QBB2-20: no الكل chip - with no chip selected Home
    /// shows everything (the main page), and a tap on the selected chip goes back to it. Nothing is added or removed
    /// when a chip is picked, so the strip never shifts under his finger (UI tests check it). It starts at the
    /// leading edge (right in Arabic) and only moves when he scrolls it.
    private var pills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                // QBB2-19: reading order follows the language - أفلام / مسلسلات / عربي first (from the far right in
                // Arabic, the far left in English), then التصنيفات ▾ (still on screen, as in TryBox).
                ForEach(Array(HomeFeed.pills.prefix(3))) { f in feedPill(f) }
                // QBB2-19 (TryBox): التصنيفات ▾ opens the drop-down; while one of its Home pages is shown, the chip
                // carries that page's name and is the selected (white) chip.
                let menuFeed = CategoriesMenu.menuFeeds.contains(feed)
                Button {
                    // QBB2-53: the lift of a press-and-slide that started on the chip is not a tap.
                    guard !menuDrag.active else { return }
                    Haptics.tick()
                    if showCategories { closeCategories() } else { openCategories() }
                } label: {
                    CategoryPill(title: menuFeed ? feed.title : L("التصنيفات"), selected: menuFeed && !lens.moving, menu: true, drawsSelection: false)
                        .lensMagnified(menuFeed && lens.moving)
                        .background {
                            if menuFeed {
                                Capsule()
                                    .fill(Theme.accent)
                                    .opacity(lens.moving ? 0 : 1)
                                    .padding(.vertical, 4)
                                    .matchedGeometryEffect(id: "pill", in: pillNS)
                            }
                        }
                        .overlay { lensCarrier(menuFeed) }
                        // While the list is out the chip's label fades, as the web kit's menu button does.
                        .opacity(showCategories && GlassMotion.hasGlass ? 0.3 : 1)
                }
                .buttonStyle(JellyPressStyle(haptic: false))
                .accessibilityIdentifier("pill.categories")
                .accessibilityAddTraits(menuFeed ? .isSelected : [])
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("homeRoot")) } action: { chipGeometry.chip = $0 }
                // QBB2-53 (like an Apple menu button): press and hold the chip - the list opens - then slide down
                // into it; the white pill follows the finger and lifting it picks that row.
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.25)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("homeRoot")))
                        .onChanged { v in
                            guard case .second(true, let d) = v else { return }
                            if !menuDrag.dragging {
                                openCategories()
                                menuDrag.begin()
                            }
                            if let d { menuDrag.move(to: d.location) }
                        }
                        .onEnded { _ in menuDrag.end() }
                )
            }
            .padding(.horizontal, Theme.pad)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Theme.pad)
        .screenID("home.pills")
    }

    private func feedPill(_ f: HomeFeed) -> some View {
        Button {
            Haptics.tick()
            pick(f)
        } label: {
            CategoryPill(title: f.title, selected: feed == f && !lens.moving, drawsSelection: false)
                .lensMagnified(feed == f && lens.moving)
                .background {
                    if feed == f {
                        Capsule()
                            .fill(Theme.accent)
                            .opacity(lens.moving ? 0 : 1)
                            .padding(.vertical, 4)
                            .matchedGeometryEffect(id: "pill", in: pillNS)
                    }
                }
                .overlay { lensCarrier(feed == f) }
        }
        .buttonStyle(JellyPressStyle(haptic: false))
        .accessibilityIdentifier("pill.\(f.rawValue)")
        .accessibilityAddTraits(feed == f ? .isSelected : [])
    }

    /// The travelling lens over the selected chip (clear glass only while it moves, iOS 26).
    @ViewBuilder
    private func lensCarrier(_ selected: Bool) -> some View {
        if selected {
            GlassLens(shape: Capsule(), on: lens.moving)
                .padding(.vertical, 4)
                .matchedGeometryEffect(id: "lens", in: pillNS)
        }
    }

    /// Where the list goes, worked out once when it opens. QBB2-20: only from the chip's place and Home's size, in
    /// Home's own space (its top is under the status bar) - never from the list's measured frame. That frame includes
    /// the list's own grow transform, so feeding it back into the transition's anchor made every pass move the frame
    /// again and SwiftUI never finished the update (the freeze). The top is just under the chips (never above the
    /// top of Home's safe area); the height is what is left above the floating tab bar (scrolls inside).
    private func layoutForMenu() -> MenuLayout {
        let chip = chipGeometry.chip
        let root = chipGeometry.rootSize
        let measured = chip.width > 0 && chip.height > 0
        let top: CGFloat = measured ? max(chip.maxY + CGFloat(8), CGFloat(0)) : HomeView.headerHeight
        // QBB2-33: Home's size already stops above the system tab bar (its safe area); a small gap stays clear.
        let bottomReserve: CGFloat = CGFloat(12)
        let room: CGFloat = root.height > 0 ? root.height - top - bottomReserve : CGFloat(520)
        let maxHeight: CGFloat = min(max(room, CGFloat(160)), CGFloat(520))
        guard measured, root.width > 0 else { return MenuLayout(top: top, maxHeight: maxHeight, anchor: .top) }
        let w: CGFloat = CategoriesMenu.width
        let minX: CGFloat = direction == .rightToLeft ? Theme.pad : root.width - Theme.pad - w
        let x: CGFloat = (chip.midX - minX) / w
        let y: CGFloat = (chip.midY - top) / maxHeight
        let anchor = UnitPoint(x: min(max(x, CGFloat(0)), CGFloat(1)), y: min(max(y, CGFloat(-0.2)), CGFloat(0)))
        return MenuLayout(top: top, maxHeight: maxHeight, anchor: anchor)
    }
}

/// QBB2-20: the التصنيفات list's place, fixed when it opens.
private struct MenuLayout {
    var top: CGFloat = HomeView.headerHeight
    var maxHeight: CGFloat = 520
    var anchor: UnitPoint = .top
}

/// QBB2-20: the التصنيفات chip's place, written by onGeometryChange without redrawing Home (a class held in @State).
private final class ChipGeometry {
    var chip: CGRect = .zero
    var rootSize: CGSize = .zero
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
                    .font(AppFont.font(17, .bold))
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
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
            .zIndex(1)
            GeometryReader { geo in
                let tileW = floor((geo.size.width - Theme.pad * 2 - 8) / 2)
                ScrollView(.vertical) {
                    let cols = [GridItem(.fixed(tileW), spacing: 8), GridItem(.fixed(tileW), spacing: 8)]
                    LazyVGrid(columns: cols, spacing: 8) {
                        RegionTiles(kind: nil, width: tileW, height: 96, idPrefix: "region.panel")
                        if genres.isEmpty {
                            ForEach(0..<10, id: \.self) { _ in SkeletonBox(width: tileW, height: 96, radius: 16) }
                        }
                        ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                            if let r = route(g) {
                                NavigationLink(value: r) {
                                    GenreTile(name: g.name, index: i, genreID: g.movieID ?? g.tvID,
                                              kind: g.movieID != nil ? .movie : .tv, width: tileW, height: 96)
                                }
                                .buttonStyle(ColorOnPressStyle(haptic: false))
                                .tapHaptic()
                                .zoomSource(r)
                                .accessibilityIdentifier("genre.panel.\(i)")
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 12)
                    PageEndSpacer()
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
    /// Feeds kept alive, oldest first.
    @State private var alive: [HomeFeed] = []

    var body: some View {
        ZStack {
            ForEach(HomeFeed.allCases) { f in
                if alive.contains(f) || f == selected {
                    FeedPage(feed: f, tmdb: tmdb, saved: saved, active: f == selected, headerVisible: $headerVisible)
                        .opacity(f == selected ? 1 : 0)
                        .allowsHitTesting(f == selected)
                        .accessibilityHidden(f != selected)
                        // QBB2-15: tiles on a hidden feed never answer a zoom (ZoomRoute).
                        .environment(\.zoomScope, f == selected ? "" : "off.\(f)")
                }
            }
        }
        // QBB2-20: a chip tap swaps the page at once. The tap's animation (the white chip's short slide) never
        // reaches the pages, so the new page is not faded/sprung in like slow motion.
        .transaction(value: selected) { t in
            t.animation = nil
            t.disablesAnimations = true
        }
        .onAppear { keep(selected) }
        // QBB2-50: build أفلام / مسلسلات / عربي quietly a moment after launch, one at a time, so a chip tap only
        // shows a page that is already made (building it on the tap was the slow switch).
        .task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            for f in FeedPages.warm where !alive.contains(f) {
                guard !Task.isCancelled else { return }
                alive.append(f)
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        .onChange(of: selected) { _, f in
            keep(f)
            headerVisible = true
        }
    }

    private func keep(_ f: HomeFeed) {
        var list = alive.filter { $0 != f }
        list.append(f)
        // QBB2-50: the main page and the three chip pages stay alive; of the التصنيفات pages only the last one.
        let warm = Set(FeedPages.warm).union([HomeFeed.all])
        let menu = list.filter { !warm.contains($0) }
        let kept = Set(menu.suffix(1)).union(list.filter { warm.contains($0) })
        alive = list.filter { kept.contains($0) }
    }

    /// QBB2-50: the chip pages made ahead of time.
    static let warm: [HomeFeed] = [.movies, .series, .arabic]
}

private struct FeedPage: View {
    let feed: HomeFeed
    let active: Bool
    @Binding var headerVisible: Bool
    @StateObject private var model: HomeModel
    @EnvironmentObject private var memory: SearchMemory
    @EnvironmentObject private var app: AppState
    @State private var mood: Mood?
    @State private var width: CGFloat = 393
    /// QBB2-14: whether the hero is on screen and whether the page is moving live in a small object that only the
    /// hero watches (held, not watched, here), so the start and end of every scroll no longer rebuild the page.
    @State private var scroll = FeedScroll()
    /// QBB2-21: how far Home is pulled down past its top (only the hero's stretch wrapper watches it).
    @State private var pull = PullStretch()
    /// Redesign: the hero slide's colour (held, not watched: only the hero's fade and the wash draw it).
    @State private var wash = HeroWash()

    init(feed: HomeFeed, tmdb: TMDBClient, saved: [MediaItem], active: Bool, headerVisible: Binding<Bool>) {
        self.feed = feed
        self.active = active
        _headerVisible = headerVisible
        _model = StateObject(wrappedValue: HomeModel(feed: feed, tmdb: tmdb, saved: saved))
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Theme.rowGap) {
                // Mix (Apple TV look): the hero is full bleed, from the very top of the screen (under the status bar
                // and the see-through header) to both edges. QBB2-17 had it as an inset card under the header.
                // QBB2-21: pulled down at the top, the hero stretches with the rubber-band and springs back with it
                // (PullStretch; capped).
                PullStretchView(pull, shape: AnyShape(HeroCarousel.shape), maxScale: CGFloat(1.15)) {
                    FeedHero(model: model, active: active && app.tab == .home, scroll: scroll, wash: wash)
                }
                // Redesign: the slide's colour carries on under the hero and fades into the black page over the
                // first shelves (a plain gradient behind the rows; the rows draw over it).
                .background(alignment: .bottom) {
                    HeroWashView(wash: wash, height: Self.washHeight)
                        .offset(y: Self.washHeight)
                }
                picksRow
                if feed == .all {
                    HomeContinueRow(snowSeason: Seasonal.isChristmasSeason(rowTitles: model.visibleSpecs.map(\.title)))
                }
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
                PageEndSpacer()
            }
            .animation(Motion.open, value: mood)
        }
        .onChange(of: mood) { _, m in
            model.moodSpec = m.map { HomeFeed.moodRow($0, kind: feed.moodKind) }
        }
        .scrollIndicators(.hidden)
        // Mix: the page starts under the status bar so the hero runs to the top of the glass.
        .ignoresSafeArea(.container, edges: .top)
        .scrollsToTopOnReselect(.home, enabled: active)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, y in
            guard active else { return }
            pull.update(offsetY: y)
            let top = y < 60
            if top != headerVisible { headerVisible = top }
            let heroVisible = y < 360
            if heroVisible != scroll.heroOnScreen { scroll.heroOnScreen = heroVisible }
            // Mix: the hero runs under the status bar again while it is still up there.
            let under = y < 300
            HomeChrome.shared.setHeroUnderBar(under)
        }
        .onScrollPhaseChange { _, new in
            guard active else { return }
            let moving = new != .idle
            if moving != scroll.moving { scroll.moving = moving }
        }
        .task {
            model.attach(memory)
            await model.loadHero()
        }
    }

    /// How far the colour wash reaches under the hero.
    static let washHeight: CGFloat = 420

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
        .frame(height: Theme.pillHeight)
    }

    private var picksButton: some View {
        Button {
            let pool = model.surprisePool(mood: mood)
            guard pool.count >= 2 else { Haptics.error(); return }
            app.surprise = SurpriseRequest(pool: pool)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "dice.fill").font(.system(size: 14, weight: .bold))
                Text(L("اقتراحات لك")).font(AppFont.font(14, .bold))
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 15)
            .frame(height: Theme.pillHeight)
            .background(Theme.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("surprise.button")
    }
}

/// QBB2-14: one feed page's scroll state, watched only by its hero.
@MainActor
private final class FeedScroll: ObservableObject {
    @Published var heroOnScreen = true
    @Published var moving = false
}

/// QBB2-14: the hero, the only part of the page that follows the scroll state (the same values it got before).
private struct FeedHero: View {
    let model: HomeModel
    let active: Bool
    @ObservedObject var scroll: FeedScroll
    let wash: HeroWash

    var body: some View {
        HeroCarousel(model: model, active: active, onScreen: scroll.heroOnScreen, scrolling: scroll.moving, wash: wash)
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
                Text(mood.title).font(AppFont.font(14, .bold))
            }
            .foregroundStyle(selected ? Theme.onAccent : Color.white)
            .padding(.horizontal, 15)
            .frame(height: Theme.pillHeight)
            // Chips are capsules; unselected near-black with a hairline, selected in the accent.
            .background(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.raised), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.14), lineWidth: Theme.hair))
            .contentShape(Capsule())
            .animation(Motion.control, value: selected)
        }
        .buttonStyle(PressStyle(haptic: false))
        .accessibilityIdentifier("mood.\(mood.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
