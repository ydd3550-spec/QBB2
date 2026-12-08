import AVFoundation
import Network
import UIKit
import QBKit

/// The film's audio session (QBB2-10). QBB2 never set one before: iOS then treated the film like an ambient sound,
/// deactivated it on pause (resume waited about a second for it: item 15) and after a lock or a call left it
/// interrupted, so VLC could not open its sound and every source "failed" until the app was killed (item 35).
/// Now: movie playback session, activated before every start and on return, kept active while paused, never turned
/// off by us; interruptions are reported to the player.
@MainActor
final class AudioSession {
    static let shared = AudioSession()

    /// A call or Siri took the sound (began) / gave it back (ended, should resume).
    var onInterruption: ((_ began: Bool, _ shouldResume: Bool) -> Void)?
    /// Headphones unplugged: pause, as Apple's players do.
    var onOutputLost: (() -> Void)?

    private var configured = false
    private var keepAlive: Task<Void, Never>?
    nonisolated private static let queue = DispatchQueue(label: "qb.audio-session", qos: .userInitiated)

    private init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0)
            let suspended = (info[AVAudioSessionInterruptionReasonKey] as? UInt).flatMap(AVAudioSession.InterruptionReason.init) == .appWasSuspended
            MainActor.assumeIsolated {
                switch type {
                case .began:
                    // An old notice delivered after the app came back from suspension is not a real interruption.
                    if suspended { return }
                    AudioSession.shared.onInterruption?(true, false)
                case .ended:
                    AudioSession.shared.activate()
                    AudioSession.shared.onInterruption?(false, options.contains(.shouldResume))
                default:
                    break
                }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { AudioSession.shared.onOutputLost?() }
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { _ in
            MainActor.assumeIsolated {
                AudioSession.shared.configured = false
                AudioSession.shared.activate()
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AudioSession.shared.activate() }
        }
    }

    private func configure() {
        guard !configured else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
            // QBB2-30: the app gives multichannel sound (5.1 / Atmos through AVPlayer), so the system offers Atmos and
            // spatial audio for it. Category, mode and policy stay as they were.
            try? AVAudioSession.sharedInstance().setSupportsMultichannelContent(true)
            configured = true
        } catch {
            NSLog("[QB audio] category failed: %@", "\(error)")
        }
    }

    /// Before every start, resume and return to the app. QBB2-16: setActive runs on the session's own queue, never
    /// on the main thread (after another app took the sound it can take a long time, and the screen froze with
    /// it). The engines also turn it on right before their sound starts, on their own command queue
    /// (`activateHere`), so the film still never starts before the session is on.
    func activate() {
        configure()
        keepAlive?.cancel()
        Self.queue.async { Self.activateHere() }
    }

    /// Turns the session on now, on the calling (background) queue. Never call it on the main thread.
    nonisolated static func activateHere() {
        do { try AVAudioSession.sharedInstance().setActive(true) } catch {
            NSLog("[QB audio] activate failed: %@", "\(error)")
        }
    }

    /// After a pause: VLC turns the session off from its own thread; it is turned back on a few times, quietly and
    /// off the main thread, so the resume starts the sound with the picture.
    func keepActiveWhilePaused() {
        configure()
        keepAlive?.cancel()
        keepAlive = Task { @MainActor in
            for d in PauseSound.keepAliveDelays {
                try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
                guard !Task.isCancelled else { return }
                Self.queue.async { try? AVAudioSession.sharedInstance().setActive(true) }
            }
        }
    }
}

/// Online or not, Wi-Fi or cellular, and Low Data Mode.
@MainActor
final class NetPath: ObservableObject {
    static let shared = NetPath()
    @Published private(set) var online = true
    @Published private(set) var lowData = false
    @Published private(set) var cellular = false
    /// QBB2-15: goes up by one each time the network comes back (offline → online); failed pictures retry on it.
    @Published private(set) var reconnects = 0
    private var reconnect = ReconnectCounter(online: true)
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let up = path.status == .satisfied
            let constrained = path.isConstrained
            let cell = path.usesInterfaceType(.cellular)
            Task { @MainActor in
                let n = NetPath.shared
                if n.online != up { n.online = up }
                if n.reconnect.update(online: up) { n.reconnects = n.reconnect.count }
                if n.lowData != constrained { n.lowData = constrained }
                if n.cellular != cell { n.cellular = cell }
            }
        }
        monitor.start(queue: DispatchQueue(label: "qb.netpath"))
    }
}

