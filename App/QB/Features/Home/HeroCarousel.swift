import SwiftUI
import UIKit
import QBKit

/// Mix (Apple TV look, design/styles/mix/home.png): a full-bleed cinematic hero that runs under the status bar and
/// the Home header, the title art and a meta line aligned to the leading edge, a white تشغيل capsule beside a glass
/// مزيد من المعلومات capsule, and small page dots. Before (QBB2-17): a tall rounded card inset under the header.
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
    /// Redesign: the slide's colour, shared with the wash under the hero (held, not watched, here).
    let wash: HeroWash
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
    /// QBB2-20: the space between two cards while they slide (half on each side of a card). More than the 20 pt page
    /// margin, so the next card is fully off screen at rest.
    /// Mix: full-bleed pages touch (no gap between slides).
    static let cardGap: CGFloat = 0
    /// The mute circle sits 12 pt from the card's top and left edges: 12 minus the 7 pt its 44 pt tap area overhangs.
    static let muteInset: CGFloat = CGFloat(12) - (CGFloat(44) - MuteButton.size) / CGFloat(2)
    /// Mix hero tokens (s_home.py hero()): logo box 230 x 78, 12 pt to the meta line and the progress bar, 16 pt to
    /// the buttons and again to the dots, a 160 pt progress bar.
    static let logoMaxWidth: CGFloat = 230
    static let logoMaxHeight: CGFloat = 78
    static let progressWidth: CGFloat = 160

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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: "\(index)-\(active)-\(onScreen)-\(model.hero.count)-\(width)") { prefetchNeighbours() }
        .task(id: model.hero.isEmpty ? "" : model.hero[index].id) {
            // The slide on screen is the likeliest tap: its Details page is warmed so it opens complete.
            guard !model.hero.isEmpty else { return }
            DetailsPrefetcher.shared.appeared(model.hero[index], tmdb: app.tmdb)
            StreamWarmer.shared.rested(model.hero[index], dwell: 2.5)   // QBB2-25
        }
        // Redesign: the slide's colour (measured once per poster, cached) tints the hero's bottom fade and the wash.
        .task(id: toneKey) {
            guard !model.hero.isEmpty else { return }
            let path = posterPath(model.hero[index])
            if let hit = ArtTone.cached(path) { wash.set(hit); return }
            let tone = await ArtTone.tone(posterPath: path)
            guard !Task.isCancelled else { return }
            wash.set(tone)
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
                HeroScrim(wash: wash)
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
            info(item, w: w, current: current)
                .padding(.horizontal, Theme.pad)
                .padding(.bottom, Theme.Space.s2h)
                // QBB2-21: subtle depth while a card slides - its logo, awards and buttons trail the card by up to
                // 28 pt, so they read as floating a little above the poster. The card (poster, logo, buttons) still
                // pages as one whole card; at rest nothing is offset. Reduce Motion: none.
                .modifier(HeroDepthParallax())
                .visualEffect { content, proxy in
                    // Fades as Home scrolls up (the vertical page, not the sideways pager).
                    let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                    return content.opacity(Double(max(0, min(1, (y - 40) / 180))))
                }
        }
        .frame(width: w, height: h)
        .clipShape(Self.shape)
        .accessibilityHidden(!current)
    }

    /// The poster the slide shows (text-free when there is one): the picture its colour is taken from.
    private func posterPath(_ item: MediaItem) -> String? {
        model.heroArt[item.id]?.textlessPosterPath ?? item.posterPath
    }

    private var toneKey: String {
        guard !model.hero.isEmpty else { return "" }
        return posterPath(model.hero[index]) ?? model.hero[index].id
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

    // MARK: info

    /// Mix (Apple TV look): everything on the leading edge - the awards line (when there is one), the title art, the
    /// meta line (kind · year · genres, with the sound button at its far end while a trailer shows), the red bar for
    /// how far he got when he already started it, then the same two buttons as build 53 as 48 pt capsules: a white
    /// تشغيل (متابعة when started, which plays from where he stopped) and a glass مزيد من المعلومات; small page
    /// dots under them (decorative; the position is read out on hero.segments).
    private func info(_ item: MediaItem, w: CGFloat, current: Bool) -> some View {
        let started = history.history.continueWatching().first { $0.item.id == item.id }
        return VStack(alignment: .leading, spacing: 0) {
            awardsLine(item)
                .id("awards-\(item.id)")
                .transition(.opacity)
                .padding(.bottom, Theme.Space.s1)

            Button {
                present(.title(item, source: "hero|\(item.id)"))
            } label: {
                LogoReveal(key: item.id) { titleArt(item, w: w) }
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("hero.logo")

            metaRow(item, current: current)
                .padding(.top, Theme.Space.s1h)

            if let started {
                // The red progress line under the meta line: track and fill, one width.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.24))
                        Capsule().fill(Theme.accent).frame(width: max(3, g.size.width * started.progress))
                    }
                }
                .frame(width: min(Self.progressWidth, w * 0.46), height: 3)
                .environment(\.layoutDirection, .leftToRight)
                .padding(.top, Theme.Space.s1h)
                .accessibilityElement()
                .accessibilityLabel(L("تقدم المشاهدة"))
                .accessibilityValue("\(Int((started.progress * 100).rounded()))%")
                .accessibilityIdentifier("hero.progress")
                .transition(.opacity)
            }

            HStack(spacing: Theme.Space.s1) {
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
                        Image(systemName: "play.fill").font(.system(size: 16, weight: .bold)).meltsOnPress()
                        Text(started == nil ? L("تشغيل") : L("متابعة")).font(Typo.button())
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.buttonHeight)
                    // Redesign: the primary action wears the accent (white by default).
                    .background(Theme.accent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(SweepPressStyle(color: Theme.onAccent.opacity(0.45)))
                .accessibilityIdentifier("hero.play")
                .accessibilityValue(started == nil ? "play" : "resume")

                // Redesign: Liquid Glass over the picture (solid when glass is off); the press gives the haptic.
                GlassButton(icon: "info.circle", title: L("مزيد من المعلومات"), size: Theme.buttonHeight,
                            style: .overArt, fill: true) {
                    present(.title(item, source: "hero|\(item.id)"))
                }
                .accessibilityIdentifier("hero.info")
            }
            .padding(.top, Theme.Space.s2)

            if model.hero.count > 1 {
                pageDots
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Space.s2)
                pagePosition
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.fade, value: started?.progress)
    }

    /// Mix meta line: the kind in white semibold, then year and genres in the second text level (13 pt), and the
    /// trailer's sound button at the far end while a trailer shows (it used to sit in the card's top corner, which is
    /// now under the status bar). Fixed height, so the button appearing never moves the buttons below.
    private func metaRow(_ item: MediaItem, current: Bool) -> some View {
        let parts = HeroMeta.parts(kind: item.kind == .movie ? L("فيلم") : L("مسلسل"),
                                   year: item.year,
                                   genres: item.genreIDs.compactMap { app.genreNames[$0] })
        return HStack(spacing: Theme.Space.s1) {
            HStack(spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                    if i == 0 {
                        // Redesign (Pear / Apple TV): the kind is a small glass pill, the rest a quiet line.
                        GlassPill(text: part, icon: item.kind == .movie ? "film" : "tv", onArt: true)
                    } else {
                        if i > 1 {
                            Text(verbatim: "·").foregroundStyle(Theme.text3)
                        }
                        Text(part)
                            .foregroundStyle(Theme.text2)
                    }
                }
            }
            .font(Typo.secondary())
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hero.meta")
            Spacer(minLength: 0)
            if current && engine.visible {
                MuteButton(muted: engine.muted) { engine.muted.toggle() }
                    .accessibilityIdentifier("hero.mute")
                    .transition(.opacity)
            }
        }
        .frame(height: 30)
    }

    /// Mix: small page dots - the slide on screen an 18 x 4 white bar, the others 4 pt dots at 40 %. Decorative.
    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(Array(model.hero.indices), id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i == index ? 1 : 0.4))
                    .frame(width: i == index ? 18 : 4, height: 4)
            }
        }
        .animation(Motion.control, value: index)
        .accessibilityHidden(true)
    }

    /// Awards badge (Apple TV look): one small glass capsule - gold laurels around a short bold line. Keeps its
    /// height when there is none, so the logo never jumps.
    private func awardsLine(_ item: MediaItem) -> some View {
        let line = awards.line(item)
        return ZStack(alignment: .leading) {
            if let line {
                HStack(spacing: 6) {
                    Image(systemName: "laurel.leading")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Self.awardGold)
                    Text(line)
                        .font(AppFont.font(12, .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Image(systemName: "laurel.trailing")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Self.awardGold)
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .themedGlass(.badge, in: Capsule())
                .overlay(Capsule().strokeBorder(Self.awardGold.opacity(0.35), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            }
        }
        .frame(height: 28, alignment: .leading)
        .animation(Motion.control, value: line)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hero.awards")
        .task(id: item.id) { await awards.load(item, tmdb: app.tmdb) }
    }

    /// Warm award gold for the laurels only (the line itself stays white).
    private static let awardGold = Color(red: 0.90, green: 0.73, blue: 0.36)

    @ViewBuilder
    private func titleArt(_ item: MediaItem, w: CGFloat) -> some View {
        let art = model.heroArt[item.id]
        if (art != nil || model.heroArtDone), art?.textlessPosterPath == nil, item.posterPath != nil {
            // The title's own poster already carries its title.
            Color.clear.frame(height: Self.logoMaxHeight).accessibilityLabel(item.title)
        } else if let logo = art?.logoPath {
            // Mix: at most 230 x 78, fitted and pinned to the leading edge.
            let lw = min(Self.logoMaxWidth, w * 0.62)
            RemoteImage(path: logo, kind: .logo, width: lw, height: Self.logoMaxHeight, mode: .fit)
                .frame(width: lw, height: Self.logoMaxHeight, alignment: .leading)
                .themeShadow(.logo)
                .accessibilityLabel(item.title)
        } else {
            Text(item.title)
                .font(Typo.heroTitle())
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
                .frame(maxWidth: w * 0.8, minHeight: Self.logoMaxHeight, alignment: .bottomLeading)
        }
    }

    /// The slide position, readable for VoiceOver and tests (the dots above are decorative).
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

    /// QBB2-18: 15% above the screen pixels, because the painted-frame crop (trimFrame) enlarges what is left.
    /// Perf (redesign): TMDB w1280 instead of "original" - a 1280 x 1920 poster is 0.3-0.6 MB where the original is
    /// often several MB, and it still covers a 1290 px wide screen almost exactly.
    private static let artQuality = ImageQuality.large(decodeScale: 1.15)

    /// Mix: full bleed, square edges (the screen's own corners round it). QBB2-17 had a 22 pt inset card.
    static var shape: UnevenRoundedRectangle {
        let r: CGFloat = 0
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
                        .offset(x: on || !Motion.heavyAllowed ? 0 : -g.size.width * 1.25)
                }
            }
            .offset(y: on || !Motion.heavyAllowed ? 0 : 8)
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
        // Reduce Motion or Low Power: a plain fade instead of the wipe.
        withAnimation(Motion.heavyAllowed ? Motion.expoOut(0.35) : Motion.fade) { shown = true }
    }
}

/// QBB2-20: the hero pager's last offset, written on every scroll frame without redrawing the hero.
private final class PagerOffset {
    var x: CGFloat = 0
}


/// QBB2-21: the hero card's foreground trails the card while the pager moves (render-only, no state).
private struct HeroDepthParallax: ViewModifier {
    func body(content: Content) -> some View {
        // Still with Reduce Motion or Low Power.
        if !Motion.heavyAllowed {
            content
        } else {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view.offset(x: CGFloat(phase.value) * CGFloat(-28))
            }
        }
    }
}

/// The hero's shades: a light one at the top (the header and the clock stay readable over any picture), clear through
/// the middle, then one continuous fade into the slide's own deep colour (the wash under the hero continues it into
/// the black page; plain black until the colour is known): 55 % at the top → 0 by 24 %, clear to 46 %, 72 % at 74 %,
/// solid at the bottom edge.
private struct HeroScrim: View {
    @ObservedObject var wash: HeroWash

    var body: some View {
        let base: Color = wash.tone ?? Color.black
        LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0),
                               .init(color: .clear, location: 0.24),
                               .init(color: .clear, location: 0.46),
                               .init(color: base.opacity(0.72), location: 0.74),
                               .init(color: base, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
