import Foundation

// QBB2-10 item 28: the film is read through a small server inside the app (on the phone only, 127.0.0.1). It asks
// the film's host for the file in pieces over several connections at once, keeps up to 5 minutes ahead of the
// picture on disk (less on the data saver and on Low Data Mode), keeps the last minute behind it for instant small
// rewinds, and gives the player whatever it asks for from there. A seek inside what is stored starts at once; a
// network drop shorter than what is stored is never seen. A host that does not answer piece requests is played
// directly as before. This file is the pure part (which pieces to fetch, which to drop, the HTTP words).

/// Which pieces of the file are stored, and what to fetch next.
public struct ChunkPlan: Sendable {
    public let fileSize: Int64
    public let chunkSize: Int64
    public var count: Int { Int((fileSize + chunkSize - 1) / chunkSize) }

    public init(fileSize: Int64, chunkSize: Int64 = 2 * 1_048_576) {
        self.fileSize = max(0, fileSize)
        self.chunkSize = max(64 * 1024, chunkSize)
    }

    public func chunk(at byte: Int64) -> Int { Int(max(0, min(byte, max(0, fileSize - 1))) / chunkSize) }

    public func range(of chunk: Int) -> ClosedRange<Int64> {
        let start = Int64(chunk) * chunkSize
        return start...min(fileSize - 1, start + chunkSize - 1)
    }

    /// Bytes of film for `seconds`, given the film's data rate (bytes per second); without a rate, 1 MB/s (a
    /// 1080p web file) is assumed.
    public static func bytes(seconds: Double, rate: Double?) -> Int64 {
        Int64(max(0, seconds) * (rate.map { max(50_000, $0) } ?? 1_048_576))
    }

    /// The pieces to fetch next, nearest the play position first: everything from the piece being played up to
    /// `ahead` bytes after it that is not stored nor being fetched, at most `limit` of them.
    public func next(play: Int64, ahead: Int64, have: Set<Int>, fetching: Set<Int>, limit: Int) -> [Int] {
        guard fileSize > 0, limit > 0 else { return [] }
        let first = chunk(at: play)
        let last = chunk(at: min(fileSize - 1, play + max(ahead, chunkSize)))
        var out: [Int] = []
        var c = first
        while c <= last && out.count < limit {
            if !have.contains(c) && !fetching.contains(c) { out.append(c) }
            c += 1
        }
        return out
    }

    /// Stored pieces to drop: those more than `behind` bytes before the play position, and those more than
    /// `ahead` + one piece after it (left over from before a seek).
    public func evict(play: Int64, behind: Int64, ahead: Int64, have: Set<Int>) -> [Int] {
        let lo = chunk(at: max(0, play - behind))
        let hi = chunk(at: min(fileSize - 1, play + ahead)) + 1
        return have.filter { $0 < lo || $0 > hi }.sorted()
    }

    /// Bytes stored without a gap from `play` on (the part the player can read now).
    public func contiguous(from play: Int64, have: Set<Int>, partial: [Int: Int64] = [:]) -> Int64 {
        guard fileSize > 0 else { return 0 }
        var c = chunk(at: play)
        var end = play
        while c < count {
            let r = range(of: c)
            if have.contains(c) {
                end = r.upperBound + 1
            } else if let p = partial[c] {
                end = max(end, r.lowerBound + p)
                break
            } else {
                break
            }
            c += 1
        }
        return max(0, end - play)
    }
}

/// How far ahead to read, by his data setting and the phone's Low Data Mode.
public enum ReadAhead {
    public static func seconds(profile: DataProfile, lowData: Bool) -> Double {
        if lowData { return 60 }
        switch profile {
        case .best, .balanced: return 300
        case .saver: return 90
        }
    }

    /// What was kept behind the picture before QBB2-16 (now `keepBehind`: up to 30 minutes on a disk budget).
    public static let behindSeconds: Double = 60

    /// Connections to the host at once (1 when it refused more).
    public static func connections(allowed: Bool, starting: Bool) -> Int {
        guard allowed else { return 1 }
        return starting ? 4 : 3
    }
}

/// QBB2-13: a piece the host refused (403, 404, 429, 5xx... after the size is known). Before, it was asked again at
/// once with no wait and no limit (a tight loop toward a host that keeps refusing, e.g. a link tied to the old IP
/// after a Wi-Fi/cellular switch), and one refusal kept the film on a single connection for good.
public enum RejectBackoff {
    /// Tries again after a refusal: 3 at most.
    public static let maxRetries = 3

