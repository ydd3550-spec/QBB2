import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Add-ons the user adds himself (Stremio-style: a manifest link, then /stream/{type}/{id}.json).
// The app ships no add-on, no default link and no built-in source.

public enum AddonError: Error, Equatable, Sendable {
    /// The text is not a link.
    case badLink
    /// The link did not answer.
    case unreachable
    /// It answered, but not with an add-on manifest.
    case notManifest
    /// An add-on without playback (catalog or subtitles only).
    case noStreams
    /// Already in his list.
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

    public init(id: String, name: String, version: String, description: String, logo: String?, types: [String],
                idPrefixes: [String]?, streamTypes: [String]?, streamPrefixes: [String]?) {
        self.id = id; self.name = name; self.version = version; self.description = description; self.logo = logo
        self.types = types; self.idPrefixes = idPrefixes; self.streamTypes = streamTypes; self.streamPrefixes = streamPrefixes
    }

    private struct Raw: Decodable {
        let id: String?
        let name: String?
        let version: String?
        let description: String?
        let logo: String?
        let types: [String]?
        let idPrefixes: [String]?
        let resources: [Resource]?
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
        var hasStream = false
        var sTypes: [String]?, sPrefixes: [String]?
        for r in raw.resources ?? [] {
            switch r {
            case .name(let n) where n == "stream":
                hasStream = true
            case .object(let n, let t, let p) where n == "stream":
                hasStream = true
                sTypes = t
                sPrefixes = p
            default:
                break
            }
        }
        guard hasStream else { throw AddonError.noStreams }
        return AddonManifest(id: id, name: name, version: raw.version ?? "", description: raw.description ?? "",
                             logo: raw.logo, types: raw.types ?? [], idPrefixes: raw.idPrefixes,
                             streamTypes: sTypes, streamPrefixes: sPrefixes)
    }

    /// True when this add-on answers stream requests for that type and id.
    public func supportsStream(type: String, id: String) -> Bool {
        let t = streamTypes ?? types
        guard t.isEmpty || t.contains(type) else { return false }
        guard let prefixes = streamPrefixes ?? idPrefixes, !prefixes.isEmpty else { return true }
        return prefixes.contains { id.hasPrefix($0) }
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

    public mutating func add(_ addon: InstalledAddon) throws {
        guard !items.contains(where: { $0.id == addon.id || $0.manifestURL == addon.manifestURL }) else { throw AddonError.duplicate }
        items.append(addon)
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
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
        if !path.hasSuffix("manifest.json") {
            if !path.hasSuffix("/") { path += "/" }
            path += "manifest.json"
        }
        c.path = path
        return c.url
    }

    public static func streamURL(manifest: URL, type: String, id: String) -> URL? {
        let m = manifest.absoluteString
        guard m.hasSuffix("manifest.json") else { return nil }
        let base = String(m.dropLast("manifest.json".count))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ":-_."))
        guard let safe = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: base + "stream/\(type)/\(safe).json")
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

    public init(url: URL, name: String, title: String, addonID: String, addonName: String) {
        self.url = url; self.name = name; self.title = title; self.addonID = addonID; self.addonName = addonName
    }

    /// Everything the add-on said about it, for tag reading.
    public var label: String { name + " " + title }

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
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status) else { throw AddonError.unreachable }
        return InstalledAddon(manifestURL: url, manifest: try AddonManifest.parse(data))
    }

    private struct RawStreams: Decodable {
        struct S: Decodable {
            let url: String?
            let name: String?
            let title: String?
            let description: String?
        }
        let streams: [S]?
    }

    /// Direct http(s) links only: torrents (infoHash), YouTube and outside pages are skipped.
    public func streams(_ addon: InstalledAddon, type: String, id: String, timeout: TimeInterval = 15) async throws -> [AddonStream] {
        guard let url = AddonLink.streamURL(manifest: addon.manifestURL, type: type, id: id) else { throw AddonError.badLink }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, status: Int
        do { (data, status) = try await fetch(request) } catch { throw AddonError.unreachable }
        guard (200..<300).contains(status) else { throw AddonError.unreachable }
        guard let raw = try? JSONDecoder().decode(RawStreams.self, from: data) else { throw AddonError.notManifest }
        return (raw.streams ?? []).compactMap { s in
            guard let text = s.url, let u = URL(string: text), let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return nil }
            return AddonStream(url: u, name: s.name ?? "", title: s.title ?? s.description ?? "",
                               addonID: addon.manifest.id, addonName: addon.manifest.name)
        }
    }
}
