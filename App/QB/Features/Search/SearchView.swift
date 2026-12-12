import SwiftUI
import QBKit

enum SearchFilter: String, CaseIterable, Hashable {
    case all, movie, tv
    var title: String {
        switch self {
        case .all: L("الكل")
        case .movie: L("أفلام")
        case .tv: L("مسلسلات")
        }
    }
}

/// Search: forgiving local matches while typing (typos, Arabic or Latin letters, Eastern digits, with or without
/// "ال"), debounced network search in Arabic and English at once (merged), actors with their works, recent
/// searches and suggestions when empty, and an honest no-results screen with "maybe you mean".
struct SearchView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var memory: SearchMemory
    @State private var query = ""
    @State private var filter: SearchFilter = .all
    /// Audit 10: search state and orchestration live in `SearchModel`; the View reads them.
    @StateObject private var model = SearchModel()
    private var results: [MediaItem] { model.results }
    private var people: [PersonHit] { model.people }
    private var local: [MediaItem] { model.local }
    private var searching: Bool { model.searching }
    private var error: String? { model.error }
    @State private var suggested: [MediaItem] = []
    @FocusState private var focused: Bool
    /// QBB2-19: the field and its ⨯ droplet are one glass body (iOS 26).
    @Namespace private var fieldNS
    // QBB2-23: AI discovery - sentence search, moods, voice, surprise, filters.
    @State private var mood: SearchMood?
    @State private var refine = SearchRefine()
    private var smart: SmartDiscover.Result? { model.smart }
    private var smartLoading: Bool { model.smartLoading }
    @State private var moodItems: [MediaItem] = []
    @State private var showFilters = false
    @State private var surpriseBusy = false
    @StateObject private var voice = VoiceSearch()
    private static var recentSurprises: [String] = []

    private struct SearchKey: Equatable { let query: String; let refine: SearchRefine }
    private struct MoodKey: Equatable { let mood: SearchMood?; let refine: SearchRefine; let arabic: Bool }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        GeometryReader { geo in
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                header
                field
                SearchDiscoveryBar(mood: $mood, filterCount: refine.count, surpriseBusy: surpriseBusy, width: geo.size.width,
                                   openFilters: { focused = false; showFilters = true },
                                   surprise: { Task { await surpriseMe() } })
                if voice.denied || voice.unavailable {
                    Text(voice.denied ? L("فعّل المايك من إعدادات الجوال للبحث بالصوت.")
                                      : L("البحث بالصوت مو متاح بهاللغة على جهازك."))
                        .typeStyle(.caption)
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, Theme.pad)
                        .accessibilityIdentifier("search.mic.note")
                }
                // One letter is not a search yet (it showed "nothing found"): suggestions stay until two letters.
                if SmartSearch.fold(trimmed).count < 2 {
                    if mood != nil { moodSection(col: floor((geo.size.width - Theme.pad * 2 - CGFloat(16)) / CGFloat(3))) }
                    emptyState
                } else {
                    // QBB2-19 (Liquid Glass UI Search): the results bud out from under the field and melt back
                    // when it is cleared (a fade with Reduce Motion).
                    VStack(alignment: .leading, spacing: 16) {
                        // Mix: underline tabs with the red line (same ids search.filter.N).
                        UnderlineTabs(options: SearchFilter.allCases, title: { $0.title }, selection: $filter, idPrefix: "search.filter")
                            .padding(.horizontal, Theme.pad)
                        smartSection(col: floor((geo.size.width - Theme.pad * 2 - CGFloat(16)) / CGFloat(3)))
                        if filter == .all, !people.isEmpty { peopleRow }
                        resultsList(col: floor((geo.size.width - Theme.pad * 2 - CGFloat(16)) / CGFloat(3)))
                    }
                    .transition(.pourOut(from: .top))
                }
                PageEndSpacer()
            }
            .animation(GlassMotion.pour, value: SmartSearch.fold(trimmed).count < 2)
        }
        .scrollIndicators(.hidden)
        }
        .scrollsToTopOnReselect(.search)
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: SearchKey(query: trimmed, refine: refine)) { await search(trimmed) }
        .task(id: MoodKey(mood: mood, refine: refine, arabic: app.language == .arabic)) { await loadMood() }
        .task { await loadSuggested() }
        .sheet(isPresented: $showFilters) { SearchFiltersSheet(refine: $refine) }
        .onAppear {
            voice.onText = { text, final in
                query = text
                if final { memory.remember(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        }
        .onDisappear { voice.stop() }
        .screenID("search")
    }

    // MARK: header (QBB2-19, TryBox): the title at the leading side; the downloads shortcut and the logo at the other.

    private var header: some View {
        HStack(spacing: 6) {
            PageTitle(text: L("بحث"))
            Spacer(minLength: 0)
            // Stage 2: the shortcut is a glass circle like the other header controls (Home's profile button).
            GlassButton(icon: "arrow.down.to.line", size: Theme.headerIcon, style: .chrome) {
                Haptics.tick()
                app.tab = .downloads
            }
            .accessibilityLabel(L("التنزيلات"))
            .accessibilityIdentifier("search.downloads")
            QLogoMark(progress: 1, size: 28).accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 4)
    }

    // MARK: field

    private var field: some View {
        HStack(spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(focused ? Theme.accent : Theme.text3)
                TextField("", text: $query, prompt: Text(L("ابحث عن أفلام ومسلسلات وممثلين…")).foregroundStyle(Theme.text3))
                    .font(AppFont.font(16, .medium))
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.text)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit {
                        memory.remember(trimmed)
                        // Search pressed: the keyboard goes down so the results and actors are free to tap.
                        focused = false
                    }
                    .accessibilityIdentifier("search.field")
                // QBB2-23: voice search (Arabic in the Arabic app), inside the glass field.
                Button {
                    focused = false
                    voice.toggle(arabic: app.language == .arabic)
                } label: {
                    Image(systemName: voice.denied ? "mic.slash" : (voice.listening ? "mic.fill" : "mic"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(voice.listening ? Theme.red : Theme.text2)
                        .symbolEffect(.pulse, isActive: voice.listening)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(voice.listening ? L("إيقاف البحث بالصوت") : L("بحث بالصوت"))
                .accessibilityIdentifier("search.mic")
                if !GlassMotion.hasGlass && !query.isEmpty {
                    Button {
                        withAnimation(Motion.quickFade) { query = "" }
                    } label: {
                        // QBB2-14 (feel): the full height of the 48 pt field takes the tap (was 32 pt); same look.
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.text2)
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(FlatPressStyle())
                    .accessibilityLabel(L("مسح"))
                    .accessibilityIdentifier("search.clear")
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: Theme.buttonHeight)
            // Mix: a 48 pt glass capsule (every control is a capsule). QBB2-17 (TryBox): a plain grey field. QBB2-19 (Liquid Glass UI Search/Input): on iOS 26 a field of dark
            // glass; typing pinches its ⨯ off the end as a droplet (the field pulls back to make room), clearing
            // melts it back in.
            .glassSurface(Capsule(), style: .field) {
                Capsule().fill(Theme.Site.surface2)
            }
            // Stage 2: the focus ring is the accent (a hairline at rest).
            .overlay(Capsule()
                .strokeBorder(focused ? Theme.accent.opacity(0.9) : Theme.hairline, lineWidth: focused ? 1.5 : Theme.hair))
            if GlassMotion.hasGlass {
                ClearDroplet(visible: !query.isEmpty, tint: Theme.text2, iconSize: CGFloat(17), hitWidth: CGFloat(36),
                             id: "search.clear", ns: fieldNS, label: L("مسح")) {
                    query = ""
                }
            }
        }
        .glassMorphGroup(spacing: CGFloat(8))
        .animation(Motion.reduceMotion ? Motion.quickFade : GlassMotion.pour, value: query.isEmpty)
        .animation(Motion.quickFade, value: focused)
        .padding(.horizontal, Theme.pad)
    }

    // MARK: empty

    @ViewBuilder
    private var emptyState: some View {
        if !memory.recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("عمليات البحث الأخيرة")).typeStyle(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    Button(L("مسح")) { withAnimation(Motion.quickFade) { memory.clearRecent() } }
                        .typeStyle(.pill)
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(FlatPressStyle())
                        .accessibilityIdentifier("search.recent.clear")
                }
                .padding(.horizontal, Theme.pad)
                FlowChips(items: memory.recent) { q in query = q }
                    .padding(.horizontal, Theme.pad)
            }
        }
        TrendingSearchesSection { q in query = q }   // QBB2-27 (item 59)
        if !suggested.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: L("مسلسلات وأفلام مقترحة"))
                LazyVStack(spacing: 10) {
                    ForEach(Array(suggested.prefix(12).enumerated()), id: \.element.id) { i, item in
                        ResultRow(item: item, identifier: "search.suggested.\(i)", showsMeta: false).riseIn(i)
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
        }
    }

    // MARK: people

    private var peopleRow: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: L("ممثلين"))
            // A few people sit in a plain row; only a row wider than the screen scrolls. (A right-to-left scroll
            // row narrower than the screen put the taps on the wrong side, so a lone actor could not be opened.)
            // Decided by count, not ViewThatFits: ViewThatFits also lays out the scroll version it does not show,
            // and the chips it reported to the test runner had no point that could be tapped.
            if peopleFit {
                peopleChips
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) { peopleChips }
                    .scrollIndicators(.hidden)
            }
        }
    }

    /// Chips are 84 wide with 16 between, plus the page margins: up to 3 fit on the smallest iPhone (320).
    private var peopleFit: Bool { min(people.count, 10) <= 3 }

    private var peopleChips: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(people.prefix(10).enumerated()), id: \.element.id) { i, p in
                PersonChip(person: p).accessibilityIdentifier("search.people.\(i)")
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    // MARK: results

    private var filtered: [MediaItem] {
        var list = filter == .all ? results : results.filter { $0.kind.rawValue == filter.rawValue }
        // QBB2-23: the hand filters (years, rating) and the mood also order the plain title results; close title
        // matches stay first.
        if !refine.isEmpty { list = list.filter { refine.accepts($0) } }
        if let mood { list = DiscoverRanker.rerankTitles(list, query: trimmed, mood: mood) }
        return list
    }

    /// The sentence's results, ranked for the mood, the type tab applied.
    private var smartRanked: [MediaItem] {
        guard let smart else { return [] }
        let ranked = DiscoverRanker.rank(smart.items, intent: smart.intent, mood: mood, similar: smart.similar,
                                         exclude: smart.reference?.id)
        return filter == .all ? ranked : ranked.filter { $0.kind.rawValue == filter.rawValue }
    }

    private var moodRanked: [MediaItem] {
        guard let mood else { return [] }
        return DiscoverRanker.rank(moodItems.filter { refine.accepts($0) }, intent: SearchIntent(), mood: mood)
    }

    // MARK: smart results (QBB2-23)

    @ViewBuilder
    private func smartSection(col: CGFloat) -> some View {
        if let smart {
            let items = Array(smartRanked.prefix(12))
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: L("نتائج ذكية"))
                Label {
                    Text(SearchIntentSummary.text(smart.intent, reference: smart.reference, genreNames: app.genreNames))
                        .lineLimit(2)
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                }
                .typeStyle(.caption)
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, Theme.pad)
                .accessibilityIdentifier("search.understood")
                if items.isEmpty {
                    Text(L("ما لقينا شي يطابق كل الشروط، جرّب تخفف منها."))
                        .typeStyle(.footnote)
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, Theme.pad)
                        .accessibilityIdentifier("search.smart.none")
                } else {
                    pickGrid(items, col: col, idPrefix: "search.smart")
                }
            }
            .transition(.opacity)
        } else if smartLoading {
            HStack(spacing: 8) {
                RingSpinner(size: CGFloat(14))
                Text(L("نفهم طلبك…")).typeStyle(.caption).foregroundStyle(Theme.text3)
            }
            .padding(.horizontal, Theme.pad)
            .accessibilityIdentifier("search.smart.loading")
        }
    }

    @ViewBuilder
    private func moodSection(col: CGFloat) -> some View {
        if let mood {
            let items = Array(moodRanked.prefix(12))
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: mood.title)
                if items.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), alignment: .leading, spacing: 12) {
                        ForEach(0..<3, id: \.self) { _ in
                            SkeletonBox(width: col, height: (col * 1.5).rounded(), radius: Theme.Radius.poster)
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                } else {
                    pickGrid(items, col: col, idPrefix: "search.moodpick")
                }
            }
            .transition(.opacity)
        }
    }

    /// Poster grid whose first three carry «ليش يناسب مزاجك» when a mood is on.
    private func pickGrid(_ items: [MediaItem], col: CGFloat, idPrefix: String) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let reason: String? = i < 3 ? mood.flatMap { SearchMoodReason.text(item, mood: $0, genreNames: app.genreNames) } : nil
                CardLink(item: item, source: "search|\(item.id)", identifier: "\(idPrefix).\(i)") {
                    SearchMoodCard(item: item, width: col, reason: reason)
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .animation(Motion.quickFade, value: items.map(\.id))
    }

    /// QBB2-19 (TryBox): results are a three-column poster grid (the suggestions above stay a list).
    private func grid(_ items: [MediaItem], col: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                CardLink(item: item, source: "search|\(item.id)", identifier: "search.result.\(i)") {
                    PosterCard(item: item, width: col)
                }
            }
        }
        .padding(.horizontal, Theme.pad)
    }

    @ViewBuilder
    private func resultsList(col: CGFloat) -> some View {
        let list = filtered
        let extra = local.filter { s in !results.contains { $0.id == s.id } && (filter == .all || s.kind.rawValue == filter.rawValue) }
        if list.isEmpty && searching {
            if extra.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), alignment: .leading, spacing: 12) {
                    ForEach(0..<9, id: \.self) { _ in
                        SkeletonBox(width: col, height: (col * 1.5).rounded(), radius: Theme.Radius.poster)
                    }
                }
                .padding(.horizontal, Theme.pad)
            } else {
                grid(extra, col: col)
            }
        } else if let error, list.isEmpty {
            ErrorRetry(message: error) { Task { await search(trimmed, force: true) } }
        } else if list.isEmpty && !extra.isEmpty {
            // A typo the server did not match: the forgiving local matches are the results (no "nothing found").
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("يمكن تقصد"))
                grid(extra, col: col)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search.didyoumean")
        } else if list.isEmpty && !smartRanked.isEmpty {
            EmptyView()
        } else if list.isEmpty {
            // Stage 2: the shared empty panel of the tab pages, on a glass group.
            EmptyPanel(icon: "magnifyingglass", title: L("ما لقينا نتائج"), message: L("جرّب اسمًا آخر أو اكتبه بالإنجليزي"))
                .groupSurface()
                .padding(.horizontal, Theme.pad)
                .accessibilityIdentifier("search.noresults")
                .padding(.top, 8)
        } else {
            grid(list, col: col)
                .animation(Motion.quickFade, value: list.map(\.id))
        }
    }

    // MARK: loading



    private func search(_ q: String, force: Bool = false) async {
        await model.search(q, force: force, refine: refine, tmdb: app.tmdb, arabicApp: app.language == .arabic,
                           memory: memory)
    }

    // MARK: moods and surprise (QBB2-23)

    private func loadMood() async {
        guard let mood else { moodItems = []; return }
        let primary = app.tmdb
        let english = Services.searchClients[.english] ?? primary
        let items = await SmartDiscover.moodPicks(mood, refine: refine, client: primary, english: english)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.quickFade) { moodItems = items }
        memory.index(items)
    }

    /// «اختر لي عشوائياً»: a well rated title from what is on screen (the mood's if one is on), its trailer at once.
    /// No trailer: its page opens instead.
    private func surpriseMe() async {
        guard !surpriseBusy else { return }
        surpriseBusy = true
        defer { surpriseBusy = false }
        focused = false
        var source: [MediaItem] = []
        if SmartSearch.fold(trimmed).count >= 2 { source = smartRanked + filtered }
        if source.isEmpty { source = moodRanked }
        if source.isEmpty, let mood {
            let primary = app.tmdb
            source = await SmartDiscover.moodPicks(mood, refine: refine, client: primary,
                                                   english: Services.searchClients[.english] ?? primary)
        }
        if source.isEmpty { source = suggested.filter { refine.accepts($0) } }
        let pool = DiscoverRanker.surprisePool(source, mood: mood)
        guard let pick = Surprise.pick(from: pool, avoiding: Self.recentSurprises, random: Double.random(in: 0..<1)) else { return }
        Self.recentSurprises = Array(([pick.id] + Self.recentSurprises).prefix(8))
        if await app.playTrailer(pick) { return }
        CardStack.shared.present(.title(pick, source: "search|\(pick.id)"))
    }



    private func loadSuggested() async {
        let e = Endpoint("trending/all/week")
        if suggested.isEmpty, let cached = app.tmdb.cachedItems(e, kind: nil) { suggested = cached }
        if let items = await QBLog.attempt("search", "tmdb.items", { try await app.tmdb.items(e, kind: nil, maxAge: Services.Age.list) }), items != suggested {
            suggested = items
            memory.index(items)
        }
    }
}

