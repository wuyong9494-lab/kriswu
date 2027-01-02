import XCTest
@testable import ShiftCore

final class DutyMapLoadTests: XCTestCase {
    func testPartialOrCachedFrameRetiresSpinnerBeforeOrAfterDelay() {
        for event in [DutyMapLoad.Event.partialFrame, .rendered, .loaded] {
            for visible in [true, false] {
                var state = DutyMapLoad()
                if visible { state.receive(.showProgress, for: 0) }
                state.receive(event, for: 0)
                state.receive(.showProgress, for: 0)
                state.receive(.deadline, for: 0)
                XCTAssertEqual(state.phase, .quiet)
            }
        }
    }

    func testReachingTheProgressDeadlineIsNotEvidenceOfFailure() {
        var state = DutyMapLoad()
        XCTAssertEqual(state.phase, .starting)
        state.receive(.showProgress, for: 0)
        XCTAssertEqual(state.phase, .waiting)
        state.receive(.deadline, for: 0)
        XCTAssertEqual(state.phase, .quiet)
        state.receive(.loaded, for: 0)
        XCTAssertEqual(state.phase, .quiet)
    }

    func testOnlyAnActualFailureSetsTheLayerBadgeAndBothFinishSignalsRecoverIt() {
        for event in [DutyMapLoad.Event.loaded, .rendered] {
            var state = DutyMapLoad()
            state.receive(.requestFailed, for: 0)
            state.receive(.partialFrame, for: 0)
            state.receive(.deadline, for: 0)
            state.receive(.showProgress, for: 0)
            XCTAssertEqual(state.phase, .interrupted)
            state.receive(event, for: 0)
            XCTAssertEqual(state.phase, .quiet)
        }
    }

    func testQueuedSignalsCannotChangeNewLayerOrRetry() {
        var state = DutyMapLoad()
        let old = state.generation
        state.receive(.requestFailed, for: old)
        state.restart()
        let next = state.generation
        XCTAssertNotEqual(old, next)
        for event in [DutyMapLoad.Event.showProgress, .deadline, .partialFrame, .rendered, .loaded, .requestFailed] {
            state.receive(event, for: old)
            XCTAssertEqual(state.phase, .starting)
        }
        state.receive(.showProgress, for: next)
        state.receive(.rendered, for: old)
        XCTAssertEqual(state.phase, .waiting)
        state.receive(.rendered, for: next)
        state.receive(.requestFailed, for: old)
        XCTAssertEqual(state.phase, .quiet)
    }

    func testTileChurnDuringTrackingDoesNotRestartProgress() {
        var state = DutyMapLoad()
        state.receive(.rendered, for: 0)
        for i in 0..<1_000 {
            if i.isMultiple(of: 9) { state.receive(.requestFailed, for: 0) }
            state.receive(i.isMultiple(of: 2) ? .rendered : .loaded, for: 0)
            XCTAssertEqual(state.phase, .quiet)
            XCTAssertEqual(state.generation, 0)
        }
    }
}
