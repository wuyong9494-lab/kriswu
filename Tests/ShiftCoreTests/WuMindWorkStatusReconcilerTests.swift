import XCTest
@testable import ShiftCore

final class WuMindWorkStatusReconcilerTests: XCTestCase {
    func testCompletedLocalImageNeverRegressesToStaleRemote15Percent() {
        let res = WuMindWorkStatusReconciler.reconcile(
            localStatus: "completed",
            localProgress: 100,
            remoteStatus: "in_progress",
            remoteProgress: 15,
            workType: .image,
            hasLocalAsset: true,
            hasRemoteAsset: true,
            assetSyncState: .synced
        )
        XCTAssertEqual(res.status, "completed")
        XCTAssertEqual(res.progress, 100)
        XCTAssertTrue(res.needsCloudRepair)
    }

    func testNewDeviceRemoteImageWithAssetPromotesFromStale15PercentToCompleted() {
        let res = WuMindWorkStatusReconciler.reconcile(
            localStatus: nil,
            localProgress: nil,
            remoteStatus: "in_progress",
            remoteProgress: 15,
            workType: .image,
            hasLocalAsset: false,
            hasRemoteAsset: true,
            assetSyncState: .synced
        )
        XCTAssertEqual(res.status, "completed")
        XCTAssertEqual(res.progress, 100)
        XCTAssertTrue(res.needsCloudRepair)
    }

    func testHealLocalImageStuckAt15PercentWhenFileExists() {
        let res = WuMindWorkStatusReconciler.healLocalStatus(
            status: "in_progress",
            progress: 15,
            workType: .image,
            hasLocalAsset: true,
            hasRemoteAsset: false,
            assetSyncState: .localOnly
        )
        XCTAssertEqual(res.status, "completed")
        XCTAssertEqual(res.progress, 100)
        XCTAssertTrue(res.needsCloudRepair)
    }

    func testInProgressVideoWithoutCompletionDoesNotPrematurelyPromote() {
        let res = WuMindWorkStatusReconciler.reconcile(
            localStatus: "in_progress",
            localProgress: 42,
            remoteStatus: "in_progress",
            remoteProgress: 20,
            workType: .video,
            hasLocalAsset: false,
            hasRemoteAsset: true,
            assetSyncState: .synced
        )
        XCTAssertEqual(res.status, "in_progress")
        XCTAssertEqual(res.progress, 42)
        XCTAssertFalse(res.needsCloudRepair)
    }

    func testRemoteCompletedIsAlwaysAuthoritative100Percent() {
        let res = WuMindWorkStatusReconciler.reconcile(
            localStatus: "in_progress",
            localProgress: 15,
            remoteStatus: "completed",
            remoteProgress: 80,
            workType: .image,
            hasLocalAsset: false,
            hasRemoteAsset: true,
            assetSyncState: .synced
        )
        XCTAssertEqual(res.status, "completed")
        XCTAssertEqual(res.progress, 100)
        XCTAssertFalse(res.needsCloudRepair)
    }
}
