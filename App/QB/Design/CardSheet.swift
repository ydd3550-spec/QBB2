import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import QBKit

// MARK: - Title and person pages open as Apple TV style cards
//
// The cards are drawn by the app itself above the tabs (not a system sheet), so:
// - a card is on screen in the same frame as the tap (no UIKit presentation hand-off),
// - full-screen photos and trailers open on top of a card (a system sheet used to block them),
// - swipe down follows the finger only when the page is scrolled to the top, springs back when let go early,
//   and closes with a light haptic.

/// The open cards, bottom to top. A separate object (not AppState) so opening a card re-renders only the card
/// layer and the few views that care, never every poster on Home.
@MainActor
final class CardStack: ObservableObject {
    static let shared = CardStack()
    @Published private(set) var cards: [IdentifiedRoute] = []
    private var lastPresent: CFAbsoluteTime = 0
    private static let maxDepth = 10

    var isEmpty: Bool { cards.isEmpty }

    func present(_ route: Route) {
        let now = CFAbsoluteTimeGetCurrent()
        // A second tap while a card is still rising is ignored (no double pages).
        guard now - lastPresent > 0.35 else { return }
        lastPresent = now
        OpenClock.tapAt = now
        // A keyboard left up by search goes down under the new card.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        var next = cards
        next.append(IdentifiedRoute(route: route))
        if next.count > Self.maxDepth { next.removeFirst(next.count - Self.maxDepth) }
        cards = next
    }

    func remove(_ id: UUID) {
        cards.removeAll { $0.id == id }
    }
}

/// Tap-to-page timing measured inside the app (UI tests read it; no effect on the app).
@MainActor
enum OpenClock {
    static var tapAt: CFAbsoluteTime = 0

    /// Milliseconds since the last card was asked for, or nil when there was none.
    static func sinceTap() -> Int? {
        guard tapAt > 0 else { return nil }
        return Int(((CFAbsoluteTimeGetCurrent() - tapAt) * 1000).rounded())
    }
}

private struct CardIsTopKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while another card covers this one (trailers pause, nothing autoplays underneath).
    var cardIsTop: Bool {
        get { self[CardIsTopKey.self] }
        set { self[CardIsTopKey.self] = newValue }
    }
}

/// All open cards, drawn over the whole screen.
struct CardLayer: View {
    @ObservedObject var stack: CardStack

