import XCTest
@testable import QBKit

/// QBB2-27 (library46): smart collections, trending board, watch time, annual goal, episode marks, Trakt parsing,
/// Similar Vibe ranking, franchise order, next-episode countdown and moment bookmarks.
final class Build27LibraryTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Riyadh")!
        return c
    }

    private func day(_ s: String, hour: Int = 12) -> Date {
        var d = DayStamp.date(s, calendar: cal)!
        d.addTimeInterval(TimeInterval(hour * 3600))
        return d
    }

    private func movie(_ id: Int, genres: [Int] = [], rating: Double = 7, poster: String? = "/p.jpg") -> MediaItem {
        MediaItem(tmdbID: id, kind: .movie, title: "M\(id)", posterPath: poster, rating: rating, genreIDs: genres)
    }

    private func show(_ id: Int) -> MediaItem { MediaItem(tmdbID: id, kind: .tv, title: "S\(id)", posterPath: "/s.jpg") }

    // MARK: smart collections

    func testEveningRulesPickUnwatchedTenseFilms() {
        let evening = SmartCollection.presets[0]
        let pool = [movie(1, genres: [28], rating: 7.2), movie(2, genres: [35], rating: 8), movie(3, genres: [53], rating: 5.9),
                    movie(4, genres: [27], rating: 6.8), show(5)]
        let out = evening.items(from: pool, watched: ["movie-4"])
        XCTAssertEqual(out.map(\.tmdbID), [1])
    }

    func testManualCollectionToggleAndOrder() {
        var c = SmartCollection.presets[1]
        XCTAssertTrue(c.isManual)
        c.toggle("movie-2"); c.toggle("movie-1")
        XCTAssertEqual(c.items(from: [movie(1), movie(2), movie(3)], watched: []).map(\.tmdbID), [2, 1])
        c.toggle("movie-2")
        XCTAssertFalse(c.contains("movie-2"))
        XCTAssertEqual(c.items(from: [movie(1), movie(2)], watched: []).map(\.tmdbID), [1])
        // A manual id no longer in the library is simply not shown.
        c.toggle("movie-99")
        XCTAssertEqual(c.items(from: [movie(1)], watched: []).count, 1)
    }

    func testPresetsAreTheThreeAsked() {
        XCTAssertEqual(SmartCollection.presets.map(\.name), ["أكشن وإثارة", "أعيد مشاهدتها", "أشوفها بـ 4K"])
        XCTAssertEqual(SmartCollection.presets.map(\.id), ["evening", "review", "fav4k"])
        XCTAssertNotNil(SmartCollection.presets[0].rules)
        XCTAssertNil(SmartCollection.presets[2].rules)
    }

    // MARK: trending

    func testTrendMovesAgainstPreviousDay() {
        var b = TrendBoard()
        b.update(ids: ["a", "b", "c"], day: "2026-12-08")
        XCTAssertEqual(b.move(for: "a"), .new)   // no previous day yet
        b.update(ids: ["c", "a", "d"], day: "2026-12-09")
        XCTAssertEqual(b.move(for: "c"), .up(2))
        XCTAssertEqual(b.move(for: "a"), .down(1))
        XCTAssertEqual(b.move(for: "d"), .new)
        // Same day again: previous stays the 8th.
        b.update(ids: ["a", "c"], day: "2026-12-09")
        XCTAssertEqual(b.move(for: "a"), .same)
        XCTAssertEqual(b.previous?.day, "2026-12-08")
    }

    func testTrendMergeInterleavesAndDedupes() {
        let t = [movie(1), movie(2), movie(3), movie(4)]
        let a = [movie(2), movie(10), movie(11)]
        let out = TrendBoard.merge(trending: t, arabic: a, limit: 6)
        XCTAssertEqual(out.map(\.tmdbID), [1, 2, 10, 3, 4, 11])
        XCTAssertEqual(TrendBoard.merge(trending: [], arabic: a, limit: 2).map(\.tmdbID), [2, 10])
    }

    func testTrendBoardSurvivesJSON() throws {
        var b = TrendBoard()
        b.update(ids: ["x"], day: "2026-12-01")
        b.update(ids: ["y", "x"], day: "2026-12-02")
        let back = try JSONDecoder().decode(TrendBoard.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(back, b)
        XCTAssertEqual(back.move(for: "x"), .down(1))
    }

    // MARK: watch time

    func testWatchTimeCountsOnlySmallForwardSteps() {
        var log = WatchTimeLog()
        let d = day("2026-12-09")
        XCTAssertEqual(log.step(key: "k", genreIDs: [18], position: 100, at: d, calendar: cal), 0) // first reading
        XCTAssertEqual(log.step(key: "k", genreIDs: [18], position: 160, at: d, calendar: cal), 60)
        XCTAssertEqual(log.step(key: "k", genreIDs: [18], position: 900, at: d, calendar: cal), 0)  // a seek
        XCTAssertEqual(log.step(key: "k", genreIDs: [18], position: 850, at: d, calendar: cal), 0)  // back
        XCTAssertEqual(log.step(key: "k", genreIDs: [18], position: 940, at: d, calendar: cal), 90)
        XCTAssertEqual(log.days["2026-12-09"]?.seconds, 150)
    }

    func testWeekTotalsAndFavoriteGenre() {
        var log = WatchTimeLog()
        log.step(key: "a", genreIDs: [28], position: 0, at: day("2026-12-03"), calendar: cal)
        log.step(key: "a", genreIDs: [28], position: 80, at: day("2026-12-03"), calendar: cal)
        log.step(key: "b", genreIDs: [35], position: 0, at: day("2026-12-09"), calendar: cal)
        log.step(key: "b", genreIDs: [35], position: 50, at: day("2026-12-09"), calendar: cal)
        log.step(key: "c", genreIDs: [99], position: 0, at: day("2026-12-01"), calendar: cal)   // outside the week
        log.step(key: "c", genreIDs: [99], position: 90, at: day("2026-12-01"), calendar: cal)
        let w = log.week(ending: day("2026-12-09"), calendar: cal)
        XCTAssertEqual(w.seconds, 130)
        XCTAssertEqual(w.perDay.count, 7)
        XCTAssertEqual(w.perDay.first, 80)
        XCTAssertEqual(w.perDay.last, 50)
        XCTAssertEqual(w.favoriteGenre, 28)
        XCTAssertEqual(log.seconds(year: 2026), 220)
    }

    // MARK: annual goal

    func testGoalMilestonesAreWholeNumbers() {
        let g = AnnualGoal(year: 2026, target: 100)
        XCTAssertEqual(g.reached(done: 49), [25])
        XCTAssertEqual(g.reached(done: 50), [25, 50])
        XCTAssertEqual(g.reached(done: 140), [25, 50, 75, 100])
        XCTAssertEqual(g.fraction(done: 140), 1)
        XCTAssertEqual(AnnualGoal(year: 2026, target: 0).target, 1)
        let odd = AnnualGoal(year: 2026, target: 3)
        XCTAssertEqual(odd.reached(done: 1), [25])     // 33 %
        XCTAssertEqual(odd.reached(done: 2), [25, 50])  // 66 %
    }

    func testGoalCountsFinishedInThatYear() {
        var h = WatchHistory()
        h.markWatched(movie(1), at: day("2026-03-01"))
        h.markWatched(movie(2), at: day("2025-12-30"))
        h.record(movie(3), season: nil, episode: nil, episodeName: nil, position: 600, duration: 6000, at: day("2026-05-01"))
        h.markEpisodes(show(9), season: 1, episodes: [(1, nil), (2, nil)], at: day("2026-06-01"))
        XCTAssertEqual(AnnualGoal.count(h, year: 2026, calendar: cal), 3)
    }

    // MARK: episode marks (item 69)

    func testMarkSeasonAndUndo() {
        var h = WatchHistory()
        let s = show(7)
        h.record(s, season: 1, episode: 2, episodeName: "E2", position: 300, duration: 2400)
        let snapshot = h
        let added = h.markEpisodes(s, season: 1, episodes: [(1, "E1"), (2, "E2"), (3, nil)])
        XCTAssertEqual(added, 3)
        XCTAssertTrue(h.isWatched(key: PlaybackKey(tmdbID: 7, kind: .tv, season: 1, episode: 3)))
        XCTAssertTrue(h.isWatched(key: PlaybackKey(tmdbID: 7, kind: .tv, season: 1, episode: 2)))
        // The series itself is not marked as a whole.
        XCTAssertFalse(h.isWatched(s))
        XCTAssertEqual(h.markEpisodes(s, season: 1, episodes: [(1, nil)]), 0)
        h.restore(snapshot)
        XCTAssertEqual(h, snapshot)
        XCTAssertFalse(h.isWatched(key: PlaybackKey(tmdbID: 7, kind: .tv, season: 1, episode: 1)))
        XCTAssertEqual(h.continueWatching().first?.episode, 2)
    }

    // MARK: Trakt

    func testTraktPollCodes() {
        let tok = #"{"access_token":"a","refresh_token":"r","expires_in":7776000,"created_at":1700000000,"token_type":"bearer","scope":"public"}"#
        if case .token(let t) = Trakt.poll(status: 200, data: Data(tok.utf8)) {
            XCTAssertEqual(t.refresh_token, "r")
            XCTAssertFalse(t.needsRefresh(now: Date(timeIntervalSince1970: 1_700_000_000)))
            XCTAssertTrue(t.needsRefresh(now: Date(timeIntervalSince1970: 1_700_000_000 + 7_776_000 - 3600)))
        } else { XCTFail("no token") }
        XCTAssertEqual(Trakt.poll(status: 400, data: Data()), .pending)
        XCTAssertEqual(Trakt.poll(status: 429, data: Data()), .slowDown)
        XCTAssertEqual(Trakt.poll(status: 418, data: Data()), .denied)
        XCTAssertEqual(Trakt.poll(status: 410, data: Data()), .expired)
        XCTAssertEqual(Trakt.poll(status: 500, data: Data()), .failed(500))
    }

    func testTraktWatchedParsing() {
        let movies = #"[{"plays":2,"last_watched_at":"2026-11-30T20:15:00.000Z","movie":{"title":"Dune","year":2021,"ids":{"trakt":1,"tmdb":438631,"imdb":"tt1160419"}}},{"plays":1,"movie":{"title":"No id","ids":{"trakt":5}}}]"#
        let m = Trakt.watchedMovies(Data(movies.utf8))
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].tmdbID, 438631)
        XCTAssertNotNil(m[0].at)
        let shows = #"[{"show":{"title":"Dark","ids":{"tmdb":70523}},"seasons":[{"number":1,"episodes":[{"number":1,"plays":1,"last_watched_at":"2026-10-01T10:00:00Z"},{"number":2,"plays":1}]}]}]"#
        let e = Trakt.watchedEpisodes(Data(shows.utf8))
        XCTAssertEqual(e.map(\.episode), [1, 2])
        XCTAssertEqual(e[0].key.id, "tv-70523-s1e1")
        XCTAssertNotNil(e[0].at)
        XCTAssertTrue(Trakt.watchedMovies(Data("oops".utf8)).isEmpty)
    }

    func testTraktPushOnlyNewFinishedAndNoSeriesMark() throws {
        var h = WatchHistory()
        h.markWatched(movie(1))
        h.markWatched(show(2))                                      // whole series: not sent
        h.markEpisodes(show(3), season: 2, episodes: [(5, nil), (4, nil)])
        h.record(movie(4), season: nil, episode: nil, episodeName: nil, position: 60, duration: 6000) // not finished
        h.markWatched(movie(5))
        let push = Trakt.toPush(h, synced: ["movie-5"])
        XCTAssertEqual(Set(push.map(\.key.id)), ["movie-1", "tv-3-s2e5", "tv-3-s2e4"])
        let body = try JSONSerialization.jsonObject(with: Trakt.historyBody(push)) as? [String: Any]
        let ms = body?["movies"] as? [[String: Any]]
        XCTAssertEqual((ms?.first?["ids"] as? [String: Int])?["tmdb"], 1)
        let shows = body?["shows"] as? [[String: Any]]
        let seasons = shows?.first?["seasons"] as? [[String: Any]]
        XCTAssertEqual(seasons?.first?["number"] as? Int, 2)
        XCTAssertEqual((seasons?.first?["episodes"] as? [[String: Any]])?.compactMap { $0["number"] as? Int }, [4, 5])
    }

    func testTraktNewItemsSkipWhatIsWatchedHere() {
        var h = WatchHistory()
        h.markWatched(movie(1))
        h.markEpisodes(show(3), season: 1, episodes: [(1, nil)])
        let ms = [Trakt.WatchedMovie(tmdbID: 1, title: "", year: nil, at: nil), Trakt.WatchedMovie(tmdbID: 2, title: "", year: nil, at: nil)]
        XCTAssertEqual(Trakt.newMovies(ms, history: h).map(\.tmdbID), [2])
        let es = [Trakt.WatchedEpisode(showTmdbID: 3, showTitle: "", season: 1, episode: 1, at: nil),
                  Trakt.WatchedEpisode(showTmdbID: 3, showTitle: "", season: 1, episode: 2, at: nil)]
        XCTAssertEqual(Trakt.newEpisodes(es, history: h).map(\.episode), [2])
    }

    func testTraktRequestKeepsKeysInHeaders() {
        let r = Trakt.request("/sync/watched/movies", clientID: "cid", token: "tok")
        XCTAssertEqual(r?.url?.absoluteString, "https://api.trakt.tv/sync/watched/movies")
        XCTAssertEqual(r?.value(forHTTPHeaderField: "trakt-api-key"), "cid")
        XCTAssertEqual(r?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertFalse(r?.url?.absoluteString.contains("tok") ?? true)
    }

    // MARK: Similar Vibe

    func testVibeRankWeighsGenresKeywordsAndRecs() {
        let base = movie(1, genres: [28, 878])
        let a = movie(2, genres: [28, 878])          // same genres, one keyword list
        let b = movie(3, genres: [35])               // other genre but in every keyword list and first rec
        let c = movie(4, genres: [28, 878], poster: nil) // no poster: dropped
        let out = VibeRank.rank(base: base, recommendations: [b, base], keywordLists: [[a, b, c], [b], [b, base]])
        // a: genres 1.0 x 45 % + 1 of 3 keyword hits x 35 % = 0.567; b: 3 hits x 35 % + first rec x 20 % = 0.55.
        XCTAssertEqual(out.map(\.tmdbID), [2, 3])
        XCTAssertEqual(VibeRank.score(baseGenres: base.genreIDs, .init(item: b, keywordHits: 3, recRank: 0)), 0.55, accuracy: 0.0001)
        XCTAssertEqual(VibeRank.jaccard([1, 2], [2, 3]), 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(VibeRank.keywordIDs(from: Data(#"{"id":1,"keywords":[{"id":9,"name":"x"}]}"#.utf8)), [9])
        XCTAssertEqual(VibeRank.keywordIDs(from: Data(#"{"id":1,"results":[{"id":7,"name":"y"}]}"#.utf8)), [7])
    }

    // MARK: franchise

    func testFranchiseReleaseOrder() {
        XCTAssertEqual(FranchiseOrder.collectionID(fromDetails: Data(#"{"id":5,"belongs_to_collection":{"id":10,"name":"X"}}"#.utf8)), 10)
        XCTAssertNil(FranchiseOrder.collectionID(fromDetails: Data(#"{"id":5,"belongs_to_collection":null}"#.utf8)))
        let json = #"{"id":10,"name":"Saga","parts":[{"id":3,"title":"Three","release_date":""},{"id":2,"title":"Two","release_date":"2005-01-01"},{"id":1,"title":"One","release_date":"1999-05-01","genre_ids":[12]}]}"#
        let f = FranchiseOrder.parse(Data(json.utf8))
        XCTAssertEqual(f?.name, "Saga")
        XCTAssertEqual(f?.parts.map(\.tmdbID), [1, 2, 3])
        XCTAssertEqual(f?.parts.first?.kind, .movie)
    }

    // MARK: next episode

    func testNextEpisodeCountdown() {
        let json = #"{"id":1,"next_episode_to_air":{"air_date":"2026-12-11","season_number":2,"episode_number":5,"name":"Five"}}"#
        let n = NextEpisode.parse(Data(json.utf8))
        XCTAssertEqual(n?.episode, 5)
        XCTAssertEqual(n?.daysLeft(from: day("2026-12-09", hour: 23), calendar: cal), 2)
        XCTAssertEqual(n?.daysLeft(from: day("2026-12-11", hour: 1), calendar: cal), 0)
        XCTAssertNil(NextEpisode.parse(Data(#"{"id":1,"next_episode_to_air":null}"#.utf8)))
    }

    // MARK: bookmarks

    func testMomentBookmarks() {
        var b = MomentBookmarks()
        let k1 = PlaybackKey(tmdbID: 7, kind: .tv, season: 1, episode: 2)
        let k0 = PlaybackKey(tmdbID: 7, kind: .tv, season: 1, episode: 1)
        XCTAssertTrue(b.add(k1, second: 600.7, duration: 2400))
        XCTAssertFalse(b.add(k1, second: 602, duration: 2400))    // within 3 s
        XCTAssertTrue(b.add(k0, second: 30, duration: 2400))
        XCTAssertTrue(b.add(PlaybackKey(tmdbID: 8, kind: .movie), second: 5, duration: 100))
        let list = b.forTitle(tmdbID: 7, kind: .tv)
        XCTAssertEqual(list.map(\.key.episode), [1, 2])
        XCTAssertEqual(list.last?.second, 600)
        b.remove(list[0].id)
        XCTAssertEqual(b.forTitle(tmdbID: 7, kind: .tv).count, 1)
    }

    // MARK: saved file

    func testExtrasFileKeepsGoodPartsWhenOneIsBroken() throws {
        var d = LibraryExtrasData()
        d.goal = AnnualGoal(year: 2026, target: 80)
        d.collections[1].toggle("movie-1")
        d.traktSynced = ["movie-1"]
        let back = try JSONDecoder().decode(LibraryExtrasData.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
        let broken = #"{"goal":{"year":2026,"target":12},"collections":"nope"}"#
        let partial = try JSONDecoder().decode(LibraryExtrasData.self, from: Data(broken.utf8))
        XCTAssertEqual(partial.goal?.target, 12)
        XCTAssertEqual(partial.collections.map(\.id), ["evening", "review", "fav4k"])
    }
}
