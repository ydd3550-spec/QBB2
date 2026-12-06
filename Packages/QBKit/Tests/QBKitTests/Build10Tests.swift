import XCTest
@testable import QBKit

// QBB2-10: the rebuilt player's logic.

final class SeekHoldTests: XCTestCase {
    func testHoldsTheTargetUntilThePlayerArrives() {
        var h = SeekHold()
        h.begin(100, now: 0)
        XCTAssertEqual(h.resolve(reported: 40, now: 0.2), 100, "old second never shows")
        XCTAssertEqual(h.resolve(reported: 99.4, now: 0.5), 100, "a little before: still the target")
        XCTAssertEqual(h.resolve(reported: 100.2, now: 0.8), 100.2)
        XCTAssertFalse(h.isPending)
    }

    func testGivesUpAfterTheTimeout() {
        var h = SeekHold()
        h.begin(50, now: 0)
        XCTAssertEqual(h.resolve(reported: 10, now: 16), 10)
    }

    func testRepeatedSkipsCountFromTheTarget() {
        var h = SeekHold()
        h.begin(70, now: 0)
        XCTAssertEqual(h.base(current: 60), 70)
    }
}

final class EngineChoiceTests: XCTestCase {
    func testAppleOpensMp4AndHlsVlcTheRest() {
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://a.b/f.mp4")!), .native)
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://a.b/x/master.m3u8?t=1")!), .native)
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://a.b/f.mkv")!), .vlc)
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://a.b/dl/12345")!), .vlc)
        XCTAssertEqual(EngineChoice.pick(url: URL(string: "https://a.b/f.mp4")!, nativeFailed: true), .vlc)
    }
}

final class FreezeWatchTests: XCTestCase {
    func testFrozenPictureGetsRestartWithSeekThenReopen() {
        var w = FreezeWatch()
        var t = 0.0
        var now = 0.0
        // Frames move for a while.
        for f in 1...10 { _ = w.feed(frames: f * 24, time: t, moving: true, now: now); t += 0.25; now += 0.25 }
        // Frames stop, time goes on.
        var cures: [FreezeWatch.Cure] = []
        for _ in 0..<60 {
            let c = w.feed(frames: 240, time: t, moving: true, now: now)
            if c != .none { cures.append(c) }
            t += 0.25; now += 0.25
        }
        XCTAssertEqual(cures.first, .restartAndSeek, "first cure: restart the output and seek to the same second")
        XCTAssertEqual(cures.dropFirst().first, .reopen)
    }

    func testPausedOrBufferingIsNeverFrozen() {
        var w = FreezeWatch()
        _ = w.feed(frames: 10, time: 5, moving: true, now: 0)
        for i in 1..<40 {
            XCTAssertEqual(w.feed(frames: 10, time: 5, moving: false, now: Double(i) * 0.25), .none)
        }
    }
}

final class NetworkMeterTests: XCTestCase {
    func testSpeedAndAhead() {
        var m = NetworkMeter()
        m.feed(readBytes: 0, at: 0)
        m.feed(readBytes: 2_097_152, at: 1)
        XCTAssertEqual(m.bytesPerSecond ?? 0, 2_097_152, accuracy: 1)
        XCTAssertEqual(NetworkMeter.speedText(m.bytesPerSecond), "2.0 MB/s")
        m.filmBytesPerSecond = 1_000_000
        m.ahead(readBytes: 30_000_000, playedBytes: 10_000_000)
        XCTAssertEqual(m.aheadSeconds ?? 0, 20, accuracy: 0.01)
        XCTAssertFalse(m.stallSoon)
        m.ahead(seconds: 3)
        m.filmBytesPerSecond = 3_000_000
        XCTAssertTrue(m.stallSoon, "little ahead and the network slower than the film")
        XCTAssertEqual(NetworkMeter.speedText(500 * 1024), "500 KB/s")
    }
}

