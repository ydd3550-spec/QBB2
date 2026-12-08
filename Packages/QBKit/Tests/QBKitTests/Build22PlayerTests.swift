import XCTest
@testable import QBKit

/// QBB2-22: the cinema player - gestures on the film, the mini player's corner, the quick subtitle switch, the
/// skip / next-episode rules and the subtitle text size / half-second timing.
final class Build22PlayerTests: XCTestCase {
    // MARK: gestures

    func testZones() {
        XCTAssertEqual(PlayerGestures.zone(x: 50, width: 800), .left)
        XCTAssertEqual(PlayerGestures.zone(x: 400, width: 800), .center)
        XCTAssertEqual(PlayerGestures.zone(x: 760, width: 800), .right)
        XCTAssertEqual(PlayerGestures.zone(x: 10, width: 0), .center)
    }

    func testAxisLock() {
        XCTAssertNil(PlayerGestures.axis(dx: 4, dy: 3), "too small to call")
        XCTAssertEqual(PlayerGestures.axis(dx: 30, dy: 5), .horizontal)
        XCTAssertEqual(PlayerGestures.axis(dx: -3, dy: -25), .vertical)
        XCTAssertNil(PlayerGestures.axis(dx: 20, dy: 19), "slanted: wait")
    }

    func testKinds() {
        let w = 844.0, h = 390.0
        XCTAssertEqual(PlayerGestures.kind(startX: 100, startY: 200, width: w, height: h, dx: 0, dy: -30), .brightness)
        XCTAssertEqual(PlayerGestures.kind(startX: 760, startY: 200, width: w, height: h, dx: 0, dy: 30), .volume)
        XCTAssertEqual(PlayerGestures.kind(startX: 420, startY: 200, width: w, height: h, dx: 0, dy: 30), .minimize)
        XCTAssertEqual(PlayerGestures.kind(startX: 420, startY: 200, width: w, height: h, dx: 0, dy: -30), PlayerGestures.Kind.none)
        XCTAssertEqual(PlayerGestures.kind(startX: 100, startY: 200, width: w, height: h, dx: 40, dy: 3), .scrub)
        XCTAssertEqual(PlayerGestures.kind(startX: 100, startY: 5, width: w, height: h, dx: 0, dy: 40), PlayerGestures.Kind.none, "top edge is the system's")
        XCTAssertEqual(PlayerGestures.kind(startX: 100, startY: 385, width: w, height: h, dx: 40, dy: 0), PlayerGestures.Kind.none, "bottom edge too")
        XCTAssertNil(PlayerGestures.kind(startX: 100, startY: 200, width: w, height: h, dx: 3, dy: 2))
    }

    func testLevels() {
        XCTAssertEqual(PlayerGestures.level(start: 0.5, dy: -160, height: 400), 1.0, accuracy: 0.0001)
        XCTAssertEqual(PlayerGestures.level(start: 0.5, dy: 80, height: 400), 0.25, accuracy: 0.0001)
        XCTAssertEqual(PlayerGestures.level(start: 0.1, dy: 900, height: 400), 0)
        XCTAssertEqual(PlayerGestures.level(start: 0.4, dy: 10, height: 0), 0.4)
    }

    func testScrub() {
        XCTAssertEqual(PlayerGestures.scrubSpan(duration: 0), 60)
        XCTAssertEqual(PlayerGestures.scrubSpan(duration: 300), 60)
        XCTAssertEqual(PlayerGestures.scrubSpan(duration: 2700), 270)
        XCTAssertEqual(PlayerGestures.scrubSpan(duration: 7200), 300)
        XCTAssertEqual(PlayerGestures.scrubTarget(start: 600, dx: 422, width: 844, duration: 7200), 750, accuracy: 0.001)
        XCTAssertEqual(PlayerGestures.scrubTarget(start: 10, dx: -844, width: 844, duration: 7200), 0)
        XCTAssertEqual(PlayerGestures.scrubTarget(start: 7150, dx: 844, width: 844, duration: 7200), 7199)
        XCTAssertEqual(PlayerGestures.deltaLabel(80), "+1:20")
        XCTAssertEqual(PlayerGestures.deltaLabel(-35), "-0:35")
        XCTAssertEqual(PlayerGestures.deltaLabel(0.2), "+0:00")
        XCTAssertEqual(PlayerGestures.deltaLabel(3725), "+1:02:05")
    }

