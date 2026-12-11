import XCTest
@testable import QBKit

/// QBB2-46: a download always finishes, continues where it stopped, or stops with a reason and a tap; it never
/// hangs at 99% and never goes back to 0 by itself after a real part of the film.
final class DownloadRecoveryTests: XCTestCase {
    private let film = MediaItem(tmdbID: 11, kind: .movie, title: "Film")

    // MARK: stall watchdog

    func testTimeAwayDoesNotCountAsStuck() {
        var s = DownloadStall(limit: 75)
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(s.observe(bytes: 500, at: t))
        XCTAssertFalse(s.observe(bytes: 500, at: t.addingTimeInterval(0.5)))
        // The app was away 10 minutes (no ticks): the first tick back is not "stuck" ...
        XCTAssertFalse(s.observe(bytes: 500, at: t.addingTimeInterval(600)))
        // ... the count starts again from there.
        var now = 600.0
        while now < 600 + 74 {
            now += 0.5
            XCTAssertFalse(s.observe(bytes: 500, at: t.addingTimeInterval(now)), "\(now)")
        }
        now += 1.5
        XCTAssertFalse(s.observe(bytes: 500, at: t.addingTimeInterval(now - 1)))
        XCTAssertTrue(s.observe(bytes: 500, at: t.addingTimeInterval(now)))
    }

    func testStuckWhileWatchingStillNoticed() {
        var s = DownloadStall(limit: 5)
        let t = Date(timeIntervalSince1970: 0)
        var fired = false
        for i in 0...20 {
            if s.observe(bytes: 7, at: t.addingTimeInterval(Double(i) * 0.5)) { fired = true; break }
        }
        XCTAssertTrue(fired)
    }

    // MARK: failures

    func testDeadSavedPointIsNotNoSpace() {
        for code in [-3000, -3001, -3003] {
            XCTAssertEqual(DownloadFailure.classify(errorCode: code, status: nil, contentType: nil,
                                                    resumedFromSavedPoint: true, bytesThisTry: 0), .badResume, "\(code)")
            XCTAssertEqual(DownloadFailure.classify(errorCode: code, status: nil, contentType: nil), .noSpace, "\(code)")
            XCTAssertEqual(DownloadFailure.classify(errorCode: code, status: nil, contentType: nil,
                                                    resumedFromSavedPoint: true, bytesThisTry: 4096), .noSpace)
        }
    }

    func testProblemFromFailure() {
        XCTAssertEqual(DownloadProblem(.refused), .linkExpired)
        XCTAssertEqual(DownloadProblem(.badResume), .cantContinue)
        XCTAssertEqual(DownloadProblem(.noSpace), .noSpace)
        XCTAssertEqual(DownloadProblem(.notVideo), .notVideo)
        XCTAssertEqual(DownloadProblem(.network), .failed)
    }

    // MARK: going back to 0

    func testRestartFromZeroOnlyWhenCheap() {
        XCTAssertTrue(DownloadRestart.allowedSilently(written: 0, total: 0))
        XCTAssertTrue(DownloadRestart.allowedSilently(written: 10_000_000, total: 0))
        XCTAssertTrue(DownloadRestart.allowedSilently(written: 100_000_000, total: 4_000_000_000))
        XCTAssertFalse(DownloadRestart.allowedSilently(written: 2_000_000_000, total: 2_050_000_000))
        XCTAssertFalse(DownloadRestart.allowedSilently(written: 300_000_000, total: 0))
    }

    // MARK: list

    func testStopKeepsReasonUntilItRunsAgain() {
        var list = DownloadList()
        let id = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.started(id, fileName: "\(id).mkv")
        list.progress(id, written: 900, total: 1000)
        list.stop(id, problem: .linkExpired)
        XCTAssertEqual(list.record(id)?.problem, .linkExpired)
        XCTAssertEqual(list.record(id)?.written, 900)
        list.refinding(id)
        XCTAssertEqual(list.record(id)?.state, .finding)
        XCTAssertNil(list.record(id)?.problem)
        XCTAssertEqual(list.record(id)?.written, 900, "the bytes stay on screen while a fresh link is looked up")
        list.stop(id, problem: .cantContinue)
        list.resume(id)
        XCTAssertNil(list.record(id)?.problem)
        list.stop(id, problem: .failed)
        list.finish(id, bytes: 1000)
        XCTAssertNil(list.record(id)?.problem)
    }

    func testOldSavedListsStillRead() throws {
        var list = DownloadList()
        let id = list.add(item: film, season: nil, episode: nil, episodeName: nil)
        list.stop(id)
        var json = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
        json = json.replacingOccurrences(of: ",\"problem\":null", with: "")
        let back = try JSONDecoder().decode(DownloadList.self, from: Data(json.utf8))
        XCTAssertEqual(back.record(id)?.state, .stopped)
        XCTAssertNil(back.record(id)?.problem)
        // And a reason survives a relaunch.
        list.stop(id, problem: .noSpace)
        let again = try JSONDecoder().decode(DownloadList.self, from: try JSONEncoder().encode(list))
        XCTAssertEqual(again.record(id)?.problem, .noSpace)
    }

    // MARK: resume data