/// Actor found by search: round photo and name; opens the person page.
private struct PersonChip: View {
    let person: PersonHit
    @Environment(\.present) private var present

    var body: some View {
        Button {
            present(.person(id: person.id, name: person.name, profilePath: person.profilePath))
        } label: {
            VStack(spacing: 8) {
                RemoteImage(path: person.profilePath, kind: .profile, width: 72, height: 72)
                    .frame(width: 72, height: 72)
                    .background(Theme.cardHigh)
                    .overlay {
                        if person.profilePath == nil {
                            Image(systemName: "person.fill").font(.system(size: 24)).foregroundStyle(Theme.text3)
                        }
                    }
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.hairline2, lineWidth: 1))
                Text(person.name).typeStyle(.caption).foregroundStyle(Theme.text).lineLimit(1)
            }
            .frame(width: 84)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle())
        // One element for VoiceOver and the test runner: the name, read as a button (the photo inside is taller
        // than its round frame and used to stick out of the chip as its own element).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.name)
        .accessibilityAddTraits(.isButton)
    }
}

/// Result row (QBB2-19, TryBox): a wide 16:9 thumbnail with the title's logo on it, the title, and a white play
/// circle at the far side. Opens Details as a card sheet.
struct ResultRow: View {
    let item: MediaItem
    var identifier: String? = nil
    var showsMeta = true

