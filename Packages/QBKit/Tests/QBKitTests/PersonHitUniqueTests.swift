import XCTest
@testable import QBKit

/// Audit 10: actors found by several search answers appear once, in the order the answers came.
final class PersonHitUniqueTests: XCTestCase {
    private func hit(_ id: Int, _ name: String) -> PersonHit {
        PersonHit(id: id, name: name, profilePath: nil, department: "Acting", popularity: 1, knownFor: [])
    }

    func testKeepsFirstCopyInAnswerOrder() {
        let arabic = [hit(1, "أ"), hit(2, "ب")]
        let english = [hit(2, "B"), hit(3, "C"), hit(1, "A")]
        let out = PersonHit.unique([arabic, english])
        XCTAssertEqual(out.map(\.id), [1, 2, 3])
        XCTAssertEqual(out.map(\.name), ["أ", "ب", "C"])
    }

    func testEmptyLists() {
        XCTAssertTrue(PersonHit.unique([]).isEmpty)
        XCTAssertTrue(PersonHit.unique([[], []]).isEmpty)
    }
}
