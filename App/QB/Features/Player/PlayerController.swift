import SwiftUI
import UIKit
import MobileVLCKit
import QBKit

/// Plays one title with VLC. Every source decision happens on the preparing screen, through one owner
/// (SourceSwitchLock): ask his enabled add-ons, rank (original language first, dubbed dropped), then open the best
/// links one by one behind the screen until one shows pictures in the right language. Only then is the film shown.
/// After that the source never changes on its own, unless playback fully fails: then the next link is opened under
/// the current picture at the same second and swapped in when it plays.
@MainActor
final class PlayerController: ObservableObject {
    enum Phase: Equatable {
        case searching
        case checking
        case playing
        case noAddons
        case noMatch
        case failed
        /// Playback died after the reveal and no other source worked.
        case stopped
    }

    struct AudioTrack: Identifiable, Equatable {
        let id: Int32
        let name: String
    }

    /// A subtitle choice: off, one in the file, or a file from a subtitles add-on.
    struct SubtitleTrack: Identifiable, Equatable {
        enum Source: Equatable { case off, embedded(Int32), addon(URL) }
        let id: String
        let name: String
        /// The add-on it came from, or nil for the file's own.
        let from: String?
        let source: Source
        /// ISO 639-1 code when known ("ar").
        var lang: String? = nil
    }

    @Published private(set) var phase: Phase = .searching
    /// Add-ons that answered, in the order they answered.
    @Published private(set) var answered: [String] = []
    @Published private(set) var found = 0
    /// The source being opened now on the preparing screen (1, then 2...).
    @Published private(set) var sourceNumber = 1
    @Published private(set) var progress: Double = 0
    @Published private(set) var quality: Int?
    /// What he wants: playing or paused. Set only by his taps (and the reveal, the end of the film, a stop). The
    /// play/pause icon follows this alone, never the player's own state, so it never flips by itself while the
    /// film buffers.
    @Published private(set) var isPlaying = false
    /// Buffering, smoothed (short blips never show).
    @Published private(set) var buffering = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var audioTracks: [AudioTrack] = []
    @Published private(set) var currentAudio: Int32 = -1
    /// Subtitles: off first, then Arabic, then the rest (the file's own, then the add-ons').
    @Published private(set) var subtitles: [SubtitleTrack] = []
    @Published private(set) var currentSubtitle = "off"
    /// The add-on subtitle line for this second (drawn by the app with his size and style), nil when none.
    @Published private(set) var subtitleLine: String?
    /// Timing for this film (earlier / later); his size and style live in SubtitlePrefs.
    @Published private(set) var subtitleTiming = SubtitleSettings()
    /// The sources panel: batches of links, how many are shown, the one playing, the one being opened, the ones
    /// that did not play.
    @Published private(set) var batches: [[AddonStream]] = []
    @Published private(set) var shownBatches = 1
    @Published private(set) var currentURL: URL?
    @Published private(set) var switchingURL: URL?
    @Published private(set) var failedURLs: Set<URL> = []

    let request: PlaybackRequest
    /// Holds the video views (the playing one on top, a replacement under it during a swap).
    let container: UIView = {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }()

    private var player: VLCMediaPlayer?
    private var playerView: UIView?
    private var candidates: [AddonStream] = []
    private var current = -1
    private let lock: SourceSwitchLock
    private var token: SourceSwitchLock.Token
    /// Links gathered while the add-ons answer.
    private var collected: [AddonStream] = []
    private var task: Task<Void, Never>?
    private var ticker: Timer?
    private var lastSave = Date.distantPast
    private var ignoreTimeUntil = Date.distantPast
    private var recovering = false
    private var closed = false
    /// Add-on names in the order they answered (the sources panel starts with the first).
    private var addonOrder: [String] = []
    /// Subtitle files from subtitles add-ons, and the file's own tracks known before any of those was added.
    private var addonSubtitles: [AddonSubtitle] = []
    private var baseSubtitleIDs: Set<Int32>?
    private var subtitleTask: Task<Void, Never>?
    /// The add-on subtitle file on screen, its loading, and the 0.1 s clock that picks its line.
    private var timeline: SubtitleTimeline?
    private var timelineTask: Task<Void, Never>?
    private var subtitleClock: Timer?
    /// The subtitle in his language is turned on by itself once per film (he can turn it off).
    private var autoPicked = false
    /// The add-on answers (kept running after the start so later links still reach the sources panel).
    private var fetchTask: Task<Void, Never>?
    private var answeredCount = 0
    /// Which round of asking the add-ons this is (a retry starts a new one; late answers from an old one are ignored).
    private var round = 0
    private var addonsDone = false
    /// Quick checks of each link, and the links already opened.
    private var probes: [URL: Probe] = [:]
    private var tried: Set<URL> = []
    /// True once a link is on screen: the order of the links is then fixed.
    private var installed = false
    /// The loading ring follows the film's clock (QBB2-9): on after 1 s with the time standing still while he wants
    /// it playing, off the moment the time moves. VLC's own "buffering" state is not used (it stays on while a
    /// network file plays fine, which kept the ring turning over a playing episode).
    private var stall = StallDetector(after: 1.0)
    private var lastToggle = Date.distantPast
    /// He picked a source himself on the preparing screen: the automatic tries stop and give way to his pick.
    private var userTookOver = false

