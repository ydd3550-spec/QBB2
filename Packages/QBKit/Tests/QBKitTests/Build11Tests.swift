import Foundation
import XCTest
@testable import QBKit

/// QBB2-11 item 1: the player read VLC (tracks, size, frame counts) on the main thread while VLC's own threads were
/// building the picture output and waiting for the main thread: both waited for each other, the app froze on the
/// preparing screen (black on X) and iOS closed it. Reads now go through OffMainReader: the caller never waits.
final class OffMainReaderTests: XCTestCase {
    func testCallerNeverWaitsForAStuckRead() {
        let deliver = DispatchQueue(label: "t.deliver")
        let reader = OffMainReader<Int>(label: "t.read", deliverOn: deliver)
        let gate = DispatchSemaphore(value: 0)
        let started = Date()
        let accepted = reader.request({ gate.wait(); return 7 }, then: { _ in })
        // The read is stuck (like VLC holding its lock), yet the call came back at once.
        XCTAssertTrue(accepted)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2)
        gate.signal()
    }

    func testReadsDoNotPileUpWhileOneIsStuck() {
        let deliver = DispatchQueue(label: "t.deliver2")
        let reader = OffMainReader<Int>(label: "t.read2", deliverOn: deliver)
        let gate = DispatchSemaphore(value: 0)
        let got = expectation(description: "first value delivered")
        XCTAssertTrue(reader.request({ gate.wait(); return 1 }, then: { v in XCTAssertEqual(v, 1); got.fulfill() }))
        // Four ticks while the first read is stuck: none is queued behind it.
        for _ in 0..<4 { XCTAssertFalse(reader.request({ 99 }, then: { _ in XCTFail("piled-up read ran") })) }
        XCTAssertTrue(reader.isBusy)
        gate.signal()
        wait(for: [got], timeout: 2)
        // Free again: the next tick reads.
        let next = expectation(description: "next read")
        let deadline = Date().addingTimeInterval(2)
        while reader.isBusy && Date() < deadline { usleep(5_000) }
        XCTAssertTrue(reader.request({ 2 }, then: { v in XCTAssertEqual(v, 2); next.fulfill() }))
        wait(for: [next], timeout: 2)
    }

    /// X on the preparing screen: once the player is closed nothing from a read still running reaches it.
    func testNothingIsDeliveredAfterCancelDuringLoad() {
        let deliver = DispatchQueue(label: "t.deliver3")
        let reader = OffMainReader<Int>(label: "t.read3", deliverOn: deliver)
        let gate = DispatchSemaphore(value: 0)
        let ran = expectation(description: "read finished")
        XCTAssertTrue(reader.request({ gate.wait(); ran.fulfill(); return 5 }, then: { _ in XCTFail("delivered after close") }))
        reader.cancel()
        XCTAssertFalse(reader.request({ 6 }, then: { _ in XCTFail("read after close") }))
        gate.signal()
        wait(for: [ran], timeout: 2)
        // Give a late delivery the chance to (wrongly) arrive.
        let settle = expectation(description: "settle")
        deliver.asyncAfter(deadline: .now() + 0.2) { settle.fulfill() }
        wait(for: [settle], timeout: 2)
    }
}

/// QBB2-11 item 6: the translate button (Apple's on-device translation). Pure parts: when to offer it and how the
/// text is cut and put back together so nothing is lost or half translated.
final class TranslationTextTests: XCTestCase {
    func testOfferedOnlyWhenTheTextIsInAnotherLanguage() {
        XCTAssertTrue(TranslationText.offer(detected: "ko", appLanguage: "ar", text: "어느 날 갑자기 사라진 동생을 찾아 나선 형의 이야기"))
        XCTAssertTrue(TranslationText.offer(detected: "tr", appLanguage: "en", text: "Bir adam kaybolan kardeşini aramaya başlar ve her şey değişir."))
        XCTAssertTrue(TranslationText.offer(detected: "zh-Hant", appLanguage: "ar", text: "一個男人開始尋找他失蹤的弟弟，一切都改變了。"))
        XCTAssertFalse(TranslationText.offer(detected: "ar", appLanguage: "ar", text: "رجل يبحث عن أخيه المفقود وتتغير حياته كلها."))
        XCTAssertFalse(TranslationText.offer(detected: "en-US", appLanguage: "en", text: "A man searches for his missing brother and everything changes."))
        // Unknown language, or a few words only: no button.
        XCTAssertFalse(TranslationText.offer(detected: nil, appLanguage: "ar", text: "A man searches for his brother and more."))
        XCTAssertFalse(TranslationText.offer(detected: "en", appLanguage: "ar", text: "OK"))
    }

    func testParagraphBreaksAreKeptExactly() {
        let text = "First paragraph here.\n\nSecond one, 1994.\nThird line by Bong Joon-ho."
        let pieces = TranslationText.split(text)
        XCTAssertEqual(pieces.map(\.text), ["First paragraph here.", "Second one, 1994.", "Third line by Bong Joon-ho."])
        XCTAssertEqual(TranslationText.join(pieces, ["أ.", "ب، 1994.", "ج بونغ جون هو."]), "أ.\n\nب، 1994.\nج بونغ جون هو.")
    }

    func testLongParagraphIsCutAtSentenceEndsAndPutBackWhole() {
        let sentence = "This is one sentence of a long biography that keeps going for a while. "
        let text = String(repeating: sentence, count: 30).trimmingCharacters(in: .whitespaces)
        let pieces = TranslationText.split(text, maxLength: 400)
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertTrue(pieces.allSatisfy { $0.text.count <= 400 })
        // Joining the untranslated pieces gives back the exact text: nothing lost, nothing doubled.
        XCTAssertEqual(TranslationText.join(pieces, pieces.map(\.text)), text)
    }

    func testAMissingPieceKeepsTheOriginal() {
        let pieces = TranslationText.split("One.\n\nTwo.")
        XCTAssertNil(TranslationText.join(pieces, ["واحد."]), "half translated text is never shown")
        XCTAssertNil(TranslationText.join(pieces, ["واحد.", "  "]))
    }

    func testOneVeryLongSentenceIsStillCut() {
        let text = String(repeating: "word ", count: 400).trimmingCharacters(in: .whitespaces)
        let pieces = TranslationText.split(text, maxLength: 300)
        XCTAssertTrue(pieces.allSatisfy { $0.text.count <= 300 })
        XCTAssertEqual(TranslationText.join(pieces, pieces.map(\.text)), text)
    }
}
