import XCTest
@testable import QBKit

// QBB2-9 (step 3): subtitles, watch history (My Box), downloads, natural end of a film, trailer fallbacks.
// Expected values are worked by hand (literals), never recomputed the way the code does.

final class SubtitleParserTests: XCTestCase {
    func testSRTCuesWithMultipleLinesAndTagsStripped() {
        let srt = "1\r\n00:00:01,500 --> 00:00:04,000\r\n<i>Hello</i>\r\nthere\r\n\r\n2\r\n00:01:02,000 --> 00:01:03,250\r\n{\\an8}<font color=\"#fff\">Top</font>\r\n"
        let cues = SubtitleParser.parse(srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 1.5, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 4.0, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "Hello\nthere")
        XCTAssertEqual(cues[1].start, 62.0, accuracy: 0.001)
        XCTAssertEqual(cues[1].end, 63.25, accuracy: 0.001)
        XCTAssertEqual(cues[1].text, "Top")
    }

    func testWebVTTWithShortTimesAndCueSettings() {
        let vtt = "WEBVTT\n\nNOTE a comment\n\nintro\n00:05.000 --> 00:07.500 align:start position:10%\nأهلًا\n\n01:00:00.000 --> 01:00:02.000\nآخر سطر\n"
        let cues = SubtitleParser.parse(vtt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 5.0, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 7.5, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "أهلًا")
        XCTAssertEqual(cues[1].start, 3600.0, accuracy: 0.001)
    }

    func testBrokenBlocksAreSkippedAndCuesComeOutInTimeOrder() {
        let srt = "1\n00:00:09,000 --> 00:00:10,000\nlate\n\n2\nnot a time\nnoise\n\n3\n00:00:02,000 --> 00:00:03,000\nearly\n\n4\n00:00:05,000 --> 00:00:06,000\n\n"
        let cues = SubtitleParser.parse(srt)
        XCTAssertEqual(cues.map(\.text), ["early", "late"])
    }

    func testArabicWindows1256FileIsDecoded() {
        // "مرحبا" in Windows-1256 (the usual encoding of older Arabic .srt files).
        let data = Data([227, 209, 205, 200, 199])
        XCTAssertEqual(SubtitleText.decode(data), "مرحبا")
    }

    func testUTF8WithBOMAndUTF16AreDecoded() {
        XCTAssertEqual(SubtitleText.decode(Data([0xEF, 0xBB, 0xBF]) + Data("سلام".utf8)), "سلام")
        var le = Data([0xFF, 0xFE])
        le.append(contentsOf: [0x48, 0x00, 0x69, 0x00])
        XCTAssertEqual(SubtitleText.decode(le), "Hi")
    }
}

final class SubtitleTimelineTests: XCTestCase {
    private let cues = [SubtitleCue(start: 1, end: 2, text: "a"), SubtitleCue(start: 5, end: 8, text: "b"),
                        SubtitleCue(start: 7, end: 9, text: "c")]

    func testTextAtATime() {
        let t = SubtitleTimeline(cues)
        XCTAssertNil(t.text(at: 0.5))
        XCTAssertEqual(t.text(at: 1.2), "a")
        XCTAssertNil(t.text(at: 3))
        XCTAssertEqual(t.text(at: 7.5), "b\nc")
        XCTAssertEqual(t.text(at: 8.5), "c")
    }

    func testLaterOffsetShowsTheLineLater() {
        // +1.0 s (later): the line that starts at 1 s shows from 2 s.
        let t = SubtitleTimeline(cues)
        XCTAssertNil(t.text(at: 1.5, offset: 1.0))
        XCTAssertEqual(t.text(at: 2.5, offset: 1.0), "a")
        // -1.0 s (earlier): it shows from 0 s.
        XCTAssertEqual(t.text(at: 0.2, offset: -1.0), "a")
    }
}

final class SubtitleSettingsTests: XCTestCase {
    func testOffsetMovesInQuarterSecondsWithinThreeSeconds() {
        var s = SubtitleSettings()
        XCTAssertEqual(s.offset, 0)
        s.later()
        s.later()
        XCTAssertEqual(s.offset, 0.5, accuracy: 0.0001)
        s.earlier()
        XCTAssertEqual(s.offset, 0.25, accuracy: 0.0001)
        for _ in 0..<40 { s.later() }
        XCTAssertEqual(s.offset, 3, accuracy: 0.0001)
        for _ in 0..<60 { s.earlier() }
        XCTAssertEqual(s.offset, -3, accuracy: 0.0001)
        s.autoOffset = 4.2
        XCTAssertEqual(s.total, 1.2, accuracy: 0.0001, "automatic sync plus his own change")
    }

