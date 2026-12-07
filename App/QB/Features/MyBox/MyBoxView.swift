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
        library.shown(kind: MediaKind(rawValue: filter.wrappedValue.rawValue))
    }

    private var recent: [WatchHistory.Entry] {
        let above = Set(continuing.map(\.item.id)).union(library.items.map(\.id))
        let k = MediaKind(rawValue: filter.wrappedValue.rawValue)
        return historyStore.history.recent().filter { !above.contains($0.item.id) && (k == nil || $0.item.kind == k) }
    }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - 16) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    // QBB2-17 (TryBox): title, a search shortcut, then الكل / أفلام / مسلسلات over every section.
                    HStack {
                        Text(L("صندوقي")).font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                        Button {
                            Haptics.tick()
                            app.tab = .search
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .frame(width: 34, height: 34)
                                .background(Color(white: 0.15), in: Circle())
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(FlatPressStyle(haptic: false))
                        .accessibilityLabel(L("بحث"))
                        .accessibilityIdentifier("mybox.search")
                    }
                    .padding(.horizontal, Theme.pad)
                    .padding(.top, 8)
                    Segmented(options: SearchFilter.allCases, title: { $0.title }, selection: filter, idPrefix: "mybox.filter")
                        .padding(.horizontal, Theme.pad)
                    if !continuing.isEmpty {
                        continueSection
                    }
                    HStack(spacing: 8) {
                        Text(L("قائمتك")).font(Typo.section()).foregroundStyle(Theme.text)
                        Text("\(items.count)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.text3)
                            .contentTransition(.numericText(value: Double(items.count)))
                            .accessibilityIdentifier("mybox.count")
                    }
                    .padding(.horizontal, Theme.pad)
                    if items.isEmpty {
                        // TryBox: a slim dark card with a red bookmark, a title and one line.
                        HStack(spacing: 12) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .frame(width: 34, height: 34)
                                .background(Theme.redWash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("قائمتك فاضية")).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                                Text(L("أضف أعمالًا من صفحة أي عمل بزر صندوقي")).font(.system(size: 12)).foregroundStyle(Theme.text3)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .background(Theme.layer2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                        .padding(.horizontal, Theme.pad)
                        .transition(.opacity)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("mybox.empty")
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(col), spacing: 8), count: 3), spacing: 12) {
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
                    TabBarSpacer()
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
                    LazyHStack(spacing: 8) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            CardLink(item: item, source: "mybox-suggested|\(item.id)", identifier: "mybox.suggested.\(i)") {
                                PosterCard(item: item, width: 112)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .scrollIndicators(.hidden)
                .frame(height: 168)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mybox.suggestedRow")
        }
    }

    private func loadSuggested() async {
        let e = Endpoint("trending/all/week")
        if suggested.isEmpty, let cached = app.tmdb.cachedItems(e, kind: nil) { suggested = cached }
        if let items = try? await app.tmdb.items(e, kind: nil, maxAge: Services.Age.list), items != suggested {
            suggested = items
        }
    }

    // MARK: متابعة المشاهدة

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: L("متابعة المشاهدة"), count: continuing.count)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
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
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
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
                LazyHStack(spacing: 8) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { i, e in
                        CardLink(item: e.item, source: "mybox-recent|\(e.item.id)", identifier: "mybox.recent.\(i)") {
                            PosterCard(item: e.item, width: 112)
                                .overlay(alignment: .topLeading) { WatchedBadge().padding(6) }
                        }
                    }
                }
                .padding(.horizontal, Theme.pad)
            }
            .scrollIndicators(.hidden)
            .frame(height: 168)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mybox.recentRow")
    }
}

/// A small white check on a poster: he has watched it.
struct WatchedBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(.black)
            .frame(width: 22, height: 22)
            .background(Color.white, in: Circle())
            .accessibilityLabel(L("شاهدته"))
    }
}

/// One title he is in the middle of: its picture with a white bar for how far he got, the title, the episode and
/// the time left. Tap plays from where he stopped; the small × takes it off the row.
struct ContinueCard: View {
    let entry: WatchHistory.Entry
    let index: Int
    var idPrefix = "mybox.continue"
    let onPlay: () -> Void
    let onRemove: () -> Void

    static let width: CGFloat = 256
    static let imageHeight: CGFloat = (256 * 9 / 16).rounded()
    static let height: CGFloat = imageHeight + 8 + 40

    private var subtitle: String {
        let left = max(1, Int((entry.remaining / 60).rounded()))
        let time = L("%@ د متبقية", "\(left)")
        if let s = entry.season, let e = entry.episode { return L("م%@ ح%@", "\(s)", "\(e)") + " · " + time }
        return time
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
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.5), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // QBB2-17 (TryBox): a thin red bar along the bottom edge shows how far he got.
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.22))
                            Rectangle().fill(Theme.red).frame(width: max(4, g.size.width * entry.progress))
                        }
                    }
                    .frame(height: 4)
                    .environment(\.layoutDirection, .leftToRight)
                }
                .frame(width: Self.width, height: Self.imageHeight)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: Theme.hair))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(CardPressStyle(haptic: false))
            .accessibilityLabel(entry.item.title)
            .accessibilityValue(subtitle)
            .accessibilityIdentifier("\(idPrefix).\(index)")
            .overlay(alignment: .topTrailing) {
                Button {
                    Haptics.tick()
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: Theme.hair))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(FlatPressStyle(haptic: false))
                .accessibilityLabel(L("إزالة"))
                .accessibilityIdentifier("\(idPrefix)Remove.\(index)")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(subtitle).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
            }
            .frame(width: Self.width, alignment: .leading)
        }
    }
}
