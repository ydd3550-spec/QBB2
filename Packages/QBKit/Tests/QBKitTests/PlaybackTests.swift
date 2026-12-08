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
    }

    func testAcceptsCatalogAndSubtitleAddons() throws {
        // Cinemeta-like: catalogs only. Accepted; never asked for streams; its plain catalogs become rows.
        let cinemeta = #"""
        {"id":"com.linvo.cinemeta","version":"3.0.13","name":"Cinemeta","description":"The official add-on for movie and series catalogs",
         "resources":["catalog","meta","addon_catalog"],"types":["movie","series"],"idPrefixes":["tt"],
         "catalogs":[{"type":"movie","id":"top","name":"Popular","extra":[{"name":"search"},{"name":"genre","options":["Action"]},{"name":"skip"}]},
                     {"type":"series","id":"top","name":"Popular","genres":["Drama"],"extraSupported":["search","genre","skip"]},
                     {"type":"movie","id":"year","extra":[{"name":"genre","isRequired":true,"options":["2024"]}]},
                     {"type":"movie","id":"search","extraRequired":["search"]},
                     "odd entry", {"name":"no type or id"}]}
        """#
        let m = try AddonManifest.parse(Data(cinemeta.utf8))
        XCTAssertFalse(m.hasStreams)
        XCTAssertFalse(m.supportsStream(type: "movie", id: "tt1"), "a catalog add-on is never asked for links")
        XCTAssertFalse(m.hasSubtitles)
        XCTAssertEqual(m.catalogs?.count, 4, "odd entries are skipped, the rest kept")
        XCTAssertEqual(m.rowCatalogs.map { "\($0.type)/\($0.id)" }, ["movie/top", "series/top"], "catalogs needing a value are not rows")
        XCTAssertEqual(m.rowCatalogs.first?.name, "Popular")
        XCTAssertEqual(m.catalogs?[2].name, "Cinemeta", "a catalog without a name takes the add-on's name")

        let subs = #"{"id":"s","name":"Subs","version":"1","resources":[{"name":"subtitles","types":["movie","series"],"idPrefixes":["tt"]}],"types":["movie","series"]}"#
        let sm = try AddonManifest.parse(Data(subs.utf8))
        XCTAssertFalse(sm.hasStreams)
        XCTAssertTrue(sm.supportsSubtitles(type: "movie", id: "tt1"))
        XCTAssertTrue(sm.supportsSubtitles(type: "series", id: "tt1:1:2"))
        XCTAssertFalse(sm.supportsSubtitles(type: "movie", id: "kitsu:1"))
    }

    func testOldSavedListsStillPlay() throws {
        // Saved before streams/catalogs were read: those were all stream add-ons.
        let saved = #"{"id":"a","name":"A","version":"1","description":"","types":["movie"],"idPrefixes":["tt"]}"#
        let m = try JSONDecoder().decode(AddonManifest.self, from: Data(saved.utf8))
        XCTAssertTrue(m.hasStreams)
        XCTAssertTrue(m.supportsStream(type: "movie", id: "tt1"))
        XCTAssertTrue(m.rowCatalogs.isEmpty)
    }

    func testConfigureLinkAndResourceURLs() {
        XCTAssertEqual(AddonLink.manifestURL("https://addon.example.com/configure")?.absoluteString,
                       "https://addon.example.com/manifest.json")
        XCTAssertEqual(AddonLink.manifestURL("https://a.com/opt=1/configure")?.absoluteString,
                       "https://a.com/opt=1/manifest.json")
        let base = URL(string: "https://a.com/cfg/manifest.json")!
        XCTAssertEqual(AddonLink.catalogURL(manifest: base, type: "movie", id: "top")?.absoluteString, "https://a.com/cfg/catalog/movie/top.json")
        XCTAssertEqual(AddonLink.subtitlesURL(manifest: base, type: "series", id: "tt1:1:2")?.absoluteString,
                       "https://a.com/cfg/subtitles/series/tt1:1:2.json")
        XCTAssertEqual(AddonLink.catalogURL(manifest: base, type: "movie", id: "top films")?.absoluteString,
                       "https://a.com/cfg/catalog/movie/top%20films.json")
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
        list.add(addon("a", "A"))
        list.add(addon("b", "B"))
        XCTAssertEqual(list.items.map(\.manifest.name), ["A", "B"], "kept in the order he added them")
        list.setEnabled("a", false)
        list.add(addon("a", "A again"))
        XCTAssertEqual(list.items.map(\.manifest.name), ["A again", "B"], "adding it again refreshes it in its place, silently")
        XCTAssertEqual(list.items.first?.enabled, false, "and keeps it on or off as he left it")
        list.setEnabled("a", true)
        list.setEnabled("a", false)
        XCTAssertEqual(list.enabled.map(\.manifest.id), ["b"])
        list.setEnabled("a", true)
        XCTAssertEqual(list.enabled.map(\.manifest.id), ["a", "b"])
        list.remove("b")
        XCTAssertEqual(list.items.map(\.manifest.id), ["a"])
    }

    func testListSurvivesEncoding() throws {
        var list = AddonList()
        list.add(addon("a", "A"))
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

final class AddonResourceTests: XCTestCase {
    func testCatalogAndSubtitles() async throws {
        let manifest = #"{"id":"c","name":"Cat","version":"1","resources":["catalog","subtitles"],"types":["movie"],"catalogs":[{"type":"movie","id":"top","name":"Top"}]}"#
        let metas = #"""
        {"metas":[{"id":"tt0111161","type":"movie","name":"The Shawshank Redemption","poster":"https://img.example.com/p.jpg","releaseInfo":"1994"},
                  {"id":"tt0111161","type":"movie","name":"Duplicate"},
                  {"id":"kitsu:1","type":"movie","name":"No IMDb","poster":"ftp://bad"},
                  {"id":"","name":"No id"}, 42]}
        """#
        let subs = #"{"subtitles":[{"id":"1","url":"https://s.example.com/a.srt","lang":"ara"},{"id":"2","url":"https://s.example.com/b.srt","lang":"eng"},{"url":"nope"}]}"#
        let client = AddonClient(fetch: { req in
            let u = req.url!.absoluteString
            if u.hasSuffix("manifest.json") { return (Data(manifest.utf8), 200) }
            if u.hasSuffix("/catalog/movie/top.json") { return (Data(metas.utf8), 200) }
            if u.hasSuffix("/subtitles/movie/tt42.json") { return (Data(subs.utf8), 200) }
            return (Data(), 404)
        })
        let addon = try await client.install("example.com")
        XCTAssertFalse(addon.manifest.hasStreams)
        let list = try await client.catalog(addon, addon.manifest.rowCatalogs[0])
        XCTAssertEqual(list.map(\.name), ["The Shawshank Redemption", "No IMDb"])
        XCTAssertEqual(list.first?.imdbID, "tt0111161")
        XCTAssertEqual(list.first?.year, "1994")
        XCTAssertEqual(list.first?.poster?.absoluteString, "https://img.example.com/p.jpg")
        XCTAssertNil(list.last?.imdbID)
        XCTAssertNil(list.last?.poster)
        let found = try await client.subtitles(addon, type: "movie", id: "tt42")
        XCTAssertEqual(found.map(\.languageCode), ["ar", "en"])
        XCTAssertEqual(found.first?.addonName, "Cat")
    }

    func testInstallAsksTwiceBeforeGivingUp() async throws {
        let calls = Recorder()
        let manifest = #"{"id":"t","name":"T","version":"1","resources":["stream"],"types":["movie"]}"#
        let flaky = AddonClient(fetch: { req in
            calls.add(req.url!.absoluteString)
            if calls.all.count == 1 { return (Data(), 503) }
            return (Data(manifest.utf8), 200)
        })
        let a = try await flaky.install("example.com")
        XCTAssertEqual(a.manifest.name, "T")
        XCTAssertEqual(calls.all.count, 2)
    }
}

final class SourceBatchTests: XCTestCase {
    private func s(_ addon: String, _ n: Int, _ title: String = "1080p") -> AddonStream {
        AddonStream(url: URL(string: "https://cdn.example.com/\(addon)\(n).mkv")!, name: "", title: title, addonID: addon, addonName: addon.uppercased())
    }

    func testBatchesFollowTheAddonsThatAnsweredFirst() {
        let ranked = [s("b", 1), s("a", 1), s("b", 2), s("a", 2), s("a", 3)]
        let batches = SourceBatches.make(ranked: ranked, addonOrder: ["a", "b"], size: 2)
        XCTAssertEqual(batches.map { $0.map(\.url.lastPathComponent) }, [["a1.mkv", "a2.mkv"], ["a3.mkv"], ["b1.mkv", "b2.mkv"]])
        XCTAssertTrue(SourceBatches.make(ranked: [], addonOrder: ["a"]).isEmpty)
    }

    func testQualityLabels() {
        XCTAssertEqual(SourceBatches.qualityLabel(2160), "4K")
        XCTAssertEqual(SourceBatches.qualityLabel(1080), "1080p")
        XCTAssertEqual(SourceBatches.qualityLabel(nil), "Auto")
    }
}

final class TrackNameTests: XCTestCase {
    func testAudioNamesAreClean() {
        XCTAssertEqual(TrackName.audio("Korean DDP 5.1 ~ 4kHdHub.com - [Korean]"), "Korean 5.1")
        XCTAssertEqual(TrackName.audio("Hindi BMS AAC 2.0 256kbps ~ 4kHdHub.com"), "Hindi 2.0")
        XCTAssertEqual(TrackName.audio("English BMS AAC 2.0 256kbps ~ 4kHd..."), "English 2.0")
        XCTAssertEqual(TrackName.audio("Track 1 - [English]"), "English")
        XCTAssertEqual(TrackName.audio("English - Dolby Atmos 7.1 - [English]"), "English 7.1 Atmos")
        XCTAssertEqual(TrackName.audio("Commentary by the director - [eng]"), "English Commentary")
        XCTAssertEqual(TrackName.audio("Stereo"), "2.0")
        XCTAssertNil(TrackName.audio("Track 2"))
        XCTAssertNil(TrackName.audio("Audio 3"))
        XCTAssertEqual(TrackName.audio("Original Mix"), "Original Mix")
    }

    func testSubtitleNames() {
        XCTAssertEqual(TrackName.subtitle("Arabic - [Arabic]"), "Arabic")
        XCTAssertEqual(TrackName.subtitle("English SDH - [English]"), "English SDH")
        XCTAssertEqual(TrackName.subtitle("Forced - [eng]"), "English Forced")
        XCTAssertNil(TrackName.subtitle("Track 1"))
    }

    func testLanguageCodes() {
        XCTAssertEqual(TrackName.languageCode("ara"), "ar")
        XCTAssertEqual(TrackName.languageCode("eng"), "en")
        XCTAssertEqual(TrackName.languageCode("en"), "en")
        XCTAssertEqual(TrackName.languageCode("Arabic"), "ar")
        XCTAssertEqual(TrackName.languageCode("pt-BR"), "pt")
        XCTAssertEqual(TrackName.languageCode("pob"), "pt")
        XCTAssertNil(TrackName.languageCode(""))
        XCTAssertNil(TrackName.languageCode("xyz"))
        XCTAssertEqual(TrackName.languageName("ko"), "Korean")
    }

    func testLabelsNumberTwins() {
        let out = TrackName.labels(["English 5.1 - [English]", "English DDP 5.1 ~ site.com", "Track 3"],
                                   clean: TrackName.audio, fallback: { "Audio \($0)" })
        XCTAssertEqual(out, ["English 5.1", "English 5.1 · 2", "Audio 3"])
    }
}

final class ArtFrameTests: XCTestCase {
    /// A noisy picture, optionally inside a painted frame (light margin with a vertical gradient + a gold line).
    private func picture(w: Int, h: Int, frame: Int, line: Int = 2) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        var seed: UInt32 = 7
        for y in 0..<h {
            for x in 0..<w {
                seed = seed &* 1_103_515_245 &+ 12_345
                var v = Int((seed >> 16) % 200) + 20
                if x < frame || x >= w - frame { v = 120 + (y * 100) / h }
                else if x < frame + line || x >= w - frame - line { v = 230 }
                out[y * w + x] = UInt8(v)
            }
        }
        return out
    }

    func testFindsAPaintedSideFrame() {
        let w = 120, h = 180
        let ins = ArtFrame.insets(luma: picture(w: w, h: h, frame: 6), width: w, height: h)
        XCTAssertGreaterThanOrEqual(ins.left, 8, "the margin and the line are both cut")
        XCTAssertGreaterThanOrEqual(ins.right, 8)
        XCTAssertLessThanOrEqual(ins.left, 14)
        XCTAssertEqual(ins.top, 0)
        XCTAssertEqual(ins.bottom, 0)
    }

    func testLeavesAPlainPictureAlone() {
        let w = 120, h = 180
        XCTAssertTrue(ArtFrame.insets(luma: picture(w: w, h: h, frame: 0, line: 0), width: w, height: h).isZero)
    }

    /// QBB2-20: dark key art (a black cloak, a night sky) has calm dark edges on every side; none of them is a frame,
    /// so the picture is not zoomed into its middle.
    func testDarkEdgesAreNotAFrame() {
        let w = 120, h = 180
        var p = picture(w: w, h: h, frame: 0, line: 0)
        for y in 0..<h {
            for x in 0..<w where x < 16 || x >= w - 16 || y < 24 || y >= h - 24 {
                p[y * w + x] = UInt8(12 + (x + y) % 3)
            }
        }
        XCTAssertTrue(ArtFrame.insets(luma: p, width: w, height: h).isZero)
    }

    func testOneFlatEdgeIsNotAFrame() {
        let w = 120, h = 180
        var p = picture(w: w, h: h, frame: 0, line: 0)
        for y in 0..<h { for x in 0..<10 { p[y * w + x] = 10 } }
        let ins = ArtFrame.insets(luma: p, width: w, height: h)
        XCTAssertEqual(ins.left, 0)
        XCTAssertEqual(ins.right, 0)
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

    func testRankPutsOriginalFirstAndDubbedLast() {
        let list = [s("Movie 1080p 🇮🇹 Dubbed", 1), s("Movie 2160p", 2), s("Movie 1080p MULTI", 3),
                    s("Movie.1080p.ENG", 4), s("Movie 720p Hindi", 5)]
        XCTAssertEqual(StreamRanker.rank(list, original: "en").map(\.url.lastPathComponent), ["4.mkv", "2.mkv", "3.mkv", "1.mkv", "5.mkv"])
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

    func testFastHostsFirstAndHubCloudLast() {
        func link(_ host: String, _ title: String, _ n: Int) -> AddonStream {
            AddonStream(url: URL(string: "https://\(host)/\(n).mkv")!, name: "HdHub", title: title, addonID: "a", addonName: "A")
        }
        let list = [
            link("gpdl.hubcloud.mov", "Movie 2160p [10Gbps Download Only]", 1),
            link("x.r2.cloudflarestorage.com", "Movie 1080p [FSLv2]", 2),
            link("pixeldrain.dev", "Movie 720p [PixelDrain]", 3),
            link("y.r2.cloudflarestorage.com", "Movie 1080p [FSL]", 4),
            link("cdn.example.com", "Movie 1080p", 5)
        ]
        XCTAssertEqual(StreamRanker.hostTier(list[0]), 2)
        XCTAssertEqual(StreamRanker.hostTier(list[1]), 1)
        XCTAssertEqual(StreamRanker.hostTier(list[2]), 0)
        XCTAssertEqual(StreamRanker.hostTier(list[3]), 0)
        XCTAssertEqual(StreamRanker.rank(list, original: "en").map(\.url.lastPathComponent), ["4.mkv", "3.mkv", "2.mkv", "5.mkv", "1.mkv"])
    }

    func testHubCloudGoesLastEvenInTheOriginalLanguage() {
        let hub = AddonStream(url: URL(string: "https://hubcloud.foo/1.mkv")!, name: "", title: "Movie 1080p ENG", addonID: "a", addonName: "A")
        let other = AddonStream(url: URL(string: "https://cdn.example.com/2.mkv")!, name: "", title: "Movie 1080p MULTI", addonID: "a", addonName: "A")
        XCTAssertEqual(StreamRanker.rank([hub, other], original: "en").map(\.url.lastPathComponent), ["2.mkv", "1.mkv"])
    }

    func testExpiredPresignedLinks() {
        let url = URL(string: "https://a.r2.cloudflarestorage.com/f.mkv?X-Amz-Algorithm=AWS4&X-Amz-Date=20261203T053900Z&X-Amz-Expires=18000&X-Amz-Signature=abc")!
        // Signed 05:39:00 UTC for 5 h: good until 10:39:00 (minus a minute of margin).
        let f = ISO8601DateFormatter()
        XCTAssertFalse(LinkCheck.expired(url, now: f.date(from: "2026-12-03T10:00:00Z")!))
        XCTAssertTrue(LinkCheck.expired(url, now: f.date(from: "2026-12-03T10:38:30Z")!))
        XCTAssertTrue(LinkCheck.expired(url, now: f.date(from: "2026-12-03T11:40:00Z")!))
        XCTAssertFalse(LinkCheck.expired(URL(string: "https://pixeldrain.dev/api/file/abc?download")!))
    }

    func testProbeVerdicts() {
        XCTAssertEqual(LinkCheck.verdict(status: 206), .alive)
        XCTAssertEqual(LinkCheck.verdict(status: 200), .alive)
        XCTAssertEqual(LinkCheck.verdict(status: 403), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 404), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 400), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 500), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: nil), .unknown)
    }

    /// HubCloud "drive" links answer 200/206 with a web page: not a video, so dead before VLC ever opens them.
    func testProbeVerdictWebPageIsDead() {
        XCTAssertEqual(LinkCheck.verdict(status: 200, contentType: "text/html; charset=UTF-8"), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 206, contentType: "TEXT/HTML"), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 200, contentType: "application/json"), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: 206, contentType: "video/x-matroska"), .alive)
        XCTAssertEqual(LinkCheck.verdict(status: 206, contentType: "application/octet-stream"), .alive)
        XCTAssertEqual(LinkCheck.verdict(status: 200, contentType: nil), .alive)
        XCTAssertEqual(LinkCheck.verdict(status: 404, contentType: "text/html"), .dead)
        XCTAssertEqual(LinkCheck.verdict(status: nil, contentType: "text/html"), .unknown)
    }

    func testDebouncedBufferingIgnoresFlicker() {
        var d = Debounced(onAfter: 0.7, offAfter: 0.3)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(d.feed(true, at: t0))
        XCTAssertFalse(d.feed(false, at: t0.addingTimeInterval(0.25)), "a short blip never shows")
        XCTAssertFalse(d.feed(true, at: t0.addingTimeInterval(0.5)))
        XCTAssertFalse(d.feed(true, at: t0.addingTimeInterval(1.1)))
        XCTAssertTrue(d.feed(true, at: t0.addingTimeInterval(1.2)), "on after 0.7 s of steady buffering")
        XCTAssertTrue(d.feed(false, at: t0.addingTimeInterval(1.3)))
        XCTAssertTrue(d.feed(true, at: t0.addingTimeInterval(1.4)), "a short gap keeps it on")
        XCTAssertTrue(d.feed(false, at: t0.addingTimeInterval(1.5)))
        XCTAssertFalse(d.feed(false, at: t0.addingTimeInterval(1.85)), "off after 0.3 s of steady playing")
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

    func testHisOwnPickIsAllowedAfterReveal() {
        let lock = SourceSwitchLock()
        let t = lock.begin()
        lock.reveal(t)
        XCTAssertFalse(lock.beginSwitch(t, .languageMismatch))
        XCTAssertTrue(lock.beginSwitch(t, .userChoice), "the source he picks himself is always his call")
        XCTAssertFalse(lock.beginSwitch(t, .userChoice), "still one switch at a time")
        lock.endSwitch(t)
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
        store.save(key, position: 8, duration: 6000, at: Date(timeIntervalSince1970: 200))
        XCTAssertNil(store.resume(key), "under 10 s starts from the beginning")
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
