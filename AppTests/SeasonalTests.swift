import XCTest
import SwiftUI
@testable import QB

/// Mix snow cap: only Christmas rows (Arabic or English title, any case) wear it; the continue cards follow Home.
final class SeasonalTests: XCTestCase {
    func testChristmasRowTitles() {
        XCTAssertTrue(Seasonal.isChristmasTitle("أفلام الكريسماس"))
        XCTAssertTrue(Seasonal.isChristmasTitle("كريسماس مع العائلة"))
        XCTAssertTrue(Seasonal.isChristmasTitle("Christmas Movies"))
        XCTAssertTrue(Seasonal.isChristmasTitle("a CHRISTMAS story"))
        XCTAssertFalse(Seasonal.isChristmasTitle("أفضل 10 اليوم"))
        XCTAssertFalse(Seasonal.isChristmasTitle("Trending"))
        XCTAssertFalse(Seasonal.isChristmasTitle(""))
    }

    func testSeasonFollowsHomeRows() {
        XCTAssertTrue(Seasonal.isChristmasSeason(rowTitles: ["رائج", "أفلام الكريسماس"]))
        XCTAssertFalse(Seasonal.isChristmasSeason(rowTitles: ["رائج", "أفلام"]))
        XCTAssertFalse(Seasonal.isChristmasSeason(rowTitles: []))
    }

    func testSnowCapStaysInTheTopBand() {
        let rect = CGRect(x: 0, y: 0, width: 150, height: 225)
        let box = SnowCapShape().path(in: rect).boundingRect
        XCTAssertLessThanOrEqual(box.maxY, 22)
        XCTAssertEqual(box.minY, 0, accuracy: 0.01)
        XCTAssertEqual(box.width, 150, accuracy: 0.5)
    }
}
