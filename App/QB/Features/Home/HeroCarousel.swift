import SwiftUI
import UIKit
import QBKit

/// Full-bleed hero: textless poster art (or the backdrop), the title logo revealed per slide, one dash per slide,
/// and the trailer playing muted after the art has shown for 1.5 s. The slide never changes by itself: only a swipe,
/// a tap on a dash, or a new pick after pull to refresh changes it. Tapping the picture opens the title.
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
    @State private var trailerKey: String?

    static let aspect: CGFloat = 1.42   // height / width

    private var index: Int { min(model.heroIndex, max(0, model.hero.count - 1)) }
    /// May keep playing (on screen, app active, allowed).
    private var mayPlay: Bool { active && onScreen && !covered && phase == .active && policy.allowed && app.trailer == nil }
    private var covered: Bool { !cards.isEmpty }
    /// May start (also not while scrolling).
    private var canPlay: Bool { mayPlay && !scrolling }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .bottom) {
                // One black layer behind the picture: nothing lighter can ever show at its edges.
                Color.black
                if model.hero.isEmpty {
                    if let error = model.heroFailed {
                        ErrorRetry(message: error) { Task { await model.loadHero(force: true) } }
                            .padding(.bottom, 64)
                    } else {
                        Color.clear.shimmer()
                    }
                } else {
                    let item = model.hero[index]
                    // The picture and its shading are one layer: on pull to refresh the whole layer stretches up
                    // from its bottom edge, so the pulled area is filled by the same picture with no band or seam.
                    // Scrolling up moves it with the page (no parallax: a picture sliding out under its own shading
                    // left a hard-edged dim copy below the hero).
                    ZStack {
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
                        scrims
                    }
                    .frame(width: w, height: h)
                    // Full bleed from the very top of the glass: the top corners follow the screen's own curve, the
                    // bottom ones are continuous too (they sit in the black the picture fades into, so no edge shows).
                    .clipShape(Self.shape)
                    .contentShape(Rectangle())
                    .onTapGesture { present(.title(item, source: "hero|\(item.id)")) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("hero.art")
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .scrollView).minY
                        return content.scaleEffect(y > 0 ? 1 + y / max(1, proxy.size.height) : 1, anchor: .bottom)
                    }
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
        .task(id: "\(index)-\(active)-\(onScreen)-\(model.hero.count)-\(width)") { prefetchNeighbours() }
        .task(id: model.hero.isEmpty ? "" : model.hero[index].id) {
            // The slide on screen is the likeliest tap: its Details page is warmed so it opens complete.
            guard !model.hero.isEmpty else { return }
            DetailsPrefetcher.shared.appeared(model.hero[index], tmdb: app.tmdb)
        }
        .task(id: "\(index)-\(canPlay)-\(model.heroTrailers.count)") {
            if trailerKey == nil { await mountTrailer() }
        }
        .onChange(of: engine.phase) { _, p in
            // A trailer that ends leaves its picture on screen; the slide does not move on by itself.
            if p == .ended {
                if let key = trailerKey { model.playedTrailers.insert(key) }
                trailerKey = nil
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
        // A frame painted around the art (a light margin and a thin line on the sides) is cropped off, so the
        // picture always runs edge to edge.
        if let poster = art?.textlessPosterPath {
            RemoteImage(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality, trimFrame: true)
                .frame(width: w, height: h)
        } else if art != nil || model.heroArtDone {
            RemoteImage(path: item.backdropPath, kind: .backdrop, width: w, height: h, quality: Self.artQuality, trimFrame: true)
                .frame(width: w, height: h)
        } else {
            Color.black.frame(width: w, height: h)
        }
    }

    /// Top: one light, thin shade so the clock and the title stay readable without darkening the art. Bottom: one
    /// continuous fade into the black page (no band, no seam).
    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0),
                                   .init(color: .black.opacity(0.18), location: 0.45),
                                   .init(color: .black.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 112)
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

    /// One dash per slide: the slide on screen is white, the others dim. Tap a dash to jump to its slide.
    private var segments: some View {
        let n = model.hero.count
        return HStack(spacing: 4) {
            ForEach(0..<n, id: \.self) { i in
                Button {
                    guard i != index else { return }
                    Haptics.tick()
                    jump(to: i)
                } label: {
                    Capsule()
                        .fill(i == index ? Color.white : Color.white.opacity(0.28))
                        .frame(width: 24, height: 3)
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                        .animation(Motion.fade, value: index)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hero.segment.\(i)")
                .accessibilityAddTraits(i == index ? .isSelected : [])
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
        withAnimation(Motion.hero) { model.heroIndex = i }
    }

    private func step(_ delta: Int) {
        let n = model.hero.count
        guard n > 1 else { return }
        jump(to: (index + delta + n) % n)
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

    /// Warm the slides either side (the exact file and size each will ask for) so a swipe never shows a gap.
    private func prefetchNeighbours() {
        let n = model.hero.count
        guard n > 1, width > 0, active, onScreen else { return }
        for delta in [1, n - 1] {
            let next = model.hero[(index + delta) % n]
            let w = width, h = w * Self.aspect
            let plan: RemoteImage.Plan
            if let poster = model.heroArt[next.id]?.textlessPosterPath {
                plan = RemoteImage.plan(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality)
            } else {
                plan = RemoteImage.plan(path: next.backdropPath, kind: .backdrop, width: w, height: h, quality: Self.artQuality)
            }
            if let url = plan.url { ImagePipeline.shared.prefetch([url], pixel: plan.pixel) }
        }
        // The next title's page is a likely tap: warm its Details too.
        DetailsPrefetcher.shared.appeared(model.hero[(index + 1) % n], tmdb: app.tmdb)
    }

    private static let artQuality = ImageQuality.original(decodeScale: 1)

    static var shape: UnevenRoundedRectangle {
        let top = Theme.screenCorner
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: 28, bottomTrailingRadius: 28,
                                      topTrailingRadius: top, style: .continuous)
    }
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
