import Foundation

// QBB2-10: the player's pure logic (no UIKit, no VLC), written fresh with old QB build 30 as the reference for what
// worked (fast start, seek holding, network-caching rules) and with its two known faults fixed (the picture that
// froze while the sound and time went on, and subtitles that drifted). Everything here is unit tested on Linux.

// MARK: - Seek holding

/// Holds the seek target while the player is still reporting the old time, so the bar, the clock and the subtitles
/// never jump back to where the film was before the seek (VLC keeps reporting the old second until the new one plays).
public struct SeekHold: Sendable {
    public private(set) var target: Double?
    private var issuedAt: TimeInterval = 0
    private var arrivedAt: TimeInterval?

    /// How close counts as arrived (VLC lands on the nearest frame).
    public var arriveWithin: Double = 1.5
    /// After this, the player is believed whatever it says (a seek that never finishes).
    public var timeout: TimeInterval = 15
    /// After arriving a little before the target, how long the target is still shown.
    public var settle: TimeInterval = 1.0

    public init() {}

    public var isPending: Bool { target != nil }

    public mutating func begin(_ seconds: Double, now: TimeInterval) {
        target = max(0, seconds)
        issuedAt = now
        arrivedAt = nil
    }

    public mutating func cancel() {
        target = nil
        arrivedAt = nil
    }

    /// The pending target when there is one (so +10 on top of +10 counts from the target, not the old second).
    public func base(current: Double) -> Double { target ?? current }

    /// The second to show for what the player reported.
    public mutating func resolve(reported: Double, now: TimeInterval) -> Double {
        guard let target else { return reported }
        guard reported.isFinite else { return target }
        if now - issuedAt > timeout {
            cancel()
            return reported
        }
        if arrivedAt == nil {
            guard abs(reported - target) <= arriveWithin else { return target }
            arrivedAt = now
        } else if abs(reported - target) > arriveWithin {
            // A late reading of the old second: keep waiting.
            arrivedAt = nil
            return target
        }
        if reported >= target - 0.05 {
            cancel()
            return reported
        }
        if let arrivedAt, now - arrivedAt > settle {
            cancel()
            return reported
        }
        return target
    }
}

// MARK: - Start-up buffer (old QB's fast start)

/// VLC's network buffer before the first frame: 1.5 s for a fast start (old QB build 26+); 5 s for the next opens
/// once this session has stalled on a weak network (so it rides out short drops instead of stopping again).
public enum StartBuffer {
    public static let fastMs = 1500
    public static let steadyMs = 5000
    public static func caching(stalledThisSession: Bool) -> Int { stalledThisSession ? steadyMs : fastMs }
}

/// QBB2-16: when a long stall reloads the link. Before, only the host's download speed was looked at, so while the
/// player was being served from what the phone had stored (the host speed is then ~0) a wait of 12 s reloaded the
/// film: a full stop and start, slower than waiting.
public enum StallReload {
    public static let after: Double = 12

    /// - stalledFor: seconds the film has been stuck; fetchRate: bytes/s from the host; readRate: bytes/s the
    ///   player itself reads (from the phone's store too); aheadStored: seconds of film stored right after the picture.
    public static func should(stalledFor: Double, fetchRate: Double?, readRate: Double?, aheadStored: Double?,
                              online: Bool) -> Bool {
        guard online, stalledFor > after else { return false }
        if let a = aheadStored, a > 5 { return false }
        if (readRate ?? 0) >= 20_000 { return false }
        return (fetchRate ?? 0) < 20_000
    }
}

// MARK: - Which engine opens a link

/// AVPlayer (Apple's own player: hardware, smooth, exact buffered time) for what it opens natively; VLC for the
/// rest (MKV, AVI, TS, WebM ...). A link whose kind is unknown goes to VLC, which opens everything.
public enum EngineChoice: Equatable, Sendable {
    case native, vlc

