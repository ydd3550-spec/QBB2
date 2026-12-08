import Combine
import SwiftUI
import UIKit
import UserNotifications
import QBKit

// QBB2-25: what the downloads do by themselves - his switches (Wi-Fi only, smart download, Arabic subtitle), holding
// on low battery or cellular, the notice when a big download ends, smart download of the next episodes, and the
// sweep of stream pieces a crash left behind.

/// His download switches, kept on the phone.
@MainActor
final class DownloadPrefs: ObservableObject {
    static let shared = DownloadPrefs()
    private let d = UserDefaults.standard

    /// Downloads only over Wi-Fi (held on cellular, continued on Wi-Fi). Off by default (as before).
    @Published var wifiOnly: Bool { didSet { d.set(wifiOnly, forKey: "downloads.wifiOnly"); DownloadAutomation.shared.evaluate() } }
    /// تنزيل ذكي: the next 2 episodes of a series he is watching come by themselves, finished ones go. Opt-in.
    @Published var smart: Bool { didSet { d.set(smart, forKey: "downloads.smart"); if smart { DownloadAutomation.shared.smartPass() } } }
    /// The best-matching Arabic subtitle comes with each download when he picked none. On by default.
    @Published var autoArabic: Bool { didSet { d.set(autoArabic, forKey: "downloads.autoArabic") } }

    private init() {
        wifiOnly = d.bool(forKey: "downloads.wifiOnly")
        smart = d.bool(forKey: "downloads.smart")
        autoArabic = d.object(forKey: "downloads.autoArabic") as? Bool ?? true
    }
}

@MainActor
final class DownloadAutomation: ObservableObject {
    static let shared = DownloadAutomation()

