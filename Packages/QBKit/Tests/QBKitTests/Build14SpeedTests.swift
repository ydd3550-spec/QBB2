import Foundation
import XCTest
@testable import QBKit

/// QBB2-14: the subtitle sync's refine step finds each nearest line start by halving instead of a full scan; the
/// answers must be exactly the old ones.
final class SubtitleSyncSpeedTests: XCTestCase {
    /// A small repeatable generator (the same numbers every run).
    struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
    }

    func testNearestMatchesTheFullScanIncludingTiesAndDuplicates() {
        var r = Seeded(state: 42)
        for round in 0..<400 {
            let n = Int(r.next() % 40)
            // Quarter-second steps make exact ties and repeated values common.
            var list = (0..<n).map { _ in Double(r.next() % 200) * 0.25 }
            list.sort()
            for _ in 0..<30 {
                let x = Double(r.next() % 220) * 0.125 - 1
                let old = list.min(by: { abs($0 - x) < abs($1 - x) })
                XCTAssertEqual(SubtitleSync.nearest(list, to: x), old, "round \(round) x \(x) in \(list)")
            }
        }
        XCTAssertNil(SubtitleSync.nearest([], to: 3))
        XCTAssertEqual(SubtitleSync.nearest([1, 3], to: 2), 1, "a tie takes the lower one, as before")
    }

    /// The old alignScored, verbatim (refine by full scan), to compare against.
    private func oldAlignScored(_ a: [Double], to b: [Double], range: Double = 30, step: Double = 0.05) -> (offset: Double, score: Double)? {
        guard a.count >= 4, b.count >= 4 else { return nil }
        let sa = a.sorted(), sb = b.sorted()
        func score(_ shift: Double) -> Int {
            var n = 0, j = 0
            for t in sb {
                let x = t + shift
                while j < sa.count && sa[j] < x - 0.3 { j += 1 }
                if j < sa.count && abs(sa[j] - x) <= 0.3 { n += 1 }
            }
            return n
        }
        var bestShift = 0.0, bestScore = -1, second = -1
        var shift = -range
        var scores: [(Double, Int)] = []
        while shift <= range + 1e-9 {
            let s = score(shift)
            scores.append((shift, s))
            if s > bestScore { bestScore = s; bestShift = shift }
            shift += step
        }
        for (sh, s) in scores where abs(sh - bestShift) > 1.0 { second = max(second, s) }
        let needed = max(3, Int(Double(min(sa.count, sb.count)) * 0.25))
        guard bestScore >= needed, Double(bestScore) >= Double(max(second, 1)) * 1.5 else { return nil }
        let fit = Double(bestScore) / Double(max(1, min(sa.count, sb.count)))
        var diffs: [Double] = []
        for t in sb {
            let x = t + bestShift
            if let m = sa.min(by: { abs($0 - x) < abs($1 - x) }), abs(m - x) <= 0.3 { diffs.append(m - t) }
        }
        guard !diffs.isEmpty else { return (bestShift, fit) }
        return ((diffs.reduce(0, +) / Double(diffs.count) * 100).rounded() / 100, fit)
    }

    func testAlignScoredGivesTheOldAnswers() {
        var r = Seeded(state: 7)
        var compared = 0
        for _ in 0..<60 {
            // A film's line starts, and a second file of the same dialogue shifted, with a little jitter, some
            // lines missing and some extra.
            var t = 0.0
            var a: [Double] = []
            for _ in 0..<(40 + Int(r.next() % 160)) { t += 1 + r.unit() * 4; a.append(t) }
            let shift = (r.unit() - 0.5) * 40
            var b: [Double] = []
            for x in a where r.unit() > 0.15 { b.append(x - shift + (r.unit() - 0.5) * 0.2) }
            for _ in 0..<Int(r.next() % 8) { b.append(r.unit() * t) }
            let old = oldAlignScored(a, to: b)
            let new = SubtitleSync.alignScored(a, to: b)
            XCTAssertEqual(old?.offset, new?.offset)
            XCTAssertEqual(old?.score, new?.score)
            if old != nil { compared += 1 }
        }
        XCTAssertGreaterThan(compared, 30, "most cases really line up (the refine step is exercised)")
    }
}

/// QBB2-14: search ranking scores each title once; the order must be exactly the old one.
final class SearchRankSpeedTests: XCTestCase {
    private func oldRank(_ items: [MediaItem], query: String, alt: [String: String] = [:]) -> [MediaItem] {
        func tier(_ i: MediaItem) -> Int {
            let s = max(SmartSearch.score(query, item: i), alt[i.id].map { SmartSearch.score(query, title: $0) } ?? 0)
            return s >= 0.88 ? 3 : (s >= 0.74 ? 2 : (s > 0 ? 1 : 0))
        }
        return items.enumerated()
            .sorted { a, b in
                let ta = tier(a.element), tb = tier(b.element)
                return ta != tb ? ta > tb : a.offset < b.offset
            }
            .map(\.element)
    }

    func testRankOrderIsUnchanged() {
        let titles = ["Dune", "Dune: Part Two", "The Dune", "Dunkirk", "Batman", "The Batman", "Batman Begins",
                      "Inception", "Interstellar", "Dun", "Dunes", "Mad Max", "باتمان", "كثيب", "Avatar", "Avatar 2",
                      "The Godfather", "Godfather II", "Godzilla", "Dune 1984"]
        let items = titles.enumerated().map { i, t in
            MediaItem(tmdbID: i + 1, kind: i % 2 == 0 ? .movie : .tv, title: t, originalTitle: i % 3 == 0 ? "Orig \(t)" : t)
        }
        let alt = [items[12].id: "Batman", items[13].id: "Dune"]
        for q in ["dune", "batman", "باتمان", "god", "avatr", "inter", "x", "dun", "the"] {
            XCTAssertEqual(SmartSearch.rank(items, query: q, alt: alt).map(\.id), oldRank(items, query: q, alt: alt).map(\.id), q)
            XCTAssertEqual(SmartSearch.rank(items, query: q).map(\.id), oldRank(items, query: q).map(\.id), q)
        }
        XCTAssertEqual(SmartSearch.rank([], query: "dune"), [])
    }
}