    func testOffsetLabelUsesWesternDigitsAndASign() {
        var s = SubtitleSettings()
        XCTAssertEqual(s.offsetLabel, "0.00")
        s.later()
        XCTAssertEqual(s.offsetLabel, "+0.25")
        s.earlier(); s.earlier(); s.earlier(); s.earlier(); s.earlier()
        XCTAssertEqual(s.offsetLabel, "-1.00")
    }

    func testDefaultsAreArabicMediumOutlineAndSurviveSaving() throws {
        var s = SubtitleSettings()
        XCTAssertEqual(s.language, "ar")
        XCTAssertEqual(s.size, .medium)
        XCTAssertEqual(s.style, .outline)
        s.size = .large
        s.style = .box
        s.language = "en"
        let back = try JSONDecoder().decode(SubtitleSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testOffsetIsNotSavedBetweenFilms() throws {
        var s = SubtitleSettings()
        s.later()
        let back = try JSONDecoder().decode(SubtitleSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.offset, 0)
    }

    func testPointSizes() {
        XCTAssertEqual(SubtitleSettings.Size.small.points, 16)
        XCTAssertEqual(SubtitleSettings.Size.medium.points, 20)
        XCTAssertEqual(SubtitleSettings.Size.large.points, 26)
    }
}

final class SubtitleAutoPickTests: XCTestCase {
    func testPicksThePreferredLanguageForAForeignFilm() {
        XCTAssertEqual(SubtitleAutoPick.index(languages: [nil, "en", "ar"], preferred: "ar", original: "en"), 2)
    }

    func testNoSubtitleWhenTheFilmIsAlreadyInThatLanguage() {
        XCTAssertNil(SubtitleAutoPick.index(languages: ["ar", "en"], preferred: "ar", original: "ar"))
    }

    func testOffMeansNothingIsPicked() {
        XCTAssertNil(SubtitleAutoPick.index(languages: ["ar"], preferred: "off", original: "en"))
    }

    func testNothingInThatLanguage() {
        XCTAssertNil(SubtitleAutoPick.index(languages: ["en", "fr"], preferred: "ar", original: "ko"))
    }
}

final class WatchHistoryTests: XCTestCase {
    private func film(_ id: Int) -> MediaItem { MediaItem(tmdbID: id, kind: .movie, title: "F\(id)") }
    private func show(_ id: Int) -> MediaItem { MediaItem(tmdbID: id, kind: .tv, title: "S\(id)") }
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testContinueWatchingNeedsTenSecondsAndNotFinished() {
        var h = WatchHistory()
        h.record(film(1), season: nil, episode: nil, episodeName: nil, position: 7, duration: 6000, at: t0)
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: t0.addingTimeInterval(1))
        h.record(film(3), season: nil, episode: nil, episodeName: nil, position: 5800, duration: 6000, at: t0.addingTimeInterval(2))
        XCTAssertEqual(h.continueWatching().map(\.item.tmdbID), [2])
    }

    func testNewestFirstAndOneCardPerSeriesWithItsLatestEpisode() {
        var h = WatchHistory()
        h.record(show(7), season: 1, episode: 1, episodeName: "Pilot", position: 900, duration: 2400, at: t0)
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: t0.addingTimeInterval(5))
        h.record(show(7), season: 1, episode: 2, episodeName: "Two", position: 300, duration: 2400, at: t0.addingTimeInterval(9))
        let list = h.continueWatching()
        XCTAssertEqual(list.map(\.item.id), ["tv-7", "movie-2"])
        XCTAssertEqual(list.first?.episode, 2)
        XCTAssertEqual(list.first?.remaining ?? 0, 2100, accuracy: 0.01)
        XCTAssertEqual(list.first?.progress ?? 0, 0.125, accuracy: 0.0001)
    }

