import XCTest
@testable import QBKit

// QBB2-10 item 33: قائمتك (favorites) stays reliable.
final class WatchlistTests: XCTestCase {
    private let film = MediaItem(tmdbID: 1, kind: .movie, title: "A")
    private let show = MediaItem(tmdbID: 2, kind: .tv, title: "B")

    func testToggleAddsOnTopAndRemoves() {
        var w = Watchlist()
        XCTAssertTrue(w.toggle(film))
        XCTAssertTrue(w.toggle(show))
        XCTAssertEqual(w.items.map(\.id), ["tv-2", "movie-1"])
        XCTAssertFalse(w.toggle(film))
        XCTAssertEqual(w.items.map(\.id), ["tv-2"])
        XCTAssertFalse(w.contains(film))
    }

    func testSameIdOnceEvenWithAnotherTitle() {
        var w = Watchlist(items: [film, film.renamed("Other")])
        XCTAssertEqual(w.items.count, 1)
        w.add(film.renamed("Again"))
        XCTAssertEqual(w.items.count, 1)
        XCTAssertTrue(w.contains(film.renamed("x")))
    }

    func testShownKeepsEverySavedTitleAndFiltersByKind() {
        let w = Watchlist(items: [film, show])
        XCTAssertEqual(w.shown(kind: nil).count, 2, "titles he is watching still show in قائمتك")
        XCTAssertEqual(w.shown(kind: .movie).map(\.id), ["movie-1"])
        XCTAssertEqual(w.shown(kind: .tv).map(\.id), ["tv-2"])
    }

    func testRoundTrip() {
        let w = Watchlist(items: [film, show])
        XCTAssertEqual(Watchlist.decode(w.encoded()), w)
    }

    func testBrokenEntryDoesNotEmptyTheList() throws {
        let good = String(data: Watchlist(items: [film, show]).encoded(), encoding: .utf8)!
        let mixed = good.replacingOccurrences(of: "[{", with: "[{\"broken\":true},{")
        let w = try XCTUnwrap(Watchlist.decode(Data(mixed.utf8)))
        XCTAssertEqual(w.items.map(\.id), ["movie-1", "tv-2"])
    }

    func testNotAListIsNil() {
        XCTAssertNil(Watchlist.decode(Data("{oops".utf8)))
    }

    func testQuickWritesLandInOrder() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wl-\(UUID().uuidString).json")
        let writer = OrderedFileWriter(url: url)
        var w = Watchlist()
        for i in 0..<50 {
            w.toggle(MediaItem(tmdbID: i % 3, kind: .movie, title: "\(i)"))
            writer.write(w.encoded())
        }
        writer.flush()
        let saved = try XCTUnwrap(Watchlist.decode(Data(contentsOf: url)))
        XCTAssertEqual(saved.items.map(\.id), w.items.map(\.id))
        try? FileManager.default.removeItem(at: url)
    }

    /// Audit fix 3: values handed over unencoded land in order too, the newest one last, and flush waits for it.
    func testEncodingWritesLandInOrderAndFlush() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString).json")
        let writer = OrderedFileWriter(url: url)
        for i in 0..<40 {
            writer.write(encoding: [i, i + 1])
        }
        writer.flush()
        let saved = try JSONDecoder().decode([Int].self, from: Data(contentsOf: url))
        XCTAssertEqual(saved, [39, 40])
        try? FileManager.default.removeItem(at: url)
    }
}

final class SuggestedAddonsTests: XCTestCase {
    func testOnlyListsAndSubtitlesAndBothBuiltIn() {
        XCTAssertEqual(SuggestedAddons.builtIns.map(\.name), ["Cinemeta", "OpenSubtitles v3"])
        XCTAssertTrue(SuggestedAddons.all.allSatisfy { $0.gives == "lists" || $0.gives == "subtitles" })
    }

    func testInstalledIsHiddenFromMissing() throws {
        let m = try JSONDecoder().decode(AddonManifest.self, from: Data(#"{"id":"com.linvo.cinemeta","name":"Cinemeta","description":"x","version":"3","resources":["catalog"],"types":["movie"]}"#.utf8))
        let a = InstalledAddon(manifestURL: URL(string: "https://v3-cinemeta.strem.io/manifest.json")!, manifest: m)
        XCTAssertEqual(SuggestedAddons.missing(in: [a]).map(\.name), ["OpenSubtitles v3"])
        XCTAssertEqual(SuggestedAddons.missing(in: []).count, 2)
    }
}

final class AudioLanguageExtraTests: XCTestCase {
    func testCantoneseCodeMatchesChineseTrackAndHangulWordIsKorean() {
        XCTAssertEqual(AudioTrackPicker.pick(names: ["Track 1 - [English]", "Track 2 - [Chinese]"], ids: [1, 2], original: "cn"), .pick(2))
        XCTAssertTrue(LanguageTags.read("Film 1080p 한국어").languages.contains("ko"))
    }
}

final class ArabicDubFirstTests: XCTestCase {
    private func s(_ title: String, _ n: Int) -> AddonStream {
        AddonStream(url: URL(string: "https://cdn.example.com/\(n).mkv")!, name: "", title: title, addonID: "a", addonName: "A")
    }

    func testOffKeepsOriginalFirst() {
        let rows = SourceList.rows([s("Film 1080p Arabic Dubbed مدبلج", 1), s("Film 1080p English", 2)], original: "en")
        let ordered = ArabicDubFirst.order(rows, on: false)
        XCTAssertEqual(ordered.map(\.stream.url), rows.map(\.stream.url))
        XCTAssertEqual(ordered.first?.languages, ["en"], "original language first when off")
        XCTAssertEqual(ArabicDubFirst.preference(.original, on: false), .original)
    }

    func testOnPutsArabicDubFirst() {
        let rows = SourceList.rows([s("Film 1080p English", 2), s("Film 1080p Arabic Dubbed مدبلج", 1)], original: "en")
        let ordered = ArabicDubFirst.order(rows, on: true)
        XCTAssertTrue(ordered.first?.languages.contains("ar") ?? false)
        XCTAssertEqual(ordered.count, rows.count)
        XCTAssertEqual(ArabicDubFirst.preference(.original, on: true), .arabic)
    }

    func testOnWithNoArabicFallsBackToUsualOrder() {
        let rows = SourceList.rows([s("Film 1080p English", 2), s("Film 720p Türkçe Dublaj", 1)], original: "en")
        XCTAssertEqual(ArabicDubFirst.order(rows, on: true).map(\.stream.url), rows.map(\.stream.url))
    }

    func testArabicTrackInsideFileIsPickedWhenOn() {
        let names = ["Track 1 - [English]", "Track 2 - [Arabic]"]
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: [1, 2], original: "en",
                                             preferred: ArabicDubFirst.preference(.original, on: true)), .pick(2))
        XCTAssertEqual(AudioTrackPicker.pick(names: names, ids: [1, 2], original: "en",
                                             preferred: ArabicDubFirst.preference(.original, on: false)), .pick(1))
    }
}
