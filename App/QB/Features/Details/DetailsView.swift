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

/// The title page: stretchy header with the trailer playing muted after 1.5 s, title logo, gold-free rating ring,
/// staggered info chips, actions that answer inside themselves, story, episodes, photos, cast, similar.
private struct DetailsContent: View {
    @StateObject private var model: DetailsModel
    @StateObject private var engine = TrailerEngine()
    @ObservedObject private var policy = AutoplayPolicy.shared
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.present) private var present
    @Environment(\.scenePhase) private var phase
    /// False while another card covers this page.
    @Environment(\.cardIsTop) private var isTop
    @State private var storyExpanded = false
    /// Tap → page on screen, measured in the app (read by the UI latency test).
    @State private var openMs: Int?
    @State private var showRest = false
    @State private var headerOnScreen = true
    @State private var scrolling = false
    @State private var trailerKey: String?
    @State private var trailerShakes = 0
    /// False when the page opened with its full data in hand (prefetched): everything is drawn in the first frame
    /// and rides up with the card, with no entrance animations running after it has landed. True when the data
    /// comes later, so what arrives then still reveals.
    @State private var reveals: Bool
    @Namespace private var seasonNS

    init(item: MediaItem, tmdb: TMDBClient) {
        _model = StateObject(wrappedValue: DetailsModel(item: item, tmdb: tmdb))
        _reveals = State(initialValue: DetailsMemory.get(tmdb, item.kind, item.tmdbID) == nil)
    }

    /// Card data at once, richer data when it arrives.
    private var item: MediaItem { model.details?.item ?? model.item }
    private var loading: Bool { model.details == nil && model.error == nil }
    private var mayPlay: Bool {
        headerOnScreen && isTop && phase == .active && policy.allowed && app.trailer == nil && app.gallery == nil
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    header(w: w)
                    VStack(alignment: .leading, spacing: 24) {
                        titleBlock
                        actions
                        if loading {
                            DetailsSkeleton()
                                .transition(.opacity)
                        } else {
                            Group {
                                infoRow
                                story
                                if let error = model.error, model.details == nil {
                                    ErrorRetry(message: error) { Task { await model.load() } }
                                }
                                // Below the fold: built a moment after the page is on screen, so the first
                                // frame only carries what is visible.
                                if showRest {
                                    if item.kind == .tv { seasonsSection }
                                    gallerySection
                                    castSection
                                    similarSection(w: w)
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(.top, -40)
                    // The page is exactly the screen wide: nothing inside can push the column past the edges
                    // (the loading skeleton once did, which cut the share button off at the left).
                    .frame(width: w, alignment: .leading)
                    .animation(Motion.reveal, value: loading)
                    TabBarSpacer()
                }
                .environment(\.contentReveals, reveals)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < w * 0.7
            } action: { _, on in
                if on != headerOnScreen { headerOnScreen = on }
            }
            .onScrollPhaseChange { _, new in
                let moving = new != .idle
                if moving != scrolling { scrolling = moving }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Let the first frame go out, then add the sections further down. They sit below the fold, so they are
            // added as they are (a fade there was never seen, it only kept the page animating after the card landed).
            try? await Task.sleep(nanoseconds: 60_000_000)
            showRest = true
        }
        .onAppear {
            guard openMs == nil, let ms = OpenClock.sinceTap() else { return }
            OpenClock.tapAt = 0
            // Shown on the next turn of the main loop, after the first frame of the page has been committed.
            Task { @MainActor in openMs = ms }
        }
        .task { await model.load() }
        .task(id: "\(model.details?.trailer?.key ?? "")-\(mayPlay && !scrolling)") { await mountTrailer() }
        .onChange(of: mayPlay) { _, ok in if !ok { trailerKey = nil } }
        .onChange(of: engine.phase) { _, p in if p == .failed || p == .ended { trailerKey = nil } }
        .screenID("details")
    }

    // MARK: header (stretchy, trailer on top of the art once it plays cleanly)

    private func header(w: CGFloat) -> some View {
        let h = (w * 1.05).rounded()
        return ZStack(alignment: .bottom) {
            // Picture and shading are one layer that ends in solid black, the page colour: one continuous backdrop
            // with no seam. It scrolls with the page (no parallax: the picture used to slide out under its own
            // shading as a dark blurred strip below the logo) and stretches from its bottom edge when pulled.
            ZStack {
                ZStack {
                    Theme.placeholder
                    // The tall header crops a wide picture to about half its width, so it needs more pixels than
                    // the w1280 size: full-size file decoded to the exact screen pixels (small copy first).
                    RemoteImage(path: item.backdropPath ?? model.item.backdropPath, kind: .backdrop, width: w, height: h,
                                quality: .original(decodeScale: 1))
                        .frame(width: w, height: h)
                    if loading { Color.clear.shimmer() }
                    if let key = trailerKey {
                        TrailerLayer(key: key, engine: engine)
                            .frame(width: w, height: h)
                            .id(key)
                    }
                }
                .frame(width: w, height: h)
                .clipped()
                LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0),
                                       .init(color: .clear, location: 0.26),
                                       .init(color: .clear, location: 0.42),
                                       .init(color: .black.opacity(0.55), location: 0.66),
                                       .init(color: .black.opacity(0.9), location: 0.86),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView).minY
                return content.scaleEffect(y > 0 ? 1 + y / max(1, proxy.size.height) : 1, anchor: .bottom)
            }
            if engine.visible {
                MuteButton(muted: engine.muted) { engine.muted.toggle() }
                    .accessibilityIdentifier("details.mute")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 12)
                    .padding(.bottom, 56)
                    .transition(.opacity)
            }
        }
        .frame(width: w, height: h)
        .animation(Motion.fade, value: engine.visible)
    }

    private func mountTrailer() async {
        guard trailerKey == nil, mayPlay, !scrolling, let key = model.details?.trailer?.key else { return }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled, mayPlay else { return }
        engine.muted = true
        engine.start()
        trailerKey = key
    }

    // MARK: title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let logo = model.details?.logoPath {
                LogoReveal(key: logo) {
                    RemoteImage(path: logo, kind: .logo, width: 248, height: 88, mode: .fit)
                        .frame(width: 248, height: 88, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(item.title)
                // The logo is the title: no second copy of the name under it.
            } else if loading {
                SkeletonBox(width: 200, height: 56, radius: 12)
            } else {
                Text(item.title)
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(Theme.text)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, Theme.pad)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("details.title")
        .accessibilityValue(openMs.map { "open \($0) ms" } ?? "")
    }

    // MARK: rating ring + chips + genres

    private var infoRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Chips wrap to a second line instead of running off the edge (a cut-off chip looked broken).
            HStack(alignment: .center, spacing: 12) {
                if item.ratingText != nil { RatingRing(rating: item.shownRating) }
                FlowLayout(spacing: 8) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { i, c in
                        InfoChip(text: c.text, icon: c.icon, strong: c.strong, index: i)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let genres = model.details?.genres, !genres.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { i, g in GenreChip(text: g, index: i + 2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Theme.pad)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("details.info")
    }

    private var chips: [(text: String, icon: String?, strong: Bool)] {
        var out: [(String, String?, Bool)] = []
        out.append((item.kind == .movie ? L("فيلم") : L("مسلسل"), item.kind == .movie ? "film" : "tv", true))
        if let y = item.year { out.append((y, nil, false)) }
        if item.kind == .movie {
            if let r = Format.runtime(model.details?.runtime) { out.append((r, "clock", false)) }
        } else if let s = Format.seasons(model.details?.seasonCount) {
            out.append((s, "square.stack", false))
        }
        if let c = model.details?.certification { out.append((c, nil, false)) }
        if item.kind == .tv, let st = Format.status(model.details?.status) { out.append((st, nil, false)) }
        return out.map { (text: $0.0, icon: $0.1, strong: $0.2) }
    }

    // MARK: actions (each answers inside itself; no toast)

    private var actions: some View {
        let saved = library.contains(item)
        let target = playTarget
        return VStack(spacing: 12) {
            PrimaryButton(title: playTitle(target), icon: "play.fill") {
                play(season: target.season, episode: target.episode, name: target.name)
            }
            .accessibilityIdentifier("details.play")
            HStack(spacing: 12) {
                BoxButton(saved: saved) { app.toggleLibrary(item) }
                    .accessibilityIdentifier("details.box")
                if model.details != nil { trailerButton }
                if let url = URL(string: "https://www.themoviedb.org/\(item.kind.rawValue)/\(item.tmdbID)") {
                    ShareIconButton(url: url, title: item.title)
                        .accessibilityIdentifier("details.share")
                }
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    /// Trailer as a square-ish icon button beside My Box; without a trailer it stays honest and shakes if tapped.
    private var trailerButton: some View {
        let key = model.details?.trailer?.key
        return Button {
            if let key {
                app.trailer = TrailerRequest(key: key, title: item.title)
            } else {
                Haptics.error()
                trailerShakes += 1
            }
        } label: {
            Image(systemName: key == nil ? "film" : "film.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(key == nil ? Theme.text3 : Color.white)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(key == nil ? 0.08 : 0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 0.5))
        }
        .buttonStyle(LiftPressStyle())
        .shake(trailerShakes)
        .accessibilityLabel(key == nil ? L("لا يوجد إعلان") : L("شاهد الإعلان"))
        .accessibilityIdentifier("details.trailer")
    }

    // MARK: play (a film, or the episode he is on)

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

    private func playTitle(_ t: (season: Int?, episode: Int?, name: String?)) -> String {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: t.season, episode: t.episode)
        let resume = PlaybackServices.resume.resume(key)
        if item.kind == .tv, let s = t.season, let e = t.episode {
            return resume != nil ? L("متابعة م%@ ح%@", "\(s)", "\(e)") : L("تشغيل م%@ ح%@", "\(s)", "\(e)")
        }
        if let r = resume { return L("متابعة %@", PlaybackServices.clock(r)) }
        return L("تشغيل")
    }

    private func play(season: Int?, episode: Int?, name: String?) {
        app.playback = PlaybackRequest(item: item, details: model.details, season: season, episode: episode, episodeName: name)
    }

    // MARK: story

    private var story: some View {
        let text = Format.digits(model.details?.overview ?? item.overview)
        let lang = model.details?.overviewLanguage ?? L10n.language.rawValue
        return VStack(alignment: .leading, spacing: 8) {
            if let tagline = model.details?.tagline, !tagline.isEmpty {
                Text(tagline).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).italic()
            }
            if text.isEmpty {
                Text(L("ما فيه قصة مكتوبة لهذا العمل بعد")).font(Typo.body()).foregroundStyle(Theme.text3)
            } else {
                Text(text)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(Theme.text)
                    .lineLimit(storyExpanded ? nil : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textDirection(lang)
                    .fixedSize(horizontal: false, vertical: true)
                if text.count > 180 {
                    Button {
                        withAnimation(Motion.open) { storyExpanded.toggle() }
                    } label: {
                        Text(storyExpanded ? L("أقل") : L("المزيد"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(height: 32)
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityIdentifier("details.more")
                }
            }
            if let people = model.details?.directors, !people.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.kind == .movie ? L("إخراج:") : L("صناعة:")).foregroundStyle(Theme.text3)
                    Text(people.joined(separator: "، ")).foregroundStyle(Theme.text2).lineLimit(2)
                }
                .font(Typo.secondary())
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, Theme.pad)
        .riseIn(1)
    }

    // MARK: seasons (sliding white indicator) and episodes (wide snapping strip, fixed height: no jumps)

    private static let episodeW: CGFloat = 296
    private static let episodeStripH: CGFloat = (296 * 9 / 16).rounded() + 96

    @ViewBuilder
    private var seasonsSection: some View {
        if let seasons = model.details?.seasons, !seasons.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("الحلقات"))
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(seasons) { s in
                            let selected = model.season == s.number
                            Button {
                                guard !selected else { return }
                                Haptics.tick()
                                withAnimation(Motion.snappy) { model.season = s.number }
                                Task { await model.loadSeason(s.number) }
                            } label: {
                                Text(s.number == 0 ? L("حلقات خاصة") : L("الموسم %@", "\(s.number)"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(selected ? Color.black : Color.white)
                                    .padding(.horizontal, 16)
                                    .frame(height: 36)
                                    .background {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white)
                                                .matchedGeometryEffect(id: "season", in: seasonNS)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(FlatPressStyle())
                            .accessibilityIdentifier("season.\(s.number)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(4)
                    .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                episodesStrip
            }
        }
    }

    @ViewBuilder
    private var episodesStrip: some View {
        let n = model.season ?? 1
        ZStack(alignment: .topLeading) {
            if let eps = model.episodes[n] {
                let aired = eps.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? false }.count
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(eps) { ep in
                                Button {
                                    play(season: n, episode: ep.number, name: ep.name)
                                } label: {
                                    EpisodeCard(episode: ep, width: Self.episodeW)
                                }
                                .buttonStyle(CardPressStyle())
                                .accessibilityIdentifier("episode.\(ep.number)")
                                    .scrollTransition(axis: .horizontal) { content, phase in
                                        content.opacity(1 - abs(phase.value) * 0.35)
                                    }
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .frame(height: Self.episodeStripH)
                    if !eps.isEmpty, aired < eps.count {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("عُرضت %@ من %@ حلقات", "\(aired)", "\(eps.count)"))
                                .font(Typo.caption()).foregroundStyle(Theme.text2)
                            DrawBar(fraction: Double(aired) / Double(max(1, eps.count)), color: .white)
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                }
                .id("season-\(n)")
                .transition(.opacity)
            } else if let err = model.episodesError[n] {
                ErrorRetry(message: err) { Task { await model.loadSeason(n) } }
                    .frame(height: Self.episodeStripH)
            } else {
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBox(width: Self.episodeW, height: (Self.episodeW * 9 / 16).rounded(), radius: 16)
                            SkeletonBox(width: 180, height: 12, radius: 4)
                            SkeletonBox(width: 240, height: 10, radius: 4)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
                .frame(height: Self.episodeStripH, alignment: .topLeading)
                .clipped()
            }
        }
        .animation(Motion.reveal, value: n)
        .animation(Motion.reveal, value: model.episodes[n] != nil)
    }

    // MARK: photos

    @ViewBuilder
    private var gallerySection: some View {
        if let gallery = model.details?.gallery, !gallery.isEmpty {
            let logos = model.details?.logos ?? []
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("لقطات"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(Array(gallery.enumerated()), id: \.element.id) { i, img in
                            Button {
                                app.gallery = GalleryRequest(images: gallery, start: i, kind: .backdrop, title: item.title)
                            } label: {
                                RemoteImage(path: img.path, kind: .backdrop, width: 256, height: 144, quality: .row)
                                    .frame(width: 256, height: 144)
                                    .background(Theme.placeholder)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                            }
                            .buttonStyle(CardPressStyle())
                            .accessibilityIdentifier("gallery.\(i)")
                        }
                        ForEach(Array(logos.enumerated()), id: \.element.id) { i, img in
                            Button {
                                app.gallery = GalleryRequest(images: logos, start: i, kind: .logo, title: item.title)
                            } label: {
                                RemoteImage(path: img.path, kind: .logo, width: 200, height: 112, mode: .fit, aspect: CGFloat(img.aspect))
                                    .frame(width: 200, height: 112)
                                    .padding(16)
                                    .frame(width: 256, height: 144)
                                    .background(Theme.layer2)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                            }
                            .buttonStyle(CardPressStyle())
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .frame(height: 144)
            }
        }
    }

    // MARK: cast (snap, character under the actor, tap opens the person)

    @ViewBuilder
    private var castSection: some View {
        if let cast = model.details?.cast, !cast.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("طاقم التمثيل"))
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(cast.enumerated()), id: \.element.id) { i, c in
                            Button {
                                present(.person(id: c.id, name: c.name, profilePath: c.profilePath))
                            } label: {
                                VStack(spacing: 8) {
                                    RemoteImage(path: c.profilePath, kind: .profile, width: 80, height: 80)
                                        .frame(width: 80, height: 80)
                                        .background(Theme.cardHigh)
                                        .overlay {
                                            if c.profilePath == nil {
                                                Image(systemName: "person.fill").font(.system(size: 26)).foregroundStyle(Theme.text3)
                                            }
                                        }
                                        .clipShape(Circle())
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                                    // Full names on up to two lines (no dots); the role under it the same way.
                                    Text(c.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !c.role.isEmpty {
                                        Text(c.role).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text3)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .frame(width: 92, alignment: .top)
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
    }

    // MARK: similar

    @ViewBuilder
    private func similarSection(w: CGFloat) -> some View {
        if let similar = model.details?.similar, !similar.isEmpty {
            let col = floor((w - Theme.pad * 2 - 16) / 3)
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("أعمال مشابهة"))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
                    ForEach(Array(similar.filter { $0.id != item.id }.enumerated()), id: \.element.id) { i, s in
                        CardLink(item: s, source: "similar|\(s.id)", identifier: "similar.\(i)") {
                            PosterCard(item: s, width: col)
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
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
        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, Theme.pad)
        .accessibilityIdentifier("details.loading")
    }
}

/// Episode: a large 16:9 still with a big bold number, badges, title, runtime, and a short story that fades in.
private struct EpisodeCard: View {
    let episode: Episode
    let width: CGFloat
    @State private var storyShown = false

    var body: some View {
        let h = (width * 9 / 16).rounded()
        let air = Format.date(episode.airDate)
        let upcoming = air.map { $0 > Date() } ?? false
        let isNew = air.map { !upcoming && Date().timeIntervalSince($0) < 10 * 86_400 } ?? false
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(path: episode.stillPath, kind: .still, width: width, height: h, quality: .row)
                    .frame(width: width, height: h)
                    .background(Theme.placeholder)
                    .overlay {
                        if episode.stillPath == nil {
                            Image(systemName: "film").font(.system(size: 24)).foregroundStyle(Theme.text3)
                        }
                    }
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text("\(episode.number)")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .environment(\.layoutDirection, .leftToRight)
                    if let r = Format.runtime(episode.runtime) {
                        Text(r).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text2)
                    }
                    Spacer(minLength: 0)
                    if isNew {
                        Text(L("جديد")).font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                            .padding(.horizontal, 8).frame(height: 22)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if upcoming, let d = Format.day(episode.airDate) {
                        Text(L("يُعرض %@", d)).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).frame(height: 22)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
            .frame(width: width, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
            .opacity(upcoming ? 0.65 : 1)
            Text(episode.name.isEmpty ? L("الحلقة %@", "\(episode.number)") : episode.name)
                .font(Typo.rowTitle())
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text(episode.overview.isEmpty ? " " : Format.digits(episode.overview))
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Theme.text2)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textDirection(SmartSearch.hasArabic(episode.overview) ? "ar" : "en")
                .opacity(storyShown ? 1 : 0)
                .onAppear {
                    withAnimation(Motion.reduceMotion ? Motion.fade : Motion.expoOut(0.6).delay(0.12)) { storyShown = true }
                }
        }
        .frame(width: width, alignment: .topLeading)
    }
}
