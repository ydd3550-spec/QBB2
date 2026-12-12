import XCTest
@testable import QBKit

/// Audit 8: the spots that used `!` / `try!` keep their results without force operations.
final class ForceUnwrapFreeTests: XCTestCase {
    func testEpisodePatternsAllCompile() {
        XCTAssertNotNil(SubtitleEpisode.sxe)
        XCTAssertNotNil(SubtitleEpisode.nx)
        XCTAssertNotNil(SubtitleEpisode.seasonOnly)
        XCTAssertNotNil(SubtitleEpisode.episodeWords)
        XCTAssertNotNil(SubtitleEpisode.dashNumber)
        XCTAssertNil(SubtitleEpisode.regex("(unclosed"))
    }

    func testFoldersTreatEmptyAndMissingLanguageAsUnknown() {
        let folders = SubtitleFolders.group(languages: ["en", nil, "", "ar", "en"])
        let codes = folders.map(\.code)
        XCTAssertEqual(codes.first, "ar")
        XCTAssertTrue(codes.contains("und"))
        XCTAssertEqual(codes.last, "und")
    }
}
