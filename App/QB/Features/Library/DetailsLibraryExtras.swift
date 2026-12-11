import SwiftUI
import QBKit

// QBB2-27 (library46): the extras on a title's page. Each is a self-contained view hung on the page with one line:
// "بنفس الأجواء" (item 58) and the film series in release order (item 93) at the top of أعمال مشابهة, the season
// mark with its undo (item 69) beside the season menu, a check on watched episodes, and ملاحظات اللحظة (item 99)
// in الإعلانات والمزيد.

// MARK: - بنفس الأجواء (item 58)

/// Titles that share this one's mood, ranked on the phone from TMDB's keywords (each searched with discover), its
/// genres and its recommendations (VibeRank). The line under the title says how it is ranked.
struct SimilarVibeRow: View {
    let item: MediaItem
    @EnvironmentObject private var app: AppState
    @State private var items: [MediaItem] = []

    var body: some View {
        Group {
            if items.count >= 3 {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: L("بنفس الأجواء"))
                    Text(L("أقرب الأعمال لهذا"))
                        .font(Typo.caption())
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, Theme.pad)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                                CardLink(item: it, source: "vibe|\(it.id)", identifier: "vibe.\(i)") {
                                    PosterCard(item: it, width: CGFloat(108))
                                }
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: CGFloat(162))
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("details.vibeRow")
                .transition(.opacity)
            }
        }
        .task(id: item.id) { await load() }
    }

    private func load() async {
        let tmdb = app.tmdb
        let kind = item.kind
        let base = item
        guard let kw = try? await tmdb.data(Endpoint("\(kind.rawValue)/\(base.tmdbID)/keywords"), maxAge: Services.Age.details) else { return }
        var lists: [[MediaItem]] = []
        for id in VibeRank.keywordIDs(from: kw).prefix(3) {
            let e = Endpoint("discover/\(kind.rawValue)", ["with_keywords": "\(id)", "sort_by": "popularity.desc", "vote_count.gte": "30"])
            if let l = try? await tmdb.items(e, kind: kind, maxAge: Services.Age.details) { lists.append(l) }
        }
        let recs = (try? await tmdb.items(tmdb.recommendationsEndpoint(base), kind: kind, maxAge: Services.Age.details)) ?? []
        let ranked = VibeRank.rank(base: base, recommendations: recs, keywordLists: lists)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.reveal) { items = ranked }
    }
}

// MARK: - The film series (item 93)

/// A film that belongs to a series (TMDB collection): its films in release order, numbered, with a check on the ones
/// he watched and this film outlined. TMDB has no story order, so only the release order is shown (and said).
struct FranchiseRow: View {
    let item: MediaItem
    @EnvironmentObject private var app: AppState
    @ObservedObject private var history = HistoryStore.shared
    @State private var order: FranchiseOrder?

    var body: some View {
        Group {
            if let order, order.parts.count >= 2 {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: order.name.isEmpty ? L("أفلام السلسلة") : order.name)
                    Text(L("بترتيب الإصدار · شاهدت %@ من %@", "\(order.parts.filter { history.isWatched($0) }.count)", "\(order.parts.count)"))
                        .font(Typo.caption())
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, Theme.pad)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(Array(order.parts.enumerated()), id: \.element.id) { i, part in
                                VStack(alignment: .leading, spacing: 6) {
                                    CardLink(item: part, source: "franchise|\(part.id)", identifier: "franchise.\(i)") {
                                        PosterCard(item: part, width: CGFloat(96))
                                            .overlay {
                                                if part.id == item.id {
                                                    RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                                                        .strokeBorder(Theme.red, lineWidth: CGFloat(2))
                                                }
                                            }
                                            .overlay(alignment: .topLeading) {
                                                if history.isWatched(part) { WatchedBadge().padding(5) }
                                            }
                                    }
                                    Text(verbatim: "\(i + 1)" + (part.year.map { " · " + $0 } ?? ""))
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(part.id == item.id ? Theme.text : Theme.text3)
                                        .environment(\.layoutDirection, .leftToRight)
                                }
                            }
                        }
                        .padding(.horizontal, Theme.pad)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: CGFloat(166))
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("details.franchiseRow")
                .transition(.opacity)
            }
        }
        .task(id: item.id) { await load() }
    }

    private func load() async {
        guard item.kind == .movie else { return }
        let tmdb = app.tmdb
        guard let d = try? await tmdb.data(tmdb.detailsEndpoint(.movie, item.tmdbID), maxAge: Services.Age.details),
              let cid = FranchiseOrder.collectionID(fromDetails: d),
              let c = try? await tmdb.data(Endpoint("collection/\(cid)"), maxAge: Services.Age.platforms),
              let parsed = FranchiseOrder.parse(c) else { return }
        guard !Task.isCancelled else { return }
        withAnimation(Motion.reveal) { order = parsed }
    }
}

/// أعمال مشابهة's extras, top of the tab: the series (films) then بنفس الأجواء.
struct SimilarTabExtras: View {
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if item.kind == .movie { FranchiseRow(item: item) }
            SimilarVibeRow(item: item)
        }
    }
}

// MARK: - Mark Season as Watched (item 69)

