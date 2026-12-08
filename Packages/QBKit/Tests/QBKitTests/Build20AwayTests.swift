import XCTest
@testable import QBKit

/// QBB2-20: back after 10 min away, VLC said "ended" at 8:43 with 33:57 left and the end card came up.
final class Build20AwayTests: XCTestCase {
    func testStopWithTimeLeftIsNotTheEnd() {
        let duration: Double = 523 + 2037
        XCTAssertFalse(AwayRecovery.isRealEnd(time: 523, duration: duration))
        XCTAssertFalse(AwayRecovery.isRealEnd(time: duration - 300, duration: duration))
    }

    func testRealEnd() {
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 2500, duration: 2560))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 7100, duration: 7200))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 2400, duration: 2560, creditsStart: 2380))
        XCTAssertFalse(AwayRecovery.isRealEnd(time: 2000, duration: 2560, creditsStart: 2380))
        XCTAssertTrue(AwayRecovery.isRealEnd(time: 100, duration: 0))
    }

    func testStoredFilmNotReadIsADeadReader() {
        XCTAssertTrue(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 301, readRate: 0))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 301, readRate: 500_000))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 3, aheadStored: 301, readRate: 0))
        XCTAssertFalse(AwayRecovery.readerDead(stalledFor: 9, aheadStored: 2, readRate: 0))
    }
}

/// QBB2-20 (build 47): paused, ~5 s out of the app, back: the film began again from 0:00.
final class Build20ShortAwayTests: XCTestCase {
    func testPausedShortAwayDoesNothing() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 5, wasPlaying: false, engineDead: false, endedEarly: false), .nothing)
        XCTAssertEqual(AwayRecovery.onReturn(away: 59, wasPlaying: false, engineDead: false, endedEarly: false), .nothing)
    }

    func testPausedShortAwayWithDeadLinkWaitsForPlay() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 5, wasPlaying: false, engineDead: true, endedEarly: false), .reopenOnPlay)
        XCTAssertEqual(AwayRecovery.onReturn(away: 5, wasPlaying: false, engineDead: false, endedEarly: true), .reopenOnPlay)
    }

    func testPlayingShortAway() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 5, wasPlaying: true, engineDead: false, endedEarly: false), .nothing)
        XCTAssertEqual(AwayRecovery.onReturn(away: 5, wasPlaying: true, engineDead: true, endedEarly: false), .reopen)
    }

    func testLongAwayReopens() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 600, wasPlaying: false, engineDead: false, endedEarly: false), .reopen)
        XCTAssertEqual(AwayRecovery.onReturn(away: 600, wasPlaying: true, engineDead: false, endedEarly: false), .reopen)
    }

    func testWatchdogsOnlyWhilePlayingInFront() {
        XCTAssertFalse(AwayRecovery.watchdogsRun(playing: false, appActive: true))
        XCTAssertFalse(AwayRecovery.watchdogsRun(playing: true, appActive: false))
        XCTAssertTrue(AwayRecovery.watchdogsRun(playing: true, appActive: true))
    }

    func testReopenSecondNeverZeroFromAFailingEngine() {
        XCTAssertEqual(AwayRecovery.reopenSecond(current: 1834, lastGood: 1834, saved: 1830, engineHealthy: true), 1834)
        XCTAssertEqual(AwayRecovery.reopenSecond(current: 0, lastGood: 1834, saved: 1830, engineHealthy: false), 1834)
        XCTAssertEqual(AwayRecovery.reopenSecond(current: 0, lastGood: 0, saved: 1830, engineHealthy: false), 1830)
        XCTAssertEqual(AwayRecovery.reopenSecond(current: 0.4, lastGood: 0, saved: nil, engineHealthy: true), 0.4)
    }

    func testReopenRestoresPosition() {
        var v = ResumeVerify(target: 1834)
        XCTAssertEqual(v.check(reported: 0, ready: false), .wait, "not before the picture and the length")
        XCTAssertEqual(v.check(reported: 0.2, ready: true), .seek, "opened at 0:00: seek back")
        XCTAssertEqual(v.check(reported: 0.5, ready: true), .seek, "seek ignored: once more")
        XCTAssertEqual(v.check(reported: 0.8, ready: true), .giveUp)
        var w = ResumeVerify(target: 1834)
        XCTAssertEqual(w.check(reported: 1832, ready: true), .ok)
        var start = ResumeVerify(target: 3)
        XCTAssertEqual(start.check(reported: 0, ready: false), .ok, "near the start nothing to restore")
    }
}
