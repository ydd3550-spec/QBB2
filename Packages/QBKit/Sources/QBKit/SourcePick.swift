import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// QBB2-16: picking a source that works, quickly. Before, the first link (usually a 40-80 Mbit/s 4K remux) was
// opened blindly and given 20 s; the quick checks only skipped dead links. Now the best few links of each picture
// group are measured in parallel first (how fast the host answers and how fast it sends, about 2 MB in all), and the
// highest picture whose link is fast enough for its own bitrate is opened; nothing measured after 2.5 s → the rank
// order as before.

/// What one measured probe found.
public struct ProbeMeasure: Sendable, Equatable {
    public var alive: Bool
    /// Time to the host's answer (ms).
    public var firstByteMs: Int?
    /// Kilobits per second while the body came.
    public var kbps: Double?
    public var size: Int64?

    public init(alive: Bool, firstByteMs: Int?, kbps: Double?, size: Int64?) {
        self.alive = alive; self.firstByteMs = firstByteMs; self.kbps = kbps; self.size = size
    }
}

public enum SourcePick {
    /// QBB2-16: the measured pick is on (the old rank order comes back with false).
    public static let enabled = true
    /// How long the first pick waits for measurements, from the first link found.
    public static let waitSeconds: Double = 2.5
    /// A host slower than this to answer is not "fast enough" for the first pick.
    public static let maxFirstByteMs = 1500
    /// The link must bring this many times the film's own bitrate.
    public static let headroom = 1.3

    /// How many links to measure and how much of each (Low Data Mode and the data saver: fewer, smaller).
    public static func budget(profile: DataProfile, lowData: Bool) -> (count: Int, bytes: Int) {
        if lowData || profile == .saver { return (3, 64 * 1024) }
        return (8, 256 * 1024)
    }

    /// Bitrate (kbit/s) a picture group needs when the file's size or the film's length is unknown.
    public static func assumedKbps(_ tier: SourceTier) -> Double {
        switch tier {
        case .uhd: 25_000
        case .fhd: 8_000
        case .hd: 3_000
        case .low: 1_200
        }
    }

    /// One candidate as the picker sees it (in rank / try order).
    public struct Candidate: Sendable, Equatable {
        public var tier: SourceTier
        public var host: String
        /// Never measured (a torrent, a debrid resolve link, not http).
        public var measurable: Bool
        public var size: Int64?
        public init(tier: SourceTier, host: String, measurable: Bool, size: Int64?) {
            self.tier = tier; self.host = host; self.measurable = measurable; self.size = size
        }
    }

    /// Which candidates to measure: the first ones of each picture group in the data setting's order (4K: 3,
    /// 1080p: 3, 720p: 2, then the rest), at most two per host, `count` in all. Indexes into `candidates`.
    public static func toMeasure(_ candidates: [Candidate], profile: DataProfile, count: Int) -> [Int] {
        let perTier: [SourceTier: Int] = [.uhd: 3, .fhd: 3, .hd: 2, .low: 2]
        var out: [Int] = []
        var hosts: [String: Int] = [:]
        var tiers: [SourceTier: Int] = [:]
        func take(_ i: Int, _ c: Candidate) {
            out.append(i)
            hosts[c.host, default: 0] += 1
            tiers[c.tier, default: 0] += 1
        }
        for pass in 0..<2 {
            for t in SourceList.tierOrder(profile) {
                for (i, c) in candidates.enumerated() where c.tier == t && c.measurable && !out.contains(i) {
                    if out.count >= count { return out }
                    if hosts[c.host, default: 0] >= 2 { continue }
                    if pass == 0, tiers[t, default: 0] >= perTier[t, default: 2] { break }
                    take(i, c)
                }
            }
        }
        return out
    }

    /// The film's bitrate in kbit/s from its size and length, else the group's assumed one.
    public static func neededKbps(_ c: Candidate, filmSeconds: Double?) -> Double {
        if let s = c.size, s > 0, let d = filmSeconds, d > 60 { return Double(s) * 8 / 1000 / d * headroom }
        return assumedKbps(c.tier) * headroom
    }

