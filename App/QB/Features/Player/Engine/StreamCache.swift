import Foundation
import Network
import QBKit

/// Item 28: the film read through a small server inside the app (127.0.0.1, this phone only). It fetches the file
/// in 2 MB pieces over several connections at once, keeps up to 5 minutes ahead on disk (90 s on the data saver,
/// 60 s on Low Data Mode) and what was played (QBB2-16: up to 30 min / 1.5 GB), and serves the player from there: a seek inside what is stored
/// starts at once, a network drop shorter than what is stored is never seen, and on a slow host several connections
/// bring more than one. A host that does not answer piece requests (no 206) is played directly as before.
final class StreamCache: @unchecked Sendable {
    static let shared = StreamCache()

    private let q = DispatchQueue(label: "qb.cache")
    private var listener: NWListener?
    private var port: UInt16 = 0
    /// QBB2-16: the films being served, under a small lock (open() used to wait for the cache's queue with q.sync on
    /// the main thread; that queue also deletes old pieces and writes every packet, so the screen could hang on it).
    private var streamsStore: [String: CachedStream] = [:]
    private let streamsLock = NSLock()
    private var ready = false

    private init() {}

    private func stream(_ token: String) -> CachedStream? {
        streamsLock.lock(); defer { streamsLock.unlock() }
        return streamsStore[token]
    }

    private var allStreams: [CachedStream] {
        streamsLock.lock(); defer { streamsLock.unlock() }
        return Array(streamsStore.values)
    }

    private func setStream(_ token: String, _ s: CachedStream?) {
        streamsLock.lock(); defer { streamsLock.unlock() }
        streamsStore[token] = s
    }

