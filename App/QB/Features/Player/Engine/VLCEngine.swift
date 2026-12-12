import Foundation
import UIKit
import ObjectiveC
import MobileVLCKit
import QBKit

/// MobileVLCKit 3 draws from its own thread and asks UIKit for layer actions off the main thread, which iOS 26 objects
/// to. Its video view answers "no action" off the main thread (the main thread keeps UIKit's answer). From old QB.
enum VLCLayerGuard {
    private static let done: Bool = {
        guard let viewClass = NSClassFromString("VLCOpenGLES2VideoView"),
              let parent = class_getSuperclass(viewClass) else { return false }
        let selector = NSSelectorFromString("actionForLayer:forKey:")
        guard let inherited = class_getInstanceMethod(parent, selector) else { return false }
        typealias Action = @convention(c) (AnyObject, Selector, CALayer, NSString) -> AnyObject?
        let original = unsafeBitCast(method_getImplementation(inherited), to: Action.self)
        let answer: @convention(block) (AnyObject, CALayer, NSString) -> AnyObject? = { view, layer, key in
            if Thread.isMainThread { return original(view, selector, layer, key) }
            return NSNull()
        }
        return class_addMethod(viewClass, selector, imp_implementationWithBlock(answer), method_getTypeEncoding(inherited))
    }()

    static func install() { _ = done }
}

/// VLC's drawing view: when its size changes or the app comes back, VLC is told again (VLC on iOS ignores a size
/// change that happens while the app is not active, and then draws stretched).
final class VLCDrawView: UIView {
    private var lastSize: CGSize = .zero
    private var pending: [DispatchWorkItem] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // QBB2-65: the fill enlarges VLC's own view inside this one; what goes past the screen is cut here.
        clipsToBounds = true
    }

    /// QBB2-65: how VLC's view is enlarged (fill, or the black-bar crop). VLC always draws the whole frame fitted in
    /// its view; this view makes that view bigger, same shape, and moves it so the real picture covers the screen.
    /// Nil = the plain fit. Worked out again from this view's own size on every layout (rotation included).
    struct Zoom: Equatable {
        var video: CGSize
        var bars: FrameInsets
        var cover: Bool
    }
    private(set) var zoom: Zoom?

    /// Where VLC's view goes for the current size and zoom.
    private func contentPlace() -> (center: CGPoint, size: CGSize) {
        let b = bounds.size
        if let z = zoom, let f = FillZoom.make(viewWidth: Double(b.width), viewHeight: Double(b.height),
                                               videoWidth: Double(z.video.width), videoHeight: Double(z.video.height),
                                               bars: z.bars, cover: z.cover) {
            return (CGPoint(x: f.centerX, y: f.centerY), CGSize(width: f.width, height: f.height))
        }
        return (CGPoint(x: b.width / 2, y: b.height / 2), b)
    }

    /// Places VLC's view(s) by bounds and centre (never `frame`, which a transform makes meaningless).
    private func placeContent() {
        let (c, sz) = contentPlace()
        for sub in subviews {
            if sub.bounds.size != sz { sub.bounds = CGRect(origin: .zero, size: sz) }
            if sub.center != c { sub.center = c }
        }
    }

    /// QBB2-65: a new zoom (nil = fit). Animated with a short spring: VLC's view takes its new size at once (VLC
    /// draws for it), shown at its old place and size by a transform that then springs to nothing.
    func setZoom(_ new: Zoom?, animated: Bool) {
        guard new != zoom else { return }
        zoom = new
        guard UIApplication.shared.applicationState == .active, bounds.width > 0, bounds.height > 0 else {
            setNeedsLayout()
            return
        }
        let (c, sz) = contentPlace()
        for sub in subviews {
            let fromCenter = sub.center
            let fromSize = sub.bounds.size
            sub.layer.removeAllAnimations()
            sub.transform = .identity
            sub.bounds = CGRect(origin: .zero, size: sz)
            sub.center = c
            guard animated, !UIAccessibility.isReduceMotionEnabled, sz.width > 0, fromSize.width > 0 else { continue }
            let s = fromSize.width / sz.width
            sub.transform = CGAffineTransform(translationX: fromCenter.x - c.x, y: fromCenter.y - c.y).scaledBy(x: s, y: s)
            UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                sub.transform = .identity
            }
        }
        relayoutSoon()
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        // VLC adds its view itself (its own autoresizing would size it by frame): placed by bounds/centre here.
        subview.autoresizingMask = []
        setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // QBB2-16: no writes to VLC's own views while the app is not active (coming back from the background,
        // VLC's video thread may hold its view lock while waiting for the main thread: the whole app froze).
        // The return to the app lays them out again (cameBack → relayoutSoon).
        guard UIApplication.shared.applicationState == .active else { return }
        placeContent()
        if bounds.size != lastSize {
            lastSize = bounds.size
            relayoutSoon()
        }
    }

    func relayoutSoon() {
        pending.forEach { $0.cancel() }
        pending = [0.15, 0.6].map { delay in
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.window != nil, UIApplication.shared.applicationState == .active else { return }
                func touch(_ v: UIView) { v.setNeedsLayout(); v.layoutIfNeeded(); v.subviews.forEach(touch) }
                self.placeContent()
                for s in self.subviews { touch(s) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
            return w
        }
    }
}

