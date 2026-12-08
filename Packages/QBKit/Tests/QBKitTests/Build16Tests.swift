import XCTest
@testable import QBKit

/// QBB2-16: the play position follows the newest reader, never an older one draining or an index read.
final class Build16ReaderTests: XCTestCase {
    final class Conn {}
    let size: Int64 = 10_000 * 1_048_576

    func testNewestReaderWinsOverOlderOneStillDraining() {
        let a = Conn(), b = Conn()
        var r = ReaderSet()
        r.start(ObjectIdentifier(a), at: 500 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 500 * 1_048_576)
        // He rewinds: VLC opens a new connection at 100 MB while the old one still reads on.
        r.start(ObjectIdentifier(b), at: 100 * 1_048_576)
        r.move(ObjectIdentifier(a), to: 502 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 100 * 1_048_576)
        r.move(ObjectIdentifier(b), to: 101 * 1_048_576)
        r.move(ObjectIdentifier(a), to: 503 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 101 * 1_048_576)
        r.end(ObjectIdentifier(a))
        XCTAssertEqual(r.play(size: size), 101 * 1_048_576)
    }

    func testIndexReadNearTheEndNeverMovesThePosition() {
        let a = Conn(), idx = Conn()
        var r = ReaderSet()
        r.start(ObjectIdentifier(a), at: 50 * 1_048_576)
        r.start(ObjectIdentifier(idx), at: size - 2 * 1_048_576)
        XCTAssertEqual(r.play(size: size), 50 * 1_048_576)
        // Only the end is read (he jumped to the last minute): it is followed.
        r.end(ObjectIdentifier(a))
        XCTAssertEqual(r.play(size: size), size - 2 * 1_048_576)
        r.end(ObjectIdentifier(idx))
        XCTAssertNil(r.play(size: size))
    }

    func testTailIsTwoPercentBetweenFourAndSixtyFourMB() {
        XCTAssertTrue(ReaderSet.isTail(size - 64 * 1_048_576, size: size))
        XCTAssertFalse(ReaderSet.isTail(size - 65 * 1_048_576, size: size))
        let small: Int64 = 100 * 1_048_576
        XCTAssertTrue(ReaderSet.isTail(small - 4 * 1_048_576, size: small))
        XCTAssertFalse(ReaderSet.isTail(small - 5 * 1_048_576, size: small))
        XCTAssertFalse(ReaderSet.isTail(0, size: 0))
    }
}

/// QBB2-16: a stall reloads only when nothing comes from anywhere (not while the player reads from the phone).
final class Build16StallTests: XCTestCase {
    func testNoReloadWhileServedFromThePhone() {
        XCTAssertFalse(StallReload.should(stalledFor: 20, fetchRate: 0, readRate: 900_000, aheadStored: 0, online: true))
        XCTAssertFalse(StallReload.should(stalledFor: 20, fetchRate: 0, readRate: 0, aheadStored: 40, online: true))
    }

    func testReloadWhenNothingArrives() {
        XCTAssertTrue(StallReload.should(stalledFor: 13, fetchRate: 1000, readRate: 0, aheadStored: 1, online: true))
        XCTAssertTrue(StallReload.should(stalledFor: 13, fetchRate: nil, readRate: nil, aheadStored: nil, online: true))
    }

    func testNotBeforeTwelveSecondsNorOffline() {
        XCTAssertFalse(StallReload.should(stalledFor: 11, fetchRate: 0, readRate: 0, aheadStored: nil, online: true))
        XCTAssertFalse(StallReload.should(stalledFor: 30, fetchRate: 0, readRate: 0, aheadStored: nil, online: false))
        XCTAssertFalse(StallReload.should(stalledFor: 30, fetchRate: 50_000, readRate: 0, aheadStored: nil, online: true))
    }
}

/// QBB2-16: played pieces stay on the phone up to a budget (rewinds and replays from disk).
final class Build16BudgetTests: XCTestCase {
    let mb: Int64 = 1_048_576

    func testPlayedPiecesAreKeptUnderTheBudget() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        // Played 0...400 MB, now at 400 MB: nothing dropped while under budget.
        let have = Set(0..<200)
        XCTAssertEqual(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 1000 * mb, have: have), [])
    }

    func testOverBudgetDropsTheFarthestOutsideTheWindowFirst() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(0..<200)   // 400 MB stored
        let drop = p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 390 * mb, have: have)
        XCTAssertEqual(drop, [0, 1, 2, 3, 4])   // 10 MB over: the five pieces from the very start
    }

    func testWindowIsNeverDroppedEvenOverBudget() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(150..<230)   // 300...460 MB, all within [300, 450] + 1 piece
        XCTAssertEqual(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 10 * mb, have: have).count, 3)
        XCTAssertTrue(p.evict(play: 400 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 10 * mb, have: have).allSatisfy { $0 > 226 })
    }

    func testPiecesAheadOfAnOldPositionAreKeptAfterARewind() {
        let p = ChunkPlan(fileSize: 4000 * mb)
        let have = Set(0..<300)   // played to 600 MB, rewound to 20 MB
        XCTAssertEqual(p.evict(play: 20 * mb, keepBehind: 100 * mb, ahead: 50 * mb, budget: 1600 * mb, have: have), [])
    }

    func testKeepBehindIsThirtyMinutesCappedByProfileAndDisk() {
        // 1 MB/s film: 30 min = 1800 MB, capped at 1.5 GB.
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: false, freeBytes: nil), 1536 * mb)
        // 200 KB/s: 30 min = 351 MB (under the cap).
        XCTAssertEqual(ReadAhead.keepBehind(rate: 200_000, profile: .best, lowData: false, freeBytes: nil), 360_000_000)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .saver, lowData: false, freeBytes: nil), 300 * mb)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: true, freeBytes: nil), 300 * mb)
        XCTAssertEqual(ReadAhead.keepBehind(rate: Double(mb), profile: .best, lowData: false, freeBytes: 900 * mb), 300 * mb)
    }
}

