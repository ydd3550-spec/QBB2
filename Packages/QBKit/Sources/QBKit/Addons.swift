import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Add-ons the user adds himself (Stremio-style: a manifest link, then /stream, /catalog and /subtitles beside it).
// The app ships no add-on, no default link and no built-in source. Every add-on is accepted: each one is used for
// what it offers (streams for playback, catalogs as Home rows, subtitles in the player).

public enum AddonError: Error, Equatable, Sendable {
    /// The text is not a link.
    case badLink
    /// The link did not answer.
    case unreachable
    /// It answered, but not with an add-on manifest.
    case notManifest
    /// An add-on without playback (catalog or subtitles only). Kept for old callers: such add-ons are accepted now.
    case noStreams
    /// Already in his list. Kept for old callers: adding it again only refreshes it now.
    case duplicate
}

/// The parts of a manifest the app uses.
public struct AddonManifest: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let description: String
    public let logo: String?
    public let types: [String]
    public let idPrefixes: [String]?
    /// From a stream resource object, when it lists its own types or id prefixes.
    public let streamTypes: [String]?
    public let streamPrefixes: [String]?
    /// What it offers. Nil in lists saved before this was read (those were all stream add-ons).
    public let streams: Bool?
    public let subtitles: Bool?
    public let subtitleTypes: [String]?
    public let subtitlePrefixes: [String]?
    public let catalogs: [AddonCatalog]?

    public init(id: String, name: String, version: String, description: String, logo: String?, types: [String],
                idPrefixes: [String]?, streamTypes: [String]?, streamPrefixes: [String]?, streams: Bool? = true,
                subtitles: Bool? = false, subtitleTypes: [String]? = nil, subtitlePrefixes: [String]? = nil,
                catalogs: [AddonCatalog]? = []) {
        self.id = id; self.name = name; self.version = version; self.description = description; self.logo = logo
        self.types = types; self.idPrefixes = idPrefixes; self.streamTypes = streamTypes; self.streamPrefixes = streamPrefixes
        self.streams = streams; self.subtitles = subtitles; self.subtitleTypes = subtitleTypes
        self.subtitlePrefixes = subtitlePrefixes; self.catalogs = catalogs
    }

    /// True when it gives playable links.
    public var hasStreams: Bool { streams ?? true }
    public var hasSubtitles: Bool { subtitles ?? false }
    /// Catalogs that can be read as a plain list (no search word or other required value).
    public var rowCatalogs: [AddonCatalog] { (catalogs ?? []).filter { $0.required.isEmpty } }

    private struct Raw: Decodable {
        let id: String?
        let name: String?
        let version: String?
        let description: String?
        let logo: String?
        let types: [String]?
        let idPrefixes: [String]?
        let resources: Lossy<Resource>?
        let catalogs: Lossy<RawCatalog>?
    }

    private struct RawCatalog: Decodable {
        struct Extra: Decodable {
            let name: String?
            let isRequired: Bool?
        }
        let type: String?
        let id: String?
        let name: String?
        let extra: Lossy<Extra>?
        let extraRequired: [String]?
    }

    private enum Resource: Decodable {
        case name(String)
        case object(name: String, types: [String]?, idPrefixes: [String]?)

        private struct Obj: Decodable {
            let name: String?
            let types: [String]?
            let idPrefixes: [String]?
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                self = .name(s)
            } else {
                let o = try c.decode(Obj.self)
                self = .object(name: o.name ?? "", types: o.types, idPrefixes: o.idPrefixes)
            }
        }
    }

    public static func parse(_ data: Data) throws -> AddonManifest {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data),
              let id = raw.id?.trimmingCharacters(in: .whitespaces), !id.isEmpty,
              let name = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw AddonError.notManifest
        }
        var hasStream = false, hasSubs = false
        var sTypes: [String]?, sPrefixes: [String]?, subTypes: [String]?, subPrefixes: [String]?
        for r in raw.resources?.items ?? [] {
            switch r {
            case .name(let n) where n == "stream":
                hasStream = true
            case .object(let n, let t, let p) where n == "stream":
                hasStream = true
                sTypes = t
                sPrefixes = p
            case .name(let n) where n == "subtitles":
                hasSubs = true
            case .object(let n, let t, let p) where n == "subtitles":
                hasSubs = true
                subTypes = t
                subPrefixes = p
            default:
                break
            }
        }
        var catalogs: [AddonCatalog] = []
        for c in raw.catalogs?.items ?? [] {
            guard let type = c.type?.trimmingCharacters(in: .whitespaces), !type.isEmpty,
                  let cid = c.id?.trimmingCharacters(in: .whitespaces), !cid.isEmpty else { continue }
            var required = Set(c.extraRequired ?? [])
            for e in c.extra?.items ?? [] where e.isRequired == true { if let n = e.name { required.insert(n) } }
            let title = c.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            catalogs.append(AddonCatalog(type: type, id: cid, name: title.isEmpty ? name : title, required: required.sorted()))
        }
        return AddonManifest(id: id, name: name, version: raw.version ?? "", description: raw.description ?? "",
                             logo: raw.logo, types: raw.types ?? [], idPrefixes: raw.idPrefixes,
                             streamTypes: sTypes, streamPrefixes: sPrefixes, streams: hasStream,
                             subtitles: hasSubs, subtitleTypes: subTypes, subtitlePrefixes: subPrefixes, catalogs: catalogs)
    }

    /// True when this add-on answers stream requests for that type and id.
    public func supportsStream(type: String, id: String) -> Bool {
        guard hasStreams else { return false }
        let t = streamTypes ?? types
        guard t.isEmpty || t.contains(type) else { return false }
        guard let prefixes = streamPrefixes ?? idPrefixes, !prefixes.isEmpty else { return true }
        return prefixes.contains { id.hasPrefix($0) }
    }

    /// True when this add-on answers subtitle requests for that type and id.
    public func supportsSubtitles(type: String, id: String) -> Bool {
        guard hasSubtitles else { return false }
        let t = subtitleTypes ?? types
        guard t.isEmpty || t.contains(type) else { return false }
        guard let prefixes = subtitlePrefixes ?? idPrefixes, !prefixes.isEmpty else { return true }
        return prefixes.contains { id.hasPrefix($0) }
    }
}

