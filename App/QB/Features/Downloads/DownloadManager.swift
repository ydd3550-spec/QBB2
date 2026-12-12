import SwiftUI
import UIKit
import Network
import QBKit

// QBB2-10: downloads that do not fail or stall.
//
// What was wrong before (QBB2-9/10): the files came over a normal URLSession kept alive by a ~30 s background task,
// so leaving the app or locking the phone cut every download; a cut-off kept nothing (resume data was only saved on
// pause) and was never tried again; after a relaunch everything showed as stopped and started from byte 0; the bar
// read the system's per-try counters, so a continue jumped back to 0%; a host without Content-Length showed
// "downloading..." with no number forever; a 404/HTML page could be saved as the film; the file was always named
// .mkv; and the subtitle (no time limit) was fetched before the film started, so "preparing" could hang.
//
// Now: one background URLSession (the system keeps downloading while the app is away or closed), every report
// through a delegate, resume data kept on every cut-off, automatic tries with growing waits (DownloadRetryPolicy),
// a meter that counts bytes across continues (DownloadMeter), a stall watchdog, a time limit on "preparing", and a
// relaunch that reattaches running downloads and continues the rest (DownloadList.reconcile).

/// Where downloads and their list live (same place as before, so saved films stay).
enum DownloadFolder {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("QBB2", isDirectory: true)
    }()

    static let url: URL = {
        var url = root.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    static let listFile = root.appendingPathComponent("downloads.json")

    static func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    /// Film files of one download with any extension (not its subtitle or resume point).
    static func filmFiles(of id: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { $0.hasPrefix(id + ".") && !$0.hasSuffix(".resume") && !$0.hasSuffix(".sub") }.map(file)
    }
}

