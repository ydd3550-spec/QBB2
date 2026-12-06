import XCTest
@testable import QBKit

final class RegionCatalogTests: XCTestCase {
    private func item(_ id: Int, _ kind: MediaKind = .movie, lang: String? = "tr", poster: String? = "/p.jpg",
                      backdrop: String? = "/b.jpg", genres: [Int] = [18]) -> MediaItem {
        MediaItem(tmdbID: id, kind: kind, title: "t\(id)", posterPath: poster, backdropPath: backdrop,
                  voteCount: 100, genreIDs: genres, originalLanguage: lang)
    }

    func testLanguages() {
        XCTAssertEqual(RegionCatalog.turkish.languages, ["tr"])
        XCTAssertEqual(RegionCatalog.korean.languages, ["ko"])
        XCTAssertEqual(RegionCatalog.asian.languages, ["ja", "zh", "cn", "th"])
        XCTAssertEqual(RegionCatalog.arabic.languages, ["ar"])
        XCTAssertEqual(RegionCatalog.indian.languages, ["hi"])
        XCTAssertFalse(RegionCatalog.asian.languages.contains("ko"))
        XCTAssertFalse(RegionCatalog.asian.languages.contains("hi"))
        XCTAssertEqual(RegionCatalog.allCases.map(\.arabicName), ["عربي", "تركي", "كوري", "آسيوي", "هندي"])
    }

    func testQueryTurkishMovie() {
        let q = RegionCatalog.turkish.query(.movie, page: 2)
        XCTAssertEqual(q["with_original_language"], "tr")
        XCTAssertEqual(q["sort_by"], "popularity.desc")
        XCTAssertEqual(q["vote_count.gte"], "1")
        XCTAssertEqual(q["page"], "2")
        XCTAssertNil(q["without_genres"])
        XCTAssertNil(q["language"], "the client adds the app language")
    }

    func testQueryAsianExcludesAnimation() {
        let m = RegionCatalog.asian.query(.movie, page: 1)
        XCTAssertEqual(m["with_original_language"], "ja|zh|cn|th")
        XCTAssertEqual(m["without_genres"], "16")
        let t = RegionCatalog.asian.query(.tv, page: 0)
        XCTAssertEqual(t["without_genres"], "16,10763,10764,10767")
        XCTAssertEqual(t["page"], "1")
        XCTAssertEqual(RegionCatalog.korean.query(.tv, page: 1)["without_genres"], "10763,10764,10767")
    }

    func testDefaultKind() {
        XCTAssertEqual(RegionCatalog.turkish.defaultKind, .tv)
        XCTAssertEqual(RegionCatalog.korean.defaultKind, .tv)
        XCTAssertEqual(RegionCatalog.asian.defaultKind, .movie)
        XCTAssertEqual(RegionCatalog.arabic.defaultKind, .tv)
        XCTAssertEqual(RegionCatalog.indian.defaultKind, .movie)
    }

    func testQueryArabicIndian() {
        let a = RegionCatalog.arabic.query(.tv, page: 1)
        XCTAssertEqual(a["with_original_language"], "ar")
        XCTAssertEqual(a["vote_count.gte"], "1")
        XCTAssertEqual(a["without_genres"], "10763,10764,10767")
        XCTAssertEqual(RegionCatalog.arabic.query(.movie, page: 1)["vote_count.gte"], "1")
        let h = RegionCatalog.indian.query(.movie, page: 3)
        XCTAssertEqual(h["with_original_language"], "hi")
        XCTAssertEqual(h["vote_count.gte"], "1")
        XCTAssertNil(h["without_genres"])
        XCTAssertEqual(RegionCatalog.indian.query(.tv, page: 1)["vote_count.gte"], "1")
        XCTAssertTrue(RegionCatalog.arabic.accepts(item(9, .tv, lang: "ar"), kind: .tv))
        XCTAssertFalse(RegionCatalog.indian.accepts(item(10, lang: "ta"), kind: .movie))
    }