final class SourceListTests: XCTestCase {
    private func s(_ title: String, _ n: Int, host: String = "cdn.example.com", addon: String = "A") -> AddonStream {
        AddonStream(url: URL(string: "https://\(host)/\(n).mkv")!, name: "", title: title, addonID: addon, addonName: addon)
    }

    func testSizesAreRead() {
        XCTAssertEqual(SourceList.size(of: s("Movie 1080p 💾 2.5 GB", 1)), 2_684_354_560)
        XCTAssertEqual(SourceList.size(of: s("Movie 720p Size: 700MB", 1)), 734_003_200)
        XCTAssertNil(SourceList.size(of: s("Movie 720p", 1)))
        let hinted = AddonStream(url: URL(string: "https://x.y/1.mkv")!, name: "", title: "Movie", addonID: "a", addonName: "A", videoSize: 123_456)
        XCTAssertEqual(SourceList.size(of: hinted), 123_456)
    }

    func testGroupedByQualityBestMarkedDuplicatesAndDeadOut() {
        let list = [
            s("Movie.2160p.ENG 💾 20 GB", 1), s("Movie.1080p.ENG 💾 2 GB", 2), s("Movie 720p 💾 1 GB", 3),
            s("Movie.1080p.ENG 💾 2 GB", 4), // same size + quality + host as 2: a duplicate
            s("Movie 480p", 5), s("Movie 1080p", 6)
        ]
        let rows = SourceList.rows(list, original: "en", removed: [URL(string: "https://cdn.example.com/6.mkv")!])
        XCTAssertEqual(rows.map { $0.url.lastPathComponent }, ["2.mkv", "1.mkv", "3.mkv", "5.mkv"])
        let groups = SourceList.groups(rows)
        XCTAssertEqual(groups.map(\.tier), [.uhd, .fhd, .hd, .low], "4K first, then 1080p, 720p, lower")
        // QBB2-13: on High (the default) the best pick is the 4K file (it was the first ranked 1080p before).
        XCTAssertEqual(groups.flatMap(\.rows).filter(\.best).map { $0.url.lastPathComponent }, ["1.mkv"], "one best, marked")
    }

    func testDataSaverPrefersTheSmallFile() {
        let rows = SourceList.rows([s("Movie 2160p 💾 20 GB", 1), s("Movie 1080p 💾 3 GB", 2), s("Movie 720p 💾 1.2 GB", 3),
                                    s("Movie 720p 💾 900 MB", 4)], original: nil)
        XCTAssertEqual(SourceList.best(rows, profile: .saver)?.url.lastPathComponent, "4.mkv")
        XCTAssertEqual(SourceList.best(rows, profile: .balanced)?.url.lastPathComponent, "2.mkv")
        XCTAssertEqual(SourceList.tryOrder(rows, profile: .saver).first?.url.lastPathComponent, "4.mkv")
    }

    func testDubsAreKeptAndLabeled() {
        let rows = SourceList.rows([s("Film 1080p Türkçe Dublaj", 1), s("Film 1080p TR", 2), s("Film 1080p Arabic Dubbed مدبلج", 3)], original: "en")
        XCTAssertEqual(rows.count, 3, "dubbed sources are kept (item 27)")
        let dub = rows.first { $0.url.lastPathComponent == "1.mkv" }!
        XCTAssertEqual(SourceAudio.of(dub, original: "en"), .dub("tr"))
        let ar = rows.first { $0.url.lastPathComponent == "3.mkv" }!
        XCTAssertEqual(SourceAudio.of(ar, original: "en"), .dub("ar"))
        // A Turkish film: the Turkish source is the original, the dubbed one is ranked after it.
        let tr = SourceList.rows([s("Dizi 1080p English Dub", 1), s("Dizi 1080p Türkçe", 2)], original: "tr")
        XCTAssertEqual(tr.first?.url.lastPathComponent, "2.mkv")
        XCTAssertEqual(SourceAudio.of(tr[0], original: "tr"), .original)
    }

