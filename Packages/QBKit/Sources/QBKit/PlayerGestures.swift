import Foundation

/// QBB2-22: the gestures on the film itself (Apple TV feel). One finger, decided once per drag:
/// - sideways anywhere: scrub the film (the timeline runs left → right in Arabic too, like Apple TV);
/// - up/down on the left part: screen brightness; on the right part: volume;
/// - down in the middle part: shrink the player into the mini player.
/// A drag that starts on the very top or bottom edge is left to the system (Control Center, home indicator).
public enum PlayerGestures {
    public enum Zone: Equatable, Sendable { case left, center, right }
    public enum Axis: Equatable, Sendable { case horizontal, vertical }
    public enum Kind: Equatable, Sendable { case brightness, volume, scrub, minimize, none }

    /// Points from the top / bottom edge where a drag is not ours.
    public static let deadEdge: Double = 22
    /// Travel before the axis is decided.
    public static let decideAfter: Double = 10
    /// Sideways wins only when clearly sideways (and the same for up/down), so a slanted drag never does both.
    public static let lockRatio: Double = 1.2
    /// The left / right parts (brightness / volume); the middle between them is the shrink-down strip.
    public static let sideShare: Double = 0.38

    public static func zone(x: Double, width: Double) -> Zone {
        guard width > 0 else { return .center }
        let f = x / width
        if f < sideShare { return .left }
        if f > 1 - sideShare { return .right }
        return .center
    }

    /// nil until the finger moved far enough, or while the drag is too slanted to call.
    public static func axis(dx: Double, dy: Double) -> Axis? {
        let ax = abs(dx), ay = abs(dy)
        guard max(ax, ay) >= decideAfter else { return nil }
        if ax >= ay * lockRatio { return .horizontal }
        if ay >= ax * lockRatio { return .vertical }
        return nil
    }

    /// What this drag does (decided once, from where it started and its first movement).
    public static func kind(startX: Double, startY: Double, width: Double, height: Double, dx: Double, dy: Double) -> Kind? {
        if startY < deadEdge || startY > height - deadEdge { return Kind.none }
        guard let a = axis(dx: dx, dy: dy) else { return nil }
        if a == .horizontal { return .scrub }
        switch zone(x: startX, width: width) {
        case .left: return .brightness
        case .right: return .volume
        case .center: return dy > 0 ? .minimize : Kind.none
        }
    }

    /// Brightness / volume after an up/down drag: up raises. 80 % of the screen's height is the full range.
    public static func level(start: Double, dy: Double, height: Double) -> Double {
        guard height > 0, start.isFinite else { return clamp01(start) }
        return clamp01(start - dy / (height * 0.8))
    }

    /// Seconds one full screen width scrubs: a tenth of the film, between 1 and 5 minutes.
    public static func scrubSpan(duration: Double) -> Double {
        guard duration > 0 else { return 60 }
        return min(300, max(60, duration * 0.1))
    }

    /// The second a sideways drag points at (never past the last second).
    public static func scrubTarget(start: Double, dx: Double, width: Double, duration: Double) -> Double {
        guard width > 0 else { return start }
        let t = start + dx / width * scrubSpan(duration: duration)
        let top = duration > 1 ? duration - 1 : max(start, t)
        return min(top, max(0, t))
    }

    /// "+1:20" / "-0:35" (Western digits; hours when needed).
    public static func deltaLabel(_ seconds: Double) -> String {
        // QBB2-69: never Int(NaN/inf).
        let s = seconds.isFinite ? Int(min(abs(seconds), 1e7).rounded()) : 0
        let sign = seconds < 0 && s > 0 ? "-" : "+"
        let h = s / 3600, m = (s % 3600) / 60, r = s % 60
        if h > 0 { return sign + String(format: "%d:%02d:%02d", h, m, r) }
        return sign + String(format: "%d:%02d", m, r)
    }

    // MARK: shrink to the mini player