    public static func pick(url: URL, nativeFailed: Bool = false) -> EngineChoice {
        if nativeFailed { return .vlc }
        let ext = url.pathExtension.lowercased()
        if ["m3u8", "mp4", "m4v", "mov"].contains(ext) { return .native }
        let path = url.path.lowercased()
        if path.hasSuffix("/master.m3u8") || path.contains(".m3u8") { return .native }
        return .vlc
    }
}

// MARK: - Data use

/// How much data the films may use (Settings and a quick switch in the player). Files cannot be shrunk while they
/// play, so "saver" picks a smaller file before the start and caps the quality of multi-quality (HLS) streams.
public enum DataProfile: String, Codable, CaseIterable, Sendable {
    case best, balanced, saver

    /// Highest picture for multi-quality streams (nil = no cap).
    public var maxHeight: Int? {
        switch self {
        case .best: nil
        case .balanced: 1080
        case .saver: 720
        }
    }

    /// Rough data per hour of film (Western digits). QBB2-63: what the pick really plays - 4K about 7 GB, 1080p
    /// about 3 GB, the saver's smallest 720p-or-lower file about 0.7 GB.
    public var perHour: String {
        switch self {
        case .best: "~7 GB"
        case .balanced: "~3 GB"
        case .saver: "~0.7 GB"
        }
    }

    /// QBB2-63: a picture group this setting may start on by itself (best: any; balanced: up to 1080p; saver: 720p
    /// or lower). Used where a pick does not go through the setting's own order (the same release as the last
    /// episode); a word he typed himself («فضّل كلمة») is his choice and is not limited.
    public func allows(_ tier: SourceTier) -> Bool {
        switch self {
        case .best: true
        case .balanced: tier != .uhd
        case .saver: tier == .hd || tier == .low
        }
    }
}

// MARK: - Network meter (the player's network indicator)

/// Download speed and how many seconds of film are already loaded ahead, from the bytes the player has read.
/// Shown as information in the player; it never decides anything by itself.
public struct NetworkMeter: Sendable {
    public private(set) var bytesPerSecond: Double?
    public private(set) var aheadSeconds: Double?
    private var lastBytes: Int64?
    private var lastAt: TimeInterval?
    /// The film's own data rate (bytes per second of film), learned from the file size and length when known.
    public var filmBytesPerSecond: Double?

    public init() {}

    public mutating func reset() {
        bytesPerSecond = nil
        aheadSeconds = nil
        lastBytes = nil
        lastAt = nil
    }

    /// One reading: total bytes read from the network so far. Smoothed so the number does not flicker.
    public mutating func feed(readBytes: Int64?, at now: TimeInterval) {
        guard let readBytes else { return }
        defer { lastBytes = readBytes; lastAt = now }
        guard let b = lastBytes, let t = lastAt, now - t >= 0.2 else { return }
        if readBytes < b {
            // A new connection (reload, other source): start over.
            bytesPerSecond = nil
            return
        }
        let v = Double(readBytes - b) / (now - t)
        if let old = bytesPerSecond { bytesPerSecond = old * 0.7 + v * 0.3 } else { bytesPerSecond = v }
    }

    /// Seconds loaded ahead: given directly (AVPlayer knows it), or from bytes read but not yet played (VLC).
    public mutating func ahead(seconds: Double?) { aheadSeconds = seconds.map { max(0, $0) } }

    public mutating func ahead(readBytes: Int64?, playedBytes: Int64?) {
        guard let r = readBytes, let p = playedBytes, let rate = filmBytesPerSecond, rate > 0 else { return }
        aheadSeconds = max(0, Double(r - p) / rate)
    }

    /// A stall is coming: little is loaded ahead and the network brings less than the film needs.
    public var stallSoon: Bool {
        guard let a = aheadSeconds, a < 6 else { return false }
        guard let rate = filmBytesPerSecond, rate > 0, let speed = bytesPerSecond else { return a < 2 }
        return speed < rate
    }

