import SwiftUI
import UIKit
import QBKit

// QBB2-9: what he watched (صندوقي), his subtitle look and language, and his downloads. All kept on the phone
// (accounts and syncing come later).

private enum Folder {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("QBB2", isDirectory: true)
    }()
}

// MARK: - Watch history

/// متابعة المشاهدة and شاهدته مؤخرًا. Saved as a small JSON file, written a moment after a change (and at once
/// when the player closes), never on every tick.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var history = WatchHistory()
    private let file = Folder.root.appendingPathComponent("history.json")
    private var pendingSave: Task<Void, Never>?

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(WatchHistory.self, from: data) {
            history = saved
        }
    }

    func record(_ item: MediaItem, season: Int?, episode: Int?, episodeName: String?, position: Double, duration: Double, flush: Bool) {
        var h = history
        h.record(item, season: season, episode: episode, episodeName: episodeName, position: position, duration: duration)
        if h != history { history = h }
        save(now: flush)
    }

    func isWatched(_ item: MediaItem) -> Bool { history.isWatched(item) }

    func toggleWatched(_ item: MediaItem) {
        var h = history
        if h.isWatched(item) { h.unmarkWatched(item) } else { h.markWatched(item) }
        history = h
        save(now: true)
    }

    func remove(_ item: MediaItem) {
        var h = history
        h.remove(item)
        history = h
        save(now: true)
    }

    /// Clears what he watched and every saved position.
    func clear() {
        history = WatchHistory()
        PlaybackServices.resume.removeAll()
        save(now: true)
    }

    private func save(now: Bool) {
        pendingSave?.cancel()
        let snapshot = history
        let file = self.file
        let write = {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
        if now {
            write()
        } else {
            pendingSave = Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                write()
            }
        }
    }
}

// MARK: - Subtitle look and language

@MainActor
final class SubtitlePrefs: ObservableObject {
    static let shared = SubtitlePrefs()
    private static let key = "subtitles.v1"

    @Published var settings: SubtitleSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(SubtitleSettings.self, from: data) {
            settings = s
        } else {
            settings = SubtitleSettings()
        }
    }

    func reset() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        settings = SubtitleSettings()
    }
}

// MARK: - Downloads