    public static let minimizeDistance: Double = 110

    /// Far enough down, or a quick flick down.
    public static func minimizeCommit(dy: Double, velocity: Double) -> Bool {
        dy >= minimizeDistance || (dy >= 40 && velocity >= 700)
    }

    /// 0 ... 1 while the finger pulls the player down (the picture shrinks with it).
    public static func minimizeProgress(dy: Double) -> Double { clamp01(dy / (minimizeDistance * 2)) }

    // MARK: double tap

    /// The side a double tap seeks: left half back, right half forward (the film's direction, also in Arabic).
    public static func doubleTapDelta(x: Double, width: Double, step: Double = 10) -> Double {
        x < width / 2 ? -step : step
    }

    static func clamp01(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
}

/// QBB2-22: where the floating mini player rests: one of the two lower corners above the tab bar, kept between
/// launches. A throw sideways past the screen's edge closes it.
public struct MiniPlayerDock: Equatable, Sendable {
    public enum Corner: String, Codable, Sendable { case leading, trailing }

    public var corner: Corner
    public init(corner: Corner = .trailing) { self.corner = corner }

    /// The corner a drag ends in (where the finger let go, carried a little by its speed).
    public static func corner(endX: Double, velocityX: Double, width: Double) -> Corner {
        let projected = endX + velocityX * 0.15
        return projected < width / 2 ? .leading : .trailing
    }

    /// Thrown off the side: closed (and its second kept).
    public static func dismisses(endX: Double, velocityX: Double, width: Double, miniWidth: Double) -> Bool {
        let projected = endX + velocityX * 0.2
        return projected < -miniWidth * 0.25 || projected > width + miniWidth * 0.25
    }
}

/// QBB2-22: the quick subtitle switch at the top of the subtitle list - official Arabic, Arabic matched to the speech
/// by itself, and English. Decides which file each choice plays (indices into the list without "off").
public enum SubtitleQuick {
    public enum Choice: String, CaseIterable, Sendable { case arabicOfficial, arabicSynced, english }

    public struct Track: Equatable, Sendable {
        public let lang: String?
        /// In the film's file (its own track) rather than an outside file.
        public let embedded: Bool
        /// An outside file the speech sync can read.
        public let syncable: Bool
        /// The sync already found it belongs to this film.
        public let matched: Bool
        public init(lang: String?, embedded: Bool, syncable: Bool, matched: Bool = false) {
            self.lang = lang; self.embedded = embedded; self.syncable = syncable; self.matched = matched
        }
    }

    /// The track a choice plays, or nil when there is none for it.
    /// - Official Arabic: the film's own Arabic track first, else the first Arabic file (shown as it is, no sync).
    /// - Synced Arabic: an outside Arabic file the sync can read (one already matched first).
    /// - English: the film's own English track first, else the first English file.
    public static func pick(_ choice: Choice, in tracks: [Track]) -> Int? {
        let idx = Array(tracks.indices)
        switch choice {
        case .arabicOfficial:
            return idx.first { tracks[$0].lang == "ar" && tracks[$0].embedded } ?? idx.first { tracks[$0].lang == "ar" }
        case .arabicSynced:
            let ok = idx.filter { tracks[$0].lang == "ar" && !tracks[$0].embedded && tracks[$0].syncable }
            return ok.first { tracks[$0].matched } ?? ok.first
        case .english:
            return idx.first { tracks[$0].lang == "en" && tracks[$0].embedded } ?? idx.first { tracks[$0].lang == "en" }
        }
    }

    /// The choice the playing track stands for (nil: another language, or off).
    public static func current(track: Track?, syncOn: Bool) -> Choice? {
        guard let t = track else { return nil }
        switch t.lang {
        case "ar": return (syncOn && !t.embedded && t.syncable) ? .arabicSynced : .arabicOfficial
        case "en": return .english
        default: return nil
        }
    }
}
