import SwiftUI
import QBKit

/// اقتراحات لك (Picks for you): a slot-machine reel of posters that spins fast, slows down with ticks, and lands on one pick.
/// Then the pick shows full-bleed with شاهد / مرة ثانية. Reduce Motion: a plain cross-fade to the pick.
struct SurpriseOverlay: View {
    let request: SurpriseRequest
    @EnvironmentObject private var app: AppState
    @State private var reel: [MediaItem] = []
    @State private var pick: MediaItem?
    @State private var offset: CGFloat = 0
    @State private var landed = false
    @State private var ring: CGFloat = 0
    @State private var spinTask: Task<Void, Never>?
    /// QBB2-21: the overlay follows a downward drag 1:1 and closes on a flick (springs back otherwise).
    @State private var drag: CGFloat = 0
    private static var recent: [String] = []

    private let cardW: CGFloat = 200
    private var cardH: CGFloat { (cardW * 1.5).rounded() }

    var body: some View {
        VStack(spacing: 24) {
                // Title, with the close button at the trailing edge, always inside the screen.
                ZStack {
                    Text(L("اقتراحات لك"))
                        .font(Typo.rowTitle())
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("surprise.heading")
                    HStack {
                        Spacer(minLength: 0)
                        CircleButton(icon: "xmark", size: Theme.headerIcon) { close() }
                            .accessibilityIdentifier("surprise.close")
                            .accessibilityLabel(L("إغلاق"))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                Spacer(minLength: 0)
                slot
                if landed, let pick {
                    VStack(spacing: 8) {
                        Text(pick.title)
                            .font(.system(size: 24, weight: .heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .accessibilityIdentifier("surprise.title")
                        Text(MetaLine.short(pick)).font(Typo.secondary()).foregroundStyle(Theme.text2)
                    }
                    .padding(.horizontal, 24)
                    .transition(.rise)
                    HStack(spacing: 12) {
                        PrimaryButton(title: L("شاهد"), icon: "play.fill") {
                            let item = pick
                            close()
                            CardStack.shared.present(.title(item, source: "surprise|\(item.id)"))
                        }
                        .accessibilityIdentifier("surprise.watch")
                        SecondaryButton(title: L("اقتراح ثاني"), icon: "dice.fill") { spin() }
                            .accessibilityIdentifier("surprise.again")
                    }
                    .padding(.horizontal, 24)
                    .transition(.rise)
                } else {
                    // QBB2-52: no "نختار لك…" text (his request); the same room stays so nothing jumps.
                    Color.clear.frame(height: 56)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 16)
            // The screen decides the size; the backdrop below never widens the layout (a fill image used to push
            // the close button off screen).
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color.black.opacity(0.62)
                    if landed, let pick {
                        Color.clear
                            .overlay {
                                RemoteImage(path: pick.backdropPath ?? pick.posterPath, kind: pick.backdropPath == nil ? .poster : .backdrop,
                                            width: 400, height: 800, quality: .row)
                            }
                            .clipped()
                            .opacity(0.35)
                            .transition(.opacity)
                        LinearGradient(colors: [.black.opacity(0.3), .black], startPoint: .top, endPoint: .bottom)
                    }
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        .animation(Motion.control, value: landed)
        .contentShape(Rectangle())
        .gesture(FlickDown.gesture(drag: $drag, onClose: { close() }))
        .flickDownPage(drag)
        .onAppear { spin() }
        .onDisappear { spinTask?.cancel() }
        .screenID("surprise.overlay")
    }

    private var slot: some View {
        ZStack {
            VStack(spacing: 0) {
                ForEach(Array(reel.enumerated()), id: \.offset) { _, item in
                    PosterCard(item: item, width: cardW)
                        .frame(width: cardW, height: cardH)
                }
            }
            .offset(y: offset)
            .frame(width: cardW, height: cardH, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .trim(from: 0, to: ring)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: cardW + 10, height: cardH + 10)
        }
        .frame(width: cardW + 12, height: cardH + 12)
        .shadow(color: .black.opacity(0.7), radius: 24, x: 0, y: 16)
    }

    private func spin() {
        spinTask?.cancel()
        let pool = request.pool.filter { $0.posterPath != nil }
        guard let chosen = Surprise.pick(from: pool, avoiding: Self.recent, random: Double.random(in: 0..<1)) else { close(); return }
        Self.recent = Array(([chosen.id] + Self.recent).prefix(6))
        let fillers = pool.filter { $0.id != chosen.id }.shuffled().prefix(13)
        let list = Array(fillers) + [chosen]
        // Warm the pick first, then the rest, at the reel size.
        let px = Screen.pixels(cardW * 1.5)
        let urls = ([chosen] + Array(fillers)).compactMap { TMDBImage.url($0.posterPath, .poster, pixelWidth: Screen.pixels(cardW)) }
        ImagePipeline.shared.prefetch(urls, pixel: px)
        landed = false
        ring = 0
        pick = chosen
        reel = list
        offset = 0
        let target = -CGFloat(list.count - 1) * cardH
        if Motion.reduceMotion {
            offset = target
            withAnimation(Motion.fade) { landed = true }
            return
        }
        let duration = 1.5
        withAnimation(.timingCurve(0.12, 0.8, 0.22, 1, duration: duration)) { offset = target }
        spinTask = Task {
            // Ticks as each poster passes the window (inverse of the ease-out, close enough to feel mechanical).
            let n = list.count - 1
            var last = 0.0
            for i in 1...n {
                let p = Double(i) / Double(n)
                let t = (1 - pow(1 - p, 1.0 / 3.0)) * duration
                try? await Task.sleep(nanoseconds: UInt64(max(0, t - last) * 1_000_000_000))
                if Task.isCancelled { return }
                last = t
                Haptics.tick()
            }
            Haptics.success()
            withAnimation(.easeOut(duration: 0.3)) { ring = 1 }
            withAnimation(Motion.control) { landed = true }
        }
    }

    private func close() {
        spinTask?.cancel()
        app.surprise = nil
    }
}