/// One list an add-on offers ("Popular movies"), shown as a Home row.
public struct AddonCatalog: Codable, Hashable, Sendable {
    public let type: String
    public let id: String
    public let name: String
    /// Values it cannot be read without (search, genre). Such catalogs are not rows.
    public let required: [String]

    public init(type: String, id: String, name: String, required: [String] = []) {
        self.type = type; self.id = id; self.name = name; self.required = required
    }
}

/// An array that keeps the entries it can read and skips the rest (one odd entry never sinks a whole manifest).
struct Lossy<T: Decodable>: Decodable {
    let items: [T]

    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) {
                out.append(v)
            } else if (try? c.decode(Skip.self)) == nil {
                break
            }
        }
        items = out
    }
}

/// One add-on in his list.
public struct InstalledAddon: Codable, Hashable, Sendable, Identifiable {
    public var id: String { manifest.id }
    public let manifestURL: URL
    public var manifest: AddonManifest
    public var enabled: Bool

    public init(manifestURL: URL, manifest: AddonManifest, enabled: Bool = true) {
        self.manifestURL = manifestURL; self.manifest = manifest; self.enabled = enabled
    }
}

/// His add-ons, in the order he added them.
public struct AddonList: Codable, Hashable, Sendable {
    public private(set) var items: [InstalledAddon] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var enabled: [InstalledAddon] { items.filter(\.enabled) }