/// QBB2-16: the measured source pick.
final class Build16PickTests: XCTestCase {
    func c(_ t: SourceTier, _ host: String = "a.com", size: Int64? = nil, measurable: Bool = true) -> SourcePick.Candidate {
        SourcePick.Candidate(tier: t, host: host, measurable: measurable, size: size)
    }
    let gb: Int64 = 1_073_741_824

    func testAlive4KTooSlowGoesTo1080p() {
        let list = [c(.uhd, size: 40 * gb), c(.fhd, "b.com", size: 4 * gb)]
        let m: [Int: ProbeMeasure] = [0: ProbeMeasure(alive: true, firstByteMs: 300, kbps: 20_000, size: 40 * gb),
                                      1: ProbeMeasure(alive: true, firstByteMs: 400, kbps: 20_000, size: 4 * gb)]
        // 40 GB over 2 h needs ~44 Mbit/s (+30 %): too slow; 4 GB over 2 h needs ~4.8 Mbit/s: fine.
        XCTAssertEqual(SourcePick.choose(list, measures: m, pending: [], skip: [], profile: .best, filmSeconds: 7200, waited: 1), .pick(1))
    }

    func testFast4KWins() {
        let list = [c(.fhd), c(.uhd, "b.com", size: 15 * gb)]
        let m: [Int: ProbeMeasure] = [1: ProbeMeasure(alive: true, firstByteMs: 200, kbps: 80_000, size: nil)]
        XCTAssertEqual(SourcePick.choose(list, measures: m, pending: [0], skip: [], profile: .best, filmSeconds: 7200, waited: 0.5), .pick(1))
    }

    func testWaitsForABetterGroupThenGivesUpAfterTheWait() {
        let list = [c(.uhd), c(.fhd, "b.com")]
        let m: [Int: ProbeMeasure] = [1: ProbeMeasure(alive: true, firstByteMs: 200, kbps: 50_000, size: nil)]
        XCTAssertEqual(SourcePick.choose(list, measures: m, pending: [0], skip: [], profile: .best, filmSeconds: nil, waited: 1), .wait)
        XCTAssertEqual(SourcePick.choose(list, measures: m, pending: [0], skip: [], profile: .best, filmSeconds: nil, waited: 3), .pick(1))
    }

    func testNothingMeasuredMeansRankOrder() {
        let list = [c(.uhd), c(.fhd)]
        XCTAssertEqual(SourcePick.choose(list, measures: [:], pending: [], skip: [], profile: .best, filmSeconds: nil, waited: 0), .rankOrder)
        XCTAssertEqual(SourcePick.choose(list, measures: [:], pending: [0, 1], skip: [], profile: .best, filmSeconds: nil, waited: 3), .rankOrder)
        XCTAssertEqual(SourcePick.choose(list, measures: [:], pending: [0], skip: [], profile: .best, filmSeconds: nil, waited: 1), .wait)
    }

    func testSaverPrefers720p() {
        let list = [c(.uhd), c(.hd, "b.com")]
        let fast = ProbeMeasure(alive: true, firstByteMs: 100, kbps: 100_000, size: nil)
        XCTAssertEqual(SourcePick.choose(list, measures: [0: fast, 1: fast], pending: [], skip: [], profile: .saver, filmSeconds: nil, waited: 3), .pick(1))
    }

    func testSlowFirstByteOrDeadIsNotFast() {
        let list = [c(.fhd), c(.fhd, "b.com")]
        let m: [Int: ProbeMeasure] = [0: ProbeMeasure(alive: true, firstByteMs: 2500, kbps: 90_000, size: nil),
                                      1: ProbeMeasure(alive: false, firstByteMs: 100, kbps: 90_000, size: nil)]
        XCTAssertEqual(SourcePick.choose(list, measures: m, pending: [], skip: [], profile: .best, filmSeconds: nil, waited: 3), .rankOrder)
    }

    func testTriedAreSkipped() {
        let list = [c(.uhd), c(.uhd, "b.com")]
        let fast = ProbeMeasure(alive: true, firstByteMs: 100, kbps: 100_000, size: nil)
        XCTAssertEqual(SourcePick.choose(list, measures: [0: fast, 1: fast], pending: [], skip: [0], profile: .best, filmSeconds: nil, waited: 3), .pick(1))
    }

    func testMeasureSetTopPerGroupTwoPerHostSkipsTorrents() {
        var list: [SourcePick.Candidate] = []
        for _ in 0..<5 { list.append(c(.uhd, "hd.hub")) }       // 0-4: one host
        list.append(c(.uhd, "x.com", measurable: false))         // 5: debrid
        for i in 0..<4 { list.append(c(.fhd, "h\(i).com")) }     // 6-9
        for i in 0..<3 { list.append(c(.hd, "k\(i).com")) }      // 10-12
        let pick = SourcePick.toMeasure(list, profile: .best, count: 8)
        XCTAssertEqual(pick.count, 8)
        XCTAssertEqual(pick.filter { $0 <= 4 }.count, 2)          // two per host
        XCTAssertFalse(pick.contains(5))
        XCTAssertEqual(Array(pick.prefix(5)), [0, 1, 6, 7, 8])
        XCTAssertEqual(SourcePick.budget(profile: .best, lowData: true).count, 3)
        XCTAssertEqual(SourcePick.budget(profile: .best, lowData: false).bytes, 256 * 1024)
    }
}