    func testAudioPreferencePicksTheDubTrack() {
        let names = ["Track 1 - [English]", "Track 2 - [Arabic]", "Track 3 - [Turkish]"]
        let ids: [Int32] = [1, 2, 3]
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: ids, original: "en", preferred: .arabic), .pick(2))
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: ids, original: "en", preferred: .turkish), .pick(3))
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: ids, original: "en", preferred: .original), .pick(1))
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Track 1 - [Türkçe]"], ids: [1], original: "tr", preferred: .original), .pick(1))
        XCTAssertEqual(AudioTrackPicker.pick(names: ["English"], ids: [1], original: "en", preferred: .arabic), .pick(1))
    }
}

final class SubtitleSyncTests: XCTestCase {
    private func cues(_ starts: [Double], text: (Int) -> String = { "line \($0)" }) -> [SubtitleCue] {
        starts.enumerated().map { SubtitleCue(start: $0.element, end: $0.element + 1.5, text: text($0.offset)) }
    }

    func testWordsGiveTheExactOffset() {
        // The file shows each line 2.4 s too early compared with the speech.
        let lines = ["Where were you last night", "I told you already Frank", "The money is gone forever",
                     "Get in the car right now", "Nobody leaves this town alive"]
        let file = lines.enumerated().map { SubtitleCue(start: 100 + Double($0.offset) * 4, end: 102 + Double($0.offset) * 4, text: $0.element) }
        var heard: [HeardWord] = []
        for (i, l) in lines.enumerated() {
            for (k, w) in l.split(separator: " ").enumerated() {
                heard.append(HeardWord(text: String(w), time: 100 + 2.4 + Double(i) * 4 + Double(k) * 2 / Double(l.split(separator: " ").count)))
            }
        }
        let off = SubtitleSync.offset(heard: heard, cues: file)
        XCTAssertNotNil(off)
        XCTAssertEqual(off ?? 0, 2.4, accuracy: 0.35, "show the file 2.4 s later")
    }

    func testAnotherLanguageIsLinedUpByRhythm() {
        let starts: [Double] = [10, 13.2, 15, 19.7, 22.1, 26, 27.5, 31.8, 35, 38.4, 41, 45.6]
        let english = cues(starts)
        let arabic = cues(starts.map { $0 - 3.1 })      // the Arabic release is 3.1 s early
        let off = SubtitleSync.offset(other: arabic, reference: english, referenceOffset: 0.5)
        XCTAssertEqual(off ?? 99, 3.6, accuracy: 0.06, "3.1 s to the English file + its own 0.5 s")
    }

    func testSpeechStartsAlone() {
        let lineStarts: [Double] = [200, 203.5, 207, 209.2, 214, 216.8, 221, 224.4]
        let speech = lineStarts.map { $0 + 1.8 }       // people talk 1.8 s after the lines show
        let off = SubtitleSync.offset(speechStarts: speech, cues: cues(lineStarts))
        XCTAssertEqual(off ?? 99, 1.8, accuracy: 0.06)
        let fitGood = SubtitleSync.fit(speechStarts: speech, cues: cues(lineStarts))
        let fitBad = SubtitleSync.fit(speechStarts: speech, cues: cues([200, 201, 211, 212.5, 218, 230, 231, 239]))
        XCTAssertGreaterThan(fitGood?.score ?? 0, fitBad?.score ?? 0, "the file that belongs to the film fits better")
    }

    func testNoGuessWithoutEvidence() {
        XCTAssertNil(SubtitleSync.offset(speechStarts: [1, 2], cues: cues([1, 2, 3, 4, 5])))
        XCTAssertNil(SubtitleSync.offset(heard: [HeardWord(text: "the", time: 1)], cues: cues([1, 2])))
    }

