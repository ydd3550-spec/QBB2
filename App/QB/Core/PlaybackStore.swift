import SwiftUI
import UIKit
import QBKit

/// Shared playback pieces: saved positions and the add-on client.
enum PlaybackServices {
    /// QBB2-24: the watching profile's positions (the default profile keeps QBB2/resume.json); ProfileManager
    /// repoints it on a switch.
    static let resume = ResumeStore(file: ProfileLocation.shared.url(.resume))
    static let addonClient = AddonClient()

    /// "34:10" or "1:02:05", Western digits.
    static func clock(_ seconds: Double) -> String {
        // QBB2-69: never Int(NaN/inf) or past Int's range.
        let s = max(0, Int(seconds.isFinite ? min(max(seconds, 0), 1e7) : 0))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// His add-ons (only what he added himself; the app ships none). Saved on the phone.
@MainActor
final class AddonsStore: ObservableObject {
    @Published private(set) var list: AddonList
    /// The app's one store (for work that runs outside a view, like saving a download's subtitle).
    static weak var current: AddonsStore?
    /// Audit fix 4: a protected file (no longer UserDefaults: the links can carry his debrid key), moved once.
    private let storage: AddonListStorage?
    private let writer: OrderedFileWriter?

    init() {
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            .map { AddonListStorage.appFile(appSupport: $0) }
        storage = file.map { AddonListStorage(file: $0) }
        writer = file.map { OrderedFileWriter(url: $0, label: "qb.addons") }
        list = storage?.load().list ?? AddonList()
        AddonsStore.current = self
    }

    var items: [InstalledAddon] { list.items }
    var enabled: [InstalledAddon] { list.enabled }

    /// Reads the link and adds the add-on, whatever it offers (streams, lists, subtitles). The same add-on again only
    /// refreshes the one he has. False only when the link does not open as an add-on at all (the button says so
    /// quietly inside itself; nothing else changes).
    func install(_ text: String) async -> Bool {
        guard let addon = try? await PlaybackServices.addonClient.install(text) else { return false }
        var copy = list
        copy.add(addon)
        list = copy
        save()
        return true
    }

    func remove(_ id: String) {
        list.remove(id)
        save()
    }

    /// QBB2-16: add-ons whose manifest could not be read by the last "حدّث الإضافات" (they keep the old one).
    @Published private(set) var refreshFailed: Set<String> = []

    /// QBB2-16: every add-on's manifest read again from its own link, all at once (after he reconfigured one on its
    /// site, for example). Order and on/off stay. Then the add-on rows on Home ask their lists again. Returns how
    /// many could not be read.
    func refreshAll() async -> Int {
        let items = list.items
        let client = PlaybackServices.addonClient
        let fresh = await withTaskGroup(of: (URL, AddonManifest?).self) { group -> [URL: AddonManifest] in
            for a in items {
                group.addTask { (a.manifestURL, try? await client.install(a.manifestURL.absoluteString).manifest) }
            }
            var out: [URL: AddonManifest] = [:]
            for await (u, m) in group { if let m { out[u] = m } }
            return out
        }
        let result = list.refreshed(fresh)
        list = result.list
        refreshFailed = result.failed
        save()
        AddonCatalogCache.lists.removeAll()
        AddonCatalogCache.refreshedAt = Date()
        AddonCatalogCache.generation += 1
        return result.failed.count
    }

    /// Cinemeta and OpenSubtitles v3 (lists and subtitles only, never a playback source) are added once on the
    /// first launch, in the background; if he removes them they stay removed (item 32).
    func installBuiltInsOnce() async {
        let flag = "addons.builtIns.v1"
        guard !UserDefaults.standard.bool(forKey: flag), !Services.uiTest else { return }
        for e in SuggestedAddons.builtIns where !SuggestedAddons.isInstalled(e, in: list.items) {
            guard let addon = try? await PlaybackServices.addonClient.install(e.manifest.absoluteString) else { return }
            var copy = list
            copy.add(addon)
            list = copy
            save()
        }
        UserDefaults.standard.set(true, forKey: flag)
    }

    /// One suggested add-on, from the suggestions on the sources page.
    func install(_ e: SuggestedAddons.Entry) async -> Bool {
        await install(e.manifest.absoluteString)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        list.setEnabled(id, on)
        save()
    }

    func removeAll() {
        list = AddonList()
        writer?.flush()
        storage?.clear()
    }

    /// Written off the main thread, in order, with the file's protection (AddonListStorage.write).
    private func save() {
        guard let storage, let writer else { return }
        let snapshot = list
        let file = storage.file
        writer.write(protected: snapshot, to: file)
    }

    /// Catalog rows from the add-ons that are on (lists that need nothing typed), in the order he added them.
    var catalogRows: [(addon: InstalledAddon, catalog: AddonCatalog)] {
        enabled.flatMap { a in a.manifest.rowCatalogs.map { (addon: a, catalog: $0) } }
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
