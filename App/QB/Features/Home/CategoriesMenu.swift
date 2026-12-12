import SwiftUI
import QBKit

/// QBB2-19 (TryBox): the التصنيفات ▾ chip opens this drop-down list under the chips, at the chip's side (QBB2-20:
/// HomeView places it below the chips and clamps its height to the screen; the list's own frame is never fed back).
/// QBB2-53: short and tidy, and it handles like an Apple menu:
/// - the other Home pages (أنمي / كوري / أطفال; picked one opens in place, its name then shows on the chip) and the
///   language sections (تركي / آسيوي / هندي),
/// - then two groups that open in place: التصنيفات (every genre once) and المنصات. صندوقي and بحث are gone (tab bar).
/// The surface is the system Liquid Glass (iOS 26); the rows carry no glass. The row under the finger - and, while
/// no finger is on the list, the Home page that is showing - wears the white chip pill with black ink, the same pill
/// as أفلام / مسلسلات. Press and hold (on the chip or on the list), then slide: the pill follows the finger row to
/// row with a short spring and a selection tick, and lifting the finger picks that row. A plain tap picks too; a
/// quick swipe scrolls the list (rubber-band at the ends).
struct CategoriesMenu: View {
    let selectedFeed: HomeFeed
    /// QBB2-20: the tallest it may be - the room Home has under the chips and above the tab bar (scrolls inside).
    var maxHeight: CGFloat = 520
    /// Press-and-drag state, shared with the chip (a long press on the chip slides straight into the list).
    @ObservedObject var drag: MenuDrag
    let pickFeed: (HomeFeed) -> Void
    let close: () -> Void
    @EnvironmentObject private var app: AppState
    @State private var genres: [MergedGenre] = []
    @State private var platforms: [Platform] = []
    /// The group opened in place (one at a time).
    @State private var expanded: MenuGroup?
    @Namespace private var pillNS

    /// Home pages that are not in the chip row.
    static let menuFeeds: [HomeFeed] = [.anime, .korean, .kids]
    private static let regions: [RegionCatalog] = [.turkish, .asian, .indian]

