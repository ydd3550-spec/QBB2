import XCTest
@testable import QBKit

/// QBB2-10: downloads that fail or stall. Cut-offs are tried again with growing waits, progress only moves
/// forward, a relaunch continues what was running, and a web page is never saved as a film.
final class DownloadsReliabilityTests: XCTestCase {
    private let film = MediaItem(tmdbID: 11, kind: .movie, title: "Film")
    private let show = MediaItem(tmdbID: 22, kind: .tv, title: "Show")
    private let link = URL(string: "https://h.example/dl/file")!

    // MARK: failures

    func testNetworkCutsAreRetried() {
        for code in [-1001, -1005, -1009, -1004, -1003, -997] {
            XCTAssertEqual(DownloadFailure.classify(errorCode: code, status: nil, contentType: nil), .network, "\(code)")
        }
    }

    func testCancelIsNotAFailureToRetry() {
        XCTAssertEqual(DownloadFailure.classify(errorCode: -999, status: nil, contentType: nil), .cancelled)
        XCTAssertNil(DownloadRetryPolicy.standard.delay(failure: .cancelled, attempt: 1))
    }

    func testHTTPStatuses() {
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 503, contentType: nil), .server)
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 429, contentType: nil), .server)
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 403, contentType: nil), .refused)
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 404, contentType: nil), .refused)
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 416, contentType: nil), .badResume)
        XCTAssertNil(DownloadFailure.classify(errorCode: nil, status: 200, contentType: "video/x-matroska"))
        XCTAssertNil(DownloadFailure.classify(errorCode: nil, status: 206, contentType: "application/octet-stream"))
        // No Content-Type at all is still a file.
        XCTAssertNil(DownloadFailure.classify(errorCode: nil, status: 200, contentType: nil))
    }

    func testWebPageIsNotSavedAsAFilm() {
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 200, contentType: "text/html; charset=utf-8"), .notVideo)
        XCTAssertEqual(DownloadFailure.classify(errorCode: nil, status: 200, contentType: "application/json"), .notVideo)
        XCTAssertNil(DownloadRetryPolicy.standard.delay(failure: .notVideo, attempt: 1))
        XCTAssertTrue(DownloadFile.looksLikeWebPage(Data("<!DOCTYPE html><html>".utf8)))
        XCTAssertTrue(DownloadFile.looksLikeWebPage(Data("\n  <html><body>Login".utf8)))
        XCTAssertTrue(DownloadFile.looksLikeWebPage(Data("{\"error\":\"expired\"}".utf8)))
        XCTAssertFalse(DownloadFile.looksLikeWebPage(Data([0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00])))        // Matroska
        XCTAssertFalse(DownloadFile.looksLikeWebPage(Data([0, 0, 0, 0x20]) + Data("ftypisom".utf8)))   // MP4
        XCTAssertFalse(DownloadFile.looksLikeWebPage(Data()))
    }

    func testARejectedContinueStartsAgainFromZero() {
        // Continued from a saved point, nothing came, nothing new to continue from: the saved point was refused.
        let f = DownloadFailure.classify(errorCode: -1011, status: nil, contentType: nil,
                                         resumedFromSavedPoint: true, bytesThisTry: 0, gotNewResumePoint: false)
        XCTAssertEqual(f, .badResume)
        XCTAssertTrue(DownloadRetryPolicy.dropsResumePoint(.badResume))
        XCTAssertFalse(DownloadRetryPolicy.dropsResumePoint(.network))
        // The same error mid-file (bytes came) is the host's trouble, not the saved point.
        XCTAssertEqual(DownloadFailure.classify(errorCode: -1011, status: nil, contentType: nil,
                                                resumedFromSavedPoint: true, bytesThisTry: 5000), .server)
    }

    func testFullDiskStops() {
        XCTAssertEqual(DownloadFailure.classify(errorCode: 28, posix: true, status: nil, contentType: nil), .noSpace)
        XCTAssertEqual(DownloadFailure.classify(errorCode: -3003, status: nil, contentType: nil), .noSpace)
        XCTAssertNil(DownloadRetryPolicy.standard.delay(failure: .noSpace, attempt: 1))
    }

    // MARK: waits

    func testBackoffDoublesUpToTheCapThenGivesUp() {
        let p = DownloadRetryPolicy(maxAttempts: 8, base: 2, cap: 60)
        let waits = (1...8).map { p.delay(failure: .network, attempt: $0) }
        XCTAssertEqual(waits, [2, 4, 8, 16, 32, 60, 60, 60])
        XCTAssertNil(p.delay(failure: .network, attempt: 9))
        XCTAssertEqual(p.delay(failure: .server, attempt: 2), 4)
    }

    func testJitterAddsAtMostAFifth() {
        let p = DownloadRetryPolicy.standard
        XCTAssertEqual(p.delay(failure: .network, attempt: 1, jitter: 1) ?? 0, 2.4, accuracy: 0.0001)
        XCTAssertEqual(p.delay(failure: .network, attempt: 1, jitter: 7) ?? 0, 2.4, accuracy: 0.0001)
    }

    func testRefusedLinkGetsTwoQuickTries() {
        let p = DownloadRetryPolicy.standard
        XCTAssertEqual(p.delay(failure: .refused, attempt: 1), 3)
        XCTAssertEqual(p.delay(failure: .refused, attempt: 2), 3)
        XCTAssertNil(p.delay(failure: .refused, attempt: 3))
    }

    // MARK: progress

    func testProgressNeverJumpsBack() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.started(a, fileName: "a.mkv")
        list.progress(a, written: 500, total: 1000)
        list.progress(a, written: 200, total: 1000)   // a late reading
        XCTAssertEqual(list.record(a)?.written, 500)
        XCTAssertEqual(list.record(a)?.fraction ?? 0, 0.5, accuracy: 0.0001)
        // A host that does not say the size: the size known before stays.
        list.progress(a, written: 600, total: -1)
        XCTAssertEqual(list.record(a)?.total, 1000)
        // Only a real restart from byte 0 steps back.
        list.progress(a, written: 10, total: -1, restart: true)
        XCTAssertEqual(list.record(a)?.written, 10)
        XCTAssertEqual(list.record(a)?.total, 0)
    }

    func testProgressWithoutContentLengthShowsBytesOnly() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.started(a, fileName: "a.mkv")
        list.progress(a, written: 3_000_000, total: -1)
        XCTAssertEqual(list.record(a)?.total, 0)
        XCTAssertEqual(list.record(a)?.fraction, 0)
        XCTAssertEqual(list.record(a)?.written, 3_000_000)
    }

    func testWrittenNeverPassesTotal() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.progress(a, written: 1200, total: 1000)
        XCTAssertEqual(list.record(a)?.total, 1200)
        XCTAssertEqual(list.record(a)?.fraction, 1)
    }

    func testMeterFreshDownload() {
        var m = DownloadMeter()
        m.wrote(100, expectedToWrite: 1000)
        m.wrote(150, expectedToWrite: 1000)
        XCTAssertEqual(m.written, 250)
        XCTAssertEqual(m.total, 1000)
        XCTAssertEqual(m.fraction ?? 0, 0.25, accuracy: 0.0001)
    }

    func testMeterContinueCountsFromTheOffsetNotZero() {
        // 600 of 1000 were on the phone; the continue starts at 600 and the bar does not jump to 0.
        var m = DownloadMeter(already: 600, total: 1000)
        m.resumed(at: 600, expected: 1000)
        m.wrote(100, expectedToWrite: 1000)
        XCTAssertEqual(m.written, 700)
        XCTAssertEqual(m.total, 1000)
        XCTAssertFalse(m.restarted)
    }

    func testMeterContinueWhereTheHostGivesOnlyTheRest() {
        var m = DownloadMeter(already: 600, total: 1000)
        m.resumed(at: 600, expected: -1)
        m.wrote(50, expectedToWrite: 400)
        XCTAssertEqual(m.total, 1000)
        XCTAssertEqual(m.written, 650)
    }

    func testMeterHostWouldNotContinue() {
        var m = DownloadMeter(already: 600, total: 1000)
        m.resumed(at: 0, expected: 1000)
        XCTAssertTrue(m.restarted)
        XCTAssertEqual(m.written, 0)
    }

    func testMeterWithoutSize() {
        var m = DownloadMeter()
        m.wrote(4096, expectedToWrite: -1)
        XCTAssertNil(m.fraction)
        XCTAssertEqual(m.written, 4096)
    }

    func testMeterCatchesUpADownloadThatRanWhileTheAppWasClosed() {
        // The list saved 100 bytes; the system kept going to 900 while the app was closed.
        var m = DownloadMeter(already: 100, total: 1000)
        m.wrote(50, expectedToWrite: 1000, totalWritten: 950)
        XCTAssertEqual(m.written, 950)
        m.wrote(10, expectedToWrite: 1000, totalWritten: 960)
        XCTAssertEqual(m.written, 960)
    }

    // MARK: stuck

    func testStallIsNoticedOnlyWhenBytesStopGrowing() {
        var s = DownloadStall(limit: 60, gap: 1000)
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(s.observe(bytes: 10, at: t))
        XCTAssertFalse(s.observe(bytes: 20, at: t.addingTimeInterval(50)))
        XCTAssertFalse(s.observe(bytes: 20, at: t.addingTimeInterval(100)))
        XCTAssertTrue(s.observe(bytes: 20, at: t.addingTimeInterval(111)))
        s.reset()
        XCTAssertFalse(s.observe(bytes: 20, at: t.addingTimeInterval(200)))
    }

    // MARK: relaunch

    func testRelaunchContinuesWhatWasRunning() throws {
        var list = DownloadList()
        let running = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.choose(running, source: link, headers: [:], label: nil)
        list.started(running, fileName: "a.mkv")
        list.progress(running, written: 10, total: 100)
        let saved = list.add(item: show, season: 1, episode: 1, episodeName: nil)
        list.started(saved, fileName: "b.mkv")
        list.setResume(saved, file: "b.resume")
        let finding = list.add(item: show, season: 1, episode: 2, episodeName: nil)
        let paused = list.add(item: show, season: 1, episode: 3, episodeName: nil)
        list.choose(paused, source: link, headers: [:], label: nil)
        list.pause(paused, resumeFile: "p.resume")
        let live = list.add(item: show, season: 1, episode: 4, episodeName: nil)
        list.started(live, fileName: "d.mkv")

        var back = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(list))
        let again = back.reconcile(live: [live])
        XCTAssertEqual(Set(again), [running, saved])
        XCTAssertEqual(back.record(running)?.state, .downloading)
        XCTAssertEqual(back.record(running)?.written, 10)   // the bar keeps its place
        XCTAssertEqual(back.record(saved)?.state, .downloading)
        XCTAssertEqual(back.record(finding)?.state, .stopped)
        XCTAssertEqual(back.record(paused)?.state, .paused)
        XCTAssertEqual(back.record(live)?.state, .downloading)
    }

    func testOldSavedListsStillLoad() throws {
        // A list saved by QBB2-9 (no attempts, no source) loads and its download continues or stops cleanly.
        var old = DownloadList()
        let a = old.add(item: film, season: nil, episode: nil, episodeName: nil)
        old.started(a, fileName: "a.mkv")
        old.progress(a, written: 5, total: 10)
        let data = try JSONEncoder().encode(old)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("attempts"))
        XCTAssertFalse(text.contains("\"source\""))
        var back = try JSONDecoder().decode(DownloadList.self, from: data)
        XCTAssertNil(back.items.first?.attempts)
        XCTAssertEqual(back.reconcile(live: []), [])
        XCTAssertEqual(back.items.first?.state, .stopped)
    }

    func testAttemptsCountAndResetAndFinishClears() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        XCTAssertEqual(list.tried(a), 1)
        XCTAssertEqual(list.tried(a), 2)
        list.resetAttempts(a)
        XCTAssertEqual(list.tried(a), 1)
        list.setResume(a, file: "a.resume")
        list.finish(a, bytes: 99, fileName: "movie-11.mp4")
        XCTAssertNil(list.record(a)?.attempts)
        XCTAssertNil(list.record(a)?.resumeFileName)
        XCTAssertEqual(list.record(a)?.fileName, "movie-11.mp4")
        XCTAssertEqual(list.finished(for: PlaybackKey(tmdbID: 11, kind: .movie))?.id, a)
    }

    /// QBB2-13: a download the system finished while the app was closed is done after the relaunch (never
    /// downloaded again from byte 0, which also deleted the finished copy).
    func testFinishedWhileClosedIsDoneNotDownloadedAgain() throws {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.choose(a, source: link, headers: [:], label: nil)
        list.started(a, fileName: "a.mkv")
        list.progress(a, written: 40, total: 100)
        list.setResume(a, file: "a.resume")
        var back = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(list))
        // The system's late report comes before the relaunch continues anything.
        XCTAssertTrue(back.lateSaved(a, bytes: 100, fileName: "movie-11.mp4"))
        XCTAssertEqual(back.record(a)?.state, .done)
        XCTAssertEqual(back.record(a)?.fileName, "movie-11.mp4")
        XCTAssertEqual(back.record(a)?.written, 100)
        XCTAssertNil(back.record(a)?.resumeFileName)
        XCTAssertEqual(back.reconcile(live: []), [], "nothing is downloaded again")
        XCTAssertEqual(back.record(a)?.state, .done)
    }

    func testLateSavedLeavesDoneMissingAndEmptyAlone() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.finish(a, bytes: 50, fileName: "a.mkv")
        XCTAssertFalse(list.lateSaved(a, bytes: 99, fileName: "b.mkv"))
        XCTAssertEqual(list.record(a)?.fileName, "a.mkv")
        XCTAssertFalse(list.lateSaved("nope", bytes: 99, fileName: "b.mkv"))
        let b = list.add(item: show, season: 1, episode: 1, episodeName: nil)
        list.pause(b, resumeFile: "b.resume")
        XCTAssertFalse(list.lateSaved(b, bytes: 0, fileName: "b.mkv"))
        XCTAssertTrue(list.lateSaved(b, bytes: 10, fileName: "b.mkv"), "paused just as it finished: done")
        XCTAssertEqual(list.record(b)?.state, .done)
    }

    // MARK: file name

    func testExtensionFromTheHostsAnswer() {
        XCTAssertEqual(DownloadFile.ext(suggested: "Film.2024.1080p.mp4", finalURL: nil, contentType: nil, original: link), "mp4")
        // Redirected to the real file.
        XCTAssertEqual(DownloadFile.ext(suggested: nil, finalURL: URL(string: "https://cdn.example/x/Film.webm?t=1"),
                                        contentType: nil, original: link), "webm")
        XCTAssertEqual(DownloadFile.ext(suggested: "file", finalURL: link, contentType: "video/mp4", original: link), "mp4")
        XCTAssertEqual(DownloadFile.ext(suggested: nil, finalURL: nil, contentType: "video/x-matroska", original: nil), "mkv")
        XCTAssertEqual(DownloadFile.ext(suggested: nil, finalURL: nil, contentType: "application/octet-stream",
                                        original: URL(string: "https://h.example/a.mov")), "mov")
        XCTAssertEqual(DownloadFile.ext(suggested: nil, finalURL: nil, contentType: nil, original: nil), "mkv")
    }
}
