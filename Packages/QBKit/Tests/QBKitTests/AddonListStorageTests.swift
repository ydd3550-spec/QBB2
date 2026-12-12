import XCTest
@testable import QBKit

/// Audit fix 4: the add-on list moves from UserDefaults to a protected file once, and stays there.
final class AddonListStorageTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private let suite = "qb.tests.addons.\(UUID().uuidString)"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("addons-\(UUID().uuidString)")
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suite)
    }

    private func sample() throws -> AddonList {
        let json = #"{"id":"org.example.debrid","name":"Example","description":"x","version":"1","resources":["stream"],"types":["movie"]}"#
        let m = try JSONDecoder().decode(AddonManifest.self, from: Data(json.utf8))
        let url = try XCTUnwrap(URL(string: "https://example.org/SECRETKEY123/manifest.json"))
        var list = AddonList()
        list.add(InstalledAddon(manifestURL: url, manifest: m))
        return list
    }

    func testOldUserDefaultsCopyMovesToTheFileOnce() throws {
        let list = try sample()
        defaults.set(try JSONEncoder().encode(list), forKey: AddonListStorage.legacyKey)
        let storage = AddonListStorage(file: AddonListStorage.appFile(appSupport: dir), defaults: defaults)

        let first = storage.load()
        XCTAssertEqual(first.origin, .migrated)
        XCTAssertEqual(first.list, list)
        XCTAssertNil(defaults.data(forKey: AddonListStorage.legacyKey), "the secret-bearing copy leaves UserDefaults")
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.file.path))

        let second = storage.load()
        XCTAssertEqual(second.origin, .file)
        XCTAssertEqual(second.list, list)
    }

    func testNothingSavedIsEmpty() {
        let storage = AddonListStorage(file: AddonListStorage.appFile(appSupport: dir), defaults: defaults)
        let read = storage.load()
        XCTAssertEqual(read.origin, .empty)
        XCTAssertTrue(read.list.isEmpty)
    }

    func testSaveThenLoadAndClear() throws {
        let storage = AddonListStorage(file: AddonListStorage.appFile(appSupport: dir), defaults: defaults)
        let list = try sample()
        try storage.save(list)
        XCTAssertEqual(storage.load().list, list)
        XCTAssertNil(defaults.data(forKey: AddonListStorage.legacyKey))
        storage.clear()
        XCTAssertEqual(storage.load().origin, .empty)
    }

    func testTheFileWinsOverALeftoverOldCopy() throws {
        let storage = AddonListStorage(file: AddonListStorage.appFile(appSupport: dir), defaults: defaults)
        let list = try sample()
        try storage.save(list)
        defaults.set(try JSONEncoder().encode(AddonList()), forKey: AddonListStorage.legacyKey)
        XCTAssertEqual(storage.load().list, list)
    }
}
