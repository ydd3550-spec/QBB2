import XCTest
@testable import QBKit

final class SmartSearchTests: XCTestCase {
    let breaking = MediaItem(tmdbID: 1396, kind: .tv, title: "بريكنج باد", originalTitle: "Breaking Bad", voteCount: 15000)
    let ertugrul = MediaItem(tmdbID: 64514, kind: .tv, title: "Resurrection: Ertugrul", originalTitle: "Diriliş: Ertuğrul", voteCount: 900)
    let dune = MediaItem(tmdbID: 438631, kind: .movie, title: "Dune", originalTitle: "Dune", voteCount: 12000)
    let dunkirk = MediaItem(tmdbID: 374720, kind: .movie, title: "Dunkirk", originalTitle: "Dunkirk", voteCount: 9000)

    func testFoldUnifiesArabicLetters() {
        XCTAssertEqual(SmartSearch.fold("أحمد إبراهيم"), SmartSearch.fold("احمد ابراهيم"))
        XCTAssertEqual(SmartSearch.fold("مدرسة"), "مدرسه")
        XCTAssertEqual(SmartSearch.fold("  Spider-Man:  Home "), "spider man home")
    }

    func testEasternDigitsMatchWestern() {
        XCTAssertEqual(SmartSearch.fold("الموسم ٢"), SmartSearch.fold("الموسم 2"))
        XCTAssertEqual(SmartSearch.score("باب الحارة ١٠", title: "باب الحارة 10"), 1)
    }

    func testArticleIsOptional() {
        XCTAssertGreaterThan(SmartSearch.score("هيبة", title: "الهيبة"), 0.85)
        XCTAssertGreaterThan(SmartSearch.score("الهيبه", title: "هيبة"), 0.85)
    }

    func testArabicTypingFindsLatinTitle() {
        XCTAssertGreaterThan(SmartSearch.score("ارطغرل", item: ertugrul), 0.6)
        XCTAssertGreaterThan(SmartSearch.score("بريكنق باد", item: breaking), 0, "ق for ج still close")
    }

    func testLatinTypingFindsArabicTitle() {
        XCTAssertGreaterThan(SmartSearch.score("breaking bad", title: "بريكنج باد"), 0.6)
    }

    func testTyposAreForgiven() {
        XCTAssertGreaterThan(SmartSearch.score("braeking bad", item: breaking), 0.5)
        XCTAssertGreaterThan(SmartSearch.score("dunkrik", item: dunkirk), 0.5)
        XCTAssertEqual(SmartSearch.score("xyzq", item: dune), 0)
    }

    func testRankPutsExactMatchFirstAndKeepsOrderOtherwise() {
        let ranked = SmartSearch.rank([dunkirk, ertugrul, dune], query: "dune")
        XCTAssertEqual(ranked.first?.id, dune.id)
        XCTAssertEqual(ranked.map(\.id), [dune.id, dunkirk.id, ertugrul.id])
    }

    func testFuzzyFindsWithTypoAndSortsByScore() {
        let hits = SmartSearch.fuzzy("dun", in: [ertugrul, dunkirk, dune])
        XCTAssertEqual(hits.map(\.id), [dune.id, dunkirk.id])
    }

    func testDistanceCountsSwapsAsOne() {
        XCTAssertEqual(SmartSearch.distance("abcd", "abdc"), 1)
        XCTAssertEqual(SmartSearch.distance("", "abc"), 3)
        XCTAssertEqual(SmartSearch.distance("kitten", "sitting"), 3)
    }
}

final class PersonalTests: XCTestCase {
    let a = MediaItem(tmdbID: 1, kind: .movie, title: "A")
    let b = MediaItem(tmdbID: 2, kind: .tv, title: "B")

    func testRecentIsNewestFirstWithoutDuplicates() {
        var log = UsageLog()
        log.opened(a, row: "r1")
        log.opened(b, row: "r2")
        log.opened(a, row: "r1")
        XCTAssertEqual(log.recent.map(\.id), [a.id, b.id])
        XCTAssertEqual(log.rowScores["r1"], 2)
        XCTAssertEqual(log.openedIDs, [a.id, b.id])
    }

