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
        XCTAssertEqual(SubtitleParser.parse(srt).count, 100)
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
        XCTAssertEqual(SubtitleParser.parse(SubtitleText.decode(try ZipReader.read(entries[0], in: data))).count, 100)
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
