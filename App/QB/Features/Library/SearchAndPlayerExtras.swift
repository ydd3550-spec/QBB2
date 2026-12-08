import SwiftUI
import Combine
import AVFoundation
import QBKit

// QBB2-27 (library46): trending searches on the empty search page (item 59), and the player's small extras -
// the night colour layer (item 94), the spatial-audio badge (item 95) and the save-this-moment button (item 99).
// Each is hung with one line.

// MARK: - Trending searches (item 59)

/// "الأكثر رواجًا الآن": TMDB's trending list for today mixed with today's most popular Arabic series and films,
/// numbered, with an arrow against the list of the last day he opened Search (kept on the phone). A tap searches the title.
struct TrendingSearchesSection: View {
    let onPick: (String) -> Void
    @EnvironmentObject private var app: AppState
    @ObservedObject private var store = ExtrasStore.shared
    @State private var items: [MediaItem] = []

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: L("الأكثر رواجًا الآن"))
                    Text(L("حسب شعبية TMDB اليوم مع الأعمال العربية، والأسهم مقارنة بآخر يوم فتحت فيه البحث"))
                        .font(Typo.caption())
                        .foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.pad)
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                            Button {
                                Haptics.tick()
                                onPick(it.title)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(verbatim: "\(i + 1)")
                                        .font(.system(size: 16, weight: .heavy))
                                        .foregroundStyle(i < 3 ? Theme.red : Theme.text2)
                                        .frame(width: 24)
                                    moveMark(it.id)
                                        .frame(width: 34)
                                    Text(it.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(it.kind == .tv ? L("مسلسل") : L("فيلم"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.text3)
                                }
                                .frame(height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(FlatPressStyle())
                            .accessibilityIdentifier("search.trending.\(i)")
                        }
                    }
                    .padding(.horizontal, Theme.pad)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search.trendingRow")
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func moveMark(_ id: String) -> some View {
        if store.data.trends.previous == nil {
            Text(verbatim: "•").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text3)
        } else {
            switch store.data.trends.move(for: id) {
            case .up(let n):
                HStack(spacing: 1) {
                    Image(systemName: "arrowtriangle.up.fill").font(.system(size: 9))
                    Text(verbatim: "\(n)").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Color.green)
                .accessibilityLabel(L("طالع %@", "\(n)"))
            case .down(let n):
                HStack(spacing: 1) {
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9))
                    Text(verbatim: "\(n)").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Theme.red)
                .accessibilityLabel(L("نازل %@", "\(n)"))
            case .same:
                Image(systemName: "minus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text3)
                    .accessibilityLabel(L("ثابت"))
            case .new:
                Text(L("جديد")).font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.red)
            }
        }
    }

    private func load() async {
        let tmdb = app.tmdb
        let day = Endpoint("trending/all/day")
        let arTV = Endpoint("discover/tv", ["with_original_language": "ar", "sort_by": "popularity.desc"])
        let arMovie = Endpoint("discover/movie", ["with_original_language": "ar", "sort_by": "popularity.desc"])
        if items.isEmpty, let t = tmdb.cachedItems(day, kind: nil) {
            let a = (tmdb.cachedItems(arTV, kind: .tv) ?? []) + (tmdb.cachedItems(arMovie, kind: .movie) ?? [])
            items = TrendBoard.merge(trending: t, arabic: a)
        }
        guard let t = try? await tmdb.items(day, kind: nil, maxAge: Services.Age.list) else { return }
        let tv = (try? await tmdb.items(arTV, kind: .tv, maxAge: Services.Age.list)) ?? []
        let mv = (try? await tmdb.items(arMovie, kind: .movie, maxAge: Services.Age.list)) ?? []
        var arabic: [MediaItem] = []
        for i in 0..<max(tv.count, mv.count) {
            if i < tv.count { arabic.append(tv[i]) }
            if i < mv.count { arabic.append(mv[i]) }
        }
        let merged = TrendBoard.merge(trending: t, arabic: arabic)
        guard !Task.isCancelled, !merged.isEmpty else { return }
        store.update(now: true) { $0.trends.update(ids: merged.map(\.id), day: DayStamp.of(Date(), calendar: .current)) }
        if merged != items { items = merged }
    }
}

// MARK: - Night colours (item 94)

/// "تعديل الألوان الليلي" (Settings › التشغيل): a faint warm tint and a slight dim over the picture for a dark room.
/// It never takes a touch and draws nothing when off.
struct CinemaCalibrationLayer: View {
    static let key = "player.cinemaCalibration"
    @AppStorage(CinemaCalibrationLayer.key) private var on = false

    var body: some View {
        if on {
            ZStack {
                Color(red: 1.0, green: 0.62, blue: 0.28).opacity(0.07).blendMode(.multiply)
                Color.black.opacity(0.08)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - QBB2-30: what really plays (HDR10 / HLG / Dolby Vision / Atmos)

/// A small badge in the player's top bar with the picture's real range and Atmos, read from the playing tracks.
/// Nothing when the engine is VLC (it shows HDR as SDR), when the phone cannot show HDR now, or for plain SDR.
struct NowPlayingFormatBadge: View {
    let badges: NowPlayingBadges

    var body: some View {
        let parts = [badges.video, badges.audio].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Color.white.opacity(0.12), in: Capsule())
                .fixedSize()
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("player.formatBadge")
        }
    }
}

// MARK: - Spatial audio badge (item 95)

/// A small "صوت مكاني" badge in the player's top bar while the sound goes to headphones with spatial audio on
/// (AirPods Pro / Max and the like). Read from the audio route; it updates when the route changes.
struct SpatialAudioBadge: View {
    /// QBB2-30: the sound playing really is multichannel through AVPlayer (VLC folds it to stereo: no badge).
    var allowed = true
    @State private var on = false

    var body: some View {
        Group {
            if on && allowed {
                HStack(spacing: 4) {
                    Image(systemName: "airpodspro")
                        .font(.system(size: 11, weight: .semibold))
                        .symbolEffect(.pulse, options: .nonRepeating, value: on)
                    Text(L("صوت مكاني")).font(.system(size: 11, weight: .bold)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Color.white.opacity(0.12), in: Capsule())
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("player.spatialAudio")
            }
        }
        .onAppear { check() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in check() }
    }

    private func check() {
        let now = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.isSpatialAudioEnabled }
        if now != on { on = now }
    }
}

// MARK: - Save this moment (item 99)

/// One tap keeps the second on screen (ملاحظات اللحظة, listed on the title's page under الإعلانات والمزيد). The
/// button answers inside itself: a check for a moment (no toast).
struct MomentBookmarkButton: View {
    let request: PlaybackRequest
    let player: PlayerController
    @State private var saved = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        PlayerRoundButton(icon: saved ? "checkmark" : "bookmark", size: 36, label: L("احفظ اللحظة")) { save() }
            .accessibilityIdentifier("player.moment")
            .accessibilityValue(saved ? "saved" : "")
    }

    private func save() {
        let second = player.time
        guard second > 0 else { return }
        let key = request.key
        let duration = player.duration
        ExtrasStore.shared.update(now: true) { _ = $0.bookmarks.add(key, second: second, duration: duration) }
        Haptics.success()
        saved = true
        reset?.cancel()
        reset = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            saved = false
        }
    }
}
