import XCTest
@testable import QB

/// Mix hero meta line: kind · year · up to two genres.
final class HeroMetaTests: XCTestCase {
    func testFullLine() {
        XCTAssertEqual(HeroMeta.parts(kind: "فيلم", year: "2026", genres: ["مغامرة", "حركة", "دراما"]),
                       ["فيلم", "2026", "مغامرة، حركة"])
    }

    func testMissingYearAndGenres() {
        XCTAssertEqual(HeroMeta.parts(kind: "مسلسل", year: nil, genres: []), ["مسلسل"])
        XCTAssertEqual(HeroMeta.parts(kind: "مسلسل", year: "", genres: ["", "جريمة"]), ["مسلسل", "جريمة"])
    }
}