    /// Adds it at the end. The same add-on again (same id or link) only refreshes the one he has, in its place,
    /// keeping it on or off as he left it: nothing to refuse, nothing to tell him.
    public mutating func add(_ addon: InstalledAddon) {
        if let i = items.firstIndex(where: { $0.id == addon.id || $0.manifestURL == addon.manifestURL }) {
            var copy = addon
            copy.enabled = items[i].enabled
            items[i] = copy
            return
        }
        items.append(addon)
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    /// QBB2-16: "حدّث الإضافات": each add-on's manifest read again from its own link. Order, on/off and the link stay;
    /// one that could not be read keeps its old manifest and is named in `failed` (its manifest id).
    public func refreshed(_ fresh: [URL: AddonManifest]) -> (list: AddonList, failed: Set<String>) {
        var out = self
        var failed = Set<String>()
        for i in out.items.indices {
            if let m = fresh[out.items[i].manifestURL] { out.items[i].manifest = m } else { failed.insert(out.items[i].id) }
        }
        return (out, failed)
    }

    public mutating func setEnabled(_ id: String, _ on: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].enabled = on
    }
}

/// Links: what he pastes → the manifest URL; stream URLs beside it.
public enum AddonLink {
    public static func manifestURL(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if s.lowercased().hasPrefix("stremio://") { s = "https://" + s.dropFirst("stremio://".count) }
        if !s.contains("://") { s = "https://" + s }
        guard var c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host, host.contains(".") || host == "localhost" else { return nil }
        var path = c.path
        // A configure page link ("…/configure") sits beside the manifest.
        if path.hasSuffix("/configure") { path = String(path.dropLast("configure".count)) }
        if !path.hasSuffix("manifest.json") {
            if !path.hasSuffix("/") { path += "/" }
            path += "manifest.json"
        }
        c.path = path
        return c.url
    }

    public static func streamURL(manifest: URL, type: String, id: String) -> URL? {
        resourceURL(manifest: manifest, resource: "stream", type: type, id: id)
    }

    public static func catalogURL(manifest: URL, type: String, id: String) -> URL? {
        resourceURL(manifest: manifest, resource: "catalog", type: type, id: id)
    }

    public static func subtitlesURL(manifest: URL, type: String, id: String, extra: [String: String] = [:]) -> URL? {
        guard !extra.isEmpty else { return resourceURL(manifest: manifest, resource: "subtitles", type: type, id: id) }
        // Stremio "extra" arguments: /subtitles/{type}/{id}/videoHash=...&videoSize=...&filename=....json
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let args = extra.sorted { $0.key < $1.key }.compactMap { k, v -> String? in
            guard let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return "\(k)=\(ev)"
        }.joined(separator: "&")
        guard let base = resourceURL(manifest: manifest, resource: "subtitles", type: type, id: id),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.percentEncodedPath = String(c.percentEncodedPath.dropLast(".json".count)) + "/" + args + ".json"
        return c.url
    }

    /// {base}/{resource}/{type}/{id}.json beside the manifest (query kept, as configured add-ons need it).
    public static func resourceURL(manifest: URL, resource: String, type: String, id: String) -> URL? {
        guard var c = URLComponents(url: manifest, resolvingAgainstBaseURL: false), c.path.hasSuffix("manifest.json") else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ":-_."))
        guard let safeType = type.addingPercentEncoding(withAllowedCharacters: allowed),
              let safe = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let base = String(c.percentEncodedPath.dropLast("manifest.json".count))
        c.percentEncodedPath = base + "\(resource)/\(safeType)/\(safe).json"
        return c.url
    }
}

/// Stremio ids: "tt123" for a film, "tt123:1:2" for an episode.
public enum StremioID {
    public static func make(imdb: String, season: Int?, episode: Int?) -> String {
        guard let season, let episode else { return imdb }
        return "\(imdb):\(season):\(episode)"
    }
}