    static let width: CGFloat = 250
    private static let rowHeight: CGFloat = 40
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    /// Where the white pill sits: under the finger, else on the Home page that is showing.
    private var pillRow: MenuRow? {
        if let h = drag.highlighted { return h }
        if drag.dragging { return nil }
        return Self.menuFeeds.contains(selectedFeed) ? .feed(selectedFeed) : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.menuFeeds) { f in
                        row(.feed(f), id: "pill.\(f.rawValue)") { lit in
                            label(f.title, icon: Self.icon(f), lit: lit, bold: f == selectedFeed)
                        }
                        .accessibilityAddTraits(f == selectedFeed ? .isSelected : [])
                    }
                    ForEach(Self.regions, id: \.self) { r in
                        row(.region(r), id: "menu.region.\(r.rawValue)") { lit in
                            label(r.title, icon: Self.icon(r), lit: lit)
                        }
                    }
                    divider
                    group(.genres, title: L("التصنيفات"), icon: "square.grid.2x2", id: "menu.genres")
                    if expanded == .genres {
                        ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                            if route(g) != nil {
                                row(.genre(i), id: "genre.panel.\(i)") { lit in label(g.name, lit: lit, inset: true) }
                            }
                        }
                    }
                    if !platforms.isEmpty {
                        group(.platforms, title: L("المنصات"), icon: "tv", id: "menu.platforms")
                        if expanded == .platforms {
                            ForEach(Array(platforms.enumerated()), id: \.element.id) { i, p in
                                row(.platform(i), id: "menu.platform.\(i)") { lit in
                                    label(PlatformList.shortName(p.name), lit: lit, inset: true)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
                // The pill glides row to row on a short spring (Reduce Motion: it just moves).
                .animation(Motion.reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86), value: pillRow)
            }
            .scrollIndicators(.visible)
            .scrollBounceBehavior(.basedOnSize)
            // While a finger is sliding over the rows the list holds still (the slide picks, it does not scroll).
            .scrollDisabled(drag.dragging)
            .onChange(of: expanded) { _, g in
                guard let g else { return }
                withAnimation(Motion.reduceMotion ? nil : GlassMotion.pour) { proxy.scrollTo(MenuRow.group(g), anchor: .top) }
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(Self.shape)
        // Where the list is on screen, for the finger only (never read back into its own layout - QBB2-20).
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("homeRoot")) } action: { drag.listFrame = $0 }
        // Press and hold anywhere on the list, then slide.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.2)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("homeRoot")))
                .onChanged { v in
                    switch v {
                    case .second(true, let d):
                        if !drag.dragging { drag.begin() }
                        if let d { drag.move(to: d.location) }
                    default: break
                    }
                }
                .onEnded { _ in drag.end() }
        )
        // QBB2-19/53: the system Liquid Glass on iOS 26 (glassEffect with the menu tint; nothing drawn over it, no glass
        // inside it); the solid #262628 card with its light rim before.
        .glassSurface(Self.shape, style: .menu) {
            Self.shape.fill(Color(red: 38 / 255, green: 38 / 255, blue: 40 / 255))
                .overlay(Self.shape.strokeBorder(Color.white.opacity(0.10), lineWidth: Theme.hair))
        }
        // QBB2-21: the drop shadow only before iOS 26 (system glass casts its own depth).
        .modifier(GlassFallbackShadow(radius: CGFloat(24), y: CGFloat(12)))
        .screenID("genres.panel")
        .onAppear { drag.perform = { perform($0) } }
        .onDisappear {
            drag.perform = nil
            drag.reset()
        }
        .task { await load() }
    }

    // MARK: rows

    /// One row: a button (a plain tap picks it) that reports where it is so a sliding finger can find it.
    private func row<C: View>(_ r: MenuRow, id: String, @ViewBuilder content: @escaping (Bool) -> C) -> some View {
        Button { tapped(r) } label: {
            content(pillRow == r)
                .padding(.horizontal, 20)
                .frame(height: Self.rowHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if pillRow == r {
                        // The same white pill as the selected أفلام / مسلسلات chip.
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .matchedGeometryEffect(id: "menu.pill", in: pillNS)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle(row: r, drag: drag))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("homeRoot")) } action: { drag.frames[r] = $0 }
        .onDisappear { drag.frames[r] = nil }
        .id(r)
        .accessibilityIdentifier(id)
    }

    /// A group header (التصنيفات / المنصات): opens its rows in place, the chevron turns.
    private func group(_ g: MenuGroup, title: String, icon: String, id: String) -> some View {
        row(.group(g), id: id) { lit in
            HStack(spacing: 12) {
                label(title, icon: icon, lit: lit, bold: true)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(lit ? Theme.onAccent : Color.white.opacity(0.5))
                    .rotationEffect(.degrees(expanded == g ? 180 : 0))
            }
        }
        .accessibilityAddTraits(expanded == g ? .isSelected : [])
    }

    private func label(_ title: String, icon: String? = nil, lit: Bool, bold: Bool = false, inset: Bool = false) -> some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(lit ? Theme.onAccent : Theme.accent)
                    .frame(width: 22)
            } else if inset {
                // Group rows line up under their group's title.
                Color.clear.frame(width: 22, height: 1)
            }
            Text(title)
                .font(AppFont.font(15, bold || lit ? .semibold : .regular))
                .foregroundStyle(lit ? Theme.onAccent : Theme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(height: Theme.hair)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
    }

    // MARK: picking

    /// A plain tap. Ignored right after a press-and-slide (its lift already picked).
    private func tapped(_ r: MenuRow) {
        guard !drag.active else { return }
        perform(r)
    }

    private func perform(_ r: MenuRow) {
        switch r {
        case .feed(let f):
            pickFeed(f)
        case .region(let reg):
            open(.region(reg, kind: reg.defaultKind))
        case .group(let g):
            Haptics.tick()
            withAnimation(GlassMotion.pour) { expanded = expanded == g ? nil : g }
        case .genre(let i):
            guard genres.indices.contains(i), let route = route(genres[i]) else { return }
            open(route)
        case .platform(let i):
            guard platforms.indices.contains(i) else { return }
            open(.platform(platforms[i]))
        }
    }

    /// A genre, platform or section page: opens on Home's own stack (the list closes when Home goes away).
    private func open(_ route: Route) {
        Haptics.tick()
        close()
        app.open(route, in: .home)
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
        if let p = await QBLog.attempt("home", "tmdb.platforms", { try await app.tmdb.platforms(maxAge: Services.Age.platforms) }), !p.isEmpty {
            let u = PlatformList.unique(p)
            if u != platforms { platforms = u }
        }
    }
}