    func testFoldersArabicFirst() {
        let f = SubtitleFolders.group(languages: ["en", "fr", "ar", "en", nil, "ar", "tr", "fr", "fr"], preferred: "ar")
        XCTAssertEqual(f.map(\.code), ["ar", "en", "fr", "tr", "und"])
        XCTAssertEqual(f.first?.items, [2, 5])
    }

    func testOpenSubtitlesHash() {
        // Known value: 128 KB of zeros with size 131072 → the size itself.
        let zeros = Data(count: 65_536)
        XCTAssertEqual(FileHash.openSubtitles(size: 131_072, head: zeros, tail: zeros), "0000000000020000")
        var head = Data(count: 65_536)
        head[0] = 1
        XCTAssertEqual(FileHash.openSubtitles(size: 131_072, head: head, tail: zeros), "0000000000020001")
        XCTAssertNil(FileHash.openSubtitles(size: 100, head: zeros, tail: zeros))
    }

    func testSubtitleExtraArgumentsInTheLink() {
        let m = URL(string: "https://opensubtitles-v3.strem.io/manifest.json")!
        let u = AddonLink.subtitlesURL(manifest: m, type: "movie", id: "tt123", extra: ["videoHash": "abc", "videoSize": "99"])
        XCTAssertEqual(u?.absoluteString, "https://opensubtitles-v3.strem.io/subtitles/movie/tt123/videoHash=abc&videoSize=99.json")
    }
}

final class TitleChoiceTests: XCTestCase {
    func testSeriesChoicesCarryAcrossEpisodes() throws {
        var c = TitleChoices()
        XCTAssertEqual(c.subtitleLanguage(.tv, 1399, defaultLanguage: "ar", original: "en"), "ar", "default language for a new title")
        XCTAssertNil(c.subtitleLanguage(.tv, 1, defaultLanguage: "ar", original: "ar"), "an Arabic series needs no Arabic subtitles")
        c.update(.tv, 1399) { $0.subtitleLanguage = "en"; $0.manualOffset = 0.75; $0.audioLanguage = "en" }
        // Any episode of the same series reads the same choice.
        XCTAssertEqual(c.subtitleLanguage(.tv, 1399, defaultLanguage: "ar", original: "en"), "en")
        XCTAssertEqual(c.choice(.tv, 1399)?.manualOffset, 0.75)
        c.update(.tv, 1399) { $0.subtitleLanguage = "off" }
        XCTAssertNil(c.subtitleLanguage(.tv, 1399, defaultLanguage: "ar", original: "en"))
        // A film with the same id is another title.
        XCTAssertEqual(c.subtitleLanguage(.movie, 1399, defaultLanguage: "ar", original: "en"), "ar")
        let back = try JSONDecoder().decode(TitleChoices.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
    }
}

final class ReplayTests: XCTestCase {
    func testFinishedEpisodeStartsAgainFromTheBeginning() {
        // Stopped in the credits of a 45 min episode: finished, so Play starts at 0 (it used to open at the credits
        // and end at once, item 24).
        XCTAssertTrue(ResumePolicy.finished(position: 2600, duration: 2700))
        XCTAssertNil(ResumePolicy.start(position: 2600, duration: 2700))
        XCTAssertEqual(ResumePolicy.start(position: 1200, duration: 2700), 1200)
        XCTAssertNil(ResumePolicy.start(position: 5, duration: 2700), "under 10 s: from the start")
        let store = ResumeStore(file: nil)
        let key = PlaybackKey(tmdbID: 1, kind: .tv, season: 1, episode: 2)
        store.save(key, position: 2650, duration: 2700)
        XCTAssertNil(store.resume(key))
        XCTAssertTrue(store.isFinished(key))
        store.save(key, position: 15, duration: 2700, at: Date().addingTimeInterval(5))
        XCTAssertEqual(store.resume(key), 15, "watching it again saves the new place")
    }

