import Foundation

/// The one owner of source decisions for a playback session. Every source change goes through it, so two switches
/// can never run at once. While the preparing screen is up any check may switch; once the film is shown, only a
/// total failure may (the player then swaps to the next source at the same second).
public final class SourceSwitchLock: @unchecked Sendable {
    public enum Reason: Sendable {
        /// Trying the next candidate on the preparing screen.
        case preparing
        /// The file's audio is not the original language (decided on the preparing screen).
        case languageMismatch
        /// The first frame took too long (preparing screen only).
        case slowStart
        /// Playback died after the reveal.
        case totalFailure
        /// He picked a source himself (the sources panel). Always his call, also after the reveal.
        case userChoice
    }

    public struct Token: Hashable, Sendable {
        let value: UInt64
    }

    private let lock = NSLock()
    private var session: UInt64 = 0
    private var revealed = false
    private var switching = false

    public init() {}

    /// Starts a new session; any older token stops counting.
    public func begin() -> Token {
        lock.lock(); defer { lock.unlock() }
        session &+= 1
        revealed = false
        switching = false
        return Token(value: session)
    }

    /// True when this caller now owns the one running switch.
    public func beginSwitch(_ t: Token, _ reason: Reason) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard t.value == session, !switching else { return false }
        if revealed && reason != .totalFailure && reason != .userChoice { return false }
        switching = true
        return true
    }

    public func endSwitch(_ t: Token) {
        lock.lock(); defer { lock.unlock() }
        if t.value == session { switching = false }
    }

    /// The film is on screen: from now on only a total failure may change the source.
    public func reveal(_ t: Token) {
        lock.lock(); defer { lock.unlock() }
        if t.value == session { revealed = true }
    }

    public func isRevealed(_ t: Token) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return t.value == session && revealed
    }
}

/// What a saved position belongs to: the title (and episode), never the stream link, so any source resumes.
public struct PlaybackKey: Hashable, Codable, Sendable {
    public let tmdbID: Int
    public let kind: MediaKind
    public let season: Int?
    public let episode: Int?

    public init(tmdbID: Int, kind: MediaKind, season: Int? = nil, episode: Int? = nil) {
        self.tmdbID = tmdbID; self.kind = kind; self.season = season; self.episode = episode
    }

    public var id: String {
        if kind == .tv, let season, let episode { return "tv-\(tmdbID)-s\(season)e\(episode)" }
        return "\(kind.rawValue)-\(tmdbID)"
    }
}

/// Positions saved on the phone. Under 10 s starts from the beginning; the credits (ResumePolicy) count as watched; a save older than
/// the one kept never replaces it.
public final class ResumeStore: @unchecked Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public let key: PlaybackKey
        public let position: Double
        public let duration: Double
        public let updated: Date
        public var finished: Bool { ResumePolicy.finished(position: position, duration: duration) }
    }

    public static let minimum: Double = ResumePolicy.minimum
    /// QBB2-24: var so a profile switch can point the store at that profile's file (read under `lock`).
    private var file: URL?
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Entry].self, from: data) {
            for e in list { entries[e.key.id] = e }
        }
    }

    public func save(_ key: PlaybackKey, position: Double, duration: Double, at date: Date = Date()) {
        guard position.isFinite, duration.isFinite, position >= 0 else { return }
        lock.lock()
        if let old = entries[key.id], old.updated > date { lock.unlock(); return }
        entries[key.id] = Entry(key: key, position: position, duration: duration, updated: date)
        lock.unlock()
    }

    /// Seconds to start from, nil for the beginning.
    public func resume(_ key: PlaybackKey) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let e = entries[key.id] else { return nil }
        return ResumePolicy.start(position: e.position, duration: e.duration)
    }

    public func entry(_ key: PlaybackKey) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return entries[key.id]
    }

    public func isFinished(_ key: PlaybackKey) -> Bool {
        entry(key)?.finished ?? false
    }

    /// The episode of this series he played last.
    public func lastEpisode(tvID: Int) -> PlaybackKey? {
        lock.lock(); defer { lock.unlock() }
        return entries.values.filter { $0.key.kind == .tv && $0.key.tmdbID == tvID && $0.key.episode != nil }
            .max { $0.updated < $1.updated }?.key
    }

    public func removeAll() {
        lock.lock()
        entries = [:]
        lock.unlock()
        flush()
    }

    /// QBB2-24 (profiles): writes the current positions to the current file, then reads `newFile` (another
    /// profile's positions). Nothing is lost: the old file is complete on disk before the switch.
    public func repoint(to newFile: URL?) {
        flush()
        var loaded: [String: Entry] = [:]
        if let newFile, let data = try? Data(contentsOf: newFile), let list = try? JSONDecoder().decode([Entry].self, from: data) {
            for e in list { loaded[e.key.id] = e }
        }
        lock.lock()
        file = newFile
        entries = loaded
        lock.unlock()
    }

    /// Writes to disk (atomic), called on pause, on leaving the player and every few seconds while playing.
    public func flush() {
        lock.lock()
        let list = Array(entries.values)
        let file = self.file
        lock.unlock()
        guard let file, let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
