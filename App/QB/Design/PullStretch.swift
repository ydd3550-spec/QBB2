import SwiftUI

// MARK: - Hero pull-down stretch (QBB2-21)
//
// Pulled down past the top of Home or a title page (the native rubber-band), the big picture grows with the pull -
// scale 1 + pull / 320, from its bottom edge so it fills the space the pull opens above it - with a faint vignette,
// and shrinks back with the scroll view's own bounce when he lets go (no animation of ours: it simply follows the
// offset). Freeze-safe: the pull is read from onScrollGeometryChange into a tiny object that only the picture's
// wrapper watches, and scaleEffect / an overlay never change layout, so the scroll geometry never feeds itself.
// Reduce Motion: no stretch (the rubber-band itself stays).

/// How far the page is pulled down past its top, in points (0 at rest).
@MainActor
final class PullStretch: ObservableObject {
    @Published private(set) var pull: CGFloat = 0

    /// `y`: contentOffset.y + contentInsets.top (0 at the top, negative while pulled down).
    func update(offsetY y: CGFloat) {
        let p: CGFloat = Motion.reduceMotion ? CGFloat(0) : min(CGFloat(260), max(CGFloat(0), -y))
        if p == 0 {
            if pull != 0 { pull = 0 }
            return
        }
        // Half-point steps: smooth on ProMotion, without a redraw for every sub-pixel of the bounce.
        if abs(p - pull) >= CGFloat(0.5) { pull = p }
    }
}

/// Wraps the picture that stretches. `content` is built once by the parent; only this wrapper redraws while pulling.
struct PullStretchView<Content: View>: View {
    @ObservedObject var stretch: PullStretch
    let shape: AnyShape
    var maxScale: CGFloat = CGFloat(1.5)
    let content: Content

    init(_ stretch: PullStretch, shape: AnyShape, maxScale: CGFloat = CGFloat(1.5), @ViewBuilder content: () -> Content) {
        self.stretch = stretch
        self.shape = shape
        self.maxScale = maxScale
        self.content = content()
    }

    var body: some View {
        let p: CGFloat = stretch.pull
        let s: CGFloat = min(maxScale, CGFloat(1) + p / CGFloat(320))
        let shade: Double = Double(min(CGFloat(1), p / CGFloat(220))) * 0.35
        content
            .overlay {
                if p > 0 {
                    RadialGradient(colors: [Color.clear, Color.black],
                                   center: .center, startRadius: CGFloat(80), endRadius: CGFloat(420))
                        .opacity(shade)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(s, anchor: .bottom)
    }
}
