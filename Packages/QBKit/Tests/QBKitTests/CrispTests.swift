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

final class AwardsLineTests: XCTestCase {
    func testOscarsFirst() {
        XCTAssertEqual(AwardsLine.line("Won 4 Oscars. 152 wins & 345 nominations total", arabic: true), "فاز بـ 4 أوسكار")
        XCTAssertEqual(AwardsLine.line("Won 1 Oscar. 10 wins total", arabic: false), "Won 1 Oscar")
    }

    func testEmmys() {
        XCTAssertEqual(AwardsLine.line("Won 16 Primetime Emmys. 172 wins & 269 nominations total", arabic: true), "فاز بـ 16 إيمي")
    }

    func testWinsAndNominations() {
        XCTAssertEqual(AwardsLine.line("Nominated for 7 Oscars. 21 wins & 43 nominations total", arabic: true), "21 جائزة و 43 ترشيحاً")
        XCTAssertEqual(AwardsLine.line("4 wins & 2 nominations", arabic: true), "4 جوائز و ترشيحان")
        XCTAssertEqual(AwardsLine.line("1 win", arabic: true), "جائزة واحدة")
        XCTAssertEqual(AwardsLine.line("3 nominations", arabic: false), "3 nominations")
        XCTAssertEqual(AwardsLine.line("Nominated for 2 Oscars.", arabic: true), "مرشح لـ 2 أوسكار")
    }

    func testNothing() {
        XCTAssertNil(AwardsLine.line(nil, arabic: true))
        XCTAssertNil(AwardsLine.line("N/A", arabic: true))
        XCTAssertNil(AwardsLine.line("", arabic: false))
    }
}

final class SubtitleLookTests: XCTestCase {
    func testOldSavedLookStillLoadsWithWhiteAtTheBottom() throws {
        let old = #"{"size":"large","style":"box","language":"en"}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(SubtitleSettings.self, from: old)
        XCTAssertEqual(s.size, .large)
        XCTAssertEqual(s.color, .white)
        XCTAssertEqual(s.lift, 0)
        XCTAssertEqual(s.boxOpacity, 0.72, accuracy: 0.0001)
    }

    func testColourLiftAndBoxSurviveSavingAndStayInRange() throws {
        var s = SubtitleSettings()
        s.color = .yellow
        s.lift = 1.7
        s.boxOpacity = 0.05
        XCTAssertEqual(s.lift, 1)
        XCTAssertEqual(s.boxOpacity, 0.2, accuracy: 0.0001)
        s.lift = 0.4
        let back = try JSONDecoder().decode(SubtitleSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.color, .yellow)
    }
}
