import SwiftUI
import QBKit

// MARK: - Title and person pages open as Apple TV style cards (CardSheet.swift)

/// Opens a title or person page as a card over the current screen.
struct PresentAction {
    let action: (Route) -> Void
    func callAsFunction(_ route: Route) { action(route) }
}

private struct PresentKey: EnvironmentKey {
    static let defaultValue = PresentAction { route in
        MainActor.assumeIsolated { CardStack.shared.present(route) }
    }
}

extension EnvironmentValues {
    var present: PresentAction {
        get { self[PresentKey.self] }
        set { self[PresentKey.self] = newValue }
    }
}

struct IdentifiedRoute: Identifiable {
    let id = UUID()
    let route: Route
    /// QBB2-21: the tapped poster's frame on screen (global points); the card grows out of it. Nil: rises from below.
    var source: CGRect? = nil
}

/// The page for any route.
struct RouteView: View {
    let route: Route

    var body: some View {
        // QBB2-24: a Kids profile only opens titles meant for children.
        if !ProfileGate.allows(route) {
            KidsBlockedView()
        } else {
            page
        }
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .title(let item, let source):
            DetailsView(item: item, source: source)
        case .person(let id, let name, let profile):
            PersonView(id: id, name: name, profilePath: profile)
        case .genre(let id, let name, let kind):
            BrowseView(source: .genre(id: id, name: name, kind: kind))
        case .platform(let p):
            BrowseView(source: .platform(p))
        case .list(let title, let path, let query, let kind, let ranked):
            BrowseView(source: .list(title: title, path: path, query: query, kind: kind, ranked: ranked))
        case .genres:
            GenrePanel()
        case .region(let r, let kind):
            RegionView(region: r, kind: kind)
        }
    }
}

// MARK: - Root

/// Four tabs kept alive (instant switching, each keeps its scroll and pages) above a solid tab bar.
struct RootView: View {
    @EnvironmentObject private var app: AppState
    @State private var loaded: Set<AppTab> = []
    @ObservedObject private var cards = CardStack.shared
    @State private var launching = !RootView.didLaunch && !ProcessInfo.processInfo.arguments.contains("-QBSkipLaunch")
    /// The launch animation plays once per app run (not again after a language switch).
    static var didLaunch = false
    /// The keyboard is up: the tab bar steps out of the way (it used to sit on top of the keyboard).
    @State private var keyboardUp = false