/// QBB2-14: the download link search checks links several at a time but still takes the best-ranked live one.
final class OrderedProbeTests: XCTestCase {
    actor Counter {
        var running = 0, peak = 0, started: [Int] = []
        func begin(_ i: Int) { running += 1; peak = max(peak, running); started.append(i) }
        func end() { running -= 1 }
    }

    /// 10 links, the first 8 slow (dead or timing out), 9th and 10th alive: the 9th is chosen (rank order, not
    /// the first to answer), and the whole check takes about two rounds, not ten.
    func testBestRankedAliveWinsAndChecksOverlap() async {
        let alive: Set<Int> = [8, 9]
        let counter = Counter()
        let start = Date()
        let pick = await OrderedProbe.firstPassing(count: 10, limit: 6) { i in
            await counter.begin(i)
            // The live 10th answers first of all; the dead ones are slow.
            let ms: UInt64 = i == 9 ? 5 : (alive.contains(i) ? 60 : 150)
            try? await Task.sleep(nanoseconds: ms * 1_000_000)
            await counter.end()
            return alive.contains(i)
        }
        let took = Date().timeIntervalSince(start)
        XCTAssertEqual(pick, 8)
        let peak = await counter.peak
        XCTAssertLessThanOrEqual(peak, 6, "never more than the limit at once")
        XCTAssertGreaterThan(peak, 1, "checks really overlap")
        XCTAssertLessThan(took, 1.0, "about two rounds (one at a time: 8 × 150 ms + 60 ms ≈ 1.3 s)")
    }

    /// Same answer as checking one after another, for every pattern of live links.
    func testSameAnswerAsOneByOne() async {
        for mask in 0..<(1 << 7) {
            let alive = (0..<7).filter { mask & (1 << $0) != 0 }
            let expected = alive.first
            let pick = await OrderedProbe.firstPassing(count: 7, limit: 3) { i in
                try? await Task.sleep(nanoseconds: UInt64((7 - i) * 200_000))
                return alive.contains(i)
            }
            XCTAssertEqual(pick, expected, "alive \(alive)")
        }
    }

    func testNoneAliveOrEmpty() async {
        let none = await OrderedProbe.firstPassing(count: 5, limit: 2) { _ in false }
        XCTAssertNil(none)
        let empty = await OrderedProbe.firstPassing(count: 0, limit: 4) { _ in true }
        XCTAssertNil(empty)
    }

    /// The first link alive: answered without waiting for the slow ones behind it (they are cancelled).
    func testEarlyAnswerCancelsTheRest() async {
        let start = Date()
        let pick = await OrderedProbe.firstPassing(count: 6, limit: 6) { i in
            if i == 0 { return true }
            try? await Task.sleep(nanoseconds: 3_000_000_000)   // ends early when cancelled
            return false
        }
        XCTAssertEqual(pick, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }
}

/// QBB2-14: catalog add-on rows are kept on the phone (instant on launch, and offline).
final class AddonCatalogDiskTests: XCTestCase {
    func testRoundTripKeepsEveryField() {
        let list = [
            AddonMeta(id: "tt0111161", type: "movie", name: "The Shawshank Redemption",
                      poster: URL(string: "https://images.metahub.space/poster/medium/tt0111161/img"), year: "1994", imdbID: "tt0111161"),
            AddonMeta(id: "kitsu:1", type: "series", name: "كاوبوي بيبوب", poster: nil, year: nil, imdbID: nil),
        ]
        let data = AddonCatalogDisk.encode(list)
        XCTAssertNotNil(data)
        XCTAssertEqual(AddonCatalogDisk.decode(data!), list)
    }

    func testBrokenBytesAreIgnored() {
        XCTAssertNil(AddonCatalogDisk.decode(Data("<html>".utf8)))
        XCTAssertNil(AddonCatalogDisk.decode(Data()))
    }

    func testFreshForHalfAnHour() {
        let now = Date()
        XCTAssertTrue(AddonCatalogDisk.isFresh(savedAt: now.addingTimeInterval(-60), now: now))
        XCTAssertFalse(AddonCatalogDisk.isFresh(savedAt: now.addingTimeInterval(-31 * 60), now: now))
        XCTAssertFalse(AddonCatalogDisk.isFresh(savedAt: now.addingTimeInterval(3600), now: now), "a clock moved back: asked again")
    }

    func testSavedThroughTheResponseCache() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qb-catalog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = AddonCatalogDisk.cacheKey("https://v3-cinemeta.strem.io/manifest.json|movie|top")
        let list = [AddonMeta(id: "tt1", type: "movie", name: "One", poster: nil, year: "2020", imdbID: "tt1")]
        ResponseCache(directory: dir).store(AddonCatalogDisk.encode(list)!, for: key)
        // A new launch: a fresh cache object reads it back from disk.
        let entry = ResponseCache(directory: dir).entry(for: key)
        XCTAssertEqual(entry.flatMap { AddonCatalogDisk.decode($0.data) }, list)
    }
}