    func testOldOpensFade() {
        var log = UsageLog()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        log.opened(a, row: "r", at: t0)
        log.opened(a, row: "r", at: t0)
        log.decay(to: t0.addingTimeInterval(14 * 86_400))
        XCTAssertEqual(log.rowScores["r"] ?? 0, 1, accuracy: 0.001)
    }

    func testSeedPrefersRecentOfTheKind() {
        var log = UsageLog()
        log.opened(a, row: nil)
        log.opened(b, row: nil)
        XCTAssertEqual(log.seed(kind: .movie, saved: [])?.id, a.id)
        XCTAssertEqual(log.seed(kind: nil, saved: [])?.id, b.id)
        XCTAssertNil(UsageLog().seed(kind: .tv, saved: [a]))
        XCTAssertEqual(UsageLog().seed(kind: .movie, saved: [a])?.id, a.id)
    }

    func testSeenFilterHidesSeenButKeepsTheRowFull() {
        let items = (1...10).map { MediaItem(tmdbID: $0, kind: .movie, title: "\($0)") }
        let seen: Set<String> = ["movie-1", "movie-2"]
        XCTAssertEqual(SeenFilter.apply(items, seen: seen, minimum: 8).map(\.tmdbID), Array(3...10))
        let many: Set<String> = Set((1...7).map { "movie-\($0)" })
        XCTAssertEqual(SeenFilter.apply(items, seen: many, minimum: 5).map(\.tmdbID), [8, 9, 10, 1, 2])
    }

    func testDayPeriods() {
        XCTAssertEqual(DayPeriod.at(hour: 6), .morning)
        XCTAssertEqual(DayPeriod.at(hour: 13), .afternoon)
        XCTAssertEqual(DayPeriod.at(hour: 19), .evening)
        XCTAssertEqual(DayPeriod.at(hour: 2), .night)
    }

    func testSurpriseAvoidsRecentAndNeedsArt() {
        let x = MediaItem(tmdbID: 1, kind: .movie, title: "x", posterPath: "/x.jpg")
        let y = MediaItem(tmdbID: 2, kind: .movie, title: "y", posterPath: "/y.jpg")
        let noArt = MediaItem(tmdbID: 3, kind: .movie, title: "z")
        XCTAssertEqual(Surprise.pick(from: [x, y, noArt], avoiding: ["movie-1"], random: 0.0)?.id, y.id)
        XCTAssertEqual(Surprise.pick(from: [x], avoiding: ["movie-1"], random: 0.5)?.id, x.id, "only one left: repeat is fine")
        XCTAssertNil(Surprise.pick(from: [noArt], avoiding: [], random: 0.3))
    }
}

final class TrailerAndPeopleTests: XCTestCase {
    func t(_ key: String, _ type: String, _ lang: String?, _ size: Int?, official: Bool = true) -> Trailer {
        Trailer(key: key, language: lang, size: size, official: official, type: type)
    }

    func testTrailerBeatsTeaserAndArabicBeatsEnglish() {
        let list = [t("teaser-ar", "Teaser", "ar", 2160), t("en", "Trailer", "en", 1080), t("ar", "Trailer", "ar", 720)]
        XCTAssertEqual(TMDBClient.pickTrailer(list, language: "ar")?.key, "ar")
        XCTAssertEqual(TMDBClient.pickTrailer(list, language: "en")?.key, "en")
    }

    func testHigherResolutionWinsAmongEquals() {
        let list = [t("hd", "Trailer", "en", 1080), t("uhd", "Trailer", "en", 2160), t("sd", "Trailer", "en", 480)]
        XCTAssertEqual(TMDBClient.pickTrailer(list, language: "ar")?.key, "uhd")
    }

    func testNoVideosMeansNoTrailerSoTheBackdropStays() {
        XCTAssertNil(TMDBClient.pickTrailer([], language: "ar"))
    }