    func testContinueWatchingDropsFinished() {
        var h = WatchHistory()
        let item = MediaItem(tmdbID: 9, kind: .movie, title: "Film")
        h.record(item, season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000)
        XCTAssertEqual(h.continueWatching().count, 1)
        h.record(item, season: nil, episode: nil, episodeName: nil, position: 5900, duration: 6000, at: Date().addingTimeInterval(1))
        XCTAssertTrue(h.continueWatching().isEmpty, "finished: off the row")
    }
}

final class StreamCachePlanTests: XCTestCase {
    func testPiecesAheadNearestFirst() {
        let p = ChunkPlan(fileSize: 100 * 1_048_576, chunkSize: 2 * 1_048_576)
        XCTAssertEqual(p.count, 50)
        let next = p.next(play: 10 * 1_048_576, ahead: 8 * 1_048_576, have: [5], fetching: [6], limit: 3)
        XCTAssertEqual(next, [7, 8, 9])
        let drop = p.evict(play: 50 * 1_048_576, behind: 4 * 1_048_576, ahead: 10 * 1_048_576, have: [1, 22, 23, 25, 40])
        XCTAssertEqual(drop, [1, 22, 40])
        XCTAssertEqual(p.contiguous(from: 4 * 1_048_576, have: [2, 3], partial: [4: 1000]), 4 * 1_048_576 + 1000)
    }

    func testReadAheadBySetting() {
        XCTAssertEqual(ReadAhead.seconds(profile: .best, lowData: false), 300)
        XCTAssertEqual(ReadAhead.seconds(profile: .saver, lowData: false), 90)
        XCTAssertEqual(ReadAhead.seconds(profile: .best, lowData: true), 60)
        XCTAssertEqual(ChunkPlan.bytes(seconds: 300, rate: 1_000_000), 300_000_000)
    }

    func testHTTPWords() {
        XCTAssertEqual(MiniHTTP.range("bytes=100-", size: 1000), 100...999)
        XCTAssertEqual(MiniHTTP.range("bytes=100-199", size: 1000), 100...199)
        XCTAssertEqual(MiniHTTP.range("bytes=-50", size: 1000), 950...999)
        XCTAssertNil(MiniHTTP.range("bytes=2000-", size: 1000))
        XCTAssertNil(MiniHTTP.range(nil, size: 1000))
        let req = MiniHTTP.parseRequest(Data("GET /s/abc.mkv HTTP/1.1\r\nRange: bytes=5-\r\nHost: x\r\n\r\n".utf8))
        XCTAssertEqual(req?.path, "/s/abc.mkv")
        XCTAssertEqual(req?.headers["range"], "bytes=5-")
        XCTAssertNil(MiniHTTP.parseRequest(Data("GET / HTTP/1.1\r\nHost".utf8)))
        let head = String(data: MiniHTTP.head(status: 206, size: 1000, range: 100...199, type: "video/mp4"), encoding: .utf8) ?? ""
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 206"))
        XCTAssertTrue(head.contains("Content-Range: bytes 100-199/1000"))
        XCTAssertTrue(head.contains("Content-Length: 100"))
        XCTAssertEqual(MiniHTTP.totalSize(contentRange: "bytes 0-1/12345"), 12345)
    }
}

final class BlackBarsTests: XCTestCase {
    func testFindsEqualBarsOnly() {
        let rows = Array(repeating: 5.0, count: 12) + Array(repeating: 120.0, count: 76) + Array(repeating: 6.0, count: 12)
        XCTAssertEqual(BlackBars.contentShare(rowLuma: rows) ?? 0, 0.76, accuracy: 0.001)
        XCTAssertNil(BlackBars.contentShare(rowLuma: Array(repeating: 120.0, count: 100)), "no bars")
        let dark = Array(repeating: 5.0, count: 40) + Array(repeating: 120.0, count: 60)
        XCTAssertNil(BlackBars.contentShare(rowLuma: dark), "a dark top only is a scene, not bars")
    }
}