    private func resumeData(bytes: Int64, current: Data?, original: Data?, url: String = "https://cdn.example/final.mkv",
                            temp: String? = "CFNetworkDownload_ab12.tmp") -> Data {
        var d: [String: Any] = [DownloadResumeData.bytesKey: bytes, DownloadResumeData.downloadURLKey: url,
                                "NSURLSessionResumeEntityTag": "\"etag-1\"", "NSURLSessionResumeInfoVersion": 2]
        if let current { d[DownloadResumeData.currentRequestKey] = current }
        if let original { d[DownloadResumeData.originalRequestKey] = original }
        if let temp { d[DownloadResumeData.tempFileKey] = temp }
        return try! PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0)
    }

    func testReadsResumeData() {
        let data = resumeData(bytes: 1_999_000_000, current: Data([1]), original: Data([2]))
        let r = DownloadResumeData(data)
        XCTAssertEqual(r?.bytes, 1_999_000_000)
        XCTAssertEqual(r?.tempFileName, "CFNetworkDownload_ab12.tmp")
        XCTAssertEqual(r?.downloadURL, "https://cdn.example/final.mkv")
        XCTAssertEqual(r?.continuesFromRedirect, true)
        XCTAssertNil(DownloadResumeData(Data("not a plist".utf8)))
    }

    func testOldStyleLocalPath() throws {
        let d: [String: Any] = [DownloadResumeData.bytesKey: 5, DownloadResumeData.localPathKey: "/private/var/x/CFNetworkDownload_Q.tmp"]
        let data = try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0)
        XCTAssertEqual(DownloadResumeData(data)?.tempFileName, "CFNetworkDownload_Q.tmp")
    }

    func testExpiredFinalLinkContinuesFromAddonLink() {
        let current = Data("final-request".utf8)
        let original = Data("addon-request".utf8)
        let addon = URL(string: "https://addon.example/resolve/rd/abc/file.mkv")!
        let data = resumeData(bytes: 1_000, current: current, original: original)
        guard let fixed = DownloadResumeData.pointedAtOriginal(data, originalURL: addon),
              let dict = DownloadResumeData.dictionary(fixed) else { return XCTFail("not rewritten") }
        XCTAssertEqual(dict[DownloadResumeData.currentRequestKey] as? Data, original)
        XCTAssertEqual(dict[DownloadResumeData.originalRequestKey] as? Data, original)
        XCTAssertEqual(dict[DownloadResumeData.downloadURLKey] as? String, addon.absoluteString)
        XCTAssertEqual(DownloadResumeData(fixed)?.bytes, 1_000, "the bytes so far stay")
        XCTAssertEqual(dict["NSURLSessionResumeEntityTag"] as? String, "\"etag-1\"", "the file check stays")
        // Already pointing there: nothing to change, so the caller stops instead of looping.
        XCTAssertNil(DownloadResumeData.pointedAtOriginal(fixed, originalURL: addon))
        // No original request in the data: never guessed.
        XCTAssertNil(DownloadResumeData.pointedAtOriginal(resumeData(bytes: 1, current: current, original: nil), originalURL: addon))
    }

    // MARK: whole already

    func testWholeFileAlreadyThere() {
        XCTAssertTrue(DownloadComplete.alreadyWhole(resumeBytes: 2_000, total: 2_000))
        XCTAssertFalse(DownloadComplete.alreadyWhole(resumeBytes: 1_999, total: 2_000))
        XCTAssertFalse(DownloadComplete.alreadyWhole(resumeBytes: 2_000, total: 0), "unknown size: never assumed whole")
        XCTAssertEqual(DownloadComplete.sizeFrom416(contentRange: "bytes */2147483648"), 2_147_483_648)
        XCTAssertEqual(DownloadComplete.sizeFrom416(contentRange: "Bytes 0-99/500"), 500)
        XCTAssertNil(DownloadComplete.sizeFrom416(contentRange: "bytes */*"))
        XCTAssertNil(DownloadComplete.sizeFrom416(contentRange: nil))
    }

    // MARK: link refresh

    func testRefreshPicksSameFileThenSameQuality() {
        typealias C = DownloadLinkRefresh.Candidate
        let list = [C(fileName: "Other.2160p.mkv", quality: "4K"), C(fileName: "Film.2024.1080p.WEB.mkv", quality: "1080p"),
                    C(fileName: "Film.2024.1080p.BluRay.mkv", quality: "1080p")]
        XCTAssertEqual(DownloadLinkRefresh.pick(list, oldFileName: "Film.2024.1080p.BluRay.mkv", oldQuality: "1080p"), 2)
        XCTAssertEqual(DownloadLinkRefresh.pick(list, oldFileName: "Film.2024.1080p.BluRay%20x.mkv", oldQuality: "1080p"), 1)
        XCTAssertNil(DownloadLinkRefresh.pick(list, oldFileName: "gone.mkv", oldQuality: "720p"))
        XCTAssertEqual(DownloadLinkRefresh.quality(fromLabel: "1080p · 2.1 GB · Torrentio"), "1080p")
        XCTAssertNil(DownloadLinkRefresh.quality(fromLabel: nil))
    }

    // MARK: playlists

    func testPlaylistIsNotAFilm() {
        XCTAssertTrue(DownloadFile.looksLikePlaylist(Data("#EXTM3U\n#EXT-X-VERSION:3\n".utf8)))
        XCTAssertTrue(DownloadFile.looksLikePlaylist(Data("<?xml version=\"1.0\"?><MPD xmlns=\"x\">".utf8)))
        XCTAssertFalse(DownloadFile.looksLikePlaylist(Data([0x1A, 0x45, 0xDF, 0xA3, 0x00])))
        XCTAssertTrue(DownloadFile.isPlaylistLink(URL(string: "https://h.example/master.m3u8?t=1")!))
        XCTAssertTrue(DownloadFile.isPlaylistLink(URL(string: "https://h.example/x")!, contentType: "application/vnd.apple.mpegurl"))
        XCTAssertFalse(DownloadFile.isPlaylistLink(URL(string: "https://h.example/film.mkv")!))
    }
}