/// VLC engine (MKV, AVI, TS, WebM and anything AVPlayer cannot open). Written fresh for QBB2-10 with old QB build
/// 30 as the reference for what worked: commands on one queue off the main thread (libVLC can block its caller,
/// most of all stop() on a dead connection, which froze the app after the lock screen: item 34), the 1.5 s start
/// buffer, hardware decoding first, seek holding, the background parking of the picture. Its fault is fixed: a
/// frozen picture is cured by restarting the output AND seeking to the same second (FreezeWatch), so the decoder
/// starts from a key frame instead of waiting for the next one.
@MainActor
final class VLCEngine: PlayerEngine {
    let name = "VLC"
    private let draw = VLCDrawView()
    var view: UIView { draw }

    private let player = VLCMediaPlayer()
    private let commands = DispatchQueue(label: "qb.vlc", qos: .userInitiated)
    /// QBB2-11 (the crash): every read of VLC (state, time, frames, tracks, picture size) happens on this queue, never
    /// on the main thread. VLC builds its picture view on the main thread while holding its own locks; a main-thread
    /// read that waits for one of those locks froze the app on the preparing screen (black on X) until iOS closed it.
    private let reader = OffMainReader<VLCSnapshot>(label: "qb.vlc.read")
    private var lastVideoSize: CGSize = .zero
    private var ticker: Timer?
    var onChange: (() -> Void)?

    private(set) var state: EngineState = .idle {
        didSet { if state != oldValue { onChange?() } }
    }
    private(set) var time: Double = 0
    private(set) var duration: Double?
    private(set) var audioTracks: [EngineTrack] = []
    private(set) var currentAudio: Int32 = -1
    private(set) var embeddedSubtitles: [EngineTrack] = []
    private(set) var currentEmbeddedSubtitle: Int32 = -1
    private(set) var videoHeight: Int?
    var loadedAhead: Double? { nil }
    /// QBB2-16: the seek being held for has not landed yet.
    var seekPending: Bool { seekHold.isPending }
    /// QBB2-20: VLC's own last second (the controller checks a reopen landed there).
    private(set) var reportedTime: Double = 0
    /// QBB2-20: only the latest seek waits for the link to become seekable (touched on the command queue only).
    private let seekTicket = SeekTicket()

    private var url: URL?
    private var headers: [String: String] = [:]
    /// QBB2-15: the sound languages VLC opens the file on (set before `load`), so the first frame already plays the
    /// wanted track and the pick at the first frame does not switch tracks (that switch gave 1–2 s of silence).
    var startAudioLanguages: [String] = []
    private var maxHeight: Int?
    private var started = false
    private var shut = false
    private var opened = false
    private var hasPlayed = false
    private var wantsPlay = true
    private var muted = false
    private var loadStarted = Date()
    private var lastTime: Double = -1
    private var lastMove = Date()
    private var seekHold = SeekHold()
    private var trackSignature = ""
    private var lastTrackRead = Date.distantPast
    private var freeze = FreezeWatch()
    private var resumeAt: Double = 0
    private var resumeChecked = false
    private var parkedVideo: Int32?
    private var observers: [NSObjectProtocol] = []
    /// For the subtitle clock: VLC's last time and when it changed, and the time of the last frame drawn.
    private var clockTime: Double = 0
    private var clockAt = Date.distantPast
    private var frames = 0
    private var framesAt = Date()
    private var frameTime: Double = 0
    private var subDelay: Double = 0
    /// QBB2-12: set by pause(); the next play() checks that the sound really came back.
    private var pausedAt: Date?
    /// QBB2-16: the second the film was paused on; the resume first goes back to it (see play()).
    private var pausedAtMs: Int32 = 0
    /// QBB2-16 (temporary diagnostic, PauseSound.showDiagnostic): sound counters a moment after each resume.
    var onAudioDiagnostic: ((String) -> Void)?
    private var resumeCheck = 0
    /// QBB2-14: reloads so far (only the latest one restores its tracks) and track picks so far (a pick made while a
    /// reload waits to restore its tracks is not undone by it).
    private var reloads = 0
    private var trackPicks = 0
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Network buffer before the first frame (StartBuffer). QBB2-16: 1.5 s for every open, seek and reload; only the
    /// reload right after a long stall of this film waits 5 s, then it is 1.5 s again. (Before: one stall made every
    /// later film, reload and seek of the app session wait 5 s.)
    private var nextReloadCachingMs: Int?

    /// The next reload of this film (after a long stall) waits for 5 s of data before its first frame.
    func slowReloadNext() { nextReloadCachingMs = StartBuffer.steadyMs }

    func load(url: URL, headers: [String: String], start: Double, muted: Bool, maxHeight: Int?) {
        guard !started else { return }
        started = true
        VLCLayerGuard.install()
        self.url = url
        self.headers = headers
        self.maxHeight = maxHeight
        self.muted = muted
        resumeAt = start
        if start > 1 {
            seekHold.begin(start, now: Self.uptime)
            time = start
        }
        observeApp()
        let media = makeMedia(start: start, cachingMs: StartBuffer.fastMs)
        state = .loading
        loadStarted = Date()
        AudioSession.shared.activate()
        let box = Unchecked(player)
        let m = Unchecked(media)
        let v = Unchecked(draw)
        // Everything that touches VLC runs on the command queue, in order (QBB2-11: never on the main thread).
        commands.async {
            box.value.drawable = v.value
            box.value.media = m.value
            AudioSession.activateHere()
            box.value.play()
            if muted { box.value.audio?.isMuted = true }
        }
        startTicker()
    }

