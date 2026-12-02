import Foundation

/// Serial, latest-wins background file writer for MainActor stores.
///
/// Studio stores (3D 空间工坊 / 短剧工坊) used to `JSONEncoder().encode` + `Data.write(.atomic)` synchronously
/// on the MainActor after every edit, which hitches drag gestures and slider scrubbing on large projects.
/// This writer moves encoding + atomic writes to one utility-QoS serial queue and coalesces bursts:
/// if several writes target the same URL before the queue drains, only the newest payload is written.
///
/// Ordering guarantees: writes to the *same* URL are applied in submission order (latest wins);
/// `flush()` blocks until every submitted job has completed — call it before reading the same files back
/// (e.g. on account switch) so a reload can never observe a stale file.
public final class WuMindCoalescingFileWriter: @unchecked Sendable {
    public typealias Encode = @Sendable () throws -> Data

    private struct Job {
        let encode: Encode
        let options: Data.WritingOptions
    }

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var pending: [URL: Job] = [:]
    private var order: [URL] = []
    private var drainScheduled = false
    private var _completedWrites = 0
    private var _failedWrites = 0

    public init(label: String) {
        queue = DispatchQueue(label: label, qos: .utility)
    }

    /// Number of physical writes performed (coalesced submissions are not counted). Test/diagnostic hook.
    public var completedWrites: Int { locked { _completedWrites } }
    public var failedWrites: Int { locked { _failedWrites } }

    /// Schedules `encode()` + atomic write to `url`. Parent directories are created on demand.
    public func write(to url: URL, options: Data.WritingOptions = [.atomic], encode: @escaping Encode) {
        let shouldSchedule: Bool = locked {
            if pending[url] == nil { order.append(url) }
            pending[url] = Job(encode: encode, options: options)
            if drainScheduled { return false }
            drainScheduled = true
            return true
        }
        if shouldSchedule {
            queue.async { [self] in drain() }
        }
    }

    /// Convenience for already-encoded payloads.
    public func write(_ data: Data, to url: URL, options: Data.WritingOptions = [.atomic]) {
        write(to: url, options: options) { data }
    }

    /// Blocks until all submitted writes are on disk. Safe to call from any thread except the writer queue.
    public func flush() {
        queue.sync { drain() }
    }

    /// Cancels any pending write to `url` and deletes the file after all previously started writes finish,
    /// so a queued save can never resurrect a file the user just deleted.
    public func remove(at url: URL) {
        locked {
            pending[url] = nil
            order.removeAll { $0 == url }
        }
        queue.async { [self] in
            drain()
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Runs `work` on the writer queue after every write submitted so far is on disk
    /// (use for directory scans that must observe the latest saves without blocking the MainActor).
    public func perform(_ work: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            drain()
            work()
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func drain() {
        while true {
            let next: (URL, Job)? = locked {
                guard !order.isEmpty else {
                    drainScheduled = false
                    return nil
                }
                while !order.isEmpty {
                    let url = order.removeFirst()
                    if let job = pending.removeValue(forKey: url) { return (url, job) }
                }
                drainScheduled = false
                return nil
            }
            guard let item = next else { return }
            let (url, job) = item
            do {
                let data = try job.encode()
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try data.write(to: url, options: job.options)
                locked { _completedWrites += 1 }
            } catch {
                locked { _failedWrites += 1 }
            }
        }
    }
}
