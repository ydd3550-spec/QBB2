import XCTest
@testable import QBKit

/// QBB2-29 (build 39c): playing, out of the app, back: the film started again from 0:00.
final class Build29PlayingAwayTests: XCTestCase {
    func testPlayingShortAwayGoesOnInPlace() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 8, wasPlaying: true, engineDead: false, endedEarly: false), .nothing)
        // In place only while the player still holds the film (paused, not stopped under it).
        XCTAssertTrue(AwayRecovery.playInPlace(resuming: true, playerStopped: false))
        XCTAssertEqual(AwayRecovery.returnSecond(left: 1234, now: 1234), 1234)
    }

    func testPlayingLongAwayReopensAtTheSecondHeLeftOn() {
        XCTAssertEqual(AwayRecovery.onReturn(away: 600, wasPlaying: true, engineDead: false, endedEarly: false), .reopen)
        // The second is the one taken before the pause, not what the player says after iOS dropped its link.
        XCTAssertEqual(AwayRecovery.returnSecond(left: 1234, now: 0), 1234)
    }

    func testDeadLinkIsNeverPlayedFromTheStart() {
        // The link died while away: VLC stopped / ended under the pause; playing it would start at 0:00.
        XCTAssertFalse(AwayRecovery.playInPlace(resuming: true, playerStopped: true))
        // A fresh open or "watch again" is not a resume.
        XCTAssertTrue(AwayRecovery.playInPlace(resuming: false, playerStopped: true))
        // A failing engine at leave time: the last good second, else the saved one.
        XCTAssertEqual(AwayRecovery.leaveSecond(current: 0, lastGood: 1234, saved: 1200, engineHealthy: false), 1234)
        XCTAssertEqual(AwayRecovery.leaveSecond(current: 0, lastGood: 0, saved: 1200, engineHealthy: false), 1200)
        XCTAssertEqual(AwayRecovery.leaveSecond(current: 1234, lastGood: 1230, saved: 1200, engineHealthy: true), 1234)
        XCTAssertEqual(AwayRecovery.onReturn(away: 8, wasPlaying: true, engineDead: true, endedEarly: false), .reopen)
    }

    func testReportedZeroAfterReturnIsARestartNotThePosition() {
        XCTAssertTrue(AwayRecovery.jumpedBack(reported: 0, expected: 1234, seekedSince: false))
        XCTAssertTrue(AwayRecovery.jumpedBack(reported: 4, expected: 1234, seekedSince: false))
        // Going on normally (a little ahead or a hair behind) is fine.
        XCTAssertFalse(AwayRecovery.jumpedBack(reported: 1238, expected: 1234, seekedSince: false))
        XCTAssertFalse(AwayRecovery.jumpedBack(reported: 1229, expected: 1234, seekedSince: false))
        // His own seek back is his choice.
        XCTAssertFalse(AwayRecovery.jumpedBack(reported: 0, expected: 1234, seekedSince: true))
        // Left near the start: nothing to guard.
        XCTAssertFalse(AwayRecovery.jumpedBack(reported: 0, expected: 6, seekedSince: false))
        // A 0 never becomes the second to go on from.
        XCTAssertEqual(AwayRecovery.returnSecond(left: nil, now: 0), 0)
        XCTAssertEqual(AwayRecovery.returnSecond(left: 0, now: 900), 900)
    }
}
