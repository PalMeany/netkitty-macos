import Foundation

/// A bounded queue between the Rust thread that delivers terminal output and the main actor
/// that feeds SwiftTerm.
///
/// `push` blocks while the queue is full. That is the backpressure: the core's output queue
/// fills behind the blocked delegate, its reader stops pulling from the channel, and the
/// SSH window closes on the server. So `yes` slows to what the UI can parse, instead of
/// growing memory without bound.
///
/// It blocks a core worker thread, but only for as long as one drain takes, and `close`
/// releases it at once. Nothing on the drain side waits on the core.
final class TerminalOutputQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var chunks: [[UInt8]] = []
    private var head = 0
    private var headOffset = 0
    private var queuedBytes = 0
    private var closed = false
    private let capacity: Int

    /// The most ever queued, so that tests can prove the bound.
    private(set) var peakBytes = 0

    init(capacity: Int = 1 << 20) {
        self.capacity = capacity
    }

    /// Returns false when the queue was closed and the bytes were dropped. Blocks while
    /// full. A single chunk larger than the capacity is let through once the queue is
    /// empty, so that it can never wait forever.
    @discardableResult
    func push(_ bytes: [UInt8]) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while !closed, queuedBytes > 0, queuedBytes + bytes.count > capacity {
            condition.wait()
        }
        guard !closed else { return false }
        chunks.append(bytes)
        queuedBytes += bytes.count
        peakBytes = max(peakBytes, queuedBytes)
        return true
    }

    /// Takes up to `limit` bytes in order, splitting a chunk if it has to.
    func pop(limit: Int) -> [UInt8] {
        condition.lock()
        defer { condition.unlock() }
        var output: [UInt8] = []
        while head < chunks.count, output.count < limit {
            let chunk = chunks[head]
            let take = min(chunk.count - headOffset, limit - output.count)
            output.append(contentsOf: chunk[headOffset..<(headOffset + take)])
            headOffset += take
            if headOffset == chunk.count {
                head += 1
                headOffset = 0
            }
        }
        if head == chunks.count {
            chunks.removeAll(keepingCapacity: true)
            head = 0
        } else if head > 64 {
            chunks.removeFirst(head)
            head = 0
        }
        queuedBytes -= output.count
        condition.broadcast()
        return output
    }

    var isEmpty: Bool {
        condition.lock()
        defer { condition.unlock() }
        return queuedBytes == 0
    }

    /// Releases a blocked `push`, and makes every later one a no-op.
    func close() {
        condition.lock()
        closed = true
        chunks.removeAll()
        head = 0
        headOffset = 0
        queuedBytes = 0
        condition.broadcast()
        condition.unlock()
    }
}

/// The `TerminalDelegate`: takes output on a core thread and feeds it on the main actor,
/// a slice at a time, handing the main thread back between slices so that the UI keeps
/// responding however fast output arrives. Output is fully delivered before the close.
final class TerminalOutputPump: TerminalDelegate, @unchecked Sendable {
    /// One parser batch. Small enough to be well under a frame.
    static let sliceBytes = 16 * 1024
    /// How long one main-thread turn may spend parsing.
    static let turnSeconds: TimeInterval = 0.006

    private let queue: TerminalOutputQueue
    private let lock = NSLock()
    private var scheduled = false
    private var pendingClose: (status: UInt32?, delivered: Bool)?
    private let feed: @MainActor ([UInt8]) -> Void
    private let closed: @MainActor (UInt32?) -> Void

    init(
        queue: TerminalOutputQueue = TerminalOutputQueue(),
        feed: @escaping @MainActor ([UInt8]) -> Void,
        closed: @escaping @MainActor (UInt32?) -> Void
    ) {
        self.queue = queue
        self.feed = feed
        self.closed = closed
    }

    func onOutput(bytes: Data) {
        // The scheduling comes first: if the queue is full, push blocks until a drain.
        schedule()
        if queue.push([UInt8](bytes)) {
            schedule()
        }
    }

    func onClosed(exitStatus: UInt32?) {
        lock.lock()
        pendingClose = (exitStatus, false)
        lock.unlock()
        schedule()
    }

    /// The view has gone. Whatever is queued is dropped and the core is released.
    func stop() {
        queue.close()
    }

    private func schedule() {
        lock.lock()
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        guard shouldSchedule else { return }
        // Each turn goes back through the main queue, so events run between turns.
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { drain() }
        }
    }

    @MainActor
    private func drain() {
        let deadline = Date().addingTimeInterval(Self.turnSeconds)
        repeat {
            let bytes = queue.pop(limit: Self.sliceBytes)
            if bytes.isEmpty { break }
            feed(bytes)
        } while Date() < deadline

        lock.lock()
        scheduled = false
        let more = !queue.isEmpty
        var finish: UInt32??
        if !more, let close = pendingClose, !close.delivered {
            pendingClose = (close.status, true)
            finish = .some(close.status)
        }
        lock.unlock()

        if more {
            schedule()
        } else if let finish {
            closed(finish)
        }
    }
}