    /// Mix (search.png): 128 x 72 (16:9).
    private static let thumbW: CGFloat = 128
    private static let thumbH: CGFloat = 72

    var body: some View {
        CardLink(item: item, source: "search|\(item.id)", identifier: identifier) {
            HStack(spacing: 14) {
                RemoteImage(path: item.backdropPath ?? item.posterPath, kind: item.backdropPath == nil ? .poster : .backdrop,
                            width: Self.thumbW, height: Self.thumbH)
                    .frame(width: Self.thumbW, height: Self.thumbH)
                    .overlay {
                        if item.backdropPath == nil && item.posterPath == nil {
                            TitleFallback(title: item.title, year: item.year)
                        } else if item.backdropPath != nil {
                            TitleLogo(item: item, width: CGFloat(80), height: CGFloat(30))
                                .padding(6)
                        }
                    }
                    // Stage 2: the one image frame (radius s, hairline edge, placeholder under it).
                    .imageFrame(width: Self.thumbW, height: Self.thumbH, radius: Theme.Radius.s)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).readingFont(16, weight: .semibold, relativeTo: .body).foregroundStyle(Theme.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if showsMeta {
                        Text(MetaLine.short(item)).readingFont(13, weight: .medium, relativeTo: .footnote)
                            .foregroundStyle(Theme.text3).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                // Stage 2: an accent 36 pt circle with the play mark in the accent's own text colour (the row's
                // one primary hint). The mark always points right, as on every player.
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .offset(x: 1)
                    .frame(width: 36, height: 36)
                    .background(Theme.accent, in: Circle())
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
}

/// Wrapping chips (recent searches).
struct FlowChips: View {
    let items: [String]
    let tap: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { q in
                Button { tap(q) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                        Text(q).font(AppFont.font(14, .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    // Stage 2: glass capsules (solid when glass is off), a hairline edge.
                    .themedGlass(.chrome, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("search.recent.\(items.firstIndex(of: q) ?? 0)")
            }
        }
    }
}

/// Simple wrapping layout. Measuring and placing use the same width (the one offered), with a hair of tolerance,
/// so a chip that fitted when the height was measured never wraps when placed (that put a second row on top of
/// the text below it).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func rows(_ subviews: Subviews, maxW: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var out: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW + 0.5 {
                out.append([])
                x = 0
            }
            out[out.count - 1].append((i, s))
            x += s.width + spacing
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let lines = rows(subviews, maxW: maxW)
        var height: CGFloat = 0, widest: CGFloat = 0
        for (n, line) in lines.enumerated() where !line.isEmpty {
            let w = line.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, line.count - 1))
            widest = max(widest, w)
            height += (line.map(\.size.height).max() ?? 0) + (n > 0 ? spacing : 0)
        }
        return CGSize(width: maxW.isFinite ? maxW : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = proposal.width ?? bounds.width
        var y = bounds.minY
        for line in rows(subviews, maxW: max(maxW, bounds.width)) where !line.isEmpty {
            var x = bounds.minX
            let h = line.map(\.size.height).max() ?? 0
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += h + spacing
        }
    }
}
