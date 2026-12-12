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

    @Published var phase: Phase = .searching
    /// The link went to his outside player (Settings > المشغّل); the screen closes itself (item 38).
    @Published var handedOff = false
    @Published var answered: [String] = []
    @Published var found = 0
    @Published var sourceNumber = 1
    /// Audit fix 2: kept in `live` (see PlayerLive); read and written here as before.
    let live = PlayerLive()
    var progress: Double {
        get { live.progress }
        set { live.progress = newValue }
    }
    @Published var quality: Int?
    /// What he wants: playing or paused (the play/pause icon follows this alone, never the player's flicker).
    @Published var isPlaying = false {
        didSet { if oldValue != isPlaying { playStateChanged() } }
    }
    var buffering: Bool {
        get { live.buffering }
        set { live.buffering = newValue }
    }
    /// QBB2-14: the film's second lives in its own small object read only by the time bar, so the whole player
    /// screen is no longer rebuilt 4 times a second while the film plays (the same value, every tick, as before).
    let clock = PlayerClock()
    var time: Double {
        get { clock.time }
        set { clock.time = newValue }
    }
    @Published var duration: Double = 0
    @Published var audioTracks: [AudioTrack] = []
    @Published var currentAudio: Int32 = -1
    /// Off first, then every subtitle (the file's own and every add-on's, no cap), grouped by language in the list.
    @Published var subtitles: [SubtitleTrack] = []
    @Published var currentSubtitle = "off"
    var subtitleLine: String? {
        get { live.subtitleLine }
        set { live.subtitleLine = newValue }
    }
    @Published var subtitleTiming = SubtitleSettings()
    @Published var syncState: SyncState = .idle
    /// QBB2-16: feedback inside the buttons. The film was asked to start or go on (play after pause, watch again)
    /// and has not moved yet: the play button shows its ring. The network pill's reload is running. The ±10 button
    /// (-1 back, 1 forward) whose seek has not landed after 0.6 s. The subtitle file being fetched, and the one
    /// that could not be fetched (its row says so for a moment). The sound track being switched to.
    @Published var startPending = false
    @Published var refreshing = false
    @Published var seekBusy = 0
    @Published var subtitleLoading: String?
    @Published var subtitleFailed: String?
    /// QBB2-22: what the parser found wrong in the subtitle on screen (nil when none is showing); the subtitle list
    /// says how many broken lines were left out.
    @Published var subtitleReport: SubtitleReport?
    @Published var audioSwitching: Int32?
    /// QBB2-16: "مصدر ثاني" was pressed and the link being tried is being let go.
    @Published var skipping = false
    /// QBB2-16 (temporary diagnostic, PauseSound.showDiagnostic): VLC's sound counters after the last resume.
    @Published var audioDiagnostic: String?
    /// QBB2-16: every subtitle source has answered (the list can say "no Arabic subtitle found").
    @Published var subtitlesSearchDone = false
    var subtitleSearches = 0
    var audioDiagnosticClear: Task<Void, Never>?
    /// Subtitle files the sync found to belong to this film (marked in the list, item 31).
    @Published var matchedSubtitles: Set<String> = []
    /// The sources, clean: one row per file, duplicates and links known dead before any try left out.
    @Published var rows: [SourceRow] = []
    @Published var currentURL: URL?
    @Published var switchingURL: URL?
    /// Links that did not play this session and why (dimmed in the list with a few words).
    @Published var failures: [URL: SourceFailure] = [:]
    /// Mid-film switch: the source being opened and a picture of the film as it was.
    @Published var switchTarget: SourceRow?
    @Published var filmFrame: UIImage?
    /// The network pill: speed, seconds loaded ahead, a stall coming.
    @Published var netSpeed: Double?
    @Published var netAhead: Double?
    @Published var stallSoon = false
    /// QBB2-61: bytes really received from the network for the source playing now (the stream cache's fetched
    /// bytes when the film goes through it, else the engine's own count: AVPlayer's access log, VLC's read bytes).
    /// A reload restarts the engine's count, so finished counts are added up; a new source starts again at 0.
    /// Not published (no screen redraw for it): the network card reads it once a second while it is open.
    var dataUsed: Int64 = 0
    var dataUsedBase: Int64 = 0
    var dataUsedLast: Int64 = 0
    var dataUsedSource: URL?
    /// The film reached its end (the end card: watch again, next episode).
    @Published var ended = false
    /// QBB2-16: where this episode's intro, recap and credits are (nil: not known; the skip and next buttons then
    /// fall back or stay hidden).
    @Published var segments: EpisodeSegments?
    @Published var cropping = false
    /// QBB2-22: the system Picture in Picture window shows the film (AVPlayer only).
    @Published var pipActive = false
    /// QBB2-30: HDR / Dolby Vision / Atmos of what plays now, as the engine really renders it (empty on VLC).
    @Published var nowPlaying: NowPlayingBadges = .none
    /// QBB2-22: "عربي رسمي" was picked in the quick switch: the speech sync leaves that file as it is.
    @Published var speechSyncPaused = false
    /// QBB2-22: start() ran (a player taken back from the mini player is not started again).
    var didStart = false
    /// QBB2-31: the content-advisory card shows once per film, the first time it plays after a fresh open (kept here
    /// so a player taken back from the mini player never shows it again).
    var advisoryGate = AdvisoryGate()
    /// QBB2-31: IMDb's Parents Guide rows for this title (nil until known or when IMDb did not answer).
    var advisoryRows: [AdvisoryRow]?
    var advisoryTask: Task<Void, Never>?
    var advisoryDone = false
    var advisoryRating: String?
    /// QBB2-22: the last end was a real one (AwayRecovery), not a give-up after a dead link: only then the next
    /// episode may be offered or played.
    var realEnd = false
    @Published var tryLog: [String] = []
    /// QBB2-14: what the preparing screen says. The link being tried now (nil between tries), a word on its step
    /// (a torrent being readied on the debrid service), how many add-ons were asked, and how many answered.
    @Published var attempt: AddonStream?
    @Published var attemptNote: String?
    @Published var addonsAsked = 0
    @Published var answeredCount = 0
    /// QBB2-16: the try's live words for the status line ("7ث · 3.2 MB/s"), and how many links are being measured
    /// while the first pick waits for them ("يفحص 8 روابط…").
    @Published var attemptLive: String?
    @Published var measuringCount = 0
    /// QBB2-14: "مصدر ثاني" on the preparing screen: the link being tried is let go now and the next one starts.
    var skipRequested = false
    /// QBB2-32: «أختار بنفسي»: the sources were asked and nothing opens until he taps one (the list shows itself).
    @Published var waitingForPick = false
    /// QBB2-32: the last episode's source when this one is the next of the same show (same release first), and the
    /// add-ons (ids) that have answered this round.
    var bingeFrom: LastSource?
    var answeredAddonIDs: Set<String> = []
    /// QBB2-32: this round started in «أختار بنفسي» (a pick of his that fails brings the list back, not the failure screen).
    var manualRound = false
    /// QBB2-32: «فضّل كلمة»: his words read once per round, and each link's answer kept (no regex work per tick).
    var wordRule = SourceWordRule("")
    var wordHits: [URL: Bool] = [:]
    /// QBB2-32: what played last per show, per profile, for this launch only (never saved to disk).
    static var lastSources: [String: LastSource] = [:]

    let request: PlaybackRequest
    /// Holds the engines' views: the playing one on top, a replacement under it during a switch.
    let container: UIView = {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }()

    var engine: PlayerEngine?
    /// QBB2-18: which engine plays ("AVPlayer" / "VLC"; "" before one opens) - the AirPlay button shows for AVPlayer.
    var engineName: String { engine?.name ?? "" }
    var engineOrigin: URL?
    var cache: CachedStream?
    var candidates: [AddonStream] = []
    let lock: SourceSwitchLock
    var token: SourceSwitchLock.Token
    var collected: [AddonStream] = []
    var addonOrder: [String] = []
    var task: Task<Void, Never>?
    var fetchTask: Task<Void, Never>?
    var ticker: Timer?
    var lastSave = Date.distantPast
    var recovering = false
    var closed = false
    var round = 0
    var addonsDone = false
    var probes: [URL: Probe] = [:]
    var probeInfo: [URL: (size: Int64?, type: String?)] = [:]
    /// QBB2-16: measured probes (answer time and speed) of the best few links, the ones still out, and when the
    /// first link was found (the first pick waits at most SourcePick.waitSeconds from then).
    var measures: [URL: ProbeMeasure] = [:]
    var measuring: Set<URL> = []
    var measureStarted: Set<URL> = []
    var firstFoundAt: Date?
    /// QBB2-14: where a link finally leads after its redirects (read once: by the quick check, or for a debrid link
    /// when it is opened), so the cache and the player ask the file's host directly instead of the redirect each time.
    var resolvedURLs: [URL: URL] = [:]
    /// QBB2-14: picture groups pushed to the end of the try order after one of their links timed out (4K).
    var demotedTiers: Set<SourceTier> = []
    var tried: Set<URL> = []
    var removed: Set<URL> = []
    var nativeFailed: Set<URL> = []
    var installed = false
    var userTookOver = false
    var stall = StallDetector(after: 1.0)
    var stalledSince: Date?
    var meter = NetworkMeter()
    /// QBB2-16: what the player itself reads (from the phone's store too), for the stall reload.
    var readMeter = NetworkMeter()
    var lastToggle = Date.distantPast
    var wasPlayingBeforeBackground = false
    /// QBB2-72: true only after a real trip to the background. The AirPlay list, Control Center or a notification
    /// only make the app inactive for a moment: the return from them must not rebuild VLC's picture (black screen).
    var wentToBackground = false
    /// QBB2-16: the app went to the background while sources were being tried; on return a clean new round starts.
    var wasPreparing = false
    var lastAddons: [InstalledAddon] = []
    var lastTMDB: TMDBClient?
    var watching = false
    var backgroundAt: Date?
    /// QBB2-20: the last second the engine was seen healthy on (playing or paused, a picture, no seek pending): a
    /// reopen goes back there even when a failing engine already reports 0.
    var lastGoodSecond: Double = 0
    /// QBB2-29: the second taken when he left the app, before the pause (the return goes on from there).
    var leftSecond: Double?
    /// QBB2-29: just back with a playing film: a reading far behind this second (no seek of his) is VLC starting the
    /// film again, never its position. `seekAt` = his last seek when it was set; `behindSince` = first such reading.
    var returnGuard: (second: Double, until: Date, seekAt: Date)?
    var behindSince: Date?
    /// QBB2-66: the second the film must be on after a return or a reopen, until it is seen there (or 40 s pass, or
    /// he seeks). A reading far behind it (a player that opened the link again from 0:00, a start time it ignored)
    /// is never saved as his progress, never becomes the "last good" second, and never the second the next trip
    /// away leaves on. Before, each trip away could take such a 0:00 reading as the film's second: after the third
    /// the film started from the beginning and the saved progress was 0.
    var anchor: (second: Double, until: Date, seekAt: Date)?
    /// QBB2-20: the check that a reopen really landed on its second.
    var verifyTask: Task<Void, Never>?
    // subtitles
    var addonSubtitles: [AddonSubtitle] = []
    var subtitleTask: Task<Void, Never>?
    var timeline: SubtitleTimeline?
    var timelineTask: Task<Void, Never>?
    var subtitleClock: Timer?
    var autoPicked = false
    var userPickedSubtitle = false
    var cueCache: [URL: [SubtitleCue]] = [:]
    /// QBB2-22: the parser's report for each file in cueCache.
    var reportCache: [URL: SubtitleReport] = [:]
    var syncTask: Task<Void, Never>?
    var lastSyncAt: Date?
    var syncRetry = 0
    var resyncAfterSeek: Task<Void, Never>?
    var hashedFor: URL?
    /// QBB2-16: when the pending start / reload began and the film's second then (cleared once it moves).
    var pendingSince: Date?
    var pendingBase: Double = 0
    var seekDirection = 0
    var seekAskedAt = Date.distantPast
    var audioSwitchAt = Date.distantPast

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
    var titleKind: MediaKind { request.item.kind }
    var titleID: Int { request.item.tmdbID }

    /// The sound language the player ranks and picks by: his choice for this title, else his Settings choice
    /// (a dub), else the film's own language (item 27 / 40).
    var audioTarget: String? {
        if let a = PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage { return a }
        return PlaybackPrefs.shared.audio.target(original: request.item.originalLanguage)
    }

    var audioPreference: AudioPreference {
        if let a = PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage {
            return a == "ar" ? .arabic : (a == "tr" ? .turkish : .original)
        }
        return ArabicDubFirst.preference(PlaybackPrefs.shared.audio, on: PlaybackPrefs.shared.arabicDubFirst)
    }

    /// QBB2-15: the languages VLC opens a file on, in the pick's order (dub he prefers, then the film's own).
    var startAudioLanguages: [String] {
        StartAudioLanguages.codes(original: request.item.originalLanguage, preferred: audioPreference)
    }

    /// The Settings switch "شغّل المدبلج العربي أول", unless he chose a sound language for this title himself.
    var arabicDubFirst: Bool {
        PlaybackPrefs.shared.arabicDubFirst && PlaybackPrefs.shared.titles.choice(titleKind, titleID)?.audioLanguage == nil
    }

    // MARK: QBB2-32: «اختيار المصدر» and the next episode on the same source

    var showKey: String { "\(ProfileLocation.shared.activeID)|\(titleID)" }

    /// QBB2-30: the switch is on, the phone shows HDR now, and the film has not started (never re-orders a playing one).
    var hdrFirstActive: Bool { PlaybackPrefs.shared.hdrFirst && !installed && HDRSupport.eligible }

    /// QBB2-30: the host's type of each checked link (for the engine choice and the compare card).
    var probedTypes: [URL: String] { probeInfo.compactMapValues { $0.type } }

    /// The cache's stream (and its local link) of each engine opened but not installed yet, handed to `install`
    /// with that engine, or closed when the engine is thrown away (QBB2-13).
    var engineCaches: [ObjectIdentifier: (stream: CachedStream, url: URL)] = [:]

    // MARK: subtitles (the file's own and every subtitles add-on, all at once, no cap: item 37)

    var subtitleAddons: [InstalledAddon] = []
    var subtitleType = "movie"
    var subtitleIDs: [String] = []

    var warmedQuick: Set<URL> = []

    // MARK: QBB2-22: Picture in Picture (AVPlayer only)

    var pipAvailable: Bool { engine is NativeEngine && NativeEngine.pipSupported }

    /// The listening copy reads through the cache when the film does (nothing downloaded twice).
    var playbackURLForListening: URL? { cacheURL }
    var cacheURL: URL?

    var resumeAfterSwitch = true
    /// QBB2-19: the pick loading now (a newer pick cancels it), which pick is the newest, and the first pick's
    /// mid-film flag and second (a pick that replaces a loading one keeps them).
    var pickTask: Task<Void, Never>?
    var pickGeneration = 0
    var pickMidFilm = false
    var pickAt: Double = 0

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
    var replayAt = Date.distantPast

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

    func applyCrop() {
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

    func engineCrop(_ share: Double?) {
        (engine as? VLCEngine)?.crop(contentShare: share)
        (engine as? NativeEngine)?.crop(contentShare: share)
    }

    /// Brightness of each row of a small copy of the frame.
    nonisolated static func contentShare(_ img: UIImage) -> Double? {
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

    func stopEngine() {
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

    var reopening = false
    /// QBB2-22: the film is being opened again at its second (the next-episode card waits).
    var isReopening: Bool { reopening || recovering }
    var reopenCount = 0
    var reopenSecond: Double = -100
    /// The same second was opened again several times and it still stops there: near the end it is the end.
    var reopenGaveUp = false
    /// Back in front after a long time: a failed engine is opened again even while paused.
    var backFromAway = false

    // MARK: what the views need

    var current: SourceRow? { rows.first { $0.url == currentURL } }

    /// For downloads from the player: the sources found for this title.
    var downloadRows: [SourceRow] { rows }
}
