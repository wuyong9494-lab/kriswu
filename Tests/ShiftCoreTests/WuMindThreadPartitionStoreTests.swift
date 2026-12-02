import XCTest
@testable import ShiftCore

final class WuMindThreadPartitionStoreTests: XCTestCase {
    private struct Thread: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var turns: [String]
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("thread-partition-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var threadsDir: URL { root.appendingPathComponent("threads", isDirectory: true) }

    private func pairs(_ threads: [Thread]) -> [(id: String, thread: Thread)] {
        threads.map { (id: $0.id, thread: $0) }
    }

    private func files() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: threadsDir.path)) ?? [])
    }

    func testFirstSaveWritesEveryThreadThenOnlyDirtyThreads() throws {
        let store = WuMindThreadPartitionStore<Thread>()
        var threads = [
            Thread(id: "A", title: "a", turns: ["1"]),
            Thread(id: "B", title: "b", turns: []),
        ]
        let first = try store.save(pairs(threads), directory: threadsDir)
        XCTAssertEqual(first.writtenIDs, ["A", "B"])
        XCTAssertEqual(first.index.threadIDs, ["A", "B"])

        let unchanged = try store.save(pairs(threads), directory: threadsDir)
        XCTAssertEqual(unchanged.writtenIDs, [], "unchanged history must not be rewritten")

        threads[1].turns.append("streamed answer")
        let dirty = try store.save(pairs(threads), directory: threadsDir)
        XCTAssertEqual(dirty.writtenIDs, ["B"], "only the mutated conversation is re-encoded")
    }

    func testDeletionIsDeferredUntilCommitAndThenRemovesFile() throws {
        let store = WuMindThreadPartitionStore<Thread>()
        try store.save(pairs([Thread(id: "A", title: "a", turns: []), Thread(id: "B", title: "b", turns: [])]),
                       directory: threadsDir)
        let report = try store.save(pairs([Thread(id: "A", title: "a", turns: [])]), directory: threadsDir)
        XCTAssertEqual(report.removedIDs, ["B"])
        XCTAssertTrue(files().contains("B.json"), "file survives until the new index is durable")
        store.commitDeletions()
        XCTAssertEqual(files(), ["A.json"])
    }

    func testRoundTripPreservesIndexOrder() throws {
        let writer = WuMindThreadPartitionStore<Thread>()
        let threads = (0..<5).map { Thread(id: "T\($0)", title: "t\($0)", turns: ["x"]) }.reversed()
        let report = try writer.save(pairs(Array(threads)), directory: threadsDir)

        let reader = WuMindThreadPartitionStore<Thread>()
        let loaded = reader.load(index: report.index, directory: threadsDir)
        XCTAssertEqual(loaded.map(\.id), ["T4", "T3", "T2", "T1", "T0"])
        // Loading primes the dirty cache: an immediate save writes nothing.
        XCTAssertEqual(try reader.save(pairs(loaded), directory: threadsDir).writtenIDs, [])
    }

    func testCommittedIndexCleansOrphansFromInterruptedDeletion() throws {
        let writer = WuMindThreadPartitionStore<Thread>()
        try writer.save(pairs([Thread(id: "A", title: "a", turns: []), Thread(id: "Z", title: "z", turns: [])]),
                        directory: threadsDir)
        // Simulate a crash after the index (only "A") was persisted but before commitDeletions().
        let loaded = WuMindThreadPartitionStore<Thread>()
            .load(index: WuMindThreadIndex(threadIDs: ["A"]), directory: threadsDir)
        XCTAssertEqual(loaded.map(\.id), ["A"])
        XCTAssertEqual(files(), ["A.json"], "deleted conversation must not resurrect")
    }

    func testLegacySnapshotWithoutIndexRecoversThreadFiles() throws {
        let writer = WuMindThreadPartitionStore<Thread>()
        try writer.save(pairs([Thread(id: "B", title: "b", turns: []), Thread(id: "A", title: "a", turns: [])]),
                        directory: threadsDir)
        // e.g. an older build rewrote the snapshot without `threadIndex` after a downgrade.
        let reader = WuMindThreadPartitionStore<Thread>()
        let recovered = reader.load(index: nil, directory: threadsDir)
        XCTAssertEqual(recovered.map(\.id), ["A", "B"])
        XCTAssertEqual(try reader.save(pairs(recovered), directory: threadsDir).writtenIDs, ["A", "B"],
                       "recovered threads are re-committed under a fresh index")
    }

    func testCorruptThreadFileIsSkippedNotFatal() throws {
        let writer = WuMindThreadPartitionStore<Thread>()
        let report = try writer.save(pairs([Thread(id: "A", title: "a", turns: []), Thread(id: "B", title: "b", turns: [])]),
                                     directory: threadsDir)
        try Data("{not json".utf8).write(to: threadsDir.appendingPathComponent("B.json"))
        let loaded = WuMindThreadPartitionStore<Thread>().load(index: report.index, directory: threadsDir)
        XCTAssertEqual(loaded.map(\.id), ["A"])
    }

    func testDirectoryChangeResetsDirtyCacheForAccountSwitch() throws {
        let store = WuMindThreadPartitionStore<Thread>()
        let threads = [Thread(id: "A", title: "a", turns: [])]
        try store.save(pairs(threads), directory: threadsDir)
        let other = root.appendingPathComponent("other/threads", isDirectory: true)
        XCTAssertEqual(try store.save(pairs(threads), directory: other).writtenIDs, ["A"])
    }

    func testPruneFilesKeepsOnlyLiveThreads() throws {
        let store = WuMindThreadPartitionStore<Thread>()
        try store.save(pairs([Thread(id: "A", title: "a", turns: []), Thread(id: "B", title: "b", turns: [])]),
                       directory: threadsDir)
        store.pruneFiles(keeping: ["A"], directory: threadsDir)
        XCTAssertEqual(files(), ["A.json"])
    }

    func testFileNameSanitizesPathTraversal() {
        XCTAssertEqual(WuMindThreadPartitionStore<Thread>.fileName(for: "../../etc/passwd"), "______etc_passwd.json")
        XCTAssertEqual(WuMindThreadPartitionStore<Thread>.fileName(for: ""), "thread.json")
        let uuid = UUID().uuidString
        XCTAssertEqual(WuMindThreadPartitionStore<Thread>.fileName(for: uuid), uuid + ".json")
    }
}