    public static func fastEnough(_ c: Candidate, _ m: ProbeMeasure, filmSeconds: Double?) -> Bool {
        guard m.alive, let t = m.firstByteMs, t <= maxFirstByteMs, let k = m.kbps else { return false }
        var c = c
        if c.size == nil { c.size = m.size }
        return k >= neededKbps(c, filmSeconds: filmSeconds)
    }

    public enum Choice: Equatable, Sendable {
        /// Measurements are still coming and the wait is not over.
        case wait
        /// Open this one (index into the candidates).
        case pick(Int)
        /// Nothing measured is fast enough: the plain rank order.
        case rankOrder
    }

    /// - candidates: in try order; skip: indexes already tried or known dead; measures: by index; pending: indexes
    ///   measured but not answered yet; waited: seconds since the first link was found.
    /// The highest picture group (in the data setting's order) with a link fast enough wins, in rank order inside
    /// the group. While a better group's measurement is still pending and the wait is not over, it waits.
    public static func choose(_ candidates: [Candidate], measures: [Int: ProbeMeasure], pending: Set<Int>,
                              skip: Set<Int>, profile: DataProfile, filmSeconds: Double?, waited: Double) -> Choice {
        let open = candidates.indices.filter { !skip.contains($0) }
        guard !open.isEmpty else { return .rankOrder }
        for t in SourceList.tierOrder(profile) {
            let group = open.filter { candidates[$0].tier == t }
            if let i = group.first(where: { i in measures[i].map { fastEnough(candidates[i], $0, filmSeconds: filmSeconds) } ?? false }) {
                return .pick(i)
            }
            // A better group is still being measured: wait for it (2.5 s at most).
            if waited < waitSeconds, group.contains(where: { pending.contains($0) }) { return .wait }
        }
        if waited < waitSeconds, !pending.isEmpty { return .wait }
        return .rankOrder
    }
}

extension LinkCheck {
    /// QBB2-16: the quick check that also measures: the time to the host's answer and the speed while `bytes` of
    /// the body come (one request, Range 0-…, off the main thread). Same verdict as `readHead`.
    public static func measure(url: URL, headers: [String: String], session: URLSession, timeout: TimeInterval,
                               bytes: Int) async -> (head: Head, firstByteMs: Int?, kbps: Double?) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("bytes=0-\(max(headBytes, bytes) - 1)", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let began = ProcessInfo.processInfo.systemUptime
        #if canImport(FoundationNetworking)
        guard let (data, resp) = try? await session.data(for: req) else {
            return (Head(status: nil, contentType: nil, size: nil, head: Data()), nil, nil)
        }
        let total = ProcessInfo.processInfo.systemUptime - began
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode
        var size = MiniHTTP.totalSize(contentRange: http?.value(forHTTPHeaderField: "Content-Range"))
        if size == nil, status == 200, resp.expectedContentLength > 0 { size = resp.expectedContentLength }
        let head = Head(status: status, contentType: http?.value(forHTTPHeaderField: "Content-Type"), size: size,
                        head: data.prefix(headBytes), finalURL: resp.url)
        let kbps = total > 0 && data.count > 0 ? Double(data.count) * 8 / 1000 / total : nil
        return (head, Int(total * 1000), kbps)
        #else
        guard let (stream, resp) = try? await session.bytes(for: req) else {
            return (Head(status: nil, contentType: nil, size: nil, head: Data()), nil, nil)
        }
        let answered = ProcessInfo.processInfo.systemUptime
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode
        var size = MiniHTTP.totalSize(contentRange: http?.value(forHTTPHeaderField: "Content-Range"))
        if size == nil, status == 200, resp.expectedContentLength > 0 { size = resp.expectedContentLength }
        var head = Data()
        var count = 0
        let deadline = began + timeout
        do {
            for try await b in stream {
                if head.count < headBytes { head.append(b) }
                count += 1
                if count >= bytes || ProcessInfo.processInfo.systemUptime > deadline { break }
            }
        } catch {}
        stream.task.cancel()
        let spent = ProcessInfo.processInfo.systemUptime - answered
        let kbps = spent > 0.01 && count > headBytes ? Double(count) * 8 / 1000 / spent : nil
        let h = Head(status: status, contentType: http?.value(forHTTPHeaderField: "Content-Type"), size: size, head: head,
                     finalURL: resp.url)
        return (h, Int((answered - began) * 1000), kbps)
        #endif
    }
}