/// His playback choices from Settings (data use, sound language), kept on the phone.
@MainActor
final class PlaybackPrefs: ObservableObject {
    static let shared = PlaybackPrefs()
    @Published var data: DataProfile { didSet { UserDefaults.standard.set(data.rawValue, forKey: "playback.data") } }
    @Published var audio: AudioPreference { didSet { UserDefaults.standard.set(audio.rawValue, forKey: "playback.audio") } }
    /// Subtitles synced to the speech by themselves, for every title (item 42; one switch shared by Settings and
    /// the player, on by default).
    @Published var autoSync: Bool { didSet { UserDefaults.standard.set(autoSync, forKey: "playback.autoSync") } }
    /// Black bars that are part of the picture are cut away (item 41).
    @Published var cropBars: Bool { didSet { UserDefaults.standard.set(cropBars, forKey: "playback.cropBars") } }
    /// QBB2-13: the film fills the whole screen (edges cut) instead of fitting inside it. While on it takes the place
    /// of the black-bar crop (it already cuts more); turned off, the black-bar crop comes back if that is on.
    @Published var fillScreen: Bool { didSet { UserDefaults.standard.set(fillScreen, forKey: "playback.fill") } }
    /// The player the Play button opens: "" = the app's own, else an outside player's id (item 38).
    @Published var externalPlayer: String { didSet { UserDefaults.standard.set(externalPlayer, forKey: "playback.external") } }
    /// "شغّل المدبلج العربي أول": Arabic-dub sources and Arabic tracks are picked first before playback (off by default).
    @Published var arabicDubFirst: Bool { didSet { UserDefaults.standard.set(arabicDubFirst, forKey: "playback.arabicDubFirst") } }
    /// QBB2-14: "إخفاء روابط التورنت": the player leaves out torrent links (through a debrid service) and add-ons'
    /// debrid resolve links (off by default).
    @Published var hideTorrent: Bool { didSet { UserDefaults.standard.set(hideTorrent, forKey: "playback.hideTorrent") } }
    /// QBB2-16: "تخطي المقدمة تلقائياً": the intro is skipped by itself when its place is known (off by default).
    @Published var autoSkipIntro: Bool { didSet { UserDefaults.standard.set(autoSkipIntro, forKey: "playback.autoSkipIntro") } }
    /// QBB2-30: "HDR / Dolby أولاً": sources whose name says HDR / Dolby Vision and that AVPlayer opens (MP4 / HLS)
    /// are tried first, only on a phone that shows HDR now (off by default; the usual order is unchanged when off).
    @Published var hdrFirst: Bool { didSet { UserDefaults.standard.set(hdrFirst, forKey: "playback.hdrFirst") } }
    /// QBB2-31: "التصنيف العمري عند البداية": the age rating and IMDb's content advisory as a card when a film first
    /// plays (on by default; kids' profiles see it too).
    @Published var startAdvisory: Bool { didSet { UserDefaults.standard.set(startAdvisory, forKey: "playback.startAdvisory") } }

    /// QBB2-32: «اختيار المصدر»: automatic (the default, the pick as before), he picks himself, or his word first.
    @Published var sourceChoice: SourceChoiceMode { didSet { UserDefaults.standard.set(sourceChoice.rawValue, forKey: "playback.sourceChoice") } }
    /// QBB2-32: his words for «فضّل كلمة» ("4K", an add-on's name, "-CAM", "بدون CAM").
    @Published var sourceWord: String { didSet { UserDefaults.standard.set(sourceWord, forKey: "playback.sourceWord") } }
    /// Per film / series: subtitle language, his timing change, sound language (item 25).
    @Published private(set) var titles: TitleChoices

    private init() {
        data = DataProfile(rawValue: UserDefaults.standard.string(forKey: "playback.data") ?? "") ?? .best
        audio = AudioPreference(rawValue: UserDefaults.standard.string(forKey: "playback.audio") ?? "") ?? .original
        autoSync = UserDefaults.standard.object(forKey: "playback.autoSync") as? Bool ?? true
        cropBars = UserDefaults.standard.bool(forKey: "playback.cropBars")
        fillScreen = UserDefaults.standard.bool(forKey: "playback.fill")
        externalPlayer = UserDefaults.standard.string(forKey: "playback.external") ?? ""
        arabicDubFirst = UserDefaults.standard.bool(forKey: "playback.arabicDubFirst")
        hideTorrent = UserDefaults.standard.bool(forKey: "playback.hideTorrent")
        autoSkipIntro = UserDefaults.standard.bool(forKey: "playback.autoSkipIntro")
        hdrFirst = UserDefaults.standard.bool(forKey: "playback.hdrFirst")
        startAdvisory = UserDefaults.standard.object(forKey: "playback.startAdvisory") as? Bool ?? true

        sourceChoice = SourceChoiceMode.saved(UserDefaults.standard.string(forKey: "playback.sourceChoice"))
        sourceWord = UserDefaults.standard.string(forKey: "playback.sourceWord") ?? ""
        if let d = UserDefaults.standard.data(forKey: "playback.titles"), let t = try? JSONDecoder().decode(TitleChoices.self, from: d) {
            titles = t
        } else {
            titles = TitleChoices()
        }
    }

    func update(_ kind: MediaKind, _ id: Int, _ change: (inout TitleChoice) -> Void) {
        var t = titles
        t.update(kind, id, change)
        titles = t
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: "playback.titles") }
    }

    func reset() {
        data = .best
        audio = .original
        autoSync = true
        cropBars = false
        fillScreen = false
        externalPlayer = ""
        arabicDubFirst = false
        hideTorrent = false
        hdrFirst = false
        startAdvisory = true

        sourceChoice = .standard
        sourceWord = ""
        titles = TitleChoices()
        UserDefaults.standard.removeObject(forKey: "playback.titles")
    }

    /// QBB2-24 (profiles): the watching profile's sound language, Arabic-dub-first and per-title choices (their keys
    /// were swapped in by ProfileManager).
    func reloadProfileScoped() {
        let a = AudioPreference(rawValue: UserDefaults.standard.string(forKey: "playback.audio") ?? "") ?? .original
        if a != audio { audio = a }
        let dub = UserDefaults.standard.bool(forKey: "playback.arabicDubFirst")
        if dub != arabicDubFirst { arabicDubFirst = dub }
        var t = TitleChoices()
        if let d = UserDefaults.standard.data(forKey: "playback.titles"), let saved = try? JSONDecoder().decode(TitleChoices.self, from: d) {
            t = saved
        }
        titles = t
    }
}

/// QBB2-30: the phone (and its screen right now) can show HDR through AVPlayer. False in Low Power Mode or on a
/// screen without HDR; read on the main thread (a plain class value, no waiting).
enum HDRSupport {
    @MainActor static var eligible: Bool { AVPlayer.eligibleForHDRPlayback }
}
