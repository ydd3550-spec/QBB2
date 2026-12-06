import Foundation

/// QBB2-14 (feel): carries the finger's speed into the animation that finishes a drag, so a card or a panel that is
/// flicked keeps going at the speed it was thrown (no slow-down at release), and one let go early springs back from
/// the speed it had instead of starting from rest.
public enum FlingMotion {
    /// The spring's starting speed as a share of the distance left per second (SwiftUI's `initialVelocity` unit),
    /// from the finger's release speed in points per second. Positive = toward where the value is going.
    /// 0 for no distance or a non-finite input; clamped to ±`limit` so a wild flick never overshoots.
    public static func relativeVelocity(_ pointsPerSecond: Double, distance: Double, limit: Double = 12) -> Double {
        guard pointsPerSecond.isFinite, distance.isFinite, abs(distance) >= 1 else { return 0 }
        let v = pointsPerSecond / abs(distance)
        return min(limit, max(-limit, v))
    }

    /// QBB2-15: where a view flicked away should end up (signed, in points): past `offscreen` in the direction it
    /// was going (the projected end first, then where it is now), or further if the flick projects further.
    /// 0 when there is no direction at all.
    public static func exitTarget(current: Double, predicted: Double, offscreen: Double) -> Double {
        let p = predicted.isFinite ? predicted : 0
        let c = current.isFinite ? current : 0
        let dir: Double = p != 0 ? (p > 0 ? 1 : -1) : (c > 0 ? 1 : (c < 0 ? -1 : 0))
        guard dir != 0 else { return 0 }
        return dir * max(abs(offscreen), abs(p), abs(c))
    }
}

/// QBB2-15: the player's progress bar drag. A touch that starts on (or near) the knob grabs it where it is, so the
/// film does not jump to the finger; the bar then follows the finger's movement one to one (no speed, no
/// acceleration: a precise seek). A touch elsewhere on the bar still seeks to that point, as before. Sliding the
/// finger far above or below the bar cancels the drag (nothing is seeked).
public struct ScrubDrag: Equatable, Sendable {
    /// How close to the knob's centre a touch grabs it.
    public static let grabRadius: Double = 22
    /// How far off the bar (up or down) the finger may go before the drag is cancelled.
    public static let cancelDistance: Double = 80

    /// Added to the finger's x so the knob stays under the same spot of the finger.
    public let offset: Double
    public let width: Double

    /// `fraction` is where the knob is now (0...1), `startX` where the finger came down.
    public init(startX: Double, fraction: Double, width: Double) {
        self.width = width
        let knob = min(1, max(0, fraction.isFinite ? fraction : 0)) * width
        offset = abs(startX - knob) <= Self.grabRadius ? knob - startX : 0
    }

    public var grabbedKnob: Bool { offset != 0 }

    /// The bar's position (0...1) for the finger at `x`.
    public func fraction(atX x: Double) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return min(1, max(0, (x + offset) / width))
    }

    /// True once the finger has left the bar by more than `cancelDistance` up or down.
    public static func isCancelled(verticalTravel dy: Double) -> Bool {
        dy.isFinite && abs(dy) > cancelDistance
    }
}

/// QBB2-15: the id that ties a tile to the page it opens for the zoom transition (genre, platform and region
/// tiles → their pushed page). Films and series of the same genre or region get different ids (both rows can be
/// on Home at once, and one id must never be on screen twice).
public enum ZoomTransitionID {
    public static func genre(_ id: Int, kind: MediaKind) -> String { "zoom.genre.\(id).\(kind.rawValue)" }
    public static func platform(_ id: Int) -> String { "zoom.platform.\(id)" }
    public static func region(_ raw: String, kind: MediaKind) -> String { "zoom.region.\(raw).\(kind.rawValue)" }
}
