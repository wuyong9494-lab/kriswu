import Foundation
import XCTest
@testable import ShiftCore

final class WuMindStorageGovernanceTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wumind-governance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSQLiteFamilyCoversDatabaseAndAllSidecars() {
        let db = URL(fileURLWithPath: "/tmp/acct/search_index.sqlite")
        let family = WuMindStorageGovernance.sqliteFamilyURLs(for: db).map(\.lastPathComponent)
        XCTAssertEqual(family, [
            "search_index.sqlite",
            "search_index.sqlite-wal",
            "search_index.sqlite-shm",
            "search_index.sqlite-journal",
        ])
    }

    func testOnlyCloudSyncedWorkAssetsAreExcludedFromBackup() {
        XCTAssertTrue(WuMindStorageGovernance.shouldExcludeWorkAssetFromBackup(syncStateRawValue: "synced"))
        for state in ["local_only", "pending_upload", "uploading", "failed", "storage_unconfigured", nil] {
            XCTAssertFalse(WuMindStorageGovernance.shouldExcludeWorkAssetFromBackup(syncStateRawValue: state),
                           "Local-only user creations must stay in the backup (state: \(state ?? "nil"))")
        }
    }

    func testMissingPathsAreIgnoredWhenSettingBackupFlag() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        XCTAssertFalse(WuMindStorageGovernance.setExcludedFromBackup(true, at: missing))
    }

    func testReclaimableBytesAndPurgeKeepRootDirectories() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1_000).write(to: root.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 2_500).write(to: nested.appendingPathComponent("b.bin"))

        XCTAssertEqual(WuMindStorageGovernance.reclaimableBytes(in: [root]), 3_500)
        XCTAssertEqual(WuMindStorageGovernance.reclaimableBytes(in: [root.appendingPathComponent("nope")]), 0)

        let freed = WuMindStorageGovernance.purgeContents(of: [root])
        XCTAssertEqual(freed, 3_500)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path), "Root directory must survive the purge")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testPurgePreservesRecentlyModifiedEntries() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 3, count: 512).write(to: root.appendingPathComponent("in-flight.mp4"))

        let freed = WuMindStorageGovernance.purgeContents(of: [root], minimumAge: 600)
        XCTAssertEqual(freed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("in-flight.mp4").path))

        let later = WuMindStorageGovernance.purgeContents(of: [root], minimumAge: 600, now: Date().addingTimeInterval(3_600))
        XCTAssertEqual(later, 512)
    }

    func testFormattedBytes() {
        XCTAssertEqual(WuMindStorageGovernance.formattedBytes(0), "0 B")
        XCTAssertEqual(WuMindStorageGovernance.formattedBytes(512), "512 B")
        XCTAssertEqual(WuMindStorageGovernance.formattedBytes(1_536), "1.5 KB")
        XCTAssertEqual(WuMindStorageGovernance.formattedBytes(5 * 1024 * 1024), "5.0 MB")
    }
}
