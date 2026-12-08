import XCTest
@testable import QBKit

/// QBB2-23: natural-language search, moods and the surprise pool.
final class NLSearchTests: XCTestCase {
    private let year = 2026

    func testSpaceLikeInterstellarUnderTwoHours() {
        let i = NLSearch.parse("أفلام فضاء تشبه Interstellar مدتها أقل من ساعتين", year: year)
        XCTAssertEqual(i.kind, .movie)
        XCTAssertEqual(i.topics, ["space"])
        XCTAssertEqual(i.similarTo, "Interstellar")
        XCTAssertEqual(i.runtimeMax, 120)
        XCTAssertNil(i.runtimeMin)
        XCTAssertEqual(i.rest, "")
        XCTAssertTrue(i.isStructured)
    }

    func testShortMysterySeries() {
        let i = NLSearch.parse("مسلسلات غموض قصيرة", year: year)
        XCTAssertEqual(i.kind, .tv)
        XCTAssertEqual(i.genres, [.mystery])
        XCTAssertTrue(i.miniseries)
        XCTAssertTrue(i.isStructured)
        let e = DiscoverPlan.endpoint(i, kind: .tv, resolved: ResolvedIntent())
        XCTAssertEqual(e.path, "discover/tv")
        XCTAssertEqual(e.query["with_genres"], "9648")
        XCTAssertEqual(e.query["with_type"], "2")
    }

    func testShortMysterySeriesInEnglish() {
        let i = NLSearch.parse("short mystery series", year: year)
        XCTAssertEqual(i.kind, .tv)
        XCTAssertEqual(i.genres, [.mystery])
        XCTAssertTrue(i.miniseries)
        XCTAssertTrue(i.isStructured)
    }

    func testShortFilmIsARuntimeBound() {
        let i = NLSearch.parse("فيلم رعب قصير", year: year)
        XCTAssertEqual(i.kind, .movie)
        XCTAssertEqual(i.genres, [.horror])
        XCTAssertFalse(i.miniseries)
        XCTAssertEqual(i.runtimeMax, 100)
    }

    func testEnglishSentence() {
        let i = NLSearch.parse("korean thriller movies after 2015 rated 7.5+ under 2 hours", year: year)
        XCTAssertEqual(i.kind, .movie)
        XCTAssertEqual(i.language, "ko")
        XCTAssertEqual(i.genres, [.thriller])
        XCTAssertEqual(i.yearFrom, 2015)
        XCTAssertNil(i.yearTo)
        XCTAssertEqual(i.minRating, 7.5)
        XCTAssertEqual(i.runtimeMax, 120)
        let e = DiscoverPlan.endpoint(i, kind: .movie, resolved: ResolvedIntent())
        XCTAssertEqual(e.query["with_original_language"], "ko")
        XCTAssertEqual(e.query["primary_release_date.gte"], "2015-01-01")
        XCTAssertEqual(e.query["vote_average.gte"], "7.5")
        XCTAssertEqual(e.query["with_runtime.lte"], "120")
    }

    func testArabicNormalisationPrefixesAndDigits() {
        // Harakat, hamza forms, ta marbuta, attached و / بال, Eastern digits.
        let i = NLSearch.parse("مُسلسلات كوميديا وبالعربي بعد ٢٠١٨", year: year)
        XCTAssertEqual(i.kind, .tv)
        XCTAssertEqual(i.genres, [.comedy])
        XCTAssertEqual(i.language, "ar")
        XCTAssertEqual(i.yearFrom, 2018)
        let j = NLSearch.parse("فلم إثارة وتشويق", year: year)
        XCTAssertEqual(j.genres, [.thriller])
    }

    func testRuntimeWordsAndRanges() {
        XCTAssertEqual(NLSearch.parse("فيلم اكشن ساعة ونص", year: year).runtimeMax, 90)
        XCTAssertEqual(NLSearch.parse("فيلم مدته اكثر من ساعتين", year: year).runtimeMin, 120)
        XCTAssertEqual(NLSearch.parse("movie under 100 min", year: year).runtimeMax, 100)
        XCTAssertEqual(NLSearch.parse("comedy 90min", year: year).runtimeMax, 90)
        let r = NLSearch.parse("افلام رعب من 2000 الى 2010", year: year)
        XCTAssertEqual(r.yearFrom, 2000)
        XCTAssertEqual(r.yearTo, 2010)
        let d = NLSearch.parse("افلام التسعينات", year: year)
        XCTAssertEqual(d.yearFrom, 1990)
        XCTAssertEqual(d.yearTo, 1999)
        XCTAssertEqual(NLSearch.parse("افلام جديده", year: year).yearFrom, 2024)
    }

