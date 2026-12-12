import SwiftUI
import QBKit

/// صندوقي: متابعة المشاهدة (wide cards with how far he got), قائمتك (the watchlist, filtered by الكل / أفلام /
/// مسلسلات) and شاهدته مؤخرًا.
/// قائمتك always lists every saved title; شاهدته مؤخرًا leaves out what is already above it. Kept on the phone for now.
struct MyBoxView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var app: AppState
    @ObservedObject private var historyStore = HistoryStore.shared
    @AppStorage("myboxFilter") private var filterRaw = SearchFilter.all.rawValue
    /// QBB2-19 (TryBox): how قائمتك is ordered (المضافة حديثًا / العنوان أ-ي / سنة الإصدار).
    @AppStorage("myboxSort") private var sortRaw = LibrarySort.recent.rawValue
    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .recent }

    private var filter: Binding<SearchFilter> {
        Binding(get: { SearchFilter(rawValue: filterRaw) ?? .all }, set: { filterRaw = $0.rawValue })
    }

    /// QBB2-17: the الكل / أفلام / مسلسلات control at the top filters every section.
    private var continuing: [WatchHistory.Entry] {
        let all = historyStore.history.continueWatching()
        guard let k = MediaKind(rawValue: filter.wrappedValue.rawValue) else { return all }
        return all.filter { $0.item.kind == k }
    }
    @State private var suggested: [MediaItem] = []

    private var items: [MediaItem] {
        // Every saved title shows here, also the ones he is in the middle of (they used to vanish from قائمتك).
        sort.apply(library.shown(kind: MediaKind(rawValue: filter.wrappedValue.rawValue)))
    }

    private var recent: [WatchHistory.Entry] {
        let above = Set(continuing.map(\.item.id)).union(library.items.map(\.id))
        let k = MediaKind(rawValue: filter.wrappedValue.rawValue)
        return historyStore.history.recent().filter { !above.contains($0.item.id) && (k == nil || $0.item.kind == k) }
    }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - Theme.posterGap * 2) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    // QBB2-19 (TryBox): the title, then round glass search and sort buttons at the other side.
                    HStack(spacing: 4) {
                        PageTitle(text: L("صندوقي"))
                        Spacer(minLength: 0)
                        Button {
                            Haptics.tick()
                            app.tab = .search
                        } label: { HeaderCircleIcon(systemName: "magnifyingglass") }
                        .buttonStyle(JellyPressStyle(haptic: false))
                        .accessibilityLabel(L("بحث"))
                        .accessibilityIdentifier("mybox.search")
                        if !ProfileManager.shared.isKids {
                            StatsHeaderButton()   // QBB2-27: weekly stats (item 70) and the annual goal (item 96)
                        }
                        sortMenu
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 4)
                    // Mix: underline tabs with the red line (same mybox.filter.N ids); they filter every section.
                    UnderlineTabs(options: SearchFilter.allCases, title: { $0.title }, selection: filter, idPrefix: "mybox.filter")
                        .padding(.horizontal, Theme.pad)
                    MyBoxLibraryExtras()   // QBB2-27: smart collections (item 67) and new episodes coming (item 98)
                    if !continuing.isEmpty {
                        continueSection
                    }
                    // Mix: the shelf header size (20/700), the count at the far side in the third text level.
                    HStack(spacing: 8) {
                        Text(L("قائمتك")).font(Typo.section()).foregroundStyle(Theme.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Text("\(items.count)")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.text3)
                            .contentTransition(.numericText(value: Double(items.count)))
                            .accessibilityIdentifier("mybox.count")
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.bottom, -6)
                    if items.isEmpty {
                        // Mix (library-empty.png): black and white - a white bookmark in a 48 pt dark circle, "قائمتك"
                        // and one line, on the near-black grouped surface (radius 22, hairline). It had a red cast.
                        HStack(spacing: 14) {
                            Image(systemName: "bookmark")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .frame(width: 48, height: 48)
                                .background(Theme.control2, in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("قائمتك")).font(Typo.rowTitle()).foregroundStyle(Theme.text)
                                Text(L("صندوقك فارغ. أضف أعمالًا من صفحة أي عمل.")).readingFont(13, weight: .medium, relativeTo: .subheadline)
                                    .foregroundStyle(Theme.text3)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 16)
                        .oledSurface(Theme.Radius.l)
                        .padding(.horizontal, Theme.pad)
                        .transition(.opacity)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("mybox.empty")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: Theme.posterGap), count: 3), spacing: Theme.posterGap) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                CardLink(item: item, source: "mybox|\(item.id)", identifier: "mybox.item.\(i)") {
                                    PosterCard(item: item, width: col)
                                        .overlay(alignment: .topLeading) {
                                            if historyStore.isWatched(item) { WatchedBadge().padding(6) }
                                        }
                                }
                                .transition(.modal)
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    if !recent.isEmpty {
                        recentSection
                    }
                    suggestedSection
                    PageEndSpacer()
                }
                .animation(Motion.open, value: items.map(\.id))
                .animation(Motion.open, value: continuing.map(\.id))
            }
            .scrollIndicators(.hidden)
            .scrollsToTopOnReselect(.mybox)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .screenID("mybox")
        .task { await loadSuggested() }
    }

    // MARK: sort (QBB2-19, TryBox): a menu from the round ⇅ button, the chosen order checked.

    private var sortMenu: some View {
        Menu {
            Picker(selection: Binding(get: { sort }, set: { v in withAnimation(Motion.open) { sortRaw = v.rawValue } }), label: EmptyView()) {
                Text(L("المضافة حديثًا")).tag(LibrarySort.recent)
                Text(L("العنوان أ-ي")).tag(LibrarySort.title)
                Text(L("سنة الإصدار")).tag(LibrarySort.year)
            }
            .pickerStyle(.inline)
        } label: {
            HeaderCircleIcon(systemName: "arrow.up.arrow.down")
        }
        .tint(Theme.accent)
        .accessibilityLabel(L("ترتيب"))
        .accessibilityIdentifier("mybox.sort")
    }

    // MARK: مقترح لك (QBB2-17): this week's trending titles he has not saved, by the chosen type

    private var suggestions: [MediaItem] {
        let saved = Set(library.items.map(\.id))
        let k = MediaKind(rawValue: filter.wrappedValue.rawValue)
        return Array(suggested.filter { !saved.contains($0.id) && (k == nil || $0.kind == k) }.prefix(15))
    }

    @ViewBuilder
    private var suggestedSection: some View {
        let list = suggestions
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.headerGap) {
                SectionHeader(title: L("مقترح لك"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Theme.posterGap) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            CardLink(item: item, source: "mybox-suggested|\(item.id)", identifier: "mybox.suggested.\(i)") {
                                PosterCard(item: item, width: 120)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                // QBB2-21: momentum with a soft snap to the nearest card (the row still rubber-bands at both ends).
                .scrollTargetBehavior(.viewAligned)
                .frame(height: 180)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mybox.suggestedRow")
        }
    }

    private func loadSuggested() async {
        let e = Endpoint("trending/all/week")
        if suggested.isEmpty, let cached = app.tmdb.cachedItems(e, kind: nil) { suggested = cached }
        if let items = await QBLog.attempt("mybox", "tmdb.items", { try await app.tmdb.items(e, kind: nil, maxAge: Services.Age.list) }), items != suggested {
            suggested = items
        }
    }

    // MARK: متابعة المشاهدة

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: L("متابعة المشاهدة"), count: continuing.count)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Theme.posterGap) {
                    ForEach(Array(continuing.enumerated()), id: \.element.id) { i, e in
                        ContinueCard(entry: e, index: i) {
                            let req = DownloadManager.shared.playbackRequest(item: e.item, details: nil, season: e.season,
                                                                             episode: e.episode, episodeName: e.episodeName)
                            app.playback = req
                        } onRemove: {
                            withAnimation(Motion.open) { historyStore.remove(e.item) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            // QBB2-21: momentum with a soft snap to the nearest card (the row still rubber-bands at both ends).
            .scrollTargetBehavior(.viewAligned)
            .frame(height: ContinueCard.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mybox.continueRow")
    }

    // MARK: شاهدته مؤخرًا

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: L("شاهدته مؤخرًا"))
            ScrollView(.horizontal) {
                LazyHStack(spacing: Theme.posterGap) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { i, e in
                        CardLink(item: e.item, source: "mybox-recent|\(e.item.id)", identifier: "mybox.recent.\(i)") {
                            PosterCard(item: e.item, width: 112)
                                .overlay(alignment: .topLeading) { WatchedBadge().padding(6) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            // QBB2-21: momentum with a soft snap to the nearest card (the row still rubber-bands at both ends).
            .scrollTargetBehavior(.viewAligned)
            .frame(height: 168)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mybox.recentRow")
    }
}

/// A small white check on a poster: he has watched it.
/// iOS 26: the watched mark's glass is tinted white enough that the black check reads on any poster.
private struct WatchedBadgeTint: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.background(Circle().fill(Color.white.opacity(0.72)))
        } else {
            content
        }
    }
}

struct WatchedBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(.black)
            .frame(width: 22, height: 22)
            // QBB2-19 (Liquid Glass UI Badge/Checkbox): on the poster a white-tinted glass cap; solid white before.
            .glassSurface(Circle(), style: .badge) { Circle().fill(Color.white) }
            .modifier(WatchedBadgeTint())
            .accessibilityLabel(L("شاهدته"))
    }
}