    /// Starts the inside server (a second call returns at once while it still listens). QBB2-16: after the app was
    /// suspended the listener can be gone or stuck waiting while it still looked ready, and the player was handed a
    /// dead local link; it is checked each time and made again when it is not listening.
    func start() async -> Bool {
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            q.async {
                if self.ready, let l = self.listener, case .ready = l.state { c.resume(returning: true); return }
                if let old = self.listener {
                    self.listener = nil
                    old.cancel()
                    NSLog("[QB cache] listener was not listening: made again")
                }
                self.ready = false
                do {
                    let params = NWParameters.tcp
                    params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
                    params.allowLocalEndpointReuse = true
                    let l = try NWListener(using: params)
                    var resumed = false
                    l.stateUpdateHandler = { [weak l] st in
                        // An older listener being cancelled never touches the new one's state.
                        guard let l, self.listener === l else {
                            if !resumed { resumed = true; c.resume(returning: false) }
                            return
                        }
                        switch st {
                        case .ready:
                            self.port = l.port?.rawValue ?? 0
                            self.ready = self.port != 0
                            if !resumed { resumed = true; c.resume(returning: self.ready) }
                        case .waiting:
                            // Not able to listen now: the film is read straight from the host (never a stuck screen).
                            self.ready = false
                            if !resumed { resumed = true; c.resume(returning: false) }
                        case .failed, .cancelled:
                            self.ready = false
                            if !resumed { resumed = true; c.resume(returning: false) }
                        default: break
                        }
                    }
                    l.newConnectionHandler = { conn in self.accept(conn) }
                    self.listener = l
                    l.start(queue: self.q)
                } catch {
                    c.resume(returning: false)
                }
            }
        }
    }

    /// QBB2-20: true when the inside server listens (made again if iOS took it away) on the port of this local link.
    /// After a long time in the background the server can come back on another port: the old link then leads
    /// nowhere and the film must be opened again with a new one.
    func serves(_ local: URL) async -> Bool {
        guard await start() else { return false }
        let want = local.port ?? -1
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            q.async { c.resume(returning: self.ready && Int(self.port) == want) }
        }
    }

    /// A local link for this film (nil when the inside server is not running). `size` from the quick check.
    /// The size is learned from the host's first answer (no check before the start, so the film starts as fast as
    /// a direct open).
    func open(origin: URL, headers: [String: String], contentType: String?, aheadSeconds: Double,
              profile: DataProfile = .best, lowData: Bool = false) -> (url: URL, stream: CachedStream)? {
        guard ready, port != 0 else { return nil }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let ext = origin.pathExtension.isEmpty ? "mkv" : origin.pathExtension
        guard let local = URL(string: "http://127.0.0.1:\(port)/s/\(token).\(ext)") else { return nil }
        let s = CachedStream(token: token, origin: origin, headers: headers,
                             type: contentType ?? "video/x-matroska", queue: q, aheadSeconds: aheadSeconds,
                             profile: profile, lowData: lowData)
        // Listed at once (VLC's first request may come before the first piece is asked for: it then waits for the
        // size as before); the first piece is asked for on the cache's queue.
        setStream(token, s)
        q.async { s.begin() }
        return (local, s)
    }

    func close(_ s: CachedStream) {
        setStream(s.token, nil)
        q.async { s.closeNow() }
    }

    // MARK: serving

    private func accept(_ conn: NWConnection) {
        // QBB2-16: a connection that closes or fails stops counting as a reader of every film (so an old one can
        // never hold the play position).
        let id = ObjectIdentifier(conn)
        conn.stateUpdateHandler = { [weak self] st in
            switch st {
            case .cancelled, .failed:
                self?.allStreams.forEach { $0.done(connection: id) }
            default: break
            }
        }
        conn.start(queue: q)
        receiveRequest(conn, buffer: Data())
    }

    private func receiveRequest(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if error != nil || (done && data == nil) { conn.cancel(); return }
            guard let req = MiniHTTP.parseRequest(buf) else {
                if buf.count > 64 * 1024 { conn.cancel() } else { self.receiveRequest(conn, buffer: buf) }
                return
            }
            let token = req.path.split(separator: "/").last.map { String($0.split(separator: ".").first ?? "") } ?? ""
            guard let s = self.stream(token), !s.failed else {
                conn.send(content: MiniHTTP.head(status: 404, size: 0, range: nil, type: "text/plain"), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            s.whenSized { [weak self] in self?.answer(conn, s, req.method, req.headers) }
        }
    }

    private func answer(_ conn: NWConnection, _ s: CachedStream, _ method: String, _ headers: [String: String]) {
            guard !s.failed, s.size > 0 else {
                conn.send(content: MiniHTTP.head(status: 404, size: 0, range: nil, type: "text/plain"), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let req = (method: method, headers: headers)
            let range = MiniHTTP.range(req.headers["range"], size: s.size)
            if req.headers["range"] != nil && range == nil {
                conn.send(content: MiniHTTP.head(status: 416, size: s.size, range: nil, type: s.type), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let r = range ?? 0...(s.size - 1)
            let head = MiniHTTP.head(status: range == nil ? 200 : 206, size: s.size, range: range, type: s.type)
            if req.method == "HEAD" {
                conn.send(content: head, completion: .contentProcessed { [weak self] _ in self?.receiveRequest(conn, buffer: Data()) })
                return
            }
            // QBB2-16: a new range on this connection is the newest request (a seek): the position follows it.
            s.startReading(at: r.lowerBound, connection: ObjectIdentifier(conn))
            conn.send(content: head, completion: .contentProcessed { error in
                guard error == nil else { s.done(connection: ObjectIdentifier(conn)); conn.cancel(); return }
                self.pump(conn, s, from: r.lowerBound, to: r.upperBound)
            })
    }

    /// Sends the range piece by piece as it becomes available (the next send starts when the last one is taken).
    private func pump(_ conn: NWConnection, _ s: CachedStream, from: Int64, to: Int64) {
        if from > to {
            s.done(connection: ObjectIdentifier(conn))
            receiveRequest(conn, buffer: Data())
            return
        }
        if s.closed || conn.state != .ready && !isPreparing(conn) {
            s.done(connection: ObjectIdentifier(conn))
            conn.cancel()
            return
        }
        s.reading(at: from, connection: ObjectIdentifier(conn))
        if let data = s.read(at: from, max: Int(min(Int64(256 * 1024), to - from + 1))), !data.isEmpty {
            conn.send(content: data, completion: .contentProcessed { [weak self] error in
                guard error == nil else { s.done(connection: ObjectIdentifier(conn)); conn.cancel(); return }
                self?.pump(conn, s, from: from + Int64(data.count), to: to)
            })
        } else if s.failed {
            s.done(connection: ObjectIdentifier(conn))
            conn.cancel()
        } else {
            // QBB2-12: the wait ends by itself when this connection is gone (no reads left behind for ever).
            s.wait(for: from, alive: { [weak conn] in
                guard let conn else { return false }
                switch conn.state {
                case .cancelled, .failed: return false
                default: return true
                }
            }) { [weak self] in self?.pump(conn, s, from: from, to: to) }
        }
    }

    private func isPreparing(_ c: NWConnection) -> Bool {
        if case .preparing = c.state { return true }
        if case .setup = c.state { return true }
        return false
    }
}

/// One film being read through the cache. Everything runs on the cache's queue.
final class CachedStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let token: String
    let origin: URL
    let headers: [String: String]
    /// 0 until the host's first answer says it.
    private(set) var size: Int64 = 0
    let type: String
    private let q: DispatchQueue
    /// Until the size is known, a large stand-in (only piece 0 is fetched then).
    private var plan = ChunkPlan(fileSize: 1 << 40)
    private var sizeWaiters: [() -> Void] = []
    private let dir: URL
    /// Audit 8: optional instead of an implicitly unwrapped optional (it is made right after `super.init`).
    private var session: URLSession?
    private(set) var closed = false
    /// The host refused piece requests: the player goes straight to the host instead.
    private(set) var failed = false
    private var have = Set<Int>()
    private var partial: [Int: Int64] = [:]
    private var tasks: [Int: URLSessionDataTask] = [:]
    private var taskChunk: [Int: Int] = [:]
    private var handles: [Int: FileHandle] = [:]
    private var retries: [Int: Int] = [:]
    /// QBB2-12: each waiting read in its own box (the old list of pairs re-wrapped every waiting closure on every
    /// piece of data; after a long wait freeing it overflowed this queue's stack and closed the app).
    private let waiters = WaitList()
    /// QBB2-16: who reads where; the play position is the newest request's (ReaderSet).
    private var readers = ReaderSet()
    private var play: Int64 = 0
    private var allowParallel = true
    /// QBB2-13: tries whose answer was refused (not 206) once the size is known; refusals per piece; pieces waiting
    /// out their back-off (not asked again meanwhile); when the last refusal came (system uptime).
    private var rejected = Set<Int>()
    private var rejects: [Int: Int] = [:]
    private var cooling = Set<Int>()
    private var lastReject: Double = 0
    /// Bytes per second of film (from the size and the length when the player knows it).
    var filmRate: Double? { didSet { q.async { self.schedule() } } }
    var aheadSeconds: Double { didSet { q.async { self.schedule() } } }
    /// QBB2-16: what decides how much played film is kept (his data setting, Low Data Mode, the phone's free space).
    private let profile: DataProfile
    private let lowData: Bool
    private var freeBytes: Int64?
    /// Bytes fetched from the host so far (the network pill's speed).
    private(set) var fetched: Int64 = 0

    init(token: String, origin: URL, headers: [String: String], type: String, queue: DispatchQueue, aheadSeconds: Double,
         profile: DataProfile, lowData: Bool) {
        self.token = token
        self.origin = origin
        self.headers = headers
        self.type = type
        self.q = queue
        self.aheadSeconds = aheadSeconds
        self.profile = profile
        self.lowData = lowData
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("qb-cache-\(token)", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        let opq = OperationQueue()
        opq.underlyingQueue = queue
        opq.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: opq)
    }

    // MARK: reading (cache queue)

    /// Asks for the first piece at once (it also tells the size).
    func begin() { fetch(0) }

    func whenSized(_ f: @escaping () -> Void) {
        if size > 0 || failed || closed { f() } else { sizeWaiters.append(f) }
    }

    private func sized(_ total: Int64) {
        guard size == 0, total > 0 else { return }
        size = total
        plan = ChunkPlan(fileSize: total)
        let list = sizeWaiters
        sizeWaiters = []
        list.forEach { $0() }
        schedule()
    }

    /// A new range was asked for on this connection.
    func startReading(at offset: Int64, connection: ObjectIdentifier) {
        readers.start(connection, at: offset)
        follow()
    }

    func reading(at offset: Int64, connection: ObjectIdentifier) {
        readers.move(connection, to: offset)
        follow()
    }

    func done(connection: ObjectIdentifier) { readers.end(connection) }

    /// QBB2-16: the play position is the newest reader's (not whichever connection read last): an old connection
    /// still draining after a seek, or an index read near the end, no longer pulls it back and forth (each pull
    /// dropped stored pieces and stopped the fetch the new position needed).
    private func follow() {
        guard let newest = readers.play(size: size) else { return }
        if newest != play, abs(newest - play) > plan.chunkSize || newest > play {
            play = newest
            schedule()
        }
    }

    func read(at offset: Int64, max: Int) -> Data? {
        let c = plan.chunk(at: offset)
        let r = plan.range(of: c)
        let available: Int64
        if have.contains(c) { available = r.upperBound + 1 - offset }
        else if let p = partial[c], r.lowerBound + p > offset { available = r.lowerBound + p - offset }
        else { return nil }
        let n = Int(min(Int64(max), available))
        guard n > 0, let h = try? FileHandle(forReadingFrom: file(c)) else { return nil }
        defer { try? h.close() }
        try? h.seek(toOffset: UInt64(offset - r.lowerBound))
        return try? h.read(upToCount: n)
    }

    func wait(for offset: Int64, alive: @escaping () -> Bool = { true }, then: @escaping () -> Void) {
        if closed || failed { then(); return }
        waiters.add(offset: offset, alive: alive, run: then)
        let c = plan.chunk(at: offset)
        if tasks.values.first(where: { taskChunk[$0.taskIdentifier] == c }) == nil, !have.contains(c), !cooling.contains(c) {
            // Needed now (a seek): fetched first, even past the connection limit.
            fetch(c)
        }
        schedule()
    }

    private func wake() {
        if failed || closed { waiters.runAll(); return }
        waiters.wake { offset in
            let c = self.plan.chunk(at: offset)
            let r = self.plan.range(of: c)
            return self.have.contains(c) || (self.partial[c].map { r.lowerBound + $0 > offset } ?? false)
        }
    }

    /// Bytes stored without a gap after the player's position, in seconds of film.
    /// QBB2-14: read by the player's 4-a-second tick on the main thread without waiting for the cache's queue (that
    /// queue also writes every packet to disk and runs every network report, so `q.sync` here could hold the main
    /// thread through a disk or network burst). The tick gets the last value worked out on the queue and asks for a
    /// fresh one, so it is at most one tick old.
    var aheadStored: Double? {
        stats.lock()
        let value = aheadShared
        let ask = !aheadAsked
        if ask { aheadAsked = true }
        stats.unlock()
        if ask { q.async { [weak self] in self?.refreshAhead() } }
        return value
    }

    /// Cache queue only.
    private func refreshAhead() {
        var value: Double?
        if let rate = filmRate, rate > 0 { value = Double(plan.contiguous(from: play, have: have, partial: partial)) / rate }
        stats.lock()
        aheadShared = value
        aheadAsked = false
        stats.unlock()
    }

    /// QBB2-14: kept beside `fetched` under a small lock (was `q.sync` from the main thread).
    var fetchedBytes: Int64 {
        stats.lock()
        defer { stats.unlock() }
        return fetchedShared
    }

    private let stats = NSLock()
    private var fetchedShared: Int64 = 0
    private var aheadShared: Double?
    private var aheadAsked = false

    // MARK: fetching

    private func file(_ c: Int) -> URL { dir.appendingPathComponent("\(c).part") }

    private func schedule() {
        guard !closed, !failed, size > 0 else { return }
        let ahead = ChunkPlan.bytes(seconds: aheadSeconds, rate: filmRate)
        // QBB2-16: played pieces stay (up to 30 minutes, 1.5 GB, a third of the free space): a rewind or a replay
        // is read from the phone. Pieces go only when over that budget, the farthest from the picture first.
        if freeBytes == nil {
            let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            freeBytes = values?.volumeAvailableCapacityForImportantUsage ?? -1
        }
        let keep = ReadAhead.keepBehind(rate: filmRate, profile: profile, lowData: lowData,
                                        freeBytes: (freeBytes ?? -1) > 0 ? freeBytes : nil)
        // QBB2-19: the pieces a connection reads or waits on now (VLC's index read at the end of an MKV while its
        // first connection stays open) are never dropped nor stopped: before, the piece VLC waited for at the end
        // was asked for and stopped again at once, so no HdHub film ever showed a picture (ChunkPlan.stale).
        let needed = plan.needed(offsets: readers.offsets + waiters.offsets)
        for c in plan.evict(play: play, keepBehind: keep, ahead: ahead, budget: keep + ahead + plan.chunkSize, have: have)
            where !needed.contains(c) {
            have.remove(c)
            try? FileManager.default.removeItem(at: file(c))
        }
        // Pieces being fetched far from the position (left from before a seek) and needed by nobody are stopped.
        let stale = Set(plan.stale(fetching: Array(taskChunk.values), play: play, ahead: ahead, needed: needed))
        for (id, t) in tasks {
            guard let c = taskChunk[id], stale.contains(c) else { continue }
            t.cancel()
            tasks[id] = nil
            taskChunk[id] = nil
            closeHandle(c)
            partial[c] = nil
        }
        let busy = Set(taskChunk.values).union(cooling)
        let limit = ReadAhead.connections(allowed: allowParallel, starting: have.isEmpty) - tasks.count
        for c in plan.next(play: play, ahead: ahead, have: have, fetching: busy, limit: max(0, limit)) { fetch(c) }
    }

    private func fetch(_ c: Int) {
        guard !closed, !failed else { return }
        let r = plan.range(of: c)
        var req = URLRequest(url: origin)
        req.setValue("bytes=\(r.lowerBound)-\(r.upperBound)", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let session else { return }
        let t = session.dataTask(with: req)
        tasks[t.taskIdentifier] = t
        taskChunk[t.taskIdentifier] = c
        partial[c] = 0
        try? FileManager.default.removeItem(at: file(c))
        FileManager.default.createFile(atPath: file(c).path, contents: nil)
        handles[c] = try? FileHandle(forWritingTo: file(c))
        t.resume()
    }

    private func closeHandle(_ c: Int) {
        try? handles[c]?.close()
        handles[c] = nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 206 {
            if size == 0 {
                let total = MiniHTTP.totalSize(contentRange: http?.value(forHTTPHeaderField: "Content-Range")) ?? 0
                if total > 0 { sized(total) } else { failed = true; flushWaiters(); completionHandler(.cancel); return }
            }
            let ctype = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if ctype.hasPrefix("text/html") || ctype.hasPrefix("application/json") {
                // A web page, not a film.
                failed = true
                flushWaiters()
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
            return
        }
        completionHandler(.cancel)
        if status == 200 || status == 416 || (size == 0 && status >= 400) {
            // The host ignores piece requests (or refuses the link): the player reads it directly instead.
            failed = true
            flushWaiters()
        } else if size > 0 {
            // QBB2-13: refused piece: asked again by didComplete after a short wait, a few times only.
            rejected.insert(dataTask.taskIdentifier)
            lastReject = ProcessInfo.processInfo.systemUptime
            if status == 429 || status == 403 || status == 503 {
                // Maybe too many connections for this host: one at a time until it has been calm for a while.
                allowParallel = false
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let c = taskChunk[dataTask.taskIdentifier] else { return }
        handles[c]?.write(data)
        partial[c, default: 0] += Int64(data.count)
        fetched += Int64(data.count)
        stats.lock()
        fetchedShared = fetched
        stats.unlock()
        wake()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let wasRejected = rejected.remove(task.taskIdentifier) != nil
        guard let c = taskChunk[task.taskIdentifier] else { return }
        tasks[task.taskIdentifier] = nil
        taskChunk[task.taskIdentifier] = nil
        closeHandle(c)
        let want = plan.range(of: c).count
        if error == nil, (partial[c] ?? 0) >= Int64(want) {
            partial[c] = nil
            have.insert(c)
            retries[c] = nil
            rejects[c] = nil
            if !allowParallel, RejectBackoff.parallelAgain(lastReject: lastReject, now: ProcessInfo.processInfo.systemUptime) {
                allowParallel = true
            }
            wake()
            schedule()
            return
        }
        partial[c] = nil
        guard !closed, !failed else { wake(); return }
        if wasRejected {
            // QBB2-13: refused: wait 0.5 s, 1 s, 2 s before asking again; refused once more after that, the stream
            // fails so the player's own recovery takes over (no endless loop toward a host that says no).
            let n = (rejects[c] ?? 0) + 1
            rejects[c] = n
            guard let wait = RejectBackoff.delay(afterRejects: n) else {
                failed = true
                flushWaiters()
                return
            }
            cooling.insert(c)
            q.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, !self.closed else { return }
                self.cooling.remove(c)
                self.schedule()
                if !self.waiters.isEmpty { self.wake() }
            }
            return
        }
        if (error as? URLError)?.code == .cancelled { schedule(); return }
        // A network drop: try the piece again calmly (every 2 s, for as long as the film is open).
        retries[c, default: 0] += 1
        if size == 0 {
            // The very first answer never came: the player goes to the host directly.
            if retries[c, default: 0] >= 2 { failed = true; flushWaiters(); return }
            q.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.fetch(0) }
            return
        }
        q.asyncAfter(deadline: .now() + (retries[c, default: 0] > 2 ? 2 : 0.5)) { [weak self] in
            guard let self, !self.closed else { return }
            self.schedule()
            if !self.waiters.isEmpty { self.wake() }
        }
    }

    private func flushWaiters() {
        let s = sizeWaiters
        sizeWaiters = []
        s.forEach { $0() }
        wake()
    }

    func closeNow() {
        closed = true
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        taskChunk = [:]
        handles.keys.forEach { closeHandle($0) }
        session?.invalidateAndCancel()
        waiters.runAll()
        let s = sizeWaiters
        sizeWaiters = []
        s.forEach { $0() }
        // QBB2-16: the pieces (now up to 1.5 GB) are deleted on a background queue, not the cache's own queue.
        let d = dir
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: d) }
    }
}