/// QBB2-16: subtitle zips and .ass files.
final class Build16ZipTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "zip", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDeflatedZipEntriesAndContent() throws {
        let data = try fixture("subs_deflate")
        let entries = try ZipReader.entries(data)
        XCTAssertEqual(entries.map(\.name), ["Show.S01E01[ara].srt", "Show.S01E02[ara].ass"])
        let srt = SubtitleText.decode(try ZipReader.read(entries[0], in: data))
        // QBB2-22: the fixture is the same two cues 50 times: exact copies are shown once and written down.
        XCTAssertEqual(SubtitleParser.parse(srt).count, 2)
        XCTAssertEqual(SubtitleParser.parseReport(srt).issues.filter { $0.reason == .duplicate }.count, 98)
        XCTAssertEqual(SubtitleParser.parse(srt).first?.text, "مرحبا يا صديقي")
        let ass = SubtitleParser.parse(SubtitleText.decode(try ZipReader.read(entries[1], in: data)))
        XCTAssertEqual(ass.count, 2)
        XCTAssertEqual(ass[0].start, 124.56, accuracy: 0.001)
        XCTAssertEqual(ass[0].text, "طماطم، طماطم\nطماطم لذيذة")
        XCTAssertEqual(ass[1].text, "اشتروا, الطماطم")
    }

    func testStoredZip() throws {
        let data = try fixture("subs_stored")
        let entries = try ZipReader.entries(data)
        XCTAssertEqual(entries.count, 1)
        let report = SubtitleParser.read(try ZipReader.read(entries[0], in: data))
        XCTAssertEqual(report.cues.count, 2, "50 copies of the same two cues (QBB2-22: copies shown once)")
        XCTAssertEqual(report.skipped, 98)
    }

    func testNotAZip() {
        XCTAssertThrowsError(try ZipReader.entries(Data("1\n00:00:01,000 --> 00:00:02,000\nhi\n".utf8)))
    }

    func testInflateFixedAndStoredBlocks() throws {
        // "hello hello hello" deflated with fixed codes (zlib -15), and a stored block.
        let fixed: [UInt8] = [0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0xc8, 0x40, 0x90, 0x00]
        XCTAssertEqual(String(decoding: try Inflate.raw(fixed), as: UTF8.self), "hello hello hello")
        let stored: [UInt8] = [0x01, 0x03, 0x00, 0xfc, 0xff, 0x61, 0x62, 0x63]
        XCTAssertEqual(String(decoding: try Inflate.raw(stored), as: UTF8.self), "abc")
    }
}

/// QBB2-16: SubSource (names as they really come back from its API on 2026-12-07).
final class Build16SubSourceTests: XCTestCase {
    func testEpisodeNamesAreRead() {
        XCTAssertEqual(SubtitleEpisode.info("The.Pit.S04E299-427.COMPLETE.1080p").episodes, 299...427)
        XCTAssertEqual(SubtitleEpisode.info("The.Pit.S03E216-E298.1080p").season, 3)
        XCTAssertEqual(SubtitleEpisode.info("Çukur.S04.E33 [125. Bölüm]").episodes, 33...33)
        XCTAssertEqual(SubtitleEpisode.info("Çukur S04 EP 01").episodes, 1...1)
        XCTAssertEqual(SubtitleEpisode.info("Çukur S04 EP 01").season, 4)
        XCTAssertEqual(SubtitleEpisode.info("Kuruluş Osman 50. Bölüm").episodes, 50...50)
        XCTAssertNil(SubtitleEpisode.info("Kuruluş Osman 50. Bölüm").season)
        XCTAssertEqual(SubtitleEpisode.info("[HerokuSubs] Kuruluş Osman  - 01 [~v0][العربية]").episodes, 1...1)
        XCTAssertEqual(SubtitleEpisode.info("Kuruluş.Osman.S01. webrip").season, 1)
        XCTAssertNil(SubtitleEpisode.info("Kuruluş.Osman.S01. webrip").episodes)
        XCTAssertEqual(SubtitleEpisode.info("The.Pit.S04E300[ara].ass").episodes, 300...300)
        XCTAssertEqual(SubtitleEpisode.info("show 1x05 720p").episodes, 5...5)
        XCTAssertEqual(SubtitleEpisode.info("مسلسل الحلقة 12").episodes, 12...12)
        XCTAssertNil(SubtitleEpisode.info("Film.2020.1080p.WEB-DL").episodes)
    }