    /// The wait before asking again after the `rejects`-th refusal of the same piece (0.5 s, 1 s, 2 s); nil when the
    /// piece has been refused more than `maxRetries` times (the stream then fails, and the player's own recovery runs).
    public static func delay(afterRejects rejects: Int) -> Double? {
        guard rejects >= 1, rejects <= maxRetries else { return nil }
        return 0.5 * Double(1 << (rejects - 1))
    }

    /// Several connections are allowed again once no piece was refused for this long (seconds).
    public static let calmSeconds: Double = 30

    public static func parallelAgain(lastReject: Double, now: Double) -> Bool {
        now - lastReject >= calmSeconds
    }
}

/// The few HTTP words the inside server needs.
public enum MiniHTTP {
    /// "bytes=100-" → 100...size-1, "bytes=100-199" → 100...199, "bytes=-500" → last 500. Nil when absent (the whole
    /// file) or not satisfiable.
    public static func range(_ header: String?, size: Int64) -> ClosedRange<Int64>? {
        guard let h = header?.trimmingCharacters(in: .whitespaces).lowercased(), h.hasPrefix("bytes="), size > 0 else { return nil }
        let spec = h.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let n = Int64(parts[1]), n > 0 else { return nil }
            return max(0, size - n)...(size - 1)
        }
        guard let a = Int64(parts[0]), a < size else { return nil }
        let b = parts[1].isEmpty ? size - 1 : min(size - 1, Int64(parts[1]) ?? (size - 1))
        guard b >= a else { return nil }
        return a...b
    }

    /// Request line + headers of a request ("GET /s/1 HTTP/1.1"), nil until the blank line arrived.
    public static func parseRequest(_ data: Data) -> (method: String, path: String, headers: [String: String])? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let text = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        return (first[0], first[1], headers)
    }

    public static func head(status: Int, size: Int64, range: ClosedRange<Int64>?, type: String) -> Data {
        var s: String
        if let r = range {
            s = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(r.lowerBound)-\(r.upperBound)/\(size)\r\nContent-Length: \(r.upperBound - r.lowerBound + 1)\r\n"
        } else if status == 416 {
            s = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\n"
        } else if status == 200 {
            s = "HTTP/1.1 200 OK\r\nContent-Length: \(size)\r\n"
        } else {
            s = "HTTP/1.1 \(status) Error\r\nContent-Length: 0\r\n"
        }
        s += "Accept-Ranges: bytes\r\nContent-Type: \(type)\r\nConnection: keep-alive\r\n\r\n"
        return Data(s.utf8)
    }

    /// Total size from "Content-Range: bytes 0-1/12345".
    public static func totalSize(contentRange: String?) -> Int64? {
        guard let c = contentRange, let slash = c.lastIndex(of: "/") else { return nil }
        return Int64(c[c.index(after: slash)...].trimmingCharacters(in: .whitespaces))
    }
}

/// QBB2-16: the player's connections reading the film through the inside server, and which one says where the
/// film is. Before, the play position followed whichever connection had just read, so the old connection still
/// draining after a seek, or VLC reading the file's index near its end, flipped it back and forth; each flip dropped
/// stored pieces and stopped the fetch the new position needed (rewind was slowest exactly over what was played).
/// Now the newest request wins: a seek opens a new connection, so the position follows the seek and nothing else.
/// Reads in the file's last part (the index: the last 2 %, at most 64 MB) never move it, unless nothing else reads.
public struct ReaderSet: Sendable {
    public struct Reader: Sendable, Equatable {
        public var offset: Int64
        /// Higher = asked for later.
        public var order: Int
    }

    private var readers: [ObjectIdentifier: Reader] = [:]
    private var counter = 0

    public init() {}

    public var count: Int { readers.count }

    /// A request on this connection starts at `offset` (a new range: it becomes the newest).
    public mutating func start(_ id: ObjectIdentifier, at offset: Int64) {
        counter += 1
        readers[id] = Reader(offset: offset, order: counter)
    }

    /// The connection read on to `offset` (keeps its place in the order; unknown ones start).
    public mutating func move(_ id: ObjectIdentifier, to offset: Int64) {
        if readers[id] != nil { readers[id]?.offset = offset } else { start(id, at: offset) }
    }

    /// The connection finished or is gone.
    public mutating func end(_ id: ObjectIdentifier) { readers[id] = nil }

