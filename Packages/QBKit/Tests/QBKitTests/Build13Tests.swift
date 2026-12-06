import Foundation
import XCTest
@testable import QBKit

/// QBB2-13: a piece the stream cache's host refuses is asked again calmly and a bounded number of times.
final class RejectBackoffTests: XCTestCase {
    func testThreeRetriesWithGrowingWaitsThenGiveUp() {
        XCTAssertEqual(RejectBackoff.maxRetries, 3)
        XCTAssertEqual(RejectBackoff.delay(afterRejects: 1), 0.5)
        XCTAssertEqual(RejectBackoff.delay(afterRejects: 2), 1)
        XCTAssertEqual(RejectBackoff.delay(afterRejects: 3), 2)
        XCTAssertNil(RejectBackoff.delay(afterRejects: 4), "refused a 4th time: the stream fails, no endless loop")
        XCTAssertNil(RejectBackoff.delay(afterRejects: 0))
    }

    /// A host refusing every try costs at most 4 requests for that piece over ~3.5 s (before: unbounded, no wait).
    func testARefusingHostIsAskedAFewTimesOnly() {
        var requests = 1, waited = 0.0, rejects = 0
        while true {
            rejects += 1
            guard let w = RejectBackoff.delay(afterRejects: rejects) else { break }
            waited += w
            requests += 1
        }
        XCTAssertEqual(requests, 4)
        XCTAssertEqual(waited, 3.5, accuracy: 0.001)
    }

    /// One refusal no longer keeps the film on one connection for good.
    func testParallelComesBackAfterACalmStretch() {
        XCTAssertFalse(RejectBackoff.parallelAgain(lastReject: 100, now: 110))
        XCTAssertTrue(RejectBackoff.parallelAgain(lastReject: 100, now: 130))
    }
}

/// QBB2-13: the 45 s "preparing" timer of an older link search never ends a newer one for the same download.
final class AttemptTokensTests: XCTestCase {
    func testOldTimerIsNotCurrentAfterARestart() {
        var t = AttemptTokens()
        let first = t.next("movie-11")
        XCTAssertTrue(t.isCurrent("movie-11", first))
        t.end("movie-11")                       // he cancelled
        let second = t.next("movie-11")         // and started again within 45 s
        XCTAssertFalse(t.isCurrent("movie-11", first), "the first search's timer does nothing")
        XCTAssertTrue(t.isCurrent("movie-11", second))
    }

    func testRestartWithoutEndAlsoRetiresTheOldToken() {
        var t = AttemptTokens()
        let a = t.next("x")
        let b = t.next("x")
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(t.isCurrent("x", a))
        XCTAssertTrue(t.isCurrent("x", b))
    }

    func testIdsAreIndependentAndEndedHasNoCurrent() {
        var t = AttemptTokens()
        let a = t.next("a")
        let b = t.next("b")
        t.end("a")
        XCTAssertFalse(t.isCurrent("a", a))
        XCTAssertTrue(t.isCurrent("b", b))
    }
}

/// QBB2-13: a source that is a web page (or an error message) is skipped even when the host says "video".
final class PageLinkTests: XCTestCase {
    private let mkv = URL(string: "https://h.example/film.mkv")!
    private func d(_ s: String) -> Data { Data(s.utf8) }

    func testHTMLBodyIsAPageWhateverTheType() {
        for body in ["<!DOCTYPE html><html>", "  \n<html lang=\"en\">", "\u{feff}<!doctype HTML>", "<head><title>x",
                     "<!-- hubcloud -->", "<?xml version=\"1.0\"?><html xmlns=", "{\"error\":\"expired\"}", "[{\"a\":1}]"] {
            XCTAssertTrue(LinkCheck.isPage(head: d(body), contentType: "video/x-matroska", size: 2_000_000_000, url: mkv), body)
        }
    }

    func testRealVideoHeadsAreNotPages() {
        let ebml = Data([0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00])
        XCTAssertFalse(LinkCheck.isPage(head: ebml, contentType: "application/octet-stream", size: 2_000_000_000, url: mkv))
        let mp4 = Data([0, 0, 0, 0x20]) + d("ftypisom")
        XCTAssertFalse(LinkCheck.isPage(head: mp4, contentType: "video/mp4", size: 900_000_000, url: mkv))
        XCTAssertFalse(LinkCheck.isPage(head: ebml, contentType: nil, size: nil, url: mkv), "size unknown: not judged by size")
    }

    func testTinyFileIsAPageButPlaylistsAreNot() {
        XCTAssertTrue(LinkCheck.isPage(head: d("File not found"), contentType: "application/octet-stream", size: 14, url: mkv))
        let hls = URL(string: "https://h.example/master.m3u8")!
        XCTAssertFalse(LinkCheck.isPage(head: d("#EXTM3U\n#EXT-X-VERSION:3"), contentType: "text/plain", size: 900, url: mkv))
        XCTAssertFalse(LinkCheck.isPage(head: d("whatever"), contentType: nil, size: 900, url: hls))
        XCTAssertFalse(LinkCheck.isPage(head: d("x"), contentType: "application/vnd.apple.mpegurl", size: 900, url: mkv))
    }

