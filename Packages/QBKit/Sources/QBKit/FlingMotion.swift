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
}
