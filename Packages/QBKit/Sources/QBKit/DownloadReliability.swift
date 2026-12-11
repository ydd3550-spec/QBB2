import Foundation

// QBB2-10 downloads: the rules that decide what happens when a download is cut off, how long to wait before trying
// again, how progress is counted across a continue, and when a download that stopped moving counts as stuck.
// Pure logic, tested on Linux; the app only feeds it what URLSession reports.

/// Why one try of a download ended without a file.
public enum DownloadFailure: Equatable, Sendable {
    /// No internet, timed out, connection lost, host not found: try again (the bytes so far are kept).
    case network
    /// The host answered 5xx or 429 (busy): try again after a wait.
    case server
    /// 401/403/404/410: the link was refused or has expired. One more quick try, then he picks again.
    case refused
    /// The host would not continue from the saved point (416, or the saved point was rejected): start at byte 0.
    case badResume
    /// The answer was a web page or JSON, not a film: trying again gives the same page.
    case notVideo
    /// The phone has no room left.
    case noSpace
    /// Cancelled on purpose (his pause or delete); nothing to do.
    case cancelled
    /// Anything else: tried again a few times like a network cut.
    case other

    /// Reads a URLSession error code (NSURLError*, or a POSIX code when `posix` is true), the HTTP status of the
    /// answer and its content type. `resumedFromSavedPoint` and `bytesThisTry` tell a rejected continue apart from
    /// a plain failure: a continue that ends at once with nothing received and nothing new to continue from.
    public static func classify(errorCode: Int?, posix: Bool = false, status: Int?, contentType: String?,
                                resumedFromSavedPoint: Bool = false, bytesThisTry: Int64 = 0,
                                gotNewResumePoint: Bool = false) -> DownloadFailure? {
        if let code = errorCode {
            if posix { return code == 28 ? .noSpace : .other }   // ENOSPC
            switch code {
            case -999: return .cancelled
            case -1001, -1003, -1004, -1005, -1006, -1009, -1018, -1019, -1020, -2000, -997, -996, -1200, -1206:
                return .network
            case -3003, -3000, -3001:
                // QBB2-46: a continue whose saved partial file is gone (the system cleaned it) fails here at once
                // with nothing received: that saved point is dead (before, it read as "no space" forever).
                if resumedFromSavedPoint && bytesThisTry == 0 && !gotNewResumePoint { return .badResume }
                return .noSpace
            case -1011, -1017, -1015, -1016:
                if resumedFromSavedPoint && bytesThisTry == 0 && !gotNewResumePoint { return .badResume }
                return .server
            case -1008, -1100, -1102:
                return .refused
            default:
                if resumedFromSavedPoint && bytesThisTry == 0 && !gotNewResumePoint { return .badResume }
                return .other
            }
        }
        if let status {
            if status == 416 { return .badResume }
            if status == 429 || (500..<600).contains(status) { return .server }
            if [401, 403, 404, 410].contains(status) { return .refused }
            if status >= 400 { return .other }
        }
        if LinkCheck.verdict(status: status ?? 200, contentType: contentType) == .dead { return .notVideo }
        return nil
    }
}

/// How many times, and after how long, a cut-off download is tried again by itself.
public struct DownloadRetryPolicy: Equatable, Sendable {
    /// Automatic tries in a row before it shows as stopped (his tap then starts the count again).
    public var maxAttempts: Int
    /// First wait in seconds; each next wait doubles, never above `cap`.
    public var base: TimeInterval
    public var cap: TimeInterval

    public init(maxAttempts: Int = 8, base: TimeInterval = 2, cap: TimeInterval = 60) {
        self.maxAttempts = maxAttempts
        self.base = base
        self.cap = cap
    }

    public static let standard = DownloadRetryPolicy()

