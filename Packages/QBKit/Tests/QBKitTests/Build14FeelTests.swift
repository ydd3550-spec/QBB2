import XCTest
@testable import QBKit

/// QBB2-14 (feel): the release speed handed to the closing / spring-back animation.
final class Build14FeelTests: XCTestCase {
    func testFlickTowardTheTargetIsPositiveShareOfTheDistance() {
        XCTAssertEqual(FlingMotion.relativeVelocity(1200, distance: 600), 2, accuracy: 0.0001)
    }

    func testMovingAwayFromTheTargetIsNegative() {
        XCTAssertEqual(FlingMotion.relativeVelocity(-300, distance: 100), -3, accuracy: 0.0001)
    }

    func testDirectionOfTheDistanceDoesNotFlipTheSign() {
        XCTAssertEqual(FlingMotion.relativeVelocity(500, distance: -250), 2, accuracy: 0.0001)
    }

    func testNoDistanceOrBadInputGivesRest() {
        XCTAssertEqual(FlingMotion.relativeVelocity(900, distance: 0), 0)
        XCTAssertEqual(FlingMotion.relativeVelocity(900, distance: 0.5), 0)
        XCTAssertEqual(FlingMotion.relativeVelocity(.nan, distance: 300), 0)
        XCTAssertEqual(FlingMotion.relativeVelocity(.infinity, distance: 300), 0)
        XCTAssertEqual(FlingMotion.relativeVelocity(200, distance: .infinity), 0)
    }

    func testWildFlickIsClamped() {
        XCTAssertEqual(FlingMotion.relativeVelocity(9000, distance: 20), 12)
        XCTAssertEqual(FlingMotion.relativeVelocity(-9000, distance: 20), -12)
        XCTAssertEqual(FlingMotion.relativeVelocity(9000, distance: 20, limit: 5), 5)
    }

    func testStillFingerGivesRest() {
        XCTAssertEqual(FlingMotion.relativeVelocity(0, distance: 400), 0)
    }
}

/// QBB2-14 (graceful degradation): a bad address from a streaming service never crashes the app.
final class Build14SafeURLTests: XCTestCase {
    func testNormalAddressIsUnchangedAndKeepsItsQuery() {
        let r = DebridAPI.get("https://api.real-debrid.com/rest/1.0/torrents/info/ABC123", key: "k", query: [("a", "1")])
        XCTAssertEqual(r.url?.absoluteString, "https://api.real-debrid.com/rest/1.0/torrents/info/ABC123?a=1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer k")
    }

    func testIdWithASpaceDoesNotCrash() {
        let r = DebridAPI.get("https://api.real-debrid.com/rest/1.0/torrents/info/AB C", key: "k")
        XCTAssertNotNil(r.url)
        let f = DebridAPI.form("https://api.real-debrid.com/rest/1.0/torrents/selectFiles/x y", key: "k", fields: [("files", "all")])
        XCTAssertNotNil(f.url)
        XCTAssertEqual(f.httpMethod, "POST")
    }

    func testGarbageFallsBackToAnAddressThatSimplyFails() {
        XCTAssertNotNil(DebridAPI.safeURL("").absoluteString)
        XCTAssertNotNil(DebridAPI.safeURL("http://[::1").absoluteString)
    }
}
