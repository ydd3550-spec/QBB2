import Foundation
import Network

/// A tiny local add-on served from inside the UI test runner (loopback only). It returns a test manifest and two
/// fixture links that point back to this server: one plain, one marked dubbed (the app must drop it). The video
/// path never answers, so the app stays on its preparing screen while it checks, then ends calmly.
/// No real source is ever contacted.
final class TestAddonServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "qbb2.test.addon")
    private(set) var port: UInt16 = 0
    /// Seconds before the stream list answers (so the "searching" state can be seen).
    var streamDelay: TimeInterval = 5
    private var held: [NWConnection] = []

    init?() {
        guard let l = try? NWListener(using: .tcp, on: .any) else { return nil }
        listener = l
    }

    var manifestURL: String { "http://127.0.0.1:\(port)/manifest.json" }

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
            if path.hasSuffix("/manifest.json") {
                self.send(c, 200, Self.manifest)
            } else if path.hasPrefix("/stream/") {
                self.queue.asyncAfter(deadline: .now() + self.streamDelay) {
                    self.send(c, 200, self.streams)
                }
            } else if path.hasPrefix("/video/") {
                // Never answers: the player keeps checking until its own time limit.
                self.held.append(c)
            } else {
                self.send(c, 404, "{}")
            }
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: String) {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Not Found")\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in c.cancel() })
    }

    static let manifest = #"""
    {"id":"qbb2.test.fixture","version":"1.0.0","name":"QBB2 Test","description":"Local test fixture",
     "resources":["stream"],"types":["movie","series"],"idPrefixes":["tt","tmdb:"],"catalogs":[]}
    """#

    private var streams: String {
        let base = "http://127.0.0.1:\(port)/video"
        return """
        {"streams":[
          {"name":"QBB2 Test","title":"Fixture 1080p 🇮🇹 Dubbed","url":"\(base)/dubbed.mp4"},
          {"name":"QBB2 Test","title":"Fixture 1080p ENG","url":"\(base)/original.mp4"}
        ]}
        """
    }
}
