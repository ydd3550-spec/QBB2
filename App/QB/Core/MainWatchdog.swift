import Foundation

/// QBB2-16 (diagnostic): a small background timer asks the main thread to answer every half second; when it answers
/// late, how long it was blocked is logged (and shown in the player's try log while a film is open). It finds the
/// screen hangs that freeze every button, such as coming back from the background on the preparing screen. Cheap:
/// one tiny main-thread hop every 0.5 s, only while the player is open.
final class MainWatchdog: @unchecked Sendable {
    static let shared = MainWatchdog()

    /// Called on the main thread with the blocked time in milliseconds (over 400 ms).
    var onBlocked: ((Int) -> Void)?

    private let q = DispatchQueue(label: "qb.watchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var waiting = false
    private var users = 0

    private init() {}

    func start() {
        q.async {
            self.users += 1
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.q)
            t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
            t.setEventHandler { [weak self] in self?.ping() }
            self.timer = t
            t.resume()
        }
    }

    func stop() {
        q.async {
            self.users = max(0, self.users - 1)
            guard self.users == 0 else { return }
            self.timer?.cancel()
            self.timer = nil
            self.waiting = false
        }
    }

    private func ping() {
        guard !waiting else { return }
        waiting = true
        let sent = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
            let ms = Int((ProcessInfo.processInfo.systemUptime - sent) * 1000)
            if ms > 400 {
                NSLog("[QB watchdog] main thread blocked %d ms", ms)
                self.onBlocked?(ms)
            }
            self.q.async { self.waiting = false }
        }
    }
}
