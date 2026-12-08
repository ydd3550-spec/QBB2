import XCTest
@testable import QBKit

final class ProfilesTests: XCTestCase {
    private let support = URL(fileURLWithPath: "/tmp/qb-support")

    func testDefaultBookOwnsLegacyPaths() {
        let b = ProfileBook()
        XCTAssertEqual(b.profiles.count, 1)
        XCTAssertEqual(b.active.id, ProfileBook.mainID)
        XCTAssertEqual(b.active.name, "الرئيسي")
        // The default profile reads and writes exactly where the app always did: nothing to move on update.
        XCTAssertEqual(ProfileStorage.url(.library, appSupport: support, id: "main").path, "/tmp/qb-support/library.json")
        XCTAssertEqual(ProfileStorage.url(.history, appSupport: support, id: "main").path, "/tmp/qb-support/QBB2/history.json")
        XCTAssertEqual(ProfileStorage.url(.resume, appSupport: support, id: "main").path, "/tmp/qb-support/QBB2/resume.json")
        XCTAssertEqual(ProfileStorage.url(.usage, appSupport: support, id: "main").path, "/tmp/qb-support/usage.json")
        XCTAssertEqual(ProfileStorage.url(.history, appSupport: support, id: "pab12").path, "/tmp/qb-support/QBB2/profiles/pab12/history.json")
        XCTAssertEqual(ProfileStorage.folder(appSupport: support, id: "../x").lastPathComponent, "x")
    }

    func testAddLimitRemoveActivate() {
        var b = ProfileBook()
        XCTAssertNotNil(b.add(name: "العائلة", emoji: "🏠", color: 1, kids: false, id: "p1"))
        XCTAssertNotNil(b.add(name: "الأطفال", emoji: "🦁", color: 2, kids: true, rating: .little, id: "p2"))
        XCTAssertNil(b.add(name: "   ", emoji: "x", color: 0, kids: false, id: "p9"))
        XCTAssertNil(b.add(name: "dup", emoji: "x", color: 0, kids: false, id: "p1"))
        XCTAssertNil(b.add(name: "main", emoji: "x", color: 0, kids: false, id: "main"))
        b.add(name: "3", emoji: "x", color: 0, kids: false, id: "p3")
        b.add(name: "4", emoji: "x", color: 0, kids: false, id: "p4")
        XCTAssertFalse(b.canAdd)
        XCTAssertNil(b.add(name: "5", emoji: "x", color: 0, kids: false, id: "p5"))
        XCTAssertEqual(b.profiles.count, ProfileBook.limit)
        XCTAssertTrue(b.activate("p2"))
        XCTAssertTrue(b.active.kids)
        XCTAssertFalse(b.activate("nope"))
        XCTAssertFalse(b.remove("main"))
        XCTAssertTrue(b.remove("p2"))
        XCTAssertEqual(b.activeID, "main")
    }

    func testMainNeverKidsAndNameClean() {
        var b = ProfileBook()
        var m = b.active
        m.kids = true
        m.name = "  " + String(repeating: "أ", count: 40)
        XCTAssertTrue(b.update(m))
        XCTAssertFalse(b.active.kids)
        XCTAssertEqual(b.active.name.count, ProfileBook.nameLimit)
    }