/// Saves films and episodes on the phone: asks his add-ons for links (the same ranking as the player), checks
/// them quickly, downloads the first one that answers with a video, and keeps a subtitle in his language beside it.
/// The download runs while the app is open (and a short while after it goes to the background); one cut off shows
/// as stopped and starts again with one tap.
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var list = DownloadList()
    private let file = Folder.root.appendingPathComponent("downloads.json")
    static let folder: URL = {
        var url = Folder.root.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var finders: [String: Task<Void, Never>] = [:]
    private var ticker: Timer?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 24 * 3600
        c.httpMaximumConnectionsPerHost = 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(DownloadList.self, from: data) {
            list = saved
            list.resetUnfinished()
        }
    }

    // MARK: reading

    func record(for key: PlaybackKey) -> DownloadList.Record? { list.record(for: key) }

    func fileURL(_ r: DownloadList.Record) -> URL? {
        guard let name = r.fileName else { return nil }
        let url = Self.folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func subtitleURL(_ r: DownloadList.Record) -> URL? {
        guard let name = r.subtitleFileName else { return nil }
        let url = Self.folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Play: from the phone when this film or episode is downloaded, otherwise from his add-ons.
    func playbackRequest(item: MediaItem, details: MediaDetails?, season: Int?, episode: Int?, episodeName: String?) -> PlaybackRequest {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = list.finished(for: key), let url = fileURL(r) {
            let stream = AddonStream(url: url, name: "", title: item.title, addonID: "qbb2.download", addonName: L("التنزيلات"))
            var req = PlaybackRequest(item: item, details: details, season: season, episode: episode, episodeName: episodeName, direct: stream)
            if let sub = subtitleURL(r) {
                req.localSubtitle = AddonSubtitle(url: sub, lang: r.subtitleLanguage ?? "", addonID: "qbb2.download", addonName: L("التنزيلات"))
            }
            return req
        }
        return PlaybackRequest(item: item, details: details, season: season, episode: episode, episodeName: episodeName)
    }

    /// Bytes the downloads take, and what the phone has left.
    var usedBytes: Int64 { list.items.filter { $0.state == .done }.reduce(0) { $0 + $1.written } }

    var freeBytes: Int64? {
        let values = try? Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: starting and stopping

    /// Starts (or starts again) the download of one film or episode. Calls `failed` when no link could be saved
    /// (the button then shakes; nothing is written on screen).
    func start(item: MediaItem, season: Int?, episode: Int?, episodeName: String?,
               addons: [InstalledAddon], tmdb: TMDBClient, failed: @escaping () -> Void) {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = list.record(for: key), r.state == .done || r.state == .downloading || r.state == .finding { return }
        var copy = list
        let id = copy.add(item: item, season: season, episode: episode, episodeName: episodeName)
        copy.restart(id)
        list = copy
        save()
        finders[id]?.cancel()
        finders[id] = Task { [weak self] in
            guard let self else { return }
            let found = await Self.findLink(item: item, season: season, episode: episode, addons: addons, tmdb: tmdb)
            guard !Task.isCancelled, self.list.record(id) != nil else { return }
            guard let found else {
                self.list.remove(id)
                self.save()
                failed()
                return
            }
            if let sub = found.subtitle { await self.saveSubtitle(id: id, sub) }
            guard !Task.isCancelled, self.list.record(id) != nil else { return }
            self.download(id: id, url: found.url, ext: found.ext)
        }
    }

    /// Stops a download and forgets it (its part of the file is deleted).
    func cancel(_ id: String) { remove(id) }

    func retry(_ r: DownloadList.Record, addons: [InstalledAddon], tmdb: TMDBClient, failed: @escaping () -> Void) {
        start(item: r.item, season: r.season, episode: r.episode, episodeName: r.episodeName, addons: addons, tmdb: tmdb, failed: failed)
    }

    func remove(_ id: String) {
        finders[id]?.cancel()
        finders[id] = nil
        tasks[id]?.cancel()
        tasks[id] = nil
        if let r = list.record(id) {
            for name in [r.fileName, r.subtitleFileName].compactMap({ $0 }) {
                try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name))
            }
        }
        var copy = list
        copy.remove(id)
        list = copy
        save()
        updateTicker()
    }

    func removeAll() {
        for id in list.items.map(\.id) { remove(id) }
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    }

    // MARK: the download itself

    private func download(id: String, url: URL, ext: String) {
        let name = "\(id).\(ext)"
        let dest = Self.folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        var copy = list
        copy.started(id, fileName: name)
        list = copy
        save()
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let task = session.downloadTask(with: request) { [weak self] temp, response, error in
            // Runs off the main thread: the file is moved here, before the system deletes the temporary copy.
            var bytes: Int64 = -1
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if let temp, error == nil, (200..<300).contains(status) {
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.moveItem(at: temp, to: dest)) != nil {
                    let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
                    bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                }
            }
            let ok = bytes > 0
            let finalBytes = bytes
            Task { @MainActor in self?.finished(id: id, ok: ok, bytes: finalBytes) }
        }
        tasks[id] = task
        task.resume()
        beginBackgroundTime()
        updateTicker()
    }

    private func finished(id: String, ok: Bool, bytes: Int64) {
        tasks[id] = nil
        guard list.record(id) != nil else { updateTicker(); return }
        var copy = list
        if ok { copy.finish(id, bytes: bytes) } else { copy.stop(id) }
        list = copy
        save()
        if ok { Haptics.success() }
        updateTicker()
    }

    /// Progress is read twice a second from the running tasks (no per-byte callbacks on the main thread).
    private func updateTicker() {
        if tasks.isEmpty {
            ticker?.invalidate()
            ticker = nil
            endBackgroundTime()
            return
        }
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        var copy = list
        for (id, task) in tasks {
            copy.progress(id, written: task.countOfBytesReceived, total: task.countOfBytesExpectedToReceive)
        }
        if copy != list { list = copy }
    }

    private func beginBackgroundTime() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "qbb2.downloads") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
        save()
    }

    private func save() {
        let snapshot = list
        let file = self.file
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
    }

    private func saveSubtitle(id: String, _ sub: AddonSubtitle) async {
        guard let result = try? await URLSession.shared.data(from: sub.url), !result.0.isEmpty else { return }
        let data = result.0
        let name = "\(id).sub"
        let dest = Self.folder.appendingPathComponent(name)
        guard (try? data.write(to: dest, options: .atomic)) != nil else { return }
        var copy = list
        copy.subtitle(id, fileName: name, language: sub.languageCode ?? sub.lang)
        list = copy
        save()
    }

    // MARK: finding a link that can be saved

    private struct Found {
        let url: URL
        let ext: String
        let subtitle: AddonSubtitle?
    }

    private static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 6
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static func findLink(item: MediaItem, season: Int?, episode: Int?, addons: [InstalledAddon], tmdb: TMDBClient) async -> Found? {
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        var jobs: [(InstalledAddon, String)] = []
        for a in addons {
            if let imdb {
                let sid = StremioID.make(imdb: imdb, season: season, episode: episode)
                if a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)); continue }
            }
            let tid = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: season, episode: episode)
            if a.manifest.supportsStream(type: type, id: tid), a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                jobs.append((a, tid))
            }
        }
        let client = PlaybackServices.addonClient
        var streams: [AddonStream] = []
        await withTaskGroup(of: [AddonStream].self) { group in
            for (addon, sid) in jobs {
                group.addTask { (try? await client.streams(addon, type: type, id: sid, timeout: 12)) ?? [] }
            }
            for await s in group { streams += s }
        }
        // A subtitle in his language, saved beside the film (only when he wants subtitles at all).
        var subtitle: AddonSubtitle?
        let preferred = SubtitlePrefs.shared.settings.language
        if let imdb, preferred != "off" {
            let sid = StremioID.make(imdb: imdb, season: season, episode: episode)
            let subAddons = addons.filter { $0.manifest.supportsSubtitles(type: type, id: sid) }
            var subs: [AddonSubtitle] = []
            await withTaskGroup(of: [AddonSubtitle].self) { group in
                for a in subAddons { group.addTask { (try? await client.subtitles(a, type: type, id: sid)) ?? [] } }
                for await list in group { subs += list }
            }
            subtitle = subs.first { $0.languageCode == preferred }
        }
        for s in StreamRanker.rank(streams, original: item.originalLanguage).prefix(10) {
            if LinkCheck.expired(s.url) { continue }
            var req = URLRequest(url: s.url, timeoutInterval: 5)
            req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            var status: Int?
            var ctype: String?
            if let result = try? await probeSession.bytes(for: req) {
                let resp = result.1 as? HTTPURLResponse
                status = resp?.statusCode
                ctype = resp?.value(forHTTPHeaderField: "Content-Type")
                result.0.task.cancel()
            }
            if LinkCheck.verdict(status: status, contentType: ctype) == .alive {
                return Found(url: s.url, ext: DownloadFile.ext(url: s.url, contentType: ctype), subtitle: subtitle)
            }
        }
        return nil
    }
}
