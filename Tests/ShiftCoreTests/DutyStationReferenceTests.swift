import XCTest
@testable import ShiftCore

final class DutyStationReferenceTests: XCTestCase {
    func testLegacyRulesStillDecodeAndClipboardNeverContainsPositionReference() throws {
        let legacy = Data(#"{"name":"甲站","prefixes":["甲"]}"#.utf8)
        var rule = try JSONDecoder().decode(PassPlan.OperatorRule.self, from: legacy)
        XCTAssertNil(rule.localMapReference)
        let text = PassPlan.rulesText([rule])
        rule.localMapReference = UUID()
        XCTAssertEqual(PassPlan.rulesText([rule]), text)
        XCTAssertEqual(try JSONDecoder().decode(PassPlan.OperatorRule.self, from: JSONEncoder().encode(rule)), rule)
    }
}
