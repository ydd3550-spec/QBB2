import XCTest
@testable import QBKit

/// QBB2-20: back after 10 min away, VLC said "ended" at 8:43 with 33:57 left and the end card came up.
final class Build20AwayTests: XCTestCase {
    func testStopWithTimeLeftIsNotTheEnd() {
        let duration: Double = 523 + 2037
        XCTAssertFalse(AwayRecovery.isRealEnd(time: 523, duration: duration))
        XCTAssertFalse(AwayRecovery.isRealEnd(time: duration - 300, duration: duration))
    }

    func testRealEnd() {
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 2500, duration: 2560))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 7100, duration: 7200))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 2400, duration: 2560, creditsStart: 2380))
        XCTAssertFalse(AwayRecovery.isRealEnd(time: 2000, duration: 2560, creditsStart: 2380))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 100, duration: 0))
    }

    func testStoredFilmNotReadIsADeadReader() {
        XCTAssertTrue(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 301, readRate: 0))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 301, readRate: 500_000))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 3, aheadStored: 301, readRate: 0))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 2, readRate: 0))
    }
}