    func testMinimizeAndDoubleTap() {
        XCTAssertTrue(PlayerGestures.minimizeCommit(dy: 120, velocity: 0))
        XCTAssertTrue(PlayerGestures.minimizeCommit(dy: 50, velocity: 900))
        XCTAssertFalse(PlayerGestures.minimizeCommit(dy: 30, velocity: 2000))
        XCTAssertFalse(PlayerGestures.minimizeCommit(dy: 90, velocity: 100))
        XCTAssertEqual(PlayerGestures.minimizeProgress(dy: 110), 0.5, accuracy: 0.0001)
        XCTAssertEqual(PlayerGestures.minimizeProgress(dy: -40), 0)
        XCTAssertEqual(PlayerGestures.doubleTapDelta(x: 100, width: 800), -10)
        XCTAssertEqual(PlayerGestures.doubleTapDelta(x: 700, width: 800), 10)
    }

    // MARK: mini player

    func testMiniDock() {
        XCTAssertEqual(MiniPlayerDock.corner(endX: 100, velocityX: 0, width: 390), .leading)
        XCTAssertEqual(MiniPlayerDock.corner(endX: 150, velocityX: 1000, width: 390), .trailing)
        XCTAssertFalse(MiniPlayerDock.dismisses(endX: 300, velocityX: 0, width: 390, miniWidth: 200))
        XCTAssertTrue(MiniPlayerDock.dismisses(endX: 380, velocityX: 1500, width: 390, miniWidth: 200))
        XCTAssertTrue(MiniPlayerDock.dismisses(endX: 10, velocityX: -1200, width: 390, miniWidth: 200))
    }

    // MARK: quick subtitles

    func testQuickSubtitlePick() {
        typealias T = SubtitleQuick.Track
        let tracks = [T(lang: "en", embedded: false, syncable: true),
                      T(lang: "ar", embedded: false, syncable: true),
                      T(lang: "ar", embedded: true, syncable: false),
                      T(lang: "ar", embedded: false, syncable: true, matched: true),
                      T(lang: "en", embedded: true, syncable: false)]
        XCTAssertEqual(SubtitleQuick.pick(.arabicOfficial, in: tracks), 2, "the film's own Arabic first")
        XCTAssertEqual(SubtitleQuick.pick(.arabicSynced, in: tracks), 3, "a matched outside file first")
        XCTAssertEqual(SubtitleQuick.pick(.english, in: tracks), 4)
        let plain = [T(lang: "ar", embedded: false, syncable: true), T(lang: "tr", embedded: false, syncable: true)]
        XCTAssertEqual(SubtitleQuick.pick(.arabicOfficial, in: plain), 0)
        XCTAssertEqual(SubtitleQuick.pick(.arabicSynced, in: plain), 0)
        XCTAssertNil(SubtitleQuick.pick(.english, in: plain))
        XCTAssertEqual(SubtitleQuick.current(track: plain[0], syncOn: true), .arabicSynced)
        XCTAssertEqual(SubtitleQuick.current(track: plain[0], syncOn: false), .arabicOfficial)
        XCTAssertEqual(SubtitleQuick.current(track: tracks[2], syncOn: true), .arabicOfficial)
        XCTAssertNil(SubtitleQuick.current(track: plain[1], syncOn: true))
        XCTAssertNil(SubtitleQuick.current(track: nil, syncOn: true))
    }

