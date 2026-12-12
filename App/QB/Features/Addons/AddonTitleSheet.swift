import SwiftUI
import QBKit

/// QBB2-16: a title an add-on names with its own ids (AKO Arabic Sources: "shoofvod:…", "vidiplay:…"), which has
/// no TMDB page. Its picture, name and episodes come from the add-on's meta resource; a tap asks the same add-on
/// for that episode's links (its proxy headers, User-Agent and Referer, go along to the player as for any link) and
/// plays the best one. An episode with no link says so inside its own row.
struct AddonTitleSheet: View {
    let addon: InstalledAddon
    let meta: AddonMeta
    let onClose: () -> Void
    @EnvironmentObject private var app: AppState
    @State private var title: AddonTitle?
    @State private var failed = false
    @State private var busy: String?
    @State private var empty: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                URLImage(url: title?.poster ?? meta.poster, pixel: Screen.pixels(72))
                    .frame(width: 48, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title?.name ?? meta.name).font(Typo.rowTitle()).foregroundStyle(Theme.text).lineLimit(2)
                    Text(addon.manifest.name).font(Typo.caption()).foregroundStyle(Theme.text3).lineLimit(1)
                }
                Spacer(minLength: 0)
                CircleButton(icon: "xmark", size: 32, solid: true) { onClose() }
                    .accessibilityLabel(L("إغلاق"))
                    .accessibilityIdentifier("addonTitle.close")
            }
            if let title {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 6) {
                        if title.videos.isEmpty {
                            row(id: title.id, name: L("تشغيل"), season: nil, episode: nil, index: 0)
                        } else {
                            ForEach(Array(title.videos.enumerated()), id: \.element.id) { i, v in
                                row(id: v.id, name: v.title.isEmpty ? L("الحلقة %@", "\(v.episode ?? i + 1)") : v.title,
                                    season: v.season, episode: v.episode, index: i)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            } else if failed {
                Text(L("ما قدرت أفتح هذا العنوان من الإضافة"))
                    .font(Typo.secondary()).foregroundStyle(Theme.text2)
            } else {
                HStack { Spacer(); RingSpinner(); Spacer() }.frame(height: 80)
            }
        }
        .padding(Theme.pad)
        .background(Theme.bg.ignoresSafeArea())
        .task { await load() }
        .screenID("addonTitle.sheet")
    }

    private func row(id: String, name: String, season: Int?, episode: Int?, index: Int) -> some View {
        let none = empty.contains(id)
        return Button {
            guard busy == nil else { return }
            Haptics.press()
            Task { await play(id: id, name: name, season: season, episode: episode) }
        } label: {
            HStack(spacing: 10) {
                Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                if busy == id {
                    RingSpinner(size: 16)
                } else if none {
                    Text(L("ما فيه رابط")).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text3)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 12, weight: .bold))
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(none ? 0.5 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(FlatPressStyle(haptic: false))
        .accessibilityIdentifier("addonTitle.video.\(index)")
    }

    private func load() async {
        do {
            title = try await PlaybackServices.addonClient.title(addon, type: meta.type, id: meta.id)
        } catch {
            // No meta resource: a film id is played directly.
            if meta.type == "movie" {
                title = AddonTitle(id: meta.id, type: "movie", name: meta.name, poster: meta.poster, background: nil,
                                   description: nil, videos: [])
            }
            failed = title == nil
        }
    }

    private func play(id: String, name: String, season: Int?, episode: Int?) async {
        busy = id
        defer { busy = nil }
        let type = meta.type == "movie" ? "movie" : "series"
        let streams = (await QBLog.attempt("addons", "addonClient.streams", { try await PlaybackServices.addonClient.streams(addon, type: type, id: id, timeout: 20) })) ?? []
        let ranked = SourceList.rows(streams.filter { !LinkCheck.isTorrent($0.url) }, original: "ar")
        guard let best = SourceList.best(ranked, profile: PlaybackPrefs.shared.data)?.stream ?? ranked.first?.stream else {
            empty.insert(id)
            Haptics.error()
            return
        }
        let item = MediaItem(tmdbID: AddonTitle.localID(meta.id), kind: type == "movie" ? .movie : .tv,
                             title: title?.name ?? meta.name, originalTitle: title?.name ?? meta.name,
                             posterPath: nil, originalLanguage: "ar")
        let request = PlaybackRequest(item: item, details: nil, season: season, episode: episode, episodeName: name, direct: best)
        onClose()
        try? await Task.sleep(nanoseconds: 350_000_000)
        app.playback = request
    }
}
