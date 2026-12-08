import SwiftUI
import UIKit
import Network
import QBKit

// MARK: - Usage (local only): what he opens, for row order, "because you liked" and hiding seen titles

@MainActor
final class UsageStore {
    static let shared = UsageStore()
    private(set) var log: UsageLog
    /// QBB2-24: the watching profile's file (the default profile keeps Application Support/usage.json). What he
    /// opens seeds that profile's rows and "because you liked" only.
    private var file: URL? = ProfileLocation.shared.url(.usage)

    private init() {
        log = file.flatMap(Self.read) ?? UsageLog()
    }

    nonisolated static func read(_ file: URL) -> UsageLog? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(UsageLog.self, from: data)
    }

    /// QBB2-24: another profile's log, already read off the main thread (saves are already on their way to the old
    /// file: each one captures its own file).
    func adopt(file newFile: URL, log newLog: UsageLog?) {
        file = newFile
        log = newLog ?? UsageLog()
    }

    func opened(_ item: MediaItem, source: String?) {
        let row = source?.split(separator: "|").first.map(String.init)
        log.opened(item, row: row)
        save()
    }

    func reset() {
        log = UsageLog()
        save()
    }

    private func save() {
        guard let file else { return }
        let snapshot = log
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
    }
}

// MARK: - Details prefetch: a card that stays on screen for a moment warms its Details page

@MainActor
final class DetailsPrefetcher {
    static let shared = DetailsPrefetcher()
    private var pending: [String: Task<Void, Never>] = [:]
    private var done: Set<String> = []
    private let started = Date()
    private var running = 0

    func appeared(_ item: MediaItem, tmdb: TMDBClient) {
        let id = item.id
        guard done.count < 160, !done.contains(id), pending[id] == nil,
              Date().timeIntervalSince(started) > 1.5, !Services.offline else { return }
        pending[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)        // dwell: ignore cards flying past
            guard !Task.isCancelled, let self else { return }
            guard self.running < 3 else { self.pending[id] = nil; return }
            self.done.insert(id)
            self.running += 1
            let endpoint = tmdb.detailsEndpoint(item.kind, item.tmdbID)
            let kind = item.kind, tid = item.tmdbID
            let needsDecode = DetailsMemory.get(tmdb, kind, tid) == nil
            // Fetch if stale, then decode off the main thread and keep the result in memory: the page then opens
            // with its full data in the first frame.
            let decoded = await Task.detached(priority: .utility) { () async -> MediaDetails? in
                if let c = tmdb.cachedData(endpoint), Date().timeIntervalSince(c.date) < Services.Age.details {
                    return needsDecode ? (try? tmdb.details(from: c.data, kind: kind)) : nil
                }
                guard let data = try? await tmdb.data(endpoint, maxAge: Services.Age.details) else { return nil }
                return try? tmdb.details(from: data, kind: kind)
            }.value
            if let decoded { DetailsMemory.put(tmdb, kind, tid, decoded) }
            // The header's small first copy too (a few KB): the page then opens with its picture already painted
            // instead of fading it in after the card has landed.
            let header = DetailsMetrics.headerPlan(DetailsMemory.get(tmdb, kind, tid)?.item.backdropPath ?? item.backdropPath, width: DetailsMetrics.pageWidth)
            if let low = header.lowURL { ImagePipeline.shared.prefetch([low], pixel: header.lowPixel) }
            self.running -= 1
            self.pending[id] = nil
        }
    }

    func disappeared(_ item: MediaItem) {
        pending[item.id]?.cancel()
        pending[item.id] = nil
    }
}

// MARK: - Autoplay policy for trailers

@MainActor
final class AutoplayPolicy: ObservableObject {
    static let shared = AutoplayPolicy()
    @Published private(set) var lowData = false
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let constrained = path.isConstrained
            Task { @MainActor in AutoplayPolicy.shared.lowData = constrained }
        }
        monitor.start(queue: DispatchQueue(label: "qb.path"))
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in AutoplayPolicy.shared.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }

    /// Muted trailers may start by themselves: not on Low Power, not on Low Data Mode, not with Reduce Motion,
    /// not offline, not in UI tests that ask for no video.
    var allowed: Bool {
        !lowPower && !lowData && !Motion.reduceMotion && !Services.offline
            && ProcessInfo.processInfo.environment["QB_NO_TRAILERS"] != "1"
    }
}