/// QBB2-14: which network a path goes through, to notice Wi-Fi ↔ cellular while staying online.
enum DownloadNetworkKind: Equatable, Sendable {
    case wifi, cellular, wired, other
    init(_ p: NWPath) {
        if p.usesInterfaceType(.wifi) { self = .wifi }
        else if p.usesInterfaceType(.cellular) { self = .cellular }
        else if p.usesInterfaceType(.wiredEthernet) { self = .wired }
        else { self = .other }
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()
    nonisolated static let sessionID = "com.y.qbb2.downloads"

    @Published private(set) var list = DownloadList()

    static var folder: URL { DownloadFolder.url }

    /// The system's call when it woke the app for finished downloads; called once their reports are in.
    var backgroundEventsDone: (() -> Void)?

    private let policy = DownloadRetryPolicy.standard
    private let bridge = DownloadSessionBridge()
    private let session: URLSession
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var finders: [String: Task<Void, Never>] = [:]
    /// QBB2-13: the 45 s "preparing" timer of each link search (cancelled when the search ends) and its try's token.
    private var findWatch: [String: Task<Void, Never>] = [:]
    private var findTokens = AttemptTokens()
    private var retries: [String: Task<Void, Never>] = [:]
    private var stalls: [String: DownloadStall] = [:]
    /// Paused, waiting for the system's resume point; and the ones he tapped to continue meanwhile.
    private var pausing: Set<String> = []
    private var continueAfterPause: Set<String> = []
    private var restartsSeen: Set<Int> = []
    /// QBB2-46: downloads he tapped to go on (or picked a fresh link for): starting again from 0 is his choice
    /// there. Any other try never goes back to 0 after a real part of the film (it stops and says why).
    private var allowRestart: Set<String> = []
    /// QBB2-16: the subtitle files he picked for each running download and how each went (this launch only).
    private var subJobs: [String: DownloadSubtitles.Jobs] = [:]
    private var ticker: Timer?
    private var ticks = 0
    private var attached = false
    private let path = NWPathMonitor()
    private var online = true
    /// QBB2-14: the network in use when last online (nil before the first reading).
    private var networkKind: DownloadNetworkKind?

    private init() {
        let c: URLSessionConfiguration
        if Services.uiTest {
            // The UI tests download a small file while the app stays open: a plain session, same delegate code.
            c = .default
            c.waitsForConnectivity = true
        } else {
            c = .background(withIdentifier: Self.sessionID)
            c.isDiscretionary = false
            c.sessionSendsLaunchEvents = true
        }
        c.allowsCellularAccess = true
        c.allowsExpensiveNetworkAccess = true
        c.allowsConstrainedNetworkAccess = true
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 3 * 24 * 3600
        c.httpMaximumConnectionsPerHost = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "qbb2.downloads"
        session = URLSession(configuration: c, delegate: bridge, delegateQueue: queue)

        if let data = try? Data(contentsOf: DownloadFolder.listFile),
           let saved = try? JSONDecoder().decode(DownloadList.self, from: data) {
            list = saved
        }
        attach()
        watchNetwork()
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DownloadManager.shared.saveNow() }
        }
        center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DownloadManager.shared.saveNow() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DownloadManager.shared.wakeWaiting() }
        }
        // QBB2-25: battery/Wi-Fi holds, smart download, temp sweep (after this object exists).
        Task { @MainActor in DownloadAutomation.shared.start() }
    }

    // MARK: reading

    func record(for key: PlaybackKey) -> DownloadList.Record? { list.record(for: key) }

    func fileURL(_ r: DownloadList.Record) -> URL? {
        guard let name = r.fileName else { return nil }
        let url = DownloadFolder.file(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func subtitleURL(_ r: DownloadList.Record) -> URL? {
        guard let name = r.subtitleFileName else { return nil }
        let url = DownloadFolder.file(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// QBB2-16: every subtitle file saved with this download that is on the phone (the one older versions saved,
    /// then his picks), for the player's subtitle list.
    func subtitleFiles(_ r: DownloadList.Record) -> [AddonSubtitle] {
        r.allSubtitles.compactMap { s in
            let url = DownloadFolder.file(s.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return AddonSubtitle(url: url, lang: s.language, addonID: "qbb2.download", addonName: s.label ?? L("التنزيلات"))
        }
    }

    /// Play: from the phone when this film or episode is downloaded, otherwise from his add-ons.
    func playbackRequest(item: MediaItem, details: MediaDetails?, season: Int?, episode: Int?, episodeName: String?) -> PlaybackRequest {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = list.finished(for: key), let url = fileURL(r) {
            let stream = AddonStream(url: url, name: "", title: item.title, addonID: "qbb2.download", addonName: L("التنزيلات"))
            var req = PlaybackRequest(item: item, details: details, season: season, episode: episode, episodeName: episodeName, direct: stream)
            req.localSubtitles = subtitleFiles(r)
            return req
        }
        return PlaybackRequest(item: item, details: details, season: season, episode: episode, episodeName: episodeName)
    }

    /// Bytes the downloads take, and what the phone has left.
    var usedBytes: Int64 { list.items.filter { $0.state == .done }.reduce(0) { $0 + $1.written } }

    var freeBytes: Int64? {
        let values = try? DownloadFolder.url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: starting

    /// Starts (or starts again) the download of one film or episode, finding the link itself. Calls `failed` when
    /// no link could be saved (the button then shakes; nothing is written on screen).
    func start(item: MediaItem, season: Int?, episode: Int?, episodeName: String?,
               addons: [InstalledAddon], tmdb: TMDBClient, failed: @escaping () -> Void) {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = list.record(for: key), r.state == .done || r.state == .downloading || r.state == .finding { return }
        DownloadAutomation.shared.askNoticeOnce()
        var copy = list
        let id = copy.add(item: item, season: season, episode: episode, episodeName: episodeName)
        copy.restart(id)
        copy.resetAttempts(id)
        list = copy
        save()
        finders[id]?.cancel()
        let finder = Task { [weak self] in
            let found = await Self.findLink(item: item, season: season, episode: episode, addons: addons, tmdb: tmdb)
            guard let self, !Task.isCancelled, self.list.record(id)?.state == .finding else { return }
            self.finders[id] = nil
            guard let found else {
                self.drop(id)
                failed()
                return
            }
            var copy = self.list
            copy.choose(id, source: found.url, headers: [:], label: nil)
            self.list = copy
            self.begin(id, ext: found.ext, sizeHint: nil)
        }
        finders[id] = finder
        watchFinding(id, failed: failed)
    }

    /// Starts the download of the file he picked (item 11): no automatic choice. QBB2-16: only the subtitle files he
    /// picked in the download sheet are saved with it (none picked: the film only); they never hold the film back.
    func start(item: MediaItem, season: Int?, episode: Int?, episodeName: String?, row: SourceRow, subtitles: [AddonSubtitle] = []) {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = list.record(for: key), r.state == .done || r.state == .downloading { return }
        DownloadAutomation.shared.askNoticeOnce()
        if let r = list.record(for: key) { remove(r.id) }
        var copy = list
        let id = copy.add(item: item, season: season, episode: episode, episodeName: episodeName)
        copy.restart(id)
        copy.choose(id, source: row.url, headers: row.stream.headers, label: Self.label(row))
        list = copy
        // The film starts at once; his picked subtitles come alongside (never hold the film at "preparing").
        begin(id, ext: DownloadFile.ext(url: row.url, contentType: nil), sizeHint: row.size)
        if !subtitles.isEmpty {
            subJobs[id] = DownloadSubtitles.Jobs(subtitles)
            for s in subtitles { Task { [weak self] in await self?.savePicked(id: id, s) } }
        }
    }

    /// "1080p · 2.1 GB · Torrentio" under the title.
    static func label(_ row: SourceRow) -> String {
        [row.qualityLabel, row.size.map { ByteSize.text($0) }, row.addonName].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Preparing" never hangs: a link search that has not answered in 45 s ends like one that found nothing.
    /// QBB2-13: the timer belongs to this search only: a search cancelled and started again within 45 s is never
    /// ended by the old search's timer.
    private func watchFinding(_ id: String, failed: @escaping () -> Void) {
        findWatch[id]?.cancel()
        let token = findTokens.next(id)
        findWatch[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, let self, self.findTokens.isCurrent(id, token) else { return }
            self.findWatch[id] = nil
            self.findTokens.end(id)
            guard self.list.record(id)?.state == .finding, self.tasks[id] == nil else { return }
            self.finders[id]?.cancel()
            self.finders[id] = nil
            self.drop(id)
            failed()
        }
    }

    private func stopFindWatch(_ id: String) {
        findWatch[id]?.cancel()
        findWatch[id] = nil
        findTokens.end(id)
    }

    /// No link: the row goes away (as before), with any part already saved.
    private func drop(_ id: String) {
        var copy = list
        copy.remove(id)
        list = copy
        save()
    }

    /// The source is known: start the file from byte 0.
    private func begin(_ id: String, ext: String, sizeHint: Int64?) {
        var copy = list
        copy.started(id, fileName: "\(id).\(ext)")
        copy.resetAttempts(id)
        copy.setResume(id, file: nil)
        if let sizeHint, sizeHint > 0 { copy.progress(id, written: 0, total: sizeHint) }
        list = copy
        deleteResume(id)
        run(id)
    }

    // MARK: pause, continue, retry, remove

    /// Pause (item 10): the bytes so far are kept and the download continues from there when the host allows it.
    func pause(_ id: String) {
        finders[id]?.cancel()
        finders[id] = nil
        stopFindWatch(id)
        cancelRetry(id)
        continueAfterPause.remove(id)
        guard let r = list.record(id) else { return }
        var copy = list
        copy.pause(id, resumeFile: r.resumeFileName)
        list = copy
        save()
        guard let task = tasks[id] else { updateTicker(); return }
        tasks[id] = nil   // its end report is ignored
        stalls[id] = nil
        pausing.insert(id)
        task.cancel(byProducingResumeData: { data in
            Task { @MainActor in
                let m = DownloadManager.shared
                m.pausing.remove(id)
                // QBB2-46: no new point (the host cannot continue): the old one is spent, never reused.
                if let data { m.keepResume(id, data) } else { m.dropResume(id) }
                m.save()
                if m.continueAfterPause.remove(id) != nil { m.run(id) }
                m.updateTicker()
            }
        })
        updateTicker()
    }

    /// Continue a paused or cut-off download from where it stopped (or the same file from the start when the host
    /// gave nothing to continue from).
    /// `userAsked`: his own tap (QBB2-46): when the host cannot continue, starting again from 0 is then his choice.
    func resume(_ id: String, userAsked: Bool = false) {
        guard let r = list.record(id), r.state != .done, tasks[id] == nil else { return }
        if userAsked { allowRestart.insert(id) }
        var copy = list
        copy.resetAttempts(id)
        copy.resume(id)
        list = copy
        save()
        if pausing.contains(id) { continueAfterPause.insert(id); return }
        run(id)
    }

    /// Stops a download and forgets it (its part of the file is deleted).
    func cancel(_ id: String) { remove(id) }

    func retry(_ r: DownloadList.Record, addons: [InstalledAddon], tmdb: TMDBClient, failed: @escaping () -> Void) {
        // QBB2-46: the link expired: a fresh link for the same file (else the same quality), never the dead one again.
        if r.problem == .linkExpired, r.source != nil, !addons.isEmpty {
            refreshLink(r, addons: addons, tmdb: tmdb, failed: failed)
            return
        }
        if r.source != nil || r.resumeFileName != nil { resume(r.id, userAsked: true); return }
        start(item: r.item, season: r.season, episode: r.episode, episodeName: r.episodeName, addons: addons, tmdb: tmdb, failed: failed)
    }

    func remove(_ id: String) {
        finders[id]?.cancel()
        finders[id] = nil
        stopFindWatch(id)
        cancelRetry(id)
        pausing.remove(id)
        continueAfterPause.remove(id)
        stalls[id] = nil
        subJobs[id] = nil
        allowRestart.remove(id)
        tasks[id]?.cancel()
        tasks[id] = nil
        if let r = list.record(id) {
            for name in [r.fileName, r.subtitleFileName, r.resumeFileName].compactMap({ $0 }) + r.allSubtitles.map(\.fileName) {
                try? FileManager.default.removeItem(at: DownloadFolder.file(name))
            }
        }
        for url in DownloadFolder.filmFiles(of: id) { try? FileManager.default.removeItem(at: url) }
        deleteResume(id)
        var copy = list
        copy.remove(id)
        list = copy
        save()
        updateTicker()
    }

    func removeAll() {
        for id in list.items.map(\.id) { remove(id) }
        session.getAllTasks { all in all.forEach { $0.cancel() } }
        try? FileManager.default.removeItem(at: DownloadFolder.url)
        try? FileManager.default.createDirectory(at: DownloadFolder.url, withIntermediateDirectories: true)
    }

    // MARK: the download itself

    /// Runs one try: from the saved resume point when there is one, else the link from byte 0.
    private func run(_ id: String) {
        guard let r = list.record(id), r.state != .done, r.state != .paused, tasks[id] == nil, !pausing.contains(id) else { return }
        cancelRetry(id)
        // QBB2-25: Wi-Fi only on cellular, or low battery: held (continued by itself when that ends).
        if DownloadAutomation.shared.hold != nil {
            DownloadAutomation.shared.evaluate()
            if DownloadAutomation.shared.hold != nil { return }
        }
        // Not enough room for the rest of the file: stop now rather than fail at 99%.
        if r.total > 0, let free = freeBytes, free < r.total - r.written + 100_000_000 {
            var copy = list
            copy.stop(id, problem: .noSpace)
            list = copy
            save()
            return
        }
        var saved: Data?
        if let name = r.resumeFileName, let data = try? Data(contentsOf: DownloadFolder.file(name)), !data.isEmpty { saved = data }
        // QBB2-46: the saved point already holds the whole file (the last answer was lost at "99%"): it is moved into
        // place now. Before, the continue asked for bytes past the end, got 416, and the film started again from 0.
        if let saved, let info = DownloadResumeData(saved),
           DownloadComplete.alreadyWhole(resumeBytes: info.bytes, total: r.total), adoptWhole(id, info: info) {
            return
        }
        // QBB2-46: nothing to continue from after a real part of the film: never back to 0 by itself. It stops with
        // the reason; his tap (allowRestart) starts it again.
        if saved == nil, !allowRestart.contains(id), !DownloadRestart.allowedSilently(written: r.written, total: r.total) {
            var copy = list
            copy.stop(id, problem: .cantContinue)
            list = copy
            save()
            updateTicker()
            return
        }
        var made: URLSessionDownloadTask?
        var resumed = false
        if let saved {
            made = session.downloadTask(withResumeData: saved)
            resumed = true
        } else if let url = r.source {
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            for (k, v) in r.sourceHeaders ?? [:] { request.setValue(v, forHTTPHeaderField: k) }
            made = session.downloadTask(with: request)
        }
        guard let task = made else {
            var copy = list
            copy.stop(id, problem: .failed)
            list = copy
            save()
            return
        }
        task.taskDescription = id
        var copy = list
        if copy.record(id)?.state != .downloading { copy.resume(id) }
        if !resumed { copy.progress(id, written: 0, total: r.total, restart: true) }
        list = copy
        bridge.begin(task.taskIdentifier, already: resumed ? r.written : 0, total: r.total, fromSavedPoint: resumed,
                     headers: r.sourceHeaders ?? [:])
        tasks[id] = task
        stalls[id] = DownloadStall()
        task.resume()
        save()
        updateTicker()
    }

    /// One try ended (reported by the bridge on the main thread).
    /// `fromSavedPoint`/`bytesThisTry`: whether this try continued a saved point and how much it received (a try
    /// that received bytes and left no new point has spent the old one).
    fileprivate func ended(taskID: Int, id: String, result: DownloadSessionBridge.Result, resumeData: Data?,
                           fromSavedPoint: Bool = false, bytesThisTry: Int64 = 0) {
        guard let task = tasks[id], task.taskIdentifier == taskID else {
            // A try that is no longer the current one (paused, removed, or from before a relaunch). Its resume
            // point is still worth keeping when nothing else is running for that download.
            if let resumeData, tasks[id] == nil, let r = list.record(id), r.state != .done {
                keepResume(id, resumeData)
                // QBB2-46: the point came late (after the relaunch already stopped it for having none): go on now.
                if r.state == .stopped, r.problem == .cantContinue {
                    var copy = list
                    copy.resume(id)
                    list = copy
                    run(id)
                }
                save()
            }
            // QBB2-13: the system finished it while the app was closed (or just as he paused): the file is already
            // moved into place and checked, so the download is done. Before, this was dropped, the relaunch
            // downloaded the film again from byte 0 and then deleted this copy.
            if case .saved(let fileName, let bytes) = result, tasks[id] == nil {
                var copy = list
                if copy.lateSaved(id, bytes: bytes, fileName: fileName) {
                    retrySubtitles(id)
                    finders[id]?.cancel()
                    finders[id] = nil
                    cancelRetry(id)
                    continueAfterPause.remove(id)
                    deleteResume(id)
                    list = copy
                    save()
                    updateTicker()
                    if let r = list.record(id) { DownloadAutomation.shared.finished(r) }
                }
            }
            return
        }
        tasks[id] = nil
        stalls[id] = nil
        restartsSeen.remove(taskID)
        guard list.record(id) != nil else { updateTicker(); return }
        switch result {
        case .saved(let fileName, let bytes):
            allowRestart.remove(id)
            deleteResume(id)
            var copy = list
            copy.finish(id, bytes: bytes, fileName: fileName)
            list = copy
            save()
            Haptics.success()
            if let r = list.record(id) { DownloadAutomation.shared.finished(r) }
            retrySubtitles(id)
        case .failed(let failure):
            if let resumeData {
                keepResume(id, resumeData)
            } else if fromSavedPoint && bytesThisTry > 0 {
                // QBB2-46: the old point was used up by this try (its partial file moved on): never tried again.
                dropResume(id)
            }
            // QBB2-46: the final (debrid) link expired: the same point continues from the add-on's own link, which
            // hands out a fresh final link. Before, the dead link was asked again and again, then it stopped for good.
            if failure == .refused, let r = list.record(id), let name = r.resumeFileName,
               let data = try? Data(contentsOf: DownloadFolder.file(name)),
               let fixed = DownloadResumeData.pointedAtOriginal(data, originalURL: r.source) {
                try? fixed.write(to: DownloadFolder.file(name), options: .atomic)
            }
            if DownloadRetryPolicy.dropsResumePoint(failure) {
                deleteResume(id)
                var copy = list
                copy.setResume(id, file: nil)
                list = copy
            }
            var copy = list
            let attempt = copy.tried(id)
            list = copy
            if let wait = policy.delay(failure: failure, attempt: attempt, jitter: Double.random(in: 0...1)) {
                scheduleRetry(id, after: wait)
            } else {
                // Shown as stopped with the reason: one tap continues (from the saved point when there is one), or
                // finds a fresh link when this one expired.
                var copy = list
                copy.stop(id, problem: DownloadProblem(failure))
                list = copy
            }
            save()
        }
        updateTicker()
    }

    private func scheduleRetry(_ id: String, after seconds: TimeInterval) {
        cancelRetry(id)
        retries[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.2, seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.retries[id] = nil
            guard self.list.record(id)?.state == .downloading else { return }
            self.run(id)
        }
    }

    private func cancelRetry(_ id: String) {
        retries[id]?.cancel()
        retries[id] = nil
    }

    /// Back online, or back in the app: downloads waiting for their next try go now.
    private func wakeWaiting() {
        // QBB2-46: the time away never counts toward "stuck".
        for k in Array(stalls.keys) { stalls[k]?.reset() }
        guard attached else { return }
        for r in list.items where r.state == .downloading && tasks[r.id] == nil && !pausing.contains(r.id) {
            run(r.id)
        }
    }

    private func keepResume(_ id: String, _ data: Data) {
        let name = "\(id).resume"
        guard (try? data.write(to: DownloadFolder.file(name), options: .atomic)) != nil else { return }
        var copy = list
        copy.setResume(id, file: name)
        list = copy
    }

    private func deleteResume(_ id: String) {
        try? FileManager.default.removeItem(at: DownloadFolder.file("\(id).resume"))
    }

    /// QBB2-46: a spent resume point is forgotten (file and record), so it is never tried again.
    private func dropResume(_ id: String) {
        deleteResume(id)
        guard list.record(id)?.resumeFileName != nil else { return }
        var copy = list
        copy.setResume(id, file: nil)
        list = copy
    }

    /// QBB2-46: the saved point already holds every byte: its partial file (kept by the system in this app's own
    /// folders) is checked and moved into place, and the download is done. False when it cannot be found or checked
    /// (then the download simply continues).
    private func adoptWhole(_ id: String, info: DownloadResumeData) -> Bool {
        guard let name = info.tempFileName, let r = list.record(id) else { return false }
        let fm = FileManager.default
        var folders = [URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let base = caches.appendingPathComponent("com.apple.nsurlsessiond/Downloads", isDirectory: true)
            if let bundle = Bundle.main.bundleIdentifier { folders.append(base.appendingPathComponent(bundle, isDirectory: true)) }
            folders.append(base)
        }
        for folder in folders {
            let url = folder.appendingPathComponent(name)
            let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0, size >= info.bytes else { continue }
            let head = (try? FileHandle(forReadingFrom: url)).flatMap { h -> Data? in
                defer { try? h.close() }
                return try? h.read(upToCount: 512)
            } ?? Data()
            guard !DownloadFile.looksLikeWebPage(head), !DownloadFile.looksLikePlaylist(head) else { return false }
            let fileName = r.fileName ?? "\(id).mkv"
            let dest = DownloadFolder.file(fileName)
            for old in DownloadFolder.filmFiles(of: id) { try? fm.removeItem(at: old) }
            guard (try? fm.moveItem(at: url, to: dest)) != nil else { return false }
            deleteResume(id)
            allowRestart.remove(id)
            var copy = list
            copy.finish(id, bytes: size, fileName: fileName)
            list = copy
            save()
            Haptics.success()
            if let done = list.record(id) { DownloadAutomation.shared.finished(done) }
            retrySubtitles(id)
            updateTicker()
            return true
        }
        return false
    }

    /// QBB2-46: his tap on a download whose link expired: his add-ons are asked again and the same file (else the
    /// same quality) continues. The add-on's link unchanged: from the saved point. A new link: from 0 (his tap).
    /// None found: it stays stopped with the same reason (and the button shakes).
    private func refreshLink(_ r: DownloadList.Record, addons: [InstalledAddon], tmdb: TMDBClient, failed: @escaping () -> Void) {
        let id = r.id
        guard tasks[id] == nil, !pausing.contains(id) else { return }
        finders[id]?.cancel()
        cancelRetry(id)
        var copy = list
        copy.refinding(id)
        copy.resetAttempts(id)
        list = copy
        save()
        let oldName = r.source?.lastPathComponent
        let oldQuality = DownloadLinkRefresh.quality(fromLabel: r.sourceLabel)
        finders[id] = Task { [weak self] in
            let rows = await Self.sources(item: r.item, season: r.season, episode: r.episode, addons: addons, tmdb: tmdb)
            guard let self, !Task.isCancelled, self.list.record(id)?.state == .finding else { return }
            self.finders[id] = nil
            let candidates = rows.map {
                DownloadLinkRefresh.Candidate(fileName: $0.stream.fileName ?? $0.url.lastPathComponent, quality: $0.qualityLabel)
            }
            guard let i = DownloadLinkRefresh.pick(candidates, oldFileName: oldName, oldQuality: oldQuality) else {
                var copy = self.list
                copy.stop(id, problem: .linkExpired)
                self.list = copy
                self.save()
                failed()
                return
            }
            let row = rows[i]
            var copy = self.list
            copy.choose(id, source: row.url, headers: row.stream.headers, label: Self.label(row))
            self.list = copy
            self.allowRestart.insert(id)
            if row.url == r.source, let name = r.resumeFileName,
               let data = try? Data(contentsOf: DownloadFolder.file(name)), !data.isEmpty {
                if let fixed = DownloadResumeData.pointedAtOriginal(data, originalURL: row.url) {
                    try? fixed.write(to: DownloadFolder.file(name), options: .atomic)
                }
                copy = self.list
                copy.resume(id)
                self.list = copy
                self.save()
                self.run(id)
            } else {
                self.begin(id, ext: DownloadFile.ext(url: row.url, contentType: nil), sizeHint: row.size)
            }
        }
    }

    // MARK: after a relaunch

    /// Picks up the downloads the system kept running while the app was closed, then continues the ones that were
    /// cut off (a short wait first, so the system's reports about the closed app's downloads arrive and their
    /// resume points are saved).
    private func attach() {
        session.getAllTasks { all in
            let running = all.compactMap { t -> (String, URLSessionDownloadTask)? in
                guard let d = t as? URLSessionDownloadTask, let id = d.taskDescription,
                      d.state == .running || d.state == .suspended else { return nil }
                return (id, d)
            }
            Task { @MainActor in
                let m = DownloadManager.shared
                var live = Set<String>()
                for (id, task) in running {
                    guard let r = m.list.record(id), r.state != .done, r.state != .paused, m.tasks[id] == nil else {
                        if m.tasks[id] !== task { task.cancel() }
                        continue
                    }
                    m.tasks[id] = task
                    m.stalls[id] = DownloadStall()
                    m.bridge.begin(task.taskIdentifier, already: r.written, total: r.total, fromSavedPoint: false,
                                   headers: r.sourceHeaders ?? [:])
                    if task.state == .suspended { task.resume() }
                    live.insert(id)
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                // Started again by him meanwhile: those are running now too.
                live.formUnion(m.tasks.keys)
                var copy = m.list
                let again = copy.reconcile(live: live)
                m.list = copy
                m.attached = true
                m.save()
                for id in again { m.run(id) }
                m.updateTicker()
            }
        }
    }

    private func watchNetwork() {
        path.pathUpdateHandler = { p in
            let ok = p.status == .satisfied
            let kind = DownloadNetworkKind(p)
            Task { @MainActor in
                let m = DownloadManager.shared
                let was = m.online
                let wasKind = m.networkKind
                m.online = ok
                if ok { m.networkKind = kind }
                if ok && !was { m.wakeWaiting() }
                // QBB2-14: Wi-Fi to cellular (or back) while online: a download waiting out its retry back-off (up to
                // ~72 s) goes now on the new network, the same as coming back online. Running downloads are left
                // alone (the system session carries them over; cutting them could lose progress on hosts without
                // resume).
                else if ok, was, let wasKind, wasKind != kind { m.wakeWaiting() }
            }
        }
        path.start(queue: DispatchQueue(label: "qbb2.downloads.path"))
    }

    // MARK: progress

    /// Progress is read twice a second from the bridge's meters (no per-byte work on the main thread).
    private func updateTicker() {
        let busy = !tasks.isEmpty || !retries.isEmpty
        if !busy {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { DownloadManager.shared.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        let meters = bridge.snapshot()
        var copy = list
        let now = Date()
        let active = UIApplication.shared.applicationState == .active
        var stuck: [String] = []
        var cantGoOn: [String] = []
        for (id, task) in tasks {
            guard let m = meters[task.taskIdentifier] else { continue }
            let restart = m.restarted && !restartsSeen.contains(task.taskIdentifier)
            if restart { restartsSeen.insert(task.taskIdentifier) }
            // QBB2-46: the host would not continue and began the file again: after a real part of the film that is
            // never done quietly. It stops with the reason; his tap starts it again.
            if restart, !allowRestart.contains(id), let before = copy.record(id),
               !DownloadRestart.allowedSilently(written: before.written, total: before.total) {
                cantGoOn.append(id)
                continue
            }
            copy.progress(id, written: m.written, total: m.total, restart: restart)
            // Stuck: running, the app open, and not one new byte for a while: cut it and continue (keeps bytes).
            if active, task.state == .running, online, var s = stalls[id] {
                if s.observe(bytes: m.written, at: now) { stuck.append(id) }
                stalls[id] = s
            }
        }
        for id in cantGoOn {
            tasks[id]?.cancel()
            tasks[id] = nil
            stalls[id] = nil
            copy.stop(id, problem: .cantContinue)
            copy.setResume(id, file: nil)
            deleteResume(id)
        }
        if copy != list { list = copy }
        if !cantGoOn.isEmpty { save(); updateTicker() }
        for id in stuck { unstick(id) }
        ticks += 1
        if ticks % 10 == 0 { save() }
    }

    private func unstick(_ id: String) {
        guard let task = tasks[id] else { return }
        tasks[id] = nil
        stalls[id] = nil
        pausing.insert(id)
        task.cancel(byProducingResumeData: { data in
            Task { @MainActor in
                let m = DownloadManager.shared
                m.pausing.remove(id)
                if let data { m.keepResume(id, data) } else { m.dropResume(id) }
                guard m.list.record(id)?.state == .downloading else { m.save(); return }
                var copy = m.list
                let attempt = copy.tried(id)
                m.list = copy
                if let wait = m.policy.delay(failure: .network, attempt: attempt) {
                    m.scheduleRetry(id, after: min(wait, 2))
                } else {
                    copy = m.list
                    copy.stop(id)
                    m.list = copy
                }
                m.save()
                m.updateTicker()
            }
        })
    }

    /// Audit fix 3: the list is copied here and encoded + written on the writer's own queue (never on the main
    /// thread); quick saves in a row write only the newest list, in order.
    private let listWriter = OrderedFileWriter(url: DownloadFolder.listFile, label: "qb.downloads.list")

    private func save() {
        listWriter.write(encoding: list)
    }

    /// Going to the background or being closed: the newest list is on disk before this returns.
    private func saveNow() {
        save()
        listWriter.flush()
    }

    // MARK: subtitles

    private static let smallSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 25
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// QBB2-16: one subtitle file he picked, saved beside the film under its own name. A SubSource file comes from
    /// the phone when the player fetched it before, else from SubSource once (unzipped; his own key, counted in the
    /// daily ceiling); any other file is read from its link.
    private func savePicked(id: String, _ sub: AddonSubtitle) async {
        guard let r = list.record(id), let n = subJobs[id]?.number(sub.url) else { return }
        let lang = sub.languageCode ?? "und"
        var data: Data?
        var name: String?
        if sub.url.scheme == SubSource.scheme, let p = SubSource.parse(sub.url) {
            let cache = SubtitleProviderStore.cache
            let folder = cache.folder(kind: r.item.kind, tmdb: r.item.tmdbID, season: r.season, episode: r.episode)
            if let saved = cache.savedFile("\(p.id)", provider: SubSource.providerID, lang: lang, in: folder) {
                data = try? Data(contentsOf: saved)
                name = saved.lastPathComponent
            } else if let client = SubtitleProviderStore.shared.subsource, SubtitleProviderStore.shared.takeDownload(),
                      let file = await QBLog.attempt("downloads", "client.fetchText", { try await client.fetchText(sub.url) }) {
                let ext = (file.name as NSString).pathExtension.lowercased()
                cache.saveFile(file.data, id: "\(p.id)", provider: SubSource.providerID, lang: lang, ext: ext, in: folder)
                data = file.data
                name = file.name
            }
        } else if let result = try? await Self.smallSession.data(from: sub.url),
                  (result.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
            data = result.0
            name = (result.1 as? HTTPURLResponse)?.suggestedFilename
        }
        guard list.record(id) != nil, subJobs[id] != nil else { return }
        let fileName = DownloadSubtitles.fileName(downloadID: id, number: n, ext: DownloadSubtitles.ext(name: name, url: sub.url))
        guard let data, !data.isEmpty, !DownloadFile.looksLikeWebPage(data.prefix(512)),
              (try? data.write(to: DownloadFolder.file(fileName), options: .atomic)) != nil else {
            subJobs[id]?.failed(sub.url)
            // The film already finished meanwhile: its one more try is now (a second failure is the last).
            if list.record(id)?.state == .done { retrySubtitles(id) }
            return
        }
        subJobs[id]?.saved(sub.url)
        var copy = list
        copy.addSubtitle(id, SavedSubtitle(fileName: fileName, language: lang, label: sub.addonName))
        list = copy
        save()
        if subJobs[id]?.allSettled == true { subJobs[id] = nil }
    }

    /// The film finished: a picked subtitle that failed gets its one more try.
    private func retrySubtitles(_ id: String) {
        guard let jobs = subJobs[id] else { return }
        let again = jobs.retryOnce
        if again.isEmpty {
            if jobs.allSettled { subJobs[id] = nil }
            return
        }
        for s in again {
            subJobs[id]?.retrying(s.url)
            Task { [weak self] in await self?.savePicked(id: id, s) }
        }
    }

    // MARK: finding a link that can be saved

    /// The sources of one film or episode for the download list: his add-ons asked at once (each with its own
    /// time limit), links known dead left out, grouped and ranked like the player's.
    static func sources(item: MediaItem, season: Int?, episode: Int?, addons: [InstalledAddon], tmdb: TMDBClient) async -> [SourceRow] {
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        var jobs: [(InstalledAddon, String)] = []
        for a in addons where a.manifest.hasStreams {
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
                group.addTask { (await QBLog.attempt("downloads", "client.streams", { try await client.streams(addon, type: type, id: sid, timeout: 12) })) ?? [] }
            }
            for await s in group { streams += s }
        }
        // QBB2-46: a streaming playlist (HLS/DASH) cannot be saved as one file: never offered for download.
        let rows = SourceList.rows(streams.filter { !DownloadFile.isPlaylistLink($0.url) },
                                   original: PlaybackPrefs.shared.audio.target(original: item.originalLanguage))
        // Quick checks in parallel (a web page or a refused link is left out of the list).
        var dead = Set<URL>()
        await withTaskGroup(of: (URL, Bool).self) { group in
            for r in rows.prefix(24) {
                let url = r.url
                let headers = r.stream.headers
                group.addTask {
                    if LinkCheck.expired(url) { return (url, true) }
                    // QBB2-13: the first 1 KB is read by the same request: a page with a video-looking type is left out.
                    let h = await LinkCheck.readHead(url: url, headers: headers, session: Self.probeSession, timeout: 5)
                    guard h.status != nil else { return (url, false) }
                    return (url, LinkCheck.verdict(h, url: url) == .dead)
                }
            }
            for await (u, isDead) in group where isDead { dead.insert(u) }
        }
        return rows.filter { !dead.contains($0.url) }
    }

    /// QBB2-16: every subtitle file of one film or episode for the download sheet, in any language: SubSource's
    /// (his own key, all languages) first, then his subtitle add-ons', each file once. Listed only: nothing is
    /// downloaded until he picks it and starts the download.
    static func subtitleChoices(item: MediaItem, details: MediaDetails?, season: Int?, episode: Int?,
                                addons: [InstalledAddon], tmdb: TMDBClient) async -> [AddonSubtitle] {
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        var ids = [StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: season, episode: episode)]
        if let imdb { ids.insert(StremioID.make(imdb: imdb, season: season, episode: episode), at: 0) }
        let jobs: [(InstalledAddon, String)] = addons.compactMap { a in
            ids.first { a.manifest.supportsSubtitles(type: type, id: $0) }.map { (a, $0) }
        }
        let client = PlaybackServices.addonClient
        let subsource = SubtitleProviderStore.shared.subsource
        var names = [item.originalTitle]
        if item.title.range(of: "[A-Za-z]", options: .regularExpression) != nil { names.append(item.title) }
        let titles = names.filter { !$0.isEmpty }
        let year = item.year.flatMap { Int($0) }
        let kind = item.kind
        var absolute: Int?
        if let s = season, let e = episode, let seasons = details?.seasons, !seasons.isEmpty {
            absolute = seasons.filter { $0.number >= 1 && $0.number < s }.reduce(0) { $0 + $1.episodeCount } + e
        }
        let abs = absolute
        var fromSubSource: [AddonSubtitle] = []
        var fromAddons: [AddonSubtitle] = []
        await withTaskGroup(of: (Bool, [AddonSubtitle]).self) { group in
            if let subsource {
                group.addTask {
                    let found = try? await subsource.find(imdb: imdb, titles: titles, year: year, kind: kind, season: season,
                                                          episode: episode, absolute: abs, languages: [])
                    return (true, found ?? [])
                }
            }
            for (a, id) in jobs {
                group.addTask { (false, (await QBLog.attempt("downloads", "client.subtitles", { try await client.subtitles(a, type: type, id: id, timeout: 12) })) ?? []) }
            }
            for await (isSubSource, list) in group {
                if isSubSource { fromSubSource = list } else { fromAddons += list }
            }
        }
        return DownloadSubtitles.merge(subsource: fromSubSource, addons: fromAddons)
    }

    private struct Found {
        let url: URL
        let ext: String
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
                group.addTask { (await QBLog.attempt("downloads", "client.streams", { try await client.streams(addon, type: type, id: sid, timeout: 12) })) ?? [] }
            }
            for await s in group { streams += s }
        }
        // QBB2-16: no subtitle is saved by itself any more (only his picks in the download sheet).
        // QBB2-14: the ranked links are checked 5 at a time instead of one after another (10 slow links took up
        // to ~60 s, past the 45 s "preparing" limit). The answer is the same as before: the best-ranked live link,
        // never a lower one that answered sooner (OrderedProbe waits for the better-ranked checks still running).
        let ranked = Array(StreamRanker.rank(streams.filter { !DownloadFile.isPlaylistLink($0.url) },
                                             original: item.originalLanguage).prefix(10))
        let types = ProbeTypes()
        let pick = await OrderedProbe.firstPassing(count: ranked.count, limit: 5) { i in
            let url = ranked[i].url
            if Task.isCancelled || LinkCheck.expired(url) { return false }
            // QBB2-13: same single request, also reading the first 1 KB (a page with a video-looking type is skipped).
            let h = await LinkCheck.readHead(url: url, headers: [:], session: Self.probeSession, timeout: 5)
            guard LinkCheck.verdict(h, url: url) == .alive else { return false }
            types.set(i, h.contentType)
            return true
        }
        if Task.isCancelled { return nil }
        guard let i = pick else { return nil }
        let url = ranked[i].url
        return Found(url: url, ext: DownloadFile.ext(url: url, contentType: types.get(i)))
    }

    /// The content type each passing check saw (written from the checks running at once).
    private final class ProbeTypes: @unchecked Sendable {
        private let lock = NSLock()
        private var map: [Int: String] = [:]
        func set(_ i: Int, _ t: String?) { lock.lock(); map[i] = t; lock.unlock() }
        func get(_ i: Int) -> String? { lock.lock(); defer { lock.unlock() }; return map[i] }
    }
}

// MARK: - URLSession reports

/// Receives URLSession's reports on its own queue. Bytes are counted here (a meter per try, read by the manager
/// twice a second); the finished file is moved here before the system deletes it; each try's end goes to the
/// manager on the main thread.
final class DownloadSessionBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Result {
        case saved(fileName: String, bytes: Int64)
        case failed(DownloadFailure)
    }

    private let lock = NSLock()
    private var meters: [Int: DownloadMeter] = [:]
    private var fromSavedPoint: Set<Int> = []
    private var thisTry: [Int: Int64] = [:]
    private var headers: [Int: [String: String]] = [:]
    private var outcomes: [Int: Result] = [:]

    /// The manager registers each try it starts (bytes already on screen, the size known so far).
    func begin(_ taskID: Int, already: Int64, total: Int64, fromSavedPoint saved: Bool, headers h: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        if meters[taskID] == nil { meters[taskID] = DownloadMeter(already: already, total: total) }
        if saved { fromSavedPoint.insert(taskID) }
        if !h.isEmpty { headers[taskID] = h }
    }

    func snapshot() -> [Int: DownloadMeter] {
        lock.lock(); defer { lock.unlock() }
        return meters
    }

    private func forget(_ taskID: Int) {
        lock.lock(); defer { lock.unlock() }
        meters[taskID] = nil
        fromSavedPoint.remove(taskID)
        thisTry[taskID] = nil
        headers[taskID] = nil
        outcomes[taskID] = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didResumeAtOffset fileOffset: Int64,
                    expectedTotalBytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        var m = meters[downloadTask.taskIdentifier] ?? DownloadMeter()
        m.resumed(at: fileOffset, expected: expectedTotalBytes)
        meters[downloadTask.taskIdentifier] = m
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock(); defer { lock.unlock() }
        let id = downloadTask.taskIdentifier
        var m = meters[id] ?? DownloadMeter()
        m.wrote(bytesWritten, expectedToWrite: totalBytesExpectedToWrite, totalWritten: totalBytesWritten)
        meters[id] = m
        thisTry[id, default: 0] += bytesWritten
    }

    /// Redirects keep the headers the add-on asked for (some hosts check them on the final link too).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock()
        let h = headers[task.taskIdentifier] ?? [:]
        lock.unlock()
        var next = request
        for (k, v) in h where next.value(forHTTPHeaderField: k) == nil { next.setValue(v, forHTTPHeaderField: k) }
        // QBB2-46: a continue that goes through the add-on's link keeps asking for the rest only (and only of the
        // same file) on the fresh link it is sent to.
        for k in ["Range", "If-Range"] where next.value(forHTTPHeaderField: k) == nil {
            if let v = task.currentRequest?.value(forHTTPHeaderField: k) { next.setValue(v, forHTTPHeaderField: k) }
        }
        completionHandler(next)
    }

    /// The file is here (in a temporary place the system deletes when this returns): check it is a film and move it.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let taskID = downloadTask.taskIdentifier
        guard let id = downloadTask.taskDescription else { return }
        let response = downloadTask.response as? HTTPURLResponse
        let ctype = response?.value(forHTTPHeaderField: "Content-Type") ?? response?.mimeType
        var result: Result
        if let failure = DownloadFailure.classify(errorCode: nil, status: response?.statusCode, contentType: ctype) {
            result = .failed(failure)
        } else {
            let head = (try? FileHandle(forReadingFrom: location)).flatMap { h -> Data? in
                defer { try? h.close() }
                return try? h.read(upToCount: 512)
            } ?? Data()
            if DownloadFile.looksLikeWebPage(head) || DownloadFile.looksLikePlaylist(head) {
                result = .failed(.notVideo)
            } else {
                let ext = DownloadFile.ext(suggested: response?.suggestedFilename, finalURL: response?.url,
                                           contentType: ctype, original: downloadTask.originalRequest?.url)
                let name = "\(id).\(ext)"
                let dest = DownloadFolder.file(name)
                for old in DownloadFolder.filmFiles(of: id) { try? FileManager.default.removeItem(at: old) }
                do {
                    try FileManager.default.moveItem(at: location, to: dest)
                    let size = ((try? FileManager.default.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? 0
                    result = size > 0 ? .saved(fileName: name, bytes: size) : .failed(.other)
                } catch {
                    let ns = error as NSError
                    let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).map { $0.domain == NSPOSIXErrorDomain && $0.code == 28 } ?? false
                    result = .failed(posix ? .noSpace : .other)
                }
            }
        }
        lock.lock()
        outcomes[taskID] = result
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        guard let id = task.taskDescription else { forget(taskID); return }
        lock.lock()
        let outcome = outcomes[taskID]
        let saved = fromSavedPoint.contains(taskID)
        let bytes = thisTry[taskID] ?? 0
        lock.unlock()
        let ns = error as NSError?
        let resumeData = ns?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        var result: Result
        if let ns {
            let response = task.response as? HTTPURLResponse
            var failure = DownloadFailure.classify(errorCode: ns.code, posix: ns.domain == NSPOSIXErrorDomain,
                                                   status: response?.statusCode, contentType: nil,
                                                   resumedFromSavedPoint: saved, bytesThisTry: bytes,
                                                   gotNewResumePoint: resumeData != nil) ?? .other
            // Cancelled by the system, not by him (the app was swiped away, or the phone needed the room): it is
            // continued like a cut-off.
            if failure == .cancelled, ns.userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] != nil { failure = .network }
            result = .failed(failure)
        } else {
            result = outcome ?? .failed(.other)
        }
        forget(taskID)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DownloadManager.shared.ended(taskID: taskID, id: id, result: result, resumeData: resumeData,
                                             fromSavedPoint: saved, bytesThisTry: bytes)
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let done = DownloadManager.shared.backgroundEventsDone
                DownloadManager.shared.backgroundEventsDone = nil
                done?()
            }
        }
    }
}

// MARK: - Woken by the system

extension AppDelegate {
    /// The system finished downloads while the app was closed and woke it: the session is joined again (its
    /// reports save the files), then the system is told it may put the app back to sleep.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == DownloadManager.sessionID else { completionHandler(); return }
        MainActor.assumeIsolated { DownloadManager.shared.backgroundEventsDone = completionHandler }
    }
}
