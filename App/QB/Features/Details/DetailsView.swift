import SwiftUI
import QBKit

struct DetailsView: View {
    let item: MediaItem
    let source: String?
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var memory: SearchMemory

    var body: some View {
        DetailsContent(item: item, tmdb: app.tmdb)
            .onAppear {
                UsageStore.shared.opened(item, source: source)
                if source?.hasPrefix("search") == true { memory.commitPending() }
            }
    }
}

/// QBB2-17 (TryBox / Netflix look): the trailer plays muted at the top of the page (× closes the page, ⤢ opens the
/// trailer window, the speaker unmutes), then the title, one line of facts (year · rating · seasons · HD · ⓘ), a white
/// تشغيل and a grey تنزيل, the story with المزيد, an action row (تنزيل الموسم / مشاركة / المراجعات / صندوقي), and three
/// tabs with a red line on the chosen one: الحلقات (a season menu and one row per episode) | أعمال مشابهة | الإعلانات
/// والمزيد. ⓘ opens a sheet with IMDb and TMDB ratings, the genres and the cast with photos.
private struct DetailsContent: View {
    @StateObject private var model: DetailsModel
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.present) private var present
    @Environment(\.closeCard) private var closeCard
    @Environment(\.cardIsTop) private var cardIsTop
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var policy = AutoplayPolicy.shared
    @State private var storyExpanded = false
    /// QBB2-21: how far the page is pulled (or bounced) down past its top; only the backdrop's stretch watches it.
    @State private var pull = PullStretch()
    /// Tap → page on screen, measured in the app (read by the UI latency test).
    @State private var openMs: Int?
    @State private var showRest = false
    @State private var trailerShakes = 0
    @State private var downloadShakes = 0
    @State private var seasonShakes = 0
    /// The film or episode whose download file he is picking (the list of files, item 11).
    @State private var pickDownload: (season: Int?, episode: Int?, name: String?)?
    /// QBB2-17: the info sheet (ⓘ).
    @State private var showInfo = false
    /// QBB2-17: the tab under the actions.
    @State private var tab: DetailsTab?
    /// QBB2-17: the trailer at the top of the page.
    @StateObject private var engine = TrailerEngine()
    @State private var trailerKey: String?
    @State private var trailerDone = false
    @State private var headerOnScreen = true
    private var downloads: DownloadManager { .shared }
    @State private var reveals: Bool
    @Namespace private var tabNS
    /// QBB2-19: the tab line travels with a glass lens on iOS 26.
    @StateObject private var tabLens = LensTravel()
    /// Redesign: the hero art's tone (ArtTone), fading from the bottom of the hero into the page.
    @StateObject private var wash = HeroWash()
    /// Redesign: the page scrolled past the hero - the title rides in a glass capsule between the floating buttons.
    @State private var collapsed = false

    init(item: MediaItem, tmdb: TMDBClient) {
        _model = StateObject(wrappedValue: DetailsModel(item: item, tmdb: tmdb))
        _reveals = State(initialValue: DetailsMemory.get(tmdb, item.kind, item.tmdbID) == nil)
    }

    /// Redesign (Pear / Apple TV): a tall full-bleed hero, a little taller than the screen is wide.
    static func heroHeight(_ w: CGFloat) -> CGFloat { (w * 1.05).rounded() }

    /// Card data at once, richer data when it arrives.
    private var item: MediaItem { model.details?.item ?? model.item }
    private var loading: Bool { model.details == nil && model.error == nil }
    private var shownTab: DetailsTab { tab ?? (item.kind == .tv ? .episodes : .similar) }
    /// The trailer may play: this card on top, the app in front, autoplay allowed, nothing else playing over it.
    private var mayPlay: Bool {
        cardIsTop && scenePhase == .active && policy.allowed && app.trailer == nil && app.playback == nil && headerOnScreen
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .top) {
            scroller(w: w)
                floatingBar(w: w)
            }
        }
        // Redesign: a plain black page; the colour comes from the hero's tone (no blur(60) backdrop any more).
        .background { Theme.bg.ignoresSafeArea() }
        .task(id: item.posterPath ?? model.item.posterPath ?? "") {
            let path = item.posterPath ?? model.item.posterPath
            if let hit = ArtTone.cached(path) { wash.set(hit); return }
            wash.set(await ArtTone.tone(posterPath: path))
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            try? await Task.sleep(nanoseconds: 320_000_000)
            showRest = true
        }
        .onAppear {
            guard openMs == nil, let ms = OpenClock.sinceTap() else { return }
            OpenClock.tapAt = 0
            Task { @MainActor in openMs = ms }
        }
        .task { await model.load() }
        // QBB2-25: a page he stays on warms its links for Play (left before 1 s: nothing is asked).
        .task { StreamWarmer.shared.rested(item, dwell: 1.0) }
        .onDisappear { StreamWarmer.shared.left(item) }
        .task(id: model.uhdTargetID) { await model.checkUHD() }
        // The trailer at the top: once the page has shown for a moment, muted, once per page.
        .task(id: "\(model.details?.trailer?.key ?? "")-\(mayPlay)") { await mountTrailer() }
        .onChange(of: mayPlay) { _, ok in
            guard trailerKey != nil else { return }
            engine.setPlaying(ok)
        }
        .onChange(of: engine.phase) { _, p in
            if p == .ended || p == .failed {
                trailerKey = nil
                trailerDone = true
            }
        }
        .sheet(isPresented: Binding(get: { pickDownload != nil }, set: { if !$0 { pickDownload = nil } })) {
            if let t = pickDownload {
                DownloadPicker(item: item, season: t.season, episode: t.episode, episodeName: t.name, details: model.details) { pickDownload = nil }
                    .environmentObject(app)
                    .presentationDetents([.large])
                    .glassSheetBackground(Theme.layer1)
                    .environment(\.layoutDirection, app.language.direction)
            }
        }
        .sheet(isPresented: $showInfo) {
            DetailsInfoSheet(item: item, details: model.details) { c in
                showInfo = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    present(.person(id: c.id, name: c.name, profilePath: c.profilePath))
                }
            }
            // QBB2-26 (compact): the ⓘ details open as a half-height sheet first (drag up for all of it).
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .glassSheetBackground(Theme.layer1)
            .environment(\.layoutDirection, app.language.direction)
            .environment(\.locale, app.language.locale)
        }
        .screenID("details")
    }


    // Split out of body so the type checker can handle it (build: expression too complex).
    private func pageStack(w: CGFloat) -> some View {
                VStack(alignment: .leading, spacing: 0) {
                    header(w: w)
                    // QBB2-26 (compact stack): compact 16:9 hero, then title / facts / one-row action bar tight
                    // together, a 2-line story, and every section after that 24 pt apart.
                    VStack(alignment: .leading, spacing: Theme.sectionGap) {
                        VStack(alignment: .leading, spacing: 10) {
                            titleRow
                            actions
                                .padding(.top, Theme.Space.s1)
                            if !loading {
                                story
                                    .transition(.opacity)
                            }
                        }
                        if loading {
                            DetailsSkeleton()
                                .transition(.opacity)
                        } else {
                            Group {
                                if let error = model.error, model.details == nil {
                                    ErrorRetry(message: error) { Task { await model.load() } }
                                }
                                actionRow
                                if showRest {
                                    // QBB2-19 (TryBox): score badges, then طاقم التمثيل over round photos.
                                    DetailsRatingsRow(item: item)
                                    if let cast = model.details?.cast, !cast.isEmpty {
                                        VStack(alignment: .leading, spacing: Theme.headerGap) {
                                            Text(L("طاقم التمثيل")).typeStyle(.headline).foregroundStyle(Theme.text)
                                                .padding(.horizontal, Theme.pad)
                                            castSection
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 14) {
                                        tabsBar
                                        tabContent(w: w)
                                    }
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(.top, 12)
                    .frame(width: w, alignment: .leading)
                    // Redesign: the hero's tone carries on under the title and fades into the black page (a plain
                    // gradient, no blur); it starts where the hero ends (the 12 pt gap above included).
                    .background(alignment: .top) {
                        HeroWashView(wash: wash, height: 560)
                            .offset(y: -12)
                    }
                    // Mix (Infuse look): the poster and title rise over the bottom of the backdrop, so this stack
                    // draws above the header (whose buttons sit at its top, clear of them).
                    .zIndex(2)
                    .animation(Motion.reveal, value: loading)
                    PageEndSpacer()
                }
    }

    private func scroller(w: CGFloat) -> some View {
            ScrollView(.vertical) {
                pageStack(w: w)
                .environment(\.contentReveals, reveals)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < Self.heroHeight(w) * 0.8
            } action: { _, on in
                if on != headerOnScreen { headerOnScreen = on }
            }
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top > Self.heroHeight(w) - 110
            } action: { _, on in
                if on != collapsed { withAnimation(Motion.fade) { collapsed = on } }
            }
            // QBB2-21: the backdrop stretches when the page goes past its top (a fling that bounces at the top; a
            // slow pull at the top is the card's own swipe-down-to-close, which holds the page at its top).
            .onScrollGeometryChange(for: CGFloat.self) { g in
                g.contentOffset.y + g.contentInsets.top
            } action: { _, y in
                pull.update(offsetY: y)
            }
    }

    // MARK: header (backdrop, then the muted trailer over it)

    private func header(w: CGFloat) -> some View {
        let h = Self.heroHeight(w)
        // Read here (main actor), not inside the visual effect's closure.
        let parallax: CGFloat = Motion.heavyAllowed ? 0.35 : 0
        return ZStack {
            // QBB2-21: the picture (backdrop, trailer, shade) is clipped to its box and stretches as one piece when the
            // page is pulled past its top. Redesign: tall and full-bleed, the art drifting a little slower than the
            // page while it scrolls up (parallax; still on Reduce Motion / Low Power).
            PullStretchView(pull, shape: AnyShape(Rectangle())) {
                ZStack {
                    Theme.placeholder
                    ZStack {
                        RemoteImage(path: item.backdropPath ?? model.item.backdropPath, kind: .backdrop, width: w, height: h,
                                    quality: .large(decodeScale: 1))
                            .frame(width: w, height: h)
                            .accessibilityHidden(true)
                        if loading { Color.clear.shimmer() }
                        if let key = trailerKey {
                            // TrailerLayer covers its box at 16:9 (aspect-fill), so the tall hero crops its sides.
                            TrailerLayer(key: key, engine: engine)
                                .frame(width: w, height: h)
                                .id(key)
                        }
                    }
                    .visualEffect { content, proxy in
                        let y = proxy.frame(in: .scrollView).minY
                        return content.offset(y: max(0, -y) * parallax)
                    }
                    DetailsHeroFade(wash: wash)
                        .allowsHitTesting(false)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .frame(width: w, height: h)
        // QBB2-21: not clipped here any more (the picture clips itself), so its stretch can grow up into the pull.
        .zIndex(1)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 2).opacity(trailerKey != nil && engine.visible ? 1 : 0) }
        .animation(Motion.fade, value: engine.visible)
    }

    /// Redesign: the page's buttons float over everything in glass (they no longer scroll away with the hero):
    /// ⤢ trailer and the sound on the leading side (right in Arabic), × on the trailing side, and once the hero
    /// has scrolled away the title in a glass capsule between them. Same ids and actions.
    private func floatingBar(w: CGFloat) -> some View {
        HStack(spacing: 4) {
            expandTrailerButton
            if engine.visible && trailerKey != nil {
                MuteButton(muted: engine.muted) { engine.muted.toggle() }
                    .accessibilityIdentifier("details.mute")
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            CircleButton(icon: "xmark", size: 36) { closeCard() }
                .accessibilityLabel(L("إغلاق"))
                .accessibilityIdentifier("details.close")
        }
        .overlay {
            if collapsed {
                Text(item.title)
                    .typeStyle(.callout)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .themedGlass(.chrome, in: Capsule())
                    .frame(maxWidth: max(80, w - 2 * 104))
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 14)
        .ignoresSafeArea(edges: .top)
        .animation(Motion.fade, value: engine.visible)
    }

    /// ⤢ opens the trailer window over this page (the trailer the page plays, or the best one). Without a trailer it
    /// stays honest: dim, and a gentle shake if tapped. Same id and values as the old شاهد الإعلان button.
    private var expandTrailerButton: some View {
        let key = model.details?.trailer?.key
        let none = model.details != nil && key == nil
        return Button {
            if let key {
                Haptics.press()
                engine.setPlaying(false)
                app.trailer = TrailerRequest(key: trailerKey ?? key, title: item.title, fallbacks: model.details?.trailerKeys ?? [])
                // Bug fix (stage 2): the page lets go of its own muted copy of the trailer before the window plays
                // it (two players of one video at once made the window fail and close at once); not mounted again.
                trailerKey = nil
                trailerDone = true
            } else if none {
                Haptics.error()
                trailerShakes += 1
            }
        } label: {
            // Redesign: a clear "trailer" glyph in the same 36 pt glass circle as × (the arrows read as "resize").
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(key == nil ? Theme.text3 : Color.white)
                .frame(width: 36, height: 36)
                .themedGlass(.overArt, in: Circle(), interactive: key != nil)
                .opacity(key == nil ? 0.6 : 1)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .shake(trailerShakes)
        .accessibilityLabel(none ? L("لا يوجد إعلان") : L("شاهد الإعلان"))
        .accessibilityValue(key == nil ? (none ? "none" : "loading") : "ready")
        .accessibilityIdentifier("details.trailer")
    }

    private func mountTrailer() async {
        guard mayPlay, trailerKey == nil, !trailerDone, let key = model.details?.trailer?.key else { return }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        guard !Task.isCancelled, mayPlay, trailerKey == nil else { return }
        engine.muted = true
        engine.start()
        trailerKey = key
    }

    // MARK: poster + title + facts (Mix, Infuse look)

    /// Mix: how far the poster and title rise over the bottom of the backdrop, and the poster's size.
    static let posterOverlap: CGFloat = 68
    static let posterSize = CGSize(width: 104, height: 156)

    /// Redesign (Pear / Apple TV): the title's logo art (or its name when it has none) rising over the bottom of
    /// the hero on the leading side, the facts line and the badges with ⓘ under it.
    private var titleRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            titleBlock
            metaLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.pad)
        .padding(.top, -Self.posterOverlap)
    }

    static let logoSize = CGSize(width: 260, height: 92)

    private var titleBlock: some View {
        Group {
            if let logo = model.details?.logoPath {
                RemoteImage(path: logo, kind: .logo, width: Self.logoSize.width, height: Self.logoSize.height, mode: .fit)
                    .frame(width: Self.logoSize.width, height: Self.logoSize.height, alignment: .bottomLeading)
                    .shadow(color: .black.opacity(0.55), radius: 8, x: 0, y: 2)
                    .transition(.opacity)
            } else {
                Text(item.title)
                    .typeStyle(.title)
                    .foregroundStyle(Theme.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
                    .frame(minHeight: Self.posterOverlap, alignment: .bottomLeading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.fade, value: model.details?.logoPath)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("details.title")
        .accessibilityValue(openMs.map { "open \($0) ms" } ?? "")
    }

    /// Mix: the facts on one line (year · ★ · runtime or seasons), then the badges and ⓘ on the next.
    private var metaLine: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metaParts.joined(separator: " · "))
                .typeStyle(.footnote)
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            badgesRow
        }
        .animation(Motion.fade, value: model.has4K)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("details.info")
    }

    private var badgesRow: some View {
        HStack(spacing: 8) {
            // Redesign: the Apple TV quality badges (4K only when a 4K source was really found; HD otherwise).
            if model.has4K {
                QualityBadges(uhd: true)
                    .accessibilityLabel(L("متوفر بدقة 4K"))
                    .accessibilityIdentifier("details.uhd")
                    .transition(.opacity)
            } else {
                QualityBadge(label: "HD")
            }
            if let c = model.details?.certification { QualityBadge(label: c) }
            Spacer(minLength: 0)
            Button {
                Haptics.press()
                showInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityLabel(L("معلومات"))
            .accessibilityIdentifier("details.infoButton")
        }
    }

    private var metaParts: [String] {
        var out: [String] = []
        if let y = item.year { out.append(y) }
        if let r = item.ratingText { out.append("★ \(r)") }
        if item.kind == .movie {
            if let r = Format.runtime(model.details?.runtime) { out.append(r) }
        } else if let s = Format.seasons(model.details?.seasonCount) {
            out.append(s)
        }
        return out
    }

    // MARK: Play / تنزيل

    private var actions: some View {
        Group {
            if let release = upcomingRelease {
                // QBB2-26: صندوقي moved into the action bar, so it stays beside the cinema date for an unreleased film.
                HStack(spacing: 8) {
                    CinemaSoonLabel(date: release.date, daysLeft: release.days)
                        .accessibilityIdentifier("details.cinemaSoon")
                    BoxButton(saved: library.contains(item), look: .icon, height: Theme.buttonHeight) {
                        library.toggle(item)
                    }
                    .accessibilityIdentifier("details.box")
                }
            } else {
                DetailsPlayRow(model: model, downloadShakes: downloadShakes,
                               onPlay: { t in play(season: t.season, episode: t.episode, name: t.name) },
                               onDownload: { t in download(t) })
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    // MARK: action row: تنزيل الموسم / مشاركة / المراجعات / صندوقي

    private var actionRow: some View {
        HStack(alignment: .top, spacing: 0) {
            if item.kind == .tv {
                SeasonDownloadTile(item: item, season: model.season ?? firstSeason, episodes: model.episodes[model.season ?? firstSeason],
                                   shakes: seasonShakes) { downloadSeason() }
                    .frame(maxWidth: .infinity)
            }
            if let url = URL(string: "https://www.themoviedb.org/\(item.kind.rawValue)/\(item.tmdbID)") {
                ShareLink(item: url, subject: Text(item.title)) {
                    ActionTileLabel(icon: "paperplane", title: L("مشاركة"))
                }
                .buttonStyle(LiftPressStyle())
                .accessibilityLabel(L("مشاركة"))
                .accessibilityIdentifier("details.share")
                .frame(maxWidth: .infinity)
            }
            Button {
                Haptics.press()
                if let url = URL(string: "https://www.themoviedb.org/\(item.kind.rawValue)/\(item.tmdbID)/reviews") { openURL(url) }
            } label: {
                ActionTileLabel(icon: "hand.thumbsup", title: L("المراجعات"))
            }
            .buttonStyle(FlatPressStyle(haptic: false))
            .accessibilityIdentifier("details.reviews")
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // QBB2-26 (OLED): a plain row between two hairlines - glass is only for floating controls now. صندوقي moved
        // up into the one-row action bar beside تشغيل (same id).
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
    }

    private var firstSeason: Int {
        let seasons = model.details?.seasons ?? []
        return seasons.first(where: { $0.number > 0 })?.number ?? seasons.first?.number ?? 1
    }

    /// تنزيل الموسم: every aired episode of the season shown that is not on the phone yet starts downloading (each
    /// finds its own link through his add-ons, like a quick download). No add-ons: the sources page opens.
    private func downloadSeason() {
        let n = model.season ?? firstSeason
        guard !app.addons.enabled.isEmpty else {
            app.showSources = true
            return
        }
        guard let eps = model.episodes[n] else {
            Haptics.error()
            seasonShakes += 1
            Task { await model.loadSeason(n) }
            return
        }
        let aired = eps.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? false }
        guard !aired.isEmpty else { Haptics.error(); seasonShakes += 1; return }
        Haptics.confirm()
        for ep in aired {
            downloads.start(item: item, season: n, episode: ep.number, episodeName: ep.name,
                            addons: app.addons.enabled, tmdb: app.tmdb) { }
        }
    }

    // MARK: play (a film, or the episode he is on)

    /// A film whose cinema date (Saudi theatrical, else US, else the main date, as on the website) is after today.
    private var upcomingRelease: (date: String, days: Int)? {
        guard item.kind == .movie else { return nil }
        let raw = model.details?.cinemaDate ?? model.details?.item.date ?? item.date
        guard let day = Format.date(raw) else { return nil }
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        let days = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: day)).day ?? 0
        guard days > 0, let text = Format.longDate(raw) else { return nil }
        return (text, days)
    }

    private func play(season: Int?, episode: Int?, name: String?) {
        engine.setPlaying(false)
        app.playback = downloads.playbackRequest(item: item, details: model.details, season: season, episode: episode, episodeName: name)
    }

    private func downloadKey(_ t: (season: Int?, episode: Int?, name: String?)) -> PlaybackKey {
        PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: t.season, episode: t.episode)
    }

    /// Tap: none → pick the file (item 11); downloading → pause; paused or cut off → go on from the same point;
    /// done → التنزيلات. Hold: cancel (item 10).
    private func download(_ t: (season: Int?, episode: Int?, name: String?)) {
        let key = downloadKey(t)
        if let r = downloads.record(for: key) {
            switch r.state {
            case .done:
                app.tab = .downloads
                CardStack.shared.removeAll()
            case .downloading, .finding:
                downloads.pause(r.id)
            case .paused, .stopped:
                // QBB2-46: his tap: continue, a fresh link when it expired, or from 0 when the host cannot continue.
                if r.source != nil {
                    downloads.retry(r, addons: app.addons.enabled, tmdb: app.tmdb) { Haptics.error() }
                } else {
                    pickDownload = t
                }
            }
            return
        }
        guard !app.addons.enabled.isEmpty else {
            app.showSources = true
            return
        }
        pickDownload = t
    }

    // MARK: story

    private var story: some View {
        let text = Format.digits(model.details?.overview ?? item.overview)
        let tagline = model.details?.tagline ?? ""
        let cast = model.details?.cast ?? []
        let people = model.details?.directors ?? []
        // QBB2-26 (compact): the story shows 2 lines; a tap on it (or المزيد) opens the rest - the tagline and the
        // بطولة / إخراج lines come with it.
        let more = text.count > 90 || !tagline.isEmpty || !cast.isEmpty || !people.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            if storyExpanded, !tagline.isEmpty {
                Text(tagline).readingFont(14, weight: .semibold, relativeTo: .subheadline).foregroundStyle(Theme.text).italic()
                    .transition(.opacity)
            }
            if text.isEmpty {
                Text(L("ما فيه قصة مكتوبة لهذا العمل بعد")).readingFont(15).foregroundStyle(Theme.text3)
            } else {
                TranslatableParagraph(text: text, lineSpacing: 5, color: Theme.text2, lineLimit: storyExpanded ? nil : 2, hasAccessory: more) {
                    if more {
                        Button {
                            withAnimation(Motion.open) { storyExpanded.toggle() }
                        } label: {
                            Text(storyExpanded ? L("أقل") : L("المزيد"))
                                .typeStyle(.footnote)
                                .fontWeight(.bold)
                                .foregroundStyle(Theme.accent)
                                .frame(height: 28)
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("details.more")
                    }
                }
                .id(text)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard more else { return }
                    withAnimation(Motion.open) { storyExpanded.toggle() }
                }
            }
            if storyExpanded {
                if !cast.isEmpty {
                    peopleLine(L("بطولة:"), cast.prefix(4).map(\.name))
                }
                if !people.isEmpty {
                    peopleLine(item.kind == .movie ? L("إخراج:") : L("صناعة:"), people)
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .riseIn(1)
    }

    private func peopleLine(_ label: String, _ names: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label).foregroundStyle(Theme.text3)
            Text(names.joined(separator: "، ")).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .readingFont(12, weight: .medium, relativeTo: .footnote)
    }

    // MARK: cast (small round photos; tap opens the person)

    @ViewBuilder
    private var castSection: some View {
        if let cast = model.details?.cast, !cast.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(cast.enumerated()), id: \.element.id) { i, c in
                        Button {
                            present(.person(id: c.id, name: c.name, profilePath: c.profilePath))
                        } label: {
                            VStack(spacing: 4) {
                                RemoteImage(path: c.profilePath, kind: .profile, width: 72, height: 72)
                                    .frame(width: 72, height: 72)
                                    .background(Theme.cardHigh)
                                    .overlay {
                                        if c.profilePath == nil {
                                            Image(systemName: "person.fill").font(.system(size: 20)).foregroundStyle(Theme.text3)
                                        }
                                    }
                                    .clipShape(Circle())
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: Theme.hair))
                                Text(c.name).typeStyle(.caption).foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                    .padding(.top, 4)
                                if !c.role.isEmpty {
                                    Text(c.role).font(AppFont.font(11, .medium)).foregroundStyle(Theme.text3)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 84, alignment: .top)
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("cast.\(i)")
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }

    // MARK: tabs (الحلقات | أعمال مشابهة | الإعلانات والمزيد) with a red line on the chosen one

    private var tabs: [DetailsTab] { item.kind == .tv ? DetailsTab.allCases : [.similar, .more] }

    private var tabsBar: some View {
        HStack(spacing: 22) {
            ForEach(tabs) { t in
                let on = shownTab == t
                Button {
                    guard !on else { return }
                    Haptics.tick()
                    tabLens.kick()
                    withAnimation(tabLens.moving ? GlassMotion.lens : Motion.control) { tab = t }
                } label: {
                    // Mix: the label, then the 3 pt red line under it on the chosen tab, on one hairline.
                    VStack(spacing: 10) {
                        Text(t.title)
                            .font(AppFont.font(17, on ? .bold : .semibold))
                            .foregroundStyle(on ? Theme.text : Theme.text3)
                            .lineLimit(1)
                            .fixedSize()
                            .lensMagnified(on && tabLens.moving)
                            // QBB2-19 (Liquid Glass UI Tabs): a clear glass lens rides over the label while the red
                            // line travels (iOS 26; nothing at rest, nothing before).
                            .overlay {
                                if on {
                                    GlassLens(shape: Capsule(), on: tabLens.moving)
                                        .padding(.horizontal, -10)
                                        .padding(.vertical, -5)
                                        .matchedGeometryEffect(id: "tablens", in: tabNS)
                                }
                            }
                        ZStack {
                            if on {
                                Capsule().fill(Theme.accent).frame(height: 3)
                                    .matchedGeometryEffect(id: "tabline", in: tabNS)
                            } else {
                                Color.clear.frame(height: 3)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("details.tab.\(t.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pad)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: Theme.hair) }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func tabContent(w: CGFloat) -> some View {
        switch shownTab {
        case .episodes: seasonsSection
        case .similar: similarSection(w: w)
        case .more: moreSection
        }
    }

    // MARK: الحلقات: a season menu, then one row per episode

    @ViewBuilder
    private var seasonsSection: some View {
        if let seasons = model.details?.seasons, !seasons.isEmpty {
            let n = model.season ?? firstSeason
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                // Redesign (Pear): the seasons as a row of pills, the chosen one in the accent colour (was a menu).
                // Each pill keeps its season.N id.
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(seasons) { s in
                                seasonPill(s.number, on: s.number == n)
                                    .id(s.number)
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { reader.scrollTo(n, anchor: .center) }
                }
                Spacer(minLength: 0)
                // QBB2-27 (item 69): mark the season as watched; the button itself becomes the undo.
                SeasonWatchedButton(item: item, season: n, episodes: model.episodes[n] ?? [])
                    .padding(.trailing, Theme.pad)
                }
                episodesList(n)
            }
        }
    }

    private func seasonPill(_ number: Int, on: Bool) -> some View {
        Button {
            guard model.season != number else { return }
            Haptics.tick()
            withAnimation(Motion.control) { model.season = number }
            Task { await model.loadSeason(number) }
        } label: {
            Text(seasonName(number))
                .typeStyle(.pill)
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: Theme.pillHeight)
                .background {
                    if on {
                        Capsule().fill(Theme.accent)
                    } else {
                        Capsule().fill(Theme.control)
                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("season.\(number)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func seasonName(_ n: Int) -> String { n == 0 ? L("حلقات خاصة") : L("الموسم %@", "\(n)") }

    @ViewBuilder
    private func episodesList(_ n: Int) -> some View {
        ZStack(alignment: .topLeading) {
            if let eps = model.episodes[n] {
                let aired = eps.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? false }.count
                VStack(alignment: .leading, spacing: 18) {
                    if !eps.isEmpty, aired < eps.count {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("عُرضت %@ من %@ حلقات", "\(aired)", "\(eps.count)"))
                                .font(Typo.caption()).foregroundStyle(Theme.text2)
                            DrawBar(fraction: Double(aired) / Double(max(1, eps.count)), color: Theme.accent)
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    let backdrops = EpisodeThumb.backdrops(item: item, details: model.details)
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(eps) { ep in
                            EpisodeRow(episode: ep, item: item, backdrops: backdrops,
                                       downloadKey: PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: n, episode: ep.number),
                                       onPlay: {
                                           Haptics.press()
                                           play(season: n, episode: ep.number, name: ep.name)
                                       },
                                       onDownload: { download((season: n, episode: ep.number, name: ep.name)) })
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .id("season-\(n)")
                .transition(.opacity)
            } else if let err = model.episodesError[n] {
                ErrorRetry(message: err) { Task { await model.loadSeason(n) } }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 12) {
                            SkeletonBox(width: 128, height: 72, radius: 8)
                            VStack(alignment: .leading, spacing: 8) {
                                SkeletonBox(width: 140, height: 12, radius: 4)
                                SkeletonBox(width: 60, height: 10, radius: 4)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
        .animation(Motion.reveal, value: n)
        .animation(Motion.reveal, value: model.episodes[n] != nil)
    }

    // MARK: أعمال مشابهة

    @ViewBuilder
    private func similarSection(w: CGFloat) -> some View {
        SimilarTabExtras(item: item)   // QBB2-27: the film series (item 93) and بنفس الأجواء (item 58)
        let list = Array((model.details?.similar ?? []).filter { $0.id != item.id }.prefix(18).enumerated())
        if list.isEmpty {
            Text(L("ما فيه أعمال مشابهة"))
                .readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text3)
                .padding(.horizontal, Theme.pad)
        } else {
            let col = floor((w - Theme.pad * 2 - 16) / 3)
            Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 12) {
                ForEach(0..<((list.count + 2) / 3), id: \.self) { r in
                    GridRow {
                        ForEach(list[(r * 3)..<min(list.count, r * 3 + 3)], id: \.element.id) { pair in
                            CardLink(item: pair.element, source: "similar|\(pair.element.id)", identifier: "similar.\(pair.offset)") {
                                PosterCard(item: pair.element, width: col)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.pad)
        }
    }

    // MARK: الإعلانات والمزيد: the trailers, then the photos and logos

    @ViewBuilder
    private var moreSection: some View {
        let keys = model.details?.trailerKeys ?? (model.details?.trailer.map { [$0.key] } ?? [])
        let gallery = model.details?.gallery ?? []
        let logos = model.details?.logos ?? []
        VStack(alignment: .leading, spacing: 16) {
            if !ProfileManager.shared.isKids {
                MomentBookmarksList(item: item, details: model.details, episodes: model.episodes)   // QBB2-27 (item 99)
            }
            ForEach(Array(keys.prefix(6).enumerated()), id: \.offset) { i, key in
                Button {
                    Haptics.press()
                    engine.setPlaying(false)
                    app.trailer = TrailerRequest(key: key, title: item.title, fallbacks: keys.filter { $0 != key })
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RemoteImage(path: gallery.isEmpty ? item.backdropPath : gallery[i % gallery.count].path,
                                        kind: .backdrop, width: 128, height: 72, quality: .row)
                                .frame(width: 128, height: 72)
                                .background(Theme.placeholder)
                            PlayCircle(size: 30)
                        }
                        .imageFrame(width: 128, height: 72, radius: Theme.Radius.s)
                        Text(i == 0 ? L("الإعلان") : L("إعلان %@", "\(i + 1)"))
                            .typeStyle(.callout)
                            .foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle(haptic: false))
                .accessibilityIdentifier("details.trailerRow.\(i)")
            }
            if !gallery.isEmpty || !logos.isEmpty {
                // QBB2-51: no "لقطات" heading (his request): the pictures follow the trailers with the normal gap.
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(Array(gallery.enumerated()), id: \.element.id) { i, img in
                            Button {
                                Haptics.press()
                                app.gallery = GalleryRequest(images: gallery, start: i, kind: .backdrop, title: item.title)
                            } label: {
                                RemoteImage(path: img.path, kind: .backdrop, width: 224, height: 126, quality: .row)
                                    .imageFrame(width: 224, height: 126, radius: Theme.Radius.m)
                            }
                            .buttonStyle(CardPressStyle(haptic: false))
                            .accessibilityIdentifier("gallery.\(i)")
                        }
                        ForEach(Array(logos.enumerated()), id: \.element.id) { i, img in
                            Button {
                                Haptics.press()
                                app.gallery = GalleryRequest(images: logos, start: i, kind: .logo, title: item.title)
                            } label: {
                                RemoteImage(path: img.path, kind: .logo, width: 176, height: 98, mode: .fit, aspect: CGFloat(img.aspect))
                                    .frame(width: 176, height: 98)
                                    .padding(14)
                                    .frame(width: 224, height: 126)
                                    .background(Theme.layer2)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                            }
                            .buttonStyle(CardPressStyle(haptic: false))
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .frame(height: 126)
                .padding(.horizontal, -Theme.pad)
            }
            if keys.isEmpty && gallery.isEmpty && logos.isEmpty {
                Text(L("ما فيه إعلانات أو لقطات")).readingFont(13, weight: .medium, relativeTo: .subheadline).foregroundStyle(Theme.text3)
            }
        }
        .padding(.horizontal, Theme.pad)
    }
}

/// QBB2-17: the tabs under a title's actions.
private enum DetailsTab: String, CaseIterable, Identifiable {
    case episodes, similar, more
    var id: String { rawValue }
    var title: String {
        switch self {
        case .episodes: L("الحلقات")
        case .similar: L("أعمال مشابهة")
        case .more: L("الإعلانات والمزيد")
        }
    }
}

/// An icon over a small label (the action row under Play).
private struct ActionTileLabel: View {
    let icon: String
    let title: String
    var on = false
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .regular))
                .contentTransition(.symbolEffect(.replace))
                .frame(height: 24)
            Text(title)
                .font(AppFont.font(11, .medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(on ? Theme.text : Theme.text2)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// A white-rimmed dark play circle laid over a picture.
struct PlayCircle: View {
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            // QBB2-19 (Liquid Glass UI Card/Button over a picture): glass on iOS 26, the dark circle before; the
            // white rim stays.
            .glassSurface(Circle(), style: .player) { Circle().fill(Color.black.opacity(0.5)) }
            .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.2))
    }
}

/// تنزيل الموسم N: shows how many of the season's episodes are on the phone (or on their way).
private struct SeasonDownloadTile: View {
    let item: MediaItem
    let season: Int
    let episodes: [Episode]?
    let shakes: Int
    let action: () -> Void
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        let eps = episodes ?? []
        let saved = eps.filter { ep in
            downloads.record(for: PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: ep.number)) != nil
        }.count
        let all = !eps.isEmpty && saved == eps.count
        Button(action: action) {
            ActionTileLabel(icon: all ? "checkmark" : "arrow.down.to.line",
                            title: saved > 0 && !all ? L("تنزيل الموسم %@ (%@/%@)", "\(season)", "\(saved)", "\(eps.count)") : L("تنزيل الموسم %@", "\(season)"),
                            on: all)
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .shake(shakes)
        .accessibilityIdentifier("details.downloadSeason")
        .accessibilityValue(all ? "done" : "\(saved)")
    }
}

/// One episode (TryBox / Netflix): a still with a play circle, "N. name" and the length beside it, the download
/// icon at the far side, then a short story (3 lines, with a translate button when it is in another language).
private struct EpisodeRow: View {
    let episode: Episode
    let item: MediaItem
    /// QBB2-58: the title's backdrops, for an episode with no picture of its own.
    let backdrops: [String]
    let downloadKey: PlaybackKey
    let onPlay: () -> Void
    let onDownload: () -> Void
    @StateObject private var text: TextTranslation
    /// Redesign (Pear): the card is tinted with its still's tone (ArtTone; measured once per still, cached).
    @State private var tone: Color?

    init(episode: Episode, item: MediaItem, backdrops: [String], downloadKey: PlaybackKey,
         onPlay: @escaping () -> Void, onDownload: @escaping () -> Void) {
        self.episode = episode
        self.item = item
        self.backdrops = backdrops
        self.downloadKey = downloadKey
        self.onPlay = onPlay
        self.onDownload = onDownload
        _text = StateObject(wrappedValue: TextTranslation(Format.digits(episode.overview)))
    }

    /// QBB2-59: "N. name" for a real name; just "الحلقة N" when the name is empty or only says the same
    /// ("الحلقة 1", "حلقة ١", "Episode 1", "Ep 01", "1") - never "1. الحلقة 1".
    static func title(_ ep: Episode) -> String {
        let generic = L("الحلقة %@", "\(ep.number)")
        let name = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = Format.digits(name).lowercased()
        for prefix in ["الحلقة", "حلقة", "episode", "ep.", "ep", "e"] where rest.hasPrefix(prefix) {
            rest = String(rest.dropFirst(prefix.count))
            break
        }
        rest = rest.trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("رقم") { rest = String(rest.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
        if name.isEmpty || Int(rest) == ep.number { return generic }
        return "\(ep.number). " + name
    }

    var body: some View {
        let air = Format.date(episode.airDate)
        let upcoming = air.map { $0 > Date() } ?? false
        let isNew = air.map { !upcoming && Date().timeIntervalSince($0) < 10 * 86_400 } ?? false
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onPlay) {
                    HStack(spacing: 12) {
                        ZStack {
                            // QBB2-58: TMDB still, else the add-on's thumbnail, else a backdrop - never an empty box.
                            EpisodeThumb(item: item, season: episode.season, episode: episode.number,
                                         stillPath: episode.stillPath, backdrops: backdrops, width: 136, height: 76)
                            PlayCircle(size: 32)
                        }
                        .frame(width: 136, height: 76)
                        // Mix: content radius s (10) with the hairline edge.
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                        .opacity(upcoming ? 0.6 : 1)
                        .overlay(alignment: .topLeading) { EpisodeWatchedMark(key: downloadKey) }   // QBB2-27 (item 69)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: Self.title(episode))
                                .font(Typo.rowTitle())
                                .foregroundStyle(Theme.text)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                if let r = Format.runtime(episode.runtime) {
                                    Text(r).font(Typo.secondary()).foregroundStyle(Theme.text3)
                                }
                                if isNew {
                                    Text(L("جديد")).font(AppFont.font(10, .heavy)).foregroundStyle(Theme.onAccent)
                                        .padding(.horizontal, 6).frame(height: 18)
                                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                                if upcoming, let d = Format.day(episode.airDate) {
                                    Text(L("يُعرض %@", d)).font(AppFont.font(11, .bold)).foregroundStyle(Theme.text2)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle(haptic: false))
                .accessibilityIdentifier("episode.\(episode.number)")
                EpisodeDownloadIcon(key: downloadKey, action: onDownload)
                    .accessibilityIdentifier("episode.download.S\(downloadKey.season ?? 0)E\(episode.number)")
            }
            if !episode.overview.isEmpty {
                TranslatedText(model: text, font: AppFont.font(13, .regular), lineSpacing: 3, color: Theme.text2, lineLimit: 3)
                TranslateButton(model: text, compact: true)
            }
        }
        .padding(10)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
            shape.fill(LinearGradient(colors: [(tone ?? Theme.raised).opacity(0.75), (tone ?? Theme.raised).opacity(0.32)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: Theme.hair))
        }
        .animation(Motion.fade, value: tone)
        .task(id: episode.stillPath ?? "") {
            if let hit = ArtTone.cached(episode.stillPath) { tone = hit; return }
            tone = await ArtTone.tone(posterPath: episode.stillPath)
        }
    }
}

/// Loading: a dark neutral panel with skeleton shapes and a short soft sheen.
private struct DetailsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Every row fits the width it is given (fixed sizes here used to make the page wider than the screen).
            HStack(spacing: 12) {
                SkeletonBox(width: 46, height: 46, radius: 23)
                ForEach(0..<4, id: \.self) { _ in SkeletonBox(height: 28, radius: 8).frame(maxWidth: 64) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in SkeletonBox(height: 28, radius: 14).frame(maxWidth: 72) }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBox(height: 12, radius: 4)
                SkeletonBox(height: 12, radius: 4)
                SkeletonBox(height: 12, radius: 4).frame(maxWidth: 200, alignment: .leading)
            }
            HStack(spacing: 12) {
                // 4 × 64 + gaps = 292pt: fits the narrowest phone (311pt inside the panel).
                ForEach(0..<4, id: \.self) { _ in SkeletonBox(width: 64, height: 64, radius: 32) }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .oledSurface(24)
        .padding(.horizontal, Theme.pad)
        .accessibilityIdentifier("details.loading")
    }
}

/// ينزل بالسينما: dark glass in the Play button's place and size, a calendar icon, the date in Arabic with Western
/// digits, and how many days are left in small grey. Black and white only.
struct CinemaSoonLabel: View {
    let date: String
    let daysLeft: Int

    static func countdown(_ n: Int) -> String {
        switch n {
        case 1: L("باقي يوم")
        case 2: L("باقي يومين")
        case 3...10: L("باقي %@ أيام", "\(n)")
        default: L("باقي %@ يوم", "\(n)")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("ينزل بالسينما"))
                    .font(AppFont.font(11, .semibold))
                    .foregroundStyle(Theme.text2)
                Text(date)
                    .font(AppFont.font(15, .bold))
                    .foregroundStyle(Theme.text)
                    .monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(Self.countdown(daysLeft))
                .font(AppFont.font(12, .medium))
                .foregroundStyle(Theme.text3)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        // QBB2-26 (OLED): a near-black card with a hairline (glass is only for floating controls).
        .oledSurface(12)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(daysLeft)")
    }
}

/// QBB2-14: Play, شاهدته and the download button: the only part of the title page that follows the watch history and
/// the downloads, so their updates rebuild this row and not the whole page. Same buttons, identifiers and actions.
private struct DetailsPlayRow: View {
    @ObservedObject var model: DetailsModel
    let downloadShakes: Int
    let onPlay: ((season: Int?, episode: Int?, name: String?)) -> Void
    let onDownload: ((season: Int?, episode: Int?, name: String?)) -> Void
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @EnvironmentObject private var library: LibraryStore

    private var item: MediaItem { model.details?.item ?? model.item }

    var body: some View {
        let target = playTarget
        // Mix (details.png): two rows - a white تشغيل capsule (48) beside the صندوقي circle, then a wide glass تنزيل
        // capsule (44) beside the شاهدته circle. Same four buttons, identifiers and actions as build 53's one row.
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                PrimaryButton(title: downloadingTitle(target) ?? playTitle(target), icon: "play.fill", height: Theme.buttonHeight) {
                    onPlay(target)
                }
                .accessibilityIdentifier("details.play")
                BoxButton(saved: library.contains(item), look: .icon, height: Theme.buttonHeight) {
                    library.toggle(item)
                }
                .accessibilityIdentifier("details.box")
            }
            HStack(spacing: 10) {
                DownloadButton(record: downloads.record(for: downloadKey(target)), shakes: downloadShakes, wide: true,
                               height: Theme.buttonHeightSmall) {
                    onDownload(target)
                }
                .contextMenu {
                    if let r = downloads.record(for: downloadKey(target)), r.state != .done {
                        Button(role: .destructive) { downloads.cancel(r.id) } label: {
                            Label(L("إلغاء التنزيل"), systemImage: "xmark")
                        }
                    }
                }
                .accessibilityIdentifier("details.download")
                WatchedButton(watched: history.isWatched(item), size: Theme.buttonHeightSmall) { history.toggleWatched(item) }
                    .accessibilityIdentifier("details.watched")
            }
        }
    }

    private func downloadKey(_ t: (season: Int?, episode: Int?, name: String?)) -> PlaybackKey {
        PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: t.season, episode: t.episode)
    }

    /// Film: no episode. Series: the episode he played last (the next one when he finished it), else the first.
    private var playTarget: (season: Int?, episode: Int?, name: String?) {
        guard item.kind == .tv else { return (nil, nil, nil) }
        let store = PlaybackServices.resume
        if let last = store.lastEpisode(tvID: item.tmdbID), let s = last.season, let e = last.episode {
            if store.isFinished(last) {
                if let eps = model.episodes[s], eps.contains(where: { $0.number == e + 1 }) {
                    return (s, e + 1, episodeName(s, e + 1))
                }
                if model.details?.seasons.contains(where: { $0.number == s + 1 }) == true {
                    return (s + 1, 1, episodeName(s + 1, 1))
                }
            }
            return (s, e, episodeName(s, e))
        }
        let seasons = model.details?.seasons ?? []
        let first = seasons.first(where: { $0.number > 0 })?.number ?? seasons.first?.number ?? 1
        return (first, 1, episodeName(first, 1))
    }

    private func episodeName(_ s: Int, _ e: Int) -> String? {
        model.episodes[s]?.first(where: { $0.number == e })?.name
    }

    /// QBB2-16: "جارٍ التنزيل N%" while this film or episode downloads (Play still plays it).
    private func downloadingTitle(_ t: (season: Int?, episode: Int?, name: String?)) -> String? {
        guard let r = downloads.record(for: downloadKey(t)), r.state == .downloading || r.state == .finding else { return nil }
        return L("جارٍ التنزيل %@%%", "\(Int((r.fraction * 100).rounded(.down)))")
    }

    private func playTitle(_ t: (season: Int?, episode: Int?, name: String?)) -> String {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: t.season, episode: t.episode)
        let resume = PlaybackServices.resume.resume(key)
        if item.kind == .tv, let s = t.season, let e = t.episode {
            return resume != nil ? L("متابعة م%@ ح%@", "\(s)", "\(e)") : L("تشغيل م%@ ح%@", "\(s)", "\(e)")
        }
        if let r = resume { return L("متابعة %@", PlaybackServices.clock(r)) }
        return L("تشغيل")
    }
}

/// QBB2-16: the download icon on one episode's picture: nothing yet (arrow), the progress ring while it downloads or
/// is paused, a check when it is on the phone. It follows the downloads itself, so the page is not rebuilt.
private struct EpisodeDownloadIcon: View {
    let key: PlaybackKey
    let action: () -> Void
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        let r = downloads.record(for: key)
        Button {
            Haptics.press()
            action()
        } label: {
            DownloadRing(state: r?.state, fraction: r?.fraction ?? 0, size: 18)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                // QBB2-19 (Liquid Glass UI Card): a control over a picture is glass on iOS 26; the dark see-through face before.
                .glassSurface(Circle(), style: .player) { Circle().fill(Color.black.opacity(0.55)) }
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: Theme.hair))
                .contentShape(Circle())
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityLabel(L("تنزيل"))
        .accessibilityValue(r.map { $0.state.rawValue } ?? "none")
    }
}

/// Redesign: the hero's shade - dark at the top for the floating buttons, the art's tone at the bottom where the
/// page's wash takes over (HeroWash; black until the tone is measured).
private struct DetailsHeroFade: View {
    @ObservedObject var wash: HeroWash

    var body: some View {
        let tone = wash.tone ?? Color.black
        LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                               .init(color: .clear, location: 0.26),
                               .init(color: .clear, location: 0.52),
                               .init(color: tone.opacity(0.7), location: 0.8),
                               .init(color: tone, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .accessibilityHidden(true)
    }
}