    // MARK: skip intro / next episode (GoT S1E1 tt0944947: intro 446150-545184 ms)

    func testGoTIntroWindow() throws {
        let json = #"{"intro":[{"start_ms":446150,"end_ms":545184}],"recap":[],"credits":[{"start_ms":3420000,"end_ms":null}]}"#
        let s = try XCTUnwrap(SegmentAPI.parseTheIntroDB(Data(json.utf8)))
        XCTAssertNil(s.skippable(at: 446.0), "not before the intro")
        XCTAssertEqual(s.skippable(at: 446.2)?.end ?? 0, 545.184, accuracy: 0.001)
        XCTAssertEqual(s.skippable(at: 500)?.kind, .intro)
        XCTAssertNil(s.skippable(at: 544.5), "gone in its last second")
        XCTAssertNil(s.skippable(at: 600))
        XCTAssertEqual(s.skipProgress(at: 495.667) ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(s.part(at: 450, duration: 3700), .intro)
        XCTAssertNil(s.part(at: 1000, duration: 3700))
        XCTAssertEqual(s.part(at: 3500, duration: 3700), .credits)
    }

    func testNextEpisodeOnlyAtRealEnd() {
        let d = 2500.0
        let fallback = NextEpisodePrompt.start(segments: nil, duration: d)!
        XCTAssertEqual(fallback, 2485)
        XCTAssertTrue(AwayRecovery.isRealEnd(time: fallback, duration: d), "the last 15 s are inside the real end")
        let credits = EpisodeSegments(credits: [.init(start: 2300, end: nil)])
        let c = NextEpisodePrompt.start(segments: credits, duration: d)!
        XCTAssertTrue(AwayRecovery.isRealEnd(time: c, duration: d, creditsStart: credits.creditsStart(duration: d)))
        XCTAssertTrue(NextEpisodePrompt.allowed(time: 2490, duration: d, creditsStart: nil, reopening: false))
        XCTAssertFalse(NextEpisodePrompt.allowed(time: 2490, duration: d, creditsStart: nil, reopening: true), "never while reopening")
        XCTAssertFalse(NextEpisodePrompt.allowed(time: 523, duration: d, creditsStart: nil, reopening: false), "a dead-link 'ended' at 8:43")
        XCTAssertFalse(NextEpisodePrompt.allowed(time: 100, duration: 0, creditsStart: nil, reopening: false))
    }

    // MARK: subtitle look and timing

    func testTextScaleAndHalfSecondSteps() throws {
        var s = SubtitleSettings()
        XCTAssertEqual(s.points, 20)
        s.biggerText(); s.biggerText()
        XCTAssertEqual(s.textScale, 1.2, accuracy: 0.0001)
        XCTAssertEqual(s.points, 24, accuracy: 0.0001)
        for _ in 0..<20 { s.biggerText() }
        XCTAssertEqual(s.textScale, 1.6, accuracy: 0.0001)
        for _ in 0..<20 { s.smallerText() }
        XCTAssertEqual(s.textScale, 0.7, accuracy: 0.0001)
        s.textScale = 1.3
        let back = try JSONDecoder().decode(SubtitleSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.textScale, 1.3, accuracy: 0.0001)
        let old = try JSONDecoder().decode(SubtitleSettings.self, from: Data(#"{"size":"large","style":"box"}"#.utf8))
        XCTAssertEqual(old.textScale, 1, "settings saved before keep their size")

        var t = SubtitleSettings()
        t.nudge(SubtitleSettings.quickStep)
        XCTAssertEqual(t.offset, 0.5)
        t.nudge(-SubtitleSettings.quickStep); t.nudge(-SubtitleSettings.quickStep)
        XCTAssertEqual(t.offset, -0.5)
        for _ in 0..<20 { t.nudge(-SubtitleSettings.quickStep) }
        XCTAssertEqual(t.offset, -3)
    }
}
