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
