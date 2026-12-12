import SwiftUI
import UIKit
import QBKit

/// Plays one title (QBB2-10, written fresh). The preparing screen stays up while his add-ons are asked and the best
/// link opens behind it; the film shows at its first real frame, at once (no hidden pause/play cycle). One owner for
/// every source change (SourceSwitchLock). After the start the source never changes by itself unless the link dies
/// completely; his own pick mid-film shows the preparing screen again with the film's own picture, opens the new
/// link at the same second, and goes back to the old one if the new one fails.
/// QBB2-14: the playing second, observed only by the time bar.
@MainActor
final class PlayerClock: ObservableObject {
    @Published var time: Double = 0
}

/// Audit fix 2: the player's other fast-changing values (the subtitle line, up to 20 times a second while playing;
/// the stall flag; the loading line's progress) live here, read only by the small views that draw them, so the
/// whole player screen is no longer rebuilt on every subtitle line or stall flip. The values are the same as before.
@MainActor
final class PlayerLive: ObservableObject {
    @Published var subtitleLine: String?
    @Published var buffering = false
    @Published var progress: Double = 0
}

@MainActor
final class PlayerController: ObservableObject {
    enum Phase: Equatable {
        case searching
        case checking
        case playing
        case noAddons
        case noMatch
        case failed
        /// Playback died after the start and no other source worked.
        case stopped
        /// His pick mid-film: the preparing screen over the paused film while the new link opens (item 14b).
        case switching
    }

    struct AudioTrack: Identifiable, Equatable {
        let id: Int32
        let name: String
        var lang: String? = nil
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

    enum SyncState: Equatable {
        case off, idle, listening, synced, unsure
        /// QBB2-16: "أعد المزامنة" pressed while the film is paused, or with no outside subtitle on (it only syncs
        /// those): said in the sync line instead of doing nothing.
        case needsPlaying, notAddonSubtitle
    }

    @Published private(set) var phase: Phase = .searching
    /// The link went to his outside player (Settings > المشغّل); the screen closes itself (item 38).
    @Published private(set) var handedOff = false
    @Published private(set) var answered: [String] = []
    @Published private(set) var found = 0
    @Published private(set) var sourceNumber = 1
    /// Audit fix 2: kept in `live` (see PlayerLive); read and written here as before.
    let live = PlayerLive()
    private(set) var progress: Double {
        get { live.progress }
        set { live.progress = newValue }
    }
    @Published private(set) var quality: Int?
    /// What he wants: playing or paused (the play/pause icon follows this alone, never the player's flicker).
    @Published private(set) var isPlaying = false {
        didSet { if oldValue != isPlaying { playStateChanged() } }
    }
    private(set) var buffering: Bool {
        get { live.buffering }
        set { live.buffering = newValue }
    }
    /// QBB2-14: the film's second lives in its own small object read only by the time bar, so the whole player
    /// screen is no longer rebuilt 4 times a second while the film plays (the same value, every tick, as before).
    let clock = PlayerClock()
    private(set) var time: Double {
        get { clock.time }
        set { clock.time = newValue }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var audioTracks: [AudioTrack] = []
    @Published private(set) var currentAudio: Int32 = -1
    /// Off first, then every subtitle (the file's own and every add-on's, no cap), grouped by language in the list.
    @Published private(set) var subtitles: [SubtitleTrack] = []
    @Published private(set) var currentSubtitle = "off"
    private(set) var subtitleLine: String? {
        get { live.subtitleLine }
        set { live.subtitleLine = newValue }
    }
    @Published private(set) var subtitleTiming = SubtitleSettings()
    @Published private(set) var syncState: SyncState = .idle
    /// QBB2-16: feedback inside the buttons. The film was asked to start or go on (play after pause, watch again)
    /// and has not moved yet: the play button shows its ring. The network pill's reload is running. The ±10 button
    /// (-1 back, 1 forward) whose seek has not landed after 0.6 s. The subtitle file being fetched, and the one
    /// that could not be fetched (its row says so for a moment). The sound track being switched to.
    @Published private(set) var startPending = false
    @Published private(set) var refreshing = false
    @Published private(set) var seekBusy = 0
    @Published private(set) var subtitleLoading: String?
    @Published private(set) var subtitleFailed: String?
    /// QBB2-22: what the parser found wrong in the subtitle on screen (nil when none is showing); the subtitle list
    /// says how many broken lines were left out.
    @Published private(set) var subtitleReport: SubtitleReport?
    @Published private(set) var audioSwitching: Int32?
    /// QBB2-16: "مصدر ثاني" was pressed and the link being tried is being let go.
    @Published private(set) var skipping = false
    /// QBB2-16 (temporary diagnostic, PauseSound.showDiagnostic): VLC's sound counters after the last resume.
    @Published private(set) var audioDiagnostic: String?
    /// QBB2-16: every subtitle source has answered (the list can say "no Arabic subtitle found").
    @Published private(set) var subtitlesSearchDone = false
    private var subtitleSearches = 0
    private var audioDiagnosticClear: Task<Void, Never>?
    /// Subtitle files the sync found to belong to this film (marked in the list, item 31).
    @Published private(set) var matchedSubtitles: Set<String> = []
    /// The sources, clean: one row per file, duplicates and links known dead before any try left out.
    @Published private(set) var rows: [SourceRow] = []
    @Published private(set) var currentURL: URL?
    @Published private(set) var switchingURL: URL?
    /// Links that did not play this session and why (dimmed in the list with a few words).
    @Published private(set) var failures: [URL: SourceFailure] = [:]
    /// Mid-film switch: the source being opened and a picture of the film as it was.
    @Published private(set) var switchTarget: SourceRow?
    @Published private(set) var filmFrame: UIImage?
    /// The network pill: speed, seconds loaded ahead, a stall coming.
    @Published private(set) var netSpeed: Double?
    @Published private(set) var netAhead: Double?
    @Published private(set) var stallSoon = false
    /// QBB2-61: bytes really received from the network for the source playing now (the stream cache's fetched
    /// bytes when the film goes through it, else the engine's own count: AVPlayer's access log, VLC's read bytes).
    /// A reload restarts the engine's count, so finished counts are added up; a new source starts again at 0.
    /// Not published (no screen redraw for it): the network card reads it once a second while it is open.
    private(set) var dataUsed: Int64 = 0
    private var dataUsedBase: Int64 = 0
    private var dataUsedLast: Int64 = 0
    private var dataUsedSource: URL?
    /// The film reached its end (the end card: watch again, next episode).
    @Published private(set) var ended = false
    /// QBB2-16: where this episode's intro, recap and credits are (nil: not known; the skip and next buttons then
    /// fall back or stay hidden).
    @Published private(set) var segments: EpisodeSegments?
    @Published private(set) var cropping = false
    /// QBB2-22: the system Picture in Picture window shows the film (AVPlayer only).
    @Published private(set) var pipActive = false
    /// QBB2-30: HDR / Dolby Vision / Atmos of what plays now, as the engine really renders it (empty on VLC).
    @Published private(set) var nowPlaying: NowPlayingBadges = .none
    /// QBB2-22: "عربي رسمي" was picked in the quick switch: the speech sync leaves that file as it is.
    @Published private(set) var speechSyncPaused = false
    /// QBB2-22: start() ran (a player taken back from the mini player is not started again).
    private(set) var didStart = false
    /// QBB2-31: the content-advisory card shows once per film, the first time it plays after a fresh open (kept here
    /// so a player taken back from the mini player never shows it again).
    var advisoryGate = AdvisoryGate()
    /// QBB2-31: IMDb's Parents Guide rows for this title (nil until known or when IMDb did not answer).
    private(set) var advisoryRows: [AdvisoryRow]?
    private var advisoryTask: Task<Void, Never>?
    private var advisoryDone = false
    private var advisoryRating: String?
    /// QBB2-22: the last end was a real one (AwayRecovery), not a give-up after a dead link: only then the next
    /// episode may be offered or played.
    private(set) var realEnd = false
    @Published private(set) var tryLog: [String] = []
    /// QBB2-14: what the preparing screen says. The link being tried now (nil between tries), a word on its step
    /// (a torrent being readied on the debrid service), how many add-ons were asked, and how many answered.
    @Published private(set) var attempt: AddonStream?
    @Published private(set) var attemptNote: String?
    @Published private(set) var addonsAsked = 0
    @Published private(set) var answeredCount = 0
    /// QBB2-16: the try's live words for the status line ("7ث · 3.2 MB/s"), and how many links are being measured
    /// while the first pick waits for them ("يفحص 8 روابط…").
    @Published private(set) var attemptLive: String?
    @Published private(set) var measuringCount = 0
    /// QBB2-14: "مصدر ثاني" on the preparing screen: the link being tried is let go now and the next one starts.
    private var skipRequested = false
    /// QBB2-32: «أختار بنفسي»: the sources were asked and nothing opens until he taps one (the list shows itself).
    @Published private(set) var waitingForPick = false
    /// QBB2-32: the last episode's source when this one is the next of the same show (same release first), and the
    /// add-ons (ids) that have answered this round.
    private var bingeFrom: LastSource?
    private var answeredAddonIDs: Set<String> = []
    /// QBB2-32: this round started in «أختار بنفسي» (a pick of his that fails brings the list back, not the failure screen).
    private var manualRound = false
    /// QBB2-32: «فضّل كلمة»: his words read once per round, and each link's answer kept (no regex work per tick).
    private var wordRule = SourceWordRule("")
    private var wordHits: [URL: Bool] = [:]
    /// QBB2-32: what played last per show, per profile, for this launch only (never saved to disk).
    private static var lastSources: [String: LastSource] = [:]

    let request: PlaybackRequest
    /// Holds the engines' views: the playing one on top, a replacement under it during a switch.
    let container: UIView = {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }()

    private var engine: PlayerEngine?
    /// QBB2-18: which engine plays ("AVPlayer" / "VLC"; "" before one opens) - the AirPlay button shows for AVPlayer.
    var engineName: String { engine?.name ?? "" }
    private var engineOrigin: URL?
    private var cache: CachedStream?
    private var candidates: [AddonStream] = []
    private let lock: SourceSwitchLock
    private var token: SourceSwitchLock.Token
    private var collected: [AddonStream] = []
    private var addonOrder: [String] = []
    private var task: Task<Void, Never>?
    private var fetchTask: Task<Void, Never>?
    private var ticker: Timer?
    private var lastSave = Date.distantPast
    private var recovering = false
    private var closed = false
    private var round = 0
    private var addonsDone = false
    private var probes: [URL: Probe] = [:]
    private var probeInfo: [URL: (size: Int64?, type: String?)] = [:]
    /// QBB2-16: measured probes (answer time and speed) of the best few links, the ones still out, and when the
    /// first link was found (the first pick waits at most SourcePick.waitSeconds from then).
    private var measures: [URL: ProbeMeasure] = [:]
    private var measuring: Set<URL> = []
    private var measureStarted: Set<URL> = []
    private var firstFoundAt: Date?
    /// QBB2-14: where a link finally leads after its redirects (read once: by the quick check, or for a debrid link
    /// when it is opened), so the cache and the player ask the file's host directly instead of the redirect each time.
    private var resolvedURLs: [URL: URL] = [:]
    /// QBB2-14: picture groups pushed to the end of the try order after one of their links timed out (4K).
    private var demotedTiers: Set<SourceTier> = []
    private var tried: Set<URL> = []
    private var removed: Set<URL> = []
    private var nativeFailed: Set<URL> = []
    private var installed = false
    private var userTookOver = false
    private var stall = StallDetector(after: 1.0)
    private var stalledSince: Date?
    private var meter = NetworkMeter()
    /// QBB2-16: what the player itself reads (from the phone's store too), for the stall reload.
    private var readMeter = NetworkMeter()
    private var lastToggle = Date.distantPast
    private var wasPlayingBeforeBackground = false
    /// QBB2-72: true only after a real trip to the background. The AirPlay list, Control Center or a notification
    /// only make the app inactive for a moment: the return from them must not rebuild VLC's picture (black screen).
    private var wentToBackground = false
    /// QBB2-16: the app went to the background while sources were being tried; on return a clean new round starts.
    private var wasPreparing = false
    private var lastAddons: [InstalledAddon] = []
    private var lastTMDB: TMDBClient?
    private var watching = false
    private var backgroundAt: Date?
    /// QBB2-20: the last second the engine was seen healthy on (playing or paused, a picture, no seek pending): a
    /// reopen goes back there even when a failing engine already reports 0.
    private var lastGoodSecond: Double = 0
    /// QBB2-29: the second taken when he left the app, before the pause (the return goes on from there).
    private var leftSecond: Double?
    /// QBB2-29: just back with a playing film: a reading far behind this second (no seek of his) is VLC starting the
    /// film again, never its position. `seekAt` = his last seek when it was set; `behindSince` = first such reading.
    private var returnGuard: (second: Double, until: Date, seekAt: Date)?
    private var behindSince: Date?
    /// QBB2-66: the second the film must be on after a return or a reopen, until it is seen there (or 40 s pass, or
    /// he seeks). A reading far behind it (a player that opened the link again from 0:00, a start time it ignored)
    /// is never saved as his progress, never becomes the "last good" second, and never the second the next trip
    /// away leaves on. Before, each trip away could take such a 0:00 reading as the film's second: after the third
    /// the film started from the beginning and the saved progress was 0.
    private var anchor: (second: Double, until: Date, seekAt: Date)?
    /// QBB2-20: the check that a reopen really landed on its second.
    private var verifyTask: Task<Void, Never>?
    // subtitles
    private var addonSubtitles: [AddonSubtitle] = []
    private var subtitleTask: Task<Void, Never>?
    private var timeline: SubtitleTimeline?
    private var timelineTask: Task<Void, Never>?
    private var subtitleClock: Timer?
    private var autoPicked = false
    private var userPickedSubtitle = false
    private var cueCache: [URL: [SubtitleCue]] = [:]
    /// QBB2-22: the parser's report for each file in cueCache.
    private var reportCache: [URL: SubtitleReport] = [:]
    private var syncTask: Task<Void, Never>?
    private var lastSyncAt: Date?
    private var syncRetry = 0
    private var resyncAfterSeek: Task<Void, Never>?
    private var hashedFor: URL?
    /// QBB2-16: when the pending start / reload began and the film's second then (cleared once it moves).
    private var pendingSince: Date?
    private var pendingBase: Double = 0
    private var seekDirection = 0
    private var seekAskedAt = Date.distantPast
    private var audioSwitchAt = Date.distantPast

    init(request: PlaybackRequest) {
        self.request = request
        let l = SourceSwitchLock()
        lock = l
        token = l.begin()
        if let runtime = request.details?.runtime, request.item.kind == .movie { duration = Double(runtime * 60) }
        let choice = PlaybackPrefs.shared.titles.choice(request.item.kind, request.item.tmdbID)
        subtitleTiming.setOffset(choice?.manualOffset ?? 0)
        if !PlaybackPrefs.shared.autoSync { syncState = .off }
    }

    var key: PlaybackKey { request.key }
    private var titleKind: MediaKind { request.item.kind }
    private var titleID: Int { request.item.tmdbID }

    /// The sound language the player ranks and picks by: his choice for this title, else his Settings choice
    /// (a dub), else the film's own language (item 27 / 40).
    private var audioTarget: String? {
        if let a = PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage { return a }
        return PlaybackPrefs.shared.audio.target(original: request.item.originalLanguage)
    }

    private var audioPreference: AudioPreference {
        if let a = PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage {
            return a == "ar" ? .arabic : (a == "tr" ? .turkish : .original)
        }
        return ArabicDubFirst.preference(PlaybackPrefs.shared.audio, on: PlaybackPrefs.shared.arabicDubFirst)
    }

    /// QBB2-15: the languages VLC opens a file on, in the pick's order (dub he prefers, then the film's own).
    private var startAudioLanguages: [String] {
        StartAudioLanguages.codes(original: request.item.originalLanguage, preferred: audioPreference)
    }

    /// The Settings switch "شغّل المدبلج العربي أول", unless he chose a sound language for this title himself.
    private var arabicDubFirst: Bool {
        PlaybackPrefs.shared.arabicDubFirst && PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage == nil
    }

    // MARK: preparing

    func start(addons: [InstalledAddon], tmdb: TMDBClient) {
        didStart = true
        lastAddons = addons
        lastTMDB = tmdb
        if !watching {
            watching = true
            MainWatchdog.shared.onBlocked = { [weak self] ms in
                self?.note(self?.currentURL ?? URL(fileURLWithPath: "/"), "main thread blocked \(ms) ms")
            }
            MainWatchdog.shared.start()
        }
        task?.cancel()
        task = Task { [weak self] in await self?.prepare(addons: addons, tmdb: tmdb) }
    }

    /// The failure screen's way on, or back from the background with everything failed: a clean new round (no
    /// failure mark is kept from the round before: item 35).
    func retry(addons: [InstalledAddon], tmdb: TMDBClient) {
        stopEngine()
        fetchTask?.cancel()
        answered = []
        found = 0
        progress = 0
        quality = nil
        failures = [:]
        removed = []
        phase = .searching
        start(addons: addons, tmdb: tmdb)
    }

    private func prepare(addons: [InstalledAddon], tmdb: TMDBClient) async {
        token = lock.begin()
        AudioSession.shared.activate()
        _ = await StreamCache.shared.start()
        guard !closed, !Task.isCancelled else { return }
        loadSegments(tmdb: tmdb)
        loadAdvisory(tmdb: tmdb)
        if let direct = request.direct {
            await prepareDirect(direct)
            return
        }
        let streamAddons = addons.filter { $0.manifest.hasStreams }
        guard !streamAddons.isEmpty else {
            phase = .noAddons
            return
        }
        phase = .searching
        let item = request.item
        let type = item.kind == .movie ? "movie" : "series"
        let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID)
        guard !Task.isCancelled else { return }
        let imdbSID = imdb.map { StremioID.make(imdb: $0, season: request.season, episode: request.episode) }
        let tmdbSID = StremioID.make(imdb: "tmdb:\(item.tmdbID)", season: request.season, episode: request.episode)
        loadSubtitles(addons: addons, type: type, ids: [imdbSID, tmdbSID].compactMap { $0 })
        // QBB2-16: SubSource first (his own key), beside the subtitle add-ons.
        loadSubSource(imdb: imdb)
        if subtitleSearches == 0 { subtitlesSearchDone = true }
        // Every add-on is asked with every id style it accepts (IMDb and TMDB): many Arabic titles have no IMDb id,
        // and some add-ons only know TMDB ids (item 39). Answers are merged; the same link twice counts once.
        var jobs: [(InstalledAddon, String)] = []
        for a in streamAddons {
            if let sid = imdbSID, a.manifest.supportsStream(type: type, id: sid) { jobs.append((a, sid)) }
            let explicitTMDB = (a.manifest.streamPrefixes ?? a.manifest.idPrefixes)?.contains { "tmdb:".hasPrefix($0) || $0.hasPrefix("tmdb") } ?? false
            if (explicitTMDB || imdbSID == nil), a.manifest.supportsStream(type: type, id: tmdbSID),
               a.manifest.streamPrefixes ?? a.manifest.idPrefixes != nil {
                jobs.append((a, tmdbSID))
            }
        }
        guard !jobs.isEmpty else {
            phase = .noMatch
            return
        }
        collected = []
        addonOrder = []
        candidates = []
        answeredAddonIDs = []
        waitingForPick = false
        manualRound = false
        wordRule = SourceWordRule(PlaybackPrefs.shared.sourceChoice == .keyword ? PlaybackPrefs.shared.sourceWord : "")
        wordHits = [:]
        bingeFrom = continuingSource()
        probes = [:]
        measures = [:]
        measuring = []
        measureStarted = []
        firstFoundAt = nil
        measuringCount = 0
        tried = []
        tryLog = []
        demotedTiers = []
        sourceNumber = 1
        installed = false
        userTookOver = false
        answeredCount = 0
        addonsDone = false
        attempt = nil
        attemptNote = nil
        addonsAsked = jobs.count
        let total = jobs.count
        let client = PlaybackServices.addonClient
        // QBB2-14: torrent results only when he connected a debrid service (they are played through it).
        let torrents = DebridStore.shared.active != nil && !PlaybackPrefs.shared.hideTorrent
        fetchTask?.cancel()
        round += 1
        let thisRound = round
        fetchTask = Task { [weak self] in
            await withTaskGroup(of: (String, String, [AddonStream]).self) { group in
                for (addon, sid) in jobs {
                    // Each add-on has its own 10 s: one slow or broken add-on never holds the others (item 29).
                    group.addTask {
                        let s = (try? await client.streams(addon, type: type, id: sid, timeout: 10, torrents: torrents)) ?? []
                        return (addon.manifest.name, addon.manifest.id, s)
                    }
                }
                for await result in group {
                    guard !Task.isCancelled else { return }
                    await self?.answer(result.0, result.2, of: total, round: thisRound, addonID: result.1)
                }
            }
            await self?.allAnswered(round: thisRound)
        }

        // QBB2-32: «أختار بنفسي»: the list opens by itself and fills as the add-ons answer; nothing opens until his
        // tap (pick(_:) takes it from there, the same as a pick on the preparing screen today).
        if PlaybackPrefs.shared.sourceChoice == .manual {
            manualRound = true
            waitingForPick = true
            note(URL(fileURLWithPath: "/source-choice"), "source choice: manual, waiting for his pick")
            return
        }
        if let b = bingeFrom { note(URL(fileURLWithPath: "/source-choice"), "next episode: same source as S\(b.season)E\(b.episode) first") }

        phase = .checking
        let start = PlaybackServices.resume.resume(key) ?? 0
        var fallback: (PlayerEngine, Int)?
        var chosen: (PlayerEngine, Int)?
        var afterFallback = 0
        // QBB2-14: one budget for all the tries (75 s), then the failure screen with its list of sources; the first
        // link gets 20 s, each one after it 12 s (was 25/25/15 each, with no total: 5-6 min on dead links).
        let budget = Date().addingTimeInterval(TryBudget.total)
        while !Task.isCancelled, !closed, !userTookOver {
            if budget.timeIntervalSinceNow <= 0 { break }
            guard let next = nextCandidate() else {
                if addonsDone && !probesPending { break }
                try? await Task.sleep(nanoseconds: 60_000_000)
                continue
            }
            let s = candidates[next]
            guard let limit = TryBudget.timeout(attempt: tried.count + 1, left: budget.timeIntervalSinceNow) else { break }
            tried.insert(s.url)
            sourceNumber = tried.count
            guard lock.beginSwitch(token, tried.count == 1 ? .preparing : .languageMismatch) else { break }
            attempt = s
            attemptNote = nil
            measuringCount = 0
            let raced = await openWithRace(s, index: next, at: start, timeout: limit)
            let outcome = raced.map { (engine: $0.engine, missing: $0.missing) }
            let won = raced?.index ?? next
            attempt = nil
            attemptNote = nil
            attemptLive = nil
            lock.endSwitch(token)
            // A 4K link that timed out: the other 4K links go to the end (the likeliest to time out too).
            // (A torrent the debrid service did not have ready says nothing about the other 4K links.)
            if outcome == nil, failures[s.url] == .slow, !LinkCheck.isMagnet(s.url), SourceTier.of(s.quality) == .uhd,
               !demotedTiers.contains(.uhd) {
                demotedTiers.insert(.uhd)
                candidates = SourceList.demote(candidates, tiers: demotedTiers, keep: tried)
                note(s.url, "4K slow: other 4K links moved last")
            }
            withAnimation(Motion.smoothOut(0.3)) {
                progress = min(0.95, max(progress, 0.45 + 0.5 * Double(tried.count) / Double(max(tried.count + 1, candidates.count))))
            }
            guard let o = outcome else {
                if fallback != nil { afterFallback += 1 }
                if fallback != nil && afterFallback >= 3 { break }
                continue
            }
            if o.missing {
                if fallback == nil { fallback = (o.engine, won) } else { discard(o.engine); afterFallback += 1 }
                if afterFallback >= 3 { break }
                continue
            }
            chosen = (o.engine, won)
            break
        }
        if chosen != nil, let f = fallback {
            discard(f.0)
            fallback = nil
        }
        if closed || Task.isCancelled || userTookOver {
            if let c = chosen { discard(c.0) }
            if let f = fallback { discard(f.0) }
            return
        }
        guard let pick = chosen ?? fallback else {
            withAnimation(Motion.fade) { progress = 1 }
            phase = candidates.isEmpty ? .noMatch : .failed
            return
        }
        if candidates.indices.contains(pick.1), handOff(candidates[pick.1].url) {
            discard(pick.0)
            return
        }
        install(pick.0, url: candidates.indices.contains(pick.1) ? candidates[pick.1].url : nil)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        guard !closed else { return }
        reveal()
    }

