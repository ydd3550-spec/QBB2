import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: QBB2-14: debrid services (خدمات البث)

/// A debrid service he connects with his own API key (Settings > إضافاتي > خدمات البث). With one connected, the
/// add-ons' torrent results (infoHash) are played through it: the service fetches the torrent and hands back a plain
/// https link to the file.
public enum DebridService: String, CaseIterable, Codable, Sendable, Identifiable {
    case torbox, realdebrid, premiumize, alldebrid

    public var id: String { rawValue }

    /// The name as the service writes it.
    public var name: String {
        switch self {
        case .torbox: "TorBox"
        case .realdebrid: "Real-Debrid"
        case .premiumize: "Premiumize"
        case .alldebrid: "AllDebrid"
        }
    }

    /// Two letters for the row's mark.
    public var mark: String {
        switch self {
        case .torbox: "TB"
        case .realdebrid: "RD"
        case .premiumize: "PM"
        case .alldebrid: "AD"
        }
    }

    /// The page on the service's site where he finds (or makes) his API key.
    public var keyPage: URL {
        switch self {
        case .torbox: URL(string: "https://torbox.app/settings")!
        case .realdebrid: URL(string: "https://real-debrid.com/apitoken")!
        case .premiumize: URL(string: "https://www.premiumize.me/account")!
        case .alldebrid: URL(string: "https://alldebrid.com/apikeys/")!
        }
    }
}

/// What the service said about the key he pasted.
public enum DebridCheck: Equatable, Sendable {
    /// The key works; the account's name or email when the service gives one, and whether it is a paid account.
    case valid(account: String?, premium: Bool?)
    /// The service refused the key.
    case invalid
    /// No answer, or an answer that could not be read (network, the service down).
    case unreachable
}

/// What came of playing one torrent through the service.
public enum DebridOutcome: Equatable, Sendable {
    /// A plain https link to the video file.
    case ready(URL)
    /// The torrent is not on the service yet (not cached) or not ready within the time given: skip the link.
    case notReady
    /// The service refused or the torrent has no video file.
    case failed(String)
}

/// One file inside a torrent as a service lists it. `position` is its place in the torrent's own file order (what
/// an add-on's fileIdx counts).
public struct DebridFile: Equatable, Sendable {
    public let id: String
    public let name: String
    public let size: Int64
    public let position: Int
    /// AllDebrid: the file's own link (to unlock); nil for the others.
    public var link: String?

    public init(id: String, name: String, size: Int64, position: Int, link: String? = nil) {
        self.id = id; self.name = name; self.size = size; self.position = position; self.link = link
    }

    static let videoExtensions: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg"]

    public var isVideo: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return Self.videoExtensions.contains(ext)
    }

    /// The last part of the path ("Film.2019.1080p.mkv").
    public var baseName: String {
        name.split(separator: "/").last.map(String.init) ?? name
    }
}

public enum DebridFiles {
    /// The file to play: the one the add-on named (its file name, then its fileIdx), else for an episode the video
    /// that says SxxEyy, else the largest video. Never a file that is not a video. nil = no video in the torrent.
    public static func pick(_ files: [DebridFile], fileIndex: Int?, fileName: String?, season: Int?, episode: Int?) -> DebridFile? {
        let videos = files.filter(\.isVideo)
        guard !videos.isEmpty else { return nil }
        if let fileName, !fileName.isEmpty {
            let want = (fileName.split(separator: "/").last.map(String.init) ?? fileName).lowercased()
            if let f = videos.first(where: { $0.baseName.lowercased() == want }) { return f }
        }
        if let fileIndex, let f = videos.first(where: { $0.position == fileIndex }) { return f }
        if let season, let episode {
            let tags = [String(format: "s%02de%02d", season, episode), String(format: "%dx%02d", season, episode)]
            let hits = videos.filter { v in
                let n = v.baseName.lowercased().replacingOccurrences(of: " ", with: "")
                return tags.contains { n.contains($0) }
            }
            if let f = hits.max(by: { $0.size < $1.size }) { return f }
        }
        return videos.max(by: { $0.size < $1.size })
    }
}

