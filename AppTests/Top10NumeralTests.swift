import XCTest
import UIKit
@testable import QB

/// Mix Top 10: the numeral stands a little shorter than the poster (RankNumber.heightRatio), "10" the same height as "1".
@MainActor
final class Top10NumeralTests: XCTestCase {
    func testNumeralHeightMatchesPoster() {
        let posterHeight = (RowMetrics.top10 * 1.5).rounded()
        XCTAssertEqual(posterHeight, 225)
        let size = RankNumber.size(glyphHeight: posterHeight)
        let target = posterHeight * RankNumber.heightRatio
        for rank in ["1", "4", "7", "10"] {
            let h = RankNumber.outline(rank, size: size).boundingBoxOfPath.height
            XCTAssertEqual(h, target, accuracy: target * 0.04, "rank \(rank)")
            XCTAssertLessThanOrEqual(h, posterHeight, "rank \(rank) never taller than the poster")
        }
    }

    func testCardGeometry() {
        XCTAssertEqual(Top10Card.tuck, 26)
        XCTAssertEqual(RowMetrics.top10Gap, 14)
        XCTAssertEqual(Top10Card.height(posterWidth: 150), 225 + RankNumber.stroke)
        XCTAssertGreaterThan(Top10Card.numberWidth(rank: 1, posterWidth: 150), 0)
        XCTAssertGreaterThan(Top10Card.glyphWidth(rank: 10, posterWidth: 150), Top10Card.glyphWidth(rank: 1, posterWidth: 150))
        XCTAssertLessThan(RankNumber.tracking("10", size: 302), 0)
        XCTAssertEqual(RankNumber.tracking("7", size: 302), 0)
    }
}