    /// The wait before try number `attempt` (1 = the first try again), or nil when it should not be tried again.
    /// `jitter` in 0...1 spreads tries a little (up to +20%) so several downloads do not hit the host together.
    public func delay(failure: DownloadFailure, attempt: Int, jitter: Double = 0) -> TimeInterval? {
        guard attempt >= 1 else { return 0 }
        switch failure {
        case .cancelled, .notVideo, .noSpace:
            return nil
        case .refused:
            return attempt <= 2 ? 3 : nil
        case .badResume:
            // Starting again from byte 0 is a fresh try: at once, but only a couple of times.
            return attempt <= 3 ? 1 : nil
        case .network, .server, .other:
            guard attempt <= maxAttempts else { return nil }
            let raw = base * pow(2, Double(attempt - 1))
            let j = min(max(jitter, 0), 1)
            return min(cap, raw) * (1 + 0.2 * j)
        }
    }

    /// True when the saved resume point should be thrown away before the next try.
    public static func dropsResumePoint(_ failure: DownloadFailure) -> Bool { failure == .badResume }
}

/// Counts the bytes of one download across continues, the way the bar shows them. URLSession reports each piece it
/// writes (`bytesWritten`) and, when a try continues an earlier one, the offset it continued from and the full size.
/// The meter adds them itself, so the number is the same whether or not the system's own total counts the offset.
public struct DownloadMeter: Equatable, Sendable {
    public private(set) var written: Int64
    public private(set) var total: Int64
    /// True after the host would not continue and the file started at byte 0 again (the bar may step back once).
    public private(set) var restarted = false
    private var offset: Int64 = 0
    private var sizeFromResume = false

    /// `already`: bytes known on screen before this try (kept until the try says where it really continues from).
    public init(already: Int64 = 0, total: Int64 = 0) {
        self.written = max(already, 0)
        self.total = max(total, 0)
    }

    /// A try continued at `offset` of a file of `expected` bytes (≤ 0 when the host did not say).
    public mutating func resumed(at offset: Int64, expected: Int64) {
        if offset <= 0 && written > 0 { restarted = true }
        self.offset = max(offset, 0)
        written = self.offset
        if expected > 0 {
            total = expected
            sizeFromResume = true
        }
    }

    /// A piece was written. `expectedToWrite` is URLSession's expected total for this try (≤ 0 when unknown);
    /// `totalWritten` is its own running count, used as a floor (it catches up a download the system kept running
    /// while the app was closed, whose earlier pieces this meter never saw).
    public mutating func wrote(_ bytes: Int64, expectedToWrite: Int64, totalWritten: Int64 = 0) {
        written = max(written + max(bytes, 0), totalWritten)
        if expectedToWrite > 0 && !sizeFromResume {
            // Normally the full size. If it is smaller than what is already on the phone, the host gave only the
            // rest of a continued file: the full size is the offset plus that.
            total = expectedToWrite >= written ? expectedToWrite : offset + expectedToWrite
        }
        if total > 0 && written > total { total = written }
    }

    /// 0...1, or nil when the size is not known (show bytes only).
    public var fraction: Double? { total > 0 ? min(1, Double(written) / Double(total)) : nil }
}

/// Notices a download that stopped moving: running, but no new byte for `limit` seconds.
public struct DownloadStall: Equatable, Sendable {
    public let limit: TimeInterval
    /// QBB2-46: a pause in the readings longer than this (the app was away, the ticks stopped) starts the count again.
    public let gap: TimeInterval
    private var bytes: Int64 = -1
    private var since: Date?
    private var last: Date?

    public init(limit: TimeInterval = 75, gap: TimeInterval = 10) {
        self.limit = limit
        self.gap = gap
    }

    /// Feed the bytes so far each tick; true once they have not grown for `limit` seconds of watching. Before
    /// QBB2-46 the time the app spent away counted too, so the first tick back cut a healthy download at once (and a
    /// host without resume then started it again from 0).
    public mutating func observe(bytes now: Int64, at time: Date) -> Bool {
        defer { last = time }
        if now != bytes || since == nil || last.map({ time.timeIntervalSince($0) > gap }) ?? true {
            bytes = now
            since = time
            return false
        }
        return time.timeIntervalSince(since!) >= limit
    }

    public mutating func reset() {
        bytes = -1
        since = nil
        last = nil
    }
}