    /// "3.2 MB/s" / "850 KB/s" (Western digits).
    public static func speedText(_ bytesPerSecond: Double?) -> String {
        guard let v = bytesPerSecond, v.isFinite, v >= 0 else { return "-" }
        let mb = v / 1_048_576
        if mb >= 1 { return String(format: "%.1f MB/s", mb) }
        return "\(Int((v / 1024).rounded())) KB/s"
    }
}

// MARK: - Frozen picture (old QB's fault, fixed)

/// The picture stands still while the time (and the sound) goes on.
///
/// What old QB did and why the picture stayed frozen: its watchdog waited 3.5 s, then only restarted the video
/// output (video track off and on) without a seek. A restarted decoder can only start again at the next key frame,
/// which in web releases is often 5-10 s away, so the picture stayed frozen; and before that key frame came the
/// watchdog saw "no frames" again and restarted the output again, so on long-GOP files it never came back until a
/// full reopen (after up to 30 s backoff). Old QB also never seeked on purpose (it feared a tiny sound blip).
///
/// Here: a frozen picture is noticed after 1.5 s (VLC refreshes its frame counter about once a second); the first
/// cure restarts the output AND seeks to the current second (the decoder starts from the key frame before it, so the
/// picture comes back at once, a few milliseconds of sound at most); if that did not bring frames in 3 s, the same
/// link is reopened at the same second; only then does it give up (the player keeps the link; he can tap the network
/// pill to reload). Each cure waits for frames before the next.
public struct FreezeWatch: Sendable {
    public enum Cure: Equatable, Sendable { case none, restartAndSeek, reopen, giveUp }

    public static let frozenAfter: TimeInterval = 1.5
    public static let cureWait: TimeInterval = 3.0

    private var lastFrames: Int?
    private var lastFrameAt: TimeInterval?
    private var lastTime: Double?
    private var everFrames = false
    private var cures = 0
    private var lastCureAt: TimeInterval?

    public init() {}

    public mutating func reset() { self = FreezeWatch() }

    /// One reading: frames shown so far, the film's time, and whether it should be moving (playing, not seeking,
    /// not buffering, app in front).
    public mutating func feed(frames: Int?, time: Double, moving: Bool, now: TimeInterval) -> Cure {
        defer { lastTime = time }
        guard let frames else { return .none }
        if let l = lastFrames, frames < l {
            // The counter started over (reopen): fresh start, but the cure count stays.
            lastFrames = frames
            lastFrameAt = now
            return .none
        }
        if lastFrames == nil || frames > lastFrames! {
            if frames > 0 { everFrames = true }
            lastFrames = frames
            lastFrameAt = now
            // Pictures move again for a while: the cures are forgotten.
            if let c = lastCureAt, now - c > 20 { cures = 0 }
            return .none
        }
        let timeMoving = moving && (lastTime.map { time > $0 + 0.01 } ?? false)
        guard everFrames, timeMoving, let since = lastFrameAt else {
            if !moving { lastFrameAt = now }
            return .none
        }
        guard now - since >= Self.frozenAfter else { return .none }
        if let c = lastCureAt, now - c < Self.cureWait { return .none }
        lastCureAt = now
        cures += 1
        lastFrameAt = now
        switch cures {
        case 1: return .restartAndSeek
        case 2: return .reopen
        default: return .giveUp
        }
    }
}

// MARK: - Pause / resume sound

/// After pause then play, about a second played with no sound (QBB2-9 on his phone). Causes: the app never set an
/// audio session for films (so iOS deactivated it on pause and resume waited for it), and VLC's iOS audio output
/// throws away its buffered sound on pause. The cure: a movie playback session that is kept active while paused
/// (re-activated shortly after VLC deactivates it), and the resume starts the sound and picture together.
public enum PauseSound {
    /// When to re-activate the session after a pause (VLC turns it off from its own thread).
    public static let keepAliveDelays: [Double] = [0.15, 0.6, 1.5]
    /// QBB2-16: the backstop check after a resume reads VLC's sound counters this long after it, then this long
    /// later (was 0.2 s + 0.9 s: over a second of silence before any cure).
    public static let checkFirst: Double = 0.15
    public static let checkSecond: Double = 0.5
    /// QBB2-16: a temporary line on the player with the sound counters after each resume (easy to turn off).
    public static let showDiagnostic = true
}

