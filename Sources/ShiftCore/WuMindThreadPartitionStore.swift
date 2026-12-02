import Foundation

/// Persisted thread index written next to the account private snapshot.
///
/// Format 1 layout (inside `WuMindLocal/Accounts/<owner>/`):
/// ```
/// conversations.json          ← account private snapshot (projects, memories, …) + `threadIndex`
/// threads/<sanitized-id>.json ← one file per conversation
/// ```
public struct WuMindThreadIndex: Codable, Equatable, Sendable {
    public static let currentFormat = 1
    public var format: Int
    public var threadIDs: [String]

    public init(format: Int = WuMindThreadIndex.currentFormat, threadIDs: [String]) {
        self.format = format
        self.threadIDs = threadIDs
    }
}

/// Per-thread (per-conversation) partitioned persistence.
///
/// Before: every debounced save re-encoded and rewrote the *entire* chat history of the account as a
/// single JSON file (O(total history) I/O on every streamed answer). After: only threads whose value
/// changed since the last successful write are re-encoded; deleted threads are removed.
///
/// Crash-safety ordering per save: (1) write changed thread files atomically, (2) caller writes the
/// index/snapshot atomically, (3) caller calls `commitDeletions` to remove dropped thread files.
/// A crash between any step leaves either the previous or the new index fully readable.
///
/// Thread-safety: instances are NOT internally synchronized. Confine every call to one serial queue
/// (WuMindStore uses its `saveIOQueue`). That confinement is why the type is `@unchecked Sendable`.
public final class WuMindThreadPartitionStore<Thread: Codable & Equatable & Sendable>: @unchecked Sendable {
    public struct SaveReport: Equatable, Sendable {
        public var index: WuMindThreadIndex
        public var writtenIDs: [String]
        public var removedIDs: [String]
    }

    public static var threadsDirectoryName: String { "threads" }

    private var directory: URL?
    private var lastWritten: [String: Thread] = [:]
    private var pendingRemoval: [String] = []
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public static func threadsDirectory(forSnapshotFile snapshotURL: URL) -> URL {
        snapshotURL.deletingLastPathComponent().appendingPathComponent(threadsDirectoryName, isDirectory: true)
    }

    /// Filesystem-safe, collision-resistant file name for a thread id.
    public static func fileName(for id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.prefix(96))
        return (cleaned.isEmpty ? "thread" : cleaned) + ".json"
    }

    /// Drops all cached state (account switch / sign-out). Next save rewrites every thread.
    public func reset() {
        directory = nil
        lastWritten = [:]
        pendingRemoval = []
    }

    /// Loads threads for an account.
    ///
    /// - Parameter index: the persisted index, or `nil` for legacy snapshots. When `nil`, any thread
    ///   files already on disk (e.g. written by a newer build before a downgrade/upgrade round-trip)
    ///   are recovered instead of being silently ignored.
    /// - Returns: threads in index order. Files listed in the index but unreadable are skipped.
    public func load(
        index: WuMindThreadIndex?,
        directory: URL,
        decoder: JSONDecoder = JSONDecoder()
    ) -> [Thread] {
        self.directory = directory
        lastWritten = [:]
        pendingRemoval = []

        let onDisk = threadFileNames(in: directory)
        var result: [Thread] = []
        var consumed = Set<String>()

        if let index {
            for id in index.threadIDs {
                let name = Self.fileName(for: id)
                guard consumed.insert(name).inserted,
                      let thread = readThread(named: name, in: directory, decoder: decoder) else { continue }
                result.append(thread)
                lastWritten[id] = thread
            }
            // Files not referenced by a committed index are leftovers of an interrupted deletion.
            for name in onDisk.subtracting(consumed) {
                try? fileManager.removeItem(at: directory.appendingPathComponent(name))
            }
        } else {
            // Legacy snapshot: recover orphaned thread files (deterministic order). They are NOT
            // primed into `lastWritten`, so the next save re-commits them under a fresh index.
            for name in onDisk.sorted() {
                if let thread = readThread(named: name, in: directory, decoder: decoder) {
                    result.append(thread)
                }
            }
        }
        return result
    }

    /// Writes changed thread files and returns the index the caller must persist next.
    /// Removed thread files are only deleted later by `commitDeletions()` (after the index is durable).
    @discardableResult
    public func save(
        _ threads: [(id: String, thread: Thread)],
        directory: URL,
        writeOptions: Data.WritingOptions = [.atomic],
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> SaveReport {
        if self.directory != directory {
            self.directory = directory
            lastWritten = [:]
            pendingRemoval = []
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var ids: [String] = []
        var seen = Set<String>()
        var written: [String] = []
        var next: [String: Thread] = [:]
        next.reserveCapacity(threads.count)

        for (id, thread) in threads where seen.insert(id).inserted {
            ids.append(id)
            next[id] = thread
            if lastWritten[id] == thread { continue }
            let data = try encoder.encode(thread)
            try data.write(to: directory.appendingPathComponent(Self.fileName(for: id)), options: writeOptions)
            lastWritten[id] = thread
            written.append(id)
        }

        let removed = lastWritten.keys.filter { next[$0] == nil }.sorted()
        for id in removed { lastWritten[id] = nil }
        pendingRemoval.append(contentsOf: removed)
        return SaveReport(index: WuMindThreadIndex(threadIDs: ids), writtenIDs: written, removedIDs: removed)
    }

    /// Deletes thread files dropped by previous `save` calls. Call only after the index is durable.
    public func commitDeletions() {
        guard let directory, !pendingRemoval.isEmpty else { return }
        let stillLive = Set(lastWritten.keys)
        for id in pendingRemoval where !stillLive.contains(id) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(Self.fileName(for: id)))
        }
        pendingRemoval = []
    }

    /// Best-effort removal of every thread file whose id is not in `liveIDs`. Used by the legacy inline
    /// fallback path so deleted conversations cannot be resurrected by orphan recovery on next load.
    public func pruneFiles(keeping liveIDs: [String], directory: URL) {
        let keep = Set(liveIDs.map(Self.fileName(for:)))
        for name in threadFileNames(in: directory).subtracting(keep) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func threadFileNames(in directory: URL) -> Set<String> {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        return Set(names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") })
    }

    private func readThread(named name: String, in directory: URL, decoder: JSONDecoder) -> Thread? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? decoder.decode(Thread.self, from: data)
    }
}
