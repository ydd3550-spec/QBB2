import SwiftUI

/// Mix (approved 2026-12-12): the seasonal "snow cap" on cards in Christmas rows. Decorative only.
enum Seasonal {
    /// The words that make a row a Christmas row (Arabic and English, case-insensitive).
    static let christmasWords = ["كريسماس", "christmas"]

    /// True when a row or section title names Christmas ("أفلام الكريسماس", "Christmas Movies").
    static func isChristmasTitle(_ title: String) -> Bool {
        christmasWords.contains { title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// True when any of the titles is a Christmas row: the season flag the continue cards follow.
    static func isChristmasSeason(rowTitles: [String]) -> Bool {
        rowTitles.contains(where: isChristmasTitle)
    }
}

private struct SnowSeasonKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set by Home while a Christmas row is on it; the continue cards read it for their snow cap.
    var snowSeason: Bool {
        get { self[SnowSeasonKey.self] }
        set { self[SnowSeasonKey.self] = newValue }
    }
}

/// The white snow lip along a card's top edge, with rounded drips (the Mix mock's `snowcap()` path, in points).
/// Drawn from `startX` to the right edge; `drips` are (tip x from the left, depth from the top).
/// `mirrored` flips it left-to-right (a notch on the other side).
struct SnowCapShape: Shape {
    var lip: CGFloat = 8.5
    var startX: CGFloat = 0
    /// Drip tips as a fraction of the width (0 = left edge) with their depth in points.
    var drips: [(x: CGFloat, depth: CGFloat)] = [(0.66, 21), (0.24, 17)]
    var mirrored = false

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let l = lip
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (mirrored ? w - x : x), y: rect.minY + y)
        }
        p.move(to: pt(startX, 0))
        p.addLine(to: pt(w, 0))
        p.addLine(to: pt(w, l))
        var cur = w
        for d in drips.map({ (x: $0.x * w, depth: $0.depth) }).sorted(by: { $0.x > $1.x }) {
            let dx = d.x, dep = max(l + 3, d.depth)
            p.addCurve(to: pt(dx + 7, l + 2), control1: pt(cur - 10, l + 3), control2: pt(dx + 12, l))
            p.addCurve(to: pt(dx, dep), control1: pt(dx + 4, l + 3), control2: pt(dx + 3, dep))
            p.addCurve(to: pt(dx - 8, l + 2), control1: pt(dx - 4, dep), control2: pt(dx - 4, l + 3))
            cur = dx - 8
        }
        let mid = (cur + startX) / 2
        p.addCurve(to: pt(startX, l), control1: pt(mid, l - 1), control2: pt(mid, l + 3))
        p.closeSubpath()
        return p
    }
}

/// Lays the snow cap over a card's top edge, clipped to the card's rounded corners. Nothing is added when off.
struct SnowCapModifier<S: Shape>: ViewModifier {
    let enabled: Bool
    let clip: S
    let cap: SnowCapShape

    func body(content: Content) -> some View {
        content.overlay {
            if enabled {
                cap
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, x: 0, y: 1.5)
                    .clipShape(clip)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// Mix: a snow cap on a poster's top edge (Christmas rows only), clipped to the poster's corners.
    func snowCap(_ enabled: Bool, cornerRadius: CGFloat = Theme.Radius.poster) -> some View {
        modifier(SnowCapModifier(enabled: enabled,
                                 clip: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                                 cap: SnowCapShape()))
    }
}