    private func makeMedia(start: Double, cachingMs: Int) -> VLCMedia {
        // QBB2-69: no force unwrap (load and reload set or check the link first).
        let media = VLCMedia(url: url ?? URL(fileURLWithPath: "/dev/null"))
        for (k, v) in headers.sorted(by: { $0.key < $1.key }) {
            let clean = v.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            switch k.lowercased() {
            case "user-agent": media.addOption(":http-user-agent=\(clean)")
            case "referer", "referrer": media.addOption(":http-referrer=\(clean)")
            default: break
            }
        }
        if start >= 1 { media.addOption(":start-time=\(String(format: "%.2f", start))") }
        media.addOption(":network-caching=\(cachingMs)")
        NSLog("[QB vlc] open at %.1f, network-caching %d ms", start, cachingMs)
        if let lang = StartAudioLanguages.vlcOption(startAudioLanguages) { media.addOption(lang) }
        media.addOption(":http-reconnect")
        // Hardware decoding (VideoToolbox) first, software only for what the hardware cannot do. QBB2-9 never asked
        // for it; 4K HEVC 10-bit then fell back to software on some files, the picture ran behind the sound and the
        // subtitles looked late (item 26).
        media.addOption(":codec=videotoolbox,any")
        media.addOption(":no-osd")
        media.addOption(":no-video-title-show")
        // QBB2-20: the small frame copies for the bars never show VLC's snapshot preview on the film.
        media.addOption(":no-snapshot-preview")
        // Frame and byte counters (the frozen-picture watch, the network pill).
        media.addOption(":stats")
        if let h = maxHeight { media.addOption(":adaptive-maxheight=\(h)") }
        return media
    }

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    // MARK: reading the player

    private func poll() {
        guard started, !shut else { return }
        let box = Unchecked(player)
        let wantTracks = Date().timeIntervalSince(lastTrackRead) >= 1
        reader.request({ VLCSnapshot.read(box.value, tracks: wantTracks) }, then: { [weak self] snap in
            MainActor.assumeIsolated { self?.apply(snap) }
        })
    }

    /// The reading taken off the main thread, applied here (main thread, no VLC call).
    private func apply(_ snap: VLCSnapshot) {
        guard started, !shut else { return }
        // QBB2-20: nothing VLC says while the app is in the background (always paused there, its picture parked)
        // changes the film: a paused film came back after ~5 s at 0:00. Readings start again on return.
        if parkedVideo != nil || UIApplication.shared.applicationState == .background { return }
        let s = snap.state
        switch s {
        case .opening, .buffering, .esAdded:
            opened = true
        case .error:
            fail("error")
            return
        case .ended:
            // QBB2-20: VLC also says "ended" when its link dies under it (back after a long time in the background
            // it read the end of the dropped local link at 8:43 with 33:57 left). Only a real end is "ended"; a stop
            // with time left is a failure, which the controller opens again at this second.
            if hasPlayed {
                if let d = duration, d > 0, !AwayRecovery.isRealEnd(time: time, duration: d) {
                    NSLog("[QB vlc] ended at %.1f of %.1f: the link died, not the end", time, d)
                    fail("ended early")
                    return
                }
                state = .ended
                return
            }
            fail("ended")
            return
        case .stopped:
            // "Stopped" before VLC was even seen opening is VLC not reporting yet (old QB's rule).
            if opened || hasPlayed {
                if hasPlayed, let d = duration, FilmEnd.reached(time: time, duration: d) { state = .ended; return }
                if hasPlayed || opened { fail("stopped"); return }
            }
        default:
            break
        }
        let now = Self.uptime
        let t = Double(snap.timeMs) / 1000
        if t.isFinite, t >= 0 {
            reportedTime = t
            time = seekHold.resolve(reported: t, now: now)
            if !seekHold.isPending, t != clockTime {
                clockTime = t
                clockAt = Date()
            }
        }
        if t > 0.05, abs(t - lastTime) > 0.05 {
            lastTime = t
            lastMove = Date()
            if !hasPlayed {
                hasPlayed = true
                if subDelay != 0 { let us = subDelayMicro; send { $0.currentVideoSubTitleDelay = us } }
            }
        }
        // VLC sometimes ignores start-time on network links: once it plays, it is taken there.
        if hasPlayed, !resumeChecked, resumeAt > 1 {
            resumeChecked = true
            if t < resumeAt - 2 { seek(to: resumeAt) }
        }
        let len = Double(snap.lengthMs) / 1000
        if len > 1 { duration = len }
        // QBB2-20: the picture's size arrived or changed: a fill is cut again for it (pixel-exact, centred).
        if snap.videoSize != lastVideoSize {
            // A new picture size (another stream of the file): its bars are looked for again.
            if lastVideoSize.width > 0, snap.videoSize.width > 0 { barTracker.reset() }
            lastVideoSize = snap.videoSize
            applyZoom(animated: false)
            if filling { watchBars(firstAfter: 1) }
        }
        if snap.videoSize.height > 0 { videoHeight = Int(snap.videoSize.height) }
        videoTracks = snap.videoTracks
        bytesRead = snap.readBytes
        // Frames drawn: the subtitle clock stops at the last frame when the picture falls behind.
        if let shown = snap.displayedPictures {
            if shown != frames {
                frames = shown
                framesAt = Date()
                frameTime = time
            }
            let moving = snap.isPlaying && wantsPlay && !seekHold.isPending && parkedVideo == nil
                && UIApplication.shared.applicationState == .active
            switch freeze.feed(frames: shown, time: time, moving: moving, now: now) {
            case .restartAndSeek: restartPicture(seek: true)
            case .reopen: reload(at: max(0, min(time, frameTime)))
            case .giveUp, .none: break
            }
        }
        if snap.isPlaying {
            state = hasPlayed ? .playing : .loading
        } else if s == .paused {
            state = hasPlayed ? .paused : .loading
        } else if hasPlayed, wantsPlay, Date().timeIntervalSince(lastMove) < 0.6 {
            // Back from the background VLC can play while still saying "opening": the time moving means playing.
            state = .playing
        }
        if let tr = snap.tracks {
            lastTrackRead = Date()
            applyTracks(tr)
        }
    }

