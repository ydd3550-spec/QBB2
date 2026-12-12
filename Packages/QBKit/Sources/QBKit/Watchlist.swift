import Foundation

/// قائمتك (My Box watchlist): the pure logic, kept here so it is unit tested.
///
/// What was broken before QBB2-10:
/// 1. My Box hid every saved title he had started watching (it showed only in متابعة المشاهدة), so a title he had
///    just added with "صندوقي" vanished from قائمتك and the count went down, while the button still said في صندوقي.
/// 2. The file was read all or nothing: one entry that did not decode emptied the whole list, and the next tap then
///    wrote that empty list over the saved file (everything lost).
/// 3. Each tap wrote the file from its own detached task, so two quick taps could land in the wrong order and the
///    older list won (a title came back after removing it, or was gone after adding it).
public struct Watchlist: Equatable, Sendable {
    public private(set) var items: [MediaItem]

    public init(items: [MediaItem] = []) {
        var seen = Set<String>()
        self.items = items.filter { seen.insert($0.id).inserted }
    }

    public func contains(_ item: MediaItem) -> Bool { items.contains { $0.id == item.id } }

    /// Adds at the top or removes; answers whether the title is saved now.
    @discardableResult
    public mutating func toggle(_ item: MediaItem) -> Bool {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: i)
            return false
        }
        items.insert(item, at: 0)
        return true
    }

    public mutating func add(_ item: MediaItem) {
        guard !contains(item) else { return }
        items.insert(item, at: 0)
    }

    public mutating func remove(_ item: MediaItem) {
        items.removeAll { $0.id == item.id }
    }

    /// What قائمتك shows: every saved title (also the ones in متابعة المشاهدة), newest first, by kind.
    public func shown(kind: MediaKind?) -> [MediaItem] {
        guard let kind else { return items }
        return items.filter { $0.kind == kind }
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(items)) ?? Data("[]".utf8) }

    /// Reads the saved file one entry at a time: a broken entry is skipped, the rest are kept.
    /// nil only when the data is not a list at all (then the caller keeps a copy of the file and does not overwrite it).
    public static func decode(_ data: Data) -> Watchlist? {
        guard let list = try? JSONDecoder().decode([Lossy].self, from: data) else { return nil }
        return Watchlist(items: list.compactMap(\.value))
    }

    private struct Lossy: Decodable {
        let value: MediaItem?
        init(from decoder: Decoder) throws { value = try? MediaItem(from: decoder) }
    }
}

/// Writes happen strictly in the order they were asked for; only the newest waiting list is written.
public final class OrderedFileWriter: @unchecked Sendable {
    private let url: URL
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var generation = 0

    public init(url: URL, label: String = "qb.ordered-writer") {
        self.url = url
        self.queue = DispatchQueue(label: label, qos: .utility)
    }

    public func write(_ data: Data) {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        queue.async { [self] in
            lock.lock(); let newest = generation; lock.unlock()
            guard mine == newest else { return }   // a newer list is already queued
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Audit fix 3: the value is encoded on the writer's queue, not the caller's (the main thread). Only the newest
    /// waiting value is encoded and written; an older one still waiting is skipped, as with `write(_:)`.
    public func write<Value: Encodable & Sendable>(encoding value: Value) {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        queue.async { [self] in
            lock.lock(); let newest = generation; lock.unlock()
            guard mine == newest, let data = try? JSONEncoder().encode(value) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Audit fix 4: the add-on list, encoded on the writer's queue and written with AddonListStorage's protection
    /// (data protection until first unlock, no backup). `file` is this writer's own file.
    public func write(protected list: AddonList, to file: URL) {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        queue.async { [self] in
            lock.lock(); let newest = generation; lock.unlock()
            guard mine == newest, let data = try? JSONEncoder().encode(list) else { return }
            try? AddonListStorage.write(data, to: file)
        }
    }

    /// Waits until every write asked for so far is on disk (app going to background, tests).
    public func flush() { queue.sync {} }
}

/// QBB2-19 (TryBox sort menu in صندوقي): المضافة حديثًا (the saved order, newest first), العنوان أ-ي, سنة الإصدار
/// (newest year first; titles with no year last). Stable: equal keys keep the saved order.
public enum LibrarySort: String, CaseIterable, Sendable {
    case recent, title, year

    public func apply(_ items: [MediaItem]) -> [MediaItem] {
        let indexed = Array(items.enumerated())
        switch self {
        case .recent:
            return items
        case .title:
            return indexed.sorted { a, b in
                let c = a.element.title.localizedStandardCompare(b.element.title)
                return c == .orderedSame ? a.offset < b.offset : c == .orderedAscending
            }.map(\.element)
        case .year:
            return indexed.sorted { a, b in
                let ya = Int(a.element.year ?? "") ?? Int.min, yb = Int(b.element.year ?? "") ?? Int.min
                return ya == yb ? a.offset < b.offset : ya > yb
            }.map(\.element)
        }
    }
}
