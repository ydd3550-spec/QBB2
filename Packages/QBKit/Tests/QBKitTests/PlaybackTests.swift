import XCTest
@testable import QBKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Phase 2: add-ons the user adds himself, stream ranking (original language first, dubbed dropped), the single
/// owner of source switches, and the local resume store. Expected values are written out by hand.
final class AddonManifestTests: XCTestCase {
    private let full = #"""
    {"id":"org.example.streams","version":"1.2.0","name":"Example Streams","description":"Test add-on",
     "logo":"https://example.com/logo.png",
     "resources":["catalog",{"name":"stream","types":["movie","series"],"idPrefixes":["tt"]}],
     "types":["movie","series"],"catalogs":[]}
    """#

    func testParsesManifestWithStreamResourceObject() throws {
        let m = try AddonManifest.parse(Data(full.utf8))
        XCTAssertEqual(m.id, "org.example.streams")
        XCTAssertEqual(m.name, "Example Streams")
        XCTAssertEqual(m.version, "1.2.0")
        XCTAssertEqual(m.description, "Test add-on")
        XCTAssertTrue(m.supportsStream(type: "movie", id: "tt0111161"))
        XCTAssertTrue(m.supportsStream(type: "series", id: "tt0903747:1:2"))
        XCTAssertFalse(m.supportsStream(type: "movie", id: "kitsu:1"), "idPrefixes limit the ids")
        XCTAssertFalse(m.supportsStream(type: "channel", id: "tt1"))
    }

    func testStringResourcesUseManifestTypes() throws {
        let json = #"{"id":"a","name":"A","version":"1","resources":["stream"],"types":["movie"]}"#
        let m = try AddonManifest.parse(Data(json.utf8))
        XCTAssertTrue(m.supportsStream(type: "movie", id: "tt1"))
        XCTAssertFalse(m.supportsStream(type: "series", id: "tt1:1:1"))
    }

    func testRejectsBadManifests() {
        XCTAssertThrowsError(try AddonManifest.parse(Data("<html>".utf8))) { XCTAssertEqual($0 as? AddonError, .notManifest) }
        XCTAssertThrowsError(try AddonManifest.parse(Data(#"{"name":"No id","resources":["stream"]}"#.utf8))) {
            XCTAssertEqual($0 as? AddonError, .notManifest)
        }
        let catalogOnly = #"{"id":"c","name":"C","version":"1","resources":["catalog"],"types":["movie"]}"#
        XCTAssertThrowsError(try AddonManifest.parse(Data(catalogOnly.utf8))) { XCTAssertEqual($0 as? AddonError, .noStreams) }
    }

    func testNormalizesWhatHePastes() {
        XCTAssertEqual(AddonLink.manifestURL("stremio://addon.example.com/manifest.json")?.absoluteString,
                       "https://addon.example.com/manifest.json")
        XCTAssertEqual(AddonLink.manifestURL("addon.example.com/abc")?.absoluteString, "https://addon.example.com/abc/manifest.json")
        XCTAssertEqual(AddonLink.manifestURL("  https://x.com/cfg/  ")?.absoluteString, "https://x.com/cfg/manifest.json")
        XCTAssertEqual(AddonLink.manifestURL("http://127.0.0.1:8080/manifest.json")?.absoluteString, "http://127.0.0.1:8080/manifest.json")
        XCTAssertNil(AddonLink.manifestURL(""))
        XCTAssertNil(AddonLink.manifestURL("not a link"))
        XCTAssertNil(AddonLink.manifestURL("ftp://x.com/manifest.json"))
    }

    func testStreamURLSitsBesideTheManifest() {
        let base = URL(string: "https://a.com/cfg/manifest.json")!
        XCTAssertEqual(AddonLink.streamURL(manifest: base, type: "movie", id: "tt1")?.absoluteString, "https://a.com/cfg/stream/movie/tt1.json")
        XCTAssertEqual(AddonLink.streamURL(manifest: base, type: "series", id: "tt1:1:2")?.absoluteString,
                       "https://a.com/cfg/stream/series/tt1:1:2.json")
    }

    func testStremioIDs() {
        XCTAssertEqual(StremioID.make(imdb: "tt0111161", season: nil, episode: nil), "tt0111161")
        XCTAssertEqual(StremioID.make(imdb: "tt0903747", season: 1, episode: 2), "tt0903747:1:2")
    }
}

final class AddonListTests: XCTestCase {
    private func addon(_ id: String, _ name: String) -> InstalledAddon {
        let m = AddonManifest(id: id, name: name, version: "1", description: "", logo: nil,
                              types: ["movie"], idPrefixes: nil, streamTypes: nil, streamPrefixes: nil)
        return InstalledAddon(manifestURL: URL(string: "https://\(id).com/manifest.json")!, manifest: m)
    }

    func testAddToggleRemove() throws {
        var list = AddonList()
        XCTAssertTrue(list.isEmpty)
        try list.add(addon("a", "A"))
        try list.add(addon("b", "B"))
        XCTAssertEqual(list.items.map(\.manifest.name), ["A", "B"], "kept in the order he added them")
        XCTAssertThrowsError(try list.add(addon("a", "A again"))) { XCTAssertEqual($0 as? AddonError, .duplicate) }
        list.setEnabled("a", false)
        XCTAssertEqual(list.enabled.map(\.manifest.id), ["b"])
        list.setEnabled("a", true)
        XCTAssertEqual(list.enabled.map(\.manifest.id), ["a", "b"])
        list.remove("b")
        XCTAssertEqual(list.items.map(\.manifest.id), ["a"])
    }

    func testListSurvivesEncoding() throws {
        var list = AddonList()
        try list.add(addon("a", "A"))
        list.setEnabled("a", false)
        let back = try JSONDecoder().decode(AddonList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(back.items.first?.manifest.name, "A")
        XCTAssertEqual(back.items.first?.enabled, false)
    }
}

final class AddonClientTests: XCTestCase {
    func testInstallsFromLinkAndAsksForStreams() async throws {
        let manifest = #"{"id":"t","name":"Test","version":"1","resources":["stream"],"types":["movie"],"idPrefixes":["tt"]}"#
        let streams = #"""
        {"streams":[
          {"name":"Test\n1080p","title":"Film.2019.1080p.WEB","url":"https://cdn.example.com/a.mp4"},
          {"name":"Torrent","title":"Film 2160p","infoHash":"abcdef0123456789abcdef0123456789abcdef01"},
          {"name":"YT","ytId":"xyz"},
          {"title":"Film 720p","url":"ftp://bad.example.com/b.mp4"}
        ]}
        """#
        let seen = Recorder()
        let client = AddonClient(fetch: { req in
            let u = req.url!.absoluteString
            seen.add(u)
            if u.hasSuffix("manifest.json") { return (Data(manifest.utf8), 200) }
            if u.hasSuffix("/stream/movie/tt42.json") { return (Data(streams.utf8), 200) }
            return (Data(), 404)
        })
        let installed = try await client.install("example.com/x")
        XCTAssertEqual(installed.manifest.name, "Test")
        XCTAssertEqual(installed.manifestURL.absoluteString, "https://example.com/x/manifest.json")
        XCTAssertTrue(installed.enabled)
        let found = try await client.streams(installed, type: "movie", id: "tt42")
        XCTAssertEqual(found.map(\.url.absoluteString), ["https://cdn.example.com/a.mp4"], "only direct http links: no torrents, no YouTube")
        XCTAssertEqual(found.first?.quality, 1080)
        XCTAssertEqual(found.first?.addonName, "Test")
        XCTAssertEqual(seen.all, ["https://example.com/x/manifest.json", "https://example.com/x/stream/movie/tt42.json"])
    }

    func testInstallFailsCleanly() async {
        let client = AddonClient(fetch: { _ in (Data("nope".utf8), 200) })
        do { _ = try await client.install("example.com"); XCTFail("should throw") } catch { XCTAssertEqual(error as? AddonError, .notManifest) }
        let down = AddonClient(fetch: { _ in (Data(), 500) })
        do { _ = try await down.install("example.com"); XCTFail("should throw") } catch { XCTAssertEqual(error as? AddonError, .unreachable) }
        do { _ = try await down.install("hello"); XCTFail("should throw") } catch { XCTAssertEqual(error as? AddonError, .badLink) }
    }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

final class StreamRankingTests: XCTestCase {
    private func s(_ title: String, _ n: Int = 0) -> AddonStream {
        AddonStream(url: URL(string: "https://cdn.example.com/\(n).mkv")!, name: "", title: title, addonID: "a", addonName: "A")
    }

    func testLanguageClassesForAnEnglishFilm() {
        XCTAssertEqual(StreamRanker.audio(of: s("Movie.2019.1080p.ITA.ENG.WEB"), original: "en"), .original)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p 🇮🇹 Dubbed"), original: "en"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 2160p HDR"), original: "en"), .unknown)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 720p Hindi"), original: "en"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p MULTI"), original: "en"), .multi)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p Latino"), original: "en"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Film 1080p TRUEFRENCH"), original: "en"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Film 1080p VOSTFR"), original: "en"), .unknown, "VOSTFR is French subtitles, original audio")
    }

    func testSubtitleWordsAreNotAudio() {
        XCTAssertEqual(StreamRanker.audio(of: s("Anime 1080p JPN Eng Subs"), original: "ja"), .original)
        XCTAssertEqual(StreamRanker.audio(of: s("Anime 1080p English Dub"), original: "ja"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p Hindi ESub"), original: "en"), .dubbed)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p Hindi ESub"), original: "hi"), .original)
    }

    func testUnknownOriginalOnlyDropsSaidDubs() {
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p Hindi"), original: nil), .unknown)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p Dubbed"), original: nil), .dubbed)
    }

    func testRankPutsOriginalFirstAndDropsDubbed() {
        let list = [s("Movie 1080p 🇮🇹 Dubbed", 1), s("Movie 2160p", 2), s("Movie 1080p MULTI", 3),
                    s("Movie.1080p.ENG", 4), s("Movie 720p Hindi", 5)]
        XCTAssertEqual(StreamRanker.rank(list, original: "en").map(\.url.lastPathComponent), ["4.mkv", "2.mkv", "3.mkv"])
    }

    func testDubbedStayOnlyWhenNothingElse() {
        let list = [s("Movie 720p Hindi", 1), s("Movie 1080p 🇮🇹 Dubbed", 2)]
        XCTAssertEqual(StreamRanker.rank(list, original: "en").map(\.url.lastPathComponent), ["2.mkv", "1.mkv"])
    }

    func testQualityOrderForAPhone() {
        let list = [s("Movie 720p", 1), s("Movie 4K", 2), s("Movie", 3), s("Movie 1080p", 4), s("Movie 480p", 5)]
        XCTAssertEqual(StreamRanker.rank(list, original: "en").map(\.url.lastPathComponent), ["4.mkv", "2.mkv", "1.mkv", "3.mkv", "5.mkv"])
        XCTAssertEqual(s("Movie 4K").quality, 2160)
        XCTAssertEqual(s("Movie UHD").quality, 2160)
        XCTAssertNil(s("Movie").quality)
    }

    func testFlagsCount() {
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p 🇬🇧 / 🇮🇹"), original: "en"), .original)
        XCTAssertEqual(StreamRanker.audio(of: s("Movie 1080p 🇷🇺"), original: "en"), .dubbed)
    }
}

final class AudioTrackPickerTests: XCTestCase {
    func testPicksTheOriginalLanguageTrack() {
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Disable", "Track 1 - [Italian]", "Track 2 - [English]"], ids: [-1, 1, 2], original: "en"), .pick(2))
        XCTAssertEqual(AudioTrackPicker.pick(names: ["English - [eng]", "Japanese 5.1 - [jpn]"], ids: [3, 4], original: "ja"), .pick(4))
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Disable", "العربية - [ara]"], ids: [-1, 7], original: "ar"), .pick(7))
    }

    func testKeepsWhenTracksSayNothing() {
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Disable", "Track 1"], ids: [-1, 1], original: "en"), .keep)
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Track 1 - [English]"], ids: [1], original: nil), .keep)
    }

    func testSaysMissingWhenOnlyOtherLanguages() {
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Disable", "Italiano - [ita]"], ids: [-1, 1], original: "en"), .missing)
    }
}

final class SourceSwitchLockTests: XCTestCase {
    func testOneSwitchAtATime() {
        let lock = SourceSwitchLock()
        let t = lock.begin()
        XCTAssertTrue(lock.beginSwitch(t, .preparing))
        XCTAssertFalse(lock.beginSwitch(t, .preparing), "a second switch waits for the first")
        lock.endSwitch(t)
        XCTAssertTrue(lock.beginSwitch(t, .languageMismatch))
    }

    func testConcurrentRequestsGetExactlyOneOwner() async {
        let lock = SourceSwitchLock()
        let t = lock.begin()
        let wins = await withTaskGroup(of: Bool.self) { group -> Int in
            for _ in 0..<200 { group.addTask { lock.beginSwitch(t, .preparing) } }
            var n = 0
            for await ok in group where ok { n += 1 }
            return n
        }
        XCTAssertEqual(wins, 1)
    }

    func testNoSwitchAfterRevealExceptTotalFailure() {
        let lock = SourceSwitchLock()
        let t = lock.begin()
        lock.reveal(t)
        XCTAssertFalse(lock.beginSwitch(t, .preparing))
        XCTAssertFalse(lock.beginSwitch(t, .languageMismatch))
        XCTAssertFalse(lock.beginSwitch(t, .slowStart))
        XCTAssertTrue(lock.beginSwitch(t, .totalFailure))
        XCTAssertTrue(lock.isRevealed(t))
    }

    func testAnOldSessionCannotSwitch() {
        let lock = SourceSwitchLock()
        let old = lock.begin()
        let now = lock.begin()
        XCTAssertFalse(lock.beginSwitch(old, .preparing))
        XCTAssertTrue(lock.beginSwitch(now, .preparing))
        lock.reveal(old)
        XCTAssertFalse(lock.isRevealed(now), "an old session cannot reveal the new one")
    }
}

final class ResumeStoreTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("resume-\(UUID().uuidString).json")
    }

    func testResumeRules() {
        let store = ResumeStore(file: tempURL())
        let key = PlaybackKey(tmdbID: 27205, kind: .movie)
        XCTAssertEqual(key.id, "movie-27205")
        store.save(key, position: 600, duration: 6000, at: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(store.resume(key), 600)
        store.save(key, position: 20, duration: 6000, at: Date(timeIntervalSince1970: 200))
        XCTAssertNil(store.resume(key), "under 30 s starts from the beginning")
        store.save(key, position: 5600, duration: 6000, at: Date(timeIntervalSince1970: 300))
        XCTAssertNil(store.resume(key), "92% counts as watched")
        XCTAssertTrue(store.isFinished(key))
    }

    func testNewestSaveWins() {
        let store = ResumeStore(file: tempURL())
        let key = PlaybackKey(tmdbID: 1, kind: .movie)
        store.save(key, position: 900, duration: 6000, at: Date(timeIntervalSince1970: 10))
        store.save(key, position: 300, duration: 6000, at: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(store.resume(key), 900)
    }

    func testSurvivesRelaunchAndKnowsTheLastEpisode() {
        let url = tempURL()
        let store = ResumeStore(file: url)
        let e1 = PlaybackKey(tmdbID: 1399, kind: .tv, season: 1, episode: 2)
        let e2 = PlaybackKey(tmdbID: 1399, kind: .tv, season: 1, episode: 3)
        XCTAssertEqual(e1.id, "tv-1399-s1e2")
        store.save(e1, position: 1200, duration: 3000, at: Date(timeIntervalSince1970: 50))
        store.save(e2, position: 100, duration: 3000, at: Date(timeIntervalSince1970: 60))
        store.flush()
        let again = ResumeStore(file: url)
        XCTAssertEqual(again.resume(e1), 1200)
        XCTAssertEqual(again.lastEpisode(tvID: 1399)?.id, "tv-1399-s1e3")
        XCTAssertNil(again.lastEpisode(tvID: 7))
        again.removeAll()
        XCTAssertNil(again.resume(e1))
    }
}

final class ExternalIDTests: XCTestCase {
    func testIMDbIDFromTMDB() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        let client = TMDBClient(apiKey: "k", cache: ResponseCache(directory: dir), fetch: { req in
            XCTAssertTrue(req.url!.path.hasSuffix("/tv/1399/external_ids"))
            return (Data(#"{"id":1399,"imdb_id":"tt0944947"}"#.utf8), 200)
        })
        let id = try await client.imdbID(.tv, 1399)
        XCTAssertEqual(id, "tt0944947")
    }
}
