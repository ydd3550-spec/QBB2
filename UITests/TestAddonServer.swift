import Foundation
import Network

/// A tiny local add-on served from inside the UI test runner (loopback only). No real source is ever contacted.
/// - /manifest.json: a stream + subtitles add-on. Its links point back here: with `playable` off they never answer
///   (the app tries each one quietly, then shows its failure screen); with `playable` on one of them is a short local
///   test film (fixture.mkv, 10 minutes since QBB2-9 so it never ends in the middle of a step: three audio tracks named like real releases, "Hindi BMS AAC 2.0 256kbps ~ site.com").
///   Its subtitles are two small local files (Arabic, English).
/// - /cat/manifest.json: a catalog-only add-on (like Cinemeta): one list of three real IMDb titles with local posters.
final class TestAddonServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "qbb2.test.addon")
    private(set) var port: UInt16 = 0
    /// Seconds before the stream list answers (so the "searching" state can be seen).
    var streamDelay: TimeInterval = 3
    /// What the stream list holds.
    enum Mode {
        /// Every link hangs (nothing plays).
        case hang
        /// The first link is the local test film; the second hangs.
        case film
        /// Only the test film, but every answer waits 2 s before its first byte (like PixelDrain on a phone).
        case slow
        /// A link that answers 200 with a web page (like HubCloud "drive"), ranked first, then the test film.
        case htmlFirst
        /// A dead link (404), then the slow test film, which answers 404 too while `slowBlocked` is on.
        case manualSlow
    }
    var mode: Mode = .hang
    /// Kept for the older steps: on = `.film`, off = `.hang`.
    var playable: Bool {
        get { mode == .film }
        set { mode = newValue ? .film : .hang }
    }
    /// While on, the gated slow film answers 404 (so the automatic tries end on the failure screen).
    var slowBlocked = true
    /// How many requests reached the web-page link (the quick check makes one; VLC opening it would make more).
    private(set) var htmlHits = 0
    /// How many requests reached the slow film.
    private(set) var slowHits = 0
    private var held: [NWConnection] = []
    private let film: Data
    private let posters: [Data]

    init?() {
        guard let l = try? NWListener(using: .tcp, on: .any) else { return nil }
        listener = l
        let bundle = Bundle(for: TestAddonServer.self)
        film = bundle.url(forResource: "fixture", withExtension: "mkv").flatMap { try? Data(contentsOf: $0) } ?? Data()
        posters = (1...3).map { i in
            bundle.url(forResource: "poster\(i)", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) } ?? Data()
        }
    }

    var manifestURL: String { "http://127.0.0.1:\(port)/manifest.json" }
    var catalogManifestURL: String { "http://127.0.0.1:\(port)/cat/manifest.json" }
    var hasFilm: Bool { !film.isEmpty }

    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in self?.handle(c) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 10)
        port = listener.port?.rawValue ?? 0
        return port != 0
    }

    func stop() {
        listener.cancel()
        queue.sync {
            for c in held { c.cancel() }
            held = []
        }
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else { return }
            let head = String(decoding: data ?? Data(), as: UTF8.self)
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            if path == "/cat/manifest.json" {
                self.send(c, 200, Data(Self.catalogManifest.utf8))
            } else if path.hasPrefix("/cat/catalog/") {
                self.send(c, 200, Data(self.metas.utf8))
            } else if path.hasPrefix("/cat/poster/") {
                let n = Int(path.filter(\.isNumber)) ?? 1
                self.send(c, 200, self.posters[max(0, min(2, n - 1))], type: "image/jpeg")
            } else if path.hasSuffix("/manifest.json") {
                self.send(c, 200, Data(Self.manifest.utf8))
            } else if path.hasPrefix("/stream/") {
                self.queue.asyncAfter(deadline: .now() + self.streamDelay) {
                    self.send(c, 200, Data(self.streams.utf8))
                }
            } else if path.hasPrefix("/subtitles/") {
                self.send(c, 200, Data(self.subtitles.utf8))
            } else if path.hasPrefix("/subs/") {
                self.send(c, 200, Data((path.contains("ar") ? Self.arabicSRT : Self.englishSRT).utf8), type: "text/plain; charset=utf-8")
            } else if path.hasPrefix("/video/film.mkv") {
                self.sendFilm(c, head: head)
            } else if path.hasPrefix("/video/slow/") {
                self.slowHits += 1
                if path.contains("/gate/") && self.slowBlocked {
                    self.send(c, 404, Data("{}".utf8))
                } else {
                    self.queue.asyncAfter(deadline: .now() + 2) { self.sendFilm(c, head: head) }
                }
            } else if path.hasPrefix("/video/page/") {
                self.htmlHits += 1
                self.send(c, 200, Data("<!doctype html><html><body>Download page</body></html>".utf8), type: "text/html; charset=UTF-8")
            } else if path.hasPrefix("/video/gone/") {
                self.send(c, 404, Data("{}".utf8))
            } else if path.hasPrefix("/video/") {
                // Never answers: the player keeps checking until its own time limit.
                self.held.append(c)
            } else {
                self.send(c, 404, Data("{}".utf8))
            }
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: Data, type: String = "application/json") {
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Not Found")\r\nContent-Type: \(type)\r\n"
            + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    /// The test film, with byte ranges (VLC reads the end of the file first).
    private func sendFilm(_ c: NWConnection, head: String) {
        let total = film.count
        var start = 0, end = total - 1
        var partial = false
        for line in head.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("range:") {
            let spec = line.split(separator: "=").dropFirst().first.map(String.init) ?? ""
            let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 {
                if let s = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                    start = s
                    if let e = Int(parts[1].trimmingCharacters(in: .whitespaces)) { end = min(e, total - 1) }
                } else if let suffix = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                    start = max(0, total - suffix)
                }
                partial = true
            }
        }
        guard total > 0, start <= end, start < total else {
            let h = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let body = film.subdata(in: start..<(end + 1))
        var h = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        h += "Content-Type: video/x-matroska\r\nAccept-Ranges: bytes\r\nContent-Length: \(body.count)\r\n"
        if partial { h += "Content-Range: bytes \(start)-\(end)/\(total)\r\n" }
        h += "Connection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    static let manifest = #"""
    {"id":"qbb2.test.fixture","version":"1.0.0","name":"QBB2 Test","description":"Local test fixture",
     "resources":["stream",{"name":"subtitles","types":["movie","series"],"idPrefixes":["tt"]}],
     "types":["movie","series"],"idPrefixes":["tt","tmdb:"],"catalogs":[]}
    """#

    static let catalogManifest = #"""
    {"id":"qbb2.test.catalog","version":"3.0.0","name":"QBB2 Lists","description":"Local catalog fixture (like Cinemeta)",
     "resources":["catalog","meta"],"types":["movie","series"],"idPrefixes":["tt"],
     "catalogs":[{"type":"movie","id":"top","name":"Popular","extra":[{"name":"search"},{"name":"skip"}]},
                 {"type":"movie","id":"search","name":"Search","extraRequired":["search"]}]}
    """#

    private var metas: String {
        let b = "http://127.0.0.1:\(port)/cat/poster"
        return """
        {"metas":[
          {"id":"tt0111161","type":"movie","name":"The Shawshank Redemption","poster":"\(b)/1.jpg","releaseInfo":"1994"},
          {"id":"tt0068646","type":"movie","name":"The Godfather","poster":"\(b)/2.jpg","releaseInfo":"1972"},
          {"id":"tt0468569","type":"movie","name":"The Dark Knight","poster":"\(b)/3.jpg","releaseInfo":"2008"}
        ]}
        """
    }

    private var streams: String {
        let base = "http://127.0.0.1:\(port)/video"
        switch mode {
        case .film:
            return """
            {"streams":[
              {"name":"QBB2 Test","title":"Fixture 1080p","url":"\(base)/film.mkv"},
              {"name":"QBB2 Test","title":"Fixture 720p","url":"\(base)/hang-720.mp4"}
            ]}
            """
        case .slow:
            return """
            {"streams":[
              {"name":"QBB2 Test","title":"Fixture 1080p slow","url":"\(base)/slow/film.mkv"}
            ]}
            """
        case .htmlFirst:
            // Same quality; the page link says PixelDrain so the ranking puts it first.
            return """
            {"streams":[
              {"name":"QBB2 Test","title":"Fixture 1080p PixelDrain","url":"\(base)/page/movie.mkv"},
              {"name":"QBB2 Test","title":"Fixture 1080p","url":"\(base)/film.mkv"}
            ]}
            """
        case .manualSlow:
            return """
            {"streams":[
              {"name":"QBB2 Test","title":"Fixture 1080p","url":"\(base)/gone/one.mkv"},
              {"name":"QBB2 Test","title":"Fixture 720p slow","url":"\(base)/slow/gate/film.mkv"}
            ]}
            """
        case .hang:
            break
        }
        return """
        {"streams":[
          {"name":"QBB2 Test","title":"Fixture 1080p 🇮🇹 Dubbed","url":"\(base)/dubbed.mp4"},
          {"name":"QBB2 Test","title":"Fixture 1080p","url":"\(base)/original.mp4"},
          {"name":"QBB2 Test","title":"Fixture 720p","url":"\(base)/original-720.mp4"}
        ]}
        """
    }

    private var subtitles: String {
        let b = "http://127.0.0.1:\(port)/subs"
        return """
        {"subtitles":[{"id":"en1","url":"\(b)/en.srt","lang":"eng"},{"id":"ar1","url":"\(b)/ar.srt","lang":"ara"}]}
        """
    }

    static let arabicSRT = "1\n00:00:00,500 --> 00:10:00,000\nترجمة تجريبية\n"
    static let englishSRT = "1\n00:00:00,500 --> 00:10:00,000\nTest subtitle\n"
}
