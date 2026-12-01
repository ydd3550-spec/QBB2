import SwiftUI

/// Four tabs kept alive (instant switching, each keeps its scroll and pages) under a floating tab bar.
struct RootView: View {
    @EnvironmentObject private var app: AppState
    @State private var loaded: Set<AppTab> = []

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
            FloatingTabBar(selection: $app.tab)
        }
        .toast($app.toast)
        .onAppear { loaded.insert(app.tab) }
        .task { await app.loadGenreNames() }
        .onChange(of: app.tab) { _, t in loaded.insert(t) }
    }
}

/// One tab: its own navigation stack.
private struct TabRoot: View {
    let tab: AppTab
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
                switch route {
                case .title(let item): DetailsView(item: item)
                case .genre(let id, let name, let kind): BrowseView(source: .genre(id: id, name: name, kind: kind))
                case .platform(let p): BrowseView(source: .platform(p))
                case .list(let title, let path, let query, let kind): BrowseView(source: .list(title: title, path: path, query: query, kind: kind))
                }
            }
        }
    }
}

/// Floating capsule tab bar: active item red inside a lighter capsule.
struct FloatingTabBar: View {
    @Binding var selection: AppTab
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                let active = tab == selection
                Button {
                    guard tab != selection else { return }
                    withAnimation(Motion.open) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon).font(.system(size: 18, weight: .semibold))
                        Text(tab.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(active ? Theme.red : Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if active {
                            Capsule().fill(Color.white.opacity(0.10)).matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.95))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Theme.card.opacity(0.97), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.6), radius: 18, x: 0, y: 8)
        .padding(.horizontal, 20)
        .padding(.bottom, 2)
    }
}

/// Space so the last content clears the floating tab bar.
struct TabBarSpacer: View {
    var body: some View { Color.clear.frame(height: 96) }
}
