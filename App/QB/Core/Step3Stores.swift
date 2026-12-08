import SwiftUI
import UIKit
import QBKit

// QBB2-9: what he watched (صندوقي), his subtitle look and language, and his downloads. All kept on the phone
// (accounts and syncing come later).

private enum Folder {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("QBB2", isDirectory: true)
    }()
}

// MARK: - Watch history

/// متابعة المشاهدة and شاهدته مؤخرًا. Saved as a small JSON file, written a moment after a change (and at once
/// when the player closes), never on every tick.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var history = WatchHistory()
    /// QBB2-24: the watching profile's file (the default profile keeps QBB2/history.json).
    private var file = ProfileLocation.shared.url(.history) ?? Folder.root.appendingPathComponent("history.json")
    private var pendingSave: Task<Void, Never>?
    /// QBB2-13: a change waits in the 4 s debounce (not asked of the writer yet).
    private var unsaved = false

    private init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(WatchHistory.self, from: data) {
            history = saved
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { HistoryStore.shared.flushToDisk() }
        }
    }

    func record(_ item: MediaItem, season: Int?, episode: Int?, episodeName: String?, position: Double, duration: Double, flush: Bool) {
        var h = history
        h.record(item, season: season, episode: episode, episodeName: episodeName, position: position, duration: duration)
        if h != history { history = h }
        save(now: flush)
        ExtrasStore.shared.watchTime(item, season: season, episode: episode, position: position)   // QBB2-27 (item 70)
    }

    func isWatched(_ item: MediaItem) -> Bool { history.isWatched(item) }

    func toggleWatched(_ item: MediaItem) {
        var h = history
        if h.isWatched(item) { h.unmarkWatched(item) } else { h.markWatched(item) }
        history = h
        save(now: true)
    }

    // QBB2-27 (item 69): episode marks, a whole season at once, and its undo.
    func isWatched(key: PlaybackKey) -> Bool { history.isWatched(key: key) }

    /// Marks the episodes and returns the history as it was before, for the undo.
    func markEpisodes(_ item: MediaItem, season: Int, episodes: [Episode]) -> WatchHistory {
        let before = history
        var h = history
        h.markEpisodes(item, season: season, episodes: episodes.map { (number: $0.number, name: Optional($0.name)) })
        history = h
        save(now: true)
        return before
    }

    func restore(_ snapshot: WatchHistory) {
        var h = history
        h.restore(snapshot)
        history = h
        save(now: true)
    }

    func remove(_ item: MediaItem) {
        var h = history
        h.remove(item)
        history = h
        save(now: true)
    }

    /// Clears what he watched and every saved position.
    func clear() {
        history = WatchHistory()
        PlaybackServices.resume.removeAll()
        save(now: true)
    }

    /// Written off the main thread, strictly in order (a tap on شاهدته or × never waits for the disk).
    private lazy var writer = OrderedFileWriter(url: file, label: "qb.history")

    /// QBB2-24: reads a saved history (any thread).
    nonisolated static func read(_ file: URL) -> WatchHistory? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WatchHistory.self, from: data)
    }

    /// QBB2-24: another profile's history, already read off the main thread. What waited for the disk is written
    /// to the old file first.
    func adopt(file newFile: URL, history newHistory: WatchHistory?) {
        flushToDisk()
        file = newFile
        writer = OrderedFileWriter(url: newFile, label: "qb.history")
        let h = newHistory ?? WatchHistory()
        if h != history { history = h }
    }

    private func save(now: Bool) {
        pendingSave?.cancel()
        let snapshot = history
        let w = writer
        let write = { if let data = try? JSONEncoder().encode(snapshot) { w.write(data) } }
        if now {
            unsaved = false
            write()
        } else {
            unsaved = true
            pendingSave = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.unsaved = false
                write()
            }
        }
    }

    /// Everything asked for is on disk (app going to the background). QBB2-13: a save still waiting in its 4 s
    /// debounce is written now too (before, it was lost when the app was suspended and then closed).
    func flushToDisk() {
        if unsaved { save(now: true) }   // also cancels the waiting one
        writer.flush()
    }
}

// MARK: - Subtitle look and language

@MainActor
final class SubtitlePrefs: ObservableObject {
    static let shared = SubtitlePrefs()
    private static let key = "subtitles.v1"

    @Published var settings: SubtitleSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(SubtitleSettings.self, from: data) {
            settings = s
        } else {
            settings = SubtitleSettings()
        }
    }

    /// QBB2-24: the watching profile's subtitle look and language (its key was swapped in by ProfileManager).
    func reload() {
        var s = SubtitleSettings()
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(SubtitleSettings.self, from: data) {
            s = saved
        }
        if s != settings { settings = s }
    }

    func reset() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        settings = SubtitleSettings()
    }
}

// MARK: - Downloads
// DownloadManager lives in Features/Downloads/DownloadManager.swift (QBB2-10: background downloads that
// continue, retry and survive a relaunch).
