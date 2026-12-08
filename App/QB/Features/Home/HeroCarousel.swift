import SwiftUI
import UIKit
import QBKit

/// QBB2-17: the hero is now a tall rounded card inset under the Home header (TryBox look).
/// Hero: textless poster art (or the backdrop), the title logo revealed per slide, one dash per slide,
/// and the trailer playing muted after the art has shown for 1.5 s. The slide never changes by itself: only a swipe,
/// a tap on a dash changes it. Tapping the picture opens the title.
/// QBB2-14: the slides are a native paging ScrollView (keyed by title, so a swipe never rebuilds or reloads a
/// picture, and a page can't stop halfway); UIKit keeps the sideways pager and Home's vertical scroll apart.
struct HeroCarousel: View {
    @ObservedObject var model: HomeModel
    let active: Bool
    /// The hero is on screen (Home at the top): trailers only play then.
    let onScreen: Bool
    /// He is scrolling: a trailer never starts then.
    let scrolling: Bool
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var awards = AwardsStore.shared
    @ObservedObject private var policy = AutoplayPolicy.shared
    /// A card covers Home: the hero holds still (no rotation, no trailer) until it closes.
    @ObservedObject private var cards = CardStack.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.layoutDirection) private var direction
    @Environment(\.present) private var present
    @StateObject private var engine = TrailerEngine()
    @State private var width: CGFloat = 0
    @State private var trailerKey: String?
    /// QBB2-14: the title on screen in the pager (kept in step with model.heroIndex both ways).
    @State private var heroID: String?
    /// QBB2-14: the pager is moving (finger down, gliding or animating to a page): the trailer pauses and hides, and
    /// no new one mounts until it rests.
    @State private var paging = false
    /// QBB2-20: the pager's sideways offset, kept without redrawing (read when it comes to rest).
    @State private var pagerOffset = PagerOffset()

    /// QBB2-19: exactly 2:3, the shape of a poster, so the whole key art shows (1.42 cut the top and bottom off).
    static let aspect: CGFloat = 1.5   // height / width
    /// QBB2-20: how far the ambient glow reaches above its old top edge (status bar + a long rubber-band pull).
    static let ambientReach: CGFloat = 640
    /// QBB2-20: the space between two cards while they slide (half on each side of a card). More than the 20 pt page
    /// margin, so the next card is fully off screen at rest.
    static let cardGap: CGFloat = 24
    /// The mute circle sits 12 pt from the card's top and left edges: 12 minus the 7 pt its 44 pt tap area overhangs.
    static let muteInset: CGFloat = CGFloat(12) - (CGFloat(44) - MuteButton.size) / CGFloat(2)

    private var index: Int { min(model.heroIndex, max(0, model.hero.count - 1)) }
    /// May keep playing (on screen, app active, allowed).
    private var mayPlay: Bool { active && onScreen && !covered && phase == .active && policy.allowed && app.trailer == nil }
    /// QBB2-20: Settings and the pages it opens cover Home too (they are not cards): the muted trailer used to mount
    /// and play behind Settings, so on closing it the hero showed the trailer's black opening (a studio logo such as
    /// المتحدة UNITED) instead of the poster.
    private var covered: Bool { !cards.isEmpty || app.showSettings || app.showSources || app.showPlayers }
    /// May start (also not while scrolling).
    private var canPlay: Bool { mayPlay && !scrolling && !paging }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .bottom) {
                if model.hero.isEmpty {
                    ZStack(alignment: .bottom) {
                        // One black layer behind the picture: nothing lighter can ever show at its edges.
                        Color.black
                        if let error = model.heroFailed {
                            ErrorRetry(message: error) { Task { await model.loadHero(force: true) } }
                                .padding(.bottom, 64)
                        } else {
                            Color.clear.shimmer()
                        }
                    }
                    .frame(width: w, height: h)
                    .clipShape(Self.shape)
                } else {
                    // QBB2-20 (his request): the CARD is what moves. Each title is its own rounded card - its poster
                    // pinned inside it (no parallax, no picture sliding inside a fixed frame), its awards line, logo
                    // and buttons - and a swipe pages whole cards. Pages are the card plus a gap (Self.cardGap) so
                    // the cards read as separate boxes while they slide and the next one is off screen at rest; the
                    // pager is not clipped to the card, so a card slides out to the screen edge. Still a native
                    // paging ScrollView keyed by title (no rebuild or reload at the end of a swipe), in the app's
                    // direction (in Arabic the next card comes from the left).
                    let page: CGFloat = w + Self.cardGap
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 0) {
                                ForEach(model.hero, id: \.id) { it in
                                    card(it, w: w, h: h, current: it.id == model.hero[index].id)
                                        .frame(width: w, height: h)
                                        .padding(.horizontal, Self.cardGap / 2)
                                        .frame(width: page, height: h)
                                        .id(it.id)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $heroID)
                        .scrollIndicators(.hidden)
                        .scrollDisabled(model.hero.count < 2)
                        .scrollClipDisabled()
                        .frame(width: page, height: h)
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in pagerOffset.x = x }
                        .onScrollPhaseChange { _, p in
                            pagerPhase(p)
                            if p == .idle { resnap(proxy, page: page) }
                        }
                        // QBB2-20: a new width or a new list of titles puts the pager back exactly on its card (an
                        // offset kept from an old width left the card stuck part-way, a black strip beside it).
                        .onChange(of: w) { _, _ in snap(proxy) }
                        .onChange(of: model.hero.map(\.id)) { _, _ in snap(proxy) }
                    }
                    .frame(width: w, height: h)
                }
            }
            .frame(width: w, height: h)
        }
        .onAppear { syncPager(animated: false) }
        // The pager settled on a slide: the model follows (no animation: the pager already moved).
        .onChange(of: heroID) { _, id in
            guard let id, let i = model.hero.firstIndex(where: { $0.id == id }), i != model.heroIndex else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { model.heroIndex = i }
            if paging { Haptics.tick() }
        }
        // A dash tap or a refresh moved the model: the pager scrolls there.
        .onChange(of: model.heroIndex) { _, _ in
            syncPager(animated: true)
            // A trailer left from the slide before goes once the pager rests (pagerPhase does it if still moving).
            if !paging, let key = trailerKey, model.hero.isEmpty || model.heroTrailers[model.hero[index].id] != key {
                trailerKey = nil
            }
        }
        .onChange(of: model.hero.map(\.id)) { _, _ in syncPager(animated: false) }
        .aspectRatio(1 / Self.aspect, contentMode: .fit)
        .background(alignment: .top) { ambient }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: "\(index)-\(active)-\(onScreen)-\(model.hero.count)-\(width)") { prefetchNeighbours() }
        .task(id: model.hero.isEmpty ? "" : model.hero[index].id) {
            // The slide on screen is the likeliest tap: its Details page is warmed so it opens complete.
            guard !model.hero.isEmpty else { return }
            DetailsPrefetcher.shared.appeared(model.hero[index], tmdb: app.tmdb)
            StreamWarmer.shared.rested(model.hero[index], dwell: 2.5)   // QBB2-25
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

    // MARK: card

    /// QBB2-20: one title's whole card - poster (and its trailer when it is the card on screen), the fade, the awards
    /// line, logo and buttons, and the small sound button - clipped to the rounded card shape as one unit. Only the
    /// card on screen is visible to VoiceOver and UI tests (the ids stay unique); the others are pictures in passing.
    @ViewBuilder
    private func card(_ item: MediaItem, w: CGFloat, h: CGFloat, current: Bool) -> some View {
        ZStack(alignment: .bottom) {
            // One black layer behind the picture: nothing lighter can ever show at its edges.
            Color.black
            ZStack {
                ZStack {
                    artwork(item, w: w, h: h)
                        .frame(width: w, height: h)
                        .clipped()
                    if current, let key = trailerKey {
                        // Paused and hidden (not torn down) while the pager moves; removed once it rests on another
                        // card.
                        TrailerLayer(key: key, engine: engine)
                            .frame(width: w, height: h)
                            .opacity(paging ? 0 : 1)
                            .id(key)
                    }
                }
                .frame(width: w, height: h)
                .clipped()
                scrims
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            // QBB2-14 (feel): the same light tap feel as every other card when the picture opens the title.
            .onTapGesture {
                Haptics.press()
                present(.title(item, source: "hero|\(item.id)"))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(current ? "hero.art" : "hero.art.other")
            info(item, w: w)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                // QBB2-21: subtle depth while a card slides - its logo, awards and buttons trail the card by up to
                // 28 pt, so they read as floating a little above the poster. The card (poster, logo, buttons) still
                // pages as one whole card; at rest nothing is offset. Reduce Motion: none.
                .modifier(HeroDepthParallax())
                .visualEffect { content, proxy in
                    // Fades as Home scrolls up (the vertical page, not the sideways pager).
                    let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                    return content.opacity(Double(max(0, min(1, (y - 40) / 180))))
                }
            if current && engine.visible {
                // QBB2-19: small (30 pt) in the card's top-left corner - the physical left in Arabic too - 12 pt from
                // both edges (the 44 pt tap area overhangs by 7), clear of the awards line, the logo and the buttons.
                MuteButton(muted: engine.muted) { engine.muted.toggle() }
                    .accessibilityIdentifier("hero.mute")
                    .padding(.leading, Self.muteInset)
                    .padding(.top, Self.muteInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.layoutDirection, .leftToRight)
                    .transition(.opacity)
            }
        }
        .frame(width: w, height: h)
        .clipShape(Self.shape)
        .overlay(Self.shape.strokeBorder(Color.white.opacity(0.10), lineWidth: Theme.hair))
        .accessibilityHidden(!current)
    }

    /// QBB2-20: puts the pager exactly on the card on screen, at once (after a width or list change).
    private func snap(_ proxy: ScrollViewProxy) {
        guard !model.hero.isEmpty else { return }
        let id = heroID ?? model.hero[index].id
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { proxy.scrollTo(id, anchor: .center) }
    }

    /// QBB2-20: when the pager comes to rest between two cards (it never should; a stuck offset showed a black strip
    /// beside the card), it settles onto the nearest one with the usual short spring.
    private func resnap(_ proxy: ScrollViewProxy, page: CGFloat) {
        guard !model.hero.isEmpty, page > 1 else { return }
        let r = abs(pagerOffset.x).truncatingRemainder(dividingBy: page)
        guard r > CGFloat(1), r < page - CGFloat(1) else { return }
        let id = heroID ?? model.hero[index].id
        withAnimation(Self.settle) { proxy.scrollTo(id, anchor: .center) }
    }

    // MARK: art

    /// QBB2-19 (TryBox): a soft glow of the slide's own colours around the card and up behind the header, fading
    /// into the page colour. Drawn from a tiny copy (it is meant to be soft), never touches.
    @ViewBuilder
    private var ambient: some View {
        // QBB2-25: no glow on Low Power (a 60 pt blur redrawn on every slide).
        if !model.hero.isEmpty, width > 0, !policy.lowPower {
            let item = model.hero[index]
            let path = model.heroArt[item.id]?.textlessPosterPath ?? item.posterPath
            // QBB2-20: the glow reaches up under the status bar and well past it (Self.ambientReach), so the top of
            // the screen is never a separate black band and a pull down at the top (rubber-band) shows the same glow
            // behind Home, not a plain backdrop. Below the old top edge it is drawn exactly as before.
            let base: CGFloat = width * Self.aspect * CGFloat(0.9)
            let reach: CGFloat = Self.ambientReach
            let total: CGFloat = base + reach
            RemoteImage(path: path, kind: .poster, width: CGFloat(60))
                .frame(width: width + CGFloat(120), height: total)
                .blur(radius: 60)
                .opacity(0.42)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                             .init(color: .black, location: reach / total),
                                             .init(color: .black.opacity(0.6), location: (reach + base * CGFloat(0.5)) / total),
                                             .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .offset(y: CGFloat(-140) - reach)
                .animation(Motion.fade, value: item.id)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func artwork(_ item: MediaItem, w: CGFloat, h: CGFloat) -> some View {
        let art = model.heroArt[item.id]
        // Full-bleed art: the full-size file decoded to the exact screen pixels (w780 posters and w1280
        // backdrops are smaller than this frame and looked soft).
        // A frame painted around the art (a light margin and a thin line on the sides) is cropped off, so the
        // picture always runs edge to edge.
        if let poster = art?.textlessPosterPath ?? (art != nil || model.heroArtDone ? item.posterPath : nil) {
            // QBB2-19: always a 2:3 poster in the 2:3 card - shown whole, never a wide backdrop cut down to a strip.
            // With no text-free poster the title's own poster is used (its title is on it, so no logo is laid over).
            RemoteImage(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality, trimFrame: true)
                .frame(width: w, height: h)
        } else if art != nil || model.heroArtDone {
            // No poster at all: the backdrop is shown whole (fit), centred on black.
            RemoteImage(path: item.backdropPath, kind: .backdrop, width: w, height: w * 9 / 16, mode: .fit, quality: Self.artQuality)
                .frame(width: w, height: h * 0.75)
                .frame(width: w, height: h, alignment: .top)
        } else {
            Color.black.frame(width: w, height: h)
        }
    }

    /// Bottom: one continuous fade into the black page (no band, no seam).
    private var scrims: some View {
        VStack(spacing: 0) {
            // QBB2-19: no top shade - the art shows at full brightness up to its top edge.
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

    /// QBB2-18 (TryBox, recording 12:08): the awards line with its laurel ABOVE the logo, the logo, a red bar for
    /// how far he got when he already started it, then two buttons only: a white تشغيل (متابعة when started, which
    /// plays from where he stopped) and a dark مزيد من المعلومات. No صندوقي square and no page dashes (the pager
    /// still swipes; its position is read out on hero.segments for VoiceOver).
    private func info(_ item: MediaItem, w: CGFloat) -> some View {
        let started = history.history.continueWatching().first { $0.item.id == item.id }
        return VStack(spacing: 10) {
            awardsLine(item)
                .id("awards-\(item.id)")
                .transition(.opacity)

            Button {
                present(.title(item, source: "hero|\(item.id)"))
            } label: {
                LogoReveal(key: item.id) { titleArt(item, w: w) }
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("hero.logo")

            if let started {
                // The red progress line under the logo (TryBox t7): track and fill, square ends, one width.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.24))
                        Capsule().fill(Theme.red).frame(width: max(3, g.size.width * started.progress))
                    }
                }
                .frame(width: min(180, w * 0.46), height: 3)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityElement()
                .accessibilityLabel(L("تقدم المشاهدة"))
                .accessibilityValue("\(Int((started.progress * 100).rounded()))%")
                .accessibilityIdentifier("hero.progress")
                .transition(.opacity)
            }

            HStack(spacing: 10) {
                Button {
                    if let started {
                        Haptics.press()
                        app.playback = DownloadManager.shared.playbackRequest(item: started.item, details: nil, season: started.season,
                                                                              episode: started.episode, episodeName: started.episodeName)
                    } else {
                        present(.title(item, source: "hero|\(item.id)"))
                    }
                } label: {
                    HStack(spacing: 7) {
                        // QBB2-19 (Liquid Glass UI Action Button): the play icon melts into the button while held.
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .bold)).meltsOnPress()
                        Text(started == nil ? L("تشغيل") : L("متابعة")).font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.pillHeight)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(SweepPressStyle(color: Color(white: 0.45)))
                .accessibilityIdentifier("hero.play")
                .accessibilityValue(started == nil ? "play" : "resume")

                Button {
                    Haptics.press()
                    present(.title(item, source: "hero|\(item.id)"))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle").font(.system(size: 14, weight: .semibold))
                        Text(L("مزيد من المعلومات")).font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.pillHeight)
                    // QBB2-26: a floating pill over the poster - Liquid Glass (non-interactive pane, no nested blur).
                    .background(SiteGlass(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)))
                }
                .buttonStyle(PressStyle(haptic: false))
                .accessibilityIdentifier("hero.info")
            }
            .padding(.top, 4)

            if model.hero.count > 1 { pagePosition }
        }
        .animation(Motion.fade, value: started?.progress)
    }

    /// The laurel and the awards line; keeps its height when there is none, so the logo never jumps.
    private func awardsLine(_ item: MediaItem) -> some View {
        let line = awards.line(item)
        return HStack(spacing: 5) {
            if let line {
                Image(systemName: "laurel.leading").font(.system(size: 13, weight: .semibold))
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Image(systemName: "laurel.trailing").font(.system(size: 13, weight: .semibold))
            }
        }
        .foregroundStyle(Color(red: 0.95, green: 0.78, blue: 0.35))
        .frame(height: 18)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hero.awards")
        .task(id: item.id) { await awards.load(item, tmdb: app.tmdb) }
    }

    @ViewBuilder
    private func titleArt(_ item: MediaItem, w: CGFloat) -> some View {
        let art = model.heroArt[item.id]
        if (art != nil || model.heroArtDone), art?.textlessPosterPath == nil, item.posterPath != nil {
            // The title's own poster already carries its title.
            Color.clear.frame(height: 96).accessibilityLabel(item.title)
        } else if let logo = art?.logoPath {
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

    /// QBB2-18: no visible dashes (TryBox has none); the slide position stays readable for VoiceOver and tests.
    private var pagePosition: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(L("الصفحة"))
            .accessibilityValue("\(index + 1)/\(model.hero.count)")
            .accessibilityIdentifier("hero.segments")
    }

    // MARK: rotation

    /// QBB2-14: puts the pager on the model's slide (dash taps, refresh, a new hero list).
    private func syncPager(animated: Bool) {
        guard !model.hero.isEmpty else { heroID = nil; return }
        let id = model.hero[index].id
        guard heroID != id else { return }
        if animated { withAnimation(Self.settle) { heroID = id } } else { heroID = id }
    }

    /// QBB2-14: while the pager moves the trailer is paused and hidden (a WKWebView is never torn down mid-swipe);
    /// once it rests, the trailer resumes if the slide is the same, or is removed so the new slide mounts its own.
    private func pagerPhase(_ p: ScrollPhase) {
        let moving = p != .idle
        guard moving != paging else { return }
        paging = moving
        guard let key = trailerKey else { return }
        if moving {
            engine.setPlaying(false)
        } else if !model.hero.isEmpty, model.heroTrailers[model.hero[index].id] == key {
            engine.setPlaying(true)
        } else {
            trailerKey = nil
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
            if let poster = model.heroArt[next.id]?.textlessPosterPath ?? next.posterPath {
                plan = RemoteImage.plan(path: poster, kind: .poster, width: w, height: h, quality: Self.artQuality)
            } else {
                plan = RemoteImage.plan(path: next.backdropPath, kind: .backdrop, width: w, height: h, quality: Self.artQuality)
            }
            if let url = plan.url { ImagePipeline.shared.prefetch([url], pixel: plan.pixel) }
        }
        // The next title's page is a likely tap: warm its Details too.
        DetailsPrefetcher.shared.appeared(model.hero[(index + 1) % n], tmdb: app.tmdb)
    }

    /// QBB2-18: 15% above the screen pixels, because the painted-frame crop (trimFrame) enlarges what is left; at
    /// exactly 1x the cropped art was drawn a few percent larger than it was decoded (slightly soft).
    private static let artQuality = ImageQuality.original(decodeScale: 1.15)

    /// QBB2-17 (TryBox): the hero is a tall card inset from the screen edges, every corner rounded alike.
    static var shape: UnevenRoundedRectangle {
        let r: CGFloat = 22
        return UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r, bottomTrailingRadius: r,
                                      topTrailingRadius: r, style: .continuous)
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

/// QBB2-20: the hero pager's last offset, written on every scroll frame without redrawing the hero.
private final class PagerOffset {
    var x: CGFloat = 0
}


/// QBB2-21: the hero card's foreground trails the card while the pager moves (render-only, no state).
private struct HeroDepthParallax: ViewModifier {
    func body(content: Content) -> some View {
        if Motion.reduceMotion {
            content
        } else {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view.offset(x: CGFloat(phase.value) * CGFloat(-28))
            }
        }
    }
}
