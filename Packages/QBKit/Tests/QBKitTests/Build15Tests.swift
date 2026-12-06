import XCTest
@testable import QBKit

/// QBB2-15: speed and strength fixes (each test names its item).
final class Build15Tests: XCTestCase {
    // Item 1: speech sync never copies an empty sound buffer.
    func testEmptyOrErrorCaptureReadsNothing() {
        XCTAssertEqual(SpeechSamples.readable(reported: 0, capacity: 1000), 0)
        XCTAssertEqual(SpeechSamples.readable(reported: -3, capacity: 1000), 0)
        XCTAssertEqual(SpeechSamples.readable(reported: 500, capacity: 0), 0)
    }

    func testCaptureNeverReadsPastTheBuffer() {
        XCTAssertEqual(SpeechSamples.readable(reported: 5000, capacity: 1000), 1000)
        XCTAssertEqual(SpeechSamples.readable(reported: 800, capacity: 1000), 800)
    }

    func testEmptyAndShortSoundIsNotUsable() {
        XCTAssertFalse(SpeechSamples.isUsable(count: 0, rate: 16_000))
        XCTAssertFalse(SpeechSamples.isUsable(count: 8_000, rate: 16_000))
        XCTAssertFalse(SpeechSamples.isUsable(count: 100, rate: 0))
        XCTAssertTrue(SpeechSamples.isUsable(count: 8_001, rate: 16_000))
    }
}

/// QBB2-15 item 2: VLC opens the file on the wanted sound track (no switch, no silence at the start).
final class Build15StartAudioTests: XCTestCase {
    func testOriginalOnly() {
        XCTAssertEqual(StartAudioLanguages.codes(original: "en", preferred: .original), ["en"])
        XCTAssertEqual(StartAudioLanguages.vlcOption(["en"]), ":audio-language=en")
    }

    func testDubFirstThenOriginalSameOrderAsThePick() {
        XCTAssertEqual(StartAudioLanguages.codes(original: "ja", preferred: .arabic), ["ar", "ja"])
        XCTAssertEqual(StartAudioLanguages.vlcOption(["ar", "ja"]), ":audio-language=ar,ja")
    }

    func testNoDuplicatesAndCantoneseMapping() {
        XCTAssertEqual(StartAudioLanguages.codes(original: "AR", preferred: .arabic), ["ar"])
        XCTAssertEqual(StartAudioLanguages.codes(original: "cn", preferred: .original), ["zh"])
    }

    func testNothingKnownAsksForNothing() {
        XCTAssertEqual(StartAudioLanguages.codes(original: nil, preferred: .original), [])
        XCTAssertEqual(StartAudioLanguages.codes(original: "", preferred: .original), [])
        XCTAssertEqual(StartAudioLanguages.codes(original: "x,y", preferred: .original), [])
        XCTAssertNil(StartAudioLanguages.vlcOption([]))
    }

    func testTheOptionTargetsTheSameTrackThePickWants() {
        // Whatever VLC starts on, the pick after the first frame is unchanged: it wants the dub first.
        let names = ["Track 1 - [English]", "Track 2 - [Arabic]"]
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: [1, 2], original: "en", preferred: .arabic), .pick(2))
        XCTAssertEqual(StartAudioLanguages.codes(original: "en", preferred: .arabic).first, "ar")
    }
}