    /// Why downloads are held now (shown on the downloads page), nil when they may run.
    @Published private(set) var hold: DownloadHold?
    /// Ids held by us (continued when the reason goes); his own pauses are never continued.
    private var held: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "downloads.held") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "downloads.held") }
    }
    /// Ids smart download started (only these are ever deleted by it).
    private(set) var smartIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "downloads.smartIDs") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "downloads.smartIDs") }
    }
    private var started = false
    private var bag: Set<AnyCancellable> = []
    private var smartTask: Task<Void, Never>?

    // MARK: start

    /// Called once by DownloadManager after it is made.
    func start() {
        guard !started else { return }
        started = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        let c = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification,
                     UIApplication.willEnterForegroundNotification] {
            c.publisher(for: name).receive(on: RunLoop.main).sink { _ in MainActor.assumeIsolated { DownloadAutomation.shared.evaluate() } }.store(in: &bag)
        }
        NetPath.shared.$online.combineLatest(NetPath.shared.$cellular)
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { DownloadAutomation.shared.evaluate() } }
            .store(in: &bag)
        // A download that starts while held is held at once.
        DownloadManager.shared.$list
            .map { Set($0.items.filter { $0.state == .downloading || $0.state == .finding }.map(\.id)) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { DownloadAutomation.shared.evaluate() } }
            .store(in: &bag)
        // Smart download looks again a little after what he watches changes.
        HistoryStore.shared.$history
            .debounce(for: .seconds(4), scheduler: RunLoop.main)
            .sink { _ in MainActor.assumeIsolated { DownloadAutomation.shared.smartPass() } }
            .store(in: &bag)
        sweepTemp()
        evaluate()
    }

    // MARK: battery and cellular

    func evaluate() {
        guard started else { return }
        let dev = UIDevice.current
        let net = NetPath.shared
        let reason = DownloadHold.reason(battery: dev.batteryLevel, unplugged: dev.batteryState == .unplugged,
                                         wifiOnly: DownloadPrefs.shared.wifiOnly, online: net.online, cellular: net.cellular)
        if hold != reason { hold = reason }
        let m = DownloadManager.shared
        if reason != nil {
            var h = held
            // A link search is cheap; its download is held when it starts.
            for r in m.list.items where r.state == .downloading {
                h.insert(r.id)
                m.pause(r.id)
            }
            if h != held { held = h }
        } else if !held.isEmpty {
            let ids = held
            held = []
            for id in ids where m.list.record(id)?.state == .paused { m.resume(id) }
        }
    }

    // MARK: notice

    /// At his first download: the system asks once whether QB may tell him when a big one ends.
    func askNoticeOnce() {
        guard !Services.uiTest, !UserDefaults.standard.bool(forKey: "downloads.noticeAsked") else { return }
        UserDefaults.standard.set(true, forKey: "downloads.noticeAsked")
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// A download ended: a big one gets a notice (shown by the system only while QB is not in front).
    func finished(_ r: DownloadList.Record) {
        guard DownloadNotice.worthNotice(bytes: r.written), !Services.uiTest else { return }
        let content = UNMutableNotificationContent()
        content.title = L("اكتمل التنزيل")
        var body = r.item.title
        if let s = r.season, let e = r.episode { body += " · " + L("م%@ ح%@", "\(s)", "\(e)") }
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: "download.\(r.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    // MARK: smart download

    func smartPass() {
        guard started, !Services.uiTest, DownloadPrefs.shared.smart, smartTask == nil, let app = AppState.current else { return }
        let m = DownloadManager.shared
        let history = HistoryStore.shared.history
        // Finished smart copies go first.
        let done = SmartDownloads.finished(m.list, smartIDs: smartIDs) { key in
            history.entries.first { $0.key == key }?.finished ?? false
        }
        for id in done { m.remove(id) }
        if !done.isEmpty { smartIDs = smartIDs.subtracting(done) }
        // New ones only on Wi-Fi, online, not held.
        let net = NetPath.shared
        // Never while a film plays (its stream keeps the bandwidth).
        guard hold == nil, net.online, !net.cellular, !net.lowData, app.playback == nil, !app.addons.enabled.isEmpty else { return }
        let recent = Date().addingTimeInterval(-14 * 86_400)
        let watching = history.entries
            .filter { $0.item.kind == .tv && $0.season != nil && $0.episode != nil && $0.updated > recent }
            .sorted { $0.updated > $1.updated }
        var seen = Set<Int>()
        let series = watching.filter { seen.insert($0.item.tmdbID).inserted }.prefix(2)
        guard !series.isEmpty else { return }
        let tmdb = app.tmdb
        let addons = app.addons.enabled
        smartTask = Task { [weak self] in
            defer { self?.smartTask = nil }
            for entry in series {
                // The two after the episode he is on (finished or not).
                guard let s = entry.season, let e = entry.episode else { continue }
                let wanted = await Self.nextAired(item: entry.item, season: s, episode: e, tmdb: tmdb)
                for (ep, name) in wanted {
                    guard let self, DownloadPrefs.shared.smart, self.hold == nil else { return }
                    let key = PlaybackKey(tmdbID: entry.item.tmdbID, kind: .tv, season: ep.season, episode: ep.episode)
                    guard DownloadManager.shared.record(for: key) == nil else { continue }
                    self.smartIDs.insert(key.id)
                    DownloadManager.shared.start(item: entry.item, season: ep.season, episode: ep.episode, episodeName: name,
                                                 addons: addons, tmdb: tmdb) { }
                }
            }
        }
    }

    /// The next 2 aired episodes after (season, episode), with their names.
    private static func nextAired(item: MediaItem, season: Int, episode: Int, tmdb: TMDBClient) async -> [(SmartDownloads.EpisodeRef, String?)] {
        var counts: [Int: Int] = [:]
        var names: [Int: [Int: String]] = [:]
        for n in [season, season + 1] {
            guard let eps = try? await tmdb.episodes(item.tmdbID, n, maxAge: Services.Age.details) else { continue }
            let aired = eps.filter { ep in Format.date(ep.airDate).map { $0 <= Date() } ?? false }
            if !aired.isEmpty { counts[n] = aired.map(\.number).max() ?? 0 }
            names[n] = Dictionary(aired.map { ($0.number, $0.name) }, uniquingKeysWith: { a, _ in a })
        }
        return SmartDownloads.next(after: season, episode, seasons: counts).map { ($0, names[$0.season]?[$0.episode]) }
    }

    // MARK: temp sweep

    /// Stream pieces a crash or a kill left in the temporary folder (StreamCache deletes its own when a film
    /// closes). Only folders untouched for 12 hours go, so an open stream's folder is never touched.
    private func sweepTemp() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            let names = (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? []
            let old = Date().addingTimeInterval(-12 * 3600)
            for name in TempSweep.stale(names, open: []) {
                let url = tmp.appendingPathComponent(name)
                let mod = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? Date()
                if mod < old { try? fm.removeItem(at: url) }
            }
        }
    }
}
