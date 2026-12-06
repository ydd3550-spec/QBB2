import SwiftUI
import QBKit

/// QBB2-15: the native zoom transition (iOS 18+) for real NavigationStack pushes from a tile: genre, platform and
/// region tiles grow into their page, and going back shrinks the page into the tile it came from. Title cards are
/// not touched (they open as the app's own card layer). Each NavigationStack owns a namespace (tabs and cards).
private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

/// "" on the page on screen; a hidden page kept alive (Home's other feeds) gets its own scope, so a tile id is
/// never on screen twice and a page never zooms out of a hidden copy of its tile.
private struct ZoomScopeKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }

    var zoomScope: String {
        get { self[ZoomScopeKey.self] }
        set { self[ZoomScopeKey.self] = newValue }
    }
}

extension Route {
    /// The zoom id of a page opened from a tile; nil for every other page (plain push, as before).
    var zoomID: String? {
        switch self {
        case .genre(let id, _, let kind): return ZoomTransitionID.genre(id, kind: kind)
        case .platform(let p): return ZoomTransitionID.platform(p.id)
        case .region(let r, let kind): return ZoomTransitionID.region(r.rawValue, kind: kind)
        default: return nil
        }
    }
}

/// On the tile: the place the page zooms out of and back into.
struct ZoomSource: ViewModifier {
    let route: Route
    @Environment(\.zoomNamespace) private var ns
    @Environment(\.zoomScope) private var scope

    func body(content: Content) -> some View {
        if let ns, let id = route.zoomID, !Motion.reduceMotion {
            content.matchedTransitionSource(id: scope.isEmpty ? id : "\(id)#\(scope)", in: ns)
        } else {
            content
        }
    }
}

/// On the pushed page: zooms from its tile (Reduce Motion keeps the plain push).
struct ZoomDestination: ViewModifier {
    let route: Route
    @Environment(\.zoomNamespace) private var ns

    func body(content: Content) -> some View {
        if let ns, let id = route.zoomID, !Motion.reduceMotion {
            content.navigationTransition(.zoom(sourceID: id, in: ns))
        } else {
            content
        }
    }
}

extension View {
    func zoomSource(_ route: Route) -> some View { modifier(ZoomSource(route: route)) }
    func zoomDestination(_ route: Route) -> some View { modifier(ZoomDestination(route: route)) }
}