/// One playable link an add-on returned.
public struct AddonStream: Hashable, Sendable, Identifiable {
    public var id: String { url.absoluteString }
    public let url: URL
    public let name: String
    public let title: String
    public let addonID: String
    public let addonName: String
    /// HTTP headers the add-on asks for (behaviorHints.proxyHeaders.request: User-Agent, Referer...).
    public var headers: [String: String] = [:]
    /// File size in bytes when the add-on says it (behaviorHints.videoSize).
    public var videoSize: Int64?
    /// File name when the add-on says it (behaviorHints.filename).
    public var fileName: String?
    /// QBB2-14: a torrent result (url is then the app's own magnet link): its hash and the file's place in it.
    public var infoHash: String?
    public var fileIndex: Int?
    /// QBB2-32: behaviorHints.bingeGroup: the add-on's tag for "the same release" across episodes.
    public var bingeGroup: String?
    /// QBB2-32: the add-on's description line as sent (also when it gave a title too), for the word rule.
    public var addonDescription: String?

    public init(url: URL, name: String, title: String, addonID: String, addonName: String,
                headers: [String: String] = [:], videoSize: Int64? = nil, fileName: String? = nil,
                infoHash: String? = nil, fileIndex: Int? = nil, bingeGroup: String? = nil, addonDescription: String? = nil) {
        self.url = url; self.name = name; self.title = title; self.addonID = addonID; self.addonName = addonName
        self.headers = headers; self.videoSize = videoSize; self.fileName = fileName
        self.infoHash = infoHash; self.fileIndex = fileIndex
        self.bingeGroup = bingeGroup; self.addonDescription = addonDescription
    }

    /// Everything the add-on said about it, for tag reading.
    public var label: String { name + " " + title + (fileName.map { " " + $0 } ?? "") }

