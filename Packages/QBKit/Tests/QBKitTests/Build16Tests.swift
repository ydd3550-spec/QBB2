import XCTest
@testable import QBKit

/// QBB2-16: the play position follows the newest reader, never an older one draining or an index read.
final class Build16ReaderTests: XCTestCase {
    final class Conn {}
    let size: Int64 = 10_000 * 1_048_576

    func testNewestReaderWinsOverOlderOneStillDraining() {
        let a = Conn(), b = Conn()
        var r = ReaderSet()
        r.start(ObjectIdentifier(a), at: 500 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 500 * 1_048_576)
        // He rewinds: VLC opens a new connection at 100 MB while the old one still reads on.
        r.start(ObjectIdentifier(b), at: 100 * 1_048_576)
        r.move(ObjectIdentifier(a), to: 502 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 100 * 1_048_576)
        r.move(ObjectIdentifier(b), to: 101 * 1_048_576)
        r.move(ObjectIdentifier(a), to: 503 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 101 * 1_048_576)
        r.end(ObjectIdentifier(a))
        XCTAssertEqual(r.play(size: size), 101 * 1_048_576)
    }

    func testIndexReadNearTheEndNeverMovesThePosition() {
        let a = Conn(), idx = Conn()
        var r = ReaderSet()
        r.start(ObjectIdentifier(a), at: 50 * 1_048_576)
        r.start(ObjectIdentifier(idx), at: size - 2 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 50 * 1_048_576)
        // Only the end is read (he jumped to the last minute): it is followed.
        r.end(ObjectIdentifier(a))
        XCTAssertEqual(r.play(size: size), size - 2 * 1_048_576)
        r.end(ObjectIdentifier(idx))
        XCTAssertNil(r.play(size: size))
    }

    func testTailIsTwoPercentBetweenFourAndSixtyFourMB() {
        XCTAssertTrue(ReaderSet.isTail(size - 64 * 1_048_576, size: size))
        XCTAssertFalse(ReaderSet.isTail(size - 65 * 1_048_576, size: size))
        let small: Int64 = 100 * 1_048_576
        XCTAssertTrue(ReaderSet.isTail(small - 4 * 1_048_576, size: small))
        XCTAssertFalse(ReaderSet.isTail(small - 5 * 1_048_576, size: small))
        XCTAssertFalse(ReaderSet.isTail(0, size: 0))
    }
}
