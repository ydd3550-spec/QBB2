import XCTest
@testable import QBKit

final class LibrarySortTests: XCTestCase {
    private func m(_ id: Int, _ t: String, _ d: String?) -> MediaItem { MediaItem(tmdbID: id, kind: .movie, title: t, date: d) }

    func testRecentKeepsSavedOrder() {
        let l = [m(1, "B", "2020-01-01"), m(2, "A", "2024-01-01")]
        XCTAssertEqual(LibrarySort.recent.apply(l).map(\.tmdbID), [1, 2])
    }

    func testTitleAlphabetical() {
        let l = [m(1, "Zodiac", nil), m(2, "alien", nil), m(3, "Batman", nil)]
        XCTAssertEqual(LibrarySort.title.apply(l).map(\.tmdbID), [2, 3, 1])
    }

    func testYearNewestFirstUnknownLastStable() {
        let l = [m(1, "a", nil), m(2, "b", "2019-05-01"), m(3, "c", "2024-02-02"), m(4, "d", "2019-01-01")]
        XCTAssertEqual(LibrarySort.year.apply(l).map(\.tmdbID), [3, 2, 4, 1])
    }
}