/// One title he is in the middle of. Mix (approved 2026-12-12, `continue-notch-snow.png`): a 16:9 picture (290 pt,
/// radius 14) with a notch cut out of its top corner (60×40, every corner a 14 pt fillet; the trailing side, so the
/// visual left in Arabic) holding the ⋯ menu (تحديد كمشاهد / إزالة من متابعة المشاهدة), the time left in the other top
/// corner, the title's logo at the bottom and a slim red bar along the bottom; under it one grey line
/// "متابعة المشاهدة · م1 · ح1 · 47 د متبقية". Tap plays from where he stopped. In a Christmas season a thin snow cap
/// runs along the top edge from the notch to the far corner (never on the notch floor).
struct ContinueCard: View {
    let entry: WatchHistory.Entry
    let index: Int
    var idPrefix = "mybox.continue"
    let onPlay: () -> Void
    let onRemove: () -> Void
    @Environment(\.layoutDirection) private var direction
    @Environment(\.snowSeason) private var snowSeason

    static let width: CGFloat = 290
    static let imageHeight: CGFloat = (290 * 9 / 16).rounded()
    static let height: CGFloat = imageHeight + 8 + 18
    static let radius: CGFloat = 14
    static let notch = CGSize(width: 60, height: 40)

    /// The notch sits on the trailing side: the left in Arabic (as drawn), the right in English.
    private var shape: NotchedCardShape {
        NotchedCardShape(radius: Self.radius, notch: Self.notch, mirrored: direction == .leftToRight)
    }