// MARK: - Natural end

/// Natural end of a film once the time is past the last seconds (a network file stops a little before its length).
public enum FilmEnd {
    public static func reached(time: Double, duration: Double) -> Bool {
        PlaybackEnd.isNaturalEnd(time: time, duration: duration)
    }
}

// MARK: - Black bars inside the picture (item 41)

/// Bars that are part of the video itself (a wide film saved in a 16:9 frame). From the brightness of each row of a
/// small picture of a frame (0...255), the rows at the top and bottom that are near black are counted. Returns the
/// share of the height that is real picture (1 = no bars), only when both bars are clear and about equal.
public enum BlackBars {
    public static func contentShare(rowLuma: [Double], threshold: Double = 22) -> Double? {
        let n = rowLuma.count
        guard n >= 20 else { return nil }
        var top = 0
        while top < n / 2, rowLuma[top] <= threshold { top += 1 }
        var bottom = 0
        while bottom < n / 2, rowLuma[n - 1 - bottom] <= threshold { bottom += 1 }
        let t = Double(top) / Double(n), b = Double(bottom) / Double(n)
        // Thin edges are not bars; very uneven ones are a dark scene, not bars.
        guard t >= 0.04, b >= 0.04, abs(t - b) <= 0.03, t + b < 0.5 else { return nil }
        return 1 - t - b
    }
}

// MARK: - QBB2-20: back after a long time away, a stop with time left

/// QBB2-20: after the app sat in the background (10 min paused on build 39), iOS had dropped the player's
/// connections: VLC read the end of its local link and said "ended" at 8:43 with 33:57 left, the end card came up
/// and the film never went on. The end card is now only for a real end, and everything else reopens the film at
/// the second it was on.
public enum AwayRecovery {
    /// Away at least this long: the film is opened again on return (paused or not), before he presses anything.
    public static let reopenAfterAway: Double = 60
    /// After play (a resume, back in front): no movement for this long means the link is dead.
    public static let resumeWatch: Double = 5
    /// Stalled this long while film is stored but the player reads nothing: the local link is dead.
    public static let deadReaderAfter: Double = 8
    /// Opens of the same second before the other sources are tried.
    public static let maxReopens = 3

    /// A real end: in the last 90 s, the last 2 %, or inside the end credits. Unknown length: VLC's word is taken.
    public static func isRealEnd(time: Double, duration: Double, creditsStart: Double? = nil) -> Bool {
        guard duration > 0 else { return true }
        if time >= duration - 90 { return true }
        if time >= duration * 0.98 { return true }
        if let c = creditsStart, c > 0, time >= c - 1 { return true }
        return false
    }

    /// Stalled with film stored ahead and the player reading nothing: what is stored never reaches it.
    public static func readerDead(stalledFor: Double, aheadStored: Double?, readRate: Double?) -> Bool {
        guard stalledFor >= deadReaderAfter, let a = aheadStored, a > 5 else { return false }
        return (readRate ?? 0) < 1_000
    }
}

// MARK: - QBB2-20: paused, a few seconds away, back: the film stays where it was

/// QBB2-20 (build 47): paused, out of the app ~5 s, back: the film started again from the beginning. A short time
/// away with a paused film now changes nothing (same frame, same second, still paused); a dead link found then is
/// only opened again when he presses play. A reopen goes back to the film's last good second and checks that the
/// player really got there.
public enum AwayReturn: Equatable, Sendable {
    /// Keep everything as it is (the picture is only drawn again).
    case nothing
    /// Open the film again now at its second (paused or playing as it was).
    case reopen
    /// Stay paused; the dead link is opened again at its second when he presses play.
    case reopenOnPlay
}

extension AwayRecovery {
    /// What to do on coming back to the app.
    public static func onReturn(away: Double, wasPlaying: Bool, engineDead: Bool, endedEarly: Bool) -> AwayReturn {
        let broken = engineDead || endedEarly
        if away > reopenAfterAway { return .reopen }
        if wasPlaying { return broken ? .reopen : .nothing }
        return broken ? .reopenOnPlay : .nothing
    }