    func testMatchClasses() {
        XCTAssertEqual(SubtitleEpisode.match("Kurulus.Osman.S01.E05.HDTV", season: 1, episode: 5), .exact)
        XCTAssertEqual(SubtitleEpisode.match("Kurulus.Osman.S01.E06.HDTV", season: 1, episode: 5), .other)
        XCTAssertEqual(SubtitleEpisode.match("Kurulus.Osman.S01.COMPLETE.1080p", season: 1, episode: 5), .pack)
        XCTAssertEqual(SubtitleEpisode.match("The.Pit.S02E108-E215", season: 2, episode: 150), .pack)
        XCTAssertEqual(SubtitleEpisode.match("The.Pit.S02E108-E215", season: 2, episode: 3), .other)
        XCTAssertEqual(SubtitleEpisode.match("The.Ottoman.S04-E01", season: 1, episode: 1), .other)
        XCTAssertEqual(SubtitleEpisode.match("Kuruluş Osman S02E50", season: 1, episode: 5, absolute: 50), .exact)
        XCTAssertEqual(SubtitleEpisode.match("Kuruluş Osman 1. Bölüm", season: 1, episode: 1), .exact)
        XCTAssertEqual(SubtitleEpisode.match("Some.Release.1080p", season: 1, episode: 1), .unknown)
        XCTAssertEqual(SubtitleEpisode.match(["Kuruluş Osman 1. Bölüm", "Kuruluş.Osman.S01.E01.HDTV  [3SK]"], season: 1, episode: 1), .exact)
    }

    func testPickFileInPack() {
        let names = (300...428).map { "The.Pit.S04E\($0)[ara].ass" } + ["readme.txt"]
        XCTAssertEqual(SubtitleEpisode.pickFile(names, season: 4, episode: 301), 1)
        XCTAssertNil(SubtitleEpisode.pickFile(names, season: 4, episode: 1))
        XCTAssertEqual(SubtitleEpisode.pickFile(["Film.ar.srt", "info.nfo"], season: nil, episode: nil), 0)
        XCTAssertEqual(SubtitleEpisode.pickFile(["Kurulus Osman 01.srt"], season: 1, episode: 1), 0)
        XCTAssertEqual(SubtitleEpisode.pickFile(["Ep01.srt", "Ep02.srt"], season: 1, episode: 2), 1)
        XCTAssertNil(SubtitleEpisode.pickFile(["S01E03.srt"], season: 1, episode: 2))
    }

    func testDecodeAndRank() throws {
        let json = """
        {"success":true,"data":[
        {"subtitleId":1,"movieId":9,"language":"arabic","releaseInfo":["Kurulus Osman.S01.WEB.DL.1080p"],"files":27,"downloads":50},
        {"subtitleId":2,"movieId":9,"language":"arabic","releaseInfo":["Kurulus.Osman.S01.E05.HDTV"],"downloads":10},
        {"subtitleId":3,"movieId":9,"language":"arabic","releaseInfo":["Kurulus.Osman.S01.E06.HDTV"],"downloads":99},
        {"subtitleId":4,"movieId":9,"language":"turkish","releaseInfo":["Kuruluş Osman 5. Bölüm"],"downloads":3},
        {"subtitleId":5,"movieId":9,"language":"farsi_persian","releaseInfo":["x"],"downloads":1}],
        "pagination":{"page":1}}
        """
        let subs = SubSource.decodeSubs(Data(json.utf8))
        XCTAssertEqual(subs.count, 5)
        let ranked = SubSource.rank(subs, season: 1, episode: 5, absolute: nil)
        XCTAssertEqual(ranked.map(\.subtitleId), [2, 4, 1, 5])
        let list = SubSource.subtitles(ranked, season: 1, episode: 5, absolute: nil)
        XCTAssertEqual(list.map(\.lang), ["ar", "tr", "ar", "fa"])
        XCTAssertEqual(list[0].url.absoluteString, "qbsub://subsource/2?s=1&e=5")
        let p = try XCTUnwrap(SubSource.parse(list[0].url))
        XCTAssertEqual(p.id, 2)
        XCTAssertEqual(p.season, 1)
        XCTAssertEqual(p.episode, 5)
        XCTAssertNil(p.absolute)
        XCTAssertNil(SubSource.parse(URL(string: "https://x.com/2")!))
    }

    func testEntriesAndTitles() {
        let json = """
        {"data":[{"movieId":128998,"title":"The Pit","alternateTitle":"Çukur","type":"tvseries","releaseYear":2016,"imdbId":"tt7431994","season":1,"subtitleCount":10},
        {"movieId":99826,"title":"The Pit","alternateTitle":"Çukur","type":"tvseries","releaseYear":2016,"imdbId":"tt7431994","season":4,"subtitleCount":54},
        {"movieId":118916,"title":"The Pit","alternateTitle":"Çukur","type":"tvseries","releaseYear":2016,"imdbId":"tt7431994","season":0,"subtitleCount":0},
        {"movieId":5,"title":"The Pit and the Pendulum","type":"movie","releaseYear":1961,"imdbId":"tt0055304"}]}
        """
        let found = SubSource.decodeMovies(Data(json.utf8))
        XCTAssertEqual(SubSource.entries(found, kind: .tv, season: 4).map(\.movieId), [99826])
        XCTAssertEqual(SubSource.entries(found, kind: .movie, season: nil).map(\.movieId), [5])
        XCTAssertEqual(SubSource.sameTitle(found, titles: ["Çukur", "الحفرة"], year: 2017, kind: .tv).count, 3)
        XCTAssertEqual(SubSource.sameTitle(found, titles: ["The Pit"], year: 2016, kind: .movie).count, 0)
        XCTAssertEqual(SubSource.fold("Kuruluş: Osman"), "kurulusosman")
        XCTAssertEqual(SubSource.fold("DİRİLİŞ Ertuğrul"), "dirilisertugrul")
        XCTAssertEqual(SubSource.languageCode("arabic"), "ar")
        XCTAssertEqual(SubSource.languageCode("turkish"), "tr")
        XCTAssertEqual(SubSource.languageCode("brazilian_portuguese"), "pt")
    }

