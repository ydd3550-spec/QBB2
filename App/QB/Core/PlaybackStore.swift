import SwiftUI
import UIKit
import QBKit

/// Shared playback pieces: saved positions and the add-on client.
enum PlaybackServices {
    static let resume: ResumeStore = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return ResumeStore(file: dir?.appendingPathComponent("QBB2/resume.json"))
    }()
    static let addonClient = AddonClient()

    /// "34:10" or "1:02:05", Western digits.
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// His add-ons (only what he added himself; the app ships none). Saved on the phone.
@MainActor
final class AddonsStore: ObservableObject {
    @Published private(set) var list: AddonList
    private static let key = "addons.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(AddonList.self, from: data) {
            list = saved
        } else {
            list = AddonList()
        }
    }

    var items: [InstalledAddon] { list.items }
    var enabled: [InstalledAddon] { list.enabled }

    /// Reads the link and adds the add-on. Throws AddonError for a message inside the field.
    func install(_ text: String) async throws {
        let addon = try await PlaybackServices.addonClient.install(text)
        var copy = list
        try copy.add(addon)
        list = copy
        save()
    }

    func remove(_ id: String) {
        list.remove(id)
        save()
    }

    func setEnabled(_ id: String, _ on: Bool) {
        list.setEnabled(id, on)
        save()
    }

    func removeAll() {
        list = AddonList()
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Simple words for an add-on error.
    static func message(_ error: Error) -> String {
        switch error as? AddonError {
        case .some(.badLink): L("هذا مو رابط إضافة. انسخ الرابط كامل وجرّب")
        case .some(.unreachable): L("الرابط ما رد. تأكد من الإنترنت أو من الرابط")
        case .some(.notManifest): L("الرابط شغال بس مو إضافة تشغيل")
        case .some(.noStreams): L("هذه الإضافة ما فيها تشغيل، فيها قوائم أو ترجمة بس")
        case .some(.duplicate): L("هذه الإضافة موجودة عندك")
        case .none: L("صار خطأ، جرّب مرة ثانية")
        }
    }
}

/// Portrait everywhere; the player turns the screen to landscape while the film is on screen.
@MainActor
enum Orientation {
    static func set(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.orientationLock = mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for w in scene.windows {
            w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            var vc = w.rootViewController?.presentedViewController
            while let p = vc {
                p.setNeedsUpdateOfSupportedInterfaceOrientations()
                vc = p.presentedViewController
            }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
