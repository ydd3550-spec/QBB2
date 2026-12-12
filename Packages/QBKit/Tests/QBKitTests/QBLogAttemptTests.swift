import XCTest
@testable import QBKit

/// Audit 13: `QBLog.attempt` returns the value, or nil after logging, exactly where `try?` returned nil.
final class QBLogAttemptTests: XCTestCase {
    func testReturnsValueOrNil() async {
        let ok = await QBLog.attempt("tests", "ok", { 42 })
        XCTAssertEqual(ok, 42)
        let failed: Int? = await QBLog.attempt("tests", "fails", { throw AppError.offline })
        XCTAssertNil(failed)
        let cancelled: Int? = await QBLog.attempt("tests", "cancelled", { throw CancellationError() })
        XCTAssertNil(cancelled)
    }
}
