import Foundation

/// Audit fix 4: where his add-on list lives. Stremio add-on links often carry his debrid key inside the path, so
/// the list is no longer kept in UserDefaults (a plain settings file that goes into backups). It is a JSON file in
/// Application Support, protected by iOS data protection until the first unlock after a restart (the same rule as
/// the Keychain items) and left out of backups (like the debrid keys, which are this-device-only).
/// The first read after the update moves the old UserDefaults copy to the file once and removes it from
/// UserDefaults; nothing is lost and nothing is asked.
public struct AddonListStorage {
    /// The old place (builds up to 53).
    public static let legacyKey = "addons.v1"

    public let file: URL
    private let defaults: UserDefaults

    public init(file: URL, defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
    }

    /// The app's file: Application Support/QBB2/addons.json.
    public static func appFile(appSupport: URL) -> URL {
        appSupport.appendingPathComponent("QBB2", isDirectory: true).appendingPathComponent("addons.json")
    }

    /// What the read found, so the migration can be tested.
    public enum Origin: Equatable, Sendable {
        case file
        /// Moved from UserDefaults this time.
        case migrated
        case empty
    }

    /// The saved list. When the file is not there yet and the old UserDefaults copy is, the copy is written to the
    /// file and only then removed from UserDefaults (a failed write keeps the old copy for the next launch).
    public func load() -> (list: AddonList, origin: Origin) {
        if FileManager.default.fileExists(atPath: file.path) {
            if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(AddonList.self, from: data) {
                return (saved, .file)
            }
            return (AddonList(), .empty)
        }
        guard let data = defaults.data(forKey: Self.legacyKey),
              let saved = try? JSONDecoder().decode(AddonList.self, from: data) else {
            return (AddonList(), .empty)
        }
        do {
            try save(saved)
            defaults.removeObject(forKey: Self.legacyKey)
        } catch {
            // The file could not be written now: the list still comes from the old copy, moved on a later launch.
        }
        return (saved, .migrated)
    }

    /// Writes the list (atomically, protected, not backed up).
    public func save(_ list: AddonList) throws {
        let data = try JSONEncoder().encode(list)
        try Self.write(data, to: file)
    }

    /// Removes the file and any old UserDefaults copy (UI-test reset).
    public func clear() {
        try? FileManager.default.removeItem(at: file)
        defaults.removeObject(forKey: Self.legacyKey)
    }

    /// The protected write, shared with the background writer in the app.
    public static func write(_ data: Data, to file: URL) throws {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