    func testRatingInArabic() {
        let i = NLSearch.parse("مسلسل تقييمه 8 فما فوق", year: year)
        XCTAssertEqual(i.minRating, 8)
        XCTAssertEqual(i.rest, "")
    }

    func testCastAndSimilarStopAtMarkers() {
        let c = NLSearch.parse("افلام بطولة Tom Hanks بعد 2000", year: year)
        XCTAssertEqual(c.cast, "Tom Hanks")
        XCTAssertEqual(c.yearFrom, 2000)
        let s = NLSearch.parse("shows like Breaking Bad but short", year: year)
        XCTAssertEqual(s.kind, .tv)
        XCTAssertEqual(s.similarTo, "Breaking Bad but")
        let s2 = NLSearch.parse("مثل فيلم Inception", year: year)
        XCTAssertEqual(s2.similarTo, "Inception")
        XCTAssertEqual(s2.kind, .movie)
    }

    func testPlainTitlesAreNotStructured() {
        for q in ["Interstellar", "الهيبة", "Space Jam", "1917", "2012", "Breaking Bad", "ارطغرل"] {
            XCTAssertFalse(NLSearch.parse(q, year: year).isStructured, q)
        }
        XCTAssertTrue(NLSearch.parse("افلام 2012", year: year).isStructured)
    }

    func testHintsOnlyFillGaps() {
        let base = NLSearch.parse("فيلم يخليني افكر", year: year)
        var h = SearchHints()
        h.kind = "tv"
        h.genres = ["Science Fiction", "Mystery"]
        h.maxMinutes = 110
        h.language = "EN"
        let m = NLSearch.merge(base, hints: h)
        XCTAssertEqual(m.kind, .movie, "the parser's type wins")
        XCTAssertEqual(m.genres, [.scifi, .mystery])
        XCTAssertEqual(m.runtimeMax, 110)
        XCTAssertEqual(m.language, "en")
    }

    func testRefineWinsAndFiltersLocally() {
        let refine = SearchRefine(yearFrom: 2010, yearTo: nil, minRating: 7)
        let i = refine.applied(to: NLSearch.parse("افلام اكشن قبل 2000", year: year))
        XCTAssertEqual(i.yearFrom, 2010)
        XCTAssertEqual(i.minRating, 7)
        XCTAssertTrue(refine.accepts(item(1, rating: 7.4, votes: 900, date: "2015-01-01")))
        XCTAssertFalse(refine.accepts(item(2, rating: 7.4, votes: 900, date: "2005-01-01")))
        XCTAssertFalse(refine.accepts(item(3, rating: 6.4, votes: 900, date: "2015-01-01")))
        XCTAssertEqual(refine.count, 2)
    }

    func testKeywordParsing() {
        let search = #"{"results":[{"id":1,"name":"space war"},{"id":9882,"name":"space"}]}"#.data(using: .utf8)!
        XCTAssertEqual(DiscoverPlan.keywordID(from: search, matching: "space"), 9882)
        let movie = #"{"id":5,"keywords":[{"id":3,"name":"a"},{"id":4,"name":"b"}]}"#.data(using: .utf8)!
        XCTAssertEqual(DiscoverPlan.keywordIDs(from: movie), [3, 4])
        let tv = #"{"id":5,"results":[{"id":7,"name":"a"}]}"#.data(using: .utf8)!
        XCTAssertEqual(DiscoverPlan.keywordIDs(from: tv), [7])
    }

    func testSimilarEndpointUsesReferenceGenresAndKeywords() {
        var r = ResolvedIntent()
        r.reference = MediaItem(tmdbID: 157336, kind: .movie, title: "Interstellar", genreIDs: [12, 18, 878])
        r.referenceKeywordIDs = [1, 2, 3, 4, 5, 6, 7]
        r.keywordIDs = [9882]
        let i = NLSearch.parse("أفلام فضاء تشبه Interstellar مدتها أقل من ساعتين", year: year)
        let e = DiscoverPlan.endpoint(i, kind: .movie, resolved: r)
        XCTAssertEqual(e.query["with_genres"], "12|18")
        XCTAssertEqual(e.query["with_keywords"], "9882|1|2|3|4|5")
        XCTAssertEqual(e.query["with_runtime.lte"], "120")
        // A series asked for like a film: TV's ids for the same genres.
        let tv = DiscoverPlan.endpoint(SearchIntent(), kind: .tv, resolved: r)
        XCTAssertEqual(tv.query["with_genres"], "10759|18")
    }