enum MenuGroup: Hashable {
    case genres, platforms
}

/// A row of the التصنيفات list (genres and platforms by their place in the list).
enum MenuRow: Hashable {
    case feed(HomeFeed)
    case region(RegionCatalog)
    case group(MenuGroup)
    case genre(Int)
    case platform(Int)
}

/// QBB2-53: press-and-slide over the التصنيفات list. Held by HomeView in a plain @State box (Home never redraws on
/// it); only the list watches it. Row and list frames are written here for hit-testing the finger only - nothing
/// lays out from them, so the list's place can never chase its own frame (the QBB2-20 freeze).
@MainActor
final class MenuDrag: ObservableObject {
    /// The row under the finger (or being pressed by a plain tap).
    @Published private(set) var highlighted: MenuRow?
    /// A press-and-slide is on (the list holds still meanwhile).
    @Published private(set) var dragging = false
    /// True from the start of a press-and-slide until a moment after the lift, so the row's own tap (which may also
    /// fire on that lift) does not pick a second time, and the chip's tap does not close the list.
    private(set) var active = false
    var frames: [MenuRow: CGRect] = [:]
    var listFrame: CGRect = .zero
    /// Set by the list while it is on screen.
    var perform: ((MenuRow) -> Void)?
    private var settle: Task<Void, Never>?

    func begin() {
        settle?.cancel()
        active = true
        dragging = true
        Haptics.press()
    }

    func move(to p: CGPoint) {
        guard dragging else { return }
        let r = row(at: p)
        guard r != highlighted else { return }
        if r != nil { Haptics.tick() }
        highlighted = r
    }

    /// The finger lifted: the row under it is picked. Off every row, nothing happens (the list stays open).
    func end() {
        guard dragging else { return }
        let r = highlighted
        dragging = false
        highlighted = nil
        if let r { perform?(r) }
        settleSoon()
    }

    /// A plain tap pressing (or letting go of) a row: the pill goes under it while pressed.
    func pressed(_ r: MenuRow, _ on: Bool) {
        guard !dragging else { return }
        if on { highlighted = r } else if highlighted == r { highlighted = nil }
    }

    /// The list went away: no row, no frames. A press-and-slide still on lets go a moment later as usual.
    func reset() {
        if dragging { settleSoon() }
        dragging = false
        highlighted = nil
        frames = [:]
        listFrame = .zero
    }

    private func settleSoon() {
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.active = false
        }
    }

    private func row(at p: CGPoint) -> MenuRow? {
        guard listFrame.contains(p) else { return nil }
        return frames.first { $0.value.contains(p) }?.key
    }
}

/// A list row: no wash of its own - while pressed, the white pill slides under it (MenuDrag).
struct MenuRowStyle: ButtonStyle {
    let row: MenuRow
    let drag: MenuDrag

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, p in drag.pressed(row, p) }
    }
}