    /// One link (the website's open-in-app, or a download on the phone): same rules, behind the same screen.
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
        addonsDone = true
        phase = .checking
        if !request.localSubtitles.isEmpty {
            addonSubtitles = request.localSubtitles
            buildSubtitles()
        }
        loadSubSource(imdb: nil)
        received(s.addonName, [s], done: 1, of: 1)
        tried.insert(s.url)
        guard lock.beginSwitch(token, .preparing) else { return }
        let start = PlaybackServices.resume.resume(key) ?? 0
        let o = await open(s, at: start, timeout: 25)
        lock.endSwitch(token)
        if closed || Task.isCancelled || userTookOver {
            if let o { discard(o.engine) }
            return
        }
        guard let o else {
            withAnimation(Motion.fade) { progress = 1 }
            phase = .failed
            return
        }
        if handOff(s.url) {
            discard(o.engine)
            return
        }
        install(o.engine, url: s.url)
        installed = true
        withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
        reveal()
    }

    /// The working link opens in his default outside player when he chose one and it is still installed.
    /// A file on the phone or a link the player cannot take stays in the app's own player.
    private func handOff(_ url: URL) -> Bool {
        guard let p = ExternalPlayers.preferred else { return false }
        let link = resolvedURLs[url] ?? url
        guard ExternalPlayers.open(p, stream: link, subtitle: handOffSubtitle) else { return false }
        handedOff = true
        return true
    }

    /// The add-on subtitle chosen now, as a link an outside player can open. (QBB2-16: a SubSource file is not one.)
    private var handOffSubtitle: URL? {
        if case .addon(let u) = subtitles.first(where: { $0.id == currentSubtitle })?.source, u.scheme != SubSource.scheme,
           let sc = u.scheme?.lowercased(), sc == "http" || sc == "https" { return u }
        return nil
    }

    /// QBB2-67: the playing film's link for an outside player: the source's resolved http(s) link. Nil for a
    /// downloaded film (a file on the phone), the phone's own inside server, or before a source plays.
    var externalLink: URL? {
        if request.direct?.url.isFileURL == true { return nil }
        guard let origin = engineOrigin ?? currentURL else { return nil }
        let link = resolvedURLs[origin] ?? origin
        guard !link.isFileURL, let sc = link.scheme?.lowercased(), sc == "http" || sc == "https" else { return nil }
        let host = link.host?.lowercased() ?? ""
        guard !host.isEmpty, host != "localhost", host != "127.0.0.1", host != "::1" else { return nil }
        return link
    }

    /// QBB2-67: «فتح في مشغّل آخر» from the controls: our film pauses at its second (saved), then the link (and the
    /// add-on subtitle chosen) goes to that player. The player here stays as it is, paused, for his return.
    @discardableResult
    func openExternally(_ p: ExternalPlayer) -> Bool {
        guard let link = externalLink else { return false }
        if isPlaying, let e = engine {
            isPlaying = false
            e.pause()
            stall.reset()
            buffering = false
        }
        savePosition(flush: true)
        return ExternalPlayers.open(p, stream: link, subtitle: handOffSubtitle)
    }

    private func answer(_ name: String, _ streams: [AddonStream], of total: Int, round r: Int, addonID: String) {
        guard r == round else { return }
        answeredCount += 1
        answeredAddonIDs.insert(addonID)
        received(name, streams, done: answeredCount, of: total)
    }

    private func allAnswered(round r: Int) {
        guard r == round else { return }
        addonsDone = true
        // QBB2-32: «أختار بنفسي» and nothing came: the same "no sources" screen as the automatic pick shows.
        if waitingForPick, candidates.isEmpty, !userTookOver {
            waitingForPick = false
            withAnimation(Motion.fade) { progress = 1 }
            phase = .noMatch
        }
    }

    // MARK: QBB2-32: «اختيار المصدر» and the next episode on the same source

    private var showKey: String { "\(ProfileLocation.shared.activeID)|\(titleID)" }

    /// The last episode's source, when this episode is the one right after it (the next-episode card, the end card,
    /// auto next, or the next one opened from the page). Not in «أختار بنفسي» (he picks there).
    private func continuingSource() -> LastSource? {
        guard titleKind == .tv, PlaybackPrefs.shared.sourceChoice != .manual,
              let s = request.season, let e = request.episode,
              let last = Self.lastSources[showKey], last.isFollowed(by: s, e) else { return nil }
        return last
    }

    /// Kept for the next episode whenever a source of an episode starts playing (his pick or the automatic one).
    private func rememberSource(_ url: URL?) {
        guard titleKind == .tv, let url, let s = request.season, let e = request.episode,
              let stream = candidates.first(where: { $0.url == url }) else { return }
        Self.lastSources[showKey] = LastSource(stream, season: s, episode: e)
    }

    /// The pick his preference makes before the usual one: the same release as the last episode, then his word.
    /// .automatic = no preference applies (the usual pick); .wait = still waiting (bounded) for the add-ons.
    private func preferredCandidate() -> SourceChoiceDecision {
        guard !installed, let found = firstFoundAt else { return .automatic }
        let eligible = candidates.map { c -> Bool in
            if tried.contains(c.url) { return false }
            if case .some(.dead) = probes[c.url] { return false }
            return true
        }
        let waited = Date().timeIntervalSince(found)
        if let b = bingeFrom, let s = request.season, let e = request.episode {
            let d = SourceChoice.binge(candidates, eligible: eligible, last: b, season: s, episode: e,
                                       addonAnswered: answeredAddonIDs.contains(b.addonID), allAnswered: addonsDone, waited: waited)
            // QBB2-63: the last episode's release only while it fits «جودة البث» now (he may have lowered it since).
            if case .pick(let i) = d, !PlaybackPrefs.shared.data.allows(SourceTier.of(candidates[i].quality)) {
                // falls through to his word, then the setting's own order
            } else if d != .automatic {
                return d
            }
        }
        if !wordRule.isEmpty {
            return SourceChoice.keyword(candidates, eligible: eligible, rule: wordRule, allAnswered: addonsDone, waited: waited,
                                        matches: { c in
                                            if let hit = self.wordHits[c.url] { return hit }
                                            let hit = self.wordRule.matches(c)
                                            self.wordHits[c.url] = hit
                                            return hit
                                        })
        }
        return .automatic
    }

