import SwiftUI
import UIKit
import Security
import CryptoKit
import QBKit

// QBB2-24: profiles, on the phone only (no paid Apple account: no iCloud, App Groups, SharePlay or Handoff).
// The default profile ("الرئيسي") owns the app's existing files and settings where they already are; nothing is moved,
// copied or deleted when this build first opens. Other profiles live in Application Support/QBB2/profiles/<id>/
// and under "profile.<id>.<key>" settings keys. Logic and its tests: QBKit Profiles.swift.

/// Which profile's files the stores use. Thread-safe (the resume store can be first touched off the main thread);
/// read once from profiles.json before any store is made.
final class ProfileLocation: @unchecked Sendable {
    static let shared = ProfileLocation()

    let appSupport: URL?
    /// The book as it was on disk when the app opened.
    let initialBook: ProfileBook
    private let lock = NSLock()
    private var current: String

    private init() {
        appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        var book = ProfileBook()
        if let appSupport {
            let file = ProfileStorage.bookURL(appSupport: appSupport)
            if ProcessInfo.processInfo.arguments.contains("-QBUITestReset") {
                try? FileManager.default.removeItem(at: file)
            } else if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(ProfileBook.self, from: data) {
                book = saved
            }
        }
        initialBook = book
        current = book.activeID
    }

    var activeID: String {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { lock.lock(); current = newValue; lock.unlock() }
    }

    func url(_ f: ProfileStorage.File) -> URL? {
        appSupport.map { ProfileStorage.url(f, appSupport: $0, id: activeID) }
    }

    func url(_ f: ProfileStorage.File, id: String) -> URL? {
        appSupport.map { ProfileStorage.url(f, appSupport: $0, id: id) }
    }
}

/// The parent PIN: only a salted SHA-256 of it, only in the Keychain (this device, unlocked), never in settings.
/// Forgotten PIN: deleting the app is the reset (the Keychain outlives a delete on iOS, so a fresh install wipes
/// it on first launch - see `wipeIfFreshInstall`).
enum ParentPINStore {
    private static let service = "qb.parentpin"
    private static let account = "parent"
    private static let installedKey = "profiles.installed"

    private struct Stored: Codable { let salt: Data; let hash: Data }

    static func wipeIfFreshInstall() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: installedKey) else { return }
        remove()
        d.set(true, forKey: installedKey)
    }

    static var isSet: Bool { read() != nil }

    @discardableResult
    static func set(_ pin: String) -> Bool {
        guard ParentPIN.isValid(pin) else { return false }
        var salt = Data(count: 16)
        let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard ok == errSecSuccess, let data = try? JSONEncoder().encode(Stored(salt: salt, hash: hash(pin, salt))) else { return false }
        remove()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                kSecValueData as String: data]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func check(_ pin: String) -> Bool {
        guard let s = read() else { return true }
        return hash(pin, s.salt) == s.hash
    }

    static func remove() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    private static func read() -> Stored? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    private static func hash(_ pin: String, _ salt: Data) -> Data {
        Data(SHA256.hash(data: salt + Data(pin.utf8)))
    }
}

extension QBProfile {
    /// The default profile's untouched name follows the app language ("الرئيسي" / "Main").
    var shownName: String { isMain && name == "الرئيسي" ? L("الرئيسي") : name }
}

/// Avatar colours (a profile picks one; the app's own colours are untouched).
enum AvatarPalette {
    static let colors: [Color] = [
        Theme.red,
        Color(red: 0.20, green: 0.48, blue: 0.95),
        Color(red: 0.18, green: 0.70, blue: 0.42),
        Color(red: 0.98, green: 0.66, blue: 0.10),
        Color(red: 0.62, green: 0.36, blue: 0.92),
        Color(red: 0.10, green: 0.72, blue: 0.80)
    ]
    static let emojis = ["😀", "😎", "🦁", "🐼", "🦄", "🚀", "⭐️", "🎮", "⚽️", "🐱", "🌸", "🎬"]

    static func color(_ i: Int) -> Color { colors[((i % colors.count) + colors.count) % colors.count] }
}

/// Only the id of the profile watching, for the app root (so opening the switcher never re-evaluates the scene).
@MainActor
final class ProfileIdentity: ObservableObject {
    static let shared = ProfileIdentity()
    @Published fileprivate(set) var id = ProfileLocation.shared.activeID
}

/// The profiles, the one watching, and switching between them (instant: no relaunch, files read off the main thread).
@MainActor
final class ProfileManager: ObservableObject {
    static let shared = ProfileManager()

    @Published private(set) var book: ProfileBook
    @Published private(set) var switching = false
    /// The switcher panel (from the header avatar).
    @Published var showSwitcher = false
    /// "مين يشاهد؟" over the app at launch.
    @Published var showLaunchPicker = false
    @Published private(set) var pinSet = false
    /// Wrong-PIN count and lock (this run only).
    var pinRules = ParentPIN()