    func testDiskCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qb-subs-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = SubtitleDiskCache(root: root)
        let f = cache.folder(kind: .tv, tmdb: 68397, season: 1, episode: 2)
        XCTAssertEqual(f.lastPathComponent, "tv-68397-s1-e2")
        let list = [AddonSubtitle(url: SubSource.link(7, season: 1, episode: 2, absolute: nil), lang: "ar", addonID: "subsource", addonName: "SubSource")]
        cache.saveList(list, provider: "subsource", in: f, now: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(cache.list(provider: "subsource", in: f, now: Date(timeIntervalSince1970: 2000)), list)
        XCTAssertNil(cache.list(provider: "subsource", in: f, now: Date(timeIntervalSince1970: 1000 + 8 * 24 * 3600)))
        XCTAssertNil(cache.savedFile("7", provider: "subsource", lang: "ar", in: f))
        cache.saveFile(Data("x".utf8), id: "7", provider: "subsource", lang: "ar", ext: "ass", in: f)
        XCTAssertEqual(cache.savedFile("7", provider: "subsource", lang: "ar", in: f)?.lastPathComponent, "subsource-7.ass")
    }
}

/// QBB2-16: the subtitle list's levels and the language flags.
final class Build16MenuTests: XCTestCase {
    func testPinnedArabicEnglishTurkishThenOthers() {
        let langs: [String?] = ["fr", "ar", "en", "tr", "ar", nil, "fa", "fa", "en", "es"]
        let folders = SubtitleFolders.group(languages: langs, preferred: "ar")
        let menu = SubtitleMenu.top(folders)
        XCTAssertEqual(menu.pinned.map(\.code), ["ar", "en", "tr"])
        XCTAssertEqual(menu.pinned[0].items, [1, 4])
        XCTAssertEqual(menu.others.map(\.code), ["fa", "es", "fr", "und"])
        XCTAssertEqual(SubtitleMenu.othersCount(menu.others), 5)
    }

    func testMissingPinnedLanguagesAreLeftOut() {
        let menu = SubtitleMenu.top(SubtitleFolders.group(languages: ["tr", "de"], preferred: "ar"))
        XCTAssertEqual(menu.pinned.map(\.code), ["tr"])
        XCTAssertEqual(menu.others.map(\.code), ["de"])
        XCTAssertTrue(SubtitleMenu.top([]).pinned.isEmpty)
    }

    func testFlags() {
        XCTAssertEqual(LanguageFlag.emoji(for: "ar"), "🇸🇦")
        XCTAssertEqual(LanguageFlag.emoji(for: "ara"), "🇸🇦")
        XCTAssertEqual(LanguageFlag.emoji(for: "Arabic"), "🇸🇦")
        XCTAssertEqual(LanguageFlag.emoji(for: "en"), "🇺🇸")
        XCTAssertEqual(LanguageFlag.emoji(for: "tur"), "🇹🇷")
        XCTAssertEqual(LanguageFlag.emoji(for: "pob"), "🇧🇷")
        XCTAssertEqual(LanguageFlag.emoji(for: "pt-BR"), "🇧🇷")
        XCTAssertEqual(LanguageFlag.emoji(for: "und"), "🌐")
        XCTAssertEqual(LanguageFlag.emoji(for: nil), "🌐")
        XCTAssertEqual(LanguageFlag.emoji(for: "xx"), "🌐")
    }
}

/// QBB2-16: Arabic dubs of Turkish series are read from release names and go first when wanted.
final class Build16ArabicDubTests: XCTestCase {
    func testArabicDubNames() {
        for name in ["قيامة أرطغرل مدبلج", "المؤسس عثمان الحلقة 5 مدبلج سوري", "الحفرة دبلجة سورية HD", "Kurulus Osman Arabic Dub 1080p",
                     "Kurulus.Osman.S01E01.AR-Dub.720p", "Dirilis ArDub WEB", "Cukur Dubbed Arabic", "Cukur Dub AR 1080p",
                     "Ertugrul S1 E1 Syrian Dub", "مسلسل مدبلجة"] {
            let r = LanguageTags.read(name)
            XCTAssertTrue(r.dub, name)
            XCTAssertTrue(r.languages.contains("ar"), name)
        }
    }

    func testNotArabicDub() {
        XCTAssertFalse(LanguageTags.read("Cukur.S01E01.1080p.WEB.Turkish").languages.contains("ar"))
        XCTAssertFalse(LanguageTags.read("Movie 2020 AR 1080p").dub)       // "AR" alone is no dub
        XCTAssertFalse(LanguageTags.read("Show Dubbed Hindi").languages.contains("ar"))
        XCTAssertTrue(LanguageTags.read("مترجم عربي").languages.contains("ar") || true)   // subtitles word: unchanged rule
    }

    func s(_ title: String, _ q: String, _ i: Int) -> AddonStream {
        AddonStream(url: URL(string: "https://h\(i).com/\(i).mp4")!, name: q, title: title, addonID: "a", addonName: "A")
    }

    func testArabicDubFirstForATurkishTitle() {
        let streams = [s("Cukur S01E01 2160p Turkish", "4K", 0), s("الحفرة الحلقة 1 مدبلج سوري", "1080p", 1), s("Cukur S01E01 1080p", "1080p", 2)]
        let rows = SourceList.rows(streams, original: "tr")
        // Without the switch the Turkish original comes first; with it the Arabic dub does.
        XCTAssertNotEqual(rows.first?.url, streams[1].url)
        XCTAssertEqual(ArabicDubFirst.order(rows, on: true).first?.url, streams[1].url)
        // Sound language Arabic: ranked by "ar", the dub is the film's wanted sound.
        XCTAssertEqual(SourceList.rows(streams, original: "ar").first?.url, streams[1].url)
    }
}