    init(request: PlaybackRequest) {
        self.request = request
        let l = SourceSwitchLock()
        lock = l
        token = l.begin()
        if let runtime = request.details?.runtime, request.item.kind == .movie { duration = Double(runtime * 60) }
    }

    var key: PlaybackKey { request.key }

    // MARK: preparing

    func start(addons: [InstalledAddon], tmdb: TMDBClient) {
        task?.cancel()
        task = Task { [weak self] in await self?.prepare(addons: addons, tmdb: tmdb) }
    }

    func retry(addons: [InstalledAddon], tmdb: TMDBClient) {
        stopPlayer()
        fetchTask?.cancel()
        answered = []
        found = 0
        progress = 0
        quality = nil
        failedURLs = []
        phase = .searching
        start(addons: addons, tmdb: tmdb)
    }

    private func prepare(addons: [InstalledAddon], tmdb: TMDBClient) async {
        token = lock.begin()
        if let direct = request.direct {
            await prepareDirect(direct)
            return
        }
        guard !addons.isEmpty else {
            phase = .noAddons
            return
        }
        phase = .searching
        let item = request.item
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        guard !Task.isCancelled else { return }
        if let imdb { loadSubtitles(addons: addons, type: type, id: StremioID.make(imdb: imdb, season: request.season, episode: request.episode)) }
        var jobs: [(InstalledAddon, String)] = []
        for a in addons {
            if let imdb {
                let sid = StremioID.make(imdb: imdb, season: request.season, episode: request.episode)
                if a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)); continue }
            }
            let tid = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: request.season, episode: request.episode)
            if a.manifest.supportsStream(type: type, id: tid), a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                jobs.append((a, tid))
            }
        }
        guard !jobs.isEmpty else {
            phase = .noMatch
            return
        }

        // Ask every add-on at once. Links are tried as soon as the FIRST add-on answers (one slow add-on never
        // holds the start); later answers are ranked in as they arrive.
        collected = []
        addonOrder = []
        candidates = []
        probes = [:]
        tried = []
        tryLog = []
        sourceNumber = 1
        installed = false
        userTookOver = false
        answeredCount = 0
        addonsDone = false
        let total = jobs.count
        let client = PlaybackServices.addonClient
        fetchTask?.cancel()
        round += 1
        let thisRound = round
        fetchTask = Task { [weak self] in
            await withTaskGroup(of: (String, [AddonStream]).self) { group in
                for (addon, sid) in jobs {
                    group.addTask {
                        let s = (try? await client.streams(addon, type: type, id: sid, timeout: 10)) ?? []
                        return (addon.manifest.name, s)
                    }
                }
                for await result in group {
                    guard !Task.isCancelled else { return }
                    await self?.answer(result.0, result.1, of: total, round: thisRound)
                }
            }
            await self?.allAnswered(round: thisRound)
        }

        phase = .checking
        let start = PlaybackServices.resume.resume(key) ?? 0
        var fallback: (VLCMediaPlayer, UIView, Int)?
        var chosen: (VLCMediaPlayer, UIView, Int)?
        var afterFallback = 0
        while !Task.isCancelled, !closed, !userTookOver {
            guard let next = nextCandidate() else {
                // Nothing to try right now: wait for answers or checks, or stop when everything is in.
                if addonsDone && !probesPending { break }
                try? await Task.sleep(nanoseconds: 80_000_000)
                continue
            }
            let s = candidates[next]
            tried.insert(s.url)
            sourceNumber = tried.count
            guard lock.beginSwitch(token, tried.count == 1 ? .preparing : .languageMismatch) else { break }
            // The first two links get 25 s each (a slow host on mobile data needs that to show its first frame,
            // as in QB); the rest 15 s. A link the quick check found dead is never opened at all.
            let outcome = await open(s, at: start, paused: true, timeout: tried.count <= 2 ? 25 : 15)
            lock.endSwitch(token)
            withAnimation(Motion.smoothOut(0.3)) {
                progress = min(0.95, max(progress, 0.45 + 0.5 * Double(tried.count) / Double(max(tried.count + 1, candidates.count))))
            }
            guard let o = outcome else {
                failedURLs.insert(s.url)
                if fallback != nil { afterFallback += 1 }
                if fallback != nil && afterFallback >= 3 { break }
                continue
            }
            let index = candidates.firstIndex(of: s) ?? next
            if o.missing {
                // Plays, but every sound track is in another language: kept, and at most 3 more links are tried.
                if fallback == nil { fallback = (o.player, o.view, index) } else { discard(o.player, o.view); afterFallback += 1 }
                if afterFallback >= 3 { break }
                continue
            }
            chosen = (o.player, o.view, index)
            break
        }
        if chosen != nil, let f = fallback {
            discard(f.0, f.1)
            fallback = nil
        }
        if closed || Task.isCancelled || userTookOver {
            if let c = chosen { discard(c.0, c.1) }
            if let f = fallback { discard(f.0, f.1) }
            return
        }
        guard let pick = chosen ?? fallback else {
            withAnimation(Motion.fade) { progress = 1 }
            phase = candidates.isEmpty ? .noMatch : .failed
            return
        }
        install(pick.0, pick.1, index: pick.2)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        guard !closed else { return }
        reveal()
    }

    /// The website's "open in our app" link: that one stream, opened by the same rules as any other link (quick
    /// check, then up to 25 s to show its first frame) behind the same preparing screen.
    private func prepareDirect(_ s: AddonStream) async {
        fetchTask?.cancel()
        round += 1
        collected = []
        addonOrder = []
        candidates = []
        probes = [:]
        tried = []
        tryLog = []
        sourceNumber = 1
        installed = false
        userTookOver = false
        answeredCount = 0
        addonsDone = true
        phase = .checking
        if let local = request.localSubtitle {
            addonSubtitles = [local]
            buildSubtitles()
        }
        received(s.addonName, [s], done: 1, of: 1)
        // Wait for the quick check (2.5 s at most).
        while !Task.isCancelled, !closed, probesPending { try? await Task.sleep(nanoseconds: 80_000_000) }
        guard !Task.isCancelled, !closed, !userTookOver else { return }
        if probes[s.url] == .dead {
            withAnimation(Motion.fade) { progress = 1 }
            phase = .failed
            return
        }
        tried.insert(s.url)
        guard lock.beginSwitch(token, .preparing) else { return }
        let start = PlaybackServices.resume.resume(key) ?? 0
        let o = await open(s, at: start, paused: true, timeout: 25)
        lock.endSwitch(token)
        if closed || Task.isCancelled || userTookOver {
            if let o { discard(o.player, o.view) }
            return
        }
        guard let o else {
            failedURLs.insert(s.url)
            withAnimation(Motion.fade) { progress = 1 }
            phase = .failed
            return
        }
        install(o.player, o.view, index: 0)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        reveal()
    }

    private func answer(_ name: String, _ streams: [AddonStream], of total: Int, round r: Int) {
        guard r == round else { return }
        answeredCount += 1
        received(name, streams, done: answeredCount, of: total)
    }

    private func allAnswered(round r: Int) {
        guard r == round else { return }
        addonsDone = true
    }

    private func received(_ name: String, _ streams: [AddonStream], done: Int, of total: Int) {
        collected += streams
        if let id = streams.first?.addonID, !addonOrder.contains(id) { addonOrder.append(id) }
        let ranked = StreamRanker.rank(collected, original: request.item.originalLanguage)
        if installed {
            // After the film is on screen the order never changes (the one playing keeps its place); new links go last.
            let known = Set(candidates.map(\.url))
            candidates += ranked.filter { !known.contains($0.url) }
        } else {
            candidates = ranked
        }
        batches = SourceBatches.make(ranked: candidates, addonOrder: addonOrder)
        shownBatches = max(shownBatches, min(1, batches.count))
        for c in candidates where probes[c.url] == nil { probe(c) }
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.4)) {
            if !streams.isEmpty && !answered.contains(name) { answered.append(name) }
            found = candidates.count
            progress = max(progress, 0.45 * Double(done) / Double(max(1, total)))
        }
    }

    // MARK: quick link checks (in parallel, 2.5 s each)

    /// The best link to open now: in rank order, skipping dead ones and ones already tried. A link still being
    /// checked holds the queue for at most 1.2 s, then the next live one goes first.
    private func nextCandidate() -> Int? {
        let now = Date()
        for (i, c) in candidates.enumerated() where !tried.contains(c.url) {
            switch probes[c.url] {
            case .some(.alive), .some(.unknown): return i
            case .some(.dead): continue
            case .some(.pending(let since)):
                if now.timeIntervalSince(since) < 1.2 { return nil }
                continue
            case .none:
                return nil
            }
        }
        // Only links still being checked are left: wait for them.
        return nil
    }

    private var probesPending: Bool {
        candidates.contains { c in
            guard !tried.contains(c.url) else { return false }
            if case .some(.pending) = probes[c.url] { return true }
            return probes[c.url] == nil
        }
    }

    private enum Probe: Equatable {
        case pending(Date), alive, dead, unknown
    }

    private static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2.5
        c.timeoutIntervalForResource = 3
        c.httpMaximumConnectionsPerHost = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Asks for the first two bytes (redirects followed). 2xx = alive; 400/403/404/5xx = dead (expired or gone);
    /// no answer in 2.5 s = unknown (tried last, with a short timeout). Signed links past their time are dead at once.
    private func probe(_ s: AddonStream) {
        if LinkCheck.expired(s.url) {
            probes[s.url] = .dead
            failedURLs.insert(s.url)
            return
        }
        guard let scheme = s.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            probes[s.url] = .unknown
            return
        }
        probes[s.url] = .pending(Date())
        let url = s.url
        Task { [weak self] in
            var req = URLRequest(url: url, timeoutInterval: 2.5)
            req.httpMethod = "GET"
            req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            var status: Int?
            var type: String?
            do {
                let (bytes, resp) = try await Self.probeSession.bytes(for: req)
                status = (resp as? HTTPURLResponse)?.statusCode
                type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
                bytes.task.cancel()
            } catch {
                status = nil
            }
            guard let self else { return }
            let verdict = LinkCheck.verdict(status: status, contentType: type)
            if verdict == .dead { self.note(url, .deadCheck(status: status, type: type)) }
            switch verdict {
            case .alive: self.probes[url] = .alive
            case .dead:
                self.probes[url] = .dead
                self.failedURLs.insert(url)
            case .unknown: self.probes[url] = .unknown
            }
        }
    }

    /// Opens one link under the current picture, muted. Returns the player once it shows frames, with `missing`
    /// true when every audio track is labeled in another language. Nil when it fails (error, stopped, ended, stuck
    /// opening) or does not play within `timeout`.
    private func open(_ stream: AddonStream, at start: Double, paused: Bool, timeout: TimeInterval = 8, byUser: Bool = false) async -> (player: VLCMediaPlayer, view: UIView, missing: Bool)? {
        let view = UIView(frame: container.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        container.insertSubview(view, at: 0)
        let p = VLCMediaPlayer()
        p.drawable = view
        let media = VLCMedia(url: stream.url)
        media.addOption(":network-caching=1500")
        media.addOption(":http-reconnect")
        if start >= 1 { media.addOption(":start-time=\(Int(start))") }
        p.media = media
        Self.mute(p, true)
        p.play()
        let began = Date()
        let deadline = began.addingTimeInterval(timeout)
        // Same rule as QB: "stopped" counts as a failure only after VLC was seen opening, buffering or playing
        // (before that it is just VLC not reporting yet). No separate limit on the opening phase: the link has the
        // whole `timeout` to show its first frame.
        var seenActive = false
        var end: TryEnd = .timeout
        while Date() < deadline {
            if closed || Task.isCancelled || (userTookOver && !byUser) { end = .cancelled; break }
            let st = p.state
            if st == .error { end = .error; break }
            if st == .ended { end = .ended; break }
            if st == .stopped && seenActive { end = .stopped; break }
            if st == .opening || st == .buffering || st == .playing { seenActive = true }
            if p.isPlaying && p.time.intValue > 0 {
                note(stream.url, .played(seconds: Date().timeIntervalSince(began)))
                if paused { p.pause() }
                // Audio tracks: keep the original language when the file says which is which.
                let names = p.audioTrackNames.compactMap { $0 as? String }
                let ids = p.audioTrackIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
                var missing = false
                switch AudioTrackPicker.pick(names: names, ids: ids, original: request.item.originalLanguage) {
                case .pick(let id): if p.currentAudioTrackIndex != id { p.currentAudioTrackIndex = id }
                case .missing: missing = true
                case .keep: break
                }
                quality = stream.quality
                return (player: p, view: view, missing: missing)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        note(stream.url, .failed(end, seconds: Date().timeIntervalSince(began), last: Self.name(p.state)))
        discard(p, view)
        return nil
    }

    // MARK: why each try ended (for logs and the UI tests; never shown as words on screen)

    enum TryEnd: String { case timeout, stopped, error, ended, cancelled }

    enum TryNote: Equatable {
        case deadCheck(status: Int?, type: String?)
        case played(seconds: Double)
        case failed(TryEnd, seconds: Double, last: String)

        var text: String {
            switch self {
            case .deadCheck(let s, let t): return "dead-check \(s.map(String.init) ?? "-") \(t ?? "-")"
            case .played(let sec): return String(format: "played %.1fs", sec)
            case .failed(let e, let sec, let last): return String(format: "%@ %.1fs last=%@", e.rawValue, sec, last)
            }
        }
    }

    /// One line per link, in the order they ended ("<last path part>: <why>"). Read by the UI tests through the
    /// accessibility value of the preparing screen; also written to the system log.
    @Published private(set) var tryLog: [String] = []

    private func note(_ url: URL, _ n: TryNote) {
        let line = "\(url.lastPathComponent): \(n.text)"
        tryLog.append(line)
        if tryLog.count > 40 { tryLog.removeFirst(tryLog.count - 40) }
        NSLog("[QB player] %@", line)
    }

    private static func name(_ s: VLCMediaPlayerState) -> String {
        switch s {
        case .opening: return "opening"
        case .buffering: return "buffering"
        case .playing: return "playing"
        case .paused: return "paused"
        case .stopped: return "stopped"
        case .ended: return "ended"
        case .error: return "error"
        case .esAdded: return "esAdded"
        @unknown default: return "other"
        }
    }

    private func discard(_ p: VLCMediaPlayer, _ v: UIView) {
        p.stop()
        p.drawable = nil
        v.removeFromSuperview()
    }

    private static func mute(_ p: VLCMediaPlayer, _ on: Bool) {
        if let a = p.audio as VLCAudio? { a.isMuted = on }
    }

    /// Puts a player on top (the old one, if any, goes away after it).
    private func install(_ p: VLCMediaPlayer, _ v: UIView, index: Int) {
        let old = player, oldView = playerView
        container.bringSubviewToFront(v)
        player = p
        playerView = v
        current = index
        quality = candidates.indices.contains(index) ? candidates[index].quality : quality
        currentURL = candidates.indices.contains(index) ? candidates[index].url : currentURL
        baseSubtitleIDs = nil
        // An add-on subtitle is drawn by the app and stays on through a source change; the old file's own track
        // does not exist in the new one.
        if currentSubtitle.hasPrefix("e") { currentSubtitle = "off" }
        readTracks()
        if let old, let oldView { discard(old, oldView) }
    }

    private func reveal() {
        lock.reveal(token)
        guard let p = player else { return }
        Self.mute(p, false)
        p.play()
        isPlaying = true
        stall.reset()
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.5)) { phase = .playing }
        UIApplication.shared.isIdleTimerDisabled = true
        startTicker()
    }

    // MARK: while playing

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        guard let p = player, phase == .playing else { return }
        let len = Double(p.media?.length.intValue ?? 0) / 1000
        if len > 0, abs(len - duration) > 1 { duration = len }
        if Date() >= ignoreTimeUntil {
            let t = Double(p.time.intValue) / 1000
            if abs(t - time) >= 0.25 { time = t }
        }
        let playing = p.isPlaying
        // He wants it playing and the film's clock stands still: really stalled. Moving time clears it at once.
        let buf = stall.feed(wantPlaying: isPlaying && p.state != .ended, time: Double(p.time.intValue) / 1000)
        if buf != buffering { buffering = buf }
        if audioTracks.isEmpty || baseSubtitleIDs == nil { readTracks() }
        if playing, Date().timeIntervalSince(lastSave) >= 5 { savePosition(flush: false) }
        let st = p.state
        let endedEarly = st == .ended && duration > 0 && time < duration * 0.9
        // VLC often reports "stopped" (not "ended") when a network file reaches its end: in the last seconds that is
        // the end of the film, never a broken link.
        let naturalEnd = (st == .stopped || st == .ended) && PlaybackEnd.isNaturalEnd(time: time, duration: duration)
        // A link that dies (error, or VLC simply stops while he wants it playing): the next one at the same second.
        if st == .error || (endedEarly && !naturalEnd) || (st == .stopped && isPlaying && time > 0 && !naturalEnd) { recover() }
        if ((st == .ended && !endedEarly) || naturalEnd) && isPlaying {
            isPlaying = false
            if duration > 0 { time = duration }
            savePosition(flush: true)
        }
    }

    /// Audio tracks with clean names ("English 5.1", never the release site), and the file's own subtitles.
    private func readTracks() {
        guard let p = player else { return }
        let names = p.audioTrackNames.compactMap { $0 as? String }
        let ids = p.audioTrackIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        let pairs = zip(ids, names).filter { $0.0 >= 0 }
        let labels = TrackName.labels(pairs.map { $0.1 }, clean: TrackName.audio, fallback: { L("صوت %@", "\($0)") })
        let tracks = zip(pairs, labels).map { AudioTrack(id: $0.0.0, name: $0.1) }
        if tracks != audioTracks { audioTracks = tracks }
        currentAudio = p.currentAudioTrackIndex
        if baseSubtitleIDs == nil, p.isPlaying, p.time.intValue > 1500 {
            let sids = p.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
            baseSubtitleIDs = Set(sids.filter { $0 >= 0 })
            buildSubtitles()
        }
    }

    // MARK: subtitles (the file's own and the subtitles add-ons')

    private func loadSubtitles(addons: [InstalledAddon], type: String, id: String) {
        let subs = addons.filter { $0.manifest.supportsSubtitles(type: type, id: id) }
        guard !subs.isEmpty else { return }
        subtitleTask?.cancel()
        let client = PlaybackServices.addonClient
        subtitleTask = Task { [weak self] in
            var all: [AddonSubtitle] = []
            await withTaskGroup(of: [AddonSubtitle].self) { group in
                for a in subs { group.addTask { (try? await client.subtitles(a, type: type, id: id)) ?? [] } }
                for await list in group { all += list }
            }
            guard !Task.isCancelled else { return }
            self?.addonSubtitles = all
            self?.buildSubtitles()
        }
    }

    private func buildSubtitles() {
        var list: [SubtitleTrack] = [SubtitleTrack(id: "off", name: L("بدون ترجمة"), from: nil, source: .off)]
        var embedded: [(SubtitleTrack, String?)] = []
        if let p = player, let base = baseSubtitleIDs {
            let names = p.videoSubTitlesNames.compactMap { $0 as? String }
            let ids = p.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
            let pairs = zip(ids, names).filter { $0.0 >= 0 && base.contains($0.0) }
            let labels = TrackName.labels(pairs.map { $0.1 }, clean: TrackName.subtitle, fallback: { L("ترجمة %@", "\($0)") })
            for (pair, label) in zip(pairs, labels) {
                let code = TrackName.language(in: pair.1)
                embedded.append((SubtitleTrack(id: "e\(pair.0)", name: label, from: nil, source: .embedded(pair.0), lang: code), code))
            }
        }
        var fromAddons: [(SubtitleTrack, String?)] = []
        let names = TrackName.labels(addonSubtitles.map(\.lang), clean: { TrackName.languageCode($0).flatMap(Self.languageName) },
                                     fallback: { L("ترجمة %@", "\($0)") })
        for (s, name) in zip(addonSubtitles, names) {
            fromAddons.append((SubtitleTrack(id: s.url.absoluteString, name: name, from: s.addonName, source: .addon(s.url), lang: s.languageCode),
                               s.languageCode))
        }
        // Arabic first, then the rest in their order.
        let rest = embedded + fromAddons
        list += rest.filter { $0.1 == "ar" }.map { $0.0 } + rest.filter { $0.1 != "ar" }.map { $0.0 }
        if list != subtitles { subtitles = list }
        autoPick()
    }

    /// Subtitle language names: Arabic and English in his language, the rest as the files name them.
    private static func languageName(_ code: String) -> String? {
        switch code {
        case "ar": return L("العربية")
        case "en": return L("الإنجليزية")
        default: return TrackName.languageName(code)
        }
    }

    /// Turns on the first subtitle in his language (Settings), once per film, unless the film is in that language.
    private func autoPick() {
        guard !autoPicked, currentSubtitle == "off", subtitles.count > 1 else { return }
        let rest = Array(subtitles.dropFirst())
        let preferred = SubtitlePrefs.shared.settings.language
        guard let i = SubtitleAutoPick.index(languages: rest.map(\.lang), preferred: preferred,
                                             original: request.item.originalLanguage) else { return }
        let t = rest[i]
        if case .embedded = t.source, player == nil { return }
        autoPicked = true
        selectSubtitle(t)
    }

    func selectSubtitle(_ t: SubtitleTrack) {
        autoPicked = true
        switch t.source {
        case .off:
            player?.currentVideoSubTitleIndex = -1
            clearTimeline()
        case .embedded(let id):
            guard let p = player else { return }
            clearTimeline()
            p.currentVideoSubTitleIndex = id
            applyEmbeddedDelay()
        case .addon(let url):
            player?.currentVideoSubTitleIndex = -1
            loadTimeline(url)
        }
        currentSubtitle = t.id
    }

    // MARK: the app's own subtitle drawing (add-on files)

    private func clearTimeline() {
        timelineTask?.cancel()
        timeline = nil
        subtitleClock?.invalidate()
        subtitleClock = nil
        if subtitleLine != nil { subtitleLine = nil }
    }

    private func loadTimeline(_ url: URL) {
        clearTimeline()
        timelineTask = Task { [weak self] in
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                var req = URLRequest(url: url, timeoutInterval: 15)
                req.setValue("*/*", forHTTPHeaderField: "Accept")
                data = (try? await URLSession.shared.data(for: req))?.0
            }
            guard let self, !Task.isCancelled, let data else { return }
            let cues = await Task.detached(priority: .userInitiated) { SubtitleParser.parse(SubtitleText.decode(data)) }.value
            guard !Task.isCancelled, !self.closed else { return }
            self.timeline = SubtitleTimeline(cues)
            self.startSubtitleClock()
        }
    }

    private func startSubtitleClock() {
        subtitleClock?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.subtitleTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        subtitleClock = t
        subtitleTick()
    }

    private func subtitleTick() {
        guard let timeline else { return }
        let now: Double
        if let p = player, p.isPlaying, Date() >= ignoreTimeUntil {
            now = Double(p.time.intValue) / 1000
        } else {
            now = time
        }
        let line = timeline.text(at: now, offset: subtitleTiming.offset)
        if line != subtitleLine { subtitleLine = line }
    }

    /// Subtitles earlier or later by half a second (this film only).
    func subtitlesEarlier() {
        subtitleTiming.earlier()
        applyEmbeddedDelay()
        subtitleTick()
    }

    func subtitlesLater() {
        subtitleTiming.later()
        applyEmbeddedDelay()
        subtitleTick()
    }

    private func applyEmbeddedDelay() {
        guard currentSubtitle.hasPrefix("e") || timeline == nil, let p = player else { return }
        p.currentVideoSubTitleDelay = Int(subtitleTiming.offset * 1_000_000)
    }

    // MARK: sources panel (his own pick)

    /// Shows the next batch of sources. False when there is nothing new (the button then says so and rests).
    func moreSources() async -> Bool {
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard shownBatches < batches.count else { return false }
        shownBatches += 1
        return true
    }

    var shownSources: [[AddonStream]] { Array(batches.prefix(shownBatches)) }

    /// He picked a source: open it at the same second (or where he stopped) and swap it in when it plays.
    func pick(_ s: AddonStream) {
        guard switchingURL == nil, s.url != currentURL || phase != .playing, !closed else { return }
        switchingURL = s.url
        let at = phase == .playing || phase == .stopped ? time : (PlaybackServices.resume.resume(key) ?? 0)
        if phase != .playing && phase != .stopped { userTookOver = true }
        Task {
            // The automatic try in progress (if any) stops within a moment and hands the lock over.
            var got = lock.beginSwitch(token, .userChoice)
            var waited = 0
            while !got && waited < 60 && !closed {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
                got = lock.beginSwitch(token, .userChoice)
            }
            guard got else {
                switchingURL = nil
                return
            }
            let o = await open(s, at: at, paused: false, timeout: 25, byUser: true)
            lock.endSwitch(token)
            if let o, !closed {
                Self.mute(o.player, false)
                if let i = candidates.firstIndex(of: s) {
                    install(o.player, o.view, index: i)
                } else {
                    candidates.append(s)
                    install(o.player, o.view, index: candidates.count - 1)
                }
                failedURLs.remove(s.url)
                if phase != .playing { reveal() }
            } else {
                if let o { discard(o.player, o.view) }
                failedURLs.insert(s.url)
                // Still on the preparing screen with the automatic tries stopped: its way-on button comes up.
                if userTookOver && phase != .playing && phase != .stopped && !closed { phase = .failed }
            }
            switchingURL = nil
        }
    }

    /// Total failure after the reveal: open the next link at the same second under the frozen picture, swap when
    /// it plays. The lock makes sure only one recovery runs.
    private func recover() {
        guard !recovering, lock.beginSwitch(token, .totalFailure) else { return }
        recovering = true
        let at = time
        Task {
            var swapped = false
            var i = current + 1
            while i < candidates.count, !closed {
                if probes[candidates[i].url] == .dead { i += 1; continue }
                if let o = await open(candidates[i], at: at, paused: false, timeout: 15) {
                    Self.mute(o.player, false)
                    if !isPlaying { o.player.pause() }
                    install(o.player, o.view, index: i)
                    swapped = true
                    break
                }
                i += 1
            }
            lock.endSwitch(token)
            recovering = false
            if !swapped && !closed {
                savePosition(flush: true)
                isPlaying = false
                withAnimation(Motion.fade) { phase = .stopped }
            }
        }
    }

    // MARK: controls

    /// One tap, one change: from what he wanted before (never from the player's own state, which flickers while
    /// buffering). A second event within 0.2 s of the first (one touch delivered twice) is ignored.
    func togglePlay() {
        guard let p = player else { return }
        let now = Date()
        guard now.timeIntervalSince(lastToggle) > 0.2 else { return }
        lastToggle = now
        if isPlaying {
            isPlaying = false
            p.pause()
            stall.reset()
            buffering = false
            savePosition(flush: true)
        } else {
            isPlaying = true
            p.play()
        }
    }

    /// One seek, on release. Position updates are ignored for a second after, so the knob never snaps back.
    func seek(to seconds: Double) {
        guard let p = player else { return }
        let target = max(0, duration > 0 ? min(seconds, duration - 1) : seconds)
        p.time = VLCTime(int: Int32(target * 1000))
        time = target
        stall.reset()
        ignoreTimeUntil = Date().addingTimeInterval(1)
        savePosition(flush: false)
    }

    func skip(_ delta: Double) {
        seek(to: time + delta)
    }

    func selectAudio(_ id: Int32) {
        guard let p = player else { return }
        p.currentAudioTrackIndex = id
        currentAudio = id
    }

    func savePosition(flush: Bool) {
        guard phase == .playing || phase == .stopped, time > 0 else { return }
        lastSave = Date()
        PlaybackServices.resume.save(key, position: time, duration: duration)
        if flush { PlaybackServices.resume.flush() }
        HistoryStore.shared.record(request.details?.item ?? request.item, season: request.season, episode: request.episode,
                                   episodeName: request.episodeName, position: time, duration: duration, flush: flush)
    }

    private func stopPlayer() {
        ticker?.invalidate()
        ticker = nil
        if let p = player, let v = playerView { discard(p, v) }
        player = nil
        playerView = nil
    }

    /// Leaving the player: save, stop everything.
    func close() {
        guard !closed else { return }
        savePosition(flush: true)
        closed = true
        task?.cancel()
        fetchTask?.cancel()
        subtitleTask?.cancel()
        clearTimeline()
        stopPlayer()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func background() {
        savePosition(flush: true)
    }
}