    /// Vertical resolution read from the label (2160, 1080, 720, 480), nil when it says nothing.
    public var quality: Int? {
        let t = label.lowercased()
        if t.contains("2160") || t.range(of: #"\b(4k|uhd)\b"#, options: .regularExpression) != nil { return 2160 }
        if t.contains("1080") { return 1080 }
        if t.contains("720") { return 720 }
        if t.contains("480") || t.contains("360") { return 480 }
        return nil
    }
}

/// Talks to add-ons over plain HTTP JSON.
public final class AddonClient: @unchecked Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)
    private let fetch: Fetch

    public init(fetch: Fetch? = nil) {
        self.fetch = fetch ?? AddonClient.urlSessionFetch
    }

    static let urlSessionFetch: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Reads the manifest behind what he pasted.
    public func install(_ text: String) async throws -> InstalledAddon {
        guard let url = AddonLink.manifestURL(text) else { throw AddonError.badLink }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // A link that does not answer the first time is asked once more (a slow server, a blip in the connection).
        var lastError = AddonError.unreachable
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
            let data: Data, status: Int
            do { (data, status) = try await fetch(request) } catch { lastError = .unreachable; continue }
            guard (200..<300).contains(status) else { lastError = .unreachable; continue }
            return InstalledAddon(manifestURL: url, manifest: try AddonManifest.parse(data))
        }
        throw lastError
    }

    private struct RawStreams: Decodable {
        struct Hints: Decodable {
            struct Proxy: Decodable { let request: [String: String]? }
            let proxyHeaders: Proxy?
            let videoSize: Double?
            let filename: String?
            let bingeGroup: String?

            private enum K: String, CodingKey { case proxyHeaders, videoSize, filename, bingeGroup }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: K.self)
                proxyHeaders = (try? c.decodeIfPresent(Proxy.self, forKey: .proxyHeaders)) ?? nil
                videoSize = (try? c.decodeIfPresent(Double.self, forKey: .videoSize)) ?? nil
                filename = (try? c.decodeIfPresent(String.self, forKey: .filename)) ?? nil
                // QBB2-32: read on its own, so an odd bingeGroup never costs the other hints.
                bingeGroup = (try? c.decodeIfPresent(String.self, forKey: .bingeGroup)) ?? nil
            }
        }
        struct S: Decodable {
            let url: String?
            let name: String?
            let title: String?
            let description: String?
            let behaviorHints: Hints?
            let infoHash: String?
            let fileIdx: Int?
            let sources: [String]?

            private enum K: String, CodingKey { case url, name, title, description, behaviorHints, infoHash, fileIdx, sources }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: K.self)
                url = try? c.decodeIfPresent(String.self, forKey: .url)
                name = try? c.decodeIfPresent(String.self, forKey: .name)
                title = try? c.decodeIfPresent(String.self, forKey: .title)
                description = try? c.decodeIfPresent(String.self, forKey: .description)
                // Hints an add-on writes in its own way never cost the link itself.
                behaviorHints = (try? c.decodeIfPresent(Hints.self, forKey: .behaviorHints)) ?? nil
                infoHash = try? c.decodeIfPresent(String.self, forKey: .infoHash)
                fileIdx = try? c.decodeIfPresent(Int.self, forKey: .fileIdx)
                sources = try? c.decodeIfPresent([String].self, forKey: .sources)
            }
        }
        let streams: Lossy<S>?
    }

    /// Direct http(s) links only: torrents (infoHash), YouTube and outside pages are skipped. A broken entry never
    /// throws the whole answer away. QBB2-14: with `torrents` (the player, when he connected a debrid service) a
    /// torrent result comes too, as a magnet link of the app's own (played through his service); downloads and the
    /// title page never ask for them.
    public func streams(_ addon: InstalledAddon, type: String, id: String, timeout: TimeInterval = 15,
                        torrents: Bool = false) async throws -> [AddonStream] {
        guard let url = AddonLink.streamURL(manifest: addon.manifestURL, type: type, id: id) else { throw AddonError.badLink }
        // QBB2-25: a list warmed a moment ago (he rested on the card) is used once, instead of asking again.
        if let warmed = takeWarm(Self.warmKey(url, torrents)) { return warmed }
        return try await fetchStreams(url, addon: addon, timeout: timeout, torrents: torrents)
    }

    // MARK: QBB2-25 warm-up

    /// How long a warmed list stays usable (add-on links can expire; kept short).
    public static let warmLife: TimeInterval = 180
    private let warmLock = NSLock()
    private var warmed: [String: (at: Date, streams: [AddonStream])] = [:]
    private var warming: [String: Task<[AddonStream]?, Never>] = [:]

    static func warmKey(_ url: URL, _ torrents: Bool) -> String { url.absoluteString + (torrents ? "#t" : "") }

    /// Asks one add-on for a title's links in the background and keeps the answer for the next `streams` call with
    /// the same add-on, id and torrent choice (used once, within `warmLife`). A second warm-up of the same list, or
    /// one already kept, does nothing.
    public func warmStreams(_ addon: InstalledAddon, type: String, id: String, timeout: TimeInterval = 10, torrents: Bool = false) async {
        guard let url = AddonLink.streamURL(manifest: addon.manifestURL, type: type, id: id) else { return }
        let key = Self.warmKey(url, torrents)
        let task: Task<[AddonStream]?, Never>? = warmLock.withLock {
            if let w = warmed[key], Date().timeIntervalSince(w.at) < Self.warmLife { return nil }
            if warming[key] != nil { return nil }
            let t = Task { [self] () -> [AddonStream]? in
                try? await self.fetchStreams(url, addon: addon, timeout: timeout, torrents: torrents)
            }
            warming[key] = t
            return t
        }
        guard let task else { return }
        let result = await task.value
        warmLock.withLock {
            warming[key] = nil
            if let result { warmed[key] = (Date(), result) }
            // Old entries go (bounded memory).
            let now = Date()
            warmed = warmed.filter { now.timeIntervalSince($0.value.at) < Self.warmLife }
        }
    }

    /// A kept list, removed as it is taken. A warm-up still running is not waited for (a slow add-on never adds
    /// its wait to Play's own ask).
    private func takeWarm(_ key: String) -> [AddonStream]? {
        warmLock.withLock {
            guard let w = warmed.removeValue(forKey: key), Date().timeIntervalSince(w.at) < Self.warmLife else { return nil }
            return w.streams
        }
    }

    private func fetchStreams(_ url: URL, addon: InstalledAddon, timeout: TimeInterval, torrents: Bool) async throws -> [AddonStream] {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status) else { throw AddonError.unreachable }
        guard let raw = try? JSONDecoder().decode(RawStreams.self, from: data) else { throw AddonError.notManifest }
        return (raw.streams?.items ?? []).compactMap { s in
            if torrents, s.url == nil, let hash = s.infoHash,
               let magnet = Magnet.make(infoHash: hash, trackers: Magnet.trackers(fromSources: s.sources ?? [])) {
                let size = s.behaviorHints?.videoSize.flatMap { $0 > 0 ? Int64($0) : nil }
                return AddonStream(url: magnet, name: s.name ?? "", title: s.title ?? s.description ?? "",
                                   addonID: addon.manifest.id, addonName: addon.manifest.name,
                                   videoSize: size, fileName: s.behaviorHints?.filename,
                                   infoHash: hash.lowercased(), fileIndex: s.fileIdx,
                                   bingeGroup: s.behaviorHints?.bingeGroup, addonDescription: s.description)
            }
            guard let text = s.url?.trimmingCharacters(in: .whitespacesAndNewlines), let u = URL(string: text), let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return nil }
            var headers: [String: String] = [:]
            for (k, v) in s.behaviorHints?.proxyHeaders?.request ?? [:] {
                let key = k.lowercased()
                if key == "user-agent" || key == "referer" || key == "referrer" || key == "origin" { headers[k] = v }
            }
            let size = s.behaviorHints?.videoSize.flatMap { $0 > 0 ? Int64($0) : nil }
            return AddonStream(url: u, name: s.name ?? "", title: s.title ?? s.description ?? "",
                               addonID: addon.manifest.id, addonName: addon.manifest.name,
                               headers: headers, videoSize: size, fileName: s.behaviorHints?.filename,
                               bingeGroup: s.behaviorHints?.bingeGroup, addonDescription: s.description)
        }
    }

    private struct RawMetas: Decodable {
        struct M: Decodable {
            let id: String?
            let type: String?
            let name: String?
            let poster: String?
            let releaseInfo: String?
            let imdb_id: String?
        }
        let metas: Lossy<M>?
    }

    /// One catalog as a list of titles (first page).
    public func catalog(_ addon: InstalledAddon, _ catalog: AddonCatalog, timeout: TimeInterval = 15) async throws -> [AddonMeta] {
        guard let url = AddonLink.catalogURL(manifest: addon.manifestURL, type: catalog.type, id: catalog.id) else { throw AddonError.badLink }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status) else { throw AddonError.unreachable }
        guard let raw = try? JSONDecoder().decode(RawMetas.self, from: data) else { throw AddonError.notManifest }
        var seen = Set<String>()
        return (raw.metas?.items ?? []).compactMap { m in
            guard let id = m.id?.trimmingCharacters(in: .whitespaces), !id.isEmpty, seen.insert(id).inserted else { return nil }
            let name = (m.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let poster = m.poster.flatMap { p -> URL? in
                guard let u = URL(string: p), let s = u.scheme?.lowercased(), s == "https" || s == "http" else { return nil }
                return u
            }
            let imdb = [m.imdb_id, id].compactMap { $0 }.first { $0.hasPrefix("tt") }.map { String($0.split(separator: ":")[0]) }
            return AddonMeta(id: id, type: m.type ?? catalog.type, name: name, poster: poster,
                             year: m.releaseInfo.map { String($0.prefix(4)) }, imdbID: imdb)
        }
    }

    private struct RawSubs: Decodable {
        struct S: Decodable {
            let id: String?
            let url: String?
            let lang: String?
        }
        let subtitles: Lossy<S>?
    }

    /// Subtitle files an add-on has for one film or episode.
    public func subtitles(_ addon: InstalledAddon, type: String, id: String, extra: [String: String] = [:], timeout: TimeInterval = 12) async throws -> [AddonSubtitle] {
        guard let url = AddonLink.subtitlesURL(manifest: addon.manifestURL, type: type, id: id, extra: extra) else { throw AddonError.badLink }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status) else { throw AddonError.unreachable }
        guard let raw = try? JSONDecoder().decode(RawSubs.self, from: data) else { throw AddonError.notManifest }
        var seen = Set<URL>()
        return (raw.subtitles?.items ?? []).compactMap { s in
            guard let t = s.url, let u = URL(string: t), let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", seen.insert(u).inserted else { return nil }
            return AddonSubtitle(url: u, lang: (s.lang ?? "").trimmingCharacters(in: .whitespaces),
                                 addonID: addon.manifest.id, addonName: addon.manifest.name)
        }
    }
}

