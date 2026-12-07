import Foundation

/// QBB2-12 (the crash while watching): the stream cache kept the player's waiting reads as `(offset, closure)` pairs
/// and, on every piece of data that arrived, took each unanswered closure out of the list and put it back. Each
/// put-back wrapped the closure once more, so a read that waited for minutes became thousands of wrappers inside each
/// other; when the film closed (or the source changed) freeing that chain ran out of the cache thread's stack and iOS
/// closed the app ("Thread stack size exceeded due to excessive recursion" in CachedStream.closeNow).
///
/// Here every waiter sits in its own box: the closure is stored once and never taken out and put back, so nothing is
/// ever wrapped again. Waiters whose reader is gone (`alive` false: the player closed that connection) are dropped
/// instead of piling up. Not thread safe: used on one queue (the cache's).
public final class WaitList {
    public final class Waiter {
        public let offset: Int64
        fileprivate let alive: () -> Bool
        fileprivate let run: () -> Void

        fileprivate init(offset: Int64, alive: @escaping () -> Bool, run: @escaping () -> Void) {
            self.offset = offset
            self.alive = alive
            self.run = run
        }
    }

    private var items: [Waiter] = []

    public init() {}

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }
    /// QBB2-19: the offsets the waiting reads wait for (their pieces must not be stopped).
    public var offsets: [Int64] { items.map(\.offset) }

    public func add(offset: Int64, alive: @escaping () -> Bool = { true }, run: @escaping () -> Void) {
        items.append(Waiter(offset: offset, alive: alive, run: run))
    }

    /// Runs every waiter whose bytes are ready, drops the ones whose reader is gone, and keeps the rest exactly as
    /// they are (same boxes). A waiter that runs may add a new waiter: it lands in the list for the next wake.
    public func wake(ready: (Int64) -> Bool) {
        guard !items.isEmpty else { return }
        var due: [Waiter] = []
        var keep: [Waiter] = []
        keep.reserveCapacity(items.count)
        for w in items {
            guard w.alive() else { continue }
            if ready(w.offset) { due.append(w) } else { keep.append(w) }
        }
        items = keep
        for w in due { w.run() }
    }

    /// Runs every waiter once and empties the list (the film closed or failed: each reader sees that and stops).
    public func runAll() {
        let list = items
        items = []
        for w in list { w.run() }
    }

    /// Empties the list without running anything.
    public func removeAll() { items = [] }
}
