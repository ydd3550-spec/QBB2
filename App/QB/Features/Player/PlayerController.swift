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
    }

    @Published private(set) var phase: Phase = .searching
    /// Add-ons that answered, in the order they answered.
    @Published private(set) var answered: [String] = []
    @Published private(set) var found = 0
    @Published private(set) var progress: Double = 0
    @Published private(set) var quality: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var buffering = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var audioTracks: [AudioTrack] = []
    @Published private(set) var currentAudio: Int32 = -1
    /// Subtitles: off first, then Arabic, then the rest (the file's own, then the add-ons').
    @Published private(set) var subtitles: [SubtitleTrack] = []
    @Published private(set) var currentSubtitle = "off"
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
        answered = []
        found = 0
        progress = 0
        quality = nil
        failedURLs = []
        phase = .searching
        start(addons: addons, tmdb: tmdb)
    }

    private func prepare(addons: [InstalledAddon], tmdb: TMDBClient) async {
        let began = Date()
        token = lock.begin()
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
            await holdAtLeast(began, 1.2)
            phase = .noMatch
            return
        }

        // Ask every add-on at once; names appear as each one answers (the fastest first).
        collected = []
        addonOrder = []
        let total = jobs.count
        let client = PlaybackServices.addonClient
        await withTaskGroup(of: (String, [AddonStream]).self) { group in
            for (addon, sid) in jobs {
                group.addTask {
                    let s = (try? await client.streams(addon, type: type, id: sid)) ?? []
                    return (addon.manifest.name, s)
                }
            }
            var done = 0
            for await result in group {
                done += 1
                await self.received(result.0, result.1, done: done, of: total)
            }
        }
        guard !Task.isCancelled, !closed else { return }
        candidates = StreamRanker.rank(collected, original: item.originalLanguage)
        batches = SourceBatches.make(ranked: candidates, addonOrder: addonOrder)
        shownBatches = min(1, batches.count)
        guard !candidates.isEmpty else {
            await holdAtLeast(began, 1.2)
            withAnimation(Motion.fade) { progress = 1 }
            phase = .noMatch
            return
        }

        // Open the links one by one behind this screen until one plays in the right language: every one of them,
        // quietly, before he is ever told that nothing played (the first few get longer to start).
        phase = .checking
        let start = PlaybackServices.resume.resume(key) ?? 0
        var fallback: (VLCMediaPlayer, UIView, Int)?
        var chosen: (VLCMediaPlayer, UIView, Int)?
        let tries = candidates.count
        for i in 0..<tries {
            guard !Task.isCancelled, !closed else { break }
            guard lock.beginSwitch(token, i == 0 ? .preparing : .languageMismatch) else { break }
            let outcome = await open(candidates[i], at: start, paused: true, timeout: i < 4 ? 12 : 8)
            lock.endSwitch(token)
            withAnimation(Motion.smoothOut(0.4)) { progress = 0.45 + 0.5 * Double(i + 1) / Double(tries) }
            guard let o = outcome else {
                failedURLs.insert(candidates[i].url)
                continue
            }
            if o.missing {
                if fallback == nil { fallback = (o.player, o.view, i) } else { discard(o.player, o.view) }
                continue
            }
            chosen = (o.player, o.view, i)
            break
        }
        if chosen != nil, let f = fallback {
            discard(f.0, f.1)
            fallback = nil
        }
        if closed || Task.isCancelled {
            if let c = chosen { discard(c.0, c.1) }
            if let f = fallback { discard(f.0, f.1) }
            return
        }
        guard let pick = chosen ?? fallback else {
            await holdAtLeast(began, 1.2)
            phase = .failed
            return
        }
        install(pick.0, pick.1, index: pick.2)
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        await holdAtLeast(began, 2.2)
        guard !closed else { return }
        reveal()
    }

    private func received(_ name: String, _ streams: [AddonStream], done: Int, of total: Int) {
        collected += streams
        if let id = streams.first?.addonID, !addonOrder.contains(id) { addonOrder.append(id) }
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.4)) {
            if !streams.isEmpty && !answered.contains(name) { answered.append(name) }
            found = StreamRanker.rank(collected, original: request.item.originalLanguage).count
            progress = 0.45 * Double(done) / Double(max(1, total))
        }
    }

    private func holdAtLeast(_ began: Date, _ seconds: Double) async {
        let left = seconds - Date().timeIntervalSince(began)
        if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
    }

    /// Opens one link under the current picture, muted. Returns the player once it shows frames, with `missing`
    /// true when every audio track is labeled in another language. Nil when it does not play within `timeout`.
    private func open(_ stream: AddonStream, at start: Double, paused: Bool, timeout: TimeInterval = 12) async -> (player: VLCMediaPlayer, view: UIView, missing: Bool)? {
        let view = UIView(frame: container.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        container.insertSubview(view, at: 0)
        let p = VLCMediaPlayer()
        p.drawable = view
        let media = VLCMedia(url: stream.url)
        media.addOption(":network-caching=1500")
        if start >= 1 { media.addOption(":start-time=\(Int(start))") }
        p.media = media
        Self.mute(p, true)
        p.play()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if closed || Task.isCancelled { break }
            let st = p.state
            if st == .error || st == .ended { break }
            if p.isPlaying && p.time.intValue > 0 {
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
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        discard(p, view)
        return nil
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
        currentSubtitle = "off"
        readTracks()
        if let old, let oldView { discard(old, oldView) }
    }

    private func reveal() {
        lock.reveal(token)
        guard let p = player else { return }
        Self.mute(p, false)
        p.play()
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.5)) { phase = .playing }
        UIApplication.shared.isIdleTimerDisabled = true
        startTicker()
    }

    // MARK: while playing

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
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
        if playing != isPlaying { isPlaying = playing }
        let buf = p.state == .buffering && !playing
        if buf != buffering { buffering = buf }
        if audioTracks.isEmpty || baseSubtitleIDs == nil { readTracks() }
        if playing, Date().timeIntervalSince(lastSave) >= 5 { savePosition(flush: false) }
        let st = p.state
        let endedEarly = st == .ended && duration > 0 && time < duration * 0.9
        if st == .error || endedEarly { recover() }
        if st == .ended && !endedEarly && isPlaying == false { savePosition(flush: true) }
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
                embedded.append((SubtitleTrack(id: "e\(pair.0)", name: label, from: nil, source: .embedded(pair.0)),
                                 TrackName.language(in: pair.1)))
            }
        }
        var fromAddons: [(SubtitleTrack, String?)] = []
        let names = TrackName.labels(addonSubtitles.map(\.lang), clean: { TrackName.languageCode($0).flatMap(TrackName.languageName) },
                                     fallback: { L("ترجمة %@", "\($0)") })
        for (s, name) in zip(addonSubtitles, names) {
            fromAddons.append((SubtitleTrack(id: s.url.absoluteString, name: name, from: s.addonName, source: .addon(s.url)), s.languageCode))
        }
        // Arabic first, then the rest in their order.
        let rest = embedded + fromAddons
        list += rest.filter { $0.1 == "ar" }.map { $0.0 } + rest.filter { $0.1 != "ar" }.map { $0.0 }
        if list != subtitles { subtitles = list }
    }

    func selectSubtitle(_ t: SubtitleTrack) {
        guard let p = player else { return }
        switch t.source {
        case .off:
            p.currentVideoSubTitleIndex = -1
        case .embedded(let id):
            p.currentVideoSubTitleIndex = id
        case .addon(let url):
            _ = p.addPlaybackSlave(url, type: .subtitle, enforce: true)
        }
        currentSubtitle = t.id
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
        Task {
            guard lock.beginSwitch(token, .userChoice) else {
                switchingURL = nil
                return
            }
            let o = await open(s, at: at, paused: false, timeout: 15)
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
                if let o = await open(candidates[i], at: at, paused: false) {
                    Self.mute(o.player, false)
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

    func togglePlay() {
        guard let p = player else { return }
        if p.isPlaying {
            p.pause()
            isPlaying = false
            savePosition(flush: true)
        } else {
            p.play()
            isPlaying = true
        }
    }

    /// One seek, on release. Position updates are ignored for a second after, so the knob never snaps back.
    func seek(to seconds: Double) {
        guard let p = player else { return }
        let target = max(0, duration > 0 ? min(seconds, duration - 1) : seconds)
        p.time = VLCTime(int: Int32(target * 1000))
        time = target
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
        subtitleTask?.cancel()
        stopPlayer()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func background() {
        savePosition(flush: true)
    }
}