    func testBookDecodeIsLossyAndRepairs() throws {
        let json = """
        {"profiles":[{"id":"p1","name":"العائلة"},{"bad":1},{"id":"main","name":"","kids":true},{"id":"p1","name":"dup"}],
         "activeID":"ghost","askOnLaunch":true}
        """
        let b = try JSONDecoder().decode(ProfileBook.self, from: Data(json.utf8))
        XCTAssertEqual(b.profiles.map(\.id), ["main", "p1"])
        XCTAssertEqual(b.profiles[0].name, "الرئيسي")
        XCTAssertFalse(b.profiles[0].kids)
        XCTAssertEqual(b.activeID, "main")
        XCTAssertTrue(b.askOnLaunch)
        XCTAssertTrue(b.shouldAskOnLaunch)
        let again = try JSONDecoder().decode(ProfileBook.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(again, b)
        // Garbage keeps a working default.
        let g = try JSONDecoder().decode(ProfileBook.self, from: Data("{}".utf8))
        XCTAssertEqual(g.profiles.count, 1)
        XCTAssertFalse(g.shouldAskOnLaunch)
    }

    func testSettingsSwapKeepsEveryProfilesOwn() {
        let name = "qb.profiles.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        d.set("arabic", forKey: "playback.audio")
        d.set(["batman"], forKey: "recentSearches")
        // main -> kids (fresh, seeded)
        ProfileStorage.swapSettings(d, from: "main", to: "k1", seed: KidsGate.seedSettings)
        XCTAssertEqual(d.string(forKey: "playback.audio"), "arabic")
        XCTAssertEqual(d.bool(forKey: "playback.arabicDubFirst"), true)
        XCTAssertNil(d.object(forKey: "recentSearches"))
        d.set(["frozen"], forKey: "recentSearches")
        d.set("original", forKey: "playback.audio")
        // kids -> main: main's own values come back
        ProfileStorage.swapSettings(d, from: "k1", to: "main")
        XCTAssertEqual(d.stringArray(forKey: "recentSearches"), ["batman"])
        XCTAssertEqual(d.string(forKey: "playback.audio"), "arabic")
        XCTAssertNil(d.object(forKey: "playback.arabicDubFirst"))
        // main -> kids again: the kids' own changes are back (not the seed)
        ProfileStorage.swapSettings(d, from: "main", to: "k1", seed: KidsGate.seedSettings)
        XCTAssertEqual(d.stringArray(forKey: "recentSearches"), ["frozen"])
        XCTAssertEqual(d.string(forKey: "playback.audio"), "original")
        ProfileStorage.swapSettings(d, from: "k1", to: "main")
        ProfileStorage.forgetSettings(d, id: "k1")
        XCTAssertNil(d.object(forKey: ProfileStorage.stashKey("recentSearches", id: "k1")))
        XCTAssertEqual(d.stringArray(forKey: "recentSearches"), ["batman"])
    }

    func testResumeRepointKeepsBothFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qb-resume-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.json"), b = dir.appendingPathComponent("p/b.json")
        let store = ResumeStore(file: a)
        let k = PlaybackKey(tmdbID: 1, kind: .movie, season: nil, episode: nil)
        store.save(k, position: 600, duration: 6000)
        store.repoint(to: b)
        XCTAssertNil(store.resume(k))
        store.save(k, position: 1200, duration: 6000)
        store.flush()
        store.repoint(to: a)
        XCTAssertEqual(store.resume(k), 600)
        store.repoint(to: b)
        XCTAssertEqual(store.resume(k), 1200)
    }

    func testKidsGate() {
        func item(_ g: [Int], lang: String = "en") -> MediaItem {
            MediaItem(tmdbID: 1, kind: .movie, title: "t", genreIDs: g, originalLanguage: lang)
        }
        XCTAssertTrue(KidsGate.allowsByGenre(item([16, 10751])))
        XCTAssertTrue(KidsGate.allowsByGenre(item([16, 35])))
        XCTAssertTrue(KidsGate.allowsByGenre(item([10762])))
        XCTAssertFalse(KidsGate.allowsByGenre(item([16, 28, 878])))     // adult anime
        XCTAssertFalse(KidsGate.allowsByGenre(item([10751, 27])))       // family horror: never
        XCTAssertFalse(KidsGate.allowsByGenre(item([35])))
        XCTAssertFalse(KidsGate.allowsByGenre(item([])))
        let rows = KidsGate.rows(.little)
        XCTAssertLessThanOrEqual(rows.count, 4)
        XCTAssertEqual(rows.first?.query["with_original_language"], "ar")
        for r in rows { XCTAssertEqual(r.query["include_adult"], "false") }
        XCTAssertEqual(rows.first { $0.id == "kids.cartoon" }?.query["certification.lte"], "G")
        XCTAssertEqual(KidsGate.rows(.preteen).first { $0.id == "kids.family" }?.query["certification.lte"], "PG-13")
        let sorted = KidsGate.arabicFirst([item([16], lang: "en"), item([16], lang: "ar")])
        XCTAssertEqual(sorted.first?.originalLanguage, "ar")
    }

    func testParentPIN() {
        XCTAssertTrue(ParentPIN.isValid("0427"))
        XCTAssertFalse(ParentPIN.isValid("123"))
        XCTAssertFalse(ParentPIN.isValid("12a4"))
        XCTAssertFalse(ParentPIN.isValid("١٢٣٤"))
        XCTAssertEqual(ParentPIN.typed("1a2b3c4d5"), "1234")
        var p = ParentPIN()
        let t0 = Date(timeIntervalSince1970: 1000)
        for _ in 0..<4 { p.record(success: false, at: t0) }
        XCTAssertFalse(p.locked(at: t0))
        p.record(success: false, at: t0)
        XCTAssertTrue(p.locked(at: t0.addingTimeInterval(10)))
        XCTAssertEqual(p.secondsLeft(at: t0.addingTimeInterval(10)), 20)
        XCTAssertFalse(p.locked(at: t0.addingTimeInterval(31)))
        p.record(success: true)
        XCTAssertEqual(p.failures, 0)
    }
}
