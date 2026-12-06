import Foundation

/// QBB2-15: counts the moments the network comes back (offline → online). Pictures that failed while offline
/// load again at each one, without having to scroll them off and back on screen.
public struct ReconnectCounter: Equatable, Sendable {
    public private(set) var online: Bool
    public private(set) var count = 0

    public init(online: Bool = true) { self.online = online }

    /// Feeds the latest network state; true when it just came back.
    @discardableResult
    public mutating func update(online now: Bool) -> Bool {
        defer { online = now }
        guard now, !online else { return false }
        count += 1
        return true
    }
}

/// QBB2-15: whether a picture should be asked for again when the network comes back: only one that has an
/// address and whose last load failed (a picture already shown, or still loading, is left alone).
public enum ImageRetry {
    public static func shouldRetry(hasURL: Bool, lastLoadFailed: Bool) -> Bool { hasURL && lastLoadFailed }
}
