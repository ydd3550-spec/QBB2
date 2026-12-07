import Foundation
import QBKit

/// QBB2-16: his subtitle services (خدمات الترجمة). SubSource needs his own free API key: it is kept in the
/// Keychain (this phone only, like the debrid keys) and never in the app, the repo, UserDefaults or a backup.
/// OpenSubtitles v3 (the add-on) needs nothing and stays the fallback.
@MainActor
final class SubtitleProviderStore: ObservableObject {
    static let shared = SubtitleProviderStore()

    @Published private(set) var subsourceConnected = false
    private var subsourceKey: String?

    private static let account = "subs.subsource"
    /// A ceiling on SubSource downloads from this phone in one day (its limit is 7,200 requests a day for the key):
    /// only his picks and the automatic pick download, so this is never reached in normal use.
    static let dailyDownloads = 300

    private init() {
        if let k = Keychain.read(Self.account), !k.isEmpty {
            subsourceKey = k
            subsourceConnected = true
        }
    }

    /// The client, when he connected a key.
    var subsource: SubSourceClient? { subsourceKey.map { SubSourceClient(key: $0) } }

    enum Answer: Equatable { case connected, wrongKey, noAnswer }

    /// "اتصال": the key is tried with one cheap search first and kept only when SubSource accepts it.
    func connectSubSource(_ raw: String) async -> Answer {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .wrongKey }
        do {
            try await SubSourceClient(key: key).check()
        } catch SubSource.Failure.badKey {
            return .wrongKey
        } catch {
            return .noAnswer
        }
        guard Keychain.write(key, Self.account) else { return .noAnswer }
        subsourceKey = key
        subsourceConnected = true
        return .connected
    }

    func disconnectSubSource() {
        Keychain.remove(Self.account)
        subsourceKey = nil
        subsourceConnected = false
    }

    /// One more download today, when still under the daily ceiling.
    func takeDownload() -> Bool {
        let day = Self.dayStamp()
        let d = UserDefaults.standard
        if d.string(forKey: "subs.subsource.day") != day {
            d.set(day, forKey: "subs.subsource.day")
            d.set(0, forKey: "subs.subsource.count")
        }
        let n = d.integer(forKey: "subs.subsource.count")
        guard n < Self.dailyDownloads else { return false }
        d.set(n + 1, forKey: "subs.subsource.count")
        return true
    }

    private static func dayStamp() -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Where lists and files are kept (Library/Caches/subs).
    static let cache: SubtitleDiskCache = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return SubtitleDiskCache(root: base.appendingPathComponent("subs", isDirectory: true))
    }()
}
