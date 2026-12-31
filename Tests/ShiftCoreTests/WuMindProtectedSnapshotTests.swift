import XCTest
@testable import ShiftCore

final class WuMindProtectedSnapshotTests: XCTestCase {
    private let settings = URL(fileURLWithPath: "/fixture/settings.json")
    private let legacy = URL(fileURLWithPath: "/fixture/conversations.json")
    private let encoded = Data(#""saved""#.utf8)

    func testLockedLaunchNeverProbesStorageAndUnlockRetriesSettings() throws {
        var unlocked = false
        var reads: [URL] = []
        func load() throws -> WuMindProtectedSnapshot.Source<String> {
            try WuMindProtectedSnapshot.startup(
                String.self, settings: settings, legacy: legacy, available: { unlocked },
                readData: { reads.append($0); return self.encoded }
            )
        }
        XCTAssertThrowsError(try load())
        XCTAssertTrue(reads.isEmpty)
        unlocked = true
        guard case .current("saved") = try load() else { return XCTFail("Expected current settings") }
        XCTAssertEqual(reads, [settings])
    }

    func testOnlyConfirmedAbsenceAllowsMigrationOrFreshInstall() throws {
        for foundLegacy in [true, false] {
            let source = try WuMindProtectedSnapshot.startup(
                String.self, settings: settings, legacy: legacy, available: { true }
            ) { url in
                if foundLegacy, url == self.legacy { return self.encoded }
                throw CocoaError(.fileReadNoSuchFile)
            }
            switch (foundLegacy, source) {
            case (true, .legacy("saved")), (false, .missing): break
            default: XCTFail("Only a genuinely absent file may fall back")
            }
        }
    }

    func testPermissionFailureAndInvalidSettingsNeverFallBackToLegacy() {
        for corrupt in [false, true] {
            var reads: [URL] = []
            XCTAssertThrowsError(try WuMindProtectedSnapshot.startup(
                String.self, settings: settings, legacy: legacy, available: { true }
            ) { url in
                reads.append(url)
                if corrupt { return Data("invalid".utf8) }
                throw CocoaError(.fileReadNoPermission)
            })
            XCTAssertEqual(reads, [settings])
        }
    }

    func testDamagedLegacyDoesNotCreateFreshInstall() {
        XCTAssertThrowsError(try WuMindProtectedSnapshot.startup(
            String.self, settings: settings, legacy: legacy, available: { true }
        ) { url in
            if url == self.settings { throw CocoaError(.fileReadNoSuchFile) }
            return Data()
        })
    }

    func testLockDuringPrivateReadBlocksBothPresentAndMissingSnapshots() {
        for present in [false, true] {
            var unlocked = true
            XCTAssertThrowsError(try WuMindProtectedSnapshot.read(
                String.self, at: legacy, available: { unlocked }
            ) { _ in
                unlocked = false
                if present { return self.encoded }
                throw CocoaError(.fileReadNoSuchFile)
            })
        }
    }
}