/// One title in an add-on catalog.
public struct AddonMeta: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let type: String
    public let name: String
    public let poster: URL?
    public let year: String?
    /// "tt…" when the add-on uses IMDb ids (most do): the app opens the title page from it.
    public let imdbID: String?

    public init(id: String, type: String, name: String, poster: URL?, year: String?, imdbID: String?) {
        self.id = id; self.type = type; self.name = name; self.poster = poster; self.year = year; self.imdbID = imdbID
    }
}

/// One subtitle file from an add-on.
public struct AddonSubtitle: Hashable, Sendable, Identifiable {
    public var id: String { url.absoluteString }
    public let url: URL
    /// As the add-on wrote it ("ara", "eng", "en", "Arabic").
    public let lang: String
    public let addonID: String
    public let addonName: String
    /// QBB2-16: the release the file was made for, when the source says it (SubSource).
    public var release: String? = nil

    public init(url: URL, lang: String, addonID: String, addonName: String, release: String? = nil) {
        self.url = url; self.lang = lang; self.addonID = addonID; self.addonName = addonName; self.release = release
    }

    /// ISO 639-1 code when the add-on's language can be read ("ar" for "ara").
    public var languageCode: String? { TrackName.languageCode(lang) }
}

/// The suggested add-ons (item 32): official lists and subtitles only, never a playback source. Cinemeta and
/// OpenSubtitles v3 are added once by themselves on first launch; he can remove them like any other.
public enum SuggestedAddons {
    public struct Entry: Hashable, Sendable {
        public let name: String
        public let manifest: URL
        /// "lists" or "subtitles" (the screen words it in his language).
        public let gives: String
        public let builtIn: Bool
    }