/// Magnet links of the app's own, built from an add-on's infoHash.
public enum Magnet {
    /// "magnet:?xt=urn:btih:<hash>" (+ the trackers the add-on listed). nil for a hash that is not 40 hex or 32 base32.
    public static func make(infoHash: String, trackers: [String] = []) -> URL? {
        let h = infoHash.trimmingCharacters(in: .whitespaces).lowercased()
        let hex = h.count == 40 && h.allSatisfy { $0.isHexDigit }
        let b32 = h.count == 32 && h.allSatisfy { c in (c >= "a" && c <= "z") || (c >= "2" && c <= "7") }
        guard hex || b32 else { return nil }
        var c = URLComponents()
        c.scheme = "magnet"
        var items = [URLQueryItem(name: "xt", value: "urn:btih:\(h)")]
        for t in trackers.prefix(8) { items.append(URLQueryItem(name: "tr", value: t)) }
        c.queryItems = items
        // URLComponents with no host writes "magnet:?xt=..." as wanted.
        return c.url
    }

    /// The infoHash in a magnet link (lowercased), nil for other links.
    public static func infoHash(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "magnet",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        for i in items where i.name.lowercased() == "xt" {
            if let v = i.value?.lowercased(), v.hasPrefix("urn:btih:") { return String(v.dropFirst(9)) }
        }
        return nil
    }

    /// Trackers from a Stremio stream's "sources" ("tracker:udp://..."; "dht:..." entries are left out).
    public static func trackers(fromSources sources: [String]) -> [String] {
        sources.compactMap { s in s.hasPrefix("tracker:") ? String(s.dropFirst(8)) : nil }
    }
}

// MARK: requests and answers (no network here: built and read, so they are tested with fixtures)

public enum DebridAPI {
    static let rd = "https://api.real-debrid.com/rest/1.0"
    static let tb = "https://api.torbox.app/v1/api"
    static let pm = "https://www.premiumize.me/api"
    static let ad = "https://api.alldebrid.com"
    /// AllDebrid asks every app to name itself.
    static let agent = "QB"

    static func bearer(_ r: inout URLRequest, _ key: String) {
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
    }

