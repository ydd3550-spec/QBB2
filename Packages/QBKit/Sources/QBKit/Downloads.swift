import Foundation

/// Films and episodes saved on the phone for watching offline (QBB2-9). The list only: the app downloads the
/// files and keeps them in its own folder. One download per film or episode.
public struct DownloadList: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Asking his add-ons for a link that can be saved.
        case finding
        case downloading
        case done
        /// Cut off (the app was closed, or the link stopped answering). He can start it again.
        case stopped
    }

    public struct Record: Codable, Hashable, Sendable, Identifiable {
        public let id: String
        public let item: MediaItem
        public let season: Int?
        public let episode: Int?
        public let episodeName: String?
        public let added: Date
        public var state: State
        /// File name inside the downloads folder (the film), and its subtitle file when one was saved with it.
        public var fileName: String?
        public var subtitleFileName: String?
        public var subtitleLanguage: String?
        public var written: Int64
        public var total: Int64

        public var key: PlaybackKey { PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode) }
        public var fraction: Double { total > 0 ? min(1, Double(written) / Double(total)) : 0 }
    }

    public private(set) var items: [Record] = []

    public init() {}

    /// Adds a download (newest first) and returns its id. The same film or episode again returns the one he has.
    @discardableResult
    public mutating func add(item: MediaItem, season: Int?, episode: Int?, episodeName: String?, at date: Date = Date()) -> String {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode)
        if let r = items.first(where: { $0.key == key }) { return r.id }
        let r = Record(id: key.id, item: item, season: season, episode: episode, episodeName: episodeName, added: date,
                       state: .finding, fileName: nil, subtitleFileName: nil, subtitleLanguage: nil, written: 0, total: 0)
        items.insert(r, at: 0)
        return r.id
    }

    public func record(_ id: String) -> Record? { items.first { $0.id == id } }

    public func record(for key: PlaybackKey) -> Record? { items.first { $0.key == key } }

    /// The finished download of this film or episode, if he has one.
    public func finished(for key: PlaybackKey) -> Record? { items.first { $0.key == key && $0.state == .done } }

    public mutating func started(_ id: String, fileName: String) {
        update(id) { $0.state = .downloading; $0.fileName = fileName; $0.written = 0; $0.total = 0 }
    }

    public mutating func progress(_ id: String, written: Int64, total: Int64) {
        update(id) { $0.written = written; $0.total = max(total, 0) }
    }

    public mutating func subtitle(_ id: String, fileName: String, language: String?) {
        update(id) { $0.subtitleFileName = fileName; $0.subtitleLanguage = language }
    }

    public mutating func finish(_ id: String, bytes: Int64) {
        update(id) { $0.state = .done; $0.written = bytes; $0.total = bytes }
    }

    public mutating func stop(_ id: String) {
        update(id) { $0.state = .stopped }
    }

    public mutating func restart(_ id: String) {
        update(id) { $0.state = .finding; $0.written = 0; $0.total = 0 }
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func removeAll() { items = [] }

    /// After a relaunch nothing is downloading any more: unfinished ones show as stopped.
    public mutating func resetUnfinished() {
        for i in items.indices where items[i].state == .finding || items[i].state == .downloading {
            items[i].state = .stopped
        }
    }

    private mutating func update(_ id: String, _ change: (inout Record) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }
}

public enum DownloadFile {
    /// File extension for a saved film: from the link's name, else from the content type; Matroska by default
    /// (VLC reads the real format from the file itself either way).
    public static func ext(url: URL, contentType: String?) -> String {
        let fromName = url.pathExtension.lowercased()
        if ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts"].contains(fromName) { return fromName }
        let t = (contentType ?? "").lowercased()
        if t.contains("mp4") { return "mp4" }
        if t.contains("webm") { return "webm" }
        if t.contains("quicktime") { return "mov" }
        return "mkv"
    }
}

/// "700 MB", "1.5 GB" (Western digits, binary units as iOS storage shows them).
public enum ByteSize {
    public static func text(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb < 1024 { return "\(Int(mb.rounded())) MB" }
        let gb = mb / 1024
        return String(format: "%.1f GB", gb)
    }
}