    /// The mock's continue-card snow: a 7 pt lip from the notch to the far corner with two short drips (16, 13 pt).
    private var snow: SnowCapShape {
        SnowCapShape(lip: 7, startX: Self.notch.width,
                     drips: [((Self.width - 78) / Self.width, 16), ((Self.width - 176) / Self.width, 13)],
                     mirrored: direction == .leftToRight)
    }

    private var timeLeft: String {
        let left = max(1, Int((entry.remaining / 60).rounded()))
        return L("%@ د متبقية", "\(left)")
    }

    private var subtitle: String {
        var parts = [L("متابعة المشاهدة")]
        if let s = entry.season, let e = entry.episode { parts.append(L("م%@ ح%@", "\(s)", "\(e)")) }
        parts.append(timeLeft)
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.press()
                onPlay()
            } label: {
                ZStack(alignment: .bottom) {
                    RemoteImage(path: entry.item.backdropPath ?? entry.item.posterPath,
                                kind: entry.item.backdropPath == nil ? .poster : .backdrop,
                                width: Self.width, height: Self.imageHeight, quality: .row)
                        .frame(width: Self.width, height: Self.imageHeight)
                        .background(Theme.placeholder)
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.75), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    if entry.item.backdropPath != nil {
                        TitleLogo(item: entry.item, width: CGFloat(150), height: CGFloat(44))
                            .padding(.horizontal, 14)
                            .padding(.bottom, 18)
                    }
                    // The time left, top corner (leading: the right in Arabic), away from the notch.
                    Text(timeLeft)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.7), radius: 3, x: 0, y: 1)
                        .padding(.horizontal, 14)
                        .padding(.top, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // A slim red bar inset from the sides, on a light track.
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.24))
                            Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * entry.progress))
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .environment(\.layoutDirection, .leftToRight)
                }
                .frame(width: Self.width, height: Self.imageHeight)
                .modifier(SnowCapModifier(enabled: snowSeason, clip: shape, cap: snow))
                .clipShape(shape)
                .overlay(shape.stroke(Theme.hairline, lineWidth: Theme.hair))
                .contentShape(shape)
            }
            .buttonStyle(CardPressStyle(haptic: false))
            .accessibilityLabel(entry.item.title)
            .accessibilityValue(subtitle)
            .accessibilityIdentifier("\(idPrefix).\(index)")
            .overlay(alignment: .topTrailing) {
                // Mix: the ⋯ button sits in the notch (32 pt circle, #1C1C1E); its tap area is the whole notch.
                Menu {
                    Button {
                        HistoryStore.shared.toggleWatched(entry.item)
                    } label: { Label(L("تحديد كمشاهد"), systemImage: "checkmark.circle") }
                    Button(role: .destructive) {
                        Haptics.tick()
                        onRemove()
                    } label: { Label(L("إزالة من متابعة المشاهدة"), systemImage: "xmark.circle") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.control2Notch))
                        .frame(width: Self.notch.width, height: Self.notch.height + 4)
                        .contentShape(Rectangle())
                        .padding(.top, -2)
                }
                .tint(Theme.accent)
                .accessibilityLabel(L("المزيد"))
                .accessibilityIdentifier("\(idPrefix)Remove.\(index)")
            }
            Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3).lineLimit(1)
                .frame(width: Self.width, alignment: .leading)
        }
    }
}