    /// QBB2-14: an address that does not parse (an id from a service with a space or a stray character in it) used
    /// to crash the app on a force unwrap; it now becomes a request that simply fails, and the caller moves on.
    static func safeURL(_ url: String, query: [(String, String)] = []) -> URL {
        let fallback = URL(fileURLWithPath: "/qb-invalid-url")
        guard var c = URLComponents(string: url) ?? URL(string: url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
            .flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { return fallback }
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.url ?? fallback
    }

    static func get(_ url: String, key: String, query: [(String, String)] = [], timeout: TimeInterval = 10) -> URLRequest {
        var r = URLRequest(url: safeURL(url, query: query), timeoutInterval: timeout)
        r.httpMethod = "GET"
        bearer(&r, key)
        return r
    }

    /// x-www-form-urlencoded body (each value fully escaped: a magnet's & and = stay inside the value).
    static func form(_ url: String, key: String, method: String = "POST", query: [(String, String)] = [],
                     fields: [(String, String)], timeout: TimeInterval = 10) -> URLRequest {
        var r = URLRequest(url: safeURL(url, query: query), timeoutInterval: timeout)
        r.httpMethod = method
        bearer(&r, key)
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&").utf8)
        return r
    }

    static func multipart(_ url: String, key: String, fields: [(String, String)], timeout: TimeInterval = 10) -> URLRequest {
        let boundary = "QB-\(UUID().uuidString)"
        var r = URLRequest(url: safeURL(url), timeoutInterval: timeout)
        r.httpMethod = "POST"
        bearer(&r, key)
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = ""
        for (k, v) in fields {
            body += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n"
        }
        body += "--\(boundary)--\r\n"
        r.httpBody = Data(body.utf8)
        return r
    }

    static func escape(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// The account check behind "اتصال".
    public static func accountRequest(_ s: DebridService, key: String) -> URLRequest {
        switch s {
        case .realdebrid: get(rd + "/user", key: key)
        case .torbox: get(tb + "/user/me", key: key)
        case .premiumize: get(pm + "/account/info", key: key)
        case .alldebrid: get(ad + "/v4/user", key: key, query: [("agent", agent)])
        }
    }

    /// Reads the account check's answer.
    public static func parseAccount(_ s: DebridService, data: Data, status: Int) -> DebridCheck {
        if status == 401 || status == 403 { return .invalid }
        let j = json(data)
        switch s {
        case .realdebrid:
            guard status == 200, let o = j as? [String: Any] else { return status >= 400 && status < 500 ? .invalid : .unreachable }
            guard let user = o["username"] as? String else { return .unreachable }
            return .valid(account: user, premium: (o["type"] as? String).map { $0 == "premium" })
        case .torbox:
            guard let o = j as? [String: Any] else { return .unreachable }
            if o["success"] as? Bool == true, let d = o["data"] as? [String: Any] {
                return .valid(account: d["email"] as? String, premium: int(d["plan"]).map { $0 > 0 })
            }
            if let e = o["error"] as? String, ["BAD_TOKEN", "NO_AUTH", "AUTH_ERROR"].contains(e) { return .invalid }
            return status >= 400 && status < 500 ? .invalid : .unreachable
        case .premiumize:
            guard let o = j as? [String: Any] else { return .unreachable }
            if o["status"] as? String == "success" {
                let until = int(o["premium_until"])
                return .valid(account: string(o["customer_id"]), premium: until.map { $0 > 0 } ?? false)
            }
            return o["status"] as? String == "error" ? .invalid : .unreachable
        case .alldebrid:
            guard let o = j as? [String: Any] else { return .unreachable }
            if o["status"] as? String == "success", let u = (o["data"] as? [String: Any])?["user"] as? [String: Any] {
                return .valid(account: u["username"] as? String, premium: u["isPremium"] as? Bool)
            }
            return o["status"] as? String == "error" ? .invalid : .unreachable
        }
    }

    // MARK: small JSON readers (ids come as numbers or strings depending on the service)

    static func json(_ d: Data) -> Any? { try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) }

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    static func int64(_ v: Any?) -> Int64? {
        if let i = v as? Int64 { return i }
        if let i = v as? Int { return Int64(i) }
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) }
        return nil
    }

    static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let i = v as? Int { return String(i) }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func bool(_ v: Any?) -> Bool? {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.intValue != 0 }
        return nil
    }

    // Real-Debrid

    static func rdTorrentID(_ d: Data) -> String? { string((json(d) as? [String: Any])?["id"]) }

    struct RDInfo {
        let status: String
        let files: [DebridFile]
        let selected: [String]
        let links: [String]
    }

    static func rdInfo(_ d: Data) -> RDInfo? {
        guard let o = json(d) as? [String: Any], let status = o["status"] as? String else { return nil }
        let raw = (o["files"] as? [[String: Any]]) ?? []
        var files: [DebridFile] = []
        var selected: [String] = []
        for f in raw {
            guard let id = int(f["id"]) else { continue }
            // Real-Debrid numbers files from 1 in the torrent's order; fileIdx counts from 0.
            files.append(DebridFile(id: "\(id)", name: f["path"] as? String ?? "", size: int64(f["bytes"]) ?? 0, position: id - 1))
            if int(f["selected"]) == 1 { selected.append("\(id)") }
        }
        return RDInfo(status: status, files: files, selected: selected, links: (o["links"] as? [String]) ?? [])
    }

    static func rdDownload(_ d: Data) -> URL? {
        guard let s = (json(d) as? [String: Any])?["download"] as? String else { return nil }
        return httpsURL(s)
    }

    // TorBox

    /// (torrent id, the error code when it failed).
    static func tbCreate(_ d: Data) -> (id: String?, error: String?) {
        guard let o = json(d) as? [String: Any] else { return (nil, "unreadable") }
        let data = o["data"] as? [String: Any]
        let id = string(data?["torrent_id"]) ?? string(data?["id"])
        if o["success"] as? Bool == true { return (id, nil) }
        return (id, (o["error"] as? String) ?? "failed")
    }

    struct TBItem {
        let ready: Bool
        let files: [DebridFile]
        let state: String
    }

    static func tbItem(_ d: Data) -> TBItem? {
        guard let o = json(d) as? [String: Any] else { return nil }
        let item: [String: Any]?
        if let one = o["data"] as? [String: Any] { item = one } else { item = (o["data"] as? [[String: Any]])?.first }
        guard let item else { return nil }
        let raw = (item["files"] as? [[String: Any]]) ?? []
        let files = raw.enumerated().compactMap { i, f -> DebridFile? in
            guard let id = string(f["id"]) else { return nil }
            let name = (f["name"] as? String) ?? (f["short_name"] as? String) ?? ""
            return DebridFile(id: id, name: name, size: int64(f["size"]) ?? 0, position: int(f["id"]) ?? i)
        }
        let ready = bool(item["download_present"]) == true || bool(item["download_finished"]) == true
        return TBItem(ready: ready && !files.isEmpty, files: files, state: (item["download_state"] as? String) ?? "")
    }

    static func tbLink(_ d: Data) -> URL? {
        guard let o = json(d) as? [String: Any], o["success"] as? Bool == true, let s = o["data"] as? String else { return nil }
        return httpsURL(s)
    }

    // Premiumize

    /// The files of a cached torrent; nil when the service said no (not cached / error).
    static func pmDirect(_ d: Data) -> [DebridFile]? {
        guard let o = json(d) as? [String: Any], o["status"] as? String == "success" else { return nil }
        let raw = (o["content"] as? [[String: Any]]) ?? []
        return raw.enumerated().compactMap { i, f in
            guard let link = (f["link"] as? String) ?? (f["stream_link"] as? String) else { return nil }
            return DebridFile(id: "\(i)", name: f["path"] as? String ?? "", size: int64(f["size"]) ?? 0, position: i, link: link)
        }
    }

    // AllDebrid

    static func adData(_ d: Data) -> [String: Any]? {
        guard let o = json(d) as? [String: Any], o["status"] as? String == "success" else { return nil }
        return o["data"] as? [String: Any]
    }

    /// The first magnet object in data.magnets (a list, or one object for one id).
    static func adMagnet(_ d: Data) -> [String: Any]? {
        guard let data = adData(d) else { return nil }
        if let list = data["magnets"] as? [[String: Any]] { return list.first }
        return data["magnets"] as? [String: Any]
    }

    static func adUpload(_ d: Data) -> (id: String, ready: Bool)? {
        guard let m = adMagnet(d), m["error"] == nil, let id = string(m["id"]) else { return nil }
        return (id, bool(m["ready"]) ?? false)
    }

    /// statusCode: 0-3 still working, 4 ready, 5+ failed.
    static func adStatus(_ d: Data) -> Int? { adMagnet(d).flatMap { int($0["statusCode"]) } }

    /// The file tree ({n, s, l} files, {n, e: [...]} folders) as a flat list in its order.
    static func adFiles(_ d: Data) -> [DebridFile]? {
        guard let m = adMagnet(d), let tree = m["files"] as? [[String: Any]] else { return nil }
        var out: [DebridFile] = []
        func walk(_ nodes: [[String: Any]], _ path: String) {
            for n in nodes {
                let name = (n["n"] as? String) ?? ""
                if let kids = n["e"] as? [[String: Any]] {
                    walk(kids, path + name + "/")
                } else if let l = n["l"] as? String {
                    out.append(DebridFile(id: "\(out.count)", name: path + name, size: int64(n["s"]) ?? 0, position: out.count, link: l))
                }
            }
        }
        walk(tree, "")
        return out
    }

    static func adUnlocked(_ d: Data) -> URL? {
        guard let s = adData(d)?["link"] as? String else { return nil }
        return httpsURL(s)
    }

    static func httpsURL(_ s: String) -> URL? {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), let sc = u.scheme?.lowercased(),
              sc == "https" || sc == "http" else { return nil }
        return u
    }
}