    func testFuzzyReferenceTitle() {
        let items = [MediaItem(tmdbID: 1, kind: .movie, title: "Interstellar", voteCount: 30000),
                     MediaItem(tmdbID: 2, kind: .movie, title: "Interstellar Wars", voteCount: 10),
                     MediaItem(tmdbID: 3, kind: .tv, title: "Stellar", voteCount: 5)]
        XCTAssertEqual(DiscoverPlan.bestTitle("intersteller", in: items)?.tmdbID, 1)
        XCTAssertNil(DiscoverPlan.bestTitle("zzzz", in: items))
    }

    func testMoodRankingAndReason() {
        let action = item(1, rating: 7.5, votes: 3000, genres: [28, 53])
        let cartoon = item(2, rating: 7.5, votes: 3000, genres: [16, 10751, 35])
        let horror = item(3, rating: 7.5, votes: 3000, genres: [27])
        let family = DiscoverRanker.rank([action, horror, cartoon], intent: SearchIntent(), mood: .family)
        XCTAssertEqual(family.first?.tmdbID, 2)
        XCTAssertEqual(family.last?.tmdbID, 3)
        let fit = DiscoverRanker.moodFit(action, .adrenaline)
        XCTAssertGreaterThan(fit.score, 0.5)
        XCTAssertEqual(fit.genres, [28, 53])
        let adrenaline = DiscoverRanker.rank([cartoon, action], intent: SearchIntent(), mood: .adrenaline)
        XCTAssertEqual(adrenaline.first?.tmdbID, 1)
    }

    func testRecommendationsCountAndReferenceIsDropped() {
        let ref = item(10, rating: 8.6, votes: 30000)
        let a = item(1, rating: 6.0, votes: 200)
        let b = item(2, rating: 8.0, votes: 9000)
        let ranked = DiscoverRanker.rank([ref, b, a], intent: SearchIntent(), mood: nil, similar: [a], exclude: ref.id)
        XCTAssertEqual(ranked.map(\.tmdbID), [1, 2])
    }

    func testTitleRerankKeepsExactMatchFirst() {
        let exact = MediaItem(tmdbID: 1, kind: .movie, title: "Alien", rating: 5, voteCount: 10, genreIDs: [27])
        let other = MediaItem(tmdbID: 2, kind: .movie, title: "Aliens in the Attic", posterPath: "/p", rating: 6, voteCount: 900, genreIDs: [10751, 35])
        let r = DiscoverRanker.rerankTitles([exact, other], query: "alien", mood: .family)
        XCTAssertEqual(r.first?.tmdbID, 1)
    }

    func testSurprisePool() {
        let good = (1...4).map { item($0, rating: 7.8, votes: 2000, genres: [878]) }
        let weak = item(9, rating: 5, votes: 50, genres: [878])
        let pool = DiscoverRanker.surprisePool(good + [weak], mood: .space)
        XCTAssertEqual(Set(pool.map(\.tmdbID)), Set([1, 2, 3, 4]))
        // Nothing fits the mood well: still a pick.
        XCTAssertFalse(DiscoverRanker.surprisePool([weak], mood: nil).isEmpty)
        XCTAssertNotNil(Surprise.pick(from: pool, avoiding: [], random: 0.5))
    }

    func testInterleaveAndLocalAccept() {
        let m = [item(1), item(2)], t = [MediaItem(tmdbID: 1, kind: .tv, title: "t")]
        XCTAssertEqual(DiscoverPlan.interleave([m, t]).map(\.id), ["movie-1", "tv-1", "movie-2"])
        var i = SearchIntent()
        i.kind = .movie; i.genres = [.scifi]; i.minRating = 7
        XCTAssertTrue(DiscoverPlan.accepts(item(1, rating: 7.2, votes: 10, genres: [878, 12]), i))
        XCTAssertFalse(DiscoverPlan.accepts(item(1, rating: 7.2, votes: 10, genres: [12]), i))
        XCTAssertEqual(DiscoverPlan.kinds(i, reference: nil), [.movie])
        XCTAssertEqual(DiscoverPlan.kinds(SearchIntent(), reference: nil), [.movie, .tv])
    }

    private func item(_ id: Int, rating: Double = 7, votes: Int = 100, date: String? = "2020-01-01", genres: [Int] = []) -> MediaItem {
        MediaItem(tmdbID: id, kind: .movie, title: "T\(id)", posterPath: "/p\(id)", date: date, rating: rating, voteCount: votes, genreIDs: genres)
    }
}