    var displayTime: Double {
        guard state == .playing, !seekHold.isPending, clockAt != .distantPast else { return time }
        // The picture has not moved for a while (frames come in steps of about a second in VLC's counter): hold at
        // the last frame so the line never runs ahead of a stuck picture.
        if Date().timeIntervalSince(framesAt) > 1.6, frames > 0 { return min(time, max(frameTime, clockTime)) }
        let ahead = min(Date().timeIntervalSince(clockAt), 0.6)
        return max(time, clockTime + ahead)
    }

    var hasPicture: Bool {
        if frames > 0 { return true }
        // A sound-only file: playing for 3 s with no video track.
        return hasPlayed && videoTracks <= 0 && time > 3
    }

    private var videoTracks: Int = 0
    private var bytesRead: Int64?
    var readBytes: Int64? { bytesRead }

    /// Runs one change on VLC on the command queue (never on the main thread).
    private func send(_ change: @escaping (VLCMediaPlayer) -> Void) {
        let box = Unchecked(player)
        let job = Unchecked(change)
        commands.async { job.value(box.value) }
    }

    private var subDelayMicro: Int { subDelay.isFinite ? Int(max(-3600, min(3600, subDelay)) * 1_000_000) : 0 }

    /// Re-read until the track lists stop changing (QBB2-9 read them only while the list was empty, so tracks that
    /// appeared a moment later were never listed and the الصوت button stayed hidden: item 6). The lists come from
    /// the off-main reading.
    private func applyTracks(_ t: VLCSnapshot.Tracks) {
        guard t.signature != trackSignature else { return }
        trackSignature = t.signature
        audioTracks = t.audio
        embeddedSubtitles = t.subtitles
        currentAudio = t.currentAudio
        currentEmbeddedSubtitle = t.currentSubtitle
        onChange?()
    }

    /// Asks for a fresh track reading at the next poll.
    private func rereadTracks() {
        trackSignature = ""
        lastTrackRead = .distantPast
    }

    nonisolated static func list(_ names: [Any], _ ids: [Any]) -> [EngineTrack] {
        zip(names, ids).compactMap { name, id in
            guard let n = (id as? NSNumber)?.int32Value, n >= 0 else { return nil }
            return EngineTrack(id: n, name: (name as? String) ?? "\(n)")
        }
    }

    private func fail(_ reason: String) {
        guard !state.isFailed else { return }
        state = .failed(reason)
    }

    // MARK: commands

