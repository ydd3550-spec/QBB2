import SwiftUI
import QBKit

// MARK: - Title and person pages open as Apple TV style card sheets

/// Opens a title or person page as a card sheet over the current screen (the screen behind stays visible,
/// scaled down and dimmed; swipe down follows the finger and closes it, only when scrolled to the top).
struct PresentAction {
    let action: (Route) -> Void
    func callAsFunction(_ route: Route) { action(route) }
}

private struct PresentKey: EnvironmentKey {
    static let defaultValue = PresentAction { _ in }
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
}

/// Gives everything inside it a `present` action that stacks a new card sheet on top.
struct SheetHost: ViewModifier {
    @State private var sheet: IdentifiedRoute?

    func body(content: Content) -> some View {
        content
            .environment(\.present, PresentAction { route in
                // A second tap while the first sheet opens is ignored (no double pages).
                guard sheet == nil else { return }
                sheet = IdentifiedRoute(route: route)
            })
            .sheet(item: $sheet) { s in
                SheetPage(route: s.route)
            }
    }
}

/// One card sheet: its own navigation stack (lists push inside it) and its own host (titles stack on top).
struct SheetPage: View {
    let route: Route

    var body: some View {
        NavigationStack {
            RouteView(route: route)
                .navigationDestination(for: Route.self) { r in RouteView(route: r) }
        }
        .modifier(SheetHost())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationBackground(Theme.bg)
        .onDisappear { Haptics.confirm() }
    }
}

/// The page for any route.
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .title(let item, let source):
            DetailsView(item: item, source: source)
        case .person(let id, let name, let profile):
            PersonView(id: id, name: name, profilePath: profile)
        case .genre(let id, let name, let kind):
            BrowseView(source: .genre(id: id, name: name, kind: kind))
        case .platform(let p):
            BrowseView(source: .platform(p))
        case .list(let title, let path, let query, let kind):
            BrowseView(source: .list(title: title, path: path, query: query, kind: kind))
        }
    }
}

// MARK: - Root

/// Four tabs kept alive (instant switching, each keeps its scroll and pages) above a solid tab bar.
struct RootView: View {
    @EnvironmentObject private var app: AppState
    @State private var loaded: Set<AppTab> = []
    @State private var launching = !RootView.didLaunch && !ProcessInfo.processInfo.arguments.contains("-QBSkipLaunch")
    /// The launch animation plays once per app run (not again after a language switch).
    static var didLaunch = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            ForEach(AppTab.allCases) { tab in
                if loaded.contains(tab) || tab == app.tab {
                    TabRoot(tab: tab)
                        .opacity(tab == app.tab ? 1 : 0)
                        .allowsHitTesting(tab == app.tab)
                        .accessibilityHidden(tab != app.tab)
                }
            }
            QTabBar(selection: $app.tab) { app.reselect($0) }
            if let s = app.surprise {
                SurpriseOverlay(request: s)
                    .transition(.opacity)
                    .zIndex(5)
            }
            if launching {
                LaunchOverlay {
                    RootView.didLaunch = true
                    launching = false
                }
                    .zIndex(10)
            }
        }
        .animation(Motion.fade, value: app.surprise?.id)
        .sheet(item: $app.sheetRoute) { r in
            SheetPage(route: r.route)
        }
        .fullScreenCover(item: $app.trailer) { t in
            TrailerScreen(request: t)
        }
        .fullScreenCover(item: $app.gallery) { g in
            GalleryViewer(request: g)
        }
        .onAppear {
            loaded.insert(app.tab)
            Haptics.prepare()
        }
        .task { await app.loadGenreNames() }
        .onChange(of: app.tab) { _, t in loaded.insert(t) }
    }
}

/// One tab: its own navigation stack; titles and people open as card sheets on top.
private struct TabRoot: View {
    let tab: AppTab
    @EnvironmentObject private var app: AppState
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch tab {
                case .home: HomeView()
                case .search: SearchView()
                case .mybox: MyBoxView()
                case .downloads: DownloadsView()
                }
            }
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
            }
        }
        .modifier(SheetHost())
        .onChange(of: app.rootSignal[tab] ?? 0) { _, _ in
            if !path.isEmpty { path = NavigationPath() }
        }
        .onChange(of: app.pendingRoute) { _, p in
            guard let p, p.tab == tab else { return }
            path.append(p.route)
            app.pendingRoute = nil
        }
    }
}

// MARK: - Tab bar: dark glass bar, sliding white indicator, icons morph to filled, light haptic

struct QTabBar: View {
    @Binding var selection: AppTab
    let reselect: (AppTab) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let active = tab == selection
                Button {
                    if tab == selection {
                        reselect(tab)
                    } else {
                        withAnimation(Motion.snappy) { selection = tab }
                    }
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            if active {
                                Capsule()
                                    .fill(Theme.accent)
                                    .frame(width: 24, height: 3)
                                    .matchedGeometryEffect(id: "indicator", in: ns)
                            } else {
                                Color.clear.frame(width: 24, height: 3)
                            }
                        }
                        .frame(height: 3)
                        Image(systemName: tab.icon)
                            .symbolVariant(active ? .fill : .none)
                            .font(.system(size: 19, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce.down, options: .speed(1.6), value: active)
                            .frame(height: 24)
                            .padding(.top, 4)
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .frame(height: 56, alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityIdentifier("tab.\(tab.rawValue)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .background {
            // Dark neutral glass as a fixed background layer (icons and labels stay sharp on top).
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.5)
            }
            .environment(\.colorScheme, .dark)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.5) }
            .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Space so the last content clears the tab bar.
struct TabBarSpacer: View {
    var body: some View { Color.clear.frame(height: 96) }
}