    private lazy var writer: OrderedFileWriter? = ProfileLocation.shared.appSupport.map {
        OrderedFileWriter(url: ProfileStorage.bookURL(appSupport: $0), label: "qb.profiles")
    }

    private init() {
        ParentPINStore.wipeIfFreshInstall()
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-QBUITestReset") { ParentPINStore.remove() }
        book = ProfileLocation.shared.initialBook
        pinSet = ParentPINStore.isSet
        showLaunchPicker = false   // QBB2-40: profiles are hidden; never ask at launch
    }

    var active: QBProfile { book.active }
    var isKids: Bool { book.active.kids }

    /// Tabs shown: a Kids profile has no search (it could reach anything).
    var tabs: [AppTab] { isKids ? [.home, .mybox, .downloads] : AppTab.allCases }

    /// Leaving a Kids profile for a grown-up one asks for the PIN (when one is set).
    func needsPIN(toOpen id: String) -> Bool {
        guard pinSet, isKids, let p = book.profile(id) else { return false }
        return !p.kids
    }

    /// Settings, add-ons, sources and profile editing are closed to a Kids profile.
    var canManage: Bool { !isKids }

    // MARK: switching

    func switchTo(_ id: String) {
        guard id != book.activeID, !switching, let target = book.profile(id), let app = AppState.current else {
            showSwitcher = false
            showLaunchPicker = false
            return
        }
        switching = true
        let old = book.activeID
        // What waits for the disk goes to the OLD profile's files first.
        HistoryStore.shared.flushToDisk()
        app.library.flush()
        ProfileStorage.swapSettings(.standard, from: old, to: id, seed: target.kids ? KidsGate.seedSettings : [:])
        ProfileLocation.shared.activeID = id
        ExtrasStore.shared.adoptCurrentProfile()   // QBB2-28: library46 extras live per profile too
        let loc = ProfileLocation.shared
        let lib = loc.url(.library, id: id), hist = loc.url(.history, id: id)
        let usage = loc.url(.usage, id: id), resume = loc.url(.resume, id: id)
        Task { @MainActor in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (Watchlist?, WatchHistory?, UsageLog?) in
                PlaybackServices.resume.repoint(to: resume)
                return (lib.flatMap { LibraryStore.read($0) }, hist.flatMap { HistoryStore.read($0) }, usage.flatMap { UsageStore.read($0) })
            }.value
            if let lib { app.library.adopt(file: lib, list: loaded.0) }
            if let hist { HistoryStore.shared.adopt(file: hist, history: loaded.1) }
            if let usage { UsageStore.shared.adopt(file: usage, log: loaded.2) }
            PlaybackPrefs.shared.reloadProfileScoped()
            SubtitlePrefs.shared.reload()
            app.searchMemory.reloadRecent()
            CardStack.shared.removeAll()
            app.showSettings = false
            app.showSources = false
            var b = book
            b.activate(id)
            book = b
            save()
            if !tabs.contains(app.tab) { app.tab = .home }
            ProfileIdentity.shared.id = id
            showSwitcher = false
            showLaunchPicker = false
            switching = false
        }
    }

    // MARK: editing (never from a Kids profile)

    @discardableResult
    func add(name: String, emoji: String, color: Int, kids: Bool, rating: KidsRating) -> QBProfile? {
        guard canManage else { return nil }
        var b = book
        let p = b.add(name: name, emoji: emoji, color: color, kids: kids, rating: rating)
        if p != nil { book = b; save() }
        return p
    }

    @discardableResult
    func update(_ p: QBProfile) -> Bool {
        guard canManage else { return false }
        var b = book
        guard b.update(p) else { return false }
        book = b
        save()
        return true
    }

    /// Deletes a profile with its own list, history, positions and settings (never the default one, never the one
    /// watching - switch first).
    func remove(_ id: String) {
        guard canManage, id != ProfileBook.mainID, id != book.activeID else { return }
        var b = book
        guard b.remove(id) else { return }
        book = b
        save()
        ProfileStorage.forgetSettings(.standard, id: id)
        if let root = ProfileLocation.shared.appSupport {
            let folder = ProfileStorage.folder(appSupport: root, id: id)
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
        }
    }

    func setAskOnLaunch(_ on: Bool) {
        guard canManage else { return }
        var b = book
        b.askOnLaunch = on
        book = b
        save()
    }

    // MARK: PIN

    @discardableResult
    func setPIN(_ pin: String) -> Bool {
        guard canManage, ParentPINStore.set(pin) else { return false }
        pinSet = true
        return true
    }

    func removePIN() {
        guard canManage else { return }
        ParentPINStore.remove()
        pinSet = false
    }

    /// Checks a typed PIN, counting wrong tries (five lock the keypad for 30 s).
    func checkPIN(_ pin: String) -> Bool {
        guard !pinRules.locked() else { return false }
        let ok = ParentPINStore.check(pin)
        pinRules.record(success: ok)
        return ok
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(book) else { return }
        writer?.write(data)
    }
}