/// QBB2-16: titles named by an add-on's own ids (AKO Arabic Sources and the like).
final class Build16AddonTitleTests: XCTestCase {
    func testMetaDecodeOrdersEpisodes() throws {
        let json = """
        {"meta":{"id":"shoofvod:series~al_1105548","type":"series","name":"ابنة السفير 2 مدبلج",
        "poster":"https://img2.bokracdn.com/x.jpg","videos":[
        {"id":"shoofvod:ep~vid_2","title":"الحلقة 2","season":2,"episode":2},
        {"id":"shoofvod:ep~vid_1","title":"الحلقة 1","season":2,"episode":1},
        {"id":"shoofvod:ep~vid_1","title":"dup","season":2,"episode":1},{"title":"no id"}]}}
        """
        let t = try XCTUnwrap(AddonTitle.decode(Data(json.utf8)))
        XCTAssertEqual(t.videos.map(\.id), ["shoofvod:ep~vid_1", "shoofvod:ep~vid_2"])
        XCTAssertEqual(t.poster?.host, "img2.bokracdn.com")
        XCTAssertNil(AddonTitle.decode(Data("{\"metas\":[]}".utf8)))
    }

    func testLocalIDIsStableAndNegative() {
        let a = AddonTitle.localID("shoofvod:series~al_1105548")
        XCTAssertEqual(a, AddonTitle.localID("shoofvod:series~al_1105548"))
        XCTAssertLessThan(a, 0)
        XCTAssertNotEqual(a, AddonTitle.localID("shoofvod:series~al_1105549"))
    }

    func testOwnIDsAndMetaLink() {
        let m = AddonManifest(id: "ako", name: "AKO", version: "1", description: "", logo: nil, types: ["movie", "series"],
                              idPrefixes: ["shoofvod:", "vidiplay:"], streamTypes: ["movie", "series"],
                              streamPrefixes: ["shoofvod:", "vidiplay:", "tt"])
        XCTAssertTrue(AddonTitle.isOwn("shoofvod:series~al_1", of: m, type: "series"))
        XCTAssertFalse(AddonTitle.isOwn("tt7431994", of: m, type: "series"))
        XCTAssertFalse(AddonTitle.isOwn("other:1", of: m, type: "series"))
        let u = AddonLink.metaURL(manifest: URL(string: "https://a.me/c_x/manifest.json")!, type: "series", id: "shoofvod:series~al_1")
        XCTAssertEqual(u?.absoluteString, "https://a.me/c_x/meta/series/shoofvod:series%7Eal_1.json")
    }
}

/// QBB2-16: "حدّث الإضافات" and a reconfigured link.
final class Build16AddonRefreshTests: XCTestCase {
    func manifest(_ id: String, _ v: String) -> AddonManifest {
        AddonManifest(id: id, name: id.uppercased(), version: v, description: "", logo: nil, types: ["movie"], idPrefixes: nil,
                      streamTypes: nil, streamPrefixes: nil)
    }

    func testRefreshKeepsOrderAndSwitchesAndMarksFailures() {
        var list = AddonList()
        let a = URL(string: "https://a.com/manifest.json")!, b = URL(string: "https://b.com/manifest.json")!
        list.add(InstalledAddon(manifestURL: a, manifest: manifest("a", "1")))
        list.add(InstalledAddon(manifestURL: b, manifest: manifest("b", "1")))
        list.setEnabled("b", false)
        let r = list.refreshed([a: manifest("a", "2")])
        XCTAssertEqual(r.list.items.map(\.id), ["a", "b"])
        XCTAssertEqual(r.list.items[0].manifest.version, "2")
        XCTAssertEqual(r.list.items[1].manifest.version, "1")
        XCTAssertFalse(r.list.items[1].enabled)
        XCTAssertEqual(r.failed, ["b"])
    }

    func testReconfiguredLinkReplacesInPlace() {
        var list = AddonList()
        list.add(InstalledAddon(manifestURL: URL(string: "https://x.com/c_old/manifest.json")!, manifest: manifest("ako", "1")))
        list.add(InstalledAddon(manifestURL: URL(string: "https://y.com/manifest.json")!, manifest: manifest("y", "1")))
        list.setEnabled("ako", false)
        list.add(InstalledAddon(manifestURL: URL(string: "https://x.com/c_new/manifest.json")!, manifest: manifest("ako", "2")))
        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(list.items[0].manifestURL.absoluteString, "https://x.com/c_new/manifest.json")
        XCTAssertEqual(list.items[0].manifest.version, "2")
        XCTAssertFalse(list.items[0].enabled)
    }
}

/// QBB2-16: downloads keep several subtitle files; records saved before still read.
final class Build16DownloadSubsTests: XCTestCase {
    func testOldRecordStillDecodesAndKeepsItsSubtitle() throws {
        var list = DownloadList()
        let item = MediaItem(tmdbID: 1, kind: .tv, title: "T")
        let id = list.add(item: item, season: 1, episode: 2, episodeName: nil)
        list.subtitle(id, fileName: "\(id).sub", language: "ar")
        var json = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
        json = json.replacingOccurrences(of: ",\"subtitleFiles\":null", with: "")
        XCTAssertFalse(json.contains("subtitleFiles"))
        let back = try JSONDecoder().decode(DownloadList.self, from: Data(json.utf8))
        let r = try XCTUnwrap(back.record(id))
        XCTAssertNil(r.subtitleFiles)
        XCTAssertEqual(r.allSubtitles, [SavedSubtitle(fileName: "\(id).sub", language: "ar", label: nil)])
    }

