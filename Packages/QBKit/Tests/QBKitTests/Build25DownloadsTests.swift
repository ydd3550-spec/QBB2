import XCTest
@testable import QBKit

/// QBB2-25: downloads page decisions and the stream warm-up.
final class Build25DownloadsTests: XCTestCase {
    private let show = MediaItem(tmdbID: 22, kind: .tv, title: "Show")
    private let film = MediaItem(tmdbID: 11, kind: .movie, title: "Film")

    func testEstimate() {
        XCTAssertNil(DownloadEstimate.bytes(.fhd, runtimeMinutes: nil))
        XCTAssertNil(DownloadEstimate.bytes(.fhd, runtimeMinutes: 0))
        // 100 min at 6 Mbps = 4.5 GB.
        XCTAssertEqual(DownloadEstimate.bytes(.fhd, runtimeMinutes: 100), Int64(4_500_000_000))
        let u = DownloadEstimate.bytes(.uhd, runtimeMinutes: 100) ?? 0
        let h = DownloadEstimate.bytes(.hd, runtimeMinutes: 100) ?? 0
        XCTAssertGreaterThan(u, h)
    }

    func testHold() {
        XCTAssertEqual(DownloadHold.reason(battery: 0.10, unplugged: true, wifiOnly: false, online: true, cellular: false), .battery)
        XCTAssertNil(DownloadHold.reason(battery: 0.10, unplugged: false, wifiOnly: false, online: true, cellular: false))
        XCTAssertNil(DownloadHold.reason(battery: -1, unplugged: true, wifiOnly: false, online: true, cellular: false))
        XCTAssertNil(DownloadHold.reason(battery: 0.15, unplugged: true, wifiOnly: false, online: true, cellular: false))
        XCTAssertEqual(DownloadHold.reason(battery: 0.9, unplugged: true, wifiOnly: true, online: true, cellular: true), .cellular)
        XCTAssertNil(DownloadHold.reason(battery: 0.9, unplugged: true, wifiOnly: false, online: true, cellular: true))
        XCTAssertNil(DownloadHold.reason(battery: 0.9, unplugged: true, wifiOnly: true, online: false, cellular: false))
    }

    func testSmartNext() {
        let seasons = [0: 3, 1: 10, 2: 8]
        XCTAssertEqual(SmartDownloads.next(after: 1, 3, seasons: seasons),
                       [.init(season: 1, episode: 4), .init(season: 1, episode: 5)])
        XCTAssertEqual(SmartDownloads.next(after: 1, 10, seasons: seasons),
                       [.init(season: 2, episode: 1), .init(season: 2, episode: 2)])
        XCTAssertEqual(SmartDownloads.next(after: 1, 9, seasons: seasons),
                       [.init(season: 1, episode: 10), .init(season: 2, episode: 1)])
        XCTAssertEqual(SmartDownloads.next(after: 2, 8, seasons: seasons), [])
        XCTAssertEqual(SmartDownloads.next(after: 2, 7, seasons: seasons), [.init(season: 2, episode: 8)])
    }

    func testFinishedAndFreeSpace() {
        var list = DownloadList()
        let a = list.add(item: show, season: 1, episode: 1, episodeName: nil)
        let b = list.add(item: show, season: 1, episode: 2, episodeName: nil)
        let c = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.finish(a, bytes: 100, fileName: "a.mkv")
        list.finish(b, bytes: 200, fileName: "b.mkv")
        let watched: (PlaybackKey) -> Bool = { $0.episode == 1 || $0.kind == .movie }
        XCTAssertEqual(SmartDownloads.finished(list, smartIDs: [a, b], watched: watched), [a])
        let f = FreeSpace.watched(list, watched: watched)
        XCTAssertEqual(f.ids, [a])        // the film is not saved yet
        XCTAssertEqual(f.bytes, 100)
        _ = c
        XCTAssertEqual(FreeSpace.fraction(used: 1, free: 3), 0.25, accuracy: 0.0001)
        XCTAssertEqual(FreeSpace.fraction(used: 0, free: 0), 0)
    }

    func testBestArabic() {
        let u = { (s: String) in URL(string: "https://s.com/\(s).srt")! }
        let subs = [
            AddonSubtitle(url: u("en"), lang: "eng", addonID: "x", addonName: "X", release: "Film.2024.1080p.WEB-DL.GRP"),
            AddonSubtitle(url: u("ar1"), lang: "ara", addonID: "x", addonName: "X", release: "Film.2024.720p.BluRay.OTHER"),
            AddonSubtitle(url: u("ar2"), lang: "ar", addonID: "x", addonName: "X", release: "Film.2024.1080p.WEB-DL.GRP"),
        ]
        XCTAssertEqual(DownloadSubtitles.bestArabic(subs, fileName: "Film 2024 1080p WEB-DL GRP.mkv")?.url, u("ar2"))
        XCTAssertEqual(DownloadSubtitles.bestArabic(subs, fileName: nil)?.url, u("ar1"))
        XCTAssertNil(DownloadSubtitles.bestArabic(Array(subs.prefix(1)), fileName: "x"))
    }

    func testTempSweep() {
        let names = ["qb-cache-abc", "qb-cache-live", "qb-frame-1.png", "other", "CFNetworkDownload_x.tmp"]
        XCTAssertEqual(TempSweep.stale(names, open: ["live"]), ["qb-cache-abc", "qb-frame-1.png"])
    }

    func testNotice() {
        XCTAssertFalse(DownloadNotice.worthNotice(bytes: 200_000_000))
        XCTAssertTrue(DownloadNotice.worthNotice(bytes: 1_200_000_000))
    }

    // MARK: warm-up

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func hit() { lock.lock(); n += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    }

    private func addon() -> InstalledAddon {
        InstalledAddon(manifestURL: URL(string: "https://a.com/manifest.json")!,
                       manifest: AddonManifest(id: "a", name: "A", version: "1", description: "", logo: nil, types: ["movie"],
                                               idPrefixes: nil, streamTypes: nil, streamPrefixes: nil))
    }

    func testWarmStreamsUsedOnce() async throws {
        let count = Counter()
        let body = #"{"streams":[{"name":"A","title":"1080p","url":"https://h.com/f.mkv"}]}"#
        let client = AddonClient(fetch: { _ in count.hit(); return (Data(body.utf8), 200) })
        let a = addon()
        await client.warmStreams(a, type: "movie", id: "tt1")
        await client.warmStreams(a, type: "movie", id: "tt1")     // already kept: no second ask
        XCTAssertEqual(count.value, 1)
        let first = try await client.streams(a, type: "movie", id: "tt1")
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(count.value, 1)                             // served from the warm-up
        _ = try await client.streams(a, type: "movie", id: "tt1")
        XCTAssertEqual(count.value, 2)                             // used once: asked again
        // A different torrent choice is a different list.
        await client.warmStreams(a, type: "movie", id: "tt1", torrents: true)
        _ = try await client.streams(a, type: "movie", id: "tt1")
        XCTAssertEqual(count.value, 4)
    }

    func testWarmFailureKeepsNothing() async throws {
        let count = Counter()
        let client = AddonClient(fetch: { _ in count.hit(); return (Data(), 500) })
        let a = addon()
        await client.warmStreams(a, type: "movie", id: "tt2")
        do { _ = try await client.streams(a, type: "movie", id: "tt2"); XCTFail("should throw") } catch {}
        XCTAssertEqual(count.value, 2)
    }
}
