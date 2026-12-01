import SwiftUI

/// The QB mark as vectors (measured from the logo art): an open ring whose gap holds a play triangle.
/// Unit square; ring centre (0.502, 0.5), radius 0.25, stroke 0.086; the ring runs clockwise from 80° to 387°.
struct QRingShape: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height)
        let c = CGPoint(x: r.midX + s * 0.002, y: r.midY)
        let radius = s * 0.25
        let start = 80.0, end = 387.0
        var p = Path()
        let steps = 120
        for i in 0...steps {
            let deg = start + (end - start) * Double(i) / Double(steps)
            let a: Double = deg * Double.pi / 180
            let ca: Double = cos(a)
            let sa: Double = sin(a)
            let pt = CGPoint(x: c.x + radius * CGFloat(ca), y: c.y + radius * CGFloat(sa))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

struct QTriangleShape: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height)
        let o = CGPoint(x: r.midX - s / 2, y: r.midY - s / 2)
        var p = Path()
        p.move(to: CGPoint(x: o.x + s * 0.566, y: o.y + s * 0.547))
        p.addLine(to: CGPoint(x: o.x + s * 0.566, y: o.y + s * 0.800))
        p.addLine(to: CGPoint(x: o.x + s * 0.791, y: o.y + s * 0.674))
        p.closeSubpath()
        return p
    }
}

/// The mark drawn to `progress` (0 nothing, 0.75 full ring, 1 ring + triangle).
struct QLogoMark: View {
    var progress: CGFloat
    var color: Color = .white
    var size: CGFloat

    var body: some View {
        let ring = min(1, progress / 0.75)
        let tri = max(0, min(1, (progress - 0.7) / 0.3))
        ZStack {
            QRingShape()
                .trim(from: 0, to: ring)
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.086, lineCap: .butt))
            QTriangleShape()
                .fill(color)
                .opacity(tri)
                .offset(x: ((1 - tri) * -size * 0.06).rounded())
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Launch: the Q draws itself, then the app opens out of a growing hole in the black

private struct HoleShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path(r.insetBy(dx: -2, dy: -2))
        p.addEllipse(in: CGRect(x: r.midX - radius, y: r.midY - radius, width: radius * 2, height: radius * 2))
        return p
    }
}

struct LaunchOverlay: View {
    let done: () -> Void
    @State private var draw: CGFloat = 0
    @State private var hole: CGFloat = 0
    @State private var markOpacity: Double = 1
    @State private var finished = false

    private let mark: CGFloat = 112

    var body: some View {
        GeometryReader { g in
            let diag = sqrt(g.size.width * g.size.width + g.size.height * g.size.height)
            ZStack {
                HoleShape(radius: hole)
                    .fill(Color.black, style: FillStyle(eoFill: true))
                QLogoMark(progress: draw, size: mark)
                    .opacity(markOpacity)
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { finish(fast: true, diag: diag) }
            .task { await play(diag: diag) }
        }
        .ignoresSafeArea()
        .screenID("launchOverlay")
    }

    private func play(diag: CGFloat) async {
        if Motion.reduceMotion {
            draw = 1
            try? await Task.sleep(nanoseconds: 250_000_000)
            finish(fast: true, diag: diag)
            return
        }
        withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42)) { draw = 1 }
        try? await Task.sleep(nanoseconds: 420_000_000)
        guard !finished else { return }
        Haptics.confirm()
        finish(fast: false, diag: diag)
    }

    private func finish(fast: Bool, diag: CGFloat) {
        guard !finished else { return }
        finished = true
        if fast || Motion.reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) { markOpacity = 0; hole = diag }
        } else {
            withAnimation(.easeOut(duration: 0.14)) { markOpacity = 0 }
            withAnimation(.timingCurve(0.7, 0, 0.84, 0, duration: 0.3)) { hole = diag / 2 + 40 }
        }
        Task {
            try? await Task.sleep(nanoseconds: fast ? 200_000_000 : 320_000_000)
            done()
        }
    }
}

// MARK: - Pull to refresh: the Q draws as you pull, spins while refreshing

struct QRefreshIndicator: View {
    /// 0...1 while pulling.
    let pull: CGFloat
    let refreshing: Bool
    @State private var spin = false

    var body: some View {
        QLogoMark(progress: refreshing ? 1 : pull, size: 40)
            .rotationEffect(.degrees(refreshing && spin && !Motion.reduceMotion ? 360 : 0))
            .opacity(refreshing ? 1 : Double(min(1, pull * 1.4)))
            .frame(width: 44, height: 44)
            .background(Color.black.opacity(0.55), in: Circle())
            .onAppear {
                if refreshing { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true } }
            }
            .onChange(of: refreshing) { _, r in
                if r {
                    spin = false
                    withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
                } else {
                    withAnimation(.easeOut(duration: 0.15)) { spin = false }
                }
            }
            .accessibilityIdentifier("refresh.indicator")
    }
}
