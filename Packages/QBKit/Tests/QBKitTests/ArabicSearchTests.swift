import XCTest
@testable import QBKit

final class ArabicSearchTests: XCTestCase {
    func testStripTashkeel() {
        XCTAssertEqual(ArabicSearch.stripTashkeel("الْهَيْبَة"), "الهيبة")
        XCTAssertEqual(ArabicSearch.stripTashkeel("بـاب"), "باب")
        XCTAssertEqual(ArabicSearch.stripTashkeel("Dune"), "Dune")
    }

    func testNormalizeAlefYaTa() {
        XCTAssertEqual(ArabicSearch.normalize("الأخوة إخوة آدم"), "الاخوة اخوة ادم")
        XCTAssertEqual(ArabicSearch.normalize("مصطفى"), "مصطفي")
        XCTAssertEqual(ArabicSearch.normalize("الهيبة"), "الهيبة")
        XCTAssertEqual(ArabicSearch.normalize("الهيبة", taMarbuta: true), "الهيبه")
        XCTAssertEqual(ArabicSearch.normalize("  باب   الحارة "), "باب الحارة")
    }

    func testVariantsArabic() {
        let v = ArabicSearch.queryVariants("الأَخوة")
        XCTAssertEqual(v.first, "الأَخوة")
        XCTAssertEqual(v, ["الأَخوة", "الأخوة", "الاخوة"])
        XCTAssertEqual(Set(v).count, v.count)
    }

    func testVariantsPlainArabicHasNoDuplicates() {
        XCTAssertEqual(ArabicSearch.queryVariants("باب الحارة"), ["باب الحارة", "باب الحاره"])
        XCTAssertEqual(ArabicSearch.queryVariants("دون"), ["دون"])
    }

    func testVariantsLatinAndEmpty() {
        XCTAssertEqual(ArabicSearch.queryVariants("Breaking  Bad"), ["Breaking Bad"])
        XCTAssertEqual(ArabicSearch.queryVariants("   "), [])
    }

    func testVariantsLimit() {
        XCTAssertLessThanOrEqual(ArabicSearch.queryVariants("أَمِيرَة", limit: 3).count, 3)
        XCTAssertEqual(ArabicSearch.queryVariants("أَمِيرَة", limit: 1), ["أَمِيرَة"])
    }

    func testMergeKeepsEachTitleOnce() {
        let a = MediaItem(tmdbID: 1, kind: .tv, title: "الهيبة")
        let b = MediaItem(tmdbID: 2, kind: .movie, title: "Dune")
        let aEn = MediaItem(tmdbID: 1, kind: .tv, title: "Al Hayba")
        let sameIdOtherKind = MediaItem(tmdbID: 1, kind: .movie, title: "Other")
        let merged = ArabicSearch.merge([[a, b], [aEn, b, sameIdOtherKind], [a]])
        XCTAssertEqual(merged.map(\.id), ["tv-1", "movie-2", "movie-1"])
        XCTAssertEqual(merged.first?.title, "الهيبة")
    }

    func testAltTitlesHelpRankArabicQuery() {
        let en = MediaItem(tmdbID: 1, kind: .tv, title: "Al Hayba", originalTitle: "Al Hayba")
        let other = MediaItem(tmdbID: 9, kind: .movie, title: "Something", originalTitle: "Something")
        let alt = ArabicSearch.altTitles([MediaItem(tmdbID: 9, kind: .movie, title: "شيء"),
                                          MediaItem(tmdbID: 1, kind: .tv, title: "الهيبه")])
        let ranked = SmartSearch.rank([other, en], query: "الهيبة", alt: alt)
        XCTAssertEqual(ranked.first?.id, "tv-1")
    }
}
