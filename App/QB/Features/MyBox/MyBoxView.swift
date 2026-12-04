import SwiftUI
import QBKit

/// صندوقي: متابعة المشاهدة (wide cards with how far he got), قائمتك (the watchlist, filtered by الكل / أفلام /
/// مسلسلات) and شاهدته مؤخرًا. Each title shows once on the page: a title he is in the middle of shows only in
/// متابعة المشاهدة, and شاهدته مؤخرًا leaves out what is already above it. Kept on the phone for now.
struct MyBoxView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var app: AppState
    @ObservedObject private var historyStore = HistoryStore.shared
    @AppStorage("myboxFilter") private var filterRaw = SearchFilter.all.rawValue

    private var filter: Binding<SearchFilter> {
        Binding(get: { SearchFilter(rawValue: filterRaw) ?? .all }, set: { filterRaw = $0.rawValue })
    }

    private var continuing: [WatchHistory.Entry] { historyStore.history.continueWatching() }

    private var items: [MediaItem] {
        let f = filter.wrappedValue
        let shown = Set(continuing.map(\.item.id))
        let list = library.items.filter { !shown.contains($0.id) }
        return f == .all ? list : list.filter { $0.kind.rawValue == f.rawValue }
    }

    private var recent: [WatchHistory.Entry] {
        let above = Set(continuing.map(\.item.id)).union(library.items.map(\.id))
        return historyStore.history.recent().filter { !above.contains($0.item.id) }
    }

    var body: some View {
        GeometryReader { geo in
            let col = floor((geo.size.width - Theme.pad * 2 - 16) / 3)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L("صندوقي")).font(Typo.largeTitle()).foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.pad)
                        .padding(.top, 8)
                    if !continuing.isEmpty {
                        continueSection
                    }
                    Segmented(options: SearchFilter.allCases, title: { $0.title }, selection: filter, idPrefix: "mybox.filter")
                        .padding(.horizontal, Theme.pad)
                    HStack(spacing: 8) {
                        Text(L("قائمتك")).font(Typo.section()).foregroundStyle(Theme.text)
                        if !items.isEmpty {
                            Text("\(items.count)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Color.white, in: Capsule())
                                .contentTransition(.numericText(value: Double(items.count)))
                                .accessibilityIdentifier("mybox.count")
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                    if items.isEmpty {
                        EmptyStateCard(icon: "bookmark.fill", title: L("قائمتك فاضية"),
                                       message: L("أضف أعمالًا من صفحة أي عمل بزر صندوقي"))
                            .transition(.opacity)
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
                    TabBarSpacer()
                }
                .animation(Motion.open, value: items.map(\.id))
                .animation(Motion.open, value: continuing.map(\.id))
                .noBounce()
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .screenID("mybox")
    }

    // MARK: متابعة المشاهدة

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: Theme.headerGap) {
            SectionHeader(title: L("متابعة المشاهدة"))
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
                .noBounce()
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
                .noBounce()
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
    let onPlay: () -> Void
    let onRemove: () -> Void

    static let width: CGFloat = 256
    static let imageHeight: CGFloat = (256 * 9 / 16).rounded()
    static let height: CGFloat = imageHeight + 8 + 40

    private var subtitle: String {
        let left = max(1, Int((entry.remaining / 60).rounded()))
        let time = L("باقي %@ د", "\(left)")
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
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                    HStack(spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 30, height: 30)
                            .background(Color.white, in: Circle())
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule().fill(Color.white).frame(width: max(4, g.size.width * entry.progress))
                            }
                        }
                        .frame(height: 4)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .frame(width: Self.width, height: Self.imageHeight)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel(entry.item.title)
            .accessibilityValue(subtitle)
            .accessibilityIdentifier("mybox.continue.\(index)")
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
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(FlatPressStyle())
                .accessibilityLabel(L("إزالة"))
                .accessibilityIdentifier("mybox.continueRemove.\(index)")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.item.title).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(1)
                Text(subtitle).font(Typo.secondary()).foregroundStyle(Theme.text2).lineLimit(1)
            }
            .frame(width: Self.width, alignment: .leading)
        }
    }
}
