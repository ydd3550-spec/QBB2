import Foundation

/// Small two-level cache for API responses: memory (most recent entries) and disk (survives launches).
/// Each entry remembers when it was saved, so callers decide what "fresh" means.
public final class ResponseCache: @unchecked Sendable {
    public struct Entry: Sendable {
        public let data: Data
        public let date: Date
    }

    private let directory: URL?
    private let memoryLimit: Int
    private var memory: [String: Entry] = [:]
    private var order: [String] = []        // least recent first
    private let lock = NSLock()

    /// `directory` nil = memory only (tests, previews).
    public init(directory: URL?, memoryLimit: Int = 300) {
        self.directory = directory
        self.memoryLimit = max(1, memoryLimit)
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    /// The default on-device location (Caches/<name>), which iOS may clear when space is low.
    public static func defaultDirectory(_ name: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(name, isDirectory: true)
    }

    public func entry(for key: String) -> Entry? {
        lock.lock()
        if let e = memory[key] {
            touch(key)
            lock.unlock()
            return e
        }
        lock.unlock()
        guard let file = fileURL(key), let raw = try? Data(contentsOf: file), raw.count >= 8 else { return nil }
        let stamp = raw.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        let entry = Entry(data: raw.dropFirst(8), date: Date(timeIntervalSince1970: TimeInterval(UInt64(littleEndian: stamp)) / 1000))
        lock.lock()
        insert(entry, for: key)
        lock.unlock()
        return entry
    }

    public func store(_ data: Data, for key: String, date: Date = Date()) {
        let entry = Entry(data: data, date: date)
        lock.lock()
        insert(entry, for: key)
        lock.unlock()
        guard let file = fileURL(key) else { return }
        var ms = UInt64(max(0, date.timeIntervalSince1970 * 1000)).littleEndian
        var raw = Data(bytes: &ms, count: 8)
        raw.append(data)
        try? raw.write(to: file, options: .atomic)
    }

    public func removeAll() {
        lock.lock()
        memory.removeAll(); order.removeAll()
        lock.unlock()
        if let directory {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: private (call with lock held)

    private func insert(_ entry: Entry, for key: String) {
        memory[key] = entry
        touch(key)
        while order.count > memoryLimit {
            memory.removeValue(forKey: order.removeFirst())
        }
    }

    private func touch(_ key: String) {
        if let i = order.firstIndex(of: key) { order.remove(at: i) }
        order.append(key)
    }

    private func fileURL(_ key: String) -> URL? {
        directory?.appendingPathComponent(Self.hash(key) + ".bin")
    }

    /// FNV-1a 64-bit, as hex. Stable across launches and platforms.
    static func hash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
