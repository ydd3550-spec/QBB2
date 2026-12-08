import Foundation
import QBKit

/// QBB2-25: when he rests on a title (the hero slide stays, a long-press peek, its page opens), his add-ons are asked
/// for its links in the background at low priority, so Play finds them already answered (AddonClient keeps each
/// answer once for 3 minutes; the player's own ask takes it). Never on cellular, Low Data, Low Power or offline;
/// one title at a time, at most 12 per launch, the same title at most once per 3 minutes. A rest that ends before
/// its wait (he scrolled on) asks nothing.
///
/// The ids mirror PlayerController.prepare (IMDb id, plus the TMDB id for add-ons that say they take it): when the
/// two ever differ the warm answer is simply not used.
@MainActor
final class StreamWarmer {
    static let shared = StreamWarmer()

    private var pending: Task<Void, Never>?
    private var pendingID: String?
    private var running = false
    private var warmedAt: [String: Date] = [:]
    private var count = 0

    /// He rests on `item`; asks after `dwell` seconds unless something else is rested on first.
    func rested(_ item: MediaItem, dwell: Double = 1.5) {
        guard !Services.uiTest, !Services.offline, count < 12 else { return }
        if let at = warmedAt[item.id], Date().timeIntervalSince(at) < AddonClient.warmLife { return }
        if pendingID == item.id { return }
        pending?.cancel()
        pendingID = item.id
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, dwell) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pendingID = nil
            await self.warm(item)
        }
    }

    /// He moved on before the wait ended.
    func left(_ item: MediaItem) {
        guard pendingID == item.id else { return }
        pending?.cancel()
        pending = nil
        pendingID = nil
    }

    private var networkOK: Bool {
        let net = NetPath.shared
        return net.online && !net.lowData && !net.cellular && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func warm(_ item: MediaItem) async {
        guard !running, networkOK, let app = AppState.current else { return }
        let addons = app.addons.enabled.filter { $0.manifest.hasStreams }
        guard !addons.isEmpty else { return }
        running = true
        count += 1
        warmedAt[item.id] = Date()
        defer { running = false }
        // The episode Play would open: where he is in the series, else the first one.
        var season: Int?, episode: Int?
        if item.kind == .tv {
            let latest = HistoryStore.shared.history.entries
                .filter { $0.item.id == item.id && $0.season != nil }
                .max { $0.updated < $1.updated }
            season = latest?.season ?? 1
            episode = latest?.episode ?? 1
        }
        let tmdb = app.tmdb
        let torrents = DebridStore.shared.active != nil && !PlaybackPrefs.shared.hideTorrent
        let client = PlaybackServices.addonClient
        let s = season, e = episode
        await Task.detached(priority: .utility) {
            let type = item.kind == .movie ? "movie" : "series"
            let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
            let imdbSID = imdb.map { StremioID.make(imdb: $0, season: s, episode: e) }
            let tmdbSID = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: s, episode: e)
            var jobs: [(InstalledAddon, String)] = []
            for a in addons {
                if let sid = imdbSID, a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)) }
                let explicitTMDB = (a.manifest.streamPrefixes ?? a.manifest.idPrefixes)?.contains { "tmdb:".hasPrefix($0) || $0.hasPrefix("tmdb") } ?? false
                if (explicitTMDB || imdbSID == nil), a.manifest.supportsStream(type: type, id: tmdbSID),
                   a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                    jobs.append((a, tmdbSID))
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for (a, sid) in jobs.prefix(8) {
                    group.addTask { await client.warmStreams(a, type: type, id: sid, timeout: 10, torrents: torrents) }
                }
            }
        }.value
    }
}