/// Beside the season menu. A tap marks every episode of the season that has aired; the button itself then turns
/// into تراجع with a 5-second ring counting down inside it (no toast). Tapped again in time, everything goes back.
struct SeasonWatchedButton: View {
    let item: MediaItem
    let season: Int
    let episodes: [Episode]
    @ObservedObject private var history = HistoryStore.shared
    @State private var undo: WatchHistory?
    @State private var left = 0
    @State private var timer: Task<Void, Never>?

    static let undoSeconds = 5

    private var aired: [Episode] {
        episodes.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? true }
    }

    private var allWatched: Bool {
        let list = aired
        return !list.isEmpty && list.allSatisfy {
            history.isWatched(key: PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: $0.number))
        }
    }

    var body: some View {
        let undoing = undo != nil
        let done = allWatched
        Button { tap() } label: {
            HStack(spacing: 5) {
                if undoing {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: CGFloat(2))
                        Circle()
                            .trim(from: 0, to: CGFloat(left) / CGFloat(Self.undoSeconds))
                            .stroke(Theme.red, style: StrokeStyle(lineWidth: CGFloat(2), lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: left)
                        Text(verbatim: "\(left)")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(Theme.text)
                    }
                    .frame(width: 16, height: 16)
                    Text(L("تراجع")).font(.system(size: 12, weight: .bold))
                } else {
                    Image(systemName: done ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 12, weight: .semibold))
                    Text(done ? L("شاهدت الموسم") : L("حدد الموسم كمشاهد"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(done && !undoing ? Theme.text3 : Theme.text)
            // QBB2-56: a compact 30 pt capsule (was a 36 pt box as tall as the season menu); centred beside it.
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Theme.control2, in: Capsule())
            .overlay(Capsule().strokeBorder(undoing ? Theme.red.opacity(0.6) : Theme.hairline, lineWidth: Theme.hair))
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatPressStyle())
        .disabled(!undoing && (aired.isEmpty || done))
        .accessibilityIdentifier(undoing ? "season.markWatched.undo" : "season.markWatched")
        .accessibilityValue(undoing ? "\(left)" : (done ? "done" : ""))
        .onChange(of: season) { _, _ in finish() }
        .onDisappear { finish() }
    }

    private func tap() {
        if let snapshot = undo {
            Haptics.tick()
            history.restore(snapshot)
            finish()
            return
        }
        let list = aired
        guard !list.isEmpty else { return }
        Haptics.success()
        undo = history.markEpisodes(item, season: season, episodes: list)
        left = Self.undoSeconds
        timer?.cancel()
        timer = Task { @MainActor in
            for _ in 0..<Self.undoSeconds {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                left -= 1
            }
            undo = nil
        }
    }

    /// The marks stay; only the chance to undo ends.
    private func finish() {
        timer?.cancel()
        timer = nil
        undo = nil
        left = 0
    }
}

/// The white check on an episode's still once it counts as watched.
struct EpisodeWatchedMark: View {
    let key: PlaybackKey
    @ObservedObject private var history = HistoryStore.shared

    var body: some View {
        if history.isWatched(key: key) {
            WatchedBadge()
                .padding(5)
                .accessibilityIdentifier("episode.watched.S\(key.season ?? 0)E\(key.episode ?? 0)")
        }
    }
}

// MARK: - ملاحظات اللحظة (item 99)

/// The seconds he saved from the player for this title. A tap plays from that second; × removes it.
struct MomentBookmarksList: View {
    let item: MediaItem
    let details: MediaDetails?
    @EnvironmentObject private var app: AppState
    @ObservedObject private var store = ExtrasStore.shared

    var body: some View {
        let list = store.data.bookmarks.forTitle(tmdbID: item.tmdbID, kind: item.kind)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: L("ملاحظات اللحظة"), count: list.count).padding(.horizontal, -Theme.pad)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, b in
                    HStack(spacing: 12) {
                        Button { play(b) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.red)
                                    .frame(width: 36, height: 36)
                                    .background(Theme.redWash, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: line(b))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Text(L("اضغط وكمّل من هالثانية"))
                                        .font(Typo.caption())
                                        .foregroundStyle(Theme.text3)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(CardPressStyle(haptic: false))
                        .accessibilityIdentifier("moment.\(i)")
                        Button {
                            Haptics.tick()
                            store.update(now: true) { $0.bookmarks.remove(b.id) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.text3)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FlatPressStyle())
                        .accessibilityLabel(L("حذف"))
                        .accessibilityIdentifier("moment.remove.\(i)")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("details.moments")
        }
    }

    private func line(_ b: MomentBookmark) -> String {
        let t = PlaybackServices.clock(b.second)
        if let s = b.key.season, let e = b.key.episode { return L("م%@ ح%@", "\(s)", "\(e)") + " · " + t }
        return t
    }

    private func play(_ b: MomentBookmark) {
        Haptics.press()
        // The player starts from the saved position of the film or episode: that second.
        PlaybackServices.resume.save(b.key, position: b.second, duration: max(b.duration, b.second + 60), at: Date())
        app.playback = DownloadManager.shared.playbackRequest(item: item, details: details, season: b.key.season,
                                                              episode: b.key.episode, episodeName: nil)
    }
}
