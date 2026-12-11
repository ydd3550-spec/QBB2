import XCTest
@testable import QBKit

/// QBB2-20 (build 47): with fill on, a film still showed black bars burned into the video (top and bottom ~5 %).
final class Build20FillBarsTests: XCTestCase {
    private let w = 256
    private let h = 144

    /// A grey frame: picture at `level`, black bars of the given rows/columns.
    private func frame(top: Int = 0, bottom: Int = 0, left: Int = 0, right: Int = 0, level: UInt8 = 120) -> [UInt8] {
        var px = [UInt8](repeating: level, count: w * h)
        for r in 0..<h {
            for c in 0..<w where r < top || r >= h - bottom || c < left || c >= w - right {
                px[r * w + c] = 6
            }
        }
        return px
    }

    func testLetterboxFound() {
        let f = frame(top: 8, bottom: 8)
        guard let i = BarScan.insets(luma: f, width: w, height: h) else { return XCTFail("bars not found") }
        XCTAssertEqual(i.top, 8.0 / 144.0 + BarScan.margin, accuracy: 0.0001)
        XCTAssertEqual(i.bottom, 8.0 / 144.0 + BarScan.margin, accuracy: 0.0001)
        XCTAssertEqual(i.left, 0)
        XCTAssertEqual(i.right, 0)
    }

    func testSubtitleInsideTheBottomBarIsNotPicture() {
        var f = frame(top: 10, bottom: 10)
        // White text in the middle of the bottom bar.
        for r in (h - 8)..<(h - 3) { for c in 90..<166 { f[r * w + c] = 235 } }
        guard let i = BarScan.insets(luma: f, width: w, height: h) else { return XCTFail("bars not found") }
        XCTAssertEqual(i.bottom, 10.0 / 144.0 + BarScan.margin, accuracy: 0.0001)
    }

    func testNoBars() {
        XCTAssertEqual(BarScan.insets(luma: frame(), width: w, height: h), FrameInsets.zero)
    }

    func testDarkPictureIsNotTrusted() {
        XCTAssertNil(BarScan.insets(luma: frame(level: 10), width: w, height: h), "a black frame (a fade)")
        XCTAssertNil(BarScan.insets(luma: frame(top: 8, bottom: 8, level: 26), width: w, height: h), "a night scene")
    }

    func testOneDarkSideIsMostlyScene() {
        guard let i = BarScan.insets(luma: frame(top: 30), width: w, height: h) else { return XCTFail() }
        XCTAssertLessThanOrEqual(i.top, 0.02 + 0.0001, "a dark sky alone is not cut away")
        guard let j = BarScan.insets(luma: frame(left: 6), width: w, height: h) else { return XCTFail() }
        XCTAssertEqual(j.left, 6.0 / 256.0 + BarScan.margin, accuracy: 0.0001, "a thin dark column of a rip is")
    }

    func testPillarbox() {
        guard let i = BarScan.insets(luma: frame(left: 32, right: 32), width: w, height: h) else { return XCTFail() }
        XCTAssertEqual(i.left, 32.0 / 256.0 + BarScan.margin, accuracy: 0.0001)
        XCTAssertEqual(i.right, 32.0 / 256.0 + BarScan.margin, accuracy: 0.0001)
    }

    func testObservationFromACutPicture() {
        // VLC drew the middle 80 % of the height; the sample found 5 % bars inside it.
        let shown = FrameArea(x: 0, y: 0.1, width: 1, height: 0.8)
        let o = BarScan.observe(FrameInsets(top: 0.05, bottom: 0.05), shown: shown)
        XCTAssertEqual(o.insets.top, 0.14, accuracy: 0.0001)
        XCTAssertEqual(o.insets.bottom, 0.14, accuracy: 0.0001)
        XCTAssertFalse(o.boundTop)
        // Picture right at the cut's edge: only an upper bound there.
        let p = BarScan.observe(.zero, shown: shown)
        XCTAssertTrue(p.boundTop && p.boundBottom)
        XCTAssertFalse(p.boundLeft || p.boundRight)
    }

    func testTrackerNeedsAgreementToCutMore() {
        var t = BarTracker()
        let bars = BarObservation(insets: FrameInsets(top: 0.06, bottom: 0.06))
        XCTAssertFalse(t.feed(bars), "one sample never zooms")
        XCTAssertTrue(t.feed(bars))
        XCTAssertEqual(t.accepted.top, 0.06, accuracy: 0.001)
        // One dark shot with a bigger "bar" does not cut more.
        XCTAssertFalse(t.feed(BarObservation(insets: FrameInsets(top: 0.2, bottom: 0.2))))
        XCTAssertEqual(t.accepted.top, 0.06, accuracy: 0.001)
        // Picture found in the bar gives it back at once.
        XCTAssertTrue(t.feed(BarObservation(insets: FrameInsets(top: 0.01, bottom: 0.01))))
        XCTAssertEqual(t.accepted.top, 0.01, accuracy: 0.001)
    }

