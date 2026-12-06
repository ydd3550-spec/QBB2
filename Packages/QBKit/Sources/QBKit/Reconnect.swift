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

/// QBB2-15: after a trailer fails in the trailer window, whether to try the title's next trailer. Only when YouTube
/// itself refused that video (an error code: embedding off, removed, private); a failure with no code means
/// YouTube's player never even loaded in 14 s (the network, or YouTube not answering), which the next trailer
/// can't fix, so the window closes at once instead of waiting 14 s more per trailer.
public enum TrailerRetry {
    public static func tryNext(errorCode: Int?, hasNext: Bool) -> Bool { hasNext && errorCode != nil }
}

/// QBB2-15: where each horizontal Home row was scrolled (the first card he could see), so a row that scrolled far
/// off screen (and was rebuilt by the lazy page) comes back where he left it.
public struct RowScrollMemory: Sendable {
    private var spots: [String: String] = [:]

    public init() {}

    /// Called as the row scrolls (nil = back at its start).
    public mutating func set(_ itemID: String?, row: String) {
        spots[row] = itemID
    }

    /// The card to open the row on: only one still in the row and not its first card (the start needs no help).
    public func position(row: String, in ids: [String]) -> String? {
        guard let id = spots[row], let i = ids.firstIndex(of: id), i > 0 else { return nil }
        return id
    }
}
