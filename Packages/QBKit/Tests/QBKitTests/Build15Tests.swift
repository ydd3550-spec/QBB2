import XCTest
@testable import QBKit

/// QBB2-15: speed and strength fixes (each test names its item).
final class Build15Tests: XCTestCase {
    // Item 1: speech sync never copies an empty sound buffer.
    func testEmptyOrErrorCaptureReadsNothing() {
        XCTAssertEqual(SpeechSamples.readable(reported: 0, capacity: 1000), 0)
        XCTAssertEqual(SpeechSamples.readable(reported: -3, capacity: 1000), 0)
        XCTAssertEqual(SpeechSamples.readable(reported: 500, capacity: 0), 0)
    }

    func testCaptureNeverReadsPastTheBuffer() {
        XCTAssertEqual(SpeechSamples.readable(reported: 5000, capacity: 1000), 1000)
        XCTAssertEqual(SpeechSamples.readable(reported: 800, capacity: 1000), 800)
    }

    func testEmptyAndShortSoundIsNotUsable() {
        XCTAssertFalse(SpeechSamples.isUsable(count: 0, rate: 16_000))
        XCTAssertFalse(SpeechSamples.isUsable(count: 8_000, rate: 16_000))
        XCTAssertFalse(SpeechSamples.isUsable(count: 100, rate: 0))
        XCTAssertTrue(SpeechSamples.isUsable(count: 8_001, rate: 16_000))
    }
}