    var body: some View {
        let covered = !cards.isEmpty
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            ZStack(alignment: .bottom) {
                ForEach(AppTab.allCases) { tab in
                    if loaded.contains(tab) || tab == app.tab {
                        TabRoot(tab: tab)
                            .opacity(tab == app.tab ? 1 : 0)
                            .allowsHitTesting(tab == app.tab)
                            .accessibilityHidden(tab != app.tab)
                    }
                }
                // QBB2-19: no shade under the status bar (it dimmed the header buttons); pages run to the top.
                if !keyboardUp {
                    // QBB2-20 (real Liquid Glass): no page-colour fade under the bar any more. It was an 85-100 % opaque
                    // #0A0A0C band right behind the capsule, so the glass only had flat black to refract and read as a
                    // solid dark-grey pill. The pages now scroll straight under the glass (TabBarSpacer keeps the last
                    // rows reachable) and the bar bends whatever passes behind it.
                    QTabBar(selection: $app.tab) { app.reselect($0) }
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                        // QBB2-26 (compact): the bar floats 14 pt above the screen's bottom edge (iOS 26 style, inside
                        // the screen's corner curve) instead of on top of the home-indicator inset.
                        .ignoresSafeArea(.container, edges: .bottom)
                        .transition(.opacity)
                }
            }
            // Behind a card the screen stays exactly as it is (full size, still); the card slides over it.
            // It is hidden from VoiceOver and UI queries while covered (the card is modal).
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            .animation(Motion.quickFade, value: keyboardUp)
            CardLayer(stack: cards)
                .zIndex(4)
            // QBB2-22: the film shrunk into the floating mini player (Features/Player/MiniPlayer.swift).
            MiniPlayerHost()
                .zIndex(4.5)
            // QBB2-20: Settings (and the outside players page it opens) is a full-screen page presented from QBApp.
            if let t = app.trailer {
                // The trailer window, as on the website: dark glass over whatever is on screen.
                TrailerModal(request: t) { app.trailer = nil }
                    .id(t.id)
                    .ignoresSafeArea()
                    .zIndex(6)
            }
            if let s = app.surprise {
                SurpriseOverlay(request: s)
                    .transition(.opacity)
                    .zIndex(5)
            }
            // QBB2-24: the profile switcher (header avatar) and "مين يشاهد؟" at launch.
            ProfileOverlay()
                .zIndex(9)
            if launching {
                LaunchOverlay {
                    RootView.didLaunch = true
                    launching = false
                }
                    .zIndex(10)
            }
        }
        .animation(Motion.fade, value: app.surprise?.id)
        .fullScreenCover(item: $app.gallery) { g in
            GalleryViewer(request: g)
        }
        // While Settings is up, Settings presents the add-ons page itself (SettingsScreen).
        .fullScreenCover(isPresented: Binding(get: { app.showSources && !app.showSettings && ProfileManager.shared.canManage }, set: { app.showSources = $0 })) {
            SourcesScreen(store: app.addons)
                .environmentObject(app)
                .environment(\.layoutDirection, app.language.direction)
                .environment(\.locale, app.language.locale)
                .preferredColorScheme(.dark)
                // QBB2-21: see-through cover, so a swipe down shows the app behind the page as it follows the finger.
                .presentationBackground(.clear)
        }
        // The website's "open in our app" button: qbb2://play?url=...&title=...&tmdb=...&type=movie|tv opens the
        // player straight on that link. Anything else is ignored silently.
        .onOpenURL { url in
            guard let link = PlayLink.parse(url), !ProfileManager.shared.isKids else { return }
            let item = MediaItem(tmdbID: link.tmdbID, kind: link.kind, title: link.title)
            let stream = AddonStream(url: link.stream, name: "", title: link.title, addonID: "qbb2.web", addonName: "QBB2")
            let request = PlaybackRequest(item: item, details: nil, season: nil, episode: nil, episodeName: nil, direct: stream)
            if app.showSettings {
                // QBB2-20: Settings is a full-screen page: it closes first so the player can be presented.
                app.showSettings = false
                app.showPlayers = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { app.playback = request }
            } else if app.playback != nil {
                app.playback = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { app.playback = request }
            } else {
                app.playback = request
            }
        }
        .fullScreenCover(item: $app.playback) { r in
            PlayerScreen(request: r)
                .environmentObject(app)
                .environment(\.layoutDirection, app.language.direction)
                .environment(\.locale, app.language.locale)
                .preferredColorScheme(.dark)
        }
        .onAppear {
            loaded.insert(app.tab)
            Haptics.prepare()
            // QBB2-21: all four tabs are mounted shortly after launch (not on their first tap), so the first switch to
            // any tab shows a page that is already built - no rebuild, no spinner. Hidden tabs stay still (opacity 0,
            // no hit testing, hidden from VoiceOver) and Home keeps its own feed cap (FeedPages), so memory stays flat.
            // QBB2-28: a Kids profile premounts only its own tabs (no hidden Search page behind it).
            let tabs = ProfileManager.shared.tabs
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { loaded.formUnion(tabs) }
            }
        }
        // QBB2-21: a soft tap feel when a film starts playing (any play button, a continue card, a link).
        .onChange(of: app.playback?.id) { old, new in
            if new != nil && old == nil { Haptics.confirm() }
        }
        .task { await app.loadGenreNames() }
        .task { await app.addons.installBuiltInsOnce() }
        .onChange(of: app.tab) { _, t in
            loaded.insert(t)
            // Switching tabs puts the keyboard away (it stayed up over the next tab).
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
    }
}