    func testDetailsTrailerSkipsNonYouTube() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "details_tv", withExtension: "json", subdirectory: "Fixtures"))
        let client = TMDBClient(apiKey: "k", language: "ar-SA", cache: ResponseCache(directory: nil))
        let d = try client.details(from: Data(contentsOf: url), kind: .tv)
        XCTAssertEqual(d.trailer?.key, "tr")
        XCTAssertEqual(d.trailer?.type, "Trailer")
    }

    func testGalleryPutsCleanArtFirstAndCertificationUsesRegion() throws {
        let json = """
        {"id": 5, "name": "S", "images": {"backdrops": [
          {"file_path": "/en.jpg", "iso_639_1": "en", "vote_average": 9, "width": 3840, "height": 2160},
          {"file_path": "/clean2.jpg", "iso_639_1": null, "vote_average": 2, "width": 1920, "height": 1080},
          {"file_path": "/clean1.jpg", "iso_639_1": null, "vote_average": 6, "width": 3840, "height": 2160}]},
         "content_ratings": {"results": [{"iso_3166_1": "US", "rating": "TV-MA"}, {"iso_3166_1": "SA", "rating": "+18"}]}}
        """
        let client = TMDBClient(apiKey: "k", language: "ar-SA", region: "SA", cache: ResponseCache(directory: nil))
        let d = try client.details(from: Data(json.utf8), kind: .tv)
        XCTAssertEqual(d.gallery.map(\.path), ["/clean1.jpg", "/clean2.jpg", "/en.jpg"])
        XCTAssertEqual(d.certification, "+18")
        XCTAssertEqual(d.gallery.first?.width, 3840)
    }

    func testCinemaDateLikeTheWebsite() throws {
        func film(_ releases: String) -> String {
            """
            {"id": 1, "title": "Dune: Part Three", "release_date": "2026-12-16", "release_dates": {"results": [\(releases)]}}
            """
        }
        let client = TMDBClient(apiKey: "k", language: "ar-SA", region: "SA", cache: ResponseCache(directory: nil))
        // Saudi theatrical first (the earliest type-3 date there), then the US, then the main date.
        let both = film(#"{"iso_3166_1": "US", "release_dates": [{"type": 3, "release_date": "2026-12-18T00:00:00.000Z"}]},"# +
                        #"{"iso_3166_1": "SA", "release_dates": [{"type": 4, "release_date": "2026-12-01T00:00:00.000Z"},"# +
                        #"{"type": 3, "release_date": "2026-12-17T00:00:00.000Z"}]}"#)
        XCTAssertEqual(try client.details(from: Data(both.utf8), kind: .movie).cinemaDate, "2026-12-17")
        let usOnly = film(#"{"iso_3166_1": "US", "release_dates": [{"type": 1, "release_date": "2026-12-10T00:00:00.000Z"},"# +
                          #"{"type": 3, "release_date": "2026-12-18T00:00:00.000Z"}]}"#)
        XCTAssertEqual(try client.details(from: Data(usOnly.utf8), kind: .movie).cinemaDate, "2026-12-18")
        let none = film("")
        XCTAssertEqual(try client.details(from: Data(none.utf8), kind: .movie).cinemaDate, "2026-12-16")
    }

    func testSearchPeopleParsedWithKnownFor() {
        let json = """
        {"page":1,"total_pages":1,"results":[
          {"id":1,"media_type":"movie","title":"Film"},
          {"id":2,"media_type":"person","name":"Less Known","popularity":3,"profile_path":"/l.jpg","known_for":[]},
          {"id":3,"media_type":"person","name":"Star","popularity":40,"profile_path":"/s.jpg","known_for_department":"Acting",
           "known_for":[{"id":9,"media_type":"tv","name":"Show","poster_path":"/p.jpg"}]}]}
        """
        let people = TMDBClient.people(from: Data(json.utf8))
        XCTAssertEqual(people.map(\.name), ["Star", "Less Known"])
        XCTAssertEqual(people.first?.knownFor.first?.id, "tv-9")
        XCTAssertEqual(try TMDBClient.items(from: Data(json.utf8), kind: nil).map(\.id), ["movie-1"], "people never become titles")
    }

    func testPersonBiographyFallsBackToEnglishAndCreditsAreDeduped() throws {
        let json = """
        {"id":7,"name":"Actor","biography":"","profile_path":"/a.jpg",
         "translations":{"translations":[{"iso_639_1":"en","data":{"biography":"English bio"}}]},
         "combined_credits":{"cast":[{"id":1,"media_type":"movie","title":"Low","vote_count":5},
                                     {"id":2,"media_type":"tv","name":"High","vote_count":900},
                                     {"id":1,"media_type":"movie","title":"Low","vote_count":5}],
                             "crew":[]},
         "images":{"profiles":[{"file_path":"/p1.jpg","width":1000,"height":1500}]}}
        """
        let client = TMDBClient(apiKey: "k", language: "ar-SA", cache: ResponseCache(directory: nil))
        let p = try client.person(from: Data(json.utf8))
        XCTAssertEqual(p.biography, "English bio")
        XCTAssertEqual(p.biographyLanguage, "en")
        XCTAssertEqual(p.credits.map(\.id), ["tv-2", "movie-1"])
        XCTAssertEqual(p.photos.first?.path, "/p1.jpg")
    }

    func testArabicBiographyKeptWhenPresent() throws {
        let json = #"{"id":8,"name":"ممثل","biography":"سيرة بالعربي","translations":{"translations":[{"iso_639_1":"en","data":{"biography":"x"}}]}}"#
        let client = TMDBClient(apiKey: "k", language: "ar-SA", cache: ResponseCache(directory: nil))
        let p = try client.person(from: Data(json.utf8))
        XCTAssertEqual(p.biography, "سيرة بالعربي")
        XCTAssertEqual(p.biographyLanguage, "ar")
    }

    func testOriginalSizeForFullScreen() {
        XCTAssertEqual(TMDBImage.size(for: .backdrop, pixelWidth: 3000), "original")
        XCTAssertEqual(TMDBImage.size(for: .profile, pixelWidth: 900), "h632")
    }
}

final class ScreenDedupeTests: XCTestCase {
    func items(_ ids: [Int]) -> [MediaItem] { ids.map { MediaItem(tmdbID: $0, kind: .movie, title: "\($0)") } }

    func testEachTitleOncePerScreenAndRowsBackfill() {
        var d = ScreenDedupe()
        d.mark(items([1]))                                         // hero
        let top10 = d.take(items([1, 2, 3, 4]), limit: 3)           // 1 already in hero → backfill 4
        let trending = d.take(items([2, 3, 5, 6, 7]), limit: 3)     // 2, 3 already shown → 5, 6, 7
        XCTAssertEqual(top10.map(\.tmdbID), [2, 3, 4])
        XCTAssertEqual(trending.map(\.tmdbID), [5, 6, 7])
        for id in 1...7 { XCTAssertEqual(d.count("movie-\(id)"), 1) }
    }

    func testOldTwiceRuleStillConfigurable() {
        var d = ScreenDedupe(maxPerScreen: 2)
        d.mark(items([1]))
        XCTAssertEqual(d.take(items([1, 2]), limit: 5).map(\.tmdbID), [1, 2])
        XCTAssertEqual(d.take(items([1, 2]), limit: 5).map(\.tmdbID), [2])
    }

    func testRepeatsInsideOneRowAreDropped() {
        var d = ScreenDedupe()
        XCTAssertEqual(d.take(items([1, 1, 2]), limit: 10).map(\.tmdbID), [1, 2])
    }

    func testMovieAndSeriesWithSameNumberAreDifferentTitles() {
        var d = ScreenDedupe(maxPerScreen: 1)
        let row = d.take([MediaItem(tmdbID: 1, kind: .movie, title: "a"), MediaItem(tmdbID: 1, kind: .tv, title: "b")], limit: 5)
        XCTAssertEqual(row.count, 2)
    }
}

final class GenreAndPlatformTests: XCTestCase {
    func testGenresMergedOnceAcrossMoviesAndSeries() {
        let movie = [Genre(id: 18, name: "دراما"), Genre(id: 35, name: "كوميديا"), Genre(id: 28, name: "أكشن")]
        let tv = [Genre(id: 18, name: "دراما"), Genre(id: 35, name: "كوميديا"), Genre(id: 10759, name: "حركة ومغامرة"), Genre(id: 99, name: "Drama")]
        let merged = GenreMerge.merge(movie: movie, tv: tv)
        // "حركة ومغامرة" (series) joins the movie action genre instead of a second tile.
        XCTAssertEqual(merged.map(\.name), ["دراما", "كوميديا", "أكشن", "Drama"])
        XCTAssertEqual(merged.first?.movieID, 18)
        XCTAssertEqual(merged.first?.tvID, 18)
        XCTAssertEqual(merged[2].tvID, 10759)
        XCTAssertNil(merged[3].movieID)
        XCTAssertEqual(Set(merged.map(\.name)).count, merged.count)
    }

    func testPlatformsUniqueByIdAndName() {
        let list = [Platform(id: 8, name: "Netflix", logoPath: "/n.png", priority: 1),
                    Platform(id: 8, name: "Netflix", logoPath: "/n.png", priority: 1),
                    Platform(id: 1796, name: "netflix", logoPath: "/b.png", priority: 3),
                    Platform(id: 2, name: "Shahid", logoPath: "/s.png", priority: 2)]
        XCTAssertEqual(PlatformList.unique(list).map(\.id), [8, 2])
    }
}

final class QBB24Tests: XCTestCase {
    func testSeriesGenresJoinTheirMovieGenreAndNewsIsHidden() {
        let movie = [Genre(id: 28, name: "حركة"), Genre(id: 12, name: "مغامرة"), Genre(id: 878, name: "خيال علمي"),
                     Genre(id: 14, name: "فانتازيا"), Genre(id: 35, name: "كوميدي")]
        let tv = [Genre(id: 10759, name: "حركة ومغامرة"), Genre(id: 10765, name: "خيال علمي وفانتازيا"),
                  Genre(id: 10763, name: "أخبار"), Genre(id: 10767, name: "حوارات"), Genre(id: 35, name: "كوميدي"),
                  Genre(id: 10762, name: "أطفال")]
        let merged = GenreMerge.merge(movie: movie, tv: tv)
        XCTAssertEqual(merged.map(\.name), ["حركة", "مغامرة", "خيال علمي", "فانتازيا", "كوميدي", "أطفال"])
        XCTAssertEqual(merged[0].tvID, 10759)
        XCTAssertEqual(merged[2].tvID, 10765)
        XCTAssertEqual(merged[4].tvID, 35)
    }

    func testComedyIsKomedi() {
        let json = #"{"genres":[{"id":35,"name":"كوميديا"},{"id":18,"name":"دراما"}]}"#
        XCTAssertEqual(TMDBClient.genres(from: Data(json.utf8)).map(\.name), ["كوميدي", "دراما"])
    }

    func testPlatformsMergeStoreAndDropNonPlatforms() {
        let list = [Platform(id: 2, name: "Apple TV Store", logoPath: "/a.png", priority: 1),
                    Platform(id: 350, name: "Apple TV", logoPath: "/b.png", priority: 2),
                    Platform(id: 119, name: "Amazon Prime Video", logoPath: "/p.png", priority: 3),
                    Platform(id: 10, name: "Amazon Video", logoPath: "/v.png", priority: 4),
                    Platform(id: 8, name: "Netflix", logoPath: "/n.png", priority: 5),
                    Platform(id: 1796, name: "Netflix Standard with Ads", logoPath: "/n2.png", priority: 6),
                    Platform(id: 1, name: "JustWatch TV", logoPath: "/j.png", priority: 7),
                    Platform(id: 1853, name: "Paramount Plus Apple TV Channel", logoPath: "/c.png", priority: 8),
                    Platform(id: 337, name: "Disney Plus", logoPath: "/d.png", priority: 9)]
        XCTAssertEqual(PlatformList.unique(list).map(\.id), [2, 119, 8, 337])
        XCTAssertEqual(PlatformList.shortName("Amazon Prime Video"), "Prime Video")
        XCTAssertEqual(PlatformList.shortName("Apple TV Store"), "Apple TV")
        XCTAssertEqual(PlatformList.shortName("Netflix"), "Netflix")
    }

    func testRatingIsOneValuePerTitle() {
        let book = RatingBook.shared
        let a = MediaItem(tmdbID: 990001, kind: .movie, title: "x", rating: 6.85, voteCount: 100)
        let b = MediaItem(tmdbID: 990001, kind: .movie, title: "x", rating: 6.81, voteCount: 100)
        XCTAssertEqual(a.ratingText, "6.9")
        XCTAssertEqual(b.ratingText, "6.9", "the first value seen wins until the title page reads its own")
        book.record(MediaItem(tmdbID: 990001, kind: .movie, title: "x", rating: 7.04, voteCount: 100), fromDetails: true)
        XCTAssertEqual(a.ratingText, "7.0")
        book.record(b, fromDetails: false)
        XCTAssertEqual(b.ratingText, "7.0", "a list never overrides the title page")
        XCTAssertNil(RatingFormat.text(0))
    }

    func testForeignTitlesTakeEnglish() {
        let fr = MediaItem(tmdbID: 5, kind: .movie, title: "Quasimodo, l'âme de Paris", originalTitle: "Quasimodo, l'âme de Paris", originalLanguage: "fr")
        let ar = MediaItem(tmdbID: 6, kind: .movie, title: "عنوان", originalLanguage: "fr")
        let en = MediaItem(tmdbID: 7, kind: .movie, title: "Dune", originalLanguage: "en")
        let english = [fr.renamed("Quasimodo, Soul of Paris"), ar.renamed("Title"), en.renamed("Dune 2")]
        let out = TMDBClient.withEnglishTitles([fr, ar, en], english: english)
        XCTAssertEqual(out.map(\.title), ["Quasimodo, Soul of Paris", "عنوان", "Dune"])
    }

    func testListFetchesEnglishOnlyWhenNeeded() async throws {
        let calls = Counter()
        let ar = #"{"results":[{"id":5,"title":"Quasimodo, l'âme de Paris","original_language":"fr"}]}"#
        let en = #"{"results":[{"id":5,"title":"Quasimodo, Soul of Paris","original_language":"fr"}]}"#
        let client = TMDBClient(apiKey: "k", cache: ResponseCache(directory: nil), fetch: { req in
            _ = calls.next()
            let english = req.url?.query?.contains("language=en-US") == true
            return (Data((english ? en : ar).utf8), 200)
        })
        let items = try await client.items(Endpoint("discover/movie"), kind: .movie, maxAge: 60)
        XCTAssertEqual(items.first?.title, "Quasimodo, Soul of Paris")
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(client.cachedItems(Endpoint("discover/movie"), kind: .movie)?.first?.title, "Quasimodo, Soul of Paris")
    }
}

final class PlaceNameTests: XCTestCase {
    func testPlaceInArabic() {
        XCTAssertEqual(PlaceName.arabic("New York City, New York, USA"), "نيويورك، نيويورك، الولايات المتحدة")
        XCTAssertEqual(PlaceName.arabic("Cairo, Egypt"), "القاهرة، مصر")
        XCTAssertEqual(PlaceName.arabic("Smallville, Kansas, USA"), "Smallville، كانساس، الولايات المتحدة")
        XCTAssertTrue(PlaceName.fullyArabic("London, England, UK"))
        XCTAssertFalse(PlaceName.fullyArabic("Smallville, Kansas, USA"))
    }
}