    func play() {
        guard started, !shut else { return }
        wantsPlay = true
        // The session is turned on before VLC starts its sound, so sound and picture start together (item 15).
        // QBB2-16: on VLC's command queue, right before play (never on the main thread).
        AudioSession.shared.activate()
        lastMove = Date()
        let box = Unchecked(player)
        let resuming = hasPlayed && pausedAt != nil
        // QBB2-20: also after a paused reopen (the film has not moved yet): it starts from the paused second.
        let goBack = pausedAt != nil && pausedAtMs > 0
        pausedAt = nil
        let at = pausedAtMs
        let generation = reloads
        commands.async { [weak self] in
            let p = box.value
            // QBB2-29: a paused film whose player stopped or ended under it (its link died while the app was away)
            // is never played in place: VLC would start it again from 0:00. It is marked failed instead, and the
            // controller opens it again at its second.
            let st = p.state
            let stopped = st == .ended || st == .stopped || st == .error
            if !AwayRecovery.playInPlace(resuming: resuming && goBack, playerStopped: stopped) {
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, !self.shut, generation == self.reloads, self.wantsPlay else { return }
                    NSLog("[QB vlc] play: the player had stopped under the pause, not played from the start")
                    self.fail("stopped while paused")
                } }
                return
            }
            AudioSession.activateHere()
            // QBB2-16: VLC's iPhone sound output stops on pause and throws away the "late" sound on resume until
            // it catches up (1-3 s of silence). Going to the very second it was paused on first makes VLC start
            // sound and picture again together, from the cache (a tiny stutter instead of silence). The check
            // below stays as a backstop.
            if goBack, at > 0, p.isSeekable { p.time = VLCTime(int: at) }
            p.play()
        }
        if hasPlayed { state = .playing }
        if resuming { checkSoundAfterResume() }
    }

    /// QBB2-12: after pause then play, VLC's iPhone sound output sometimes stays silent for a few seconds: it stopped
    /// its sound unit on pause, and on play its clock finds the sound late and throws it away until it catches up.
    /// The fix only acts when that really happens: VLC's count of sound buffers played is read just after the resume
    /// and again a moment later. No new sound played (or sound thrown away) while the film runs means the sound is
    /// stuck, so the film jumps to the very same second: VLC then restarts sound and picture together, in step.
    private func checkSoundAfterResume() {
        resumeCheck += 1
        let token = resumeCheck
        guard !muted else { return }
        let box = Unchecked(player)
        let q = commands
        q.asyncAfter(deadline: .now() + PauseSound.checkFirst) {
            let p = box.value
            guard let m = p.media else { return }
            let first = Unchecked((media: m, played: m.numberOfPlayedAudioBuffers, lost: m.numberOfLostAudioBuffers,
                                   at: p.time.intValue))
            q.asyncAfter(deadline: .now() + PauseSound.checkSecond) {
                let p = box.value
                let f = first.value
                guard let m = p.media, m === f.media else { return }
                let played = m.numberOfPlayedAudioBuffers - f.played
                let lost = m.numberOfLostAudioBuffers - f.lost
                let moved = p.time.intValue - f.at
                // The picture moved but no sound played, or sound was thrown away: the sound is stuck.
                let stuck = p.isPlaying && p.currentAudioTrackIndex >= 0 && moved > 300 && (played <= 0 || lost > 2)
                let line = String(format: "sound after resume +%.2fs: played %d, lost %d, moved %d ms%@",
                                  PauseSound.checkFirst + PauseSound.checkSecond, Int(played), Int(lost), Int(moved),
                                  stuck ? " → resync" : "")
                Task { @MainActor [weak self] in
                    guard let self, token == self.resumeCheck else { return }
                    NSLog("[QB vlc] %@", line)
                    if PauseSound.showDiagnostic { self.onAudioDiagnostic?(line) }
                    guard stuck, self.wantsPlay, !self.shut, self.state == .playing else { return }
                    self.seek(to: self.time)
                }
            }
        }
    }

    func pause() {
        guard started, !shut else { return }
        wantsPlay = false
        let box = Unchecked(player)
        // A plain pause: no seek (the paused frame must not jump).
        commands.async { box.value.pause() }
        if hasPlayed { state = .paused; pausedAt = Date(); pausedAtMs = VLCEngine.ms(time) }
        resumeCheck += 1
        AudioSession.shared.keepActiveWhilePaused()
    }

    func seek(to seconds: Double) {
        guard started, !shut else { return }
        let target = max(0, seconds)
        seekHold.begin(target, now: Self.uptime)
        time = target
        clockTime = target
        clockAt = .distantPast
        frameTime = target
        lastMove = Date()
        let ms = VLCEngine.ms(target)
        // QBB2-20: a seek while paused is where play() goes on from (it went back to the old paused second).
        if pausedAt != nil { pausedAtMs = ms }
        if filling { watchBars(firstAfter: 2) }
        let box = Unchecked(player)
        let ticket = seekTicket
        let q = commands
        commands.async {
            ticket.number += 1
            VLCEngine.seekWhenSeekable(box, ms: ms, ticket: ticket, number: ticket.number, queue: q, triesLeft: 24)
        }
    }

    /// QBB2-20: a seek given before the link can seek (just after an open or a reopen) was dropped and the film
    /// stayed at 0:00. It now waits for the link (up to 6 s), unless a newer seek replaced it. Command queue only.
    nonisolated private static func seekWhenSeekable(_ box: Unchecked<VLCMediaPlayer>, ms: Int32, ticket: SeekTicket,
                                                     number: Int, queue: DispatchQueue, triesLeft: Int) {
        guard ticket.number == number else { return }
        if box.value.isSeekable {
            box.value.time = VLCTime(int: ms)
            return
        }
        guard triesLeft > 0 else { return }
        queue.asyncAfter(deadline: .now() + 0.25) {
            VLCEngine.seekWhenSeekable(box, ms: ms, ticket: ticket, number: number, queue: queue, triesLeft: triesLeft - 1)
        }
    }

    func setMuted(_ on: Bool) {
        muted = on
        let box = Unchecked(player)
        commands.async { box.value.audio?.isMuted = on }
    }

    func selectAudio(_ id: Int32) {
        trackPicks += 1
        currentAudio = id
        send { $0.currentAudioTrackIndex = id }
        rereadTracks()
    }

    func selectEmbeddedSubtitle(_ id: Int32?) {
        trackPicks += 1
        currentEmbeddedSubtitle = id ?? -1
        let v = id ?? -1
        send { $0.currentVideoSubTitleIndex = v }
        rereadTracks()
    }

    func setEmbeddedSubtitleDelay(_ seconds: Double) {
        subDelay = seconds
        // QBB2-69: never Int(NaN/inf) (a crash).
        let us = seconds.isFinite ? Int(max(-3600, min(3600, seconds)) * 1_000_000) : 0
        send { $0.currentVideoSubTitleDelay = us }
    }

    func setMaxHeight(_ height: Int?) { maxHeight = height }

    /// The same link again at this second, on the same view; the sound track he chose is kept.
    func reload(at seconds: Double) {
        guard started, !shut, url != nil else { return }
        let keepAudio = currentAudio
        let keepSub = currentEmbeddedSubtitle
        let media = makeMedia(start: seconds, cachingMs: nextReloadCachingMs ?? StartBuffer.fastMs)
        // QBB2-64: a paused film reloaded stays paused: VLC opens it on its first frame and waits (it used to
        // play for a moment until the track restore below paused it again).
        if !wantsPlay { media.addOption(":start-paused") }
        nextReloadCachingMs = nil
        let box = Unchecked(player)
        let muted = self.muted
        resumeAt = seconds
        resumeChecked = false
        hasPlayed = false
        opened = false
        frames = 0
        freeze.reset()
        trackSignature = ""
        if seconds > 1 { seekHold.begin(seconds, now: Self.uptime) }
        time = seconds
        // QBB2-20: a paused film opened again goes on from this second when he presses play.
        if !wantsPlay { pausedAt = Date(); pausedAtMs = VLCEngine.ms(seconds) }
        if filling { watchBars(firstAfter: 2) }
        state = .loading
        loadStarted = Date()
        AudioSession.shared.activate()
        reloads += 1
        let reload = reloads
        let picks = trackPicks
        let q = commands
        commands.async { [weak self] in
            let p = box.value
            p.stop()
            p.media = media
            AudioSession.activateHere()
            p.play()
            if muted { p.audio?.isMuted = true }
            // The tracks he chose come back once the new connection lists them. QBB2-14: the 1.2 s is waited on the
            // queue's clock (it was Thread.sleep, which held every play, pause, seek or track he pressed in that
            // time behind it). What he did meanwhile wins: play/pause is read when the restore runs (a film he
            // started again is no longer paused by it), and a track he picked meanwhile is kept.
            q.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, !self.shut, reload == self.reloads else { return }
                    let pause = !self.wantsPlay
                    let restore = picks == self.trackPicks
                    let box = Unchecked(self.player)
                    self.commands.async {
                        let p = box.value
                        if restore {
                            // QBB2-15: not set again when VLC already plays it (a needless switch mutes for a moment).
                            if keepAudio >= 0, p.currentAudioTrackIndex != keepAudio { p.currentAudioTrackIndex = keepAudio }
                            if keepSub >= 0 { p.currentVideoSubTitleIndex = keepSub }
                        }
                        if pause { p.pause() }
                    }
                } }
            }
        }
        DispatchQueue.main.async { [weak self] in self?.draw.relayoutSoon() }
    }

    /// Restarts the video output on the same connection; with `seek`, also jumps to the same second so the decoder
    /// starts from the key frame before it (the picture comes back at once).
    private func restartPicture(seek: Bool) {
        guard started, !shut else { return }
        let box = Unchecked(player)
        let v = Unchecked(draw)
        let at = VLCEngine.ms(time)
        commands.async {
            let p = box.value
            p.drawable = v.value
            var track = p.currentVideoTrackIndex
            if track < 0 { track = (p.videoTrackIndexes as? [NSNumber])?.map(\.int32Value).first { $0 >= 0 } ?? -1 }
            guard track >= 0 else { return }
            p.currentVideoTrackIndex = -1
            p.currentVideoTrackIndex = track
            if seek, p.isSeekable { p.time = VLCTime(int: at) }
        }
        draw.relayoutSoon()
    }

    /// Black bars inside the picture cut away (`contentShare` = share of the height that is real picture), nil puts
    /// the full frame back. QBB2-65: done by enlarging VLC's view (as large as fits, centred), not libVLC's crop.
    func crop(contentShare: Double?) {
        guard !filling else { return }
        if let k = contentShare, k > 0.3, k < 1 {
            barCropShare = k
        } else {
            barCropShare = nil
        }
        applyZoom(animated: true)
    }

    /// The black-bar crop asked for while fitting (share of the height that is picture).
    private var barCropShare: Double?
    private var filling = false

    /// QBB2-13 / QBB2-65: fill the screen edge to edge, no stretching, centred cut; off: the whole picture again
    /// (the controller puts the black-bar crop back when that is on). Done by enlarging VLC's drawing view inside
    /// the player (which clips): libVLC's crop geometry, used before, was not applied by MobileVLCKit 3's iOS
    /// output in landscape, so the bars stayed. Worked out again whenever the picture's size, the bars or the
    /// screen's size change (rotation: the view's own layout).
    func setFill(_ on: Bool) {
        filling = on
        if on { barCropShare = nil }
        clearVLCCrop()
        applyZoom(animated: true)
        // QBB2-20: bars burned into the film are looked for while filling (fit keeps the whole frame).
        if on { watchBars(firstAfter: 0.8) } else { barTask?.cancel(); barTask = nil }
    }

    /// No libVLC crop or aspect left over (an older build's crop could still be set on a reused player).
    private func clearVLCCrop() {
        let box = Unchecked(player)
        commands.async {
            box.value.videoCropGeometry = nil
            box.value.scaleFactor = 0
        }
    }

    /// QBB2-65: VLC's view placed for fill / bar crop / plain fit. Without the picture's size yet: fit until it comes.
    private func applyZoom(animated: Bool) {
        let size = lastVideoSize
        var zoom: VLCDrawView.Zoom?
        if size.width > 0, size.height > 0 {
            if filling {
                zoom = VLCDrawView.Zoom(video: size, bars: barTracker.accepted, cover: true)
            } else if let k = barCropShare {
                let side = (1 - k) / 2
                zoom = VLCDrawView.Zoom(video: size, bars: FrameInsets(top: side, bottom: side), cover: false)
            }
        }
        draw.setZoom(zoom, animated: animated)
    }

    // MARK: QBB2-20: black bars burned into the film, cut away while filling

    /// The bars found so far (cut only once samples agree; picture in a bar gives it back).
    private var barTracker = BarTracker()
    private var barTask: Task<Void, Never>?
    private var barSampling = false

    /// Samples a frame soon (`firstAfter` s), then every 10 s for a minute, then every minute, while filling.
    /// Called on fill, after a seek and after a reload.
    private func watchBars(firstAfter: Double) {
        barTask?.cancel()
        guard filling else { barTask = nil; return }
        let round = Date()
        barTask = Task { [weak self] in
            var wait = firstAfter
            while true {
                try? await Task.sleep(nanoseconds: UInt64(max(0.2, wait) * 1_000_000_000))
                if Task.isCancelled { return }
                guard let engine = self, engine.filling, !engine.shut else { return }
                let taken = await engine.sampleBars()
                if Task.isCancelled { return }
                // Not ready yet (no picture, paused, a seek pending, away): tried again in a second.
                wait = !taken ? 1 : (Date().timeIntervalSince(round) < 60 ? 10 : 60)
            }
        }
    }

    /// One small grey copy of the frame on screen, measured off the main thread. False when no sample was taken.
    private func sampleBars() async -> Bool {
        guard started, !shut, filling, !barSampling, frames > 0, parkedVideo == nil, state == .playing,
              !seekHold.isPending, UIApplication.shared.applicationState == .active else { return false }
        let vw: Double = Double(lastVideoSize.width), vh: Double = Double(lastVideoSize.height)
        guard vw > 0, vh > 0 else { return false }
        barSampling = true
        defer { barSampling = false }
        guard let cg = await snapshot(width: 256)?.cgImage else { return false }
        // QBB2-65: VLC is no longer cropped: its snapshot is the whole frame. A copy of another shape (a size
        // change meanwhile) is not used.
        let ratio: Double = Double(cg.width) / Double(max(1, cg.height))
        guard abs(ratio / (vw / vh) - 1) <= 0.02 else { return true }
        let shown = FrameArea.whole
        let image = Unchecked(cg)
        let found: FrameInsets? = await Task.detached(priority: .utility) {
            VLCEngine.barInsets(image.value)
        }.value
        guard filling, !shut, let found else { return true }
        let observed = BarScan.observe(found, shown: shown)
        if barTracker.feed(observed) {
            let a = barTracker.accepted
            NSLog("[QB vlc] fill: bars top %.3f bottom %.3f left %.3f right %.3f", a.top, a.bottom, a.left, a.right)
            applyZoom(animated: true)
        }
        return true
    }

    /// The grey pixels of a small frame, row by row from the top, and their bars.
    nonisolated private static func barInsets(_ cg: CGImage) -> FrameInsets? {
        let w = cg.width, h = cg.height
        guard w >= 32, h >= 24, w <= 1024, h <= 1024 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return BarScan.insets(luma: px, width: w, height: h)
    }

    // MARK: background

    private func observeApp() {
        let c = NotificationCenter.default
        observers.append(c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.park() }
        })
    }

    /// In the background VLC's picture output does not survive: the video track is turned off (as the VLC app does)
    /// and rebuilt on return.
    private func park() {
        guard started, !shut, parkedVideo == nil else { return }
        // The track number is kept from the last off-main reading (-2 = read it on the queue).
        parkedVideo = -2
        let box = Unchecked(player)
        commands.async { [weak self] in
            let current = box.value.currentVideoTrackIndex
            if current >= 0 { box.value.currentVideoTrackIndex = -1 }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if self.parkedVideo == -2 {
                    self.parkedVideo = current >= 0 ? current : nil
                } else if current >= 0 {
                    // Already back in front before the parking finished: the picture is turned on again at once.
                    self.send { $0.currentVideoTrackIndex = current }
                }
            } }
        }
    }

    func cameBack() {
        guard started, !shut else { return }
        AudioSession.shared.activate()
        let dv = Unchecked(draw)
        send { $0.drawable = dv.value }
        if let track = parkedVideo, track >= 0 {
            parkedVideo = nil
            let box = Unchecked(player)
            // QBB2-66: the readings before the seek below lands (VLC can say 0 while its picture is rebuilt) never
            // become the film's second.
            if time > 1 { seekHold.begin(time, now: Self.uptime) }
            let at = VLCEngine.ms(time)
            let paused = !wantsPlay
            commands.async {
                let p = box.value
                p.currentVideoTrackIndex = track
                // A seek to the same second brings a real frame back at once (paused or not).
                if p.isSeekable { p.time = VLCTime(int: at) }
                if paused {
                    Thread.sleep(forTimeInterval: 0.3)
                    if !p.isPlaying { p.gotoNextFrame() }
                }
            }
        } else {
            parkedVideo = nil
        }
        freeze.reset()
        draw.relayoutSoon()
    }

    func shutdown() {
        guard !shut else { return }
        shut = true
        barTask?.cancel()
        barTask = nil
        reader.cancel()
        ticker?.invalidate()
        ticker = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        state = .idle
        guard started else { return }
        let box = Unchecked(player)
        let v = Unchecked(draw)
        let link = url
        Self.stopping += 1
        if let link { Self.stoppingLinks[link, default: 0] += 1 }
        // stop() can block for seconds on a dead connection: never on the main thread.
        commands.async {
            box.value.stop()
            box.value.drawable = nil
            DispatchQueue.main.async {
                // Audit 7: the counters are main-actor state now (were nonisolated(unsafe)); this block is on main.
                MainActor.assumeIsolated {
                    v.value.removeFromSuperview()
                    VLCEngine.stopping = max(0, VLCEngine.stopping - 1)
                    if let link, let n = VLCEngine.stoppingLinks[link] {
                        if n <= 1 { VLCEngine.stoppingLinks[link] = nil } else { VLCEngine.stoppingLinks[link] = n - 1 }
                    }
                }
            }
        }
    }

    /// VLC copies still closing their connection. Audit 7: main-actor isolated (the class is @MainActor), so the
    /// compiler checks every access instead of trusting a comment.
    static var stopping = 0
    /// QBB2-14: the links those copies are closing (how many copies per link). Main actor only.
    static var stoppingLinks: [URL: Int] = [:]

    /// QBB2-14: true while an older VLC copy is still closing this very link.
    static func isStopping(_ link: URL) -> Bool { (stoppingLinks[link] ?? 0) > 0 }

    func captureFrame() async -> UIImage? { await snapshot(width: 1920) }

    /// QBB2-69: a second as VLC's milliseconds, never crashing on NaN, infinity or a huge value (Int(Double.nan)
    /// and Int(.infinity) stop the app).
    nonisolated static func ms(_ seconds: Double) -> Int32 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int32(min(seconds * 1000, Double(Int32.max)))
    }

    /// VLC's picture now, `width` pixels wide (its own height for the shape). QBB2-20: also small, for the bars.
    private func snapshot(width: Int32) async -> UIImage? {
        guard started, !shut, frames > 0, parkedVideo == nil else { return nil }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("qb-frame-\(UUID().uuidString).png").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        send { p in if p.hasVideoOut { p.saveVideoSnapshot(at: path, withWidth: width, andHeight: 0) } }
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 30_000_000)
            if shut { return nil }
            if let img = UIImage(contentsOfFile: path), img.size.width > 0 { return img }
        }
        return nil
    }
}