    func testRecentlyWatchedListsFinishedAndMarkedTitlesNewestFirst() {
        var h = WatchHistory()
        h.record(film(3), season: nil, episode: nil, episodeName: nil, position: 5800, duration: 6000, at: t0)
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: t0.addingTimeInterval(1))
        h.markWatched(film(9), at: t0.addingTimeInterval(2))
        XCTAssertEqual(h.recent().map(\.item.tmdbID), [9, 3])
        XCTAssertTrue(h.isWatched(film(3)))
        XCTAssertFalse(h.isWatched(film(2)))
    }

    func testMarkWatchedTakesItOutOfContinueWatchingAndUnmarkBringsItBack() {
        var h = WatchHistory()
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: t0)
        h.markWatched(film(2), at: t0.addingTimeInterval(1))
        XCTAssertTrue(h.continueWatching().isEmpty)
        XCTAssertEqual(h.recent().map(\.item.tmdbID), [2])
        h.unmarkWatched(film(2))
        XCTAssertEqual(h.continueWatching().map(\.item.tmdbID), [2])
        XCTAssertTrue(h.recent().isEmpty)
    }

    func testRemoveFromContinueWatchingKeepsNothingOfIt() {
        var h = WatchHistory()
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: t0)
        h.remove(film(2))
        XCTAssertTrue(h.continueWatching().isEmpty)
        XCTAssertTrue(h.recent().isEmpty)
    }

    func testClearAndSaving() throws {
        var h = WatchHistory()
        h.record(show(7), season: 2, episode: 3, episodeName: "X", position: 900, duration: 2400, at: t0)
        h.markWatched(film(5), at: t0)
        let back = try JSONDecoder().decode(WatchHistory.self, from: JSONEncoder().encode(h))
        XCTAssertEqual(back, h)
        h.clear()
        XCTAssertTrue(h.isEmpty)
    }

    func testAnOlderSaveNeverReplacesANewerOne() {
        var h = WatchHistory()
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 900, duration: 6000, at: t0.addingTimeInterval(10))
        h.record(film(2), season: nil, episode: nil, episodeName: nil, position: 100, duration: 6000, at: t0)
        XCTAssertEqual(h.continueWatching().first?.position ?? 0, 900, accuracy: 0.01)
    }
}

final class DownloadListTests: XCTestCase {
    private let film = MediaItem(tmdbID: 11, kind: .movie, title: "Film")
    private let show = MediaItem(tmdbID: 22, kind: .tv, title: "Show")
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    func testAddProgressFinishAndFind() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0)
        XCTAssertEqual(list.items.first?.state, .finding)
        list.started(a, fileName: "\(a).mkv")
        list.progress(a, written: 50, total: 200)
        XCTAssertEqual(list.items.first?.fraction ?? 0, 0.25, accuracy: 0.0001)
        XCTAssertNil(list.finished(for: PlaybackKey(tmdbID: 11, kind: .movie)))
        list.finish(a, bytes: 200)
        XCTAssertEqual(list.finished(for: PlaybackKey(tmdbID: 11, kind: .movie))?.id, a)
        XCTAssertEqual(list.items.first?.state, .done)
    }

    func testEpisodesAreTheirOwnDownloadsAndNewestComeFirst() {
        var list = DownloadList()
        _ = list.add(item: show, season: 1, episode: 1, episodeName: "One", at: t0)
        _ = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0.addingTimeInterval(5))
        _ = list.add(item: show, season: 1, episode: 2, episodeName: "Two", at: t0.addingTimeInterval(9))
        XCTAssertEqual(list.items.map(\.key.id), ["tv-22-s1e2", "movie-11", "tv-22-s1e1"])
    }

    func testTheSameTitleTwiceIsOneDownload() {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0)
        let b = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0.addingTimeInterval(3))
        XCTAssertEqual(a, b)
        XCTAssertEqual(list.items.count, 1)
    }

    func testRemoveAndSaving() throws {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0)
        list.started(a, fileName: "x.mp4")
        list.finish(a, bytes: 1_500_000_000)
        let back = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(back, list)
        list.remove(a)
        XCTAssertTrue(list.items.isEmpty)
    }

    func testDownloadsCutOffWhenTheAppClosedCountAsStopped() throws {
        var list = DownloadList()
        let a = list.add(item: film, season: nil, episode: nil, episodeName: nil, at: t0)
        list.started(a, fileName: "x.mp4")
        list.progress(a, written: 10, total: 100)
        var back = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(list))
        back.resetUnfinished()
        XCTAssertEqual(back.items.first?.state, .stopped)
    }

    func testFileExtension() {
        XCTAssertEqual(DownloadFile.ext(url: URL(string: "https://h.example/a/b/Movie.2024.1080p.mkv?x=1")!, contentType: nil), "mkv")
        XCTAssertEqual(DownloadFile.ext(url: URL(string: "https://h.example/dl/12345")!, contentType: "video/mp4"), "mp4")
        XCTAssertEqual(DownloadFile.ext(url: URL(string: "https://h.example/dl/12345")!, contentType: "video/x-matroska"), "mkv")
        XCTAssertEqual(DownloadFile.ext(url: URL(string: "https://h.example/dl/12345")!, contentType: "application/octet-stream"), "mkv")
    }

    func testSizesInWesternDigits() {
        XCTAssertEqual(ByteSize.text(0), "0 MB")
        XCTAssertEqual(ByteSize.text(734_003_200), "700 MB")
        XCTAssertEqual(ByteSize.text(1_610_612_736), "1.5 GB")
    }
}

