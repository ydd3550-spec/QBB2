import SwiftUI
import UIKit
import QBKit

/// Full-bleed hero: textless poster art (or the backdrop) with parallax depth, the title logo revealed per slide,
/// progress segments for the rotation, and the trailer playing muted after the art has shown for 1.5 s.
struct HeroCarousel: View {
    @ObservedObject var model: HomeModel
    let active: Bool
    /// The hero is on screen (Home at the top): trailers only play then.
    let onScreen: Bool
    /// He is scrolling: a trailer never starts then.
    let scrolling: Bool
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var policy = AutoplayPolicy.shared
    /// A card covers Home: the hero holds still (no rotation, no trailer) until it closes.
    @ObservedObject private var cards = CardStack.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.layoutDirection) private var direction
    @Environment(\.present) private var present
    @StateObject private var engine = TrailerEngine()
    @State private var width: CGFloat = 0
    @State private var fill: CGFloat = 0
    @State private var trailerKey: String?
    /// He just touched the hero (My Box): the slide holds still for a while so it never changes under his finger.
    @State private var held = false
    @State private var holdCount = 0

    static let aspect: CGFloat = 1.42   // height / width
    private static let slideSeconds: Double = 7
    private static let holdSeconds: Double = 20

    private var index: Int { min(model.heroIndex, max(0, model.hero.count - 1)) }
    /// May keep playing (on screen, app active, allowed).
    private var mayPlay: Bool { active && onScreen && !covered && phase == .active && policy.allowed }
    private var covered: Bool { !cards.isEmpty }
    /// May start (also not while scrolling).
    private var canPlay: Bool { mayPlay && !scrolling }
    private var trailerRunning: Bool { trailerKey != nil && engine.phase != .failed && engine.phase != .ended }
    /// The slides move on by themselves, except with VoiceOver or Switch Control (content that changes on its own
    /// under the reader is hard to follow) and in UI tests. Swiping and the segments still change the slide.
    private var autoAdvances: Bool {
        !Services.uiTest && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .bottom) {
                Theme.placeholder
                if model.hero.isEmpty {
                    if let error = model.heroFailed {
                        ErrorRetry(message: error) { Task { await model.loadHero(force: true) } }
                            .padding(.bottom, 64)
                    } else {
                        Color.clear.shimmer()
                    }
                } else {
                    let item = model.hero[index]
                    ZStack {
                        artwork(item, w: w, h: h)
                            .id(item.id)
                            .transition(.opacity.animation(Motion.hero))
                        if let key = trailerKey {
                            TrailerLayer(key: key, engine: engine)
                                .frame(width: w, height: h)
                                .id(key)
                        }
                    }
                    .frame(width: w, height: h)
                    .clipped()
                    .visualEffect { content, proxy in
                        // Stretch when pulled down, move slower than the page when scrolled up (depth).
                        let y = proxy.frame(in: .scrollView).minY
                        return content
                            .offset(y: y < 0 ? -y * 0.45 : 0)
                            .scaleEffect(y > 0 ? 1 + y / max(1, proxy.size.height) : 1, anchor: .bottom)
                    }
                    scrims
                    info(item, w: w)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 16)
                        .visualEffect { content, proxy in
                            let y = proxy.frame(in: .scrollView).minY
                            return content.opacity(Double(max(0, min(1, (y - 40) / 180))))
                        }
                    if engine.visible {
                        MuteButton(muted: engine.muted) { engine.muted.toggle() }
                            .accessibilityIdentifier("hero.mute")
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(.trailing, 12)
                            .padding(.bottom, 112)
                            .transition(.opacity)
                    }
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            // Simultaneous, so a vertical drag that starts on the hero still scrolls Home (a plain .gesture here
            // swallowed the scroll on iOS 18+, leaving the rows below out of reach).
            .simultaneousGesture(swipe)
        }
        .aspectRatio(1 / Self.aspect, contentMode: .fit)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: "\(index)-\(active)-\(onScreen)-\(covered)-\(phase == .active)-\(model.hero.count)-\(trailerRunning)-\(held)-\(holdCount)") { await rotate() }
        .task(id: model.hero.isEmpty ? "" : model.hero[index].id) {
            // The slide on screen is the likeliest tap: its Details page is warmed so it opens complete.
            guard !model.hero.isEmpty else { return }
            DetailsPrefetcher.shared.appeared(model.hero[index], tmdb: app.tmdb)
        }
        .task(id: "\(index)-\(canPlay)-\(model.heroTrailers.count)") {
            if trailerKey == nil { await mountTrailer() }
        }
        .onChange(of: engine.phase) { _, p in
            if p == .ended {
                if let key = trailerKey { model.playedTrailers.insert(key) }
                step(1)
            }
            if p == .failed { trailerKey = nil }
        }
        .onChange(of: mayPlay) { _, ok in
            if !ok { trailerKey = nil }
        }
        .animation(Motion.fade, value: engine.visible)
        .screenID("hero")
    }

    // MARK: art

    @ViewBuilder
    private func artwork(_ item: MediaItem, w: CGFloat, h: CGFloat) -> some View {
        let art = model.heroArt[item.id]
        // Full-bleed art: the full-size file decoded to the exact screen pixels (w780 posters and w1280
        // backdrops are smaller than this frame and looked soft).
        if let poster = art?.textlessPosterPath {
            RemoteImage(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality)
                .frame(width: w, height: h)
        } else if art != nil || model.heroArtDone {
            RemoteImage(path: item.backdropPath, kind: .backdrop, width: w, height: h, quality: Self.artQuality)
                .frame(width: w, height: h)
        } else {
            Theme.placeholder.frame(width: w, height: h)
        }
    }

    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 176)
            Spacer()
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black.opacity(0.7), location: 0.45),
                                   .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 336)
        }
        .allowsHitTesting(false)
    }

    // MARK: info

    private func info(_ item: MediaItem, w: CGFloat) -> some View {
        VStack(spacing: 12) {
            Button {
                present(.title(item, source: "hero|\(item.id)"))
            } label: {
                LogoReveal(key: item.id) { titleArt(item, w: w) }
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("hero.logo")

            Text(meta(item))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .id("meta-\(item.id)")
                .transition(.opacity)

            HStack(spacing: 12) {
                Button {
                    present(.title(item, source: "hero|\(item.id)"))
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 15, weight: .bold))
                        Text(L("تشغيل")).font(Typo.button())
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(SweepPressStyle(color: Color(white: 0.45)))
                .accessibilityIdentifier("hero.play")

                BoxButton(saved: library.contains(item)) {
                    app.toggleLibrary(item)
                    hold()
                }
                    .accessibilityIdentifier("hero.box")
            }

            if model.hero.count > 1 { segments }
        }
    }

    @ViewBuilder
    private func titleArt(_ item: MediaItem, w: CGFloat) -> some View {
        if let logo = model.heroArt[item.id]?.logoPath {
            RemoteImage(path: logo, kind: .logo, width: min(264, w * 0.66), height: 96, mode: .fit)
                .frame(width: min(264, w * 0.66), height: 96)
                .accessibilityLabel(item.title)
        } else {
            Text(item.title)
                .font(.system(size: 32, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
                .frame(height: 96)
        }
    }

    private func meta(_ item: MediaItem) -> String {
        var parts: [String] = item.genreIDs.prefix(2).compactMap { app.genreNames[$0] }
        if let y = item.year { parts.append(y) }
        if let r = item.ratingText { parts.append("★ \(r)") }
        if parts.isEmpty { parts.append(item.kind == .movie ? L("فيلم") : L("مسلسل")) }
        return parts.joined(separator: "  ·  ")
    }

    /// One segment per slide: passed full, current filling (time or trailer progress), next empty. Tap to jump.
    private var segments: some View {
        let n = model.hero.count
        let trailerFill: CGFloat? = trailerRunning && engine.duration > 4
            ? CGFloat(min(1, engine.time / max(1, engine.duration - 3.2))) : nil
        return HStack(spacing: 4) {
            ForEach(0..<n, id: \.self) { i in
                let f: CGFloat = i < index ? 1 : (i == index ? (trailerFill ?? fill) : 0)
                Button {
                    guard i != index else { return }
                    Haptics.tick()
                    jump(to: i)
                } label: {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.28))
                        Capsule().fill(Color.white).frame(width: (24 * f).rounded())
                    }
                    .frame(width: 24, height: 3)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hero.segment.\(i)")
            }
        }
        .environment(\.layoutDirection, direction)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hero.segments")
    }

    // MARK: rotation

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { v in
                guard abs(v.translation.width) > 50, abs(v.translation.width) > abs(v.translation.height) else { return }
                let forward = direction == .rightToLeft ? v.translation.width > 0 : v.translation.width < 0
                Haptics.tick()
                step(forward ? 1 : -1)
            }
    }

    private func jump(to i: Int) {
        trailerKey = nil
        held = false
        withAnimation(Motion.hero) { model.heroIndex = i }
    }

    private func step(_ delta: Int) {
        let n = model.hero.count
        guard n > 1 else { return }
        jump(to: (index + delta + n) % n)
    }

    /// Keeps the current slide (progress paused) after he acts on it; rotation resumes by itself after holdSeconds.
    private func hold() {
        held = true
        holdCount += 1   // each touch restarts the hold
    }

    private func rotate() async {
        fill = 0
        if held {
            // Paused: no progress animation, no slide change, until the hold ends or he swipes.
            try? await Task.sleep(nanoseconds: UInt64(Self.holdSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            held = false
            return
        }
        guard active, onScreen, !covered, phase == .active, model.hero.count > 1, !trailerRunning else { return }
        prefetchNext()
        // Still slide: no progress animation and no timer, so nothing on Home moves until he does.
        guard autoAdvances else { return }
        withAnimation(.linear(duration: Self.slideSeconds)) { fill = 1 }
        try? await Task.sleep(nanoseconds: UInt64(Self.slideSeconds * 1_000_000_000))
        guard !Task.isCancelled, !trailerRunning else { return }
        step(1)
    }

    /// After the art has shown for 1.5 s, mount the muted trailer (it fades in only once it plays cleanly).
    private func mountTrailer() async {
        // Each trailer plays once per session, muted.
        guard canPlay, !model.hero.isEmpty, let key = model.heroTrailers[model.hero[index].id],
              !model.playedTrailers.contains(key) else { return }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled, canPlay else { return }
        engine.muted = true
        engine.start()
        trailerKey = key
    }

    /// Warm the next slide's art (the exact file and size the slide will ask for) so the cross-fade never shows a gap.
    private func prefetchNext() {
        let n = model.hero.count
        guard n > 1, width > 0 else { return }
        let next = model.hero[(index + 1) % n]
        let w = width, h = w * Self.aspect
        let plan: RemoteImage.Plan
        if let poster = model.heroArt[next.id]?.textlessPosterPath {
            plan = RemoteImage.plan(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality)
        } else {
            plan = RemoteImage.plan(path: next.backdropPath, kind: .backdrop, width: w, height: h, quality: Self.artQuality)
        }
        if let url = plan.url { ImagePipeline.shared.prefetch([url], pixel: plan.pixel) }
        // The next title's page is a likely tap: warm its Details too.
        DetailsPrefetcher.shared.appeared(next, tmdb: app.tmdb)
    }

    private static let artQuality = ImageQuality.original(decodeScale: 1)
}

/// Title logo reveal: a soft wipe across with an 8pt rise, once per slide (fade with Reduce Motion).
struct LogoReveal<Content: View>: View {
    let key: String
    let content: () -> Content
    @State private var shown = false
    @Environment(\.contentReveals) private var reveals

    init(key: String, @ViewBuilder content: @escaping () -> Content) {
        self.key = key
        self.content = content
    }

    var body: some View {
        let on = shown || !reveals
        return content()
            .mask {
                GeometryReader { g in
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 1.25)
                        .offset(x: on || Motion.reduceMotion ? 0 : -g.size.width * 1.25)
                }
            }
            .offset(y: on || Motion.reduceMotion ? 0 : 8)
            .opacity(on ? 1 : 0)
            .id(key)
            .onAppear { reveal() }
            .onChange(of: key) { _, _ in
                shown = false
                reveal()
            }
    }

    private func reveal() {
        guard reveals else { return }
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.expoOut(0.7).delay(0.1)) { shown = true }
    }
}