/// QBB2-20: the number of the latest seek (read and written on VLC's command queue only).
final class SeekTicket: @unchecked Sendable {
    var number = 0
}

/// One reading of VLC, taken on the reading queue (QBB2-11). Holds only plain values.
struct VLCSnapshot {
    struct Tracks {
        let signature: String
        let audio: [EngineTrack]
        let subtitles: [EngineTrack]
        let currentAudio: Int32
        let currentSubtitle: Int32
    }

    var state: VLCMediaPlayerState = .stopped
    var isPlaying = false
    var timeMs: Int32 = 0
    var lengthMs: Int32 = 0
    var videoSize: CGSize = .zero
    var videoTracks: Int = 0
    /// Frames drawn so far (nil before VLC has a media).
    var displayedPictures: Int?
    var readBytes: Int64?
    /// Read about once a second (and never while the reading is busy).
    var tracks: Tracks?

    /// Called on the reading queue only.
    static func read(_ p: VLCMediaPlayer, tracks wantTracks: Bool) -> VLCSnapshot {
        var s = VLCSnapshot()
        s.state = p.state
        s.isPlaying = p.isPlaying
        s.timeMs = p.time.intValue
        if let media = p.media {
            s.lengthMs = media.length.intValue
            let stats = media.statistics
            s.displayedPictures = Int(stats.displayedPictures)
            s.readBytes = Int64(stats.readBytes)
        }
        s.videoSize = p.videoSize
        s.videoTracks = Int(p.numberOfVideoTracks)
        if wantTracks || s.state == .esAdded {
            let sig = "\(p.numberOfAudioTracks)|\(p.numberOfSubtitlesTracks)|\(p.currentAudioTrackIndex)|\(p.currentVideoSubTitleIndex)"
            s.tracks = Tracks(signature: sig,
                              audio: VLCEngine.list(p.audioTrackNames, p.audioTrackIndexes),
                              subtitles: VLCEngine.list(p.videoSubTitlesNames, p.videoSubTitlesIndexes),
                              currentAudio: p.currentAudioTrackIndex,
                              currentSubtitle: p.currentVideoSubTitleIndex)
        }
        return s
    }
}
