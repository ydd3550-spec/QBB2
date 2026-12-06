import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import QBKit

/// QBB2-14: debrid services (keys, account check, playing a torrent through the service). Fixture JSON shaped like
/// each service's documented answers.
final class DebridTests: XCTestCase {
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [URLRequest] = []
        func add(_ r: URLRequest) { lock.lock(); items.append(r); lock.unlock() }
        var all: [URLRequest] { lock.lock(); defer { lock.unlock() }; return items }
        var paths: [String] { all.map { "\($0.httpMethod ?? "GET") \($0.url!.path)" } }
    }

    static let sampleHash = "0123456789abcdef0123456789abcdef01234567"
    static var magnet: URL { Magnet.make(infoHash: sampleHash)! }

    func body(_ r: URLRequest) -> String { r.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }

    // MARK: magnets and files

    func testMagnetFromInfoHash() {
        let m = Magnet.make(infoHash: Self.sampleHash.uppercased(), trackers: ["udp://tracker.example.com:80/announce"])!
        XCTAssertEqual(m.scheme, "magnet")
        XCTAssertTrue(m.absoluteString.hasPrefix("magnet:?xt=urn:btih:\(Self.sampleHash)"), m.absoluteString)
        XCTAssertEqual(Magnet.infoHash(m), Self.sampleHash)
        XCTAssertTrue(LinkCheck.isMagnet(m))
        XCTAssertTrue(LinkCheck.isTorrent(m))
        XCTAssertNil(Magnet.make(infoHash: "nothex"))
        XCTAssertNotNil(Magnet.make(infoHash: String(repeating: "a", count: 32)), "base32 hash")
        XCTAssertEqual(Magnet.trackers(fromSources: ["tracker:udp://a:1/announce", "dht:\(Self.sampleHash)"]), ["udp://a:1/announce"])
    }

    func testPicksTheNamedFileThenIndexThenEpisodeThenLargestVideo() {
        let files = [
            DebridFile(id: "1", name: "/Show/Sample.mkv", size: 50, position: 0),
            DebridFile(id: "2", name: "/Show/Show.S01E01.1080p.mkv", size: 900, position: 1),
            DebridFile(id: "3", name: "/Show/Show.S01E02.1080p.mkv", size: 800, position: 2),
            DebridFile(id: "4", name: "/Show/poster.jpg", size: 5000, position: 3),
        ]
        XCTAssertEqual(DebridFiles.pick(files, fileIndex: nil, fileName: "Show.S01E02.1080p.mkv", season: nil, episode: nil)?.id, "3")
        XCTAssertEqual(DebridFiles.pick(files, fileIndex: 2, fileName: nil, season: nil, episode: nil)?.id, "3")
        XCTAssertEqual(DebridFiles.pick(files, fileIndex: 3, fileName: nil, season: nil, episode: nil)?.id, "2",
                       "fileIdx on a picture: not a video, so the largest video")
        XCTAssertEqual(DebridFiles.pick(files, fileIndex: nil, fileName: nil, season: 1, episode: 2)?.id, "3")
        XCTAssertEqual(DebridFiles.pick(files, fileIndex: nil, fileName: nil, season: nil, episode: nil)?.id, "2")
        XCTAssertNil(DebridFiles.pick([files[3]], fileIndex: nil, fileName: nil, season: nil, episode: nil))
    }

    // MARK: streams(torrents:)

    func testTorrentResultsOnlyWhenAsked() async throws {
        let manifest = #"{"id":"t","name":"Torrentio","version":"1","resources":["stream"],"types":["movie"],"idPrefixes":["tt"]}"#
        let streams = #"""
        {"streams":[
          {"name":"Torrentio\n1080p","title":"Film.2019.1080p.WEB","url":"https://cdn.example.com/a.mp4"},
          {"name":"Torrentio\n4k","title":"Film 2160p","infoHash":"\#(Self.sampleHash)","fileIdx":3,
           "sources":["tracker:udp://t.example.com:80/announce","dht:\#(Self.sampleHash)"],
           "behaviorHints":{"filename":"Film.2019.2160p.mkv","videoSize":4000000000}},
          {"name":"Bad","title":"x","infoHash":"zz"}
        ]}
        """#
        let client = AddonClient(fetch: { req in
            let u = req.url!.absoluteString
            if u.hasSuffix("manifest.json") { return (Data(manifest.utf8), 200) }
            return (Data(streams.utf8), 200)
        })
        let addon = try await client.install("example.com/x")
        let plain = try await client.streams(addon, type: "movie", id: "tt1")
        XCTAssertEqual(plain.map(\.url.absoluteString), ["https://cdn.example.com/a.mp4"])
        let all = try await client.streams(addon, type: "movie", id: "tt1", torrents: true)
        XCTAssertEqual(all.count, 2)
        let t = all[1]
        XCTAssertTrue(LinkCheck.isMagnet(t.url))
        XCTAssertEqual(t.infoHash, Self.sampleHash)
        XCTAssertEqual(t.fileIndex, 3)
        XCTAssertEqual(t.fileName, "Film.2019.2160p.mkv")
        XCTAssertEqual(t.videoSize, 4_000_000_000)
        XCTAssertEqual(t.quality, 2160)
        XCTAssertTrue(t.url.absoluteString.contains("tr=udp://t.example.com:80/announce"), t.url.absoluteString)
    }

    // MARK: account check

    func testAccountRequestsAndAnswers() {
        let rd = DebridAPI.accountRequest(.realdebrid, key: "K")
        XCTAssertEqual(rd.url?.absoluteString, "https://api.real-debrid.com/rest/1.0/user")
        XCTAssertEqual(rd.value(forHTTPHeaderField: "Authorization"), "Bearer K")
        XCTAssertEqual(DebridAPI.accountRequest(.torbox, key: "K").url?.absoluteString, "https://api.torbox.app/v1/api/user/me")
        XCTAssertEqual(DebridAPI.accountRequest(.premiumize, key: "K").url?.absoluteString, "https://www.premiumize.me/api/account/info")
        XCTAssertEqual(DebridAPI.accountRequest(.alldebrid, key: "K").url?.absoluteString, "https://api.alldebrid.com/v4/user?agent=QB")

        func p(_ s: DebridService, _ j: String, _ st: Int = 200) -> DebridCheck { DebridAPI.parseAccount(s, data: Data(j.utf8), status: st) }
        XCTAssertEqual(p(.realdebrid, #"{"id":42,"username":"yahya","type":"premium","premium":666}"#), .valid(account: "yahya", premium: true))
        XCTAssertEqual(p(.realdebrid, #"{"error":"bad_token","error_code":8}"#, 401), .invalid)
        XCTAssertEqual(p(.realdebrid, "", 503), .unreachable)
        XCTAssertEqual(p(.torbox, #"{"success":true,"error":null,"detail":"ok","data":{"id":1,"email":"y@example.com","plan":2}}"#),
                       .valid(account: "y@example.com", premium: true))
        XCTAssertEqual(p(.torbox, #"{"success":false,"error":"BAD_TOKEN","detail":"x","data":null}"#, 401), .invalid)
        XCTAssertEqual(p(.premiumize, #"{"status":"success","customer_id":"1234567","premium_until":1799999999,"limit_used":0.4}"#),
                       .valid(account: "1234567", premium: true))
        XCTAssertEqual(p(.premiumize, #"{"status":"error","message":"Not logged in."}"#), .invalid)
        XCTAssertEqual(p(.alldebrid, #"{"status":"success","data":{"user":{"username":"yahya","isPremium":true}}}"#),
                       .valid(account: "yahya", premium: true))
        XCTAssertEqual(p(.alldebrid, #"{"status":"error","error":{"code":"AUTH_BAD_APIKEY","message":"x"}}"#), .invalid)
        XCTAssertEqual(p(.alldebrid, "<html>", 502), .unreachable)
    }

    func testCheckWithoutNetworkIsUnreachable() async {
        let r = DebridResolver(fetch: { _ in throw URLError(.notConnectedToInternet) })
        let c = await r.check(.realdebrid, key: "K")
        XCTAssertEqual(c, .unreachable)
    }

    // MARK: Real-Debrid

    func testRealDebridAddSelectPollUnrestrict() async {
        let calls = Calls()
        let infos = DebridCounter()
        let r = DebridResolver(fetch: { req in
            calls.add(req)
            let path = req.url!.path
            switch (req.httpMethod ?? "GET", path) {
            case ("POST", "/rest/1.0/torrents/addMagnet"):
                return (Data(#"{"id":"ABC","uri":"https://api.real-debrid.com/rest/1.0/torrents/info/ABC"}"#.utf8), 201)
            case ("GET", "/rest/1.0/torrents/info/ABC"):
                let n = infos.next()
                if n == 0 { return (Data(#"{"id":"ABC","status":"magnet_conversion","files":[],"links":[]}"#.utf8), 200) }
                if n == 1 {
                    return (Data(#"""
                    {"id":"ABC","status":"waiting_files_selection","links":[],"files":[
                      {"id":1,"path":"/Film/sample.mkv","bytes":10,"selected":0},
                      {"id":2,"path":"/Film/Film.2019.1080p.mkv","bytes":2000,"selected":0},
                      {"id":3,"path":"/Film/Film.nfo","bytes":1,"selected":0}]}
                    """#.utf8), 200)
                }
                return (Data(#"""
                {"id":"ABC","status":"downloaded","links":["https://real-debrid.com/d/XYZ"],"files":[
                  {"id":1,"path":"/Film/sample.mkv","bytes":10,"selected":0},
                  {"id":2,"path":"/Film/Film.2019.1080p.mkv","bytes":2000,"selected":1},
                  {"id":3,"path":"/Film/Film.nfo","bytes":1,"selected":0}]}
                """#.utf8), 200)
            case ("POST", "/rest/1.0/torrents/selectFiles/ABC"):
                return (Data(), 204)
            case ("POST", "/rest/1.0/unrestrict/link"):
                return (Data(#"{"id":"U","filename":"Film.2019.1080p.mkv","download":"https://dl.real-debrid.com/abc/Film.2019.1080p.mkv"}"#.utf8), 200)
            default:
                return (Data(), 404)
            }
        }, sleep: { _ in })
        let out = await r.resolve(.realdebrid, key: "K", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(30))
        XCTAssertEqual(out, .ready(URL(string: "https://dl.real-debrid.com/abc/Film.2019.1080p.mkv")!))
        XCTAssertEqual(calls.paths, ["POST /rest/1.0/torrents/addMagnet", "GET /rest/1.0/torrents/info/ABC",
                                     "GET /rest/1.0/torrents/info/ABC", "POST /rest/1.0/torrents/selectFiles/ABC",
                                     "GET /rest/1.0/torrents/info/ABC", "POST /rest/1.0/unrestrict/link"])
        let all = calls.all
        XCTAssertTrue(body(all[0]).hasPrefix("magnet=magnet%3A%3Fxt%3Durn%3Abtih%3A\(Self.sampleHash)"), body(all[0]))
        XCTAssertEqual(body(all[3]), "files=2", "the largest video, not the sample")
        XCTAssertEqual(body(all[5]), "link=https%3A%2F%2Freal-debrid.com%2Fd%2FXYZ")
        XCTAssertEqual(all[0].value(forHTTPHeaderField: "Authorization"), "Bearer K")
    }

    func testRealDebridNotCachedIsLetGoAndDeleted() async {
        let calls = Calls()
        let clock = DebridClock()
        let r = DebridResolver(fetch: { req in
            calls.add(req)
            switch (req.httpMethod ?? "GET", req.url!.path) {
            case ("POST", "/rest/1.0/torrents/addMagnet"): return (Data(#"{"id":"Q"}"#.utf8), 201)
            case ("GET", "/rest/1.0/torrents/info/Q"):
                return (Data(#"{"id":"Q","status":"downloading","progress":3,"files":[{"id":1,"path":"/a.mkv","bytes":5,"selected":1}],"links":[]}"#.utf8), 200)
            default: return (Data(), 204)
            }
        }, sleep: { s in clock.advance(s) }, now: { clock.now })
        let out = await r.resolve(.realdebrid, key: "K", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: clock.now.addingTimeInterval(5))
        XCTAssertEqual(out, .notReady)
        XCTAssertEqual(calls.paths.last, "DELETE /rest/1.0/torrents/delete/Q")
        XCTAssertLessThanOrEqual(calls.paths.filter { $0.contains("/info/") }.count, 6)
    }

    func testRealDebridRefusedKey() async {
        let r = DebridResolver(fetch: { _ in (Data(#"{"error":"bad_token","error_code":8}"#.utf8), 401) }, sleep: { _ in })
        let out = await r.resolve(.realdebrid, key: "bad", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(10))
        guard case .failed = out else { return XCTFail("\(out)") }
    }

    func testStopAnswersAtOnce() async {
        let r = DebridResolver(fetch: { req in
            if req.url!.path.hasSuffix("addMagnet") { return (Data(#"{"id":"S"}"#.utf8), 201) }
            return (Data(#"{"id":"S","status":"queued","files":[],"links":[]}"#.utf8), 200)
        }, sleep: { _ in })
        let out = await r.resolve(.realdebrid, key: "K", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(60), stop: { true })
        XCTAssertEqual(out, .notReady)
    }

    // MARK: TorBox

    func testTorBoxCachedCreateListRequest() async {
        let calls = Calls()
        let lists = DebridCounter()
        let r = DebridResolver(fetch: { req in
            calls.add(req)
            switch req.url!.path {
            case "/v1/api/torrents/createtorrent":
                return (Data(#"{"success":true,"error":null,"detail":"Found Cached Torrent. Using Cached Torrent.","data":{"hash":"h","torrent_id":77,"auth_id":"a"}}"#.utf8), 200)
            case "/v1/api/torrents/mylist":
                if lists.next() == 0 {
                    return (Data(#"{"success":true,"data":{"id":77,"download_state":"metaDL","download_present":false,"download_finished":false,"files":[]}}"#.utf8), 200)
                }
                return (Data(#"""
                {"success":true,"error":null,"data":{"id":77,"download_state":"cached","download_present":true,"download_finished":true,"files":[
                  {"id":0,"name":"Show/Show.S02E05.720p.mkv","short_name":"Show.S02E05.720p.mkv","size":700,"mimetype":"video/x-matroska"},
                  {"id":1,"name":"Show/Show.S02E06.720p.mkv","short_name":"Show.S02E06.720p.mkv","size":710,"mimetype":"video/x-matroska"}]}}
                """#.utf8), 200)
            case "/v1/api/torrents/requestdl":
                return (Data(#"{"success":true,"error":null,"detail":"ok","data":"https://store-1.torbox.app/dl/xyz/Show.S02E05.720p.mkv"}"#.utf8), 200)
            default:
                return (Data(), 404)
            }
        }, sleep: { _ in })
        let out = await r.resolve(.torbox, key: "TK", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: 2, episode: 5, deadline: Date().addingTimeInterval(20))
        XCTAssertEqual(out, .ready(URL(string: "https://store-1.torbox.app/dl/xyz/Show.S02E05.720p.mkv")!))
        let all = calls.all
        XCTAssertEqual(all.map { $0.url!.path }, ["/v1/api/torrents/createtorrent", "/v1/api/torrents/mylist",
                                                  "/v1/api/torrents/mylist", "/v1/api/torrents/requestdl"])
        XCTAssertTrue(all[0].value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let create = body(all[0])
        XCTAssertTrue(create.contains("name=\"magnet\"\r\n\r\n\(Self.magnet.absoluteString)\r\n"), create)
        XCTAssertTrue(create.contains("name=\"add_only_if_cached\"\r\n\r\ntrue"), create)
        let q = URLComponents(url: all[3].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(q.first { $0.name == "token" }?.value, "TK")
        XCTAssertEqual(q.first { $0.name == "torrent_id" }?.value, "77")
        XCTAssertEqual(q.first { $0.name == "file_id" }?.value, "0")
    }

    func testTorBoxNotCached() async {
        let r = DebridResolver(fetch: { _ in
            (Data(#"{"success":false,"error":"DOWNLOAD_NOT_CACHED","detail":"not cached","data":null}"#.utf8), 404)
        }, sleep: { _ in })
        let out = await r.resolve(.torbox, key: "TK", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(20))
        XCTAssertEqual(out, .notReady)
    }

    // MARK: Premiumize

    func testPremiumizeDirectDownload() async {
        let calls = Calls()
        let r = DebridResolver(fetch: { req in
            calls.add(req)
            return (Data(#"""
            {"status":"success","location":"https://x/Film.mkv","filename":"Film.mkv","filesize":5,"content":[
              {"path":"Film/Film.2019.1080p.mkv","size":5000,"link":"https://pm.example.com/dl/Film.2019.1080p.mkv","stream_link":"https://pm.example.com/st/1.mp4"},
              {"path":"Film/Film.srt","size":10,"link":"https://pm.example.com/dl/Film.srt"}]}
            """#.utf8), 200)
        }, sleep: { _ in })
        let out = await r.resolve(.premiumize, key: "PK", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(20))
        XCTAssertEqual(out, .ready(URL(string: "https://pm.example.com/dl/Film.2019.1080p.mkv")!))
        XCTAssertEqual(calls.all.first?.url?.absoluteString, "https://www.premiumize.me/api/transfer/directdl")
        XCTAssertTrue(body(calls.all[0]).hasPrefix("src=magnet%3A"))

        let no = DebridResolver(fetch: { _ in (Data(#"{"status":"error","message":"content not in cache"}"#.utf8), 200) }, sleep: { _ in })
        let none = await no.resolve(.premiumize, key: "PK", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                    season: nil, episode: nil, deadline: Date().addingTimeInterval(20))
        XCTAssertEqual(none, .notReady)
    }

    // MARK: AllDebrid

    func testAllDebridUploadStatusFilesUnlock() async {
        let calls = Calls()
        let statuses = DebridCounter()
        let r = DebridResolver(fetch: { req in
            calls.add(req)
            switch req.url!.path {
            case "/v4/magnet/upload":
                return (Data(#"{"status":"success","data":{"magnets":[{"magnet":"m","hash":"h","name":"Film","size":5,"ready":false,"id":991}]}}"#.utf8), 200)
            case "/v4.1/magnet/status":
                let code = statuses.next() == 0 ? 1 : 4
                return (Data(#"{"status":"success","data":{"magnets":{"id":991,"status":"x","statusCode":\#(code)}}}"#.utf8), 200)
            case "/v4/magnet/files":
                return (Data(#"""
                {"status":"success","data":{"magnets":[{"id":"991","files":[
                  {"n":"Film","e":[{"n":"Film.2019.1080p.mkv","s":3000,"l":"https://alldebrid.com/f/AAA"},
                                   {"n":"Sample","e":[{"n":"sample.mkv","s":30,"l":"https://alldebrid.com/f/BBB"}]}]},
                  {"n":"readme.txt","s":1,"l":"https://alldebrid.com/f/CCC"}]}]}}
                """#.utf8), 200)
            case "/v4/link/unlock":
                return (Data(#"{"status":"success","data":{"link":"https://cdn.alldebrid.example/dl/Film.2019.1080p.mkv","filename":"Film.2019.1080p.mkv"}}"#.utf8), 200)
            default:
                return (Data(), 404)
            }
        }, sleep: { _ in })
        let out = await r.resolve(.alldebrid, key: "AK", magnet: Self.magnet, fileIndex: nil, fileName: nil,
                                  season: nil, episode: nil, deadline: Date().addingTimeInterval(20))
        XCTAssertEqual(out, .ready(URL(string: "https://cdn.alldebrid.example/dl/Film.2019.1080p.mkv")!))
        let all = calls.all
        XCTAssertEqual(all.map { $0.url!.path }, ["/v4/magnet/upload", "/v4.1/magnet/status", "/v4.1/magnet/status",
                                                  "/v4/magnet/files", "/v4/link/unlock"])
        XCTAssertTrue(all.allSatisfy { $0.url!.query == "agent=QB" })
        XCTAssertTrue(body(all[0]).hasPrefix("magnets%5B%5D=magnet%3A"), body(all[0]))
        XCTAssertEqual(body(all[3]), "id%5B%5D=991")
        XCTAssertEqual(body(all[4]), "link=https%3A%2F%2Falldebrid.com%2Ff%2FAAA")
    }

    func testAllDebridFileTreeFlattens() {
        let d = Data(#"{"status":"success","data":{"magnets":[{"id":1,"files":[{"n":"A","e":[{"n":"b.mkv","s":2,"l":"L1"}]},{"n":"c.mp4","s":3,"l":"L2"}]}]}}"#.utf8)
        let files = DebridAPI.adFiles(d)!
        XCTAssertEqual(files.map(\.name), ["A/b.mkv", "c.mp4"])
        XCTAssertEqual(files.map(\.position), [0, 1])
        XCTAssertEqual(files.map(\.link), ["L1", "L2"])
    }
}

final class DebridCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { n += 1; lock.unlock() }; return n }
}

final class DebridClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ s: TimeInterval) { lock.lock(); t += s; lock.unlock() }
}