    func testTrackerKeepsCutWhenBarIsOutOfSight() {
        var t = BarTracker()
        let bars = BarObservation(insets: FrameInsets(top: 0.12, bottom: 0.12))
        t.feed(bars)
        t.feed(bars)
        // Now VLC draws inside the cut: picture at the cut's edge is a bound, not "no bars".
        let o = BarScan.observe(.zero, shown: FrameArea(x: 0, y: 0.13, width: 1, height: 0.74))
        XCTAssertFalse(t.feed(o))
        XCTAssertFalse(t.feed(o))
        XCTAssertEqual(t.accepted.top, 0.12, accuracy: 0.001)
    }

    func testFillRectWithoutBarsMatchesTheOldCut() {
        // 1920x1080 on a 2.167 screen: full width, centred height.
        guard let r = FillCropRect.make(screenWidth: 2048, screenHeight: 945, videoWidth: 1920, videoHeight: 1080)
        else { return XCTFail() }
        XCTAssertEqual(r.width, 1920)
        XCTAssertEqual(r.height, 886)
        XCTAssertEqual(r.x, 0)
        XCTAssertEqual(r.y, 97)
        XCTAssertEqual(r.geometry, "1920x886+0+97")
    }

    func testFillRectInsideTheBars() {
        // 2.4:1 film in a 1920x1080 file (bars 140 px each) on a 2.167 screen: the cut stays inside the picture.
        let bars = FrameInsets(top: 140.0 / 1080.0, bottom: 140.0 / 1080.0)
        guard let r = FillCropRect.make(screenWidth: 2048, screenHeight: 945, videoWidth: 1920, videoHeight: 1080, bars: bars)
        else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(r.y, 140)
        XCTAssertLessThanOrEqual(r.y + r.height, 1080 - 140)
        XCTAssertEqual(Double(r.width) / Double(r.height), 2048.0 / 945.0, accuracy: 0.01)
        // A thin dark column on the left is cut too.
        let left = FrameInsets(top: 0.06, bottom: 0.06, left: 0.03)
        guard let s = FillCropRect.make(screenWidth: 2048, screenHeight: 945, videoWidth: 1280, videoHeight: 720, bars: left)
        else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(s.x, Int(1280 * 0.03))
        XCTAssertGreaterThanOrEqual(s.y, Int(720 * 0.06))
        XCTAssertLessThanOrEqual(s.y + s.height, 720 - Int(720 * 0.06))
        XCTAssertNil(FillCropRect.make(screenWidth: 0, screenHeight: 945, videoWidth: 1280, videoHeight: 720))
    }
}

/// QBB2-65: the fill made by moving VLC's view, not by libVLC's crop.
final class Build65FillZoomTests: XCTestCase {
    func testWideScreenFilledByScope() {
        // 16:9 film on a 2048×945 landscape phone: fitted 1680×945, enlarged to the screen's width.
        guard let z = FillZoom.make(viewWidth: 2048, viewHeight: 945, videoWidth: 1920, videoHeight: 1080, cover: true)
        else { return XCTFail() }
        XCTAssertEqual(z.scale, 2048.0 / 1680.0, accuracy: 0.001)
        XCTAssertEqual(z.centerX, 1024, accuracy: 0.01)
        XCTAssertEqual(z.centerY, 472.5, accuracy: 0.01)
        XCTAssertEqual(z.width / z.height, 2048.0 / 945.0, accuracy: 0.001)
    }

    func testBurnedBarsAreCoveredAndCentred() {
        let bars = FrameInsets(top: 0.12, bottom: 0.08)
        guard let z = FillZoom.make(viewWidth: 2048, viewHeight: 945, videoWidth: 1920, videoHeight: 1080, bars: bars,
                                    cover: true) else { return XCTFail() }
        // Real area 1680 × 756 on screen: enlarged so both sides cover.
        XCTAssertEqual(z.scale, max(2048.0 / 1680.0, 945.0 / 756.0), accuracy: 0.001)
        // The real area sits 0.02 × 945 points below the centre: the view moves up by k times that.
        XCTAssertEqual(z.centerY, 472.5 - z.scale * (0.02 * 945), accuracy: 0.01)
    }

    func testFitCropNeverShrinksAndNoSize() {
        guard let z = FillZoom.make(viewWidth: 1000, viewHeight: 1000, videoWidth: 1920, videoHeight: 1080,
                                    cover: false) else { return XCTFail() }
        XCTAssertEqual(z.scale, 1, accuracy: 0.0001)
        XCTAssertNil(FillZoom.make(viewWidth: 1000, viewHeight: 1000, videoWidth: 0, videoHeight: 1080, cover: true))
    }
}
