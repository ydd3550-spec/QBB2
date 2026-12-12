import XCTest
import SwiftUI
@testable import QB

/// Mix continue cards: the notch is cut out (taps there reach the ⋯ button), the rest of the card is solid.
final class NotchedCardShapeTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 290, height: 163)

    func testNotchOnTheLeft() {
        let path = NotchedCardShape().path(in: rect)
        XCTAssertFalse(path.contains(CGPoint(x: 30, y: 20)))
        XCTAssertTrue(path.contains(CGPoint(x: 30, y: 100)))
        XCTAssertTrue(path.contains(CGPoint(x: 200, y: 20)))
        XCTAssertTrue(path.contains(CGPoint(x: 145, y: 80)))
    }

    func testMirroredNotchOnTheRight() {
        let path = NotchedCardShape(mirrored: true).path(in: rect)
        XCTAssertFalse(path.contains(CGPoint(x: 260, y: 20)))
        XCTAssertTrue(path.contains(CGPoint(x: 30, y: 20)))
    }

    func testContinueSnowStartsAfterTheNotch() {
        let snow = SnowCapShape(lip: 7, startX: 60, drips: [(0.73, 16), (0.39, 13)]).path(in: CGRect(x: 0, y: 0, width: 290, height: 24))
        let box = snow.boundingRect
        XCTAssertEqual(box.minX, 60, accuracy: 0.5)
        XCTAssertLessThanOrEqual(box.maxY, 17)
    }
}