    public static let all: [Entry] = [
        Entry(name: "Cinemeta", manifest: URL(string: "https://v3-cinemeta.strem.io/manifest.json")!, gives: "lists", builtIn: true),
        Entry(name: "OpenSubtitles v3", manifest: URL(string: "https://opensubtitles-v3.strem.io/manifest.json")!, gives: "subtitles", builtIn: true),
    ]

    public static var builtIns: [Entry] { all.filter(\.builtIn) }

    /// Whether this suggestion is already among his add-ons (same host and path, any query or config).
    public static func isInstalled(_ e: Entry, in list: [InstalledAddon]) -> Bool {
        list.contains { $0.manifestURL.host == e.manifest.host && $0.manifestURL.path.hasSuffix("manifest.json") }
    }

    /// The suggestions not added yet.
    public static func missing(in list: [InstalledAddon]) -> [Entry] { all.filter { !isInstalled($0, in: list) } }
}

/// QBB2-14: a catalog add-on's list kept on the phone, so its Home row paints at once on the next launch and also
/// shows offline. Asked again when older than `freshFor`; a failed ask keeps the saved list on screen.
public enum AddonCatalogDisk {
    public static let freshFor: TimeInterval = 30 * 60

    /// The response-cache key of one add-on catalog (`id` = the add-on's link, type and catalog id).
    public static func cacheKey(_ id: String) -> String { "addon-catalog|v1|" + id }

    public static func encode(_ metas: [AddonMeta]) -> Data? { try? JSONEncoder().encode(metas) }

    /// nil when the saved bytes are not a list (a broken file is ignored, never shown).
    public static func decode(_ data: Data) -> [AddonMeta]? { try? JSONDecoder().decode([AddonMeta].self, from: data) }

