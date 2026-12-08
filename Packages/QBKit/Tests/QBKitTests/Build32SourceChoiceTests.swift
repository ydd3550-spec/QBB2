import XCTest
@testable import QBKit

/// QBB2-32: «اختيار المصدر» (automatic / manual / his word) and the next episode on the same source.
final class Build32SourceChoiceTests: XCTestCase {
    private func s(_ url: String, name: String = "", title: String = "", addon: String = "A", addonName: String = "A",
                   file: String? = nil, binge: String? = nil, desc: String? = nil) -> AddonStream {
        AddonStream(url: URL(string: url)!, name: name, title: title, addonID: addon, addonName: addonName,
                    fileName: file, bingeGroup: binge, addonDescription: desc)
    }

    // MARK: mode

    func testModeDefaultsToAutomatic() {
        XCTAssertEqual(SourceChoiceMode.standard, .automatic)
        XCTAssertEqual(SourceChoiceMode.saved(nil), .automatic)
        XCTAssertEqual(SourceChoiceMode.saved("nonsense"), .automatic)
        XCTAssertEqual(SourceChoiceMode.saved("manual"), .manual)
        XCTAssertEqual(SourceChoiceMode.saved("keyword"), .keyword)
    }

    // MARK: word rule

    func testRuleParsesIncludeAndExclude() {
        let r = SourceWordRule("4K -CAM بدون HDTS")
        XCTAssertEqual(r.include, ["4K"])
        XCTAssertEqual(r.exclude, ["CAM", "HDTS"])
        XCTAssertTrue(SourceWordRule("   ").isEmpty)
        XCTAssertEqual(SourceWordRule("-").include, [])
    }

    func testRuleMatchesCaseInsensitiveWholeWords() {
        let r = SourceWordRule("4k")
        XCTAssertTrue(r.matches(text: "Movie 4K HDR"))
        XCTAssertFalse(r.matches(text: "Movie 14K"))
        XCTAssertTrue(SourceWordRule("torrentio").matches(s("https://h/a.mkv", addonName: "Torrentio")))
        XCTAssertTrue(SourceWordRule("WEB-DL").matches(text: "x.2160p.WEB-DL.mkv"))
    }

    func testRuleExcludeWins() {
        let r = SourceWordRule("1080p -CAM")
        XCTAssertTrue(r.matches(text: "Film 1080p WEB"))
        XCTAssertFalse(r.matches(text: "Film 1080p CAM"))
        XCTAssertTrue(SourceWordRule("-CAM").matches(text: "Film 1080p"))
        XCTAssertFalse(SourceWordRule("بدون cam").matches(text: "film.CAM.mkv"))
    }

    func testRuleEscapesHisText() {
        // Characters that mean something in a pattern are read as plain text.
        XCTAssertTrue(SourceWordRule("(HDR)").matches(text: "Film (HDR) 4K"))
        XCTAssertFalse(SourceWordRule("H.R").matches(text: "HDR"))
        XCTAssertTrue(SourceWordRule("[x]").matches(text: "a [x] b"))
        XCTAssertFalse(SourceWordRule(".*").matches(text: "anything"))
    }

    func testRuleReadsDescriptionAndFileName() {
        XCTAssertTrue(SourceWordRule("REMUX").matches(s("https://h/1", file: "Film.2160p.REMUX.mkv")))
        XCTAssertTrue(SourceWordRule("Atmos").matches(s("https://h/1", title: "Film", desc: "TrueHD Atmos")))
    }