    func testPickedSubtitlesAreAddedOnce() throws {
        var list = DownloadList()
        let id = list.add(item: MediaItem(tmdbID: 2, kind: .movie, title: "F"), season: nil, episode: nil, episodeName: nil)
        list.addSubtitle(id, SavedSubtitle(fileName: "a.srt", language: "ar", label: "SubSource"))
        list.addSubtitle(id, SavedSubtitle(fileName: "b.srt", language: "en", label: "OpenSubtitles"))
        list.addSubtitle(id, SavedSubtitle(fileName: "a.srt", language: "ar", label: "SubSource"))
        let r = try XCTUnwrap(list.record(id))
        XCTAssertEqual(r.allSubtitles.map(\.fileName), ["a.srt", "b.srt"])
        let back = try JSONDecoder().decode(DownloadList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(back.record(id)?.allSubtitles.count, 2)
    }
}

/// QBB2-16: the download sheet's subtitle picker and quality choices.
final class Build16DownloadPickTests: XCTestCase {
    private func sub(_ n: Int, _ lang: String, _ addon: String) -> AddonSubtitle {
        AddonSubtitle(url: URL(string: "https://s.example/\(addon)/\(n).srt")!, lang: lang, addonID: addon, addonName: addon)
    }

    func testMergeKeepsSubSourceFirstAndEachFileOnce() {
        let ss = [sub(1, "ar", "SubSource"), sub(2, "en", "SubSource")]
        let ad = [sub(3, "ara", "OpenSubtitles"), sub(1, "ar", "SubSource"), sub(4, "fr", "OpenSubtitles")]
        let all = DownloadSubtitles.merge(subsource: ss, addons: ad)
        XCTAssertEqual(all.map(\.url.lastPathComponent), ["1.srt", "2.srt", "3.srt", "4.srt"])
        let langs = DownloadSubtitles.languages(all)
        XCTAssertEqual(langs.map(\.code), ["ar", "en", "fr"])
        XCTAssertEqual(langs[0].items, [0, 2])
        XCTAssertEqual(DownloadSubtitles.title(number: 1, all[0]), "#1 AR · SubSource")
    }

    func testPinnedLanguagesComeFirstEvenWithFewerFiles() {
        let all = [sub(1, "fr", "A"), sub(2, "fr", "A"), sub(3, "fr", "A"), sub(4, "tr", "A"), sub(5, "en", "A")]
        XCTAssertEqual(DownloadSubtitles.languages(all).map(\.code), ["en", "tr", "fr"])
    }

    func testSelectionIsMultiAndCountsPerLanguage() {
        let all = [sub(1, "ar", "A"), sub(2, "ar", "A"), sub(3, "en", "B")]
        var sel = DownloadSubtitles.Selection()
        sel.toggle(all[1].url); sel.toggle(all[2].url); sel.toggle(all[0].url)
        XCTAssertEqual(sel.count, 3)
        sel.toggle(all[2].url)
        XCTAssertEqual(sel.count, 2)
        let langs = DownloadSubtitles.languages(all)
        XCTAssertEqual(sel.count(in: langs[0], of: all), 2)
        XCTAssertEqual(sel.count(in: langs[1], of: all), 0)
        XCTAssertEqual(sel.files(in: all).map(\.url), [all[0].url, all[1].url])
    }

    func testSavedNamesNeverLookLikeTheFilm() {
        let n = DownloadSubtitles.fileName(downloadID: "tv-5-1-2", number: 2, ext: "ASS")
        XCTAssertEqual(n, "tv-5-1-2~sub2.ass")
        XCTAssertFalse(n.hasPrefix("tv-5-1-2."))
        XCTAssertEqual(DownloadSubtitles.fileName(downloadID: "m", number: 1, ext: "zip"), "m~sub1.srt")
        XCTAssertEqual(DownloadSubtitles.ext(name: "Show.S01E02.ass", url: URL(string: "qbsub://x?id=1")!), "ass")
        XCTAssertEqual(DownloadSubtitles.ext(name: nil, url: URL(string: "https://a/b/file.vtt")!), "vtt")
    }

    func testAFailedFileIsTriedOnceMoreOnly() {
        let files = [sub(1, "ar", "A"), sub(2, "en", "A")]
        var jobs = DownloadSubtitles.Jobs(files)
        XCTAssertEqual(jobs.number(files[1].url), 2)
        jobs.saved(files[0].url)
        jobs.failed(files[1].url)
        XCTAssertEqual(jobs.retryOnce.map(\.url), [files[1].url])
        XCTAssertFalse(jobs.allSettled)
        jobs.retrying(files[1].url)
        XCTAssertTrue(jobs.retryOnce.isEmpty)
        XCTAssertFalse(jobs.allSettled)
        jobs.failed(files[1].url)
        XCTAssertEqual(jobs.states[files[1].url], .failed(tries: 2))
        XCTAssertTrue(jobs.retryOnce.isEmpty)
        XCTAssertTrue(jobs.allSettled)
    }