/// One tab: its own navigation stack; titles and people open as cards on top.
private struct TabRoot: View {
    let tab: AppTab
    @EnvironmentObject private var app: AppState
    @State private var path = NavigationPath()
    /// QBB2-15: tiles zoom into the pages they push (genre, platform, region).
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch tab {
                case .home:
                    if ProfileManager.shared.isKids { KidsHomeView() } else { HomeView() }
                case .search: SearchView()
                case .mybox: MyBoxView()
                case .downloads: DownloadsView()
                }
            }
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
                    .zoomDestination(route)
            }
        }
        .environment(\.zoomNamespace, zoom)
        .onChange(of: app.rootSignal[tab] ?? 0) { _, _ in
            if !path.isEmpty {
                path = NavigationPath()
            } else {
                // QBB2-14 (feel): already on the tab's first page: a second tap on the tab glides it to the top.
                NotificationCenter.default.post(name: .qbScrollToTop, object: nil, userInfo: ["tab": tab.rawValue])
            }
        }
        .onChange(of: app.pendingRoute) { _, p in
            guard let p, p.tab == tab else { return }
            path.append(p.route)
            app.pendingRoute = nil
        }
    }
}

// MARK: - Tab bar (QBB2-17, TryBox look): a floating dark glass capsule above the home indicator; the selected tab is a
// red pill that slides to it, its icon and label in red, light haptic.

struct QTabBar: View {
    @Binding var selection: AppTab
    let reselect: (AppTab) -> Void
    @Namespace private var ns
    /// QBB2-19 (Liquid Glass UI Tabs): while the pill travels it is a clear lens that magnifies the tab under it.
    @StateObject private var lens = LensTravel()

    /// QBB2-26 (compact): 54 pt high (was 60), 10 pt between icon and name, 14 pt from the screen's bottom edge.
    static let height: CGFloat = 54
    static let iconLabelGap: CGFloat = 10
    static let bottomMargin: CGFloat = 14

    /// QBB2-21: the glass lens glides on the unified spring (0.36 / 0.86; QBB2-19 had a 0.62 jelly bounce) and
    /// stretches a little sideways while it travels (lensStretched). A tap on another tab mid-glide retargets the same
    /// spring. Reduce Motion: a plain short fade.
    private static var slide: Animation { Motion.reduceMotion ? Motion.fade : Motion.Springs.standard }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ProfileManager.shared.tabs) { tab in
                let active = tab == selection
                Button {
                    if tab == selection {
                        Haptics.press()
                        reselect(tab)
                    } else {
                        // QBB2-21: a soft impact on the switch itself (not on touch-down), and the lens's stretch
                        // starts inside the same spring as the glide.
                        Haptics.tabSwitch()
                        withAnimation(Self.slide) {
                            lens.kick()
                            selection = tab
                        }
                    }
                } label: {
                    VStack(spacing: Self.iconLabelGap) {
                        Image(systemName: tab.icon)
                            .symbolVariant(active ? .fill : .none)
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce.down, options: .speed(1.6), value: active)
                            .frame(height: 16)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    // QBB2-26: red is kept for primary actions only - the selected tab is full white on its glass lens,
                    // the others 70 % white.
                    .foregroundStyle(active ? Color.white : Theme.text2)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.height - 10)
                    // QBB2-20: on iOS 26 the selected tab's icon and name are the CONTENT of the indicator's glass
                    // (drawn on top of it by the system). As a separate Color.clear glass in .background, inside the
                    // bar's GlassEffectContainer, the glass was composited over the label and the selected tab
                    // showed an empty blob (build 39, device and simulator).
                    .modifier(TabIndicator(active: active, moving: lens.moving, ns: ns))
                    .lensStretched(active && lens.moving)
                    .contentShape(Capsule())
                }
                // The selected tab's lens is interactive glass that swells under the finger by itself on iOS 26.
                // QBB2-21: the haptic comes with the switch (Haptics.tabSwitch), not on touch-down.
                .buttonStyle(JellyPressStyle(haptic: false, glass: active))
                .accessibilityIdentifier("tab.\(tab.rawValue)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(5)
        .frame(height: Self.height)
        // QBB2-20 (real Liquid Glass): the container wraps ONLY the bar's own items, so the selected tab's glass lens
        // morphs from tab to tab (glassEffectID) and can never be drawn over the pages. The bar itself is clear,
        // interactive system glass straight on the capsule: no fill, no material and no .shadow over it (a shadow on
        // top of glass renders it off screen and flattens it to a plain grey pill; the system glass casts its own).
        .liquidGlassGroup(spacing: CGFloat(6))
        .liquidGlass(Capsule(style: .continuous), interactive: true)
        .modifier(TabBarFallbackShadow())
        .padding(.horizontal, 18)
        .padding(.bottom, Self.bottomMargin)
    }
}

