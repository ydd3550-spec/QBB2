import XCTest
@testable import QBKit

// QBB2-10: the 4K badge on the details page.

final class UHDMatcherTests: XCTestCase {
    func testSays4K() {
        for s in ["2160p", "Movie.2023.2160p.WEB-DL.mkv", "4K", "4k HDR", "[4K]", "Torrentio\n4k", "Movie_4K_HDR.mkv",
                  "Movie.4K.mkv", "UHD", "uhd bluray", "Movie.UHDRip.x265", "UHD.BluRay.Remux", "3840x2160",
                  "3840 × 2160 HEVC", "4K DV", "2160i", "💎 4K | 12.4 GB", "WEB 2160P"] {
            XCTAssertTrue(UHDMatcher.matches(s), s)
        }
    }

    func testDoesNotSay4K() {
        for s in ["", "1080p", "720p WEB-DL", "4Kids", "4kids TV", "4kHdHub.com", "Korean DDP 5.1 ~ 4kHdHub.com",
                  "14K", "4KB", "2160 MB", "size 2160", "12160p", "21600p", "UHDX", "duhd", "1080p HDR 5.1",
                  "1440p", "HD", "FHD 1080"] {
            XCTAssertFalse(UHDMatcher.matches(s), s)
        }
    }

    private func stream(name: String = "", title: String = "", file: String? = nil) -> AddonStream {
        AddonStream(url: URL(string: "https://e.x/\(UUID().uuidString)")!, name: name, title: title,
                    addonID: "a", addonName: "A", fileName: file)
    }

    func testReadsNameTitleAndFileName() {
        XCTAssertTrue(UHDMatcher.matches(stream(name: "Torrentio 4K")))
        XCTAssertTrue(UHDMatcher.matches(stream(title: "Film 2160p HDR")))
        XCTAssertTrue(UHDMatcher.matches(stream(name: "Source", file: "Film.UHD.mkv")))
        XCTAssertFalse(UHDMatcher.matches(stream(name: "Torrentio 1080p", title: "Film 1080p 4Kids", file: "a.mkv")))
    }

    func testAnyStream() {
        XCTAssertFalse(UHDMatcher.any([]))
        XCTAssertFalse(UHDMatcher.any([stream(name: "1080p"), stream(name: "720p")]))
        XCTAssertTrue(UHDMatcher.any([stream(name: "1080p"), stream(title: "2160p")]))
    }
}

final class UHDQueryTests: XCTestCase {
    func testFilmHasNoEpisode() {
        XCTAssertNil(UHDQuery.episode(kind: .movie, seasons: [1], last: nil).map { $0.season })
    }

    func testSeriesUsesLastPlayedEpisode() {
        let e = UHDQuery.episode(kind: .tv, seasons: [0, 1, 2], last: (2, 5))
        XCTAssertEqual(e?.season, 2)
        XCTAssertEqual(e?.episode, 5)
    }

    func testSeriesSkipsSpecials() {
        let e = UHDQuery.episode(kind: .tv, seasons: [0, 1, 2], last: nil)
        XCTAssertEqual(e?.season, 1)
        XCTAssertEqual(e?.episode, 1)
    }

    func testOnlySpecialsOrNoSeasons() {
        XCTAssertEqual(UHDQuery.episode(kind: .tv, seasons: [0], last: nil)?.season, 0)
        XCTAssertNil(UHDQuery.episode(kind: .tv, seasons: [], last: nil)?.season)
    }
}