    func testKeywordPicksFirstEligibleMatchInTryOrder() {
        let list = [s("https://h/1", title: "1080p"), s("https://h/2", title: "4K CAM"), s("https://h/3", title: "4K WEB"),
                    s("https://h/4", title: "4K WEB")]
        let rule = SourceWordRule("4K -CAM")
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true, true, true, true], rule: rule, allAnswered: false, waited: 0), .pick(2))
        // The first match was tried already: the next match.
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true, true, false, true], rule: rule, allAnswered: true, waited: 0), .pick(3))
    }

    func testKeywordWaitsThenFallsBackToAutomatic() {
        let list = [s("https://h/1", title: "1080p")]
        let rule = SourceWordRule("4K")
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true], rule: rule, allAnswered: false, waited: 1), .wait)
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true], rule: rule, allAnswered: false, waited: SourceChoice.preferenceWait), .automatic)
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true], rule: rule, allAnswered: true, waited: 0), .automatic)
        XCTAssertEqual(SourceChoice.keyword(list, eligible: [true], rule: SourceWordRule(""), allAnswered: false, waited: 0), .automatic)
    }

    func testKeywordUsesGivenCheck() {
        let list = [s("https://h/1", title: "a"), s("https://h/2", title: "b")]
        var asked = 0
        let d = SourceChoice.keyword(list, eligible: [true, true], rule: SourceWordRule("x"), allAnswered: true, waited: 0,
                                     matches: { c in asked += 1; return c.url.lastPathComponent == "2" })
        XCTAssertEqual(d, .pick(1))
        XCTAssertEqual(asked, 2)
    }

    // MARK: file name advance

    func testAdvanceSxxEyyKeepsPadding() {
        XCTAssertEqual(EpisodeFilename.advance("Show.S01E02.1080p.WEB.mkv", from: (1, 2), to: (1, 3)), "Show.S01E03.1080p.WEB.mkv")
        XCTAssertEqual(EpisodeFilename.advance("show s1e9 720p.mp4", from: (1, 9), to: (1, 10)), "show s1e10 720p.mp4")
        XCTAssertEqual(EpisodeFilename.advance("Show.S01E010.mkv", from: (1, 10), to: (1, 11)), "Show.S01E011.mkv")
        XCTAssertEqual(EpisodeFilename.advance("Show.S01E10.mkv", from: (1, 10), to: (2, 1)), "Show.S02E01.mkv")
        XCTAssertEqual(EpisodeFilename.advance("Show S01 E05.mkv", from: (1, 5), to: (1, 6)), "Show S01 E06.mkv")
    }

    func testAdvanceNxNNGuardsResolution() {
        XCTAssertEqual(EpisodeFilename.advance("Show 1x02 HDTV.avi", from: (1, 2), to: (1, 3)), "Show 1x03 HDTV.avi")
        // 1920x1080 is a picture size, never an episode.
        XCTAssertNil(EpisodeFilename.advance("Show 1920x1080.mkv", from: (1, 2), to: (1, 3)))
        XCTAssertEqual(EpisodeFilename.advance("Show 1920x1080 2x05.mkv", from: (2, 5), to: (2, 6)), "Show 1920x1080 2x06.mkv")
    }

    func testAdvanceEpisodeOnlySameSeason() {
        XCTAssertEqual(EpisodeFilename.advance("Anime - E07 [1080p].mkv", from: (1, 7), to: (1, 8)), "Anime - E08 [1080p].mkv")
        XCTAssertEqual(EpisodeFilename.advance("Anime EP007.mkv", from: (1, 7), to: (1, 8)), "Anime EP008.mkv")
        XCTAssertNil(EpisodeFilename.advance("Anime - E07.mkv", from: (1, 7), to: (2, 1)))
        // Numbers that are not this episode are left alone.
        XCTAssertNil(EpisodeFilename.advance("Show.S01E04.mkv", from: (1, 2), to: (1, 3)))
        XCTAssertNil(EpisodeFilename.advance("Film.2024.mkv", from: (1, 2), to: (1, 3)))
    }

    func testReleaseNameFallsBackToLink() {
        XCTAssertEqual(s("https://h/a/Show.S01E02.mkv").releaseName, "Show.S01E02.mkv")
        XCTAssertEqual(s("https://h/play", file: "X.S01E02.mkv").releaseName, "X.S01E02.mkv")
        XCTAssertNil(s("https://h/play/123").releaseName)
    }

    // MARK: binge pick order

    private let last = LastSource(addonID: "T", fileName: "Show.S01E02.1080p.mkv", bingeGroup: "T|1080p|web", season: 1, episode: 2)

    func testBingePrefersSameAddonFileNameThenGroup() {
        let list = [s("https://h/0", addon: "X", file: "Show.S01E03.1080p.mkv"),           // other add-on, same name
                    s("https://h/1", addon: "T", file: "Show.S01E03.2160p.mkv", binge: "T|1080p|web"), // group only
                    s("https://h/2", addon: "T", file: "Show.S01E03.1080p.mkv")]           // name match
        let all = [true, true, true]
        XCTAssertEqual(SourceChoice.bingeIndex(list, eligible: all, last: last, season: 1, episode: 3), 2)
        XCTAssertEqual(SourceChoice.bingeIndex(list, eligible: [true, true, false], last: last, season: 1, episode: 3), 1)
        XCTAssertNil(SourceChoice.bingeIndex(list, eligible: [true, false, false], last: last, season: 1, episode: 3))
    }

    func testBingeWithoutGroupOrNameGivesNothing() {
        let plain = LastSource(addonID: "T", fileName: nil, bingeGroup: nil, season: 1, episode: 2)
        let list = [s("https://h/1", addon: "T", binge: "g")]
        XCTAssertNil(SourceChoice.bingeIndex(list, eligible: [true], last: plain, season: 1, episode: 3))
    }

    func testBingeDecisionWaitsForItsAddonThenAutomatic() {
        let list = [s("https://h/1", addon: "X")]
        XCTAssertEqual(SourceChoice.binge(list, eligible: [true], last: last, season: 1, episode: 3,
                                          addonAnswered: false, allAnswered: false, waited: 0.5), .wait)
        XCTAssertEqual(SourceChoice.binge(list, eligible: [true], last: last, season: 1, episode: 3,
                                          addonAnswered: true, allAnswered: false, waited: 0.5), .automatic)
        XCTAssertEqual(SourceChoice.binge(list, eligible: [true], last: last, season: 1, episode: 3,
                                          addonAnswered: false, allAnswered: false, waited: 9), .automatic)
    }

    func testLastSourceFollowedBy() {
        XCTAssertTrue(last.isFollowed(by: 1, 3))
        XCTAssertTrue(last.isFollowed(by: 2, 1))
        XCTAssertFalse(last.isFollowed(by: 1, 2))
        XCTAssertFalse(last.isFollowed(by: 1, 5))
    }

    // MARK: parsing

    func testStreamParseReadsBingeGroupAndDescription() async throws {
        let json = #"{"streams":[{"url":"https://h/a.mkv","name":"T","description":"Show S01E02 4K","behaviorHints":{"bingeGroup":"T|4k","filename":"Show.S01E02.mkv","videoSize":"oops"}}]}"#
        let client = AddonClient(fetch: { _ in (Data(json.utf8), 200) })
        let manifest = try AddonManifest.parse(Data(#"{"id":"t","name":"T","version":"1","resources":["stream"],"types":["series"]}"#.utf8))
        let addon = InstalledAddon(manifestURL: URL(string: "https://h/manifest.json")!, manifest: manifest)
        let got = try await client.streams(addon, type: "series", id: "tt1:1:2")
        XCTAssertEqual(got.first?.bingeGroup, "T|4k")
        XCTAssertEqual(got.first?.addonDescription, "Show S01E02 4K")
        XCTAssertEqual(got.first?.fileName, "Show.S01E02.mkv")
    }
}
