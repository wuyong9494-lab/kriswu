import Foundation
import XCTest
@testable import ShiftCore

final class WuMindDramaSubmissionTests: XCTestCase {
    private func receipt() throws -> WuMindDramaSubmission {
        let origin = try XCTUnwrap(WuMindManagedVideoSubmission(
            gateway: "https://gateway.example", accountID: "user-a", idempotencyKey: "drama-test"))
        return WuMindDramaSubmission(origin: origin, workID: "work-a", engine: .kling, estimatedYuan: 3.5,
                                    prompt: "镜头", usedReference: true, usedKeyframe: false)
    }

    func testRestartPreservesKeyOnlyReshootAndPriorTake() throws {
        var project = WuMindShortDramaEngine.sampleVerticalDrama()
        let old = WuMindShotTake(takeNumber: 1, engine: .kling, modelID: "old", promptUsed: "既有镜头",
                                revisionNote: "", videoFilename: "saved.mp4", originalVideoFilename: nil,
                                durationSeconds: 4, estimatedCostYuan: 1, usedReferenceImage: false)
        project.shots[0].takes = [old]
        project.shots[0].pendingSubmission = try receipt()
        project.shots[0].pendingIdempotencyKey = "drama-test"
        let data = try JSONEncoder().encode(project)
        let restored = try JSONDecoder().decode(WuMindShortDramaProject.self, from: data)
        var shot = restored.shots[0]
        XCTAssertTrue(shot.hasPendingVideo)
        XCTAssertNil(shot.pendingGatewayJobID)
        XCTAssertEqual(shot.pendingSubmission, try receipt())
        XCTAssertEqual(shot.pendingVideoDescription, "内置 · 原预估 ¥3.50")
        let origin = try XCTUnwrap(shot.pendingSubmission?.origin)
        XCTAssertFalse(origin.matches(gateway: origin.gateway, accountID: "user-b", idempotencyKey: shot.pendingIdempotencyKey))
        XCTAssertFalse(origin.matches(gateway: "https://other.example", accountID: origin.accountID, idempotencyKey: shot.pendingIdempotencyKey))
        shot.pendingGatewayJobID = "VID-original"
        shot.clearPendingVideo()
        XCTAssertFalse(shot.hasPendingVideo)
        XCTAssertEqual(shot.takes.first?.id, old.id)
    }

    func testOldProjectWithOnlyJobOrOnlyKeyBlocksSubmission() throws {
        var shot = WuMindShortDramaEngine.sampleVerticalDrama().shots[0]
        shot.pendingGatewayJobID = "VID-old"
        let copy = try JSONDecoder().decode(WuMindDramaShot.self, from: JSONEncoder().encode(shot))
        XCTAssertTrue(copy.hasPendingVideo)
        XCTAssertNil(copy.pendingSubmission)
        shot.pendingGatewayJobID = " "
        XCTAssertFalse(shot.hasPendingVideo)
        shot.pendingIdempotencyKey = "legacy"
        XCTAssertTrue(shot.hasPendingVideo)
    }

    func testConcurrentHoldsAndCrashRecoveryConsumeBudgetOnlyOnce() throws {
        var ledger = WuMindDramaBudget()
        var project = WuMindShortDramaEngine.sampleVerticalDrama()
        project.budgetCapYuan = 5
        project.actualSpentYuan = 1
        let video = try XCTUnwrap(ledger.reserve(3.5, for: project))
        XCTAssertNil(ledger.reserve(0.51, for: project))
        let image = try XCTUnwrap(ledger.reserve(0.5, for: project))
        XCTAssertNil(ledger.reserve(0.02, for: project))
        ledger.release(video)
        project.shots[0].pendingSubmission = try receipt()
        ledger.release(image)
        project.actualSpentYuan += 0.5
        ledger = WuMindDramaBudget()
        XCTAssertEqual(ledger.outstanding(for: project), 3.5)
        XCTAssertNil(ledger.reserve(0.02, for: project))
        project.shots[0].clearPendingVideo()
        XCTAssertNotNil(ledger.reserve(3.5, for: project))
        XCTAssertNil(ledger.reserve(.nan, for: project))
    }

    func testAudioPricingMatchesGateway() {
        XCTAssertEqual(WuMindDramaAudioPricing.speech("一句短台词"), 0.02)
        XCTAssertEqual(WuMindDramaAudioPricing.speech(String(repeating: "🎬", count: 500)), 0.18)
        XCTAssertEqual(WuMindDramaAudioPricing.transcription(byteCount: 1024), 0.06)
        XCTAssertEqual(WuMindDramaAudioPricing.transcription(byteCount: 2_097_152), 0.10)
        XCTAssertEqual(WuMindDramaAudioPricing.transcription(byteCount: 48 * 1_048_576), 1.5)
    }
}