    public static func isFresh(savedAt: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < freshFor
    }
}

// MARK: - QBB2-16: titles an add-on names with its own ids (not IMDb)

/// A title from an add-on's own catalog ("shoofvod:series~al_1105548", "vidiplay:…"): its page comes from the
/// add-on's meta resource (name, picture, episodes), and its links from the same add-on's stream resource.
public struct AddonTitle: Sendable, Equatable {
    public struct Video: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let season: Int?
        public let episode: Int?
    }

    public let id: String
    public let type: String
    public let name: String
    public let poster: URL?
    public let background: URL?
    public let description: String?
    /// Episodes in order (empty for a film).
    public let videos: [Video]

    public init(id: String, type: String, name: String, poster: URL?, background: URL?, description: String?, videos: [Video]) {
        self.id = id; self.type = type; self.name = name; self.poster = poster; self.background = background
        self.description = description; self.videos = videos
    }

    private struct Raw: Decodable {
        struct V: Decodable {
            let id: String?
            let title: String?
            let name: String?
            let season: Int?
            let episode: Int?
        }
        struct M: Decodable {
            let id: String?
            let type: String?
            let name: String?
            let poster: String?
            let background: String?
            let description: String?
            let videos: Lossy<V>?
        }
        let meta: M?
    }

    /// The add-on's meta answer; nil when it is not one.
    public static func decode(_ data: Data) -> AddonTitle? {
        guard let m = (try? JSONDecoder().decode(Raw.self, from: data))?.meta,
              let id = m.id, !id.isEmpty, let name = m.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        func link(_ s: String?) -> URL? {
            guard let s, let u = URL(string: s), let sc = u.scheme?.lowercased(), sc == "https" || sc == "http" else { return nil }
            return u
        }
        var seen = Set<String>()
        let videos = (m.videos?.items ?? []).compactMap { v -> Video? in
            guard let vid = v.id, !vid.isEmpty, seen.insert(vid).inserted else { return nil }
            return Video(id: vid, title: (v.title ?? v.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                         season: v.season, episode: v.episode)
        }
        let ordered = videos.enumerated().sorted { a, b in
            let sa = a.element.season ?? 0, sb = b.element.season ?? 0
            if sa != sb { return sa < sb }
            let ea = a.element.episode ?? Int.max, eb = b.element.episode ?? Int.max
            return ea != eb ? ea < eb : a.offset < b.offset
        }.map(\.element)
        return AddonTitle(id: id, type: m.type ?? "series", name: name, poster: link(m.poster), background: link(m.background),
                          description: m.description, videos: ordered)
    }

    /// A stable stand-in number for the app's own records (resume position) of a title with no TMDB id: always
    /// negative, so it can never be taken for a TMDB title.
    public static func localID(_ id: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return -Int(h % 1_000_000_000) - 1
    }

    /// True when the add-on can be asked for this id's links (its own prefixes; never for "tt" ids, which open
    /// their TMDB page as before).
    public static func isOwn(_ id: String, of manifest: AddonManifest, type: String) -> Bool {
        !id.hasPrefix("tt") && manifest.supportsStream(type: type, id: id)
            && (manifest.streamPrefixes ?? manifest.idPrefixes)?.isEmpty == false
    }
}

extension AddonLink {
    public static func metaURL(manifest: URL, type: String, id: String) -> URL? {
        resourceURL(manifest: manifest, resource: "meta", type: type, id: id)
    }
}

extension AddonClient {
    /// QBB2-16: one title's page from the add-on (meta resource).
    public func title(_ addon: InstalledAddon, type: String, id: String, timeout: TimeInterval = 15) async throws -> AddonTitle {
        guard let url = AddonLink.metaURL(manifest: addon.manifestURL, type: type, id: id) else { throw AddonError.badLink }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status), let t = AddonTitle.decode(data) else { throw AddonError.unreachable }
        return t
    }
}