    /// The index part at the end of the file (last 2 %, at least 4 MB, at most 64 MB).
    public static func isTail(_ offset: Int64, size: Int64) -> Bool {
        guard size > 0 else { return false }
        let tail = min(64 * 1_048_576, max(4 * 1_048_576, size / 50))
        return offset >= size - tail
    }

    /// Where the film is being played: the newest reader outside the index part, else the newest reader at all;
    /// nil when nobody reads.
    public func play(size: Int64) -> Int64? {
        let main = readers.values.filter { !Self.isTail($0.offset, size: size) }
        let pool = main.isEmpty ? Array(readers.values) : main
        return pool.max { $0.order < $1.order }?.offset
    }

    /// QBB2-19: where every connection reads now (the index reads at the end too), for `ChunkPlan.needed`.
    public var offsets: [Int64] { readers.values.map(\.offset) }
}

extension ChunkPlan {
    /// QBB2-19: the pieces a reader is reading or waiting on right now: the piece at each offset and the one after
    /// it. These are never stopped nor dropped, wherever the play position is.
    public func needed(offsets: [Int64]) -> Set<Int> {
        guard fileSize > 0 else { return [] }
        var out = Set<Int>()
        for o in offsets where o >= 0 && o < fileSize {
            let c = chunk(at: o)
            out.insert(c)
            if c + 1 < count { out.insert(c + 1) }
        }
        return out
    }

    /// QBB2-19: the fetches to stop: pieces far from the play position (more than one piece behind it, or past
    /// `ahead` + one piece after it: left from before a seek) that no reader needs now (`needed`).
    ///
    /// Build 36-38 stopped every fetch outside the window around the play position. But since QBB2-16 the play
    /// position ignores reads in the file's index part (its last 2 %) while another connection is open, and VLC
    /// opens an MKV by reading its start and then its index (Cues) at the end on a second connection, keeping the
    /// first one open. The piece at the end that VLC waited for was asked for and stopped again at once, every
    /// time: VLC never got its index, never showed a picture, while the cache kept fetching the start at full speed
    /// (the status line showed MB/s and the seconds went up until the try timed out, on every HdHub link).
    public func stale(fetching: [Int], play: Int64, ahead: Int64, needed: Set<Int>) -> [Int] {
        guard fileSize > 0 else { return [] }
        let lo = chunk(at: max(0, play - chunkSize))
        let hi = chunk(at: min(fileSize - 1, play + ahead)) + 1
        return fetching.filter { ($0 < lo || $0 > hi) && !needed.contains($0) }.sorted()
    }
}

extension ChunkPlan {
    /// QBB2-16: stored pieces to drop with a disk budget. Played pieces are kept (a rewind or a replay is served
    /// from the phone instead of being downloaded again): nothing within `keepBehind` bytes before the play
    /// position or `ahead` bytes after it is dropped, and pieces outside that (far back, or left ahead of an older
    /// position after a seek back) go only while everything stored is over `budget` bytes, the farthest first.
    public func evict(play: Int64, keepBehind: Int64, ahead: Int64, budget: Int64, have: Set<Int>) -> [Int] {
        let lo = chunk(at: max(0, play - keepBehind))
        let hi = chunk(at: min(fileSize - 1, play + ahead)) + 1
        var total = Int64(have.count) * chunkSize
        guard total > budget else { return [] }
        let here = chunk(at: play)
        let outside = have.filter { $0 < lo || $0 > hi }.sorted { abs($0 - here) > abs($1 - here) }
        var drop: [Int] = []
        for c in outside where total > budget {
            drop.append(c)
            total -= chunkSize
        }
        return drop.sorted()
    }
}

extension ReadAhead {
    /// QBB2-16: what is kept behind the picture: 30 minutes of film, at most 1.5 GB (300 MB on the data saver and
    /// on Low Data Mode), and never more than a third of the phone's free space.
    public static func keepBehind(rate: Double?, profile: DataProfile, lowData: Bool, freeBytes: Int64?) -> Int64 {
        let cap: Int64 = (lowData || profile == .saver) ? 300 * 1_048_576 : 1536 * 1_048_576
        var bytes = min(cap, ChunkPlan.bytes(seconds: 30 * 60, rate: rate))
        if let free = freeBytes, free > 0 { bytes = min(bytes, free / 3) }
        return max(0, bytes)
    }
}