    func testNoHighVoteFloorAnywhere() {
        for r in RegionCatalog.allCases {
            for k in [MediaKind.movie, .tv] {
                XCTAssertEqual(r.query(k, page: 1)["vote_count.gte"], "1", "\(r) \(k)")
            }
        }
    }

    func testSortNewest() {
        let m = RegionCatalog.turkish.query(.movie, page: 1, sort: .newest, today: "2026-12-06")
        XCTAssertEqual(m["sort_by"], "primary_release_date.desc")
        XCTAssertEqual(m["primary_release_date.lte"], "2026-12-06")
        XCTAssertNil(m["first_air_date.lte"])
        let t = RegionCatalog.korean.query(.tv, page: 1, sort: .newest, today: "2026-12-06")
        XCTAssertEqual(t["sort_by"], "first_air_date.desc")
        XCTAssertEqual(t["first_air_date.lte"], "2026-12-06")
        let p = RegionCatalog.korean.query(.tv, page: 1, sort: .popular, today: "2026-12-06")
        XCTAssertEqual(p["sort_by"], "popularity.desc")
        XCTAssertNil(p["first_air_date.lte"], "popular order has no date limit")
        XCTAssertEqual(RegionCatalog.korean.endpoint(.tv, page: 1), RegionCatalog.korean.endpoint(.tv, page: 1, sort: .popular),
                       "the tile's request is the page's first popular page (cache shared)")
    }

    func testPageLimit() {
        XCTAssertEqual(RegionCatalog.pageLimit(37), 37)
        XCTAssertEqual(RegionCatalog.pageLimit(9_000), 500)
        XCTAssertEqual(RegionCatalog.pageLimit(-1), 0)
        XCTAssertEqual(RegionCatalog.turkish.query(.movie, page: 900)["page"], "500")
    }

    func testEndpointPath() {
        XCTAssertEqual(RegionCatalog.korean.endpoint(.tv, page: 1).path, "discover/tv")
        XCTAssertEqual(RegionCatalog.korean.endpoint(.movie, page: 1).path, "discover/movie")
    }

    func testAccepts() {
        let tr = RegionCatalog.turkish
        XCTAssertTrue(tr.accepts(item(1), kind: .movie))
        XCTAssertFalse(tr.accepts(item(2, poster: nil), kind: .movie), "no poster")
        XCTAssertFalse(tr.accepts(item(3, lang: "en"), kind: .movie), "other language")
        XCTAssertFalse(tr.accepts(item(4, .tv), kind: .movie), "other kind")
        XCTAssertFalse(RegionCatalog.asian.accepts(item(5, lang: "ja", genres: [16, 28]), kind: .movie), "anime")
        XCTAssertTrue(RegionCatalog.asian.accepts(item(6, lang: "cn", genres: [28]), kind: .movie))
        XCTAssertFalse(RegionCatalog.asian.accepts(item(7, lang: "ko"), kind: .movie), "Korean is its own section")
        XCTAssertFalse(RegionCatalog.korean.accepts(item(8, .tv, lang: "ko", genres: [10764]), kind: .tv), "reality")
    }

    func testFreshEachTitleOnce() {
        var seen = Set<String>()
        let a = RegionCatalog.turkish.fresh([item(1), item(2), item(1), item(3, lang: "en")], kind: .movie, seen: &seen)
        XCTAssertEqual(a.map(\.tmdbID), [1, 2])
        let b = RegionCatalog.turkish.fresh([item(2), item(4)], kind: .movie, seen: &seen)
        XCTAssertEqual(b.map(\.tmdbID), [4])
    }

    func testPickBackdrop() {
        let list = [item(1, backdrop: nil), item(2, backdrop: "/a.jpg"), item(3, backdrop: "/c.jpg")]
        XCTAssertEqual(RegionCatalog.pickBackdrop(list, taken: []), "/a.jpg")
        XCTAssertEqual(RegionCatalog.pickBackdrop(list, taken: ["/a.jpg"]), "/c.jpg")
        XCTAssertNil(RegionCatalog.pickBackdrop(list, taken: ["/a.jpg", "/c.jpg"]))
    }
}
