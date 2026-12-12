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
                    Segmented(options: SearchFilter.allCases, title: { $0.title }, selection: filter, idPrefix: "mybox.filter")
                        .padding(.horizontal, Theme.pad)
                    MyBoxLibraryExtras()   // QBB2-27: smart collections (item 67) and new episodes coming (item 98)
                    if !continuing.isEmpty {
                        continueSection
                    }
                    HStack(spacing: 8) {
                        Text(L("قائمتك")).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                        Text("\(items.count)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.text3)
                            .contentTransition(.numericText(value: Double(items.count)))
                            .accessibilityIdentifier("mybox.count")
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.bottom, -6)
                    if items.isEmpty {
                        // TryBox: a slim dark card with a red bookmark, a title and one line.
                        // QBB2-19 (TryBox): a red bookmark in a round red wash, "قائمتك" and one line, on a dark card
                        // with a faint red cast.
                        HStack(spacing: 12) {
                            Image(systemName: "bookmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .frame(width: 38, height: 38)
                                .background(Theme.redWash, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("قائمتك")).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                                Text(L("صندوقك فارغ. أضف أعمالًا من صفحة أي عمل.")).font(.system(size: 13)).foregroundStyle(Theme.text3)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .background(Color(red: 22 / 255, green: 14 / 255, blue: 17 / 255), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: Theme.hair))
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
        .tint(Theme.red)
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

/// One title he is in the middle of (QBB2-19, TryBox): a 16:9 picture with the title's logo, the time left in the top
/// corner, a ⋯ menu (تحديد كمشاهد / إزالة من متابعة المشاهدة) in the other, and a slim red bar inset along the bottom;
/// under it one grey line "متابعة المشاهدة · م1 · ح1 · 47 د متبقية". Tap plays from where he stopped.
struct ContinueCard: View {
    let entry: WatchHistory.Entry
    let index: Int
    var idPrefix = "mybox.continue"
    let onPlay: () -> Void
    let onRemove: () -> Void

    static let width: CGFloat = 265
    static let imageHeight: CGFloat = (265 * 9 / 16).rounded()
    static let height: CGFloat = imageHeight + 8 + 18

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
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    if entry.item.backdropPath != nil {
                        TitleLogo(item: entry.item, width: CGFloat(150), height: CGFloat(44))
                            .padding(.horizontal, 14)
                            .padding(.bottom, 20)
                    }
                    // The time left, top corner (leading).
                    Text(timeLeft)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.7), radius: 3, x: 0, y: 1)
                        .padding(.horizontal, 10)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // A slim red bar inset from the sides, on a light track.
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.3))
                            Capsule().fill(Theme.red).frame(width: max(4, g.size.width * entry.progress))
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .environment(\.layoutDirection, .leftToRight)
                }
                .frame(width: Self.width, height: Self.imageHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(CardPressStyle(haptic: false))
            .accessibilityLabel(entry.item.title)
            .accessibilityValue(subtitle)
            .accessibilityIdentifier("\(idPrefix).\(index)")
            .overlay(alignment: .topTrailing) {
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
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        // QBB2-19 (Liquid Glass UI Card): a control over a picture is glass on iOS 26; the dark see-through face before.
                        .glassSurface(Circle(), style: .player) { Circle().fill(Color.black.opacity(0.45)) }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .tint(Theme.red)
                .accessibilityLabel(L("المزيد"))
                .accessibilityIdentifier("\(idPrefix)Remove.\(index)")
            }
            Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3).lineLimit(1)
                .frame(width: Self.width, alignment: .leading)
        }
    }
}
