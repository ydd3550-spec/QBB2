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
        /// He paused it (QBB2-10): a tap continues from the same byte when the host allows it.
        case paused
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
        /// The link he picked (QBB2-10), kept so a pause or a cut-off continues from the same file.
        public var source: URL? = nil
        /// Headers that link needs (from its add-on).
        public var sourceHeaders: [String: String]? = nil
        /// "1080p · 2.1 GB · HdHub" shown under the title.
        public var sourceLabel: String? = nil
        /// Where the download can continue from (the system's resume data, saved beside the downloads).
        public var resumeFileName: String? = nil
        /// Automatic tries used since the download (or his last tap) started (QBB2-10 reliability). nil = none.
        public var attempts: Int? = nil
        /// QBB2-16: the subtitle files he picked in the download sheet, each its own file (nil in records saved before).
        public var subtitleFiles: [SavedSubtitle]? = nil
        /// QBB2-46: why it stopped (shown on its row); nil while it runs or when nothing is known.
        public var problem: DownloadProblem? = nil

        /// Every subtitle saved with it: the one older versions saved, then his picks.
        public var allSubtitles: [SavedSubtitle] {
            var out: [SavedSubtitle] = []
            if let f = subtitleFileName { out.append(SavedSubtitle(fileName: f, language: subtitleLanguage ?? "", label: nil)) }
            for s in subtitleFiles ?? [] where !out.contains(where: { $0.fileName == s.fileName }) { out.append(s) }
            return out
        }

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
        update(id) { $0.state = .downloading; $0.fileName = fileName; $0.written = 0; $0.total = 0; $0.problem = nil }
    }

    /// Progress from the running file. It only moves forward (a late or repeated reading never pulls the bar back);
    /// a size the host did not give (no Content-Length) keeps the one known before, else 0 (bytes only, no percent).
    /// `restart` is for the one honest step back: the host would not continue, so the file starts at byte 0 again.
    public mutating func progress(_ id: String, written: Int64, total: Int64, restart: Bool = false) {
        update(id) {
            let w = max(written, 0)
            $0.written = restart ? w : max($0.written, w)
            if total > 0 { $0.total = total } else if restart { $0.total = 0 }
            if $0.total > 0, $0.written > $0.total { $0.total = $0.written }
        }
    }

    /// One more automatic try used; returns how many now.
    @discardableResult
    public mutating func tried(_ id: String) -> Int {
        var n = 0
        update(id) { n = ($0.attempts ?? 0) + 1; $0.attempts = n }
        return n
    }

    /// He tapped (start, retry, continue): the automatic tries count from zero again.
    public mutating func resetAttempts(_ id: String) {
        update(id) { $0.attempts = nil }
    }

    /// Where the download continues from (or nil: from the first byte), without changing its state.
    public mutating func setResume(_ id: String, file: String?) {
        update(id) { $0.resumeFileName = file }
    }

    /// QBB2-16: one more subtitle file saved with this download.
    public mutating func addSubtitle(_ id: String, _ s: SavedSubtitle) {
        update(id) { r in
            var list = r.subtitleFiles ?? []
            if let i = list.firstIndex(where: { $0.fileName == s.fileName }) { list[i] = s } else { list.append(s) }
            r.subtitleFiles = list
        }
    }

    public mutating func subtitle(_ id: String, fileName: String, language: String?) {
        update(id) { $0.subtitleFileName = fileName; $0.subtitleLanguage = language }
    }

    public mutating func finish(_ id: String, bytes: Int64, fileName: String? = nil) {
        update(id) {
            $0.state = .done; $0.written = bytes; $0.total = bytes; $0.attempts = nil; $0.resumeFileName = nil
            $0.problem = nil
            if let fileName { $0.fileName = fileName }
        }
    }

    /// QBB2-13: a try that is no longer the current one reported its file saved (the system finished it while the
    /// app was closed, or just before a pause). The file is there and checked: the record is done, never downloaded
    /// again. Returns true when the record changed (false: no record, or already done).
    @discardableResult
    public mutating func lateSaved(_ id: String, bytes: Int64, fileName: String) -> Bool {
        guard let r = record(id), r.state != .done, bytes > 0 else { return false }
        finish(id, bytes: bytes, fileName: fileName)
        return true
    }

    /// Stopped; `problem` says why on its row (QBB2-46).
    public mutating func stop(_ id: String, problem: DownloadProblem? = nil) {
        update(id) { $0.state = .stopped; $0.problem = problem }
    }

    /// QBB2-46: looking for a fresh link for the same file; the bytes so far stay on screen until it is found.
    public mutating func refinding(_ id: String) {
        update(id) { $0.state = .finding; $0.problem = nil }
    }

    /// He picked this link (before the download starts).
    public mutating func choose(_ id: String, source: URL, headers: [String: String], label: String?) {
        update(id) { $0.source = source; $0.sourceHeaders = headers.isEmpty ? nil : headers; $0.sourceLabel = label }
    }

    /// Paused by him; `resumeFile` is where it continues from (nil: it starts again from the first byte).
    public mutating func pause(_ id: String, resumeFile: String?) {
        update(id) { $0.state = .paused; $0.resumeFileName = resumeFile; $0.problem = nil }
    }

    /// Continues a paused or cut-off download (the bytes so far stay counted until the file reports again).
    public mutating func resume(_ id: String) {
        update(id) { $0.state = .downloading; $0.problem = nil }
    }

    public mutating func clearResume(_ id: String) {
        update(id) { $0.resumeFileName = nil }
    }

    public mutating func restart(_ id: String) {
        update(id) { $0.state = .finding; $0.written = 0; $0.total = 0; $0.problem = nil }
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func removeAll() { items = [] }

    /// After a relaunch nothing is downloading any more: one that can continue shows as paused, the rest as stopped.
    public mutating func resetUnfinished() {
        for i in items.indices where items[i].state == .finding || items[i].state == .downloading {
            items[i].state = items[i].resumeFileName != nil ? .paused : .stopped
        }
    }

    /// After a relaunch (QBB2-10): `live` are the ids the system is still downloading in the background; they stay
    /// downloading. A download that was running when the app closed and can go on (saved resume point, or the link
    /// he picked) is returned so the app continues it by itself; it shows as downloading meanwhile. One still
    /// looking for a link, or with nothing to go on from, shows as stopped (one tap starts it again). Paused ones
    /// stay paused: he paused them.
    public mutating func reconcile(live: Set<String>) -> [String] {
        var again: [String] = []
        for i in items.indices {
            let r = items[i]
            if live.contains(r.id) {
                if r.state != .paused { items[i].state = .downloading }
                continue
            }
            switch r.state {
            case .downloading, .finding:
                if r.resumeFileName != nil || r.source != nil {
                    items[i].state = .downloading
                    again.append(r.id)
                } else {
                    items[i].state = .stopped
                }
            case .done, .paused, .stopped:
                break
            }
        }
        return again
    }

    /// Downloads running now (the ring turns), paused, or stopped: the ones not finished.
    public var unfinished: [Record] { items.filter { $0.state != .done } }

    private mutating func update(_ id: String, _ change: (inout Record) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }
}

