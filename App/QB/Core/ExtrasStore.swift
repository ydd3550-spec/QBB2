import SwiftUI
import UIKit
import QBKit

// QBB2-27 (library46): the extras' own store - smart collections, yesterday's trending list, watch time, the annual
// goal, moment bookmarks and what is already on Trakt. One JSON file under Application Support/QBB2/extras/, kept
// apart from history.json and the rest, so nothing here can damage what he watched.

/// The one place the extras' files live. The default profile keeps Application Support/QBB2/extras/; any other
/// profile (QBB2-24) has its own Application Support/QBB2/profiles/<id>/extras/.
enum ExtrasFolder {
    static var root: URL { root(for: ProfileLocation.shared.activeID) }

    static func root(for id: String) -> URL {
        let base = ProfileLocation.shared.appSupport ?? URL(fileURLWithPath: NSTemporaryDirectory())
        if id == ProfileBook.mainID {
            return base.appendingPathComponent("QBB2", isDirectory: true).appendingPathComponent("extras", isDirectory: true)
        }
        return ProfileStorage.folder(appSupport: base, id: id).appendingPathComponent("extras", isDirectory: true)
    }

    static func url(_ name: String) -> URL { root.appendingPathComponent(name) }
}

@MainActor
final class ExtrasStore: ObservableObject {
    static let shared = ExtrasStore()

    /// Everything but the watch time (data.watchTime is only the copy read at launch; use `watchLog`).
    @Published private(set) var data = LibraryExtrasData()
    /// Watch time changes every few seconds while a film plays, so it is kept outside `data`: no screen redraws for it.
    private(set) var watchLog = WatchTimeLog()
    private var writer = OrderedFileWriter(url: ExtrasFolder.url("extras.json"), label: "qb.extras")
    private var pendingSave: Task<Void, Never>?
    private var unsaved = false

    private init() {
        data = Self.read(ExtrasFolder.url("extras.json")) ?? LibraryExtrasData()
        watchLog = data.watchTime
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { ExtrasStore.shared.flush() }
        }
    }

    /// Changes the data and saves it a moment later (at once with `now`).
    func update(now: Bool = false, _ change: (inout LibraryExtrasData) -> Void) {
        var d = data
        change(&d)
        guard d != data else { return }
        data = d
        save(now: now)
    }

    /// Fed from HistoryStore.record (each saved position); written with the next save.
    func watchTime(_ item: MediaItem, season: Int?, episode: Int?, position: Double) {
        let key = PlaybackKey(tmdbID: item.tmdbID, kind: item.kind, season: season, episode: episode).id
        if watchLog.step(key: key, genreIDs: item.genreIDs, position: position) > 0 { save(now: false) }
    }

    private func save(now: Bool) {
        pendingSave?.cancel()
        var all = data
        all.watchTime = watchLog
        let snapshot = all
        let w = writer
        let write = { if let d = try? JSONEncoder().encode(snapshot) { w.write(d) } }
        if now {
            unsaved = false
            write()
        } else {
            unsaved = true
            pendingSave = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                self?.unsaved = false
                write()
            }
        }
    }

    private static func read(_ file: URL) -> LibraryExtrasData? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(LibraryExtrasData.self, from: d)
    }

    /// QBB2-28: a profile switch - what waited goes to the old profile's file, then the new profile's file is read
    /// (one small JSON). Called by ProfileManager.switchTo after ProfileLocation points at the new profile.
    func adoptCurrentProfile() {
        pendingSave?.cancel()
        pendingSave = nil
        if unsaved {
            var all = data
            all.watchTime = watchLog
            if let d = try? JSONEncoder().encode(all) { writer.write(d) }
            unsaved = false
        }
        writer.flush()
        let file = ExtrasFolder.url("extras.json")
        writer = OrderedFileWriter(url: file, label: "qb.extras")
        let fresh = Self.read(file) ?? LibraryExtrasData()
        watchLog = fresh.watchTime
        if fresh != data { data = fresh }
    }

    func flush() {
        if unsaved { save(now: true) }
        writer.flush()
    }
}
