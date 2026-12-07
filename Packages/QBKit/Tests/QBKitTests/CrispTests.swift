import XCTest
@testable import QBKit

/// QBB2-18: image URLs that stay sharp.
final class CrispImageTests: XCTestCase {
    func testSVGLogoIsAskedForAsPNG() {
        XCTAssertEqual(TMDBImage.url("/abc.svg", .logo, pixelWidth: 400)?.absoluteString,
                       "https://image.tmdb.org/t/p/w500/abc.png")
        XCTAssertEqual(TMDBImage.url("abc.SVG", .logo, pixelWidth: 900)?.absoluteString,
                       "https://image.tmdb.org/t/p/original/abc.png")
        XCTAssertEqual(TMDBImage.url("/abc.png", .logo, pixelWidth: 100)?.absoluteString,
                       "https://image.tmdb.org/t/p/w154/abc.png")
        XCTAssertNil(TMDBImage.rasterPath(""))
    }

    func testSizesNeverUnderTheScreenPixels() {
        // 3x screen: a 120 pt poster needs 360 px -> w500, a 393 pt backdrop 1179 px -> w1280, a 72 pt face -> h632.
        XCTAssertEqual(TMDBImage.size(for: .poster, pixelWidth: 360), "w500")
        XCTAssertEqual(TMDBImage.size(for: .backdrop, pixelWidth: 1179), "w1280")
        XCTAssertEqual(TMDBImage.size(for: .backdrop, pixelWidth: 1290), "original")
        XCTAssertEqual(TMDBImage.size(for: .profile, pixelWidth: 216), "h632")
        XCTAssertEqual(TMDBImage.size(for: .still, pixelWidth: 384), "original")
    }
}
