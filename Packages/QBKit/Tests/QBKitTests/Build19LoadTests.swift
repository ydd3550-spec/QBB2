import XCTest
@testable import QBKit

/// QBB2-19: nothing played on build 37/38 (every HdHub link: "بطيء جدًا" / "ما اشتغل", MB/s coming in, no picture).
/// VLC opens an MKV by reading its start on one connection and then its index (Cues, at the end of the file) on a
/// second one, while the first stays open. Since QBB2-16 the play position ignores reads in the file's last part
/// while another connection reads, and the cache stopped every fetch outside the window around the play position:
/// the end piece VLC waited for was asked for and stopped again at once, every time.
final class Build19LoadTests: XCTestCase {
    private let size: Int64 = 3_446_711_255   // The Mentalist S01E01 1080p, HdHub (PixelDrain / FSL)
    private let mb: Int64 = 1_048_576

    private func ids() -> (ObjectIdentifier, ObjectIdentifier) {
        (ObjectIdentifier(NSObject.self), ObjectIdentifier(NSString.self))
    }

    /// The exact open of an MKV: connection A reads the start, connection B the index at the end. The play position
    /// stays at the start (QBB2-16 rule, kept), and the end piece B waits for is no longer stopped.
    func testIndexReadAtTheEndIsNotStoppedWhileTheFirstConnectionStaysOpen() {
        let plan = ChunkPlan(fileSize: size)
        var readers = ReaderSet()
        let (a, b) = ids()
        readers.start(a, at: 0)
        readers.move(a, to: 6 * mb)
        let cues = size - 900_000
        readers.start(b, at: cues)
        let play = readers.play(size: size)!
        XCTAssertEqual(play, 6 * mb, "the index read never moves the play position")
        let ahead = ChunkPlan.bytes(seconds: 300, rate: nil)
        let tail = plan.chunk(at: cues)
        let fetching = [plan.chunk(at: play), plan.chunk(at: play) + 1, tail]
        // Build 36-38: the window alone, so the end piece was stopped (the bug).
        XCTAssertEqual(plan.stale(fetching: fetching, play: play, ahead: ahead, needed: []), [tail])
        // Now: the piece a reader reads (or waits on) is never stopped.
        let waiting = WaitList()
        waiting.add(offset: cues) {}
        let needed = plan.needed(offsets: readers.offsets + waiting.offsets)
        XCTAssertTrue(needed.contains(tail))
        XCTAssertEqual(plan.stale(fetching: fetching, play: play, ahead: ahead, needed: needed), [])
    }

    /// A piece left from before a seek that nobody reads any more is still stopped (the old rule holds).
    func testFarPieceNobodyNeedsIsStillStopped() {
        let plan = ChunkPlan(fileSize: size)
        let play: Int64 = 1200 * mb
        let ahead = ChunkPlan.bytes(seconds: 300, rate: nil)
        let old = plan.chunk(at: 10 * mb)
        let near = plan.chunk(at: play)
        let needed = plan.needed(offsets: [play])
        XCTAssertEqual(plan.stale(fetching: [old, near], play: play, ahead: ahead, needed: needed), [old])
    }

    /// The pieces needed: the one at each offset and the next; nothing past the end of the file.
    func testNeededPieces() {
        let plan = ChunkPlan(fileSize: 10 * mb, chunkSize: 2 * mb)
        XCTAssertEqual(plan.needed(offsets: [0]), [0, 1])
        XCTAssertEqual(plan.needed(offsets: [9 * mb]), [4])
        XCTAssertEqual(plan.needed(offsets: [3 * mb, 9 * mb, -5, 11 * mb]), [1, 2, 4])
        XCTAssertEqual(ChunkPlan(fileSize: 0).needed(offsets: [0]), [])
    }

    /// The readers' offsets (the index reader included) and the waiting reads' offsets are exposed for that.
    func testOffsetsListEveryReaderAndWaiter() {
        var readers = ReaderSet()
        let (a, b) = ids()
        readers.start(a, at: 5)
        readers.start(b, at: size - 10)
        XCTAssertEqual(Set(readers.offsets), [5, size - 10])
        readers.end(b)
        XCTAssertEqual(readers.offsets, [5])
        let w = WaitList()
        w.add(offset: 7) {}
        w.add(offset: 9) {}
        XCTAssertEqual(w.offsets, [7, 9])
    }

    /// Every try has a hard end a few seconds after its own time (the next link starts then, whatever it waited
    /// on), and his own pick too.
    func testEveryTryHasAHardLimit() {
        XCTAssertEqual(TryBudget.hardLimit(20), 26)
        XCTAssertEqual(TryBudget.hardLimit(12), 18)
        XCTAssertEqual(TryBudget.hardLimit(25), 31)
        XCTAssertEqual(TryBudget.hardLimit(0), 7)
        var left = TryBudget.total
        var n = 0
        while let t = TryBudget.timeout(attempt: n + 1, left: left) {
            XCTAssertLessThanOrEqual(TryBudget.hardLimit(t), t + TryBudget.grace)
            left -= t
            n += 1
        }
        XCTAssertGreaterThan(n, 1, "the budget reaches more than one link")
    }
}