// MARK: playing one torrent through the service

/// Hands a magnet to the service and waits (within the time given) for a plain link to the file. Only torrents the
/// service already has (cached) are ready in a few seconds; others are let go (and taken off his account) so the
/// player moves to the next link.
public final class DebridResolver: @unchecked Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)
    public typealias Sleep = @Sendable (TimeInterval) async -> Void

    private let fetch: Fetch
    private let sleep: Sleep
    private let now: @Sendable () -> Date

    public init(fetch: Fetch? = nil, sleep: Sleep? = nil, now: (@Sendable () -> Date)? = nil) {
        self.fetch = fetch ?? { req in
            let (d, r) = try await URLSession.shared.data(for: req)
            return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
        }
        self.sleep = sleep ?? { s in try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1_000_000_000)) }
        self.now = now ?? { Date() }
    }

    /// The account check behind "اتصال".
    public func check(_ s: DebridService, key: String) async -> DebridCheck {
        do {
            let (d, st) = try await fetch(DebridAPI.accountRequest(s, key: key))
            return DebridAPI.parseAccount(s, data: d, status: st)
        } catch {
            return .unreachable
        }
    }

    /// `stop` is asked between steps (he pressed "مصدر ثاني", or the player closed): answers notReady at once.
    public func resolve(_ s: DebridService, key: String, magnet: URL, fileIndex: Int?, fileName: String?,
                        season: Int?, episode: Int?, deadline: Date, poll: TimeInterval = 1,
                        stop: (@Sendable () async -> Bool)? = nil) async -> DebridOutcome {
        let job = Job(magnet: magnet, key: key, fileIndex: fileIndex, fileName: fileName, season: season, episode: episode,
                      deadline: deadline, poll: poll, stop: stop)
        switch s {
        case .realdebrid: return await realDebrid(job)
        case .torbox: return await torBox(job)
        case .premiumize: return await premiumize(job)
        case .alldebrid: return await allDebrid(job)
        }
    }

    struct Job {
        let magnet: URL
        let key: String
        let fileIndex: Int?
        let fileName: String?
        let season: Int?
        let episode: Int?
        let deadline: Date
        let poll: TimeInterval
        let stop: (@Sendable () async -> Bool)?

        func pick(_ files: [DebridFile]) -> DebridFile? {
            DebridFiles.pick(files, fileIndex: fileIndex, fileName: fileName, season: season, episode: episode)
        }
    }

    private func call(_ r: URLRequest) async -> (Data, Int)? { try? await fetch(r) }

    private func goOn(_ j: Job) async -> Bool {
        if Task.isCancelled || now() >= j.deadline { return false }
        if let stop = j.stop, await stop() { return false }
        return true
    }

    private func wait(_ j: Job) async -> Bool {
        let left = j.deadline.timeIntervalSince(now())
        guard left > 0 else { return false }
        await sleep(min(j.poll, left))
        return await goOn(j)
    }

    // Real-Debrid: addMagnet -> info (waiting_files_selection) -> selectFiles -> info (downloaded) -> unrestrict/link.
    private func realDebrid(_ j: Job) async -> DebridOutcome {
        let base = DebridAPI.rd
        guard case let (d, st)? = await call(DebridAPI.form(base + "/torrents/addMagnet", key: j.key,
                                                      fields: [("magnet", j.magnet.absoluteString)])) else { return .notReady }
        if st == 401 || st == 403 { return .failed("rd: refused \(st)") }
        guard (200..<300).contains(st), let id = DebridAPI.rdTorrentID(d) else { return .failed("rd: add \(st)") }
        var chosen: DebridFile?
        var selected = false
        while await goOn(j) {
            guard case let (d, st)? = await call(DebridAPI.get(base + "/torrents/info/\(id)", key: j.key)) else {
                if await wait(j) { continue } else { break }
            }
            guard st == 200, let info = DebridAPI.rdInfo(d) else {
                if st == 401 || st == 403 || st == 404 { return .failed("rd: info \(st)") }
                if await wait(j) { continue } else { break }
            }
            switch info.status {
            case "waiting_files_selection":
                if !selected {
                    guard let f = j.pick(info.files) else { await rdDelete(id, j.key); return .failed("rd: no video") }
                    chosen = f
                    guard case let (_, sst)? = await call(DebridAPI.form(base + "/torrents/selectFiles/\(id)", key: j.key,
                                                                   fields: [("files", f.id)])),
                          (200..<300).contains(sst) else { await rdDelete(id, j.key); return .failed("rd: select") }
                    selected = true
                    continue
                }
            case "downloaded":
                // The links follow the selected files in their order.
                let sel = info.selected
                let target = chosen ?? j.pick(info.files.filter { sel.contains($0.id) })
                let index = target.flatMap { t in sel.firstIndex(of: t.id) } ?? 0
                guard index < info.links.count else { return .failed("rd: no link") }
                guard case let (ud, ust)? = await call(DebridAPI.form(base + "/unrestrict/link", key: j.key,
                                                                fields: [("link", info.links[index])])),
                      ust == 200, let url = DebridAPI.rdDownload(ud) else { return .failed("rd: unrestrict") }
                return .ready(url)
            case "magnet_error", "error", "virus", "dead":
                await rdDelete(id, j.key)
                return .failed("rd: \(info.status)")
            default:
                break
            }
            if !(await wait(j)) { break }
        }
        await rdDelete(id, j.key)
        return .notReady
    }

    private func rdDelete(_ id: String, _ key: String) async {
        _ = await call(DebridAPI.form(DebridAPI.rd + "/torrents/delete/\(id)", key: key, method: "DELETE", fields: []))
    }

    // TorBox: createtorrent (only if cached) -> mylist?id= (until present) -> requestdl.
    private func torBox(_ j: Job) async -> DebridOutcome {
        let base = DebridAPI.tb
        guard case let (d, st)? = await call(DebridAPI.multipart(base + "/torrents/createtorrent", key: j.key,
                                                           fields: [("magnet", j.magnet.absoluteString),
                                                                    ("add_only_if_cached", "true"),
                                                                    ("allow_zip", "false")])) else { return .notReady }
        if st == 401 || st == 403 { return .failed("torbox: refused \(st)") }
        let made = DebridAPI.tbCreate(d)
        if made.error == "DOWNLOAD_NOT_CACHED" { return .notReady }
        guard let id = made.id else { return made.error.map { DebridOutcome.failed("torbox: \($0)") } ?? .notReady }
        while await goOn(j) {
            if case let (d, st)? = await call(DebridAPI.get(base + "/torrents/mylist", key: j.key,
                                                      query: [("id", id), ("bypass_cache", "true")])) {
                if st == 401 || st == 403 { return .failed("torbox: list \(st)") }
                if st == 200, let item = DebridAPI.tbItem(d), item.ready {
                    guard let f = j.pick(item.files) else { return .failed("torbox: no video") }
                    guard case let (ld, lst)? = await call(DebridAPI.get(base + "/torrents/requestdl", key: j.key,
                                                                   query: [("token", j.key), ("torrent_id", id), ("file_id", f.id)])),
                          lst == 200, let url = DebridAPI.tbLink(ld) else { return .failed("torbox: requestdl") }
                    return .ready(url)
                }
            }
            if !(await wait(j)) { break }
        }
        return .notReady
    }

    // Premiumize: transfer/directdl answers at once with the files of a cached torrent (nothing is added).
    private func premiumize(_ j: Job) async -> DebridOutcome {
        guard case let (d, st)? = await call(DebridAPI.form(DebridAPI.pm + "/transfer/directdl", key: j.key,
                                                      fields: [("src", j.magnet.absoluteString)])) else { return .notReady }
        if st == 401 || st == 403 { return .failed("premiumize: refused \(st)") }
        guard st == 200, let files = DebridAPI.pmDirect(d) else { return .notReady }
        guard let f = j.pick(files), let link = f.link, let url = DebridAPI.httpsURL(link) else { return .failed("premiumize: no video") }
        return .ready(url)
    }

    // AllDebrid: magnet/upload -> magnet/status (v4.1, until Ready) -> magnet/files -> link/unlock.
    private func allDebrid(_ j: Job) async -> DebridOutcome {
        let q = [("agent", DebridAPI.agent)]
        guard case let (d, st)? = await call(DebridAPI.form(DebridAPI.ad + "/v4/magnet/upload", key: j.key, query: q,
                                                      fields: [("magnets[]", j.magnet.absoluteString)])) else { return .notReady }
        if st == 401 || st == 403 { return .failed("alldebrid: refused \(st)") }
        guard let up = DebridAPI.adUpload(d) else { return .failed("alldebrid: upload") }
        var ready = up.ready
        while !ready {
            guard await goOn(j) else { break }
            if case let (sd, _)? = await call(DebridAPI.form(DebridAPI.ad + "/v4.1/magnet/status", key: j.key, query: q,
                                                       fields: [("id", up.id)])), let code = DebridAPI.adStatus(sd) {
                if code == 4 { ready = true; break }
                if code > 4 { await adDelete(up.id, j.key); return .failed("alldebrid: status \(code)") }
            }
            if !(await wait(j)) { break }
        }
        guard ready else { await adDelete(up.id, j.key); return .notReady }
        guard case let (fd, _)? = await call(DebridAPI.form(DebridAPI.ad + "/v4/magnet/files", key: j.key, query: q,
                                                      fields: [("id[]", up.id)])),
              let files = DebridAPI.adFiles(fd) else { return .failed("alldebrid: files") }
        guard let f = j.pick(files), let link = f.link else { return .failed("alldebrid: no video") }
        guard case let (ud, _)? = await call(DebridAPI.form(DebridAPI.ad + "/v4/link/unlock", key: j.key, query: q,
                                                      fields: [("link", link)])),
              let url = DebridAPI.adUnlocked(ud) else { return .failed("alldebrid: unlock") }
        return .ready(url)
    }

    private func adDelete(_ id: String, _ key: String) async {
        _ = await call(DebridAPI.form(DebridAPI.ad + "/v4/magnet/delete", key: key, query: [("agent", DebridAPI.agent)],
                                      fields: [("id", id)]))
    }
}
