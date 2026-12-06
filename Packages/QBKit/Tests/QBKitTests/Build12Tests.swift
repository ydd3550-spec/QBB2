import Foundation
import XCTest
@testable import QBKit

/// QBB2-12: the crash while watching (stack overflow when the stream cache freed its waiting reads).
final class WaitListTests: XCTestCase {
    /// A read that waits through a very long stall (hundreds of thousands of data pieces arriving for other parts of
    /// the film) is still one box: freeing the list afterwards is flat, and the read runs once when its bytes come.
    func testLongWaitNeverGrowsAndFreesFlat() {
        let list = WaitList()
        var ran = 0
        list.add(offset: 10) { ran += 1 }
        for _ in 0..<300_000 { list.wake { _ in false } }
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(ran, 0)
        list.wake { $0 == 10 }
        XCTAssertEqual(ran, 1)
        XCTAssertEqual(list.count, 0)
    }

    /// Closing the film with a read that waited a long time (the exact crash path): no deep chain to free.
    func testCloseAfterLongWaitDoesNotOverflowOnASmallStack() {
        let done = expectation(description: "closed")
        // A 512 KB thread like the cache's dispatch thread on the phone.
        let t = Thread {
            let list = WaitList()
            var ran = 0
            for i in 0..<4 { list.add(offset: Int64(i)) { ran += 1 } }
            for _ in 0..<200_000 { list.wake { _ in false } }
            list.runAll()
            XCTAssertEqual(ran, 4)
            done.fulfill()
        }
        t.stackSize = 512 * 1024
        t.start()
        wait(for: [done], timeout: 60)
    }

    /// A reader whose connection is gone is dropped (never run, never kept).
    func testDeadReaderIsDropped() {
        let list = WaitList()
        var alive = true
        var ran = 0
        list.add(offset: 5, alive: { alive }) { ran += 1 }
        list.wake { _ in false }
        XCTAssertEqual(list.count, 1)
        alive = false
        list.wake { _ in true }
        XCTAssertEqual(list.count, 0)
        XCTAssertEqual(ran, 0)
    }

    /// A read that runs and has to wait again (part of its range came) lands back in the list for the next wake.
    func testRunningWaiterCanWaitAgain() {
        let list = WaitList()
        var runs = 0
        func reader() {
            runs += 1
            if runs < 3 { list.add(offset: Int64(runs)) { reader() } }
        }
        list.add(offset: 0) { reader() }
        list.wake { _ in true }
        XCTAssertEqual(runs, 1)
        XCTAssertEqual(list.count, 1)
        list.wake { _ in true }
        list.wake { _ in true }
        XCTAssertEqual(runs, 3)
        XCTAssertEqual(list.count, 0)
    }

    /// Only the ready ones run; the rest keep waiting in order.
    func testOnlyReadyRun() {
        let list = WaitList()
        var order: [Int64] = []
        for o in [1, 2, 3, 4] as [Int64] { list.add(offset: o) { order.append(o) } }
        list.wake { $0 % 2 == 0 }
        XCTAssertEqual(order, [2, 4])
        XCTAssertEqual(list.count, 2)
        list.runAll()
        XCTAssertEqual(order, [2, 4, 1, 3])
        XCTAssertTrue(list.isEmpty)
    }
}
