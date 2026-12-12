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

/// QBB2-33: the four tabs live in the system TabView, so iOS 26 draws its own Liquid Glass tab bar (the glass pill
/// with the round lens that magnifies the icons and slides / stretches under the finger, as in WhatsApp). No custom
/// bar, background or overlay on it; the accent tints it. Each tab keeps its own navigation stack and scroll position.
struct RootView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var cards = CardStack.shared
    @State private var launching = !RootView.didLaunch && !ProcessInfo.processInfo.arguments.contains("-QBSkipLaunch")
    /// The launch animation plays once per app run (not again after a language switch).
    static var didLaunch = false

    /// The system bar's selection. A tap on the tab that is already selected also comes through here (same value):
    /// that is the reselect - back to the tab's first page, or to the top when already there.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { app.tab },
            set: { new in
                if new == app.tab {
                    Haptics.press()
                    app.reselect(new)
                } else {
                    Haptics.tabSwitch()
                    app.tab = new
                }
            }
        )
    }

    var body: some View {
        let covered = !cards.isEmpty
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            // The system order follows the layout direction, so in Arabic the first tab (الرئيسية) sits on the right,
            // as before. A Kids profile has no search tab (ProfileManager.tabs).
            // Redesign (iOS 26 Liquid Glass tab style, as in Pear and the Apple TV app): the search tab takes the
            // system search role, so iOS draws it as its own round glass button at the end of the bar; the other
            // tabs keep their order in the glass pill. The bar shrinks to its icons while scrolling down and comes
            // back on the way up. It is tinted with the accent (AppAppearance), nothing custom is drawn on it.
            TabView(selection: tabSelection) {
                ForEach(ProfileManager.shared.tabs) { tab in
                    Tab(value: tab, role: tab == .search ? TabRole.search : nil) {
                        TabRoot(tab: tab)
                    } label: {
                        Label(tab.title, systemImage: tab.icon)
                            .accessibilityIdentifier("tab.\(tab.rawValue)")
                    }
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            // Behind a card the screen stays exactly as it is (full size, still); the card slides over it (and over
            // the system tab bar). It is hidden from VoiceOver and UI queries while covered (the card is modal).
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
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
            // QBB2-40: no profile switcher and no "مين يشاهد؟" at launch (profiles removed from the UI).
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
                .appAppearance()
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
                .appAppearance()
        }
        .onAppear {
            Haptics.prepare()
        }
        // QBB2-21: a soft tap feel when a film starts playing (any play button, a continue card, a link).
        .onChange(of: app.playback?.id) { old, new in
            if new != nil && old == nil { Haptics.confirm() }
        }
        .task { await app.loadGenreNames() }
        .task { await app.addons.installBuiltInsOnce() }
        .onChange(of: app.tab) { _, _ in
            // Switching tabs puts the keyboard away (it stayed up over the next tab).
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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

/// Space at the end of a page. QBB2-33: the system tab bar sets the bottom safe area itself (pages scroll under its
/// glass and their last rows stop above it), so this is only a small breathing margin, on a tab page and in a card.
struct PageEndSpacer: View {
    static let height: CGFloat = 16
    var body: some View { Color.clear.frame(height: Self.height) }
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
