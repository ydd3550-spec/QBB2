import Foundation

/// QBB2-15: safety checks for the sound handed to on-device speech recognition (subtitle sync).
/// A capture that comes back empty, negative (an error code) or too short is never used, so the
/// buffer copy can't run on an empty array.
public enum SpeechSamples {
    /// How many samples to read from a capture that reported `reported` (may be an error code below 0),
    /// never more than the buffer holds. 0 = nothing usable.
    public static func readable(reported: Int, capacity: Int) -> Int {
        guard reported > 0, capacity > 0 else { return 0 }
        return min(reported, capacity)
    }

    /// At least half a second of sound, or recognition is skipped.
    public static func isUsable(count: Int, rate: Int) -> Bool {
        guard rate > 0 else { return false }
        return count > 0 && count > rate / 2
    }
}