    var body: some View {
        GeometryReader { geo in
            let inset = geo.safeAreaInsets
            let fullW = geo.size.width + inset.leading + inset.trailing
            let fullH = geo.size.height + inset.top + inset.bottom
            ZStack(alignment: .top) {
                if !stack.cards.isEmpty && !Motion.reduceMotion {
                    // The screen behind recedes (scaled in RootView); these caps round its corners.
                    BackdropCaps(anchor: CGPoint(x: inset.leading + geo.size.width / 2, y: inset.top + geo.size.height / 2),
                                 size: CGSize(width: fullW, height: fullH), scale: RootView.recede)
                        .transition(.opacity)
                }
                ForEach(Array(stack.cards.enumerated()), id: \.element.id) { i, card in
                    CardSheet(card: card, depth: stack.cards.count - 1 - i, topGap: inset.top + 10, fullHeight: fullH) {
                        stack.remove(card.id)
                    }
                    .zIndex(Double(i + 1))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
        }
        .allowsHitTesting(!stack.cards.isEmpty)
        .animation(Motion.fade, value: stack.cards.isEmpty)
    }
}

/// Black corners around the receded screen so its edges stay rounded (drawn only while a card is open).
private struct BackdropCaps: View {
    let anchor: CGPoint
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        let inner = CGRect(x: anchor.x - anchor.x * scale,
                           y: anchor.y - anchor.y * scale,
                           width: size.width * scale,
                           height: size.height * scale)
        Path { p in
            p.addRect(CGRect(origin: .zero, size: size))
            p.addRoundedRect(in: inner, cornerSize: CGSize(width: 34, height: 34), style: .continuous)
        }
        .fill(Color.black, style: FillStyle(eoFill: true))
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One card: rises from the bottom, follows a downward drag from the top of its page, springs back or closes.
struct CardSheet: View {
    let card: IdentifiedRoute
    let depth: Int
    let topGap: CGFloat
    let fullHeight: CGFloat
    let onClosed: () -> Void

    @State private var drag: CGFloat = 0
    @State private var shown = false
    @State private var closing = false

    private var height: CGFloat { max(240, fullHeight - topGap) }

    var body: some View {
        let reduce = Motion.reduceMotion
        let travel = reduce ? drag : (shown ? drag : height + topGap)
        let progress = min(1, max(0, travel / height))
        ZStack(alignment: .top) {
            // Dim over everything behind this card; tapping the strip above the card closes it.
            Color.black
                .opacity((shown ? 0.55 : 0) * (1 - progress))
                .contentShape(Rectangle())
                .onTapGesture { if depth == 0 { close() } }
                .accessibilityHidden(true)

            CardPage(route: card.route, isTop: depth == 0)
                .equatable()
                .frame(maxWidth: .infinity)
                .frame(height: height, alignment: .top)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    Capsule()
                        .fill(Color.white.opacity(0.4))
                        .frame(width: 36, height: 5)
                        .padding(.top, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                // A covered card steps back a little (Apple TV style stack).
                .scaleEffect(depth > 0 && !reduce ? 1 - 0.04 * CGFloat(min(depth, 3)) : 1, anchor: .top)
                .animation(Motion.smoothOut(0.3), value: depth)
                .padding(.top, topGap)
                .offset(y: travel)
                .opacity(reduce && !shown ? 0 : 1)
                .gesture(CardDismissPan(drag: $drag, onEnd: end))
                .allowsHitTesting(depth == 0 && !closing)
                .accessibilityHidden(depth > 0)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { close() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            withAnimation(reduce ? Motion.fade : Motion.smoothOut(0.28)) { shown = true }
        }
    }

    /// Let go: close when pulled far or flicked down, otherwise spring back to the top.
    private func end(_ velocity: CGFloat) {
        guard drag > 0 else { return }
        let projected = drag + max(0, velocity) * 0.2
        if drag > 150 || projected > height * 0.32 || velocity > 1100 {
            close()
        } else {
            withAnimation(Motion.reduceMotion ? Motion.fade : .spring(response: 0.32, dampingFraction: 0.8)) { drag = 0 }
        }
    }

    private func close() {
        guard !closing, depth == 0 else { return }
        closing = true
        Haptics.press()
        let reduce = Motion.reduceMotion
        withAnimation(reduce ? Motion.fade : Motion.smoothOut(0.26), completionCriteria: .logicallyComplete) {
            if reduce { shown = false } else { drag = height + topGap }
        } completion: {
            onClosed()
        }
    }
}

/// The page inside a card: its own navigation stack (lists push inside it). Equatable so a drag (which redraws
/// the card frame every frame) never rebuilds the page.
private struct CardPage: View, Equatable {
    let route: Route
    let isTop: Bool

    static func == (a: CardPage, b: CardPage) -> Bool { a.route == b.route && a.isTop == b.isTop }

    var body: some View {
        NavigationStack {
            RouteView(route: route)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { r in RouteView(route: r) }
        }
        .environment(\.cardIsTop, isTop)
    }
}

// MARK: - Swipe down to close (UIKit pan that works together with the page's scroll view)

/// Pan that never blocks or gets blocked by the page's own gestures (scrolling, buttons, horizontal rows).
final class CardPanRecognizer: UIPanGestureRecognizer {
    weak var scroll: UIScrollView?
    var baseline: CGFloat?
    var ignore = false

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Drives the card offset. The card follows the finger only while the page under it is at the top; while the
/// card is pulled, the page is held at the top so the two never move together.
struct CardDismissPan: UIGestureRecognizerRepresentable {
    @Binding var drag: CGFloat
    let onEnd: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> CardPanRecognizer {
        let pan = CardPanRecognizer()
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: CardPanRecognizer, context: Context) {
        switch pan.state {
        case .began:
            let v = pan.velocity(in: nil)
            pan.ignore = abs(v.x) > abs(v.y)           // sideways: a row or the back swipe, not ours
            pan.scroll = Self.verticalScrollView(under: pan)
            pan.baseline = Self.atTop(pan.scroll) ? 0 : nil
        case .changed:
            guard !pan.ignore else { return }
            let t = pan.translation(in: nil).y
            if pan.baseline == nil {
                // Scrolled down when the drag began: the card joins in once the page reaches its top.
                guard Self.atTop(pan.scroll) else { return }
                pan.baseline = t
            }
            let off = max(0, t - (pan.baseline ?? 0))
            if off > 0, let sv = pan.scroll { Self.pinTop(sv) }
            if drag != off { drag = off }
        case .ended, .cancelled, .failed:
            let engaged = !pan.ignore && pan.baseline != nil && drag > 0
            let velocity = pan.state == .ended ? pan.velocity(in: nil).y : 0
            pan.baseline = nil
            pan.scroll = nil
            pan.ignore = false
            if engaged { onEnd(velocity) }
        default:
            break
        }
    }

    private static func isVertical(_ sv: UIScrollView) -> Bool {
        sv.alwaysBounceVertical || sv.contentSize.height > sv.bounds.height + 1
    }

    private static func verticalScrollView(under pan: UIGestureRecognizer) -> UIScrollView? {
        guard let root = pan.view?.window ?? pan.view else { return nil }
        var v = root.hitTest(pan.location(in: root), with: nil)
        while let cur = v {
            if let sv = cur as? UIScrollView, isVertical(sv) { return sv }
            v = cur.superview
        }
        return nil
    }

    private static func atTop(_ sv: UIScrollView?) -> Bool {
        guard let sv else { return true }
        return sv.contentOffset.y <= -sv.adjustedContentInset.top + 1
    }

    private static func pinTop(_ sv: UIScrollView) {
        let top = -sv.adjustedContentInset.top
        if sv.contentOffset.y != top { sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: top), animated: false) }
    }
}
