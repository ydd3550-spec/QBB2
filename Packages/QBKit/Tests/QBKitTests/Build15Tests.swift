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

/// QBB2-15 item 3: the progress bar grabs the knob where it is and can be cancelled.
final class Build15ScrubTests: XCTestCase {
    func testTouchNearTheKnobDoesNotJump() {
        // Knob at 40% of 300 pt = 120 pt; finger lands at 132 pt.
        let d = ScrubDrag(startX: 132, fraction: 0.4, width: 300)
        XCTAssertTrue(d.grabbedKnob)
        XCTAssertEqual(d.fraction(atX: 132), 0.4, accuracy: 0.0001)
    }

    func testGrabbedKnobFollowsTheFingerOneToOne() {
        let d = ScrubDrag(startX: 110, fraction: 0.4, width: 300)
        XCTAssertEqual(d.fraction(atX: 140), 0.5, accuracy: 0.0001)   // +30 pt = +10%
        XCTAssertEqual(d.fraction(atX: 80), 0.3, accuracy: 0.0001)
    }

    func testTouchAwayFromTheKnobStillSeeksThere() {
        let d = ScrubDrag(startX: 270, fraction: 0.1, width: 300)
        XCTAssertFalse(d.grabbedKnob)
        XCTAssertEqual(d.fraction(atX: 270), 0.9, accuracy: 0.0001)
    }

    func testClampedToTheBar() {
        let d = ScrubDrag(startX: 290, fraction: 0.98, width: 300)
        XCTAssertEqual(d.fraction(atX: 400), 1)
        XCTAssertEqual(d.fraction(atX: -200), 0)
        XCTAssertEqual(ScrubDrag(startX: 10, fraction: .nan, width: 0).fraction(atX: 5), 0)
    }

    func testFarOffTheBarCancels() {
        XCTAssertFalse(ScrubDrag.isCancelled(verticalTravel: 40))
        XCTAssertFalse(ScrubDrag.isCancelled(verticalTravel: -80))
        XCTAssertTrue(ScrubDrag.isCancelled(verticalTravel: 81))
        XCTAssertTrue(ScrubDrag.isCancelled(verticalTravel: -120))
    }
}

/// QBB2-15 item 4: a flicked photo / trailer keeps going the way it was thrown.
final class Build15FlingTests: XCTestCase {
    func testFlickDownGoesOffScreenDown() {
        XCTAssertEqual(FlingMotion.exitTarget(current: 150, predicted: 600, offscreen: 1200), 1200)
    }

    func testFlickUpGoesOffScreenUp() {
        XCTAssertEqual(FlingMotion.exitTarget(current: -130, predicted: -500, offscreen: 1200), -1200)
    }

    func testAStrongFlickGoesAsFarAsItProjects() {
        XCTAssertEqual(FlingMotion.exitTarget(current: 200, predicted: 1800, offscreen: 1200), 1800)
    }

    func testNoProjectionUsesWhereItIs() {
        XCTAssertEqual(FlingMotion.exitTarget(current: -140, predicted: 0, offscreen: 900), -900)
        XCTAssertEqual(FlingMotion.exitTarget(current: 0, predicted: 0, offscreen: 900), 0)
        XCTAssertEqual(FlingMotion.exitTarget(current: .nan, predicted: .infinity, offscreen: 900), 0)
    }

    func testReleaseSpeedIsCarriedTowardTheExit() {
        // 150 → 1200 is 1050 pt; a 2100 pt/s flick starts the spring at 2 distances per second.
        XCTAssertEqual(FlingMotion.relativeVelocity(2100, distance: 1050), 2, accuracy: 0.0001)
    }
}