    /// The second a reopen goes back to: the film's own second while the engine is healthy; else the last second
    /// it was seen healthy on (a failing engine can report 0), else the saved one.
    public static func reopenSecond(current: Double, lastGood: Double, saved: Double?, engineHealthy: Bool) -> Double {
        if engineHealthy, current > 1 { return current }
        if lastGood > 1 { return lastGood }
        if let s = saved, s > 1 { return s }
        return max(0, current)
    }

    /// The watchdogs (no movement after play, stored film not read, a stall reload, a reopen on "ended"/"failed")
    /// only run while the film should play and the app is in front.
    public static func watchdogsRun(playing: Bool, appActive: Bool) -> Bool { playing && appActive }
}

// MARK: - QBB2-29: playing, out of the app, back: the film started again from 0:00

/// QBB2-29 (build 39c): playing, out of the app (home or another app) and back: the film began again at 0:00.
/// While away iOS dropped the player's local link, VLC reached the end of it and stopped; its readings are ignored
/// in the background, so on return the engine still looked "paused" and was simply told to play, and VLC plays a
/// stopped film from its beginning. Now the second is taken before the pause, a stopped player is never played in
/// place (it is opened again at that second), and a reading far behind that second right after the return (with no
/// seek of his) is a restart, never the film's position.
extension AwayRecovery {
    /// The second taken when leaving the app, before the pause: the film's own while healthy, else the last good one,
    /// else the saved one (`reopenSecond`).
    public static func leaveSecond(current: Double, lastGood: Double, saved: Double?, engineHealthy: Bool) -> Double {
        reopenSecond(current: current, lastGood: lastGood, saved: saved, engineHealthy: engineHealthy)
    }

    /// The second to go on from on return: the one taken when leaving (a reading taken in or right after the
    /// background can be the 0 of a stopped player), else what the player has now.
    public static func returnSecond(left: Double?, now: Double) -> Double {
        if let l = left, l > 1 { return l }
        return max(0, now)
    }

    /// A paused film told to play again: play it in place only while the player still holds it. A player that
    /// stopped or ended under it (its link died) would start the film from its beginning: it is opened again at
    /// its second instead. `resuming` = it had played and was paused (not a fresh open, not "watch again").
    public static func playInPlace(resuming: Bool, playerStopped: Bool) -> Bool {
        !(resuming && playerStopped)
    }

    /// Right after the return, the player reports a second far behind the one it went on from, and he did not
    /// seek: the player started the film again (a dead link reopened from the start). Never the film's position.
    public static func jumpedBack(reported: Double, expected: Double, seekedSince: Bool, tolerance: Double = 10) -> Bool {
        guard !seekedSince, expected > tolerance else { return false }
        return reported < expected - tolerance
    }

    /// How long after the return a reading far behind is taken as a restart.
    public static let returnGuard: Double = 12
}

/// QBB2-20: after a reopen, the player must really be at the saved second (a seek given before the link could seek,
/// or a start time the player ignored, opened the film at 0:00). Checked once the picture and the length are known;
/// behind by more than `tolerance`: seek there again, at most `maxSeeks` times.
public struct ResumeVerify: Sendable {
    public enum Step: Equatable, Sendable { case wait, ok, seek, giveUp }

    public let target: Double
    public var tolerance: Double = 5
    public var maxSeeks = 2
    public private(set) var seeks = 0

    public init(target: Double) { self.target = target }

    /// `reported` is the player's own second (not the one shown while a seek is pending); `ready` = picture shown
    /// and the length known.
    public mutating func check(reported: Double, ready: Bool) -> Step {
        guard target > tolerance else { return .ok }
        guard ready else { return .wait }
        if reported >= target - tolerance { return .ok }
        guard seeks < maxSeeks else { return .giveUp }
        seeks += 1
        return .seek
    }
}
