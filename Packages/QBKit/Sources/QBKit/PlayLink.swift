import Foundation

/// The website's "open in our app" link:
/// `qbb2://play?url=<percent-encoded stream URL>&title=<encoded>&tmdb=<id>&type=movie|tv`.
/// Anything else (another scheme or action, no http(s) stream, no TMDB id, an unknown type) is nil and is ignored.
public struct PlayLink: Equatable, Sendable {
    public let stream: URL
    public let title: String
    public let tmdbID: Int
    public let kind: MediaKind

    public init(stream: URL, title: String, tmdbID: Int, kind: MediaKind) {
        self.stream = stream
        self.title = title
        self.tmdbID = tmdbID
        self.kind = kind
    }

    public static func parse(_ url: URL) -> PlayLink? {
        guard url.scheme?.lowercased() == "qbb2",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // qbb2://play?... (host) or qbb2:play?... (path).
        let action = (parts.host ?? parts.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard action == "play" else { return nil }
        let items = parts.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let raw = value("url"), !raw.isEmpty, let stream = URL(string: raw),
              let scheme = stream.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = stream.host, !host.isEmpty else { return nil }
        guard let idText = value("tmdb"), let id = Int(idText), id > 0 else { return nil }
        let kind: MediaKind
        switch value("type")?.lowercased() {
        case "movie": kind = .movie
        case "tv", "series", "show": kind = .tv
        default: return nil
        }
        // A "+" from a form-style encoder means a space in the title.
        let title = (value("title") ?? "").replacingOccurrences(of: "+", with: " ")
        return PlayLink(stream: stream, title: title, tmdbID: id, kind: kind)
    }
}
