import SwiftUI
import UIKit
import QBKit

/// Full-bleed hero: textless poster art (or the backdrop), the title logo revealed per slide, one dash per slide,
/// and the trailer playing muted after the art has shown for 1.5 s. The slide never changes by itself: only a swipe,
/// a tap on a dash changes it. Tapping the picture opens the title.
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
    /// The finger's horizontal move on the hero (screen points), 0 at rest.
    @State private var dragX: CGFloat = 0
    /// nil until the drag shows its direction; true = sideways (the hero moves), false = up/down (Home scrolls).
    @State private var sideways: Bool?
    @State private var settling = false
    /// QBB2-13: true while a drag runs; SwiftUI puts it back to false also when the drag is cancelled (onEnded is
    /// not called then), so the swipe state is reset in that case too.
    @GestureState private var dragging = false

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
                    // The picture and its shading are one layer (Home no longer bounces or pulls to refresh, so it
                    // never stretches; the stretch below only guards a page that is pulled past its top).
                    // Scrolling up moves it with the page (no parallax: a picture sliding out under its own shading
                    // left a hard-edged dim copy below the hero).
                    ZStack {
                        ZStack {
                            // QBB2-11 item 4: the slides sit side by side and follow the finger 1:1 (the one before
                            // and after are already decoded), then settle with a short firm spring. Laid out in
                            // screen coordinates (left to right) so the offsets mean the same in both languages.
                            ZStack {
                                ForEach(pageOffsets, id: \.self) { d in
                                    let it = model.hero[(index + d + model.hero.count) % model.hero.count]
                                    artwork(it, w: w, h: h)
                                        .id(it.id)
                                        .offset(x: CGFloat(d) * w * nextSide + dragX)
                                        .transition(.opacity)
                                }
                            }
                            .environment(\.layoutDirection, .leftToRight)
                            if let key = trailerKey {
                                TrailerLayer(key: key, engine: engine)
                                    .frame(width: w, height: h)
                                    .offset(x: dragX)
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
        .onChange(of: dragging) { _, now in
            guard !now else { return }
            // Checked a moment later: a normal release has run onEnded by then (sideways is nil again); only a
            // cancelled drag still holds its state, which is put back here (no half-moved slide, no stale direction).
            DispatchQueue.main.async {
                guard !dragging, !settling, sideways != nil || dragX != 0 else { return }
                sideways = nil
                withAnimation(Self.settle) { dragX = 0 }
            }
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

    /// The side of the screen the next slide waits on: right in English, left in Arabic.
    private var nextSide: CGFloat { direction == .rightToLeft ? -1 : 1 }

    /// The slide before, this one and the one after (only this one when there is a single slide).
    private var pageOffsets: [Int] { model.hero.count > 1 ? [-1, 0, 1] : [0] }

    /// Follows the finger at once (no threshold wait, no animation while dragging); on release it settles on the
    /// next / previous slide or back, with a short spring that ends without a bounce. Measured in screen
    /// coordinates, like the slide offsets.
    private var swipe: some Gesture {
        // QBB2-13: 24 pt again (8 pt took the touch before Home's scroll view could, so Home did not scroll from the
        // hero; UI tests 1, 4 and 5 failed since QBB2-11).
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { v in
                guard model.hero.count > 1, !settling else { return }
                if sideways == nil {
                    sideways = abs(v.translation.width) > abs(v.translation.height)
                }
                guard sideways == true else { return }
                if trailerKey != nil { trailerKey = nil }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { dragX = v.translation.width }
            }
            .onEnded { v in
                let wasSideways = sideways == true
                sideways = nil
                guard wasSideways, model.hero.count > 1, !settling else { return }
                let w = max(1, width)
                let moved = v.translation.width
                // A quick flick counts as much as a long drag.
                let flick = v.predictedEndTranslation.width
                let goes = abs(moved) > w * 0.22 || (abs(flick) > w * 0.5 && flick.sign == moved.sign)
                guard goes, moved != 0 else {
                    withAnimation(Self.settle) { dragX = 0 }
                    return
                }
                // Moving toward the side the next slide waits on brings the previous one.
                let forward = (moved < 0) == (nextSide > 0)
                Haptics.tick()
                settling = true
                withAnimation(Self.settle, completionCriteria: .logicallyComplete) {
                    dragX = forward ? -nextSide * w : nextSide * w
                } completion: {
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) {
                        // QBB2-13: the hero list may have been replaced (even emptied) while settling: no % 0.
                        let n = model.hero.count
                        if n > 0 { model.heroIndex = (index + (forward ? 1 : -1) + n) % n }
                        dragX = 0
                    }
                    settling = false
                }
            }
    }

    /// Short and firm: about a quarter second, no overshoot (item 4 / 5).
    static let settle = Animation.spring(response: 0.28, dampingFraction: 1)

    private func jump(to i: Int) {
        trailerKey = nil
        withAnimation(Motion.fade) { model.heroIndex = i }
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
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.expoOut(0.35)) { shown = true }
    }
}