/// QBB2-15 item 6: pictures that failed offline load again when the network comes back.
final class Build15ReconnectTests: XCTestCase {
    func testCountsOnlyOfflineToOnline() {
        var r = ReconnectCounter(online: true)
        XCTAssertFalse(r.update(online: true))
        XCTAssertFalse(r.update(online: false))
        XCTAssertTrue(r.update(online: true))
        XCTAssertFalse(r.update(online: true))
        XCTAssertEqual(r.count, 1)
        r.update(online: false)
        r.update(online: false)
        XCTAssertTrue(r.update(online: true))
        XCTAssertEqual(r.count, 2)
    }

    func testStartingOfflineThenOnlineCounts() {
        var r = ReconnectCounter(online: false)
        XCTAssertTrue(r.update(online: true))
        XCTAssertEqual(r.count, 1)
    }

    func testOnlyFailedPicturesRetry() {
        XCTAssertTrue(ImageRetry.shouldRetry(hasURL: true, lastLoadFailed: true))
        XCTAssertFalse(ImageRetry.shouldRetry(hasURL: true, lastLoadFailed: false))
        XCTAssertFalse(ImageRetry.shouldRetry(hasURL: false, lastLoadFailed: true))
    }
}

/// QBB2-15 item 8: zoom ids tie one tile to one page; films and series never share one.
final class Build15ZoomTests: XCTestCase {
    func testIDsAreDistinctPerKindAndPerKindOfTile() {
        let ids = [ZoomTransitionID.genre(18, kind: .movie), ZoomTransitionID.genre(18, kind: .tv),
                   ZoomTransitionID.platform(18), ZoomTransitionID.region("turkish", kind: .movie),
                   ZoomTransitionID.region("turkish", kind: .tv)]
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testSameTileSameID() {
        XCTAssertEqual(ZoomTransitionID.genre(28, kind: .movie), ZoomTransitionID.genre(28, kind: .movie))
        XCTAssertEqual(ZoomTransitionID.platform(8), "zoom.platform.8")
    }
}

/// QBB2-15 item 9: the trailer window tries the next trailer only when YouTube refused one.
final class Build15TrailerRetryTests: XCTestCase {
    func testRefusalTriesTheNextTrailer() {
        XCTAssertTrue(TrailerRetry.tryNext(errorCode: 150, hasNext: true))
        XCTAssertTrue(TrailerRetry.tryNext(errorCode: 101, hasNext: true))
    }

    func testYouTubeNotLoadingClosesAtOnce() {
        XCTAssertFalse(TrailerRetry.tryNext(errorCode: nil, hasNext: true))
    }

    func testLastTrailerCloses() {
        XCTAssertFalse(TrailerRetry.tryNext(errorCode: 150, hasNext: false))
    }
}

/// QBB2-15 item 10: each Home row remembers where it was scrolled.
final class Build15RowScrollTests: XCTestCase {
    func testRowComesBackWhereItWasLeft() {
        var m = RowScrollMemory()
        m.set("movie-7", row: "m-trending")
        XCTAssertEqual(m.position(row: "m-trending", in: ["movie-1", "movie-4", "movie-7"]), "movie-7")
    }

    func testRowsAreKeptApart() {
        var m = RowScrollMemory()
        m.set("movie-7", row: "a")
        m.set("tv-3", row: "b")
        XCTAssertEqual(m.position(row: "a", in: ["movie-1", "movie-7"]), "movie-7")
        XCTAssertEqual(m.position(row: "b", in: ["tv-1", "tv-3"]), "tv-3")
        XCTAssertNil(m.position(row: "c", in: ["tv-1", "tv-3"]))
    }

    func testStartOrAGoneCardOpensAtTheStart() {
        var m = RowScrollMemory()
        m.set("movie-1", row: "a")
        XCTAssertNil(m.position(row: "a", in: ["movie-1", "movie-2"]), "first card = the start, nothing to restore")
        m.set("movie-9", row: "a")
        XCTAssertNil(m.position(row: "a", in: ["movie-1", "movie-2"]), "a card no longer in the row is ignored")
        m.set(nil, row: "a")
        XCTAssertNil(m.position(row: "a", in: ["movie-1", "movie-2"]))
    }
}