    private func received(_ name: String, _ incoming: [AddonStream], done: Int, of total: Int) {
        // QBB2-14: "إخفاء روابط التورنت": torrent results and debrid resolve links are left out entirely.
        let streams = PlaybackPrefs.shared.hideTorrent ? incoming.filter { !LinkCheck.isTorrent($0.url) } : incoming
        collected += streams
        if let id = streams.first?.addonID, !addonOrder.contains(id) { addonOrder.append(id) }
        // Arabic dub first only changes the try order before the film starts (never switches a playing film).
        // QBB2-30: "HDR / Dolby أولاً" (off by default) lifts real-HDR sources (MP4 / HLS) before the 4K demote.
        let order = SourceList.tryOrder(SourceList.rows(collected, original: audioTarget, removed: removed), profile: PlaybackPrefs.shared.data)
        let hdrOrder = HDRFirst.order(order, on: hdrFirstActive, hdrEligible: true, original: audioTarget, contentTypes: probedTypes)
        let ranked = ArabicDubFirst.order(SourceList.demote(hdrOrder, tiers: demotedTiers),
                                          on: arabicDubFirst && !installed).map(\.stream)
        if installed {
            // After the start the order never changes (the one playing keeps its place); new links go last.
            let known = Set(candidates.map(\.url))
            candidates += ranked.filter { !known.contains($0.url) }
        } else {
            // The links already tried keep their place at the front (so `tried` and indexes stay right).
            let done = candidates.filter { tried.contains($0.url) }
            let doneSet = Set(done.map(\.url))
            candidates = done + ranked.filter { !doneSet.contains($0.url) }
        }
        refreshRows()
        if firstFoundAt == nil, !candidates.isEmpty { firstFoundAt = Date() }
        let toMeasure = measureSet()
        for c in candidates where probes[c.url] == nil { probe(c, measure: toMeasure.contains(c.url)) }
        // Links that became one of the best few after their plain check started are measured too.
        for c in candidates where toMeasure.contains(c.url) && !measureStarted.contains(c.url) { probe(c, measure: true) }
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) {
            if !streams.isEmpty && !answered.contains(name) { answered.append(name) }
            found = rows.count
            progress = max(progress, 0.45 * Double(done) / Double(max(1, total)))
        }
    }

    private func refreshRows() {
        rows = SourceList.rows(candidates, original: audioTarget, removed: removed)
    }

    /// QBB2-30: the switch is on, the phone shows HDR now, and the film has not started (never re-orders a playing one).
    private var hdrFirstActive: Bool { PlaybackPrefs.shared.hdrFirst && !installed && HDRSupport.eligible }

    /// QBB2-30: the host's type of each checked link (for the engine choice and the compare card).
    var probedTypes: [URL: String] { probeInfo.compactMapValues { $0.type } }

    /// QBB2-30: the type the quick check read for one link, nil when not checked yet.
    func probedType(_ url: URL) -> String? { probeInfo[url]?.type }

    // MARK: quick checks (in parallel; they never hold the first link: item "fast start")

    /// The best link to open now. The first link opens at once, without waiting for its check (old QB's speed); a
    /// check that comes back dead stops it while it opens. Later links skip the ones known dead.
    private func nextCandidate() -> Int? {
        var rankFirst: Int?
        for (i, c) in candidates.enumerated() where !tried.contains(c.url) {
            if case .some(.dead) = probes[c.url] { continue }
            rankFirst = i
            break
        }
        guard let rankFirst else { return nil }
        // QBB2-32: the same release as the last episode, then his word («فضّل كلمة»); nothing in time → as before.
        switch preferredCandidate() {
        case .pick(let i):
            measuringCount = 0
            if i != rankFirst { note(candidates[i].url, "picked by his source choice (rank first was #\(rankFirst + 1))") }
            return i
        case .wait:
            return nil
        case .automatic:
            break
        }
        // QBB2-30: with "HDR / Dolby أولاً" a real-HDR source at the front is tried as it is (the measured pick by
        // picture group would put a 1080p first on the balanced setting).
        if hdrFirstActive, HDRFirst.isRealHDR(candidates[rankFirst], contentType: probedType(candidates[rankFirst].url)) {
            return rankFirst
        }
        // QBB2-16: the highest picture whose link was measured fast enough for its bitrate; the first pick waits
        // up to 2.5 s for the measurements, then (or when nothing is fast enough) the rank order as before.
        guard SourcePick.enabled, let found = firstFoundAt else { return rankFirst }
        let pool = pickerPool()
        switch SourcePick.choose(pool.candidates, measures: pool.measures, pending: pool.pending, skip: pool.skip,
                                 profile: PlaybackPrefs.shared.data, filmSeconds: duration > 60 ? duration : nil,
                                 waited: Date().timeIntervalSince(found)) {
        case .pick(let i):
            measuringCount = 0
            if i != rankFirst { note(candidates[i].url, "picked by measure (rank first was #\(rankFirst + 1))") }
            return i
        case .wait:
            measuringCount = pool.pending.count
            return nil
        case .rankOrder:
            measuringCount = 0
            return rankFirst
        }
    }

    /// QBB2-16: links never measured: torrents, debrid resolve links (each request adds the torrent), not http.
    private func measurable(_ s: AddonStream) -> Bool {
        guard let scheme = s.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !LinkCheck.isTorrent(s.url) && !LinkCheck.isDebridResolve(s.url) && !LinkCheck.isMagnet(s.url)
    }

    /// The candidates as the picker sees them. With "شغّل المدبلج العربي أول" on, only the Arabic-dub links are
    /// picked among while there are any (the language comes before the picture, as in the try order).
    private func pickerPool() -> (candidates: [SourcePick.Candidate], measures: [Int: ProbeMeasure], pending: Set<Int>, skip: Set<Int>) {
        // (Also when his sound language is Arabic: an Arabic-dub 1080p beats a Turkish 4K.)
        let arabicOnly = (arabicDubFirst || audioTarget == "ar") && !installed
            && candidates.contains { SourceList.row($0).languages.contains("ar") }
        var list: [SourcePick.Candidate] = []
        var m: [Int: ProbeMeasure] = [:]
        var pending = Set<Int>()
        var skip = Set<Int>()
        for (i, c) in candidates.enumerated() {
            list.append(SourcePick.Candidate(tier: SourceTier.of(c.quality), host: c.url.host ?? "", measurable: measurable(c),
                                             size: c.videoSize ?? probeInfo[c.url]?.size ?? nil))
            if let x = measures[c.url] { m[i] = x }
            if measuring.contains(c.url) { pending.insert(i) }
            var out = tried.contains(c.url)
            if case .some(.dead) = probes[c.url] { out = true }
            if arabicOnly, !SourceList.row(c).languages.contains("ar") { out = true }
            if out { skip.insert(i) }
        }
        return (list, m, pending, skip)
    }

    /// The links to measure now (the best few of each picture group, two per host), never more than the budget.
    private func measureSet() -> Set<URL> {
        guard SourcePick.enabled, !installed else { return [] }
        let budget = SourcePick.budget(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData)
        let left = budget.count - measureStarted.count
        guard left > 0 else { return [] }
        let open = candidates.filter { !tried.contains($0.url) && !measureStarted.contains($0.url) }
        let list = open.map { SourcePick.Candidate(tier: SourceTier.of($0.quality), host: $0.url.host ?? "",
                                                    measurable: measurable($0), size: $0.videoSize) }
        return Set(SourcePick.toMeasure(list, profile: PlaybackPrefs.shared.data, count: left).map { open[$0].url })
    }

    /// QBB2-16: the link raced beside one that shows no picture after 5 s: the picker's best other link (fast
    /// measured first), never a torrent or a debrid link.
    private func raceCandidate(excluding url: URL) -> Int? {
        let pool = pickerPool()
        var skip = pool.skip
        for (i, c) in candidates.enumerated() where c.url == url || !measurable(c) { skip.insert(i) }
        if case .pick(let i) = SourcePick.choose(pool.candidates, measures: pool.measures, pending: [], skip: skip,
                                                 profile: PlaybackPrefs.shared.data, filmSeconds: nil, waited: 99) {
            return i
        }
        return candidates.indices.first { !skip.contains($0) }
    }

    /// QBB2-16: the try, and if it shows no picture after 5 s, the next good link opened beside it (muted, hidden);
    /// the first with a picture wins and the other is let go. A first link that fails before 5 s ends the try
    /// as before (the loop goes on to the next).
    private func openWithRace(_ s: AddonStream, index: Int, at start: Double, timeout: TimeInterval) async
        -> (engine: PlayerEngine, missing: Bool, index: Int)? {
        final class Flag { var raced = false }
        let flag = Flag()
        return await withTaskGroup(of: (Int, (engine: PlayerEngine, missing: Bool)?).self,
                                   returning: ((engine: PlayerEngine, missing: Bool, index: Int)?).self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self else { return (index, nil) }
                return (index, await self.open(s, at: start, timeout: timeout, skippable: true))
            }
            group.addTask { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, !self.closed, !self.userTookOver, SourcePick.enabled,
                      !self.skipRequested, timeout > 8, let j = self.raceCandidate(excluding: s.url) else { return (-1, nil) }
                flag.raced = true
                let r = self.candidates[j]
                self.tried.insert(r.url)
                self.sourceNumber = self.tried.count
                self.note(r.url, "no picture after 5 s: opened beside it")
                return (j, await self.open(r, at: start, timeout: max(6, timeout - 5), racing: true))
            }
            // QBB2-19: a hard end for the whole try, whatever it waits on: past it both opens are cancelled and the
            // loop goes on to the next link (the try can never hold the screen on one source).
            let hard = TryBudget.hardLimit(timeout)
            group.addTask { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(hard * 1_000_000_000))
                return (-2, nil)
            }
            var winner: (engine: PlayerEngine, missing: Bool, index: Int)?
            var extra: [PlayerEngine] = []
            var finished = 0
            var stopping = false
            for await (i, o) in group {
                if i == -2 {
                    if !stopping, winner == nil, finished < 2 {
                        note(s.url, String(format: "hard limit %.0fs: let go", hard))
                        if !closed, !userTookOver, failures[s.url] == nil { failures[s.url] = .slow }
                    }
                    group.cancelAll()
                    continue
                }
                finished += 1
                if let o {
                    if winner == nil {
                        winner = (o.engine, o.missing, i)
                        stopping = true
                        group.cancelAll()
                    } else {
                        extra.append(o.engine)
                    }
                } else if i == index && !flag.raced {
                    stopping = true
                    group.cancelAll()
                }
                // Both opens are done: the hard-limit timer is let go too.
                if finished >= 2 {
                    stopping = true
                    group.cancelAll()
                }
            }
            extra.forEach { discard($0) }
            if let w = winner, w.index != index { note(candidates[w.index].url, "won the race") }
            return winner
        }
    }

    private var probesPending: Bool {
        candidates.contains { c in
            guard !tried.contains(c.url) else { return false }
            if case .some(.pending) = probes[c.url] { return true }
            return false
        }
    }

    private enum Probe: Equatable {
        case pending(Date), alive, dead, unknown
    }

    private static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.timeoutIntervalForResource = 5
        c.httpMaximumConnectionsPerHost = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// QBB2-16: the measuring checks: two per host at most.
    private static let measureSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.timeoutIntervalForResource = 5
        c.httpMaximumConnectionsPerHost = 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private func probe(_ s: AddonStream, measure: Bool = false) {
        if LinkCheck.expired(s.url) {
            probes[s.url] = .dead
            removed.insert(s.url)
            return
        }
        guard let scheme = s.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            probes[s.url] = .unknown
            return
        }
        // QBB2-14: a debrid resolve link is not checked: each request makes the service add that torrent, and dozens
        // at once on one host draw rate limits. It is followed once, when it is opened.
        if LinkCheck.isDebridResolve(s.url) {
            probes[s.url] = .unknown
            return
        }
        let url = s.url
        let headers = s.headers
        let measureBytes = measure ? SourcePick.budget(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData).bytes : 0
        if measure {
            measureStarted.insert(url)
            measuring.insert(url)
        }
        let already = probes[url] != nil
        if !already { probes[url] = .pending(Date()) }
        let session = measure ? Self.measureSession : Self.probeSession
        Task { [weak self] in
            // QBB2-13: the same single quick request also reads the first 1 KB of the answer (off the main thread),
            // so a web page sent with a video-looking type (or a tiny error file) is skipped like a dead link.
            // QBB2-16: for the best few links it reads a little more and times the host (answer and speed).
            var h: LinkCheck.Head
            var ttfb: Int?
            var kbps: Double?
            if measure {
                let m = await LinkCheck.measure(url: url, headers: headers, session: session, timeout: 4, bytes: measureBytes)
                (h, ttfb, kbps) = (m.head, m.firstByteMs, m.kbps)
            } else {
                h = await LinkCheck.readHead(url: url, headers: headers, session: session, timeout: 4)
            }
            let status = h.status
            let type = h.contentType
            let size = h.size
            guard let self else { return }
            let verdict = LinkCheck.verdict(h, url: url)
            if measure {
                self.measuring.remove(url)
                self.measures[url] = ProbeMeasure(alive: verdict == .alive, firstByteMs: ttfb, kbps: kbps, size: size)
                self.note(url, "measure \(ttfb.map { "\($0) ms" } ?? "-") \(kbps.map { String(format: "%.0f kbit/s", $0) } ?? "-")")
                // A plain check of this link ran already (or still runs): that one gives the verdict.
                if already { return }
            }
            self.probeInfo[url] = (size, type)
            if verdict == .alive, let final = h.finalURL, final != url, final.scheme?.lowercased().hasPrefix("http") == true {
                self.resolvedURLs[url] = final
            }
            let page = verdict == .dead && LinkCheck.verdict(status: status, contentType: type) == .alive
            switch verdict {
            case .alive: self.probes[url] = .alive
            case .dead:
                // No connection at all is never "dead" (one network blip must not mark every source: item 35).
                guard NetPath.shared.online else { self.probes[url] = .unknown; return }
                self.note(url, "dead-check \(status.map(String.init) ?? "-") \(type ?? "-")")
                self.probes[url] = .dead
                if !self.tried.contains(url) {
                    self.removed.insert(url)
                    self.refreshRows()
                } else {
                    self.failures[url] = page ? .notVideo : Self.failure(status: status, type: type)
                }
            case .unknown: self.probes[url] = .unknown
            }
        }
    }

    private static func failure(status: Int?, type: String?) -> SourceFailure {
        let t = (type ?? "").lowercased()
        if t.hasPrefix("text/html") || t.hasPrefix("application/json") { return .notVideo }
        if let s = status, s >= 400 { return .refused }
        return .broken
    }

    /// Opens one link under the current picture, muted. Returns the engine once it shows real frames, with
    /// `missing` true when every sound track is labeled in another language than the one wanted.
    private func open(_ stream: AddonStream, at start: Double, timeout: TimeInterval, byUser: Bool = false,
                      skippable: Bool = false, racing: Bool = false) async -> (engine: PlayerEngine, missing: Bool)? {
        // A new try starts with no "مصدر ثاني" pending (one pressed for the link before never stops this one).
        // (QBB2-16: a link raced beside it leaves that to the main try.)
        if !racing {
            skipRequested = false
            skipping = false
        }
        // Wait (briefly) for an older VLC copy closing the same link, so it is never opened twice at once.
        // QBB2-14: only that link waits (was: any VLC copy closing any link held every open up to 3 s).
        var waited = 0
        // (fixes34: a VLC copy may have been reading the link's resolved host, the debrid file link, instead.)
        func closingSame() -> Bool { VLCEngine.isStopping(stream.url) || resolvedURLs[stream.url].map(VLCEngine.isStopping) == true }
        while closingSame(), waited < 30, !closed, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000); waited += 1 }
        // QBB2-14: the link the file is really read from (a debrid link followed once; a redirect the check saw).
        let tryEnd = Date().addingTimeInterval(timeout)
        guard let origin = await resolveOrigin(stream, timeout: timeout) else {
            // "مصدر ثاني" while a torrent was being readied: let go, not blamed.
            if skippable && skipRequested { note(stream.url, "skipped"); return nil }
            if !closed, !Task.isCancelled, NetPath.shared.online, failures[stream.url] == nil { failures[stream.url] = .broken }
            return nil
        }
        // QBB2-30: a link whose name says nothing (no extension) waits a moment (1.2 s at most) for its quick check,
        // whose type (MP4 / QuickTime / HLS) can send it to AVPlayer.
        if EngineChoice.pick(url: stream.url) == .vlc, stream.url.pathExtension.isEmpty, probeInfo[stream.url] == nil,
           case .some(.pending) = probes[stream.url], !nativeFailed.contains(stream.url) {
            var w = 0
            while probeInfo[stream.url] == nil, w < 12, !closed, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000); w += 1 }
        }
        let openTimeout = max(3, tryEnd.timeIntervalSinceNow)
        // The engine is picked by the add-on's own link (its file name), as before; QBB2-30: a link whose name says
        // nothing goes to AVPlayer when the quick check's type is MP4 / QuickTime / HLS.
        let probed = probedType(stream.url)
        let choice = EngineChoice.pick(url: stream.url, contentType: probed, nativeFailed: nativeFailed.contains(stream.url))
        let typeOnly = choice == .native && EngineChoice.byTypeOnly(url: stream.url, contentType: probed)
        if typeOnly { note(stream.url, "AVPlayer by type \(EngineChoice.kind(probed))") }
        let e: PlayerEngine
        if choice == .native { e = NativeEngine() } else {
            let vlc = VLCEngine()
            vlc.startAudioLanguages = startAudioLanguages
            e = vlc
        }
        // AVPlayer keeps following the add-on's link itself (as before); the cache (VLC) reads the file's host.
        var playURL = choice == .native && !LinkCheck.isTorrent(stream.url) ? stream.url : origin
        var cached: CachedStream?
        let scheme = origin.scheme?.lowercased() ?? ""
        if choice == .vlc, scheme == "http" || scheme == "https", !stream.url.path.lowercased().contains(".m3u8"),
           !origin.path.lowercased().contains(".m3u8"),
           let c = StreamCache.shared.open(origin: origin, headers: stream.headers, contentType: probeInfo[stream.url]?.type,
                                           aheadSeconds: ReadAhead.seconds(profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData),
                                           profile: PlaybackPrefs.shared.data, lowData: NetPath.shared.lowData) {
            playURL = c.url
            cached = c.stream
        }
        let v = e.view
        v.frame = container.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(v, at: 0)
        e.load(url: playURL, headers: cached == nil ? stream.headers : [:], start: start, muted: true,
               maxHeight: PlaybackPrefs.shared.data.maxHeight)
        let began = Date()
        let deadline = began.addingTimeInterval(openTimeout)
        var end = "timeout"
        var liveAt = Date.distantPast
        var liveBytes: Int64 = 0
        var liveSpeed: Double?
        while Date() < deadline {
            if closed || Task.isCancelled || (userTookOver && !byUser) { end = "cancelled"; break }
            if skippable && skipRequested { end = "skipped"; break }
            let got = cached?.fetchedBytes ?? e.readBytes
            // QBB2-16: almost nothing came in 6 s: the host is too slow for this film, let it go now (was: the
            // whole 20 s). Bytes coming but no picture yet: it keeps its full time.
            if (skippable || racing), !byUser, !e.hasPicture, Date().timeIntervalSince(began) > 6, let got, got < 256 * 1024 {
                end = "slow-start"
                break
            }
            // QBB2-16: the status line's time and speed, refreshed about once a second (main try only).
            if !racing, Date().timeIntervalSince(liveAt) >= 1 {
                if let got, liveAt != .distantPast {
                    let v = Double(max(0, got - liveBytes)) / Date().timeIntervalSince(liveAt)
                    liveSpeed = liveSpeed.map { $0 * 0.5 + v * 0.5 } ?? v
                }
                liveBytes = got ?? 0
                liveAt = Date()
                let secs = Int(Date().timeIntervalSince(began))
                var text = L("%@ث", "\(secs)")
                if let v = liveSpeed { text += " · " + PreparingView.isolate(String(format: "%.1f MB/s", v / 1_048_576)) }
                if attemptLive != text { attemptLive = text }
            }
            if case .some(.dead) = probes[stream.url] { end = "dead-check"; break }
            // QBB2-30: AVPlayer was chosen by the host's type only and shows nothing after 10 s: VLC takes over now
            // (AVPlayer waits instead of failing on a host it cannot read well).
            if typeOnly, !e.hasPicture, Date().timeIntervalSince(began) > 10, !nativeFailed.contains(stream.url) {
                nativeFailed.insert(stream.url)
                discard(e)
                note(stream.url, "native by type: no picture in 10 s, VLC")
                return await open(stream, at: start, timeout: max(8, deadline.timeIntervalSinceNow), byUser: byUser,
                                  skippable: skippable)
            }
            if case .failed(let why) = e.state {
                end = why
                // The cache could not read this host in pieces: the same link, straight from the host.
                if let c = cached, c.failed {
                    cached = nil
                    StreamCache.shared.close(c)
                    discard(e)
                    note(stream.url, "cache refused, direct")
                    return await openDirect(stream, origin: origin, at: start, timeout: max(5, deadline.timeIntervalSinceNow), byUser: byUser)
                }
                // AVPlayer could not play the file: the same link in VLC.
                if choice == .native, !nativeFailed.contains(stream.url) {
                    nativeFailed.insert(stream.url)
                    discard(e)
                    note(stream.url, "native failed: \(why), VLC")
                    return await open(stream, at: start, timeout: max(8, deadline.timeIntervalSinceNow), byUser: byUser,
                                      skippable: skippable)
                }
                break
            }
            if e.hasPicture, e.state == .playing || e.state == .paused {
                note(stream.url, String(format: "played %.1fs %@", Date().timeIntervalSince(began), e.name))
                let names = e.audioTracks.map(\.name)
                let ids = e.audioTracks.map(\.id)
                var missing = false
                switch AudioTrackPicker.pick(names: names, ids: ids, original: request.item.originalLanguage, preferred: audioPreference) {
                case .pick(let id): if e.currentAudio != id { e.selectAudio(id) }
                case .missing: missing = true
                case .keep: break
                }
                quality = stream.quality
                // QBB2-13: the stream belongs to this engine only (was one shared slot that a later open could
                // hand to another engine, or leave open when this engine was thrown away).
                if let c = cached { engineCaches[ObjectIdentifier(e)] = (c, playURL) }
                return (engine: e, missing: missing)
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        note(stream.url, String(format: "%@ %.1fs", end, Date().timeIntervalSince(began)))
        if end != "cancelled" && end != "skipped" {
            // No connection: the link is not blamed (it is tried again when the network is back).
            if !NetPath.shared.online { tried.remove(stream.url) }
            else { failures[stream.url] = end == "timeout" || end == "slow-start" ? .slow : (end == "dead-check" ? (failures[stream.url] ?? .refused) : .broken) }
        }
        discard(e)
        if let c = cached { StreamCache.shared.close(c) }
        return nil
    }

    /// QBB2-14: "مصدر ثاني" while preparing: the link being tried now is let go (not marked as failed) and the next
    /// one starts at once. Does nothing mid-film or when he picked a link himself.
    func skipCurrentAttempt() {
        guard attempt != nil, !userTookOver, phase == .checking else { return }
        skipRequested = true
        skipping = true
        attemptNote = L("يتخطى…")
        Haptics.tick()
    }

    /// QBB2-14: one session for following a debrid link (the service may take a few seconds to answer).
    private static let resolveSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 15
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// QBB2-14: the link to read the file from. A debrid resolve link is followed once (one small request), and the
    /// file host it leads to is used from then on; Torrentio's "not ready" stand-in video is a failed try, not a film.
    /// Other links: the redirect the quick check saw, else the link itself. nil = this link can't be played now.
    private func resolveOrigin(_ stream: AddonStream, timeout: TimeInterval) async -> URL? {
        if let r = resolvedURLs[stream.url] { return r }
        if LinkCheck.isMagnet(stream.url) { return await resolveTorrent(stream, timeout: timeout) }
        guard LinkCheck.isDebridResolve(stream.url) else { return stream.url }
        attemptNote = L("يجهّز التورنت عبر %@…", LinkCheck.debridService(of: stream.url) ?? "Debrid")
        defer { attemptNote = nil }
        let h = await LinkCheck.readHead(url: stream.url, headers: stream.headers, session: Self.resolveSession,
                                         timeout: min(12, max(3, timeout)))
        guard !closed, !Task.isCancelled else { return nil }
        guard let status = h.status else {
            note(stream.url, "debrid: no answer")
            failures[stream.url] = .slow
            return nil
        }
        let final = h.finalURL ?? stream.url
        if LinkCheck.isDebridPlaceholder(final) {
            note(stream.url, "debrid: not ready (\(final.lastPathComponent))")
            failures[stream.url] = .notVideo
            return nil
        }
        if LinkCheck.verdict(h, url: final) == .dead {
            note(stream.url, "debrid: \(status)")
            failures[stream.url] = .refused
            return nil
        }
        if final != stream.url { resolvedURLs[stream.url] = final }
        probeInfo[stream.url] = (h.size, h.contentType)
        return final
    }

    /// QBB2-14: a torrent result (the app's own magnet) is handed to his debrid service only now, when it is tried:
    /// the service gets it, the file is picked, and a plain link comes back within this try's time. A torrent the
    /// service does not have ready (not cached) is let go and the next link starts. "مصدر ثاني" stops the wait.
    private func resolveTorrent(_ stream: AddonStream, timeout: TimeInterval) async -> URL? {
        guard let active = DebridStore.shared.active else {
            note(stream.url, "torrent: no debrid service")
            failures[stream.url] = .refused
            return nil
        }
        let service = active.service
        attemptNote = L("يجهّز التورنت عبر %@…", service.name)
        defer { attemptNote = nil }
        // A little time is kept for the player to open the link the service gives.
        let deadline = Date().addingTimeInterval(max(3, timeout - 4))
        let outcome = await DebridStore.shared.resolver.resolve(
            service, key: active.key, magnet: stream.url, fileIndex: stream.fileIndex, fileName: stream.fileName,
            season: request.season, episode: request.episode, deadline: deadline,
            stop: { [weak self] in
                guard let me = self else { return true }
                return await me.torrentWaitOver()
            })
        guard !closed, !Task.isCancelled else { return nil }
        switch outcome {
        case .ready(let url):
            note(stream.url, "torrent via \(service.name): ready")
            resolvedURLs[stream.url] = url
            return url
        case .notReady:
            if skipRequested { return nil }
            note(stream.url, "torrent via \(service.name): not ready")
            failures[stream.url] = .slow
            return nil
        case .failed(let why):
            note(stream.url, "torrent: \(why)")
            failures[stream.url] = .refused
            return nil
        }
    }

    /// The torrent wait ends: the player closed, he pressed "مصدر ثاني", or the try was let go (QBB2-19).
    private func torrentWaitOver() -> Bool { closed || skipRequested || Task.isCancelled }

    /// The cache's stream (and its local link) of each engine opened but not installed yet, handed to `install`
    /// with that engine, or closed when the engine is thrown away (QBB2-13).
    private var engineCaches: [ObjectIdentifier: (stream: CachedStream, url: URL)] = [:]

    private func openDirect(_ stream: AddonStream, origin: URL, at start: Double, timeout: TimeInterval, byUser: Bool) async -> (engine: PlayerEngine, missing: Bool)? {
        let e = VLCEngine()
        e.startAudioLanguages = startAudioLanguages
        let v = e.view
        v.frame = container.bounds
        container.insertSubview(v, at: 0)
        e.load(url: origin, headers: stream.headers, start: start, muted: true, maxHeight: PlaybackPrefs.shared.data.maxHeight)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if closed || Task.isCancelled || (userTookOver && !byUser) { break }
            if e.state.isFailed { break }
            if e.hasPicture, e.state == .playing || e.state == .paused {
                quality = stream.quality
                return (engine: e, missing: false)
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        if NetPath.shared.online { failures[stream.url] = .broken }
        discard(e)
        return nil
    }

    private func note(_ url: URL, _ text: String) {
        let line = "\(url.lastPathComponent): \(text)"
        tryLog.append(line)
        if tryLog.count > 40 { tryLog.removeFirst(tryLog.count - 40) }
        NSLog("[QB player] %@", line)
    }

    private func discard(_ e: PlayerEngine) {
        e.onChange = nil
        e.shutdown()
        // An engine thrown away before it was installed (a fallback, a losing candidate): its stream stops too.
        if let c = engineCaches.removeValue(forKey: ObjectIdentifier(e)), c.stream !== cache {
            StreamCache.shared.close(c.stream)
        }
    }

    /// Puts an engine on top; the old one (if any) goes away after it.
    private func install(_ e: PlayerEngine, url: URL?) {
        let old = engine
        let oldCache = cache
        container.bringSubviewToFront(e.view)
        engine = e
        engineOrigin = url
        let mine = engineCaches.removeValue(forKey: ObjectIdentifier(e))
        cache = mine?.stream
        cacheURL = mine?.url
        currentURL = url ?? currentURL
        if let u = url { failures[u] = nil }
        rememberSource(url)
        meter.reset()
        readMeter.reset()
        e.onChange = { [weak self] in self?.engineChanged() }
        (e as? NativeEngine)?.onPiPChange = { [weak self] on in self?.pipActive = on }
        (e as? NativeEngine)?.preparePiP()
        if pipActive, !(e is NativeEngine) { pipActive = false }
        (e as? VLCEngine)?.onAudioDiagnostic = { [weak self] line in self?.showAudioDiagnostic(line) }
        if currentSubtitle.hasPrefix("e") { currentSubtitle = "off" }
        readTracks()
        syncFormat()
        if let old { discard(old) }
        if let oc = oldCache, oc !== cache { StreamCache.shared.close(oc) }
        e.setEmbeddedSubtitleDelay(subtitleTiming.total)
        // QBB2-13: fill the screen wins over the black-bar crop while it is on.
        if PlaybackPrefs.shared.fillScreen { e.setFill(true) } else if PlaybackPrefs.shared.cropBars { applyCrop() }
    }

    private func reveal() {
        lock.reveal(token)
        guard let e = engine else { return }
        e.setMuted(false)
        e.play()
        isPlaying = true
        stall.reset()
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
        UIApplication.shared.isIdleTimerDisabled = true
        startTicker()
        fileHash()
        warmQuick()
        scheduleSync(after: 1.5)
    }

    // MARK: while playing

    /// Audit fix 1: 4 times a second while the film plays, once a second while it is paused (the network pill,
    /// the away checks and a seek that lands while paused still follow, at a fraction of the wake-ups).
    static let tickerInterval = (playing: 0.25, paused: 1.0)

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: isPlaying ? Self.tickerInterval.playing : Self.tickerInterval.paused,
                      repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func engineChanged() {
        readTracks()
        syncFormat()
    }

    /// QBB2-30: the badges follow the engine's reading (published only when they change).
    private func syncFormat() {
        let b = engine?.nowPlaying ?? .none
        if b != nowPlaying { nowPlaying = b }
    }

    private func tick() {
        guard let e = engine, phase == .playing || phase == .switching else { return }
        if let d = e.duration, d > 0, abs(d - duration) > 1 { duration = d }
        if abs(e.time - time) >= 0.25 { time = e.time }
        // Audit fix 1: no 20 Hz subtitle clock while paused; the line still follows a seek made while paused.
        if !isPlaying { subtitleTick() }
        let behind = behindReturn(e.time)
        if (e.state == .playing || e.state == .paused), e.hasPicture, !e.seekPending, !reopening, !behind,
           !belowAnchor(e.time) { lastGoodSecond = e.time }
        // Network pill.
        let now = ProcessInfo.processInfo.systemUptime
        readMeter.feed(readBytes: e.readBytes, at: now)
        if let c = cache {
            meter.feed(readBytes: c.fetchedBytes, at: now)
            if duration > 0, c.size > 0 {
                let rate = Double(c.size) / duration
                if c.filmRate == nil || abs((c.filmRate ?? 0) - rate) > 1000 { c.filmRate = rate }
                meter.filmBytesPerSecond = rate
            }
            meter.ahead(seconds: c.aheadStored)
        } else {
            meter.feed(readBytes: e.readBytes, at: now)
            meter.ahead(seconds: e.loadedAhead)
        }
        countDataUsed(c: cache, e: e)
        // QBB2-14: published only when the pill's text changes (the raw reading differs almost every tick, which
        // rebuilt the whole screen 4 times a second even with the controls hidden).
        if NetworkMeter.speedText(netSpeed) != NetworkMeter.speedText(meter.bytesPerSecond) { netSpeed = meter.bytesPerSecond }
        if netAhead.map({ Int($0) }) != meter.aheadSeconds.map({ Int($0) }) { netAhead = meter.aheadSeconds }
        if stallSoon != meter.stallSoon { stallSoon = meter.stallSoon }
        guard phase == .playing else { return }
        // QBB2-20: no watchdog while paused or away from the app (a paused film came back at 0:00 after ~5 s away).
        let watch = AwayRecovery.watchdogsRun(playing: isPlaying, appActive: UIApplication.shared.applicationState == .active)
        // QBB2-29: back with a playing film and the player went back to the start on its own (a dead link opened
        // again from 0:00): opened again at the second he left on.
        if behind, watch, let g = returnGuard, !e.seekPending {
            if behindSince == nil { behindSince = Date() }
            if let b = behindSince, Date().timeIntervalSince(b) >= 1.5 {
                returnGuard = nil
                behindSince = nil
                reopenHere(at: g.second, play: true, reason: String(format: "back at %.0fs, wanted %.0fs", e.time, g.second))
                return
            }
        } else {
            behindSince = nil
        }
        let buf = stall.feed(wantPlaying: isPlaying && e.state != .ended, time: e.time)
        if buf != buffering { buffering = buf }
        updateFeedback(e)
        // A long stall with nothing arriving: the same link again at the same second (the network pill does this
        // by hand); the next opens wait longer before the first frame.
        if buf && watch {
            if stalledSince == nil { stalledSince = Date() }
            // QBB2-16: never while the player still reads (from what the phone stored too): only when nothing comes.
            if let s = stalledSince,
               StallReload.should(stalledFor: Date().timeIntervalSince(s), fetchRate: meter.bytesPerSecond,
                                  readRate: readMeter.bytesPerSecond, aheadStored: cache?.aheadStored ?? e.loadedAhead,
                                  online: NetPath.shared.online) {
                stalledSince = Date()
                (e as? VLCEngine)?.slowReloadNext()
                e.reload(at: reopenPoint(e))
                note(currentURL ?? URL(fileURLWithPath: "/"), "stalled, reloaded")
                scheduleSync(after: 6)
            } else if let s = stalledSince,
                      AwayRecovery.readerDead(stalledFor: Date().timeIntervalSince(s), aheadStored: cache?.aheadStored,
                                              readRate: readMeter.bytesPerSecond) {
                // QBB2-20: film stored ahead ("301 ث") but the player reads none of it: its local link is dead.
                stalledSince = Date()
                reopenHere(at: reopenPoint(e), play: true, reason: "stored film not read")
            }
        } else {
            stalledSince = nil
        }
        if isPlaying, Date().timeIntervalSince(lastSave) >= 5 { savePosition(flush: false) }
        switch e.state {
        case .ended:
            // QBB2-20: the end card only at a real end; "ended" with time left is a dropped link: opened again here.
            // QBB2-20: paused or away, an early "ended" waits for his play (togglePlay opens it again there).
            if !ended, Date().timeIntervalSince(replayAt) > 3.5 {
                if isRealEnd(time) { finishFilm() } else if watch { reopenHere(at: reopenPoint(e), play: true, reason: "ended early") }
            }
        case .failed:
            if let d = Optional(duration), FilmEnd.reached(time: time, duration: d) {
                if !ended { finishFilm() }
            } else if watch {
                // QBB2-20: the same second opened again first (a fresh link if the old one expired), then the others.
                // Paused or away: nothing now; his play opens it again (togglePlay).
                reopenHere(at: reopenPoint(e), play: true, reason: "failed")
            }
        default:
            break
        }
    }

    /// QBB2-61: see `dataUsed`.
    private func countDataUsed(c: CachedStream?, e: PlayerEngine) {
        if dataUsedSource != currentURL {
            dataUsedSource = currentURL
            dataUsedBase = 0
            dataUsedLast = 0
        }
        guard let raw = c?.fetchedBytes ?? e.readBytes else { return }
        if raw < dataUsedLast { dataUsedBase += dataUsedLast }   // a new connection counts from 0 again
        dataUsedLast = raw
        dataUsed = dataUsedBase + dataUsedLast
    }

    /// QBB2-16: clears the in-button feedback once what it waited for happened (the film moved, the seek landed,
    /// the sound track is the one asked for), or after a while so a ring never stays for good.
    private func updateFeedback(_ e: PlayerEngine) {
        if let since = pendingSince {
            let moved = abs(e.time - pendingBase) > 0.3 && e.state == .playing
            if moved || !isPlaying || Date().timeIntervalSince(since) > 10 {
                pendingSince = nil
                if startPending { startPending = false }
                if refreshing { refreshing = false }
            }
        }
        let seekShown = e.seekPending && Date().timeIntervalSince(seekAskedAt) > 0.6 ? seekDirection : 0
        if seekShown != seekBusy { seekBusy = seekShown }
        if let a = audioSwitching, e.currentAudio == a || Date().timeIntervalSince(audioSwitchAt) > 2 {
            // A moment after the track is set, so the caption is seen and the sound has come back.
            if Date().timeIntervalSince(audioSwitchAt) > 0.8 { audioSwitching = nil }
        }
    }

    /// QBB2-16 (temporary): the resume's sound counters on screen for 6 s.
    private func showAudioDiagnostic(_ line: String) {
        audioDiagnostic = line
        note(currentURL ?? URL(fileURLWithPath: "/"), line)
        audioDiagnosticClear?.cancel()
        audioDiagnosticClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.audioDiagnostic = nil
        }
    }

    /// The film was asked to start moving (resume, watch again, reload): the play button rings until it does.
    private func markPending(refresh: Bool = false) {
        pendingSince = Date()
        pendingBase = engine?.time ?? time
        if refresh { refreshing = true } else { startPending = true }
    }

    private func finishFilm() {
        // QBB2-20: never the end card with time left (a stop, an error, a dropped stream): the film opens again.
        guard isRealEnd(time) || reopenGaveUp else {
            if let e = engine { reopenHere(at: reopenPoint(e), play: isPlaying, reason: "end with time left") }
            return
        }
        realEnd = isRealEnd(time) && !reopenGaveUp
        reopenGaveUp = false
        ended = true
        isPlaying = false
        if duration > 0 { time = duration }
        savePosition(flush: true)
    }

    /// Sound tracks with clean names and the file's own subtitles, re-read whenever the engine says they changed.
    private func readTracks() {
        guard let e = engine else { return }
        let pairs = e.audioTracks.map { ($0.id, $0.name) }
        let labels = TrackName.labels(pairs.map { $0.1 }, clean: TrackName.audio, fallback: { L("صوت %@", "\($0)") })
        let tracks = zip(pairs, labels).map { AudioTrack(id: $0.0.0, name: $0.1, lang: TrackName.language(in: $0.0.1)) }
        if tracks != audioTracks { audioTracks = tracks }
        if currentAudio != e.currentAudio { currentAudio = e.currentAudio }
        buildSubtitles()
    }

    // MARK: subtitles (the file's own and every subtitles add-on, all at once, no cap: item 37)

    private var subtitleAddons: [InstalledAddon] = []
    private var subtitleType = "movie"
    private var subtitleIDs: [String] = []

    private func loadSubtitles(addons: [InstalledAddon], type: String, ids: [String], extra: [String: String] = [:]) {
        subtitleAddons = addons
        subtitleType = type
        subtitleIDs = ids
        let jobs: [(InstalledAddon, String)] = addons.flatMap { a in
            ids.filter { a.manifest.supportsSubtitles(type: type, id: $0) }.prefix(extra.isEmpty ? 2 : 1).map { (a, $0) }
        }
        guard !jobs.isEmpty else { return }
        let client = PlaybackServices.addonClient
        let previous = subtitleTask
        subtitleSearchStarted()
        subtitleTask = Task { [weak self] in
            defer { self?.subtitleSearchEnded() }
            await withTaskGroup(of: [AddonSubtitle].self) { group in
                for (a, id) in jobs {
                    group.addTask { (try? await client.subtitles(a, type: type, id: id, extra: extra, timeout: 12)) ?? [] }
                }
                for await list in group {
                    guard !Task.isCancelled, let self else { return }
                    // Shown as they come (a slow add-on never holds the rest); the same file once.
                    let known = Set(self.addonSubtitles.map(\.url))
                    let fresh = list.filter { !known.contains($0.url) }
                    if !fresh.isEmpty {
                        // Files matched to this exact file (hash) go first in their language.
                        self.addonSubtitles = extra.isEmpty ? self.addonSubtitles + fresh : fresh + self.addonSubtitles
                        self.buildSubtitles()
                    }
                }
            }
            _ = previous
        }
    }

    private func subtitleSearchStarted() { subtitleSearches += 1 }

    private func subtitleSearchEnded() {
        subtitleSearches = max(0, subtitleSearches - 1)
        if subtitleSearches == 0, !subtitlesSearchDone { subtitlesSearchDone = true }
    }

    // MARK: QBB2-16: SubSource

    /// This episode counted from the series' first one (many Turkish releases number them that way).
    private var absoluteEpisode: Int? {
        guard let s = request.season, let e = request.episode else { return nil }
        let before = (request.details?.seasons ?? []).filter { $0.number >= 1 && $0.number < s }.reduce(0) { $0 + $1.episodeCount }
        return before + e
    }

    private var subtitleFolder: URL {
        SubtitleProviderStore.cache.folder(kind: titleKind, tmdb: titleID, season: request.season, episode: request.episode)
    }

    /// SubSource's files for this film / episode (Arabic, English, Turkish), listed only: a file downloads when he
    /// picks it or the automatic pick turns it on. The list is kept on the phone for 7 days (a replay or a resume
    /// asks nothing again).
    private func loadSubSource(imdb: String?) {
        guard let client = SubtitleProviderStore.shared.subsource else { return }
        let folder = subtitleFolder
        if let saved = SubtitleProviderStore.cache.list(provider: SubSource.providerID, in: folder) {
            addSubSource(saved)
            return
        }
        let item = request.item
        // His titles: the original (Turkish) one, and the shown one when it is written in Latin letters.
        var titles = [item.originalTitle]
        if item.title.range(of: "[A-Za-z]", options: .regularExpression) != nil { titles.append(item.title) }
        titles = titles.filter { !$0.isEmpty }
        let year = item.year.flatMap { Int($0) }
        let kind = item.kind
        let season = request.season, episode = request.episode, absolute = absoluteEpisode
        subtitleSearchStarted()
        Task { [weak self] in
            let found: [AddonSubtitle]?
            do {
                found = try await client.find(imdb: imdb, titles: titles, year: year, kind: kind, season: season, episode: episode,
                                              absolute: absolute, languages: ["ar", "en", "tr"])
            } catch {
                found = nil
                NSLog("[QB subs] SubSource: %@", "\(error)")
            }
            guard let self else { return }
            defer { self.subtitleSearchEnded() }
            guard !self.closed, let found else { return }
            SubtitleProviderStore.cache.saveList(found, provider: SubSource.providerID, in: folder)
            self.addSubSource(found)
        }
    }

    private func addSubSource(_ list: [AddonSubtitle]) {
        let known = Set(addonSubtitles.map(\.url))
        let fresh = list.filter { !known.contains($0.url) }
        let ar = list.filter { $0.languageCode == "ar" }.count
        note(URL(fileURLWithPath: "/subsource"), "subs: subsource ar=\(ar) all=\(list.count)")
        guard !fresh.isEmpty else { return }
        // SubSource first (its Arabic files at the top of the Arabic folder).
        addonSubtitles = fresh + addonSubtitles
        buildSubtitles()
    }

    /// A SubSource file: from the phone when it was fetched before, else downloaded once (unzipped, the episode's
    /// file taken out of a season pack) and kept.
    private func subSourceData(_ url: URL) async -> Data? {
        guard let p = SubSource.parse(url) else { return nil }
        let lang = addonSubtitles.first { $0.url == url }?.languageCode ?? "und"
        let cache = SubtitleProviderStore.cache
        let folder = subtitleFolder
        if let saved = cache.savedFile("\(p.id)", provider: SubSource.providerID, lang: lang, in: folder),
           let d = try? Data(contentsOf: saved) {
            return d
        }
        guard let client = SubtitleProviderStore.shared.subsource, SubtitleProviderStore.shared.takeDownload() else { return nil }
        do {
            let file = try await client.fetchText(url)
            let ext = (file.name as NSString).pathExtension.lowercased()
            cache.saveFile(file.data, id: "\(p.id)", provider: SubSource.providerID, lang: lang, ext: ext, in: folder)
            return file.data
        } catch {
            NSLog("[QB subs] SubSource download %d: %@", p.id, "\(error)")
            return nil
        }
    }

    /// QBB2-16: the sync compares only files it may read without a new SubSource download (SubSource counts every
    /// download; the sync used to fetch up to 8 files and loop over every file of a language).
    private func syncable(_ url: URL) -> Bool {
        guard url.scheme == SubSource.scheme else { return true }
        if cueCache[url] != nil { return true }
        guard let p = SubSource.parse(url) else { return false }
        let lang = addonSubtitles.first { $0.url == url }?.languageCode ?? "und"
        return SubtitleProviderStore.cache.savedFile("\(p.id)", provider: SubSource.providerID, lang: lang, in: subtitleFolder) != nil
    }

    /// The file's fingerprint (size + first and last 64 KB), asked once per link, then the subtitle add-ons are asked
    /// again with it so subtitles made for exactly this file come first (item 31).
    private func fileHash() {
        guard let url = engineOrigin, hashedFor != url, !subtitleAddons.isEmpty else { return }
        hashedFor = url
        let headers = candidates.first { $0.url == url }?.headers ?? [:]
        let name = candidates.first { $0.url == url }?.fileName ?? url.lastPathComponent
        let fetchURL = resolvedURLs[url] ?? url
        Task { [weak self] in
            guard let hash = await Self.hash(url: fetchURL, headers: headers), let self, !self.closed else { return }
            var extra = ["videoHash": hash.hash, "videoSize": "\(hash.size)"]
            if name.count > 4 { extra["filename"] = name }
            self.loadSubtitles(addons: self.subtitleAddons, type: self.subtitleType, ids: self.subtitleIDs, extra: extra)
        }
    }

    private static func hash(url: URL, headers: [String: String]) async -> (hash: String, size: Int64)? {
        func get(_ range: String) async -> (Data, Int64?)? {
            var r = HTTP.get(url, timeout: 8)
            r.setValue(range, forHTTPHeaderField: "Range")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            // Audit 6: only a 206 partial answer counts; anything else is no hash (expected for many hosts).
            guard let answer = try? await HTTP.data(r, accept: 206...206), let resp = answer.response else { return nil }
            return (answer.data, MiniHTTP.totalSize(contentRange: resp.value(forHTTPHeaderField: "Content-Range")))
        }
        guard let head = await get("bytes=0-65535"), let size = head.1, size > 131_072,
              let tail = await get("bytes=\(size - 65_536)-\(size - 1)") else { return nil }
        guard let h = FileHash.openSubtitles(size: size, head: head.0, tail: tail.0) else { return nil }
        return (h, size)
    }

    private func buildSubtitles() {
        var list: [SubtitleTrack] = [SubtitleTrack(id: "off", name: L("بدون ترجمة"), from: nil, source: .off)]
        if let e = engine {
            let tracks = e.embeddedSubtitles
            let labels = TrackName.labels(tracks.map(\.name), clean: TrackName.subtitle, fallback: { L("ترجمة %@", "\($0)") })
            for (t, label) in zip(tracks, labels) {
                list.append(SubtitleTrack(id: "e\(t.id)", name: label, from: nil, source: .embedded(t.id), lang: TrackName.language(in: t.name)))
            }
        }
        let names = TrackName.labels(addonSubtitles.map(\.lang), clean: { TrackName.languageCode($0).flatMap(Self.languageName) },
                                     fallback: { L("ترجمة %@", "\($0)") })
        for (s, name) in zip(addonSubtitles, names) {
            list.append(SubtitleTrack(id: s.url.absoluteString, name: name, from: s.addonName, source: .addon(s.url), lang: s.languageCode))
        }
        if list != subtitles { subtitles = list }
        autoPick()
        warmQuick()
    }

    static func languageName(_ code: String) -> String? {
        switch code {
        case "ar": return L("العربية")
        case "en": return L("الإنجليزية")
        case "tr": return L("التركية")
        case "fr": return L("الفرنسية")
        case "es": return L("الإسبانية")
        default: return TrackName.languageName(code)
        }
    }

    /// Turns on the subtitle in the language chosen for this title (or his default from Settings), once per film;
    /// a series keeps its choice across episodes (item 25).
    private func autoPick() {
        guard !autoPicked, !userPickedSubtitle, currentSubtitle == "off", subtitles.count > 1 else { return }
        guard let lang = PlaybackPrefs.shared.titles.subtitleLanguage(titleKind, titleID, defaultLanguage: SubtitlePrefs.shared.settings.language,
                                                                      original: request.item.originalLanguage) else { return }
        guard let t = subtitles.dropFirst().first(where: { $0.lang == lang }) else { return }
        if case .embedded = t.source, engine == nil { return }
        autoPicked = true
        apply(t)
    }

    /// He picked a subtitle: kept for this title (every episode of a series) and synced by itself.
    func selectSubtitle(_ t: SubtitleTrack) {
        // QBB2-22: a file picked from the list is synced as before (only the quick "عربي رسمي" pauses it).
        if speechSyncPaused { speechSyncPaused = false }
        autoPicked = true
        userPickedSubtitle = true
        subtitleFailed = nil
        apply(t, revertTo: currentSubtitle)
        PlaybackPrefs.shared.update(titleKind, titleID) { $0.subtitleLanguage = t.source == .off ? "off" : (t.lang ?? $0.subtitleLanguage) }
    }

    /// `revertTo`: his pick from the list; when its file can't be fetched or read, the subtitle he had comes back
    /// and the row says so (QBB2-16; before, the row stayed marked with no subtitle and no word).
    private func apply(_ t: SubtitleTrack, revertTo previous: String? = nil) {
        switch t.source {
        case .off:
            engine?.selectEmbeddedSubtitle(nil)
            clearTimeline()
        case .embedded(let id):
            clearTimeline()
            engine?.selectEmbeddedSubtitle(id)
            engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        case .addon(let url):
            engine?.selectEmbeddedSubtitle(nil)
            loadTimeline(url, trackID: t.id, revertTo: previous)
        }
        currentSubtitle = t.id
        subtitleTiming.autoOffset = 0
        if case .addon = t.source { scheduleSync(after: 0.8) }
    }

    private func clearTimeline() {
        timelineTask?.cancel()
        timeline = nil
        subtitleClock?.invalidate()
        subtitleClock = nil
        if subtitleLine != nil { subtitleLine = nil }
        if subtitleReport != nil { subtitleReport = nil }
    }

    private func cues(_ url: URL) async -> [SubtitleCue]? {
        if let c = cueCache[url] { return c }
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else if url.scheme == SubSource.scheme {
            data = await subSourceData(url)
        } else {
            // Audit 6: through `HTTP` (status checked); a failure is logged with the file name.
            do {
                data = try await HTTP.data(HTTP.get(url, timeout: 15, headers: ["Accept": "*/*"])).data
            } catch {
                QBLog.failure("subs", "download \(url.lastPathComponent)", error)
                data = nil
            }
        }
        guard let data else { return nil }
        // QBB2-22: broken lines are mended or skipped, never dropped quietly; the report is kept for the list's note.
        let report = await Task.detached(priority: .userInitiated) { SubtitleParser.read(data) }.value
        if report.skipped > 0 || report.repaired > 0 {
            NSLog("[QB subs] %@: %ld skipped, %ld repaired, %ld noted (%@)", url.lastPathComponent,
                  report.skipped, report.repaired, report.kept, report.encoding.rawValue)
        }
        let parsed = report.cues
        guard !parsed.isEmpty else { return nil }
        cueCache[url] = parsed
        reportCache[url] = report
        return parsed
    }

    private func loadTimeline(_ url: URL, trackID: String? = nil, revertTo previous: String? = nil) {
        clearTimeline()
        subtitleLoading = cueCache[url] == nil ? trackID : nil
        timelineTask = Task { [weak self] in
            guard let self else { return }
            let c = await self.cues(url)
            guard !Task.isCancelled, !self.closed else { return }
            if self.subtitleLoading == trackID { self.subtitleLoading = nil }
            guard let c else {
                if let trackID, self.currentSubtitle == trackID { self.subtitleCouldNotLoad(trackID, revertTo: previous) }
                return
            }
            self.timeline = SubtitleTimeline(c)
            self.subtitleReport = self.reportCache[url]
            self.startSubtitleClock()
        }
    }

    /// QBB2-16: the picked file did not come: its row says "ما قدرت أحمّل الملف" for a few seconds and the
    /// subtitle he had before comes back (off when there was none).
    private func subtitleCouldNotLoad(_ id: String, revertTo previous: String?) {
        subtitleFailed = id
        let back = subtitles.first { $0.id == previous && $0.id != id } ?? subtitles.first
        if let back { apply(back) }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.subtitleFailed == id { self?.subtitleFailed = nil }
        }
    }

    /// Audit fix 1: playing ↔ paused. The subtitle clock (20 Hz) stops while paused and starts again on play; the
    /// main ticker slows to once a second while paused. Nothing else changes (the same line, the same second).
    private func playStateChanged() {
        if isPlaying {
            if timeline != nil, subtitleClock == nil { startSubtitleClock() }
        } else {
            subtitleClock?.invalidate()
            subtitleClock = nil
            subtitleTick()
        }
        if ticker != nil { startTicker() }
    }

    private func startSubtitleClock() {
        subtitleClock?.invalidate()
        subtitleClock = nil
        // Audit fix 1: paused, the line is read once now; play starts the clock (playStateChanged).
        guard isPlaying else {
            subtitleTick()
            return
        }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.subtitleTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        subtitleClock = t
        subtitleTick()
    }

    /// The line for the picture on screen now (the engine's displayed time, never the sound's clock: item 26).
    private func subtitleTick() {
        guard let timeline else { return }
        let now = engine?.displayTime ?? time
        let line = timeline.text(at: now, offset: subtitleTiming.total)
        if line != subtitleLine { subtitleLine = line }
    }

    /// QBB2-22: half a second per press (was a quarter); the number in the row answers at once.
    func subtitlesEarlier() {
        subtitleTiming.nudge(-SubtitleSettings.quickStep)
        timingChanged()
    }

    func subtitlesLater() {
        subtitleTiming.nudge(SubtitleSettings.quickStep)
        timingChanged()
    }

    // MARK: QBB2-22: the quick subtitle switch (عربي رسمي / عربي مُزامن تلقائيًا / English)

    private func quickInfo(_ t: SubtitleTrack) -> SubtitleQuick.Track {
        var embedded = false
        var canSync = false
        switch t.source {
        case .embedded: embedded = true
        case .addon(let u): canSync = syncable(u)
        case .off: break
        }
        return SubtitleQuick.Track(lang: t.lang, embedded: embedded, syncable: canSync, matched: matchedSubtitles.contains(t.id))
    }

    /// The file a quick choice plays now (nil: none in that language yet).
    func quickTrack(_ c: SubtitleQuick.Choice) -> SubtitleTrack? {
        let list = Array(subtitles.dropFirst())
        guard let i = SubtitleQuick.pick(c, in: list.map { quickInfo($0) }) else { return nil }
        return list[i]
    }

    /// The quick choice the subtitle on screen stands for.
    var currentQuick: SubtitleQuick.Choice? {
        let t = subtitles.first { $0.id == currentSubtitle && $0.source != .off }
        return SubtitleQuick.current(track: t.map { quickInfo($0) }, syncOn: PlaybackPrefs.shared.autoSync && !speechSyncPaused)
    }

    /// One tap: the file changes at once (its lines were fetched ahead, warmQuick) and the sync follows the choice.
    func selectQuick(_ c: SubtitleQuick.Choice) {
        guard let t = quickTrack(c) else { return }
        let pause = c == .arabicOfficial
        if c == .arabicSynced, !PlaybackPrefs.shared.autoSync {
            PlaybackPrefs.shared.autoSync = true
            syncState = .idle
        }
        if t.id != currentSubtitle {
            speechSyncPaused = false
            selectSubtitle(t)
        }
        if speechSyncPaused != pause { speechSyncPaused = pause }
        if pause {
            syncTask?.cancel()
            subtitleTiming.autoOffset = 0
            if syncState != .off { syncState = .idle }
        } else {
            scheduleSync(after: 0.5)
        }
        engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        subtitleTick()
    }

    private var warmedQuick: Set<URL> = []

    /// The three quick choices' files are fetched once the film plays, so a switch shows its line at once.
    private func warmQuick() {
        guard phase == .playing, !closed else { return }
        for c in SubtitleQuick.Choice.allCases {
            guard let t = quickTrack(c), case .addon(let u) = t.source, cueCache[u] == nil, !warmedQuick.contains(u) else { continue }
            warmedQuick.insert(u)
            Task { [weak self] in _ = await self?.cues(u) }
        }
    }

    // MARK: QBB2-22: Picture in Picture (AVPlayer only)

    var pipAvailable: Bool { engine is NativeEngine && NativeEngine.pipSupported }

    func togglePiP() {
        _ = (engine as? NativeEngine)?.togglePiP()
    }

    private func timingChanged() {
        engine?.setEmbeddedSubtitleDelay(subtitleTiming.total)
        let manual = subtitleTiming.offset
        PlaybackPrefs.shared.update(titleKind, titleID) { $0.manualOffset = manual }
        subtitleTick()
    }

    /// The switch shared with Settings (item 42).
    func setAutoSync(_ on: Bool) {
        PlaybackPrefs.shared.autoSync = on
        if on, speechSyncPaused { speechSyncPaused = false }
        if on { syncState = .idle; scheduleSync(after: 0.3) } else {
            syncTask?.cancel()
            syncState = .off
            subtitleTiming.autoOffset = 0
            subtitleTick()
        }
    }

    /// Syncs again by hand (the same automatic sync, now).
    /// QBB2-16: answers at once in the sync line: listening (the button turns into its ring), or why it can't now.
    func resync() {
        syncRetry = 0
        if speechSyncPaused { speechSyncPaused = false }
        guard case .addon = subtitles.first(where: { $0.id == currentSubtitle })?.source else {
            syncState = .notAddonSubtitle
            return
        }
        guard phase == .playing, isPlaying else {
            syncState = .needsPlaying
            return
        }
        guard PlaybackPrefs.shared.autoSync, !Services.uiTest else { return }
        syncState = .listening
        scheduleSync(after: 0)
    }

    // MARK: automatic sync to the speech (items 5, 26, 31, 42)

    /// Runs by itself: when a subtitle loads, after a seek, after a stall or a source change, and every 10 minutes
    /// (a file can drift). Nothing to press.
    private func scheduleSync(after delay: Double) {
        guard PlaybackPrefs.shared.autoSync, !speechSyncPaused, !Services.uiTest else { return }
        guard case .addon = subtitles.first(where: { $0.id == currentSubtitle })?.source else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.runSync()
        }
    }

    private func runSync() async {
        guard !speechSyncPaused, phase == .playing, isPlaying, let e = engine, let origin = engineOrigin,
              case .addon(let chosenURL) = subtitles.first(where: { $0.id == currentSubtitle })?.source else { return }
        guard await SpeechListener.authorized() else { syncState = .unsure; return }
        syncState = .listening
        let listenURL: URL = (cache != nil && engineOrigin != nil) ? (playbackURLForListening ?? origin) : (resolvedURLs[origin] ?? origin)
        let headers = cache == nil ? (candidates.first { $0.url == origin }?.headers ?? [:]) : [:]
        let speechLang = audioTracks.first { $0.id == currentAudio }?.lang ?? audioTarget ?? request.item.originalLanguage
        let at = e.time + 0.5
        // QBB2-14: the subtitle files this sync compares are fetched while the film is being listened to (they were
        // fetched one after another only after listening). Each is fetched once and kept as before.
        let chosenLangNow = subtitles.first { $0.id == currentSubtitle }?.lang
        var warmURLs = [chosenURL] + addonSubtitles.filter { $0.languageCode == speechLang && syncable($0.url) }.prefix(4).map(\.url)
        if !userPickedSubtitle {
            warmURLs += addonSubtitles.filter { $0.languageCode == chosenLangNow && $0.url != chosenURL && syncable($0.url) }.prefix(4).map(\.url)
        }
        let missing = Set(warmURLs).filter { cueCache[$0] == nil }
        let warm = Task { [weak self] in
            guard let me = self else { return }
            await withTaskGroup(of: Void.self) { group in
                for u in missing { group.addTask { @MainActor in _ = await me.cues(u) } }
            }
        }
        let heard = await SpeechListener.listen(url: listenURL, headers: headers, start: at, language: speechLang)
        guard !Task.isCancelled, !closed else { warm.cancel(); return }
        guard heard.count >= 3 else {
            // A quiet scene: listen again a little later (at the first talk), at most three times.
            syncRetry += 1
            syncState = .idle
            if syncRetry <= 3 { scheduleSync(after: 15) } else { syncState = .unsure }
            return
        }
        await withTaskCancellationHandler { await warm.value } onCancel: { warm.cancel() }
        guard !Task.isCancelled, !closed else { return }
        syncRetry = 0
        let chosenLang = subtitles.first { $0.id == currentSubtitle }?.lang
        // A file in the language spoken: the words give its offset directly.
        var reference: (cues: [SubtitleCue], offset: Double)?
        let refCandidates = addonSubtitles.filter { $0.languageCode == speechLang && syncable($0.url) }.prefix(4)
        // QBB2-14: the matching math runs off the main thread (same functions, same order, same answers); it used
        // to run on the main thread while the film played.
        for s in refCandidates {
            guard let c = await cues(s.url),
                  let off = await Task.detached(priority: .userInitiated, operation: { SubtitleSync.offset(heard: heard, cues: c) }).value
            else { continue }
            reference = (c, off)
            matchedSubtitles.insert(s.url.absoluteString)
            break
        }
        let starts = SubtitleSync.speechStarts(heard)
        let ref = reference
        func fit(_ c: [SubtitleCue]) async -> (offset: Double, score: Double)? {
            await Task.detached(priority: .userInitiated) { () -> (offset: Double, score: Double)? in
                if let ref { return SubtitleSync.fit(other: c, reference: ref.cues, referenceOffset: ref.offset) }
                return SubtitleSync.fit(speechStarts: starts, cues: c)
            }.value
        }
        var bestURL = chosenURL
        var best: (offset: Double, score: Double)?
        if let c = await cues(chosenURL) {
            if chosenLang == speechLang,
               let w = await Task.detached(priority: .userInitiated, operation: { SubtitleSync.offset(heard: heard, cues: c) }).value {
                best = (w, 1)
            } else {
                best = await fit(c)
            }
        }
        // The file was picked automatically: the one of its language that fits this film best wins (item 31).
        if !userPickedSubtitle, (best?.score ?? 0) < 0.8 {
            for s in addonSubtitles where s.languageCode == chosenLang && s.url != chosenURL && syncable(s.url) {
                guard !Task.isCancelled else { return }
                guard let c = await cues(s.url), let f = await fit(c) else { continue }
                if f.score > (best?.score ?? 0) + 0.1 { best = f; bestURL = s.url }
                if (best?.score ?? 0) >= 0.8 { break }
            }
        }
        guard !Task.isCancelled, !closed else { return }
        guard let b = best else { syncState = .unsure; return }
        if bestURL != chosenURL, let t = subtitles.first(where: { $0.source == .addon(bestURL) }) {
            currentSubtitle = t.id
            loadTimeline(bestURL)
        }
        matchedSubtitles.insert(bestURL.absoluteString)
        subtitleTiming.autoOffset = b.offset
        syncState = .synced
        lastSyncAt = Date()
        subtitleTick()
        note(bestURL, String(format: "synced %+.2fs fit %.2f words %d", b.offset, b.score, heard.count))
        // Checked again later in the film.
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.runSync()
        }
    }

    /// The listening copy reads through the cache when the film does (nothing downloaded twice).
    private var playbackURLForListening: URL? { cacheURL }
    private var cacheURL: URL?

    // MARK: sources panel and his pick

    /// He picked a source. On the preparing screen: the list closes by itself and this screen loads it (14d/14e).
    /// Mid-film: the preparing screen comes back over the paused film with its own picture, the new link opens at
    /// the same second, and if it fails the film goes on from the old link at that second (14b).
    func pick(_ row: SourceRow) {
        let s = row.stream
        guard !closed else { return }
        // QBB2-19: another row picked while one is still loading: the loading one is let go now and this one starts
        // (before, every pick after the first did nothing until the first one timed out). The same row again: no-op.
        let superseding = switchingURL != nil
        if superseding {
            if switchingURL == s.url { return }
            pickTask?.cancel()
            note(s.url, "picked while another pick loaded: that one let go")
        }
        if !superseding, (phase == .playing || phase == .stopped), s.url == currentURL, phase == .playing { return }
        switchingURL = s.url
        failures[s.url] = nil
        attemptLive = nil
        pickGeneration += 1
        let generation = pickGeneration
        let midFilm = superseding ? pickMidFilm : (phase == .playing || phase == .stopped)
        pickMidFilm = midFilm
        let at = midFilm ? (superseding ? pickAt : time) : (PlaybackServices.resume.resume(key) ?? 0)
        pickAt = at
        if !midFilm {
            userTookOver = true
            waitingForPick = false
            phase = .checking
            sourceNumber = (rows.firstIndex { $0.id == row.id } ?? 0) + 1
            switchTarget = row
        } else if superseding {
            switchTarget = row
        } else {
            switchTarget = row
            let wasPlaying = isPlaying
            engine?.pause()
            Task { [weak self] in
                guard let self else { return }
                if let f = await self.engine?.captureFrame() { self.filmFrame = f }
            }
            withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.35)) { phase = .switching }
            progress = 0.1
            resumeAfterSwitch = wasPlaying
        }
        pickTask = Task {
            var got = lock.beginSwitch(token, .userChoice)
            var waited = 0
            while !got && waited < 60 && !closed && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
                got = lock.beginSwitch(token, .userChoice)
            }
            // A newer pick took over while this one waited: it does nothing more.
            guard generation == pickGeneration else {
                if got { lock.endSwitch(token) }
                return
            }
            guard got else {
                switchingURL = nil
                if midFilm { backToOldSource() }
                return
            }
            withAnimation(Motion.smoothOut(0.6)) { progress = 0.35 }
            let o = await openBounded(s, at: at, timeout: Self.pickTimeout)
            lock.endSwitch(token)
            // QBB2-19: a newer pick let this one go: its engine (if one opened) goes, nothing else changes.
            guard generation == pickGeneration else {
                if let o { discard(o.engine) }
                return
            }
            attemptLive = nil
            withAnimation(Motion.smoothOut(0.3)) { progress = 1 }
            if let o, !closed {
                if !candidates.contains(s) { candidates.append(s) }
                install(o.engine, url: s.url)
                installed = true
                switchTarget = nil
                filmFrame = nil
                if midFilm {
                    o.engine.setMuted(false)
                    if resumeAfterSwitch { o.engine.play() } else { o.engine.pause() }
                    isPlaying = resumeAfterSwitch
                    withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
                    fileHash()
                    scheduleSync(after: 2)
                } else {
                    reveal()
                }
            } else {
                if let o { discard(o.engine) }
                if failures[s.url] == nil { failures[s.url] = .broken }
                if midFilm {
                    backToOldSource()
                } else if !closed, manualRound, !installed {
                    // QBB2-32: «أختار بنفسي»: back to his list (that row now dimmed with its reason).
                    switchTarget = nil
                    userTookOver = false
                    phase = .searching
                    waitingForPick = true
                } else if !closed {
                    switchTarget = nil
                    phase = .failed
                }
            }
            switchingURL = nil
        }
    }

    private var resumeAfterSwitch = true
    /// QBB2-19: the pick loading now (a newer pick cancels it), which pick is the newest, and the first pick's
    /// mid-film flag and second (a pick that replaces a loading one keeps them).
    private var pickTask: Task<Void, Never>?
    private var pickGeneration = 0
    private var pickMidFilm = false
    private var pickAt: Double = 0
    private static let pickTimeout: TimeInterval = 25

    /// QBB2-19: his pick opened with a hard end (TryBudget.hardLimit): whatever the open waits on, it is cancelled
    /// past that, and the failure screen (or the old source mid-film) comes back instead of loading for ever.
    private func openBounded(_ s: AddonStream, at start: Double, timeout: TimeInterval) async
        -> (engine: PlayerEngine, missing: Bool)? {
        let hard = TryBudget.hardLimit(timeout)
        return await withTaskGroup(of: (Bool, (engine: PlayerEngine, missing: Bool)?).self,
                                   returning: ((engine: PlayerEngine, missing: Bool)?).self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self else { return (true, nil) }
                return (true, await self.open(s, at: start, timeout: timeout, byUser: true))
            }
            group.addTask { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(hard * 1_000_000_000))
                return (false, nil)
            }
            var result: (engine: PlayerEngine, missing: Bool)?
            var opened = false
            for await (isOpen, o) in group {
                if isOpen {
                    opened = true
                    result = o
                } else if !opened, !Task.isCancelled {
                    note(s.url, String(format: "hard limit %.0fs: let go", hard))
                    if !closed, failures[s.url] == nil { failures[s.url] = .slow }
                }
                group.cancelAll()
            }
            return result
        }
    }

    /// The new link failed mid-film: the old one goes on at the same second.
    private func backToOldSource() {
        switchTarget = nil
        filmFrame = nil
        guard let e = engine else { phase = .stopped; return }
        e.seek(to: time)
        if resumeAfterSwitch { e.play() }
        isPlaying = resumeAfterSwitch
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
    }

    /// The network pill: the same link opened again cleanly at the same second, his sound and subtitle choices
    /// kept. Never another source.
    func refresh() {
        guard let e = engine, phase == .playing else { return }
        Haptics.press()
        e.reload(at: reopenPoint(e))
        markPending(refresh: true)
        stall.reset()
        stalledSince = nil
        scheduleSync(after: 6)
        note(currentURL ?? URL(fileURLWithPath: "/"), "refreshed by him")
    }

    /// Total failure after the start: the same link once more at the same second, then the next links under the
    /// frozen picture; the stopped card only when nothing plays.
    private func recover() {
        guard !recovering, lock.beginSwitch(token, .totalFailure) else { return }
        recovering = true
        // QBB2-66: the film's real second (never a 0 the failing player reports).
        let at = engine.map { reopenPoint($0) } ?? time
        Task {
            defer { recovering = false }
            // No connection: wait for it instead of blaming the links (item 35).
            var waited = 0
            while !NetPath.shared.online, waited < 120, !closed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            if let e = engine, let url = engineOrigin, let s = candidates.first(where: { $0.url == url }) {
                e.reload(at: at)
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if engine === e, !e.state.isFailed, e.hasPicture {
                    lock.endSwitch(token)
                    return
                }
                _ = s
            }
            var swapped = false
            for s in candidates where s.url != engineOrigin && !closed {
                if case .some(.dead) = probes[s.url] { continue }
                if failures[s.url] != nil { continue }
                if let o = await open(s, at: at, timeout: 15) {
                    o.engine.setMuted(false)
                    if isPlaying { o.engine.play() } else { o.engine.pause() }
                    install(o.engine, url: s.url)
                    swapped = true
                    break
                }
            }
            lock.endSwitch(token)
            if !swapped && !closed {
                savePosition(flush: true)
                isPlaying = false
                withAnimation(Motion.fade) { phase = .stopped }
            }
        }
    }

    // MARK: controls

    /// One tap, one change, applied at once (the icon swaps instantly: item 16).
    func togglePlay() {
        guard let e = engine else { return }
        let now = Date()
        guard now.timeIntervalSince(lastToggle) > 0.2 else { return }
        lastToggle = now
        if ended {
            replay()
            return
        }
        if isPlaying {
            isPlaying = false
            e.pause()
            stall.reset()
            buffering = false
            savePosition(flush: true)
        } else {
            // QBB2-20: the link died while paused (away, or a stop with time left): opened again at its second now.
            if e.state.isFailed || (e.state == .ended && !isRealEnd(time)) {
                reopenHere(at: reopenPoint(e), play: true, reason: "play on a dead link")
                return
            }
            // QBB2-66: the paused player went back to the start under him (away, a reopen that missed its second):
            // it plays from the second he was on, not from there.
            if belowAnchor(time), let a = anchor, !e.seekPending {
                e.seek(to: a.second)
                time = a.second
            }
            isPlaying = true
            e.play()
            markPending()
            watchAfterResume(e, at: time)
            // He pressed "أعد المزامنة" while paused: it runs now that the film plays.
            if syncState == .needsPlaying { syncState = .idle; scheduleSync(after: 1) }
        }
    }

    /// Watch again from the start (the end card, item 24).
    func replay() {
        guard let e = engine else { return }
        ended = false
        isPlaying = true
        time = 0
        // QBB2-66: watch again from the start is his choice: no second to hold to.
        anchor = nil
        returnGuard = nil
        markPending()
        if e.state.isFailed { e.reload(at: 0); return }
        // QBB2-16: after the end too, VLC is asked to play again from the start on the same media (it opens the
        // start again through the cache, which keeps what was played) instead of a full stop and new open. Only if
        // it still says "ended" after 3 s is the link opened again.
        let wasEnded = e.state == .ended
        e.seek(to: 0)
        e.play()
        guard wasEnded else { return }
        replayAt = Date()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.engine === e, self.isPlaying, !self.ended, !self.closed else { return }
            if e.state == .ended || e.state.isFailed {
                e.reload(at: 0)
                self.note(self.currentURL ?? URL(fileURLWithPath: "/"), "replay: still ended, reloaded")
            }
        }
    }

    /// QBB2-16: when watch-again was pressed at the end (VLC may still say "ended" for a moment after it).
    private var replayAt = Date.distantPast

    func seek(to seconds: Double) {
        // QBB2-69: a seek worked out from an unknown length (NaN, infinity) is dropped, never passed on.
        guard let e = engine, seconds.isFinite else { return }
        seekDirection = 0
        seekAskedAt = Date()
        let target = max(0, duration > 0 ? min(seconds, duration - 1) : seconds)
        // QBB2-20: his own seek ends a reopen's position check (it must not pull him back).
        verifyTask?.cancel()
        e.seek(to: target)
        time = target
        stall.reset()
        if ended { ended = false; isPlaying = true; e.play() }
        if !isPlaying { subtitleTick() }
        savePosition(flush: false)
        // A seek far away: the subtitle timing is checked again a moment later (item 26 / 29b).
        resyncAfterSeek?.cancel()
        resyncAfterSeek = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.scheduleSync(after: 0)
        }
    }

    func skip(_ delta: Double) {
        seek(to: time + delta)
        seekDirection = delta < 0 ? -1 : 1
    }

    func selectAudio(_ id: Int32) {
        guard let e = engine else { return }
        e.selectAudio(id)
        currentAudio = id
        audioSwitching = id
        audioSwitchAt = Date()
        let lang = audioTracks.first { $0.id == id }?.lang
        PlaybackPrefs.shared.update(titleKind, titleID) { $0.audioLanguage = lang }
    }

    /// Black bars inside the picture cut away (item 41): measured on a frame of the film.
    func setCrop(_ on: Bool) {
        PlaybackPrefs.shared.cropBars = on
        if PlaybackPrefs.shared.fillScreen { if !on { cropping = false }; return }   // fill is on: it stays as it is
        if on { applyCrop() } else { cropping = false; engineCrop(nil) }
    }

    /// QBB2-13: fill the screen (edges cut) or fit the whole picture. Kept for the next films too. While filling,
    /// the black-bar crop rests; back to fit, it comes back when it is on.
    func setFill(_ on: Bool) {
        // QBB2-65: always told to the engine, even when the setting already says so (the saved setting and what
        // the engine draws must never drift apart and leave the button doing nothing).
        if PlaybackPrefs.shared.fillScreen != on { PlaybackPrefs.shared.fillScreen = on }
        guard let e = engine else { return }
        if on {
            cropping = false
            e.setFill(true)
        } else {
            e.setFill(false)
            if PlaybackPrefs.shared.cropBars { applyCrop() }
        }
    }

    private func applyCrop() {
        let measured = engine
        Task { [weak self] in
            guard let self, let e = measured, let img = await e.captureFrame() else { return }
            // QBB2-13: the frame is measured off the main thread (decode + draw of the 1280 px picture hitched it).
            let share = await Task.detached(priority: .userInitiated) { Self.contentShare(img) }.value
            // Turned off meanwhile, or the film moved to another engine/source: this measure is not applied.
            guard let share, PlaybackPrefs.shared.cropBars, !PlaybackPrefs.shared.fillScreen, self.engine === e else { return }
            self.cropping = true
            self.engineCrop(share)
        }
    }

    private func engineCrop(_ share: Double?) {
        (engine as? VLCEngine)?.crop(contentShare: share)
        (engine as? NativeEngine)?.crop(contentShare: share)
    }

    /// Brightness of each row of a small copy of the frame.
    nonisolated private static func contentShare(_ img: UIImage) -> Double? {
        guard let cg = img.cgImage else { return nil }
        let w = 64, h = 100
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let rows = (0..<h).map { r in Double(px[(r * w)..<((r + 1) * w)].reduce(0) { $0 + Int($1) }) / Double(w) }
        return BlackBars.contentShare(rowLuma: rows)
    }

    func savePosition(flush: Bool) {
        guard phase == .playing || phase == .stopped || phase == .switching, time > 0 else { return }
        // QBB2-29: a restart's 0:00 right after the return never replaces the saved second.
        if behindReturn(time) { return }
        // QBB2-66: nor a reopen's 0:00 before it reached its second.
        if belowAnchor(time) { return }
        lastSave = Date()
        PlaybackServices.resume.save(key, position: time, duration: duration)
        if flush { PlaybackServices.resume.flush() }
        // QBB2-16: an add-on's own title (no TMDB id, a negative stand-in) keeps its position but is not put in the
        // history rows (they open TMDB pages).
        guard request.item.tmdbID > 0 else { return }
        HistoryStore.shared.record(request.details?.item ?? request.item, season: request.season, episode: request.episode,
                                   episodeName: request.episodeName, position: time, duration: duration, flush: flush)
    }

    private func stopEngine() {
        ticker?.invalidate()
        ticker = nil
        if let e = engine { discard(e) }
        engine = nil
        if let c = cache { StreamCache.shared.close(c) }
        cache = nil
    }

    func close() {
        guard !closed else { return }
        savePosition(flush: true)
        closed = true
        task?.cancel()
        fetchTask?.cancel()
        advisoryTask?.cancel()
        subtitleTask?.cancel()
        syncTask?.cancel()
        resyncAfterSeek?.cancel()
        clearTimeline()
        stopEngine()
        if watching {
            watching = false
            MainWatchdog.shared.onBlocked = nil
            MainWatchdog.shared.stop()
        }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: lock screen, background, calls (item 34)

    /// Going to the background (lock screen, home): a clean pause at this second.
    func background() {
        wentToBackground = true
        savePosition(flush: true)
        // QBB2-22: in Picture in Picture the film goes on in the system's window: no pause, no away bookkeeping.
        if pipActive { return }
        // QBB2-16: in the background while sources are being tried: the try stops now (its VLC copy and cache
        // stream are let go before iOS suspends them half-way) and a clean round starts on return. Before, the
        // candidate kept its picture parked for good, its wall-clock deadline ran out while away, and the
        // preparing screen could freeze on return.
        if (phase == .checking || phase == .searching), !userTookOver, !closed {
            wasPreparing = true
            task?.cancel()
            fetchTask?.cancel()
            note(attempt?.url ?? URL(fileURLWithPath: "/"), "background while preparing: stopped")
            return
        }
        guard phase == .playing, let e = engine else { return }
        // QBB2-29: the second is taken first, before the pause (playing or paused): the return goes on from it,
        // whatever the player says after iOS dropped its link.
        // QBB2-66: a reading still far behind the anchored second (a reopen that has not reached it) is not his.
        let current = belowAnchor(time) ? (anchor?.second ?? time) : time
        let left = AwayRecovery.leaveSecond(current: current, lastGood: lastGoodSecond, saved: PlaybackServices.resume.resume(key),
                                            engineHealthy: !e.state.isFailed && e.state != .ended)
        leftSecond = left
        if left > 1 { lastGoodSecond = left }
        wasPlayingBeforeBackground = isPlaying
        backgroundAt = Date()
        if isPlaying {
            e.pause()
            isPlaying = false
        }
    }

    /// Back in front: the picture rebuilt, the film goes on at the same second; if the engine does not move again
    /// within 3 s (a dead connection after a long lock), the same link opens again at that second.
    func foreground() {
        // QBB2-72: back from a short inactive moment (AirPlay list, Control Center): nothing was parked, nothing to rebuild.
        guard wentToBackground else { return }
        wentToBackground = false
        if wasPreparing {
            wasPreparing = false
            if !closed, let tmdb = lastTMDB, phase == .checking || phase == .searching || phase == .failed {
                retry(addons: lastAddons, tmdb: tmdb)
            }
            return
        }
        guard phase == .playing, let e = engine else { return }
        AudioSession.shared.activate()
        e.cameBack()
        let away = backgroundAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundAt = nil
        // QBB2-29: the second taken when he left (a stopped player can say 0 now).
        let at = AwayRecovery.returnSecond(left: leftSecond, now: resumeSecond)
        leftSecond = nil
        setAnchor(at)
        let resume = wasPlayingBeforeBackground
        wasPlayingBeforeBackground = false
        // QBB2-20: a long time away (iOS drops the player's connections and can take the inside server away), a
        // dead engine, or "ended" with time left: the film opens again at its second, paused or not, with the
        // loading line on screen. Before, a film paused before leaving (state .paused) was never reopened, and VLC's
        // "ended" from the dropped link brought up the end card at 8:43 with 33:57 left.
        let endedEarly = (e.state == .ended || ended) && !isRealEnd(at)
        // QBB2-20 (build 47): paused and a few seconds away is "nothing": same frame, same second, still paused (it
        // was opened again and came back at 0:00). A dead link found then waits for his play.
        switch AwayRecovery.onReturn(away: away, wasPlaying: resume, engineDead: e.state.isFailed, endedEarly: endedEarly) {
        case .reopen:
            if ended && endedEarly { ended = false }
            backFromAway = true
            reopenHere(at: at, play: resume, reason: String(format: "back after %.0fs", away))
            return
        case .reopenOnPlay:
            if ended && endedEarly { ended = false }
            note(currentURL ?? URL(fileURLWithPath: "/"), String(format: "back after %.0fs paused: link dead, reopen on play", away))
            return
        case .nothing:
            break
        }
        if resume {
            // QBB2-29: a player that stopped under the pause is not played from 0:00 (VLCEngine.play marks it failed
            // and the tick opens it again at its second); a jump back to the start just after is caught in the tick.
            if at > 1 { returnGuard = (at, Date().addingTimeInterval(AwayRecovery.returnGuard), seekAskedAt) }
            behindSince = nil
            isPlaying = true
            e.play()
            markPending()
            watchAfterResume(e, at: at)
        }
    }

    /// QBB2-29: just back with a playing film, `t` is far behind the second he left on and he did not seek since.
    private func behindReturn(_ t: Double) -> Bool {
        guard let g = returnGuard else { return false }
        if Date() > g.until || closed { returnGuard = nil; behindSince = nil; return false }
        return AwayRecovery.jumpedBack(reported: t, expected: g.second, seekedSince: seekAskedAt > g.seekAt)
    }

    /// QBB2-66: `t` is far behind the anchored second (see `anchor`) and he did not seek since.
    private func belowAnchor(_ t: Double) -> Bool {
        guard let a = anchor else { return false }
        if Date() > a.until || closed || seekAskedAt > a.seekAt { anchor = nil; return false }
        return AwayRecovery.jumpedBack(reported: t, expected: a.second, seekedSince: false)
    }

    /// QBB2-66: the film must be on `second` now (back from away, a reopen).
    private func setAnchor(_ second: Double) {
        guard second > 1 else { return }
        anchor = (second, Date().addingTimeInterval(40), seekAskedAt)
    }

    // MARK: QBB2-20: opening the film again at its second (back from the background, a dead link)

    /// The second to go on from: the film's, else the saved one when the engine lost it.
    private var resumeSecond: Double {
        guard let e = engine else { return time > 1 ? time : PlaybackServices.resume.resume(key) ?? time }
        return reopenPoint(e)
    }

    /// QBB2-20: the second a reopen goes back to, taken before anything is stopped: the film's own while the engine
    /// is healthy, else the last good one, else the saved one (never the 0 a failing engine can report).
    private func reopenPoint(_ e: PlayerEngine) -> Double {
        // QBB2-66: never a reading below the anchored second.
        if belowAnchor(time), let a = anchor { return a.second }
        return AwayRecovery.reopenSecond(current: time, lastGood: lastGoodSecond, saved: PlaybackServices.resume.resume(key),
                                  engineHealthy: !e.state.isFailed && e.state != .ended)
    }

    /// QBB2-20: once the reopened film shows a picture and knows its length, it must be at `at` (VLC can ignore the
    /// start time or a seek given before the link could seek, and the film came back at 0:00). Behind by more than
    /// 5 s: seek there again (twice at most). His own seek meanwhile ends the check.
    private func verifyPosition(_ e: PlayerEngine, at: Double) {
        verifyTask?.cancel()
        verifyTask = Task { [weak self] in
            var verify = ResumeVerify(target: at)
            let end = Date().addingTimeInterval(15)
            while Date() < end {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, !self.closed, self.engine === e else { return }
                let ready = e.hasPicture && (e.duration ?? 0) > 1
                switch verify.check(reported: e.reportedTime, ready: ready) {
                case .wait: continue
                case .ok:
                    // QBB2-66: it is on its second: readings are his again.
                    if let a = self.anchor, abs(a.second - at) < 1 { self.anchor = nil }
                    return
                case .giveUp:
                    self.note(self.currentURL ?? URL(fileURLWithPath: "/"), String(format: "reopen: still at %.0fs, wanted %.0fs", e.reportedTime, at))
                    return
                case .seek:
                    self.note(self.currentURL ?? URL(fileURLWithPath: "/"), String(format: "reopen: at %.0fs, back to %.0fs", e.reportedTime, at))
                    e.seek(to: at)
                    self.time = at
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    /// A real end (the end card, the next episode): the last 90 s, the last 2 % or the credits.
    private func isRealEnd(_ t: Double) -> Bool {
        AwayRecovery.isRealEnd(time: t, duration: duration, creditsStart: segments?.creditsStart(duration: duration))
    }

    private var reopening = false
    /// QBB2-22: the film is being opened again at its second (the next-episode card waits).
    var isReopening: Bool { reopening || recovering }
    private var reopenCount = 0
    private var reopenSecond: Double = -100
    /// The same second was opened again several times and it still stops there: near the end it is the end.
    private var reopenGaveUp = false
    /// Back in front after a long time: a failed engine is opened again even while paused.
    private var backFromAway = false

    /// After play: the film must move within a few seconds; if it does not and nothing is read, the link is dead.
    private func watchAfterResume(_ e: PlayerEngine, at: Double) {
        let before = e.time
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AwayRecovery.resumeWatch * 1_000_000_000))
            guard let self, let e2 = self.engine, e2 === e, self.isPlaying, self.phase == .playing,
                  !self.reopening, !self.closed,
                  AwayRecovery.watchdogsRun(playing: self.isPlaying, appActive: UIApplication.shared.applicationState == .active),
                  !e2.seekPending else { return }
            let moved = abs(e2.time - before) >= 0.3
            let reading = (self.readMeter.bytesPerSecond ?? 0) >= 20_000
            if !moved && !reading { self.reopenHere(at: at, play: true, reason: "stuck after resume") }
        }
    }

    /// The film opened again at `at`, his sound/subtitle choices kept: first the same link (when the inside server
    /// still serves it), then the same source resolved afresh (a signed or debrid link may have expired, the cache
    /// gets a new local link), then the other sources (as a total failure does). The loading line shows meanwhile.
    private func reopenHere(at: Double, play: Bool, reason: String) {
        guard !reopening, !recovering, !closed, phase == .playing, let e = engine else { return }
        // QBB2-29: a reopen checks its own second (ResumeVerify); the return's guard steps aside.
        returnGuard = nil
        behindSince = nil
        if abs(at - reopenSecond) > 10 { reopenCount = 0 }
        reopenSecond = at
        reopenCount += 1
        setAnchor(at)
        let url = currentURL ?? URL(fileURLWithPath: "/")
        if reopenCount > AwayRecovery.maxReopens {
            note(url, "reopen: still stops at \(Int(at))s")
            if duration > 0, at >= duration * 0.9 {
                reopenGaveUp = true
                finishFilm()
            } else {
                isPlaying = play
                recover()
            }
            return
        }
        reopening = true
        ended = false
        isPlaying = play
        buffering = false
        stall.reset()
        stalledSince = nil
        note(url, String(format: "reopen (%@) at %.1fs", reason, at))
        let row = current
        let generation = pickGeneration
        let localLink = cacheURL
        let source = engineOrigin.flatMap { u in candidates.first { $0.url == u } }
        // The loading line (the switching screen) over the film while it opens again, never a black still screen.
        switchTarget = row
        resumeAfterSwitch = play
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .switching }
        Task { [weak self] in
            guard let self else { return }
            defer { self.reopening = false; self.backFromAway = false }
            // No connection: wait for it first (up to 2 min).
            var waited = 0
            while !NetPath.shared.online, waited < 120, !self.closed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 1. The same link, when it still leads somewhere (the inside server still on its port).
            var sameWorks = true
            if let link = localLink { sameWorks = await StreamCache.shared.serves(link) }
            if sameWorks, self.engine === e {
                e.reload(at: at)
                // The reload shows a frame and keeps a paused film paused; one that should play is told so (before
                // the reload's restore reads it).
                if play { e.play() }
                if await self.opened(e, play: play, within: 8) {
                    self.reopenDone(e, play: play, at: at)
                    self.note(url, "reopen: same link ok")
                    return
                }
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 2. The same source resolved again (fresh link, fresh cache stream), at the same second.
            if let s = source, self.lock.beginSwitch(self.token, .totalFailure) {
                self.resolvedURLs[s.url] = nil
                self.failures[s.url] = nil
                let o = await self.openBounded(s, at: at, timeout: 20)
                self.lock.endSwitch(self.token)
                if let o, !self.closed, generation == self.pickGeneration {
                    o.engine.setMuted(false)
                    if play { o.engine.play() } else { o.engine.pause() }
                    self.install(o.engine, url: s.url)
                    self.reopenDone(o.engine, play: play, at: at)
                    self.note(url, "reopen: source resolved again ok")
                    return
                }
                if let o { self.discard(o.engine) }
            }
            guard !self.closed, generation == self.pickGeneration else { return }
            // 3. The other sources at this second (the stopped card only if none plays).
            self.note(url, "reopen: same source failed, trying others")
            self.switchTarget = nil
            self.phase = .playing
            self.isPlaying = play
            self.time = at
            self.recover()
        }
    }

    /// The engine shows the film again (moving when it should play, a frame when paused) within `seconds`.
    private func opened(_ e: PlayerEngine, play: Bool, within seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        let base = e.time
        while Date() < end {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if closed || engine !== e { return false }
            if e.state.isFailed || e.state == .ended { return false }
            if e.hasPicture {
                // QBB2-20: paused, a frame is enough (VLC says "loading" until the film has moved once).
                if !play && (e.state == .paused || e.state == .playing || e.state == .loading) { return true }
                if play && e.state == .playing && abs(e.time - base) >= 0.3 { return true }
            }
        }
        return false
    }

    private func reopenDone(_ e: PlayerEngine, play: Bool, at: Double) {
        setAnchor(at)
        verifyPosition(e, at: at)
        if at > 1 { lastGoodSecond = at }
        switchTarget = nil
        filmFrame = nil
        isPlaying = play
        if play { markPending() }
        stall.reset()
        stalledSince = nil
        withAnimation(Motion.reduceMotion ? Motion.fade : Motion.smoothOut(0.25)) { phase = .playing }
        scheduleSync(after: 4)
    }

    func interrupted(began: Bool, shouldResume: Bool) {
        guard phase == .playing, let e = engine else { return }
        if began {
            if isPlaying { wasPlayingBeforeBackground = true; e.pause(); isPlaying = false }
        } else if shouldResume, wasPlayingBeforeBackground {
            wasPlayingBeforeBackground = false
            isPlaying = true
            e.play()
        }
    }

    func outputLost() {
        guard isPlaying, let e = engine else { return }
        e.pause()
        isPlaying = false
    }

    // MARK: what the views need

    var current: SourceRow? { rows.first { $0.url == currentURL } }

    /// The next episode of this series, when there is one (the end card, and QBB2-16's "الحلقة الجاية"): the same
    /// season's next one, else the first of the next season; none after the last episode.
    var nextEpisode: (season: Int, episode: Int)? {
        guard request.item.kind == .tv, let s = request.season, let e = request.episode else { return nil }
        let seasons = (request.details?.seasons ?? []).map { (number: $0.number, episodes: $0.episodeCount) }
        return NextEpisodePrompt.next(season: s, episode: e, seasons: seasons)
    }

    // MARK: QBB2-16: intro, recap and credits (TheIntroDB, then IntroDB)

    /// Answers kept for this launch, per film / episode (a replay or a resume asks nothing again).
    private static var segmentCache: [String: EpisodeSegments] = [:]

    nonisolated private static let segmentSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 5
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Asked beside the film, never before it: both free services at once (5 s each); nothing found or no answer
    /// leaves the buttons hidden (many Turkish series have no entries yet).
    private func loadSegments(tmdb: TMDBClient) {
        let item = request.item, season = request.season, episode = request.episode
        Task { [weak self] in
            guard let imdb = try? await tmdb.imdbID(item.kind, item.tmdbID), imdb.hasPrefix("tt") else { return }
            let key = "\(imdb)-\(season ?? -1)-\(episode ?? -1)"
            if let saved = PlayerController.segmentCache[key] {
                if !saved.isEmpty, let self, !self.closed { self.segments = saved }
                return
            }
            async let first = PlayerController.fetchSegments(SegmentAPI.theIntroDB(imdb: imdb, season: season, episode: episode),
                                                             parse: { SegmentAPI.parseTheIntroDB($0) })
            async let second = PlayerController.fetchSegments(SegmentAPI.introDB(imdb: imdb, season: season, episode: episode),
                                                              parse: { SegmentAPI.parseIntroDB($0) })
            let a = await first, b = await second
            let merged = EpisodeSegments.merge(a.segments, b.segments)
            // Kept only when both answered (a dropped connection is asked again next time).
            if a.answered && b.answered { PlayerController.segmentCache[key] = merged }
            guard let self, !self.closed, !merged.isEmpty else { return }
            self.segments = merged
            self.note(URL(fileURLWithPath: "/segments"), "segments: intro=\(merged.intro.count) recap=\(merged.recap.count) credits=\(merged.credits.count)")
        }
    }

    nonisolated private static func fetchSegments(_ url: URL?, parse: @escaping @Sendable (Data) -> EpisodeSegments?) async
        -> (answered: Bool, segments: EpisodeSegments?) {
        guard let url else { return (true, nil) }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let result = try? await segmentSession.data(for: req) else { return (false, nil) }
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return (true, nil) }
        return (true, parse(result.0))
    }

    /// For downloads from the player: the sources found for this title.
    var downloadRows: [SourceRow] { rows }

    // MARK: QBB2-31: content advisory

    /// Asked beside the film while it prepares, once per player (a retry asks nothing again). Never waited on by
    /// playback: 3 s per request, cached 30 days per IMDb id. The age rating comes from the title's details
    /// (already loaded when Play was pressed on the details page; read off the main thread otherwise).
    private func loadAdvisory(tmdb: TMDBClient) {
        guard advisoryTask == nil, PlaybackPrefs.shared.startAdvisory else { return }
        let item = request.item
        let known = request.details?.certification
        let haveDetails = request.details != nil
        advisoryTask = Task { [weak self] in
            async let guide = PlayerController.guideRows(tmdb: tmdb, kind: item.kind, id: item.tmdbID)
            async let rating = PlayerController.certification(tmdb: tmdb, kind: item.kind, id: item.tmdbID,
                                                              known: known, haveDetails: haveDetails)
            let rows = await guide
            let cert = await rating
            guard let self, !self.closed else { return }
            self.advisoryRows = rows
            self.advisoryRating = cert
            self.advisoryDone = true
            self.note(URL(fileURLWithPath: "/advisory"), "advisory: rating=\(cert ?? "-") rows=\(rows.map { String($0.count) } ?? "none")")
        }
    }

    nonisolated private static func guideRows(tmdb: TMDBClient, kind: MediaKind, id: Int) async -> [AdvisoryRow]? {
        guard let imdb = try? await tmdb.imdbID(kind, id), imdb.hasPrefix("tt"), !Task.isCancelled else { return nil }
        return await ParentsGuideProvider.rows(imdb: imdb)
    }

    nonisolated private static func certification(tmdb: TMDBClient, kind: MediaKind, id: Int, known: String?,
                                                  haveDetails: Bool) async -> String? {
        if haveDetails { return known }
        if let c = tmdb.cachedDetails(kind, id) { return c.certification }
        return (try? await tmdb.details(kind, id, maxAge: Services.Age.details))?.certification
    }

    /// The card's content: the age rating and IMDb's rows, waiting up to `wait` seconds when they are not in yet.
    /// Nil when there is nothing to show.
    func advisory(wait: Double) async -> ContentAdvisory? {
        var waited = 0.0
        while !advisoryDone, advisoryTask != nil, waited < wait, !closed {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 0.1
        }
        let card = ContentAdvisory(rating: advisoryRating ?? request.details?.certification, rows: advisoryRows ?? [])
        return card.isEmpty ? nil : card
    }
}
