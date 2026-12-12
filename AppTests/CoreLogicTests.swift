import XCTest
import SwiftUI
import UIKit
@testable import QB

/// Audit 11: unit tests for logic that lives in the app target (QBKit has its own 580+ tests).
final class CoreLogicTests: XCTestCase {
    // MARK: Format.digits (Arabic-Indic and Persian digits from TMDB -> 0-9)

    func testDigitsAreWestern() {
        XCTAssertEqual(Format.digits("٢٠٠٤"), "2004")
        XCTAssertEqual(Format.digits("۲۰۲۴ و ١٢"), "2024 و 12")
        XCTAssertEqual(Format.digits("Season 3"), "Season 3")
        XCTAssertEqual(Format.digits(""), "")
    }

    // MARK: Services.message (Audit 6: one switch over AppError)

    func testMessagesFollowTheUnifiedError() {
        XCTAssertEqual(Services.message(URLError(.notConnectedToInternet)), L("ما فيه اتصال بالإنترنت"))
        XCTAssertEqual(Services.message(URLError(.timedOut)), L("صار خطأ في تحميل البيانات"))
        XCTAssertEqual(Services.message(CancellationError()), L("صار خطأ في تحميل البيانات"))
    }

    // MARK: Theme contrast (Audit 12: every text level is at least 4.5:1 on black)

    private func contrastOnBlack(_ color: Color) -> Double {
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getWhite(&white, alpha: &alpha)
        let channel = Double(white * alpha)   // composited over black
        let linear = channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        return (linear + 0.05) / 0.05
    }

    func testTextLevelsPassAAOnBlack() {
        XCTAssertGreaterThanOrEqual(contrastOnBlack(Theme.text), 4.5)
        XCTAssertGreaterThanOrEqual(contrastOnBlack(Theme.text2), 4.5)
        XCTAssertGreaterThanOrEqual(contrastOnBlack(Theme.text3), 4.5)
    }
}