final class NaturalEndTests: XCTestCase {
    func testStoppingInTheLastSecondsIsTheEndOfTheFilm() {
        XCTAssertTrue(PlaybackEnd.isNaturalEnd(time: 38.5, duration: 40))
        XCTAssertTrue(PlaybackEnd.isNaturalEnd(time: 5_830, duration: 6_000))
        XCTAssertFalse(PlaybackEnd.isNaturalEnd(time: 22, duration: 40))
        XCTAssertFalse(PlaybackEnd.isNaturalEnd(time: 3_000, duration: 6_000))
        XCTAssertFalse(PlaybackEnd.isNaturalEnd(time: 10, duration: 0))
    }
}

final class TrailerFallbackTests: XCTestCase {
    func testTrailersRankedBestFirstSoTheNextOneCanBeTried() {
        let list = [Trailer(key: "teaser", language: "en", size: 1080, official: true, type: "Teaser"),
                    Trailer(key: "ar", language: "ar", size: 720, official: true, type: "Trailer"),
                    Trailer(key: "en", language: "en", size: 2160, official: true, type: "Trailer"),
                    Trailer(key: "clip", language: "en", size: 1080, official: true, type: "Clip")]
        XCTAssertEqual(TMDBClient.rankTrailers(list, language: "ar").map(\.key), ["ar", "en", "teaser", "clip"])
        XCTAssertEqual(TMDBClient.pickTrailer(list, language: "ar")?.key, "ar")
    }
}

/// QBB2-9 bug from his phone: the ring kept turning on the play button (and over the picture) while the episode
/// played and its time moved on. The ring now follows the film's clock only: it shows when the time has not moved
/// for a second while he wants it playing, and goes the moment the time moves again.
final class StallDetectorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 3_000_000)

    func testPlayingWithTheClockMovingNeverShowsTheRing() {
        var d = StallDetector()
        for i in 0..<40 {
            // VLC may say "buffering" all along; only the clock counts: 15:53 → 15:55 in quarter seconds.
            XCTAssertFalse(d.feed(wantPlaying: true, time: 953 + Double(i) * 0.25, at: t0.addingTimeInterval(Double(i) * 0.25)))
        }
    }

    func testAClockStuckForASecondShowsTheRingAndItGoesAtTheNextFrame() {
        var d = StallDetector()
        XCTAssertFalse(d.feed(wantPlaying: true, time: 100, at: t0))
        XCTAssertFalse(d.feed(wantPlaying: true, time: 100, at: t0.addingTimeInterval(0.5)))
        XCTAssertTrue(d.feed(wantPlaying: true, time: 100, at: t0.addingTimeInterval(1.1)))
        XCTAssertFalse(d.feed(wantPlaying: true, time: 100.2, at: t0.addingTimeInterval(1.35)))
    }

    func testPausedNeverShowsTheRing() {
        var d = StallDetector()
        XCTAssertFalse(d.feed(wantPlaying: false, time: 50, at: t0))
        XCTAssertFalse(d.feed(wantPlaying: false, time: 50, at: t0.addingTimeInterval(5)))
        // Pressing play again starts a fresh second of grace.
        XCTAssertFalse(d.feed(wantPlaying: true, time: 50, at: t0.addingTimeInterval(5.2)))
        XCTAssertTrue(d.feed(wantPlaying: true, time: 50, at: t0.addingTimeInterval(6.3)))
    }

    func testASeekBackCountsAsTheClockMoving() {
        var d = StallDetector()
        _ = d.feed(wantPlaying: true, time: 300, at: t0)
        XCTAssertFalse(d.feed(wantPlaying: true, time: 290, at: t0.addingTimeInterval(0.9)))
        XCTAssertFalse(d.feed(wantPlaying: true, time: 290, at: t0.addingTimeInterval(1.5)))
    }
}
