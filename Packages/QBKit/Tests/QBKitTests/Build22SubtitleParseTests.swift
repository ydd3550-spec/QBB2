import XCTest
@testable import QBKit

/// QBB2-22: broken subtitle files - every good cue is kept, the rest is mended or skipped and written down with its
/// line number and reason. Expected values are worked out by hand.
final class Build22SubtitleParseTests: XCTestCase {
    private func reasons(_ r: SubtitleReport) -> [String] { r.issues.map { "\($0.line):\($0.reason.rawValue):\($0.outcome.rawValue)" } }

    func testCleanSRTHasNoIssues() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:02,000\nHi\n\n2\n00:00:03,000 --> 00:00:04,000\nBye\n")
        XCTAssertEqual(r.cues.map(\.text), ["Hi", "Bye"])
        XCTAssertTrue(r.issues.isEmpty)
        XCTAssertEqual(r.damagedLines, 0)
    }

    func testBadTimestampSkippedOthersKept() {
        let srt = """
        1
        00:00:01,000 --> 00:00:02,000
        one

        2
        00:0x:03,000 --> 00:00:04,000
        two

        3
        00:00:05,000 --> 00:00:06,000
        three
        """
        let r = SubtitleParser.parseReport(srt)
        XCTAssertEqual(r.cues.map(\.text), ["one", "three"])
        XCTAssertEqual(reasons(r), ["6:badTimestamp:skipped"])
        XCTAssertEqual(r.damagedLines, 1)
    }

    func testMissingAndBackwardsEndsAreRepaired() {
        let srt = """
        1
        00:00:10,000 -->
        no end

        2
        00:00:12,000 --> 00:00:11,000
        backwards

        3
        00:00:30,000 --> 00:00:31,000
        fine
        """
        let r = SubtitleParser.parseReport(srt)
        XCTAssertEqual(r.cues.map(\.text), ["no end", "backwards", "fine"])
        // "no end": 1 + 0.06 * 6 = 1.36 → at least 1.5 s, and before the next line (12 s).
        XCTAssertEqual(r.cues[0].end, 11.5, accuracy: 0.001)
        // "backwards" (9 characters): 1.54 s.
        XCTAssertEqual(r.cues[1].end, 13.54, accuracy: 0.001)
        XCTAssertEqual(reasons(r), ["2:missingEnd:repaired", "6:endBeforeStart:repaired"])
        XCTAssertEqual(r.damagedLines, 0)
        XCTAssertEqual(r.repaired, 2)
    }

    func testMissingEndNeverRunsIntoTheNextLine() {
        let r = SubtitleParser.parseReport("00:00:10,000 -->\na long line of words here that would last a while\n\n00:00:11,000 --> 00:00:12,000\nnext\n")
        XCTAssertEqual(r.cues[0].end, 11, accuracy: 0.001)
    }

    func testOverlapsAreKeptAndNoted() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:05,000\nA\n\n2\n00:00:03,000 --> 00:00:04,000\nB\n")
        XCTAssertEqual(r.cues.count, 2)
        XCTAssertEqual(reasons(r), ["6:overlapping:kept"])
        XCTAssertEqual(r.damagedLines, 0)
        XCTAssertEqual(SubtitleTimeline(r.cues).text(at: 3.5), "A\nB")
    }

    func testExactDuplicateIsLeftOutAndNoted() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:02,000\nA\n\n2\n00:00:01,000 --> 00:00:02,000\nA\n")
        XCTAssertEqual(r.cues.map(\.text), ["A"])
        XCTAssertEqual(reasons(r), ["6:duplicate:skipped"])
    }

    func testMissingBlankLineBetweenCues() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:02,000\nfirst\n2\n00:00:03,000 --> 00:00:04,000\nsecond\n")
        XCTAssertEqual(r.cues.map(\.text), ["first", "second"], "the next cue's number is not shown as text")
        XCTAssertTrue(r.issues.isEmpty)
    }

    func testTextAfterAStrayBlankLineJoinsItsCue() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:03,000\nHello\n\nthere\n\n2\n00:00:05,000 --> 00:00:06,000\nB\n")
        XCTAssertEqual(r.cues.map(\.text), ["Hello\nthere", "B"])
        XCTAssertEqual(reasons(r), ["5:orphanText:repaired"])
    }

    func testNumberWithNoTimingIsSkippedWithItsLine() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:02,000\nA\n\n2\nlost words\n\n3\n00:00:05,000 --> 00:00:06,000\nC\n")
        XCTAssertEqual(r.cues.map(\.text), ["A", "C"])
        XCTAssertEqual(reasons(r), ["5:missingTiming:skipped"])
        XCTAssertEqual(r.issues.first?.detail, "lost words")
    }

    func testEmptyCueIsNoted() {
        let r = SubtitleParser.parseReport("1\n00:00:01,000 --> 00:00:02,000\n\n2\n00:00:03,000 --> 00:00:04,000\nB\n")
        XCTAssertEqual(r.cues.map(\.text), ["B"])
        XCTAssertEqual(reasons(r), ["2:emptyText:skipped"])
    }

    func testColonBeforeMillisecondsAndShortVTT() {
        let r = SubtitleParser.parseReport("1\n00:00:01:500 --> 00:00:02:250\nA\n")
        XCTAssertEqual(r.cues.first?.start ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(r.cues.first?.end ?? 0, 2.25, accuracy: 0.001)
        let v = SubtitleParser.parseReport("WEBVTT\nKind: captions\n\nSTYLE\n::cue { color: red }\n\n00:01.000 --> 00:02.000 line:0\n<v Bob>Hi\n")
        XCTAssertEqual(v.cues.map(\.text), ["Hi"])
        XCTAssertTrue(v.issues.isEmpty, "header and STYLE are not text")
    }

    func testASSBrokenLines() {
        let ass = """
        [Script Info]
        Title: x

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,أول, سطر
        Dialogue: 0,0:0x:03.00,0:00:04.00,Default,,0,0,0,,bad start
        Dialogue: 0,0:00:05.00,0:00:04.00,Default,,0,0,0,,backwards
        Dialogue: 0,0:00:06.00
        Comment: 0,0:00:07.00,0:00:08.00,Default,,0,0,0,,a note
        Dialogue: 0,0:00:09.00,0:00:10.00,Default,,0,0,0,,{\\p1}m 0 0 l 10 10{\\p0}
        Dialogue: 0,0:00:11.00,0:00:12.00,Default,,0,0,0,,{\\an8}آخر\\Nسطر
        """
        let r = SubtitleParser.parseReport(ass)
        XCTAssertEqual(r.cues.map(\.text), ["أول, سطر", "backwards", "آخر\nسطر"])
        XCTAssertEqual(reasons(r), ["7:badTimestamp:skipped", "8:endBeforeStart:repaired", "9:badFormat:skipped"])
        XCTAssertEqual(r.damagedLines, 2)
    }

    // MARK: encodings

    func testWindows1256AndUTF16WithoutBOM() {
        let srt1256: [UInt8] = Array("1\n00:00:01,000 --> 00:00:02,000\n".utf8) + [227, 209, 205, 200, 199] + [0x0A]
        let r = SubtitleParser.read(Data(srt1256))
        XCTAssertEqual(r.encoding, .windows1256)
        XCTAssertEqual(r.cues.first?.text, "مرحبا")

        var le = Data()
        for u in "1\n00:00:01,000 --> 00:00:02,000\nHi\n".utf16 { le.append(UInt8(u & 0xFF)); le.append(UInt8(u >> 8)) }
        let r16 = SubtitleParser.read(le)
        XCTAssertEqual(r16.encoding, .utf16LE)
        XCTAssertEqual(r16.cues.first?.text, "Hi")
    }

    func testMostlyUTF8WithOneWindows1256LineIsReadLineByLine() {
        var bytes: [UInt8] = Array("1\n00:00:01,000 --> 00:00:02,000\nأهلًا وسهلًا\n\n2\n00:00:03,000 --> 00:00:04,000\nمرحبا بك\n\n3\n00:00:05,000 --> 00:00:06,000\n".utf8)
        bytes += [227, 209, 205, 200, 199, 0x0A]
        let r = SubtitleParser.read(Data(bytes))
        XCTAssertEqual(r.encoding, .mixed)
        XCTAssertEqual(r.cues.map(\.text), ["أهلًا وسهلًا", "مرحبا بك", "مرحبا"])
        XCTAssertEqual(reasons(r), ["11:badEncoding:repaired"])
    }

    func testBadUTF16BytesAreKeptAndNoted() {
        // UTF-16 LE BOM, then "A\n" and a lone high surrogate on line 2.
        let d = Data([0xFF, 0xFE, 0x41, 0x00, 0x0A, 0x00, 0x00, 0xD8, 0x42, 0x00])
        let dec = SubtitleText.decodeReport(d)
        XCTAssertEqual(dec.encoding, .utf16LE)
        XCTAssertEqual(dec.issues.map(\.line), [2])
        XCTAssertEqual(dec.issues.first?.reason, .badEncoding)
    }

    func testIssueListIsCappedButCountsAreNot() {
        var srt = ""
        for i in 0..<400 { srt += "\(i + 1)\nxx:00:01,000 --> 00:00:02,000\nbad\n\n" }
        srt += "401\n00:00:05,000 --> 00:00:06,000\ngood\n"
        let r = SubtitleParser.read(Data(srt.utf8))
        XCTAssertEqual(r.cues.map(\.text), ["good"])
        XCTAssertEqual(r.issues.count, SubtitleReport.issueLimit)
        XCTAssertEqual(r.damagedLines, 400)
    }
}