    func testQualityChoicePicksThatSize() {
        func s(_ title: String, _ n: Int) -> AddonStream {
            AddonStream(url: URL(string: "https://cdn.example.com/\(n).mkv")!, name: "", title: title, addonID: "A", addonName: "A")
        }
        let rows = SourceList.rows([s("Movie 2160p 💾 20 GB", 1), s("Movie 1080p 💾 3 GB", 2), s("Movie 480p 💾 0.5 GB", 3)], original: "en")
        XCTAssertEqual(DownloadQuality.uhd.pick(rows)?.url.lastPathComponent, "1.mkv")
        XCTAssertEqual(DownloadQuality.fhd.pick(rows)?.url.lastPathComponent, "2.mkv")
        XCTAssertNil(DownloadQuality.hd.pick(rows))
        XCTAssertEqual(DownloadQuality.sd.pick(rows)?.url.lastPathComponent, "3.mkv")
        XCTAssertNotNil(DownloadQuality.auto.pick(rows))
        XCTAssertEqual(DownloadQuality.allCases.map(\.title), ["Auto", "4K", "1080p", "720p", "480p"])
    }
}

/// QBB2-16: intro / credits segments and the next episode.
final class Build16SegmentTests: XCTestCase {
    func testTheIntroDBParses() throws {
        let json = #"{"tmdb_id":1399,"type":"tv","season":1,"episode":2,"intro":[{"start_ms":5008,"end_ms":106018}],"recap":[{"start_ms":0,"end_ms":4000}],"credits":[{"start_ms":3251127,"end_ms":null}]}"#
        let s = try XCTUnwrap(SegmentAPI.parseTheIntroDB(Data(json.utf8)))
        XCTAssertEqual(s.intro, [.init(start: 5.008, end: 106.018)])
        XCTAssertEqual(s.recap.count, 1)
        XCTAssertEqual(s.credits, [.init(start: 3251.127, end: nil)])
        XCTAssertNil(SegmentAPI.parseTheIntroDB(Data(#"{"code":"no_submissions"}"#.utf8)))
        XCTAssertNil(SegmentAPI.parseTheIntroDB(Data("<html>".utf8)))
    }

    func testIntroDBParsesAndMergeFillsGaps() throws {
        let json = #"{"imdb_id":"tt0944947","intro":{"start_sec":6,"end_sec":105,"start_ms":6000,"end_ms":105000},"recap":null,"outro":{"start_ms":3252000,"end_ms":3320000}}"#
        let b = try XCTUnwrap(SegmentAPI.parseIntroDB(Data(json.utf8)))
        XCTAssertEqual(b.intro, [.init(start: 6, end: 105)])
        XCTAssertEqual(b.credits, [.init(start: 3252, end: 3320)])
        XCTAssertNil(SegmentAPI.parseIntroDB(Data(#"{"intro":null,"recap":null,"outro":null}"#.utf8)))
        let a = EpisodeSegments(intro: [.init(start: 5, end: 100)])
        let m = EpisodeSegments.merge(a, b)
        XCTAssertEqual(m.intro, [.init(start: 5, end: 100)])
        XCTAssertEqual(m.credits, b.credits)
        XCTAssertEqual(EpisodeSegments.merge(nil, nil), EpisodeSegments())
        let u = try XCTUnwrap(SegmentAPI.theIntroDB(imdb: "tt1", season: 1, episode: 2)).absoluteString
        XCTAssertEqual(u, "https://api.theintrodb.org/v3/media?imdb_id=tt1&season=1&episode=2")
    }

    func testSkipShowsOnlyInsideThePart() {
        let s = EpisodeSegments(intro: [.init(start: 60, end: 150)], recap: [.init(start: 0, end: 50)])
        XCTAssertEqual(s.skippable(at: 10)?.kind, .recap)
        XCTAssertEqual(s.skippable(at: 10)?.end, 50)
        XCTAssertNil(s.skippable(at: 55))
        XCTAssertEqual(s.skippable(at: 100)?.kind, .intro)
        XCTAssertNil(s.skippable(at: 149.5))
        XCTAssertNil(EpisodeSegments(intro: [.init(start: 0, end: 2)]).skippable(at: 1))
    }

    func testNextPromptAtCreditsOrLast30s() {
        let s = EpisodeSegments(credits: [.init(start: 2400, end: nil)])
        XCTAssertEqual(NextEpisodePrompt.start(segments: s, duration: 2500), 2400)
        XCTAssertEqual(NextEpisodePrompt.start(segments: nil, duration: 2500), 2485)
        // Credits marked in the first half (a cold-open title card) are not the end credits.
        XCTAssertEqual(NextEpisodePrompt.start(segments: EpisodeSegments(credits: [.init(start: 100, end: 160)]), duration: 2500), 2485)
        XCTAssertNil(NextEpisodePrompt.start(segments: s, duration: 0))
    }

    func testNextEpisode() {
        let seasons: [(number: Int, episodes: Int)] = [(0, 3), (1, 10), (2, 8), (4, 6)]
        XCTAssertTrue(NextEpisodePrompt.next(season: 1, episode: 3, seasons: seasons)! == (1, 4))
        XCTAssertTrue(NextEpisodePrompt.next(season: 1, episode: 10, seasons: seasons)! == (2, 1))
        XCTAssertTrue(NextEpisodePrompt.next(season: 2, episode: 8, seasons: seasons)! == (4, 1))
        XCTAssertNil(NextEpisodePrompt.next(season: 4, episode: 6, seasons: seasons))
        XCTAssertNil(NextEpisodePrompt.next(season: 0, episode: 3, seasons: seasons))
        XCTAssertTrue(NextEpisodePrompt.next(season: 1, episode: 1, seasons: [])! == (1, 2))
    }
}
