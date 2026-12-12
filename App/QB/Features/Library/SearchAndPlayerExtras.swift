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
                    Text(L("الأكثر بحثًا اليوم"))
                        .typeStyle(.caption)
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
                                    // Stage 2: the top three in the accent (red is kept for live marks only).
                                    Text(verbatim: "\(i + 1)")
                                        .font(AppFont.font(16, .heavy))
                                        .foregroundStyle(i < 3 ? Theme.accent : Theme.text2)
                                        .frame(width: 24)
                                    moveMark(it.id)
                                        .frame(width: 34)
                                    Text(it.title)
                                        .readingFont(15, weight: .semibold, relativeTo: .body)
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(it.kind == .tv ? L("مسلسل") : L("فيلم"))
                                        .typeStyle(.label)
                                        .foregroundStyle(Theme.text3)
                                }
                                .padding(.horizontal, Theme.Space.s2)
                                .frame(height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(FlatPressStyle())
                            .accessibilityIdentifier("search.trending.\(i)")
                            if i < items.count - 1 { ListDivider(inset: Theme.Space.s2 + 24 + 12) }
                        }
                    }
                    // Stage 2: the list sits in one glass group (Pear's ranked cards).
                    .padding(.vertical, Theme.Space.xs)
                    .groupSurface()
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
                    Text(verbatim: "\(n)").font(AppFont.font(10, .bold))
                }
                .foregroundStyle(Theme.accent)
                .accessibilityLabel(L("طالع %@", "\(n)"))
            case .down(let n):
                HStack(spacing: 1) {
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9))
                    Text(verbatim: "\(n)").font(AppFont.font(10, .bold))
                }
                .foregroundStyle(Theme.text3)
                .accessibilityLabel(L("نازل %@", "\(n)"))
            case .same:
                Image(systemName: "minus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.text3)
                    .accessibilityLabel(L("ثابت"))
            case .new:
                Text(L("جديد")).font(AppFont.font(9, .heavy)).foregroundStyle(Theme.accent)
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

/// One tap keeps the second on screen (ملاحظات اللحظة, listed on the title's page under الإعلانات والمزيد); a tap on
/// the check takes it off again. QBB2-54: the icon flips at once both ways and nothing else moves: the store (whose
/// change redraws the title page and the library under the player, then wrote the whole file on the main thread) is
/// written only once the taps settle (0.6 s, or at once when the player goes away), so save + unsave in a row costs
/// nothing. The icon goes back to "save" by itself once the film is 20 s past that moment (the moment stays saved).
struct MomentBookmarkButton: View {
    let request: PlaybackRequest
    let player: PlayerController
    /// The moment this button shows as saved (nil = the plain bookmark).
    @State private var shown: Double?
    /// The bookmark this button put in the store (nil = none yet).
    @State private var storedID: String?
    @State private var storedSecond: Double?
    @State private var commit: Task<Void, Never>?

    var body: some View {
        PlayerRoundButton(icon: shown != nil ? "checkmark" : "bookmark", size: 36,
                          label: shown != nil ? L("شيل اللحظة") : L("احفظ اللحظة")) { toggle() }
            .accessibilityIdentifier("player.moment")
            .accessibilityValue(shown != nil ? "saved" : "")
            .task(id: shown) { await release() }
            .onAppear { restore() }
            .onDisappear {
                commit?.cancel()
                apply()
                // The controls hide (this button goes away with them): the check comes back with them.
                if let s = shown, let id = storedID {
                    MomentMemory.last = (key: request.key, second: s, id: id)
                } else {
                    MomentMemory.last = nil
                }
            }
    }

    private func restore() {
        guard shown == nil, let m = MomentMemory.last, m.key == request.key, abs(player.time - m.second) <= 20,
              ExtrasStore.shared.data.bookmarks.list.contains(where: { $0.id == m.id }) else { return }
        shown = m.second
        storedID = m.id
        storedSecond = m.second
    }

    private func toggle() {
        if shown != nil {
            shown = nil
            Haptics.tick()
        } else {
            let second = player.time
            guard second > 0 else { return }
            shown = second.rounded(.down)
            Haptics.success()
        }
        commit?.cancel()
        commit = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            apply()
        }
    }

    /// Makes the store match the icon (one small change, saved with the store's own delay).
    private func apply() {
        commit = nil
        let want = shown
        if let id = storedID, want == nil || abs((storedSecond ?? -100) - (want ?? 0)) >= 3 {
            ExtrasStore.shared.update { $0.bookmarks.remove(id) }
            storedID = nil
            storedSecond = nil
        }
        guard let want, storedID == nil else { return }
        let key = request.key
        let duration = player.duration
        ExtrasStore.shared.update { _ = $0.bookmarks.add(key, second: want, duration: duration) }
        // The one just added, or one already saved at this second.
        if let b = ExtrasStore.shared.data.bookmarks.list.last(where: { $0.key == key && abs($0.second - want) < 3 }) {
            storedID = b.id
            storedSecond = want
        } else {
            shown = nil   // it could not be kept: the icon goes back
        }
    }

    /// What the button showed when the controls hid (one at a time).
    @MainActor private enum MomentMemory {
        static var last: (key: PlaybackKey, second: Double, id: String)?
    }

    /// While the check shows: once the film is 20 s away from that moment, the moment is kept and the icon is free
    /// for the next one.
    private func release() async {
        guard let s = shown else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            if abs(player.time - s) > 20 {
                commit?.cancel()
                apply()
                storedID = nil
                storedSecond = nil
                shown = nil
                return
            }
        }
    }
}
