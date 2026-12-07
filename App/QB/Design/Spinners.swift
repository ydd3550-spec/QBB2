import SwiftUI

/// The website's loading spinner (Glisse `.lg-spinner`), drawn the same way: eight rounded spokes (12.5% wide, 30%
/// long, from the edge toward the centre), each fading 0.05 → 0.6 → 0.05 over 0.8 s, one after another 0.1 s apart.
/// Only opacity changes, so it is calm under Reduce Motion too.
struct SiteSpinner: View {
    enum Size {
        case sm, md, lg
        var points: CGFloat {
            switch self {
            case .sm: 16
            case .md: 20
            case .lg: 32
            }
        }
    }

    var size: Size = .md
    var color: Color = .white
    /// 0...1: how many spokes are drawn while pulling (1 = all, spinning). Nil = spinning.
    var drawn: CGFloat? = nil

    static let period: Double = 0.8

    /// Opacity of spoke `k` at time `t` (the site's keyframes: 0% 0.05, 12.5% 0.6, 100% 0.05; delay −(0.8 − 0.1k) s).
    static func opacity(spoke k: Int, at t: Double) -> Double {
        let local = (t - 0.1 * Double(k)).truncatingRemainder(dividingBy: period)
        let p = (local < 0 ? local + period : local) / period
        if p < 0.125 { return 0.05 + 0.55 * p / 0.125 }
        return 0.6 - 0.55 * (p - 0.125) / 0.875
    }

    var body: some View {
        let s = size.points
        Group {
            if let drawn {
                spokes(s) { k in Double(k) < Double(drawn) * 8 ? 0.6 : 0 }
            } else {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    spokes(s) { k in Self.opacity(spoke: k, at: t) }
                }
            }
        }
        .frame(width: s, height: s)
        .accessibilityLabel(L("تحميل"))
    }

    private func spokes(_ s: CGFloat, opacity: @escaping (Int) -> Double) -> some View {
        ZStack {
            ForEach(0..<8, id: \.self) { k in
                Capsule(style: .continuous)
                    .fill(color)
                    .frame(width: s * 0.125, height: s * 0.3)
                    .offset(y: -s * 0.35)
                    .frame(width: s, height: s)
                    .rotationEffect(.degrees(Double(k) * 45))
                    .opacity(opacity(k))
            }
        }
        .frame(width: s, height: s)
    }
}

/// The website's small ring spinner (`.pl-spin`): a 2.5 pt ring at 25% with a white top quarter, one turn every
/// 0.8 s. Dark version (`.pl-spin-dark`, 18 pt, black on 20%) for white buttons.
struct RingSpinner: View {
    var dark = false
    var size: CGFloat? = nil
    /// QBB2-18: the turning arc's colour (the player's red, as in TryBox); nil = the base colour.
    var tint: Color? = nil

    var body: some View {
        let s = size ?? (dark ? 18 : 22)
        let base: Color = dark ? .black : .white
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let turn = (t.truncatingRemainder(dividingBy: 0.8)) / 0.8 * 360
            ZStack {
                Circle().stroke(base.opacity(dark ? 0.2 : 0.25), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(tint ?? base, style: StrokeStyle(lineWidth: 2.5, lineCap: .butt))
                    .rotationEffect(.degrees(-135))
            }
            .padding(1.25)
            .rotationEffect(.degrees(turn))
        }
        .frame(width: s, height: s)
        .accessibilityLabel(L("تحميل"))
    }
}

/// Indeterminate loading line (QBB2-7): a faint grey track (#262628, 4 pt, rounded) and a soft white segment 29% of
/// its width whose brightness rises and falls like a sine. It moves one way only, physically left to right at a
/// constant speed: enters at the left edge, leaves at the right, comes back in from the left (never reverses). It
/// fades over the first and last 10% of the track. One pass takes 1.8 s. Reduce Motion: a gentle pulse in place.
struct LoadingLine: View {
    var width: CGFloat = 176
    var height: CGFloat = 4
    /// QBB2-18: the moving segment's colour (TryBox's loading screen uses its red).
    var tint: Color = .white

    static let period: Double = 1.8
    static let segment: CGFloat = 0.29
    static let track = Color(red: 38 / 255, green: 38 / 255, blue: 40 / 255)

    /// Brightness of the segment at track position `x` (0...1 of the track) when its centre is at `c`.
    static func alpha(at x: CGFloat, centre c: CGFloat) -> Double {
        let u = (x - (c - segment / 2)) / segment
        guard u > 0, u < 1 else { return 0 }
        let edge = min(1, x / 0.1, (1 - x) / 0.1)
        return Double(sin(.pi * u)) * Double(max(0, edge))
    }

    var body: some View {
        let reduce = Motion.reduceMotion
        return TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let w = size.width, h = size.height
                let shape = Capsule().path(in: CGRect(x: 0, y: 0, width: w, height: h))
                g.fill(shape, with: .color(Self.track))
                g.clip(to: shape)
                if reduce {
                    let pulse = 0.55 + 0.35 * sin(2 * .pi * t / Self.period)
                    var stops: [Gradient.Stop] = []
                    for k in 0...40 {
                        let x = CGFloat(k) / 40
                        stops.append(.init(color: tint.opacity(Self.alpha(at: x, centre: 0.5) * pulse), location: x))
                    }
                    g.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)),
                           with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
                } else {
                    // Centre runs from just off the left edge to just off the right edge, then starts again.
                    let p = CGFloat(t.truncatingRemainder(dividingBy: Self.period) / Self.period)
                    let c = -Self.segment / 2 + p * (1 + Self.segment)
                    var stops: [Gradient.Stop] = []
                    for k in 0...64 {
                        let x = CGFloat(k) / 64
                        stops.append(.init(color: tint.opacity(Self.alpha(at: x, centre: c)), location: x))
                    }
                    g.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)),
                           with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
                }
            }
        }
        .frame(width: width, height: height)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