/// QBB2-13: one number per try of a download, so a timer left from an older try (download ids are the same for the
/// same film) can tell it is no longer the current one and does nothing.
public struct AttemptTokens: Sendable {
    private var current: [String: Int] = [:]
    private var counter = 0

    public init() {}

    /// A new try starts: its token (any older token of that id stops being current).
    public mutating func next(_ id: String) -> Int {
        counter += 1
        current[id] = counter
        return counter
    }

    /// The try ended (removed, paused): no token of that id is current any more.
    public mutating func end(_ id: String) { current[id] = nil }

    public func isCurrent(_ id: String, _ token: Int) -> Bool { current[id] == token }
}

public enum DownloadFile {
    /// File extension for the finished file, from what the host answered: the file name it suggested, the final
    /// link after redirects, the content type, then the link he picked. Matroska when nothing says.
    public static func ext(suggested: String?, finalURL: URL?, contentType: String?, original: URL?) -> String {
        let known = ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts"]
        if let s = suggested?.split(separator: ".").last.map({ String($0).lowercased() }), known.contains(s),
           suggested?.contains(".") == true { return s }
        if let u = finalURL, known.contains(u.pathExtension.lowercased()) { return u.pathExtension.lowercased() }
        let t = (contentType ?? "").lowercased()
        if t.contains("mp4") || t.contains("m4v") { return "mp4" }
        if t.contains("webm") { return "webm" }
        if t.contains("quicktime") { return "mov" }
        if t.contains("matroska") { return "mkv" }
        if t.contains("mp2t") { return "ts" }
        if let o = original, known.contains(o.pathExtension.lowercased()) { return o.pathExtension.lowercased() }
        return "mkv"
    }

    /// True when the first bytes of a saved file are a web page or JSON (an error or "click to download" page the
    /// host sent with a video-looking answer), not a film.
    public static func looksLikeWebPage(_ head: Data) -> Bool {
        let text = String(decoding: head.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        return t.hasPrefix("<!doctype") || t.hasPrefix("<html") || t.hasPrefix("<?xml") || t.hasPrefix("<head")
            || (t.hasPrefix("{") && t.contains("\"")) || t.hasPrefix("<!--")
    }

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

/// QBB2-16: one subtitle file kept beside a download.
public struct SavedSubtitle: Codable, Hashable, Sendable {
    public let fileName: String
    /// ISO 639-1 when known.
    public let language: String
    /// Where it came from ("SubSource", an add-on's name).
    public let label: String?

    public init(fileName: String, language: String, label: String?) {
        self.fileName = fileName; self.language = language; self.label = label
    }
}
