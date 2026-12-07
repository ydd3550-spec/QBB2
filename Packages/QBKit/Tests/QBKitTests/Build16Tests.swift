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

/// QBB2-16: a stall reloads only when nothing comes from anywhere (not while the player reads from the phone).
final class Build16StallTests: XCTestCase {
    func testNoReloadWhileServedFromThePhone() {
        XCTAssertFalse(StallReload.should(stalledFor: 20, fetchRate: 0, readRate: 900_000, aheadStored: 0, online: true))
        XCTAssertFalse(StallReload.should(stalledFor: 20, fetchRate: 0, readRate: 0, aheadStored: 40, online: true))
    }

    func testReloadWhenNothingArrives() {
        XCTAssertTrue(StallReload.should(stalledFor: 13, fetchRate: 1000, readRate: 0, aheadStored: 1, online: true))
        XCTAssertTrue(StallReload.should(stalledFor: 13, fetchRate: nil, readRate: nil, aheadStored: nil, online: true))
    }

    func testNotBeforeTwelveSecondsNorOffline() {
        XCTAssertFalse(StallReload.should(stalledFor: 11, fetchRate: 0, readRate: 0, aheadStored: nil, online: true))
        XCTAssertFalse(StallReload.should(stalledFor: 30, fetchRate: 0, readRate: 0, aheadStored: nil, online: false))
        XCTAssertFalse(StallReload.should(stalledFor: 30, fetchRate: 50_000, readRate: 0, aheadStored: nil, online: true))
    }
}

/// QBB2-16: played pieces stay on the phone up to a budget (rewinds and replays from disk).
final class Build16BudgetTests: XCTestCase {
    let mb: Int64 = 1_048_576

    func testPlayedPiecesAreKeptUnderTheBudget() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        // Played 0...400 MB, now at 400 MB: nothing dropped while under budget.
        let have = Set(0..<200)
        XCTAssertEqual(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 1000 * mb, have: have), [])
    }

    func testOverBudgetDropsTheFarthestOutsideTheWindowFirst() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(0..<200)   // 400 MB stored
        let drop = p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 390 * mb, have: have)
        XCTAssertEqual(drop, [0, 1, 2, 3, 4])   // 10 MB over: the five pieces from the very start
    }

    func testWindowIsNeverDroppedEvenOverBudget() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(150..<230)   // 300...460 MB, all within [300, 450] + 1 piece
        XCTAssertEqual(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 10 * mb, have: have).count, 3)
        XCTAssertTrue(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 10 * mb, have: have).allSatisfy { $0 > 226 })
    }

    func testPiecesAheadOfAnOldPositionAreKeptAfterARewind() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(0..<300)   // played to 600 MB, rewound to 20 MB
        XCTAssertEqual(p.evict(play: 20 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 1600 * mb, have: have), [])
    }

    func testKeepBehindIsThirtyMinutesCappedByProfileAndDisk() {
        // 1 MB/s film: 30 min = 1800 MB, capped at 1.5 GB.
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: false, freeBytes: nil), 1536 * mb)
        // 200 KB/s: 30 min = 351 MB (under the cap).
        XCTAssertEqual(ReadAhead.keepBehind(rate: 200_000, profile: .best, lowData: false, freeBytes: nil), 360_000_000)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .saver, lowData: false, freeBytes: nil), 300 * mb)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: true, freeBytes: nil), 300 * mb)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: false, freeBytes: 900 * mb), 300 * mb)
    }
}
