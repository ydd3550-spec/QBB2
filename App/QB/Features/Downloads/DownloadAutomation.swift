import Combine
import SwiftUI
import UIKit
import UserNotifications
import QBKit

// QBB2-25: what the downloads do by themselves - holding on low battery, the notice when a big download ends, and the
// sweep of stream pieces a crash left behind. QBB2-49: the Wi-Fi only, smart download and Arabic subtitle switches
// are gone (with what they did); the downloads page is the list only.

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
    private var started = false
    private var bag: Set<AnyCancellable> = []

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
        // QBB2-49: the old switches' saved values are cleared (they no longer do anything).
        for key in ["downloads.wifiOnly", "downloads.smart", "downloads.autoArabic", "downloads.smartIDs"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        sweepTemp()
        evaluate()
    }

    // MARK: battery and cellular

    func evaluate() {
        guard started else { return }
        let dev = UIDevice.current
        let net = NetPath.shared
        let reason = DownloadHold.reason(battery: dev.batteryLevel, unplugged: dev.batteryState == .unplugged,
                                         wifiOnly: false, online: net.online, cellular: net.cellular)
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
