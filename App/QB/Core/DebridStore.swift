import Foundation
import Security
import QBKit

/// QBB2-14: his debrid services (خدمات البث). Each API key is kept in the Keychain (this phone only, never in
/// UserDefaults or a backup); only the account's name is kept beside it, for the row. With one connected, the player
/// also asks the add-ons for their torrent results and plays them through it.
@MainActor
final class DebridStore: ObservableObject {
    static let shared = DebridStore()

    /// The services connected now, with the account name the service gave ("" when it gave none).
    @Published private(set) var connected: [DebridService: String] = [:]
    private var keys: [DebridService: String] = [:]
    let resolver = DebridResolver()

    /// The order the player uses when more than one is connected (the order of the rows).
    static let order: [DebridService] = [.torbox, .realdebrid, .premiumize, .alldebrid]

    private init() {
        for s in DebridService.allCases {
            if let k = Keychain.read(Self.account(s)), !k.isEmpty {
                keys[s] = k
                connected[s] = UserDefaults.standard.string(forKey: "debrid.name.\(s.rawValue)") ?? ""
            }
        }
    }

    private static func account(_ s: DebridService) -> String { "debrid.\(s.rawValue)" }

    func isConnected(_ s: DebridService) -> Bool { keys[s] != nil }

    /// The service the player plays torrents through, with its key; nil when none is connected.
    var active: (service: DebridService, key: String)? {
        for s in Self.order { if let k = keys[s] { return (s, k) } }
        return nil
    }

    /// "اتصال": the key is checked with the service first and kept only when the service accepts it.
    func connect(_ s: DebridService, key raw: String) async -> DebridCheck {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .invalid }
        let result = await resolver.check(s, key: key)
        if case .valid(let name, _) = result {
            guard Keychain.write(key, Self.account(s)) else { return .unreachable }
            keys[s] = key
            UserDefaults.standard.set(name ?? "", forKey: "debrid.name.\(s.rawValue)")
            connected[s] = name ?? ""
        }
        return result
    }

    func disconnect(_ s: DebridService) {
        Keychain.remove(Self.account(s))
        UserDefaults.standard.removeObject(forKey: "debrid.name.\(s.rawValue)")
        keys[s] = nil
        connected[s] = nil
    }
}

/// Generic passwords in the app's Keychain, readable after the first unlock, never synced or moved to another phone.
enum Keychain {
    private static let service = "com.y.qbb2.debrid"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String, _ account: String) -> Bool {
        let data = Data(value.utf8)
        let q = query(account)
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = q
        for (k, v) in attrs { add[k] = v }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
