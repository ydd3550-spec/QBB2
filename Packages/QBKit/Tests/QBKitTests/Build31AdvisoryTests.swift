import XCTest
@testable import QBKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// QBB2-31: the content-advisory card at the start of a film (IMDb Parents Guide + the age rating).
final class Build31AdvisoryTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    // MARK: parsing

    func testGraphQLFixtureParsesAllFive() throws {
        let rows = try XCTUnwrap(ParentsGuideParse.graphQL(try fixture("parentsguide_graphql", "json")))
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows.contains(AdvisoryRow(.nudity, .mild)))
        XCTAssertTrue(rows.contains(AdvisoryRow(.frightening, .moderate)))
        XCTAssertTrue(rows.contains(AdvisoryRow(.alcohol, .mild)))
    }

    func testGraphQLFixtureOrdersLikeTheReferenceCard() throws {
        let rows = try XCTUnwrap(ParentsGuideParse.graphQL(try fixture("parentsguide_graphql", "json")))
        let card = ContentAdvisory(rating: "15", rows: rows)
        XCTAssertEqual(card.rows.map(\.category), [.violence, .profanity, .frightening, .nudity, .alcohol])
        XCTAssertEqual(card.rows.map(\.severity), [.moderate, .moderate, .moderate, .mild, .mild])
        XCTAssertEqual(card.rating, "+15")
    }

    func testGraphQLErrorsAndOddShapes() {
        XCTAssertNil(ParentsGuideParse.graphQL(Data("{\"errors\":[{\"message\":\"Forbidden\"}]}".utf8)))
        XCTAssertNil(ParentsGuideParse.graphQL(Data("<html>403</html>".utf8)))
        XCTAssertNil(ParentsGuideParse.graphQL(Data("{\"data\":{\"title\":null}}".utf8)))
        XCTAssertEqual(ParentsGuideParse.graphQL(Data("{\"data\":{\"title\":{\"parentsGuide\":null}}}".utf8)), [])
        XCTAssertEqual(ParentsGuideParse.graphQL(Data("{\"data\":{\"title\":{\"parentsGuide\":{\"categories\":[]}}}}".utf8)), [])
        // A category with no vote yet (severity null) is skipped, not guessed.
        let noVote = "{\"data\":{\"title\":{\"parentsGuide\":{\"categories\":[{\"category\":{\"id\":\"VIOLENCE\",\"text\":\"Violence & Gore\"},\"severity\":null}]}}}}"
        XCTAssertEqual(ParentsGuideParse.graphQL(Data(noVote.utf8)), [])
    }

    func testHTMLNextDataFallback() throws {
        let page = String(decoding: try fixture("parentsguide_page", "html"), as: UTF8.self)
        let rows = try XCTUnwrap(ParentsGuideParse.html(page))
        let card = ContentAdvisory(rating: nil, rows: rows)
        // None (frightening) is hidden; severe profanity first.
        XCTAssertEqual(card.rows, [AdvisoryRow(.profanity, .severe), AdvisoryRow(.violence, .moderate),
                                   AdvisoryRow(.nudity, .mild), AdvisoryRow(.alcohol, .mild)])
        XCTAssertNil(card.rating)
    }

    func testHTMLSectionsFallbackWithoutNextData() throws {
        let page = String(decoding: try fixture("parentsguide_sections", "html"), as: UTF8.self)
        let rows = try XCTUnwrap(ParentsGuideParse.html(page))
        XCTAssertEqual(ContentAdvisory(rating: "R", rows: rows).rows,
                       [AdvisoryRow(.violence, .severe), AdvisoryRow(.profanity, .moderate), AdvisoryRow(.nudity, .mild)])
        XCTAssertNil(ParentsGuideParse.html("<html><body>Access denied</body></html>"))
    }

    // MARK: mapping

    func testCategoryMapping() {
        XCTAssertEqual(AdvisoryCategory.from(id: "NUDITY", text: nil), .nudity)
        XCTAssertEqual(AdvisoryCategory.from(id: "SEXUAL_CONTENT", text: nil), .nudity)
        XCTAssertEqual(AdvisoryCategory.from(id: "VIOLENCE", text: nil), .violence)
        XCTAssertEqual(AdvisoryCategory.from(id: "PROFANITY", text: nil), .profanity)
        XCTAssertEqual(AdvisoryCategory.from(id: "ALCOHOL", text: nil), .alcohol)
        XCTAssertEqual(AdvisoryCategory.from(id: "ALCOHOL_DRUGS", text: nil), .alcohol)
        XCTAssertEqual(AdvisoryCategory.from(id: "FRIGHTENING", text: nil), .frightening)
        XCTAssertEqual(AdvisoryCategory.from(id: "FRIGHTENING_INTENSE_SCENES", text: nil), .frightening)
        XCTAssertEqual(AdvisoryCategory.from(id: "x1", text: "Frightening & Intense Scenes"), .frightening)
        XCTAssertEqual(AdvisoryCategory.from(id: nil, text: "Alcohol, Drugs & Smoking"), .alcohol)
        XCTAssertNil(AdvisoryCategory.from(id: "SPOILERS", text: "Spoilers"))
    }

    func testSeverityMapping() {
        XCTAssertEqual(AdvisorySeverity.from("None"), AdvisorySeverity.none)
        XCTAssertEqual(AdvisorySeverity.from("noneSeverity"), AdvisorySeverity.none)
        XCTAssertEqual(AdvisorySeverity.from("Mild"), .mild)
        XCTAssertEqual(AdvisorySeverity.from("MODERATE"), .moderate)
        XCTAssertEqual(AdvisorySeverity.from("severeSeverity"), .severe)
        XCTAssertNil(AdvisorySeverity.from(""))
        XCTAssertNil(AdvisorySeverity.from(nil))
        XCTAssertNil(AdvisorySeverity.from("unknown"))
    }

    func testOrderingHidesNoneKeepsStrongestAndCapsAtFive() {
        let rows = [AdvisoryRow(.alcohol, .severe), AdvisoryRow(.nudity, AdvisorySeverity.none),
                    AdvisoryRow(.violence, .mild), AdvisoryRow(.violence, .moderate), AdvisoryRow(.profanity, .moderate)]
        XCTAssertEqual(AdvisoryOrder.ordered(rows),
                       [AdvisoryRow(.alcohol, .severe), AdvisoryRow(.violence, .moderate), AdvisoryRow(.profanity, .moderate)])
        let all = AdvisoryCategory.allCases.map { AdvisoryRow($0, .mild) }
        XCTAssertEqual(AdvisoryOrder.ordered(all + all).count, 5)
        XCTAssertEqual(AdvisoryOrder.ordered([AdvisoryRow(.nudity, AdvisorySeverity.none)]), [])
    }

    func testRatingPill() {
        XCTAssertEqual(AdvisoryRating.pill("15"), "+15")
        XCTAssertEqual(AdvisoryRating.pill("18+"), "+18")
        XCTAssertEqual(AdvisoryRating.pill(" PG-13 "), "PG-13")
        XCTAssertEqual(AdvisoryRating.pill("R15"), "R15")
        XCTAssertEqual(AdvisoryRating.pill("TV-MA"), "TV-MA")
        XCTAssertNil(AdvisoryRating.pill("NR"))
        XCTAssertNil(AdvisoryRating.pill("Not Rated"))
        XCTAssertNil(AdvisoryRating.pill(""))
        XCTAssertNil(AdvisoryRating.pill(nil))
    }

    func testEmptyCard() {
        XCTAssertTrue(ContentAdvisory(rating: nil, rows: []).isEmpty)
        XCTAssertTrue(ContentAdvisory(rating: "NR", rows: [AdvisoryRow(.nudity, AdvisorySeverity.none)]).isEmpty)
        XCTAssertFalse(ContentAdvisory(rating: "PG", rows: []).isEmpty)
        XCTAssertFalse(ContentAdvisory(rating: nil, rows: [AdvisoryRow(.violence, .mild)]).isEmpty)
    }

    // MARK: requests

    func testRequests() throws {
        XCTAssertNil(ParentsGuideRequest.graphQL(imdb: "tmdb:123", timeout: 3))
        XCTAssertNil(ParentsGuideRequest.graphQL(imdb: "tt", timeout: 3))
        XCTAssertNil(ParentsGuideRequest.page(imdb: "tt12a", timeout: 3))
        let r = try XCTUnwrap(ParentsGuideRequest.graphQL(imdb: "tt0111161", timeout: 3))
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.url?.host, "caching.graphql.imdb.com")
        XCTAssertEqual(r.timeoutInterval, 3)
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-imdb-client-name"), "imdb-web-next")
        let body = try XCTUnwrap(r.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((json["variables"] as? [String: String])?["id"], "tt0111161")
        XCTAssertTrue((json["query"] as? String)?.contains("parentsGuide") == true)
        XCTAssertEqual(ParentsGuideRequest.page(imdb: "tt0111161", timeout: 3)?.url?.absoluteString,
                       "https://www.imdb.com/title/tt0111161/parentalguide/")
    }

    // MARK: cache

    func testCacheKeepsThirtyDays() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ParentsGuideCache(directory: dir)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = [AdvisoryRow(.violence, .moderate)]
        XCTAssertNil(cache.load("tt0111161", now: t0))
        cache.save(rows, for: "tt0111161", now: t0)
        XCTAssertEqual(cache.load("tt0111161", now: t0.addingTimeInterval(29 * 86_400)), rows)
        XCTAssertNil(cache.load("tt0111161", now: t0.addingTimeInterval(31 * 86_400)))
        // Expired entries are removed.
        XCTAssertNil(cache.load("tt0111161", now: t0))
        // An empty answer is cached too (IMDb has no votes); a bad id never touches the disk.
        cache.save([], for: "tt0000001", now: t0)
        XCTAssertEqual(cache.load("tt0000001", now: t0), [])
        cache.save(rows, for: "../evil", now: t0)
        XCTAssertNil(cache.load("../evil", now: t0))
        // A clock set back before the save does not count as fresh forever.
        XCTAssertNil(cache.load("tt0000001", now: t0.addingTimeInterval(-60)))
    }

    // MARK: show once

    func testGateShowsOnceOnFreshOpen() {
        var g = AdvisoryGate()
        g.opened(fresh: true)
        XCTAssertTrue(g.playing(enabled: true))
        // Source switch / back from the background: .playing again, no card.
        XCTAssertFalse(g.playing(enabled: true))
        XCTAssertFalse(g.playing(enabled: true))
    }

    func testGateNotAfterMiniPlayerRestore() {
        var g = AdvisoryGate()
        g.opened(fresh: true)
        XCTAssertTrue(g.playing(enabled: true))
        g.opened(fresh: false)   // taken back from the mini player
        XCTAssertFalse(g.playing(enabled: true))
        g.opened(fresh: true)    // even a stray fresh flag on the same controller
        XCTAssertFalse(g.playing(enabled: true))

        var never = AdvisoryGate()
        never.opened(fresh: false)
        XCTAssertFalse(never.playing(enabled: true))
    }

    func testGateWaitsForFirstRealPlayAndRespectsSetting() {
        var g = AdvisoryGate()
        g.opened(fresh: true)
        // Preparing / failed / retried: nothing consumed until the first .playing.
        XCTAssertTrue(g.armed)
        XCTAssertFalse(g.playing(enabled: false))   // switch off: not shown, and not later either
        XCTAssertFalse(g.playing(enabled: true))
        var fresh = AdvisoryGate()
        XCTAssertFalse(fresh.playing(enabled: true))   // never opened
    }
}