    func testVerdictWithHead() {
        let page = LinkCheck.Head(status: 206, contentType: "video/mp4", size: 5_000_000, head: d("<!DOCTYPE html>"))
        XCTAssertEqual(LinkCheck.verdict(page, url: mkv), .dead)
        let film = LinkCheck.Head(status: 206, contentType: "video/mp4", size: 5_000_000, head: Data([0, 0, 0, 0x20]) + d("ftyp"))
        XCTAssertEqual(LinkCheck.verdict(film, url: mkv), .alive)
        let html = LinkCheck.Head(status: 200, contentType: "text/html", size: nil, head: Data())
        XCTAssertEqual(LinkCheck.verdict(html, url: mkv), .dead, "the content-type rule still holds")
        let none = LinkCheck.Head(status: nil, contentType: nil, size: nil, head: Data())
        XCTAssertEqual(LinkCheck.verdict(none, url: mkv), .unknown)
        let refused = LinkCheck.Head(status: 403, contentType: nil, size: nil, head: d("<html>"))
        XCTAssertEqual(LinkCheck.verdict(refused, url: mkv), .dead)
        let pastEnd = LinkCheck.Head(status: 416, contentType: nil, size: nil, head: d("<html>"))
        XCTAssertEqual(LinkCheck.verdict(pastEnd, url: mkv), .alive, "416 keeps its old meaning")
    }
}

/// QBB2-13: the data setting decides the order of the sources list and the first source tried; nothing is hidden.
final class SourceOrderByDataTests: XCTestCase {
    private func s(_ title: String, _ n: Int) -> AddonStream {
        AddonStream(url: URL(string: "https://cdn.example.com/\(n).mkv")!, name: "", title: title, addonID: "A", addonName: "A")
    }

    /// Rank order (as the ranker gives it): a 1080p, a 4K, a 720p, a 480p, a second 1080p, a second 4K.
    private var rows: [SourceRow] {
        SourceList.rows([s("Movie.1080p.ENG 💾 2 GB", 1), s("Movie.2160p.ENG 💾 20 GB", 2), s("Movie 720p 💾 1 GB", 3),
                         s("Movie 480p 💾 500 MB", 4), s("Movie.1080p.x265 💾 1.5 GB", 5), s("Movie.2160p.HDR 💾 18 GB", 6)],
                        original: "en")
    }

    private func names(_ r: [SourceRow]) -> [String] { r.map { $0.url.deletingPathExtension().lastPathComponent } }

    func testGroupOrderPerSetting() {
        XCTAssertEqual(SourceList.tierOrder(.best), [.uhd, .fhd, .hd, .low])
        XCTAssertEqual(SourceList.tierOrder(.balanced), [.fhd, .hd, .uhd, .low])
        XCTAssertEqual(SourceList.tierOrder(.saver), [.hd, .low, .fhd, .uhd])
        XCTAssertEqual(SourceList.groups(rows, profile: .balanced).map(\.tier), [.fhd, .hd, .uhd, .low])
        XCTAssertEqual(SourceList.groups(rows, profile: .saver).map(\.tier), [.hd, .low, .fhd, .uhd])
    }

    func testTryOrderFollowsTheSettingAndKeepsRankInsideAGroup() {
        let r = rows
        let ranked1080 = names(r.filter { $0.tier == .fhd })
        let ranked4K = names(r.filter { $0.tier == .uhd })
        let high = SourceList.tryOrder(r, profile: .best)
        XCTAssertEqual(high.first?.tier, .uhd, "High: 4K first")
        XCTAssertEqual(high.map(\.tier), [.uhd, .uhd, .fhd, .fhd, .hd, .low])
        XCTAssertEqual(names(high.filter { $0.tier == .uhd }), ranked4K, "rank order kept inside 4K")
        XCTAssertEqual(names(high.filter { $0.tier == .fhd }), ranked1080, "rank order kept inside 1080p")
        let balanced = SourceList.tryOrder(r, profile: .balanced)
        XCTAssertEqual(balanced.map(\.tier), [.fhd, .fhd, .hd, .uhd, .uhd, .low])
        let saver = SourceList.tryOrder(r, profile: .saver)
        XCTAssertEqual(saver.first?.tier, .low, "saver: the smallest decent file first (480p, 500 MB)")
        XCTAssertEqual(saver.last?.tier, .uhd, "4K last")
        XCTAssertEqual(Array(saver.map(\.tier).dropFirst()), [.hd, .fhd, .fhd, .uhd, .uhd])
    }

    func testNothingIsHidden() {
        let r = rows
        for p in DataProfile.allCases {
            XCTAssertEqual(Set(SourceList.tryOrder(r, profile: p).map(\.id)), Set(r.map(\.id)), "\(p)")
            XCTAssertEqual(SourceList.tryOrder(r, profile: p).count, r.count, "\(p)")
            XCTAssertEqual(SourceList.groups(r, profile: p).flatMap(\.rows).count, r.count, "\(p)")
            XCTAssertEqual(SourceList.groups(r, profile: p).flatMap(\.rows).filter(\.best).count, 1, "\(p)")
        }
    }
}
