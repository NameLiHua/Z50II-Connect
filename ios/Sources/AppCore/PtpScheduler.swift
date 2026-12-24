import Foundation
import PTPCore

/// Single-worker priority scheduler serialising every PTP command against one camera connection.
/// Mirrors Android `PtpScheduler.kt`: lower priority number runs first, FIFO within the same priority.
/// `submit` returns a `ScheduledJob` that callers may `cancel()` (queued job is skipped with an error).
public final class PtpScheduler {
    public static let priorityTransfer = 0
    public static let priorityVisibleThumb = 1
    public static let priorityPreview = 2
    public static let priorityIndex = 3
    public static let priorityProtection = 4
    public static let priorityLivePoll = 2

    private let condition = NSCondition()
    private var queue: [JobBox] = []
    private var seq: Int64 = 0
    private var workerStarted = false
    private var stopped = false
    private let clientProvider: () -> PtpIpClient?

    public init(clientProvider: @escaping () -> PtpIpClient?) {
        self.clientProvider = clientProvider
    }

    deinit {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    /// Queues `action`. The returned job's `wait()` blocks until the action ran (or failed).
    public func submit<T>(priority: Int, _ action: @escaping (PtpIpClient) throws -> T) -> ScheduledJob<T> {
        let job = ScheduledJob<T>()
        condition.lock()
        seq += 1
        let box = JobBox(
            priority: priority,
            seq: seq,
            isCancelled: { job.isCancelled },
            run: { [clientProvider] in
                guard let client = clientProvider(), !client.isClosed else {
                    job.deliver(.failure(PtpIOError("相机未连接")))
                    return
                }
                job.deliver(Result { try action(client) })
            },
            fail: { error in job.deliver(.failure(error)) }
        )
        queue.append(box)
        ensureWorkerLocked()
        condition.broadcast()
        condition.unlock()
        return job
    }

    private func ensureWorkerLocked() {
        if workerStarted { return }
        workerStarted = true
        let thread = Thread { [weak self] in self?.workerLoop() }
        thread.name = "z50ii.ptp.scheduler"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func workerLoop() {
        while true {
            condition.lock()
            while queue.isEmpty && !stopped {
                condition.wait()
            }
            if stopped && queue.isEmpty {
                condition.unlock()
                return
            }
            var best = 0
            for i in 1..<queue.count {
                if queue[i].priority < queue[best].priority ||
                    (queue[i].priority == queue[best].priority && queue[i].seq < queue[best].seq) {
                    best = i
                }
            }
            let job = queue.remove(at: best)
            condition.unlock()
            if job.isCancelled() {
                job.fail(PtpIOError("已取消"))
            } else {
                job.run()
            }
            condition.lock()
            if queue.isEmpty {
                workerStarted = false
                condition.unlock()
                return
            }
            condition.unlock()
        }
    }
}

private final class JobBox {
    let priority: Int
    let seq: Int64
    let isCancelled: () -> Bool
    let run: () -> Void
    let fail: (Error) -> Void

    init(priority: Int, seq: Int64, isCancelled: @escaping () -> Bool, run: @escaping () -> Void, fail: @escaping (Error) -> Void) {
        self.priority = priority
        self.seq = seq
        self.isCancelled = isCancelled
        self.run = run
        self.fail = fail
    }
}

public final class ScheduledJob<T> {
    private let condition = NSCondition()
    private var result: Result<T, Error>?
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        condition.lock(); defer { condition.unlock() }
        return cancelled
    }

    public func cancel() {
        condition.lock()
        cancelled = true
        condition.unlock()
    }

    func deliver(_ r: Result<T, Error>) {
        condition.lock()
        result = r
        condition.broadcast()
        condition.unlock()
    }

    /// Blocks until the job finished; throws on cancellation or when no camera client is available.
    public func wait() throws -> T {
        condition.lock(); defer { condition.unlock() }
        while result == nil { condition.wait() }
        return try result!.get()
    }
}