/// Before iOS 26 the frosted capsule keeps its drop shadow; on iOS 26 the system glass draws its own depth.
private struct TabBarFallbackShadow: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.shadow(color: .black.opacity(0.45), radius: 16, x: 0, y: 8)
        }
    }
}

/// The selected-tab pill: grey glass with a faint red tint (TryBox), sliding between tabs. iOS 26: the label wears the
/// glass itself (glassEffect on the label, so the label is drawn on the glass) and the glassEffectID makes it travel
/// to the next tab inside the bar's GlassEffectContainer; clear glass while the lens moves. Before iOS 26: the
/// frosted pill behind the label, sliding with a matchedGeometryEffect, as before.
private struct TabIndicator: ViewModifier {
    let active: Bool
    let moving: Bool
    let ns: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if active {
                content
                    .glassEffect(moving ? Glass.clear.interactive()
                                        : Glass.regular.tint(Color.white.opacity(0.10)).interactive(),
                                 in: Capsule(style: .continuous))
                    .glassEffectID("indicator", in: ns)
            } else {
                content
            }
        } else {
            content.background {
                if active {
                    ZStack {
                        SiteGlass(shape: Capsule(style: .continuous))
                        Capsule(style: .continuous).fill(Color.white.opacity(0.08))
                    }
                    .matchedGeometryEffect(id: "indicator", in: ns)
                }
            }
        }
    }
}

// MARK: - Tap the tab again: back to the top (QBB2-14 feel)

extension Notification.Name {
    /// Posted with userInfo["tab"] = AppTab.rawValue when the selected tab is tapped while on its first page.
    static let qbScrollToTop = Notification.Name("qb.scrollToTop")
}

/// Put on a tab's main scroll view: a second tap on its tab (already on its first page) scrolls it to the top, the
/// iPhone way. `enabled` false (a hidden Home feed) ignores it. Nothing else about the scroll view changes.
private struct ScrollsToTopOnReselect: ViewModifier {
    let tab: AppTab
    let enabled: Bool
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onReceive(NotificationCenter.default.publisher(for: .qbScrollToTop)) { note in
                guard enabled, (note.userInfo?["tab"] as? String) == tab.rawValue else { return }
                withAnimation(Motion.reduceMotion ? Motion.fade : Motion.open) { position.scrollTo(edge: .top) }
            }
    }
}

extension View {
    func scrollsToTopOnReselect(_ tab: AppTab, enabled: Bool = true) -> some View {
        modifier(ScrollsToTopOnReselect(tab: tab, enabled: enabled))
    }
}

/// Space at the end of a page: clears the floating tab bar on a tab page, or just a small margin inside a card, where
/// there is no tab bar. The scroll view already keeps clear of the home indicator. QBB2-26: the bar is 54 pt and sits
/// 14 pt from the screen's edge (its top 68 pt up), so 76 pt clears it on every iPhone (was 84 for the 60 pt bar).
struct TabBarSpacer: View {
    @Environment(\.inCard) private var inCard
    static let height: CGFloat = 76
    var body: some View { Color.clear.frame(height: inCard ? 16 : Self.height) }
}

private struct InCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside a title or person card (no tab bar under it).
    var inCard: Bool {
        get { self[InCardKey.self] }
        set { self[InCardKey.self] = newValue }
    }
}
