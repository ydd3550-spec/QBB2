import XCTest
@testable import QBKit

// QBB2-14: source attempts (budget, busy hosts, debrid links, 4K demotion).
final class Build14SourceTests: XCTestCase {
    private func s(_ url: String, _ title: String) -> AddonStream {
        AddonStream(url: URL(string: url)!, name: "A", title: title, addonID: "a", addonName: "A")
    }

    func testBusyStatusesAreUnknownNotDead() {
        for code in [408, 425, 429, 503] {
            XCTAssertEqual(LinkCheck.verdict(status: code), .unknown, "\(code)")
            XCTAssertEqual(LinkCheck.verdict(LinkCheck.Head(status: code, contentType: nil, size: nil, head: Data()), url: nil), .unknown)
        }
        XCTAssertEqual(LinkCheck.verdict(status: 403), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 404), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 500), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 502), .dead)
    }

    func testDebridResolveLinks() {
        let yes = [
            "https://torrentio.strem.fun/resolve/realdebrid/KEY/abcdef0123/null/0/Film.2019.2160p.mkv",
            "https://torrentio.strem.fun/resolve/torbox/KEY/abc/null/1/Film.mkv",
            "https://example.org/resolve/premiumize/KEY/abc/x.mkv",
            "https://example.org/resolve/alldebrid/KEY/abc/x.mkv",
            "https://example.org/resolve/debridlink/KEY/abc/x.mkv",
        ]
        for u in yes { XCTAssertTrue(LinkCheck.isDebridResolve(URL(string: u)!), u) }
        let no = [
            "https://cdn.example.com/a.mp4",
            "https://example.org/resolve/something/a.mkv",
            "https://example.org/realdebrid/a.mkv",
            "https://real-debrid.com/d/ABC",
        ]
        for u in no { XCTAssertFalse(LinkCheck.isDebridResolve(URL(string: u)!), u) }
        XCTAssertEqual(LinkCheck.debridService(of: URL(string: yes[0])!), "Real-Debrid")
        XCTAssertEqual(LinkCheck.debridService(of: URL(string: yes[1])!), "TorBox")
        XCTAssertNil(LinkCheck.debridService(of: URL(string: no[0])!))
        XCTAssertTrue(LinkCheck.isMagnet(URL(string: "magnet:?xt=urn:btih:abcdef")!))
        XCTAssertTrue(LinkCheck.isTorrent(URL(string: "magnet:?xt=urn:btih:abcdef")!))
        XCTAssertFalse(LinkCheck.isTorrent(URL(string: "https://cdn.example.com/a.mp4")!))
    }

    func testTorrentioPlaceholders() {
        XCTAssertTrue(LinkCheck.isDebridPlaceholder(URL(string: "https://torrentio.strem.fun/videos/downloading_v2.mp4")!))
        XCTAssertTrue(LinkCheck.isDebridPlaceholder(URL(string: "https://torrentio.strem.fun/videos/failed_download_v2.mp4")!))
        XCTAssertFalse(LinkCheck.isDebridPlaceholder(URL(string: "https://abc.download.real-debrid.com/d/XYZ/Film.mkv")!))
        XCTAssertFalse(LinkCheck.isDebridPlaceholder(URL(string: "https://cdn.example.com/videos/film.mp4")!))
    }

    func testHeadKeepsFinalURL() {
        let u = URL(string: "https://cdn.example.com/f.mkv")!
        XCTAssertEqual(LinkCheck.Head(status: 206, contentType: nil, size: nil, head: Data(), finalURL: u).finalURL, u)
        XCTAssertNil(LinkCheck.Head(status: 206, contentType: nil, size: nil, head: Data()).finalURL)
    }

    func testFourKDemotionKeepsTriedInFront() {
        let a = s("https://h/a", "Film 2160p"), b = s("https://h/b", "Film 2160p HDR"), c = s("https://h/c", "Film 1080p"),
            d = s("https://h/d", "Film 720p"), e = s("https://h/e", "Film 2160p DV")
        let out = SourceList.demote([a, b, c, d, e], tiers: [.uhd], keep: [a.url])
        XCTAssertEqual(out.map(\.url.lastPathComponent), ["a", "c", "d", "b", "e"])
        XCTAssertEqual(SourceList.demote([a, b, c], tiers: [], keep: []), [a, b, c], "nothing demoted: same order")
    }

    func testFourKDemotionOnRows() {
        let rows = SourceList.rows([s("https://h/a", "Film 2160p"), s("https://h/b", "Film 1080p"), s("https://h/c", "Film 720p")], original: nil)
        let ordered = SourceList.tryOrder(rows, profile: .best)
        XCTAssertEqual(ordered.first?.tier, .uhd)
        let demoted = SourceList.demote(ordered, tiers: [.uhd])
        XCTAssertEqual(demoted.map(\.tier), [.fhd, .hd, .uhd])
        XCTAssertEqual(demoted.count, ordered.count, "every row stays")
    }

    func testTryBudget() {
        XCTAssertEqual(TryBudget.total, 75)
        XCTAssertEqual(TryBudget.timeout(attempt: 1, left: 75), 20)
        XCTAssertEqual(TryBudget.timeout(attempt: 2, left: 50), 12)
        XCTAssertEqual(TryBudget.timeout(attempt: 5, left: 7), 7)
        XCTAssertNil(TryBudget.timeout(attempt: 3, left: 0.2))
        // 20 + 12 * 4 = 68 s: five dead links fit in the budget; the old 25 + 25 + 15 * n had no end.
        var left = TryBudget.total, n = 0
        while let t = TryBudget.timeout(attempt: n + 1, left: left) { left -= t; n += 1 }
        XCTAssertEqual(n, 6)
    }
}
