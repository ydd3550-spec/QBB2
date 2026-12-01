import XCTest
@testable import QBKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

final class QBKitTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    // MARK: decoding

    func testListDecodingSkipsPeopleDuplicatesAndBadItems() throws {
        let items = try TMDBClient.items(from: fixture("trending"), kind: nil)
        XCTAssertEqual(items.map(\.id), ["movie-101", "tv-202"])
        XCTAssertEqual(items[0].title, "فيلم أول")
        XCTAssertEqual(items[0].year, "2024")
        XCTAssertEqual(items[0].ratingText, "7.8")
        XCTAssertNil(items[1].ratingText, "3 votes is too few to show a rating")
        XCTAssertNil(items[1].backdropPath)
        XCTAssertEqual(TMDBClient.totalPages(from: try fixture("trending")), 500)
    }

    func testListWithoutMediaTypeUsesFallbackKind() throws {
        let json = #"{"results":[{"id":1,"name":"Show"}]}"#.data(using: .utf8)!
        XCTAssertEqual(try TMDBClient.items(from: json, kind: .tv).first?.kind, .tv)
    }

    func testBrokenJSONThrowsDecoding() {
        XCTAssertThrowsError(try TMDBClient.items(from: Data("nope".utf8), kind: nil)) {
            XCTAssertEqual($0 as? TMDBError, .decoding)
        }
    }

    func testDetailsDecodingWithArabicFallback() throws {
        let client = TMDBClient(apiKey: "k", cache: ResponseCache(directory: nil))
        let d = try client.details(from: fixture("details_tv"), kind: .tv)
        // ar-SA is empty, so any Arabic (ar-AE) wins over English and over the original name.
        XCTAssertEqual(d.overview, "القصة بالعربي.")
        XCTAssertEqual(d.overviewLanguage, "ar")
        XCTAssertEqual(d.item.title, "الاسم العربي")
        XCTAssertEqual(d.seasons.map(\.number), [1, 2, 0], "empty seasons dropped, specials last")
        XCTAssertEqual(d.cast.map(\.name), ["Actor"])
        XCTAssertEqual(d.directors, ["Creator One"])
        XCTAssertEqual(d.similar.map(\.tmdbID), [556, 557], "no self, no duplicates")
        XCTAssertEqual(d.trailerKey, "tr")
        XCTAssertEqual(d.logoPath, "/ar.png", "app-language logo first")
        XCTAssertEqual(d.runtime, 52)
        XCTAssertEqual(d.genres, ["دراما"])
    }

    func testTextPickerOrder() {
        let v = [TextVariant(language: "en", region: "US", title: "E", overview: "English"),
                 TextVariant(language: "ko", region: "KR", title: "K", overview: "Korean")]
        // No Arabic anywhere: English before the original language.
        XCTAssertEqual(TextPicker.overview(primary: "", primaryLanguage: "ar", variants: v, language: "ar", region: "SA", originalLanguage: "ko"),
                       .init(text: "English", language: "en"))
        // Arabic in the main response wins over English.
        XCTAssertEqual(TextPicker.overview(primary: " عربي ", primaryLanguage: "ar", variants: v, language: "ar", region: "SA", originalLanguage: "ko").text, "عربي")
        // Only the original language left.
        XCTAssertEqual(TextPicker.overview(primary: "", primaryLanguage: "ar", variants: [v[1]], language: "ar", region: "SA", originalLanguage: "ko").language, "ko")
        XCTAssertTrue(TextPicker.isRTL("ar"))
        XCTAssertFalse(TextPicker.isRTL("en"))
    }

    func testEpisodesFillEmptyStoryFromEnglish() throws {
        let ar = #"{"episodes":[{"id":1,"episode_number":1,"name":"الحلقة 1","overview":""},{"id":2,"episode_number":2,"name":"اسم","overview":"قصة"}]}"#
        let en = #"{"episodes":[{"id":1,"episode_number":1,"name":"Pilot","overview":"Story one","still_path":"/s.jpg"},{"id":2,"episode_number":2,"name":"Two","overview":"Story two"}]}"#
        let merged = TMDBClient.fillMissing(try TMDBClient.episodes(from: Data(ar.utf8), season: 1),
                                            from: try TMDBClient.episodes(from: Data(en.utf8), season: 1))
        XCTAssertEqual(merged.map(\.overview), ["Story one", "قصة"])
        XCTAssertEqual(merged[0].name, "الحلقة 1")
        XCTAssertEqual(merged[0].stillPath, "/s.jpg")
    }

    // MARK: images

    func testImageSizePicksSmallestCoveringSize() {
        XCTAssertEqual(TMDBImage.size(for: .poster, pixelWidth: 330), "w342")
        XCTAssertEqual(TMDBImage.size(for: .poster, pixelWidth: 780), "w780")
        XCTAssertEqual(TMDBImage.size(for: .poster, pixelWidth: 1179), "original")
        XCTAssertEqual(TMDBImage.size(for: .backdrop, pixelWidth: 1300), "original")
        XCTAssertEqual(TMDBImage.size(for: .profile, pixelWidth: 300), "h632")
        XCTAssertEqual(TMDBImage.url("x.jpg", .still, pixelWidth: 100)?.absoluteString, "https://image.tmdb.org/t/p/w185/x.jpg")
        XCTAssertNil(TMDBImage.url(nil, .poster, pixelWidth: 100))
    }

    // MARK: cache

    func testCacheMemoryAndDiskRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qbkit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let a = ResponseCache(directory: dir)
        a.store(Data("hello".utf8), for: "k", date: date)
        XCTAssertEqual(a.entry(for: "k")?.data, Data("hello".utf8))
        // A new instance (next launch) reads it from disk with the same date.
        let b = ResponseCache(directory: dir)
        let e = try XCTUnwrap(b.entry(for: "k"))
        XCTAssertEqual(e.data, Data("hello".utf8))
        XCTAssertEqual(e.date.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertNil(b.entry(for: "missing"))
        b.removeAll()
        XCTAssertNil(ResponseCache(directory: dir).entry(for: "k"))
    }

    func testMemoryCacheEvictsLeastRecent() {
        let c = ResponseCache(directory: nil, memoryLimit: 2)
        c.store(Data([1]), for: "a"); c.store(Data([2]), for: "b")
        _ = c.entry(for: "a")
        c.store(Data([3]), for: "c")
        XCTAssertNotNil(c.entry(for: "a"))
        XCTAssertNil(c.entry(for: "b"))
        XCTAssertNotNil(c.entry(for: "c"))
    }

    func testCacheKeyNeverContainsApiKey() {
        let client = TMDBClient(apiKey: "SECRET123", language: "ar-SA", cache: ResponseCache(directory: nil))
        let e = Endpoint("/trending/all/day", ["page": "1"])
        XCTAssertEqual(client.cacheKey(e), "trending/all/day?language=ar-SA&page=1")
        XCTAssertFalse(client.cacheKey(e).contains("SECRET"))
        XCTAssertTrue(client.url(e)!.absoluteString.contains("api_key=SECRET123"))
    }

    // MARK: client behavior

    func testFreshCacheSkipsNetworkAndStaleRefreshes() async throws {
        let calls = Counter()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let fixed = clock
        let data = try fixture("trending")
        let cache = ResponseCache(directory: nil)
        let client = TMDBClient(apiKey: "k", cache: cache, fetch: { _ in _ = calls.next(); return (data, 200) }, now: { fixed })
        let e = Endpoint("trending/all/day")
        XCTAssertNil(client.cachedItems(e, kind: nil))
        _ = try await client.items(e, kind: nil, maxAge: 60)
        _ = try await client.items(e, kind: nil, maxAge: 60)
        XCTAssertEqual(calls.value, 1, "second read comes from the cache")
        XCTAssertEqual(client.cachedItems(e, kind: nil)?.count, 2)
        clock = clock.addingTimeInterval(120)
        let later = clock
        let client2 = TMDBClient(apiKey: "k", cache: cache, fetch: { _ in _ = calls.next(); return (data, 200) }, now: { later })
        _ = try await client2.items(e, kind: nil, maxAge: 60)
        XCTAssertEqual(calls.value, 2, "older than maxAge goes to the network")
    }

    func testOfflineReturnsStaleCopy() async throws {
        let cache = ResponseCache(directory: nil)
        let data = try fixture("trending")
        let ok = TMDBClient(apiKey: "k", cache: cache, fetch: { _ in (data, 200) })
        let e = Endpoint("movie/popular")
        _ = try await ok.items(e, kind: .movie, maxAge: 0)
        let offline = TMDBClient(apiKey: "k", cache: cache, fetch: { _ in throw TMDBError.offline })
        let items = try await offline.items(e, kind: .movie, maxAge: 0)
        XCTAssertEqual(items.count, 2)
        do {
            _ = try await offline.items(Endpoint("tv/popular"), kind: .tv, maxAge: 0)
            XCTFail("no cache and no network must throw")
        } catch {
            XCTAssertEqual(error as? TMDBError, .offline)
        }
    }

    func testMissingKeyAndHTTPErrors() async {
        let noKey = TMDBClient(apiKey: "  ", cache: ResponseCache(directory: nil), fetch: { _ in (Data(), 200) })
        do { _ = try await noKey.data(Endpoint("x"), maxAge: 0); XCTFail() } catch { XCTAssertEqual(error as? TMDBError, .missingKey) }
        let bad = TMDBClient(apiKey: "k", cache: ResponseCache(directory: nil), fetch: { _ in (Data(), 401) })
        do { _ = try await bad.data(Endpoint("x"), maxAge: 0); XCTFail() } catch { XCTAssertEqual(error as? TMDBError, .http(401)) }
    }

    func testConcurrentRequestsShareOneNetworkCall() async throws {
        let calls = Counter()
        let data = try fixture("trending")
        let client = TMDBClient(apiKey: "k", cache: ResponseCache(directory: nil), fetch: { _ in
            _ = calls.next()
            try await Task.sleep(nanoseconds: 50_000_000)
            return (data, 200)
        })
        let e = Endpoint("trending/movie/week")
        async let a = client.items(e, kind: .movie, maxAge: 0)
        async let b = client.items(e, kind: .movie, maxAge: 0)
        let (x, y) = try await (a, b)
        XCTAssertEqual(x, y)
        XCTAssertEqual(calls.value, 1)
    }

    func testHeroArtPicksTextlessPosterAndLogo() {
        let json = #"{"logos":[{"file_path":"/l.png","iso_639_1":"en","vote_average":3}],"posters":[{"file_path":"/withtext.jpg","iso_639_1":"en","vote_average":9},{"file_path":"/clean1.jpg","iso_639_1":null,"vote_average":2},{"file_path":"/clean2.jpg","vote_average":5}]}"#
        let art = TMDBClient.art(from: Data(json.utf8), language: "ar")
        XCTAssertEqual(art?.logoPath, "/l.png")
        XCTAssertEqual(art?.textlessPosterPath, "/clean2.jpg")
    }

    func testPlatformsSortedByRegionPriority() {
        let json = #"{"results":[{"provider_id":8,"provider_name":"Netflix","logo_path":"/n.jpg","display_priorities":{"SA":2}},{"provider_id":337,"provider_name":"Disney Plus","logo_path":"/d.jpg","display_priorities":{"SA":1}},{"provider_id":9,"provider_name":"NoLogo"}]}"#
        let p = TMDBClient.platforms(from: Data(json.utf8), region: "SA")
        XCTAssertEqual(p.map(\.id), [337, 8])
    }
}
