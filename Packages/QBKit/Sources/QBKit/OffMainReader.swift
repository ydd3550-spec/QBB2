import Foundation

/// QBB2-11 item 1 (the crash): reads a value from something that can block (libVLC) on its own queue and hands the
/// result to `deliverOn` (the main queue in the app). The caller never waits: while one read is still running (VLC
/// holding its lock while it waits for the main thread to build the picture), new requests are skipped instead of
/// queued, so nothing piles up and the main thread stays free. After `cancel()` (the player closed) nothing more is
/// read or delivered.
public final class OffMainReader<Value>: @unchecked Sendable {
    private let queue: DispatchQueue
    private let deliver: DispatchQueue
    private let lock = NSLock()
    private var running = false
    private var cancelled = false

    public init(label: String, deliverOn: DispatchQueue = .main) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        deliver = deliverOn
    }

    /// A read is still running.
    public var isBusy: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Starts one read unless one is still running or the reader was cancelled. Returns false when skipped.
    @discardableResult
    public func request(_ read: @escaping @Sendable () -> Value, then: @escaping @Sendable (Value) -> Void) -> Bool {
        lock.lock()
        guard !running, !cancelled else { lock.unlock(); return false }
        running = true
        lock.unlock()
        let box = Box(read: read, then: then)
        queue.async { [self] in
            let value = box.read()
            lock.lock()
            running = false
            let stop = cancelled
            lock.unlock()
            guard !stop else { return }
            let out = Box2(value: value, then: box.then)
            deliver.async { [self] in
                guard !isCancelled else { return }
                out.then(out.value)
            }
        }
        return true
    }

    /// Nothing more is read or delivered (a read already inside VLC finishes on its own queue, unseen).
    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private final class Box: @unchecked Sendable {
        let read: () -> Value
        let then: (Value) -> Void
        init(read: @escaping () -> Value, then: @escaping (Value) -> Void) { self.read = read; self.then = then }
    }

    private final class Box2: @unchecked Sendable {
        let value: Value
        let then: (Value) -> Void
        init(value: Value, then: @escaping (Value) -> Void) { self.value = value; self.then = then }
    }
}
