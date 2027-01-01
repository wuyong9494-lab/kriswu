import XCTest
@testable import ShiftCore

final class DutyOrbitSelectionTests: XCTestCase {
    func testIndependentSetsAndTrack() {
        let ids = ["甲","乙","丙"]
        var state = DutyOrbitSelection(ids: ids, focus: "无")
        XCTAssertEqual(state.focus,"甲")
        state.show(["乙","丙","无"], ordered: ids)
        XCTAssertEqual(state.display, ["乙","丙"])
        XCTAssertEqual(state.focus,"乙")
        XCTAssertEqual(state.analysis, Set(ids))
        state.track("甲")
        XCTAssertEqual(state.display, Set(ids))
        state.show([], ordered: ids)
        XCTAssertFalse(state.valid)
        state.show(["乙"], ordered: ids)
        XCTAssertTrue(state.valid)
        state.analysis.removeAll()
        XCTAssertFalse(state.valid)
    }

    func testGroupNotSilentlyTruncated() {
        let ids = ["A","B","C"]
        var state = DutyOrbitSelection(ids: ids, focus: "A")
        let old = state
        XCTAssertFalse(state.restore(["1","4"], index: ["1":"A"], ordered: ids, computing: false))
        XCTAssertEqual(state,old)
        XCTAssertTrue(state.restore(["2","3"], index: ["2":"C","3":"B"], ordered: ids, computing: false))
        XCTAssertEqual(state.focus,"B")
        XCTAssertTrue(state.restore(["2"], index: ["2":"C"], ordered: ids, computing: true))
        XCTAssertEqual(state.analysis,["C"])
        XCTAssertEqual(state.display,["B","C"])
        XCTAssertFalse(state.restore(["2","3"], index: ["2":"B","3":"B"], ordered: ids, computing: false))
    }

    func testNames() {
        XCTAssertTrue(DutyOrbitSelection.Group.gaofen.includes("JILIN-1 GAOFEN 03", selected: [], favorite: false))
        XCTAssertTrue(DutyOrbitSelection.Group.kuanfu.includes("吉林一号宽幅02", selected: [], favorite: false))
        XCTAssertFalse(DutyOrbitSelection.Group.selected.includes("1", selected: ["10"], favorite: true))
        XCTAssertFalse(DutyOrbitSelection(ids: [],focus:"").valid)
    }
}
