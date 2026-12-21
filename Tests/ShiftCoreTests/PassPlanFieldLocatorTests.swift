import XCTest
@testable import ShiftCore

final class PassPlanFieldLocatorTests: XCTestCase {
    private let geometricLayout = PassPlan.Layout(slots: [
        .init(label: "应急", column: nil, x: 0.05),
        .init(label: "圈号", column: .orbit, x: 0.14),
        .init(label: "卫星ID", column: .satelliteID, x: 0.24),
        .init(label: "卫星名称", column: .satellite, x: 0.36),
        .init(label: "地面站", column: .station, x: 0.49),
        .init(label: "数传开始时间", column: .start, x: 0.64),
        .init(label: "数传结束时间", column: .end, x: 0.78),
        .init(label: "数传信息", column: .info, x: 0.88),
        .init(label: "状态", column: .status, x: 0.95),
    ])

    func testStripFieldRectsSlicesGeometricRowAndRejectsSyntheticIndices() {
        let row = PassPlanRow(
            orbit: "101",
            satelliteID: "SAT-01",
            satellite: "试验一号",
            station: "喀什-1",
            start: "2026-12-20 09:00:00",
            end: "2026-12-20 09:10:00",
            info: "通道1",
            status: "等待数传",
            region: .init(page: 0, y0: 0.4, slope: 0, height: 0.05, left: 0.02, right: 0.98)
        )
        let rects = PassPlanFieldLocator.stripFieldRects(for: row, layout: geometricLayout)
        let expectedKeys: [PassPlanFieldLocator.FieldKey] = [
            .emergency, .orbit, .satelliteID, .satellite, .station, .start, .end, .info, .status
        ]
        for key in expectedKeys {
            let rect = rects[key]
            XCTAssertNotNil(rect, "Expected geometric strip rect for \(key)")
            if let rect {
                XCTAssertGreaterThanOrEqual(rect.minX, 0)
                XCTAssertLessThanOrEqual(rect.maxX, 1)
                XCTAssertGreaterThan(rect.width, 0.02)
                XCTAssertEqual(rect.height, 1, accuracy: 0.001)
            }
        }
        // Columns should progress left-to-right across the strip.
        XCTAssertLessThan(rects[.orbit]!.midX, rects[.station]!.midX)
        XCTAssertLessThan(rects[.station]!.midX, rects[.start]!.midX)
        XCTAssertLessThan(rects[.start]!.midX, rects[.end]!.midX)

        // Synthetic integer layout from DeepSeek / Excel (0, 1, 2, ...) must return empty.
        let syntheticLayout = PassPlan.Layout(labels: [
            ("圈号", 0), ("卫星ID", 1), ("地面站", 2), ("数传开始时间", 3), ("数传结束时间", 4)
        ])
        XCTAssertTrue(PassPlanFieldLocator.stripFieldRects(for: row, layout: syntheticLayout).isEmpty)
    }

    func testLocateFindsExactRowOnSecondPageExtractsFieldRectsAndFallsBackToPage0Header() throws {
        let syntheticLayout = PassPlan.Layout(labels: [
            ("圈号", 0), ("卫星ID", 1), ("卫星名称", 2), ("地面站", 3),
            ("数传开始时间", 4), ("数传结束时间", 5), ("数传信息", 6), ("状态", 7)
        ])

        // Page 0: table headers + an unrelated row
        let page0: [PassPlan.TextBox] = [
            .init(text: "圈号", x: 0.05, y: 0.08, width: 0.05, height: 0.025),
            .init(text: "卫星ID", x: 0.12, y: 0.08, width: 0.07, height: 0.025),
            .init(text: "卫星名称", x: 0.22, y: 0.08, width: 0.08, height: 0.025),
            .init(text: "地面站", x: 0.34, y: 0.08, width: 0.08, height: 0.025),
            .init(text: "数传开始时间", x: 0.46, y: 0.08, width: 0.14, height: 0.025),
            .init(text: "数传结束时间", x: 0.63, y: 0.08, width: 0.14, height: 0.025),
            .init(text: "数传信息", x: 0.80, y: 0.08, width: 0.08, height: 0.025),
            .init(text: "状态", x: 0.90, y: 0.08, width: 0.06, height: 0.025),
            // Page 0 unrelated row
            .init(text: "101", x: 0.05, y: 0.20, width: 0.04, height: 0.024),
            .init(text: "SAT-A", x: 0.12, y: 0.20, width: 0.07, height: 0.024),
            .init(text: "高分一号", x: 0.22, y: 0.20, width: 0.09, height: 0.024),
            .init(text: "三亚-01", x: 0.34, y: 0.20, width: 0.09, height: 0.024),
            .init(text: "08:00:00", x: 0.48, y: 0.20, width: 0.10, height: 0.024),
            .init(text: "08:09:00", x: 0.65, y: 0.20, width: 0.10, height: 0.024),
            .init(text: "通道1", x: 0.80, y: 0.20, width: 0.06, height: 0.024),
            .init(text: "等待数传", x: 0.90, y: 0.20, width: 0.07, height: 0.024),
        ]

        // Page 1 (continuation without headers): target row has blank `end`, split date + time box for `start`
        let page1: [PassPlan.TextBox] = [
            .init(text: "202", x: 0.05, y: 0.35, width: 0.04, height: 0.024),
            .init(text: "JL1GF03D", x: 0.12, y: 0.35, width: 0.09, height: 0.024),
            .init(text: "试验二号", x: 0.22, y: 0.35, width: 0.09, height: 0.024),
            .init(text: "航天驭星-喀什01", x: 0.34, y: 0.35, width: 0.11, height: 0.024),
            .init(text: "2026-12-20", x: 0.46, y: 0.35, width: 0.07, height: 0.024),
            .init(text: "14:22:35", x: 0.54, y: 0.35, width: 0.07, height: 0.024),
            // `end` column intentionally blank/garbled so header fallback from Page 0 MUST populate `.end`!
            .init(text: "通道2", x: 0.80, y: 0.35, width: 0.06, height: 0.024),
            .init(text: "等待数传", x: 0.90, y: 0.35, width: 0.07, height: 0.024),
        ]

        let target = PassPlanRow(
            orbit: "202",
            satelliteID: "JL1GF03D",
            satellite: "试验二号",
            station: "航天驭星-喀什01",
            start: "2026-12-20 14:22:35",
            end: "",
            info: "通道2",
            status: "等待数传"
        )

        let located = try XCTUnwrap(PassPlanFieldLocator.locate(row: target, layout: syntheticLayout, inPages: [page0, page1]))
        XCTAssertEqual(located.pageIndex, 1, "Must locate the exact row on Page 1 rather than Page 0")
        XCTAssertEqual(located.rowRect.midY, 0.362, accuracy: 0.02)

        for key in [PassPlanFieldLocator.FieldKey.orbit, .satelliteID, .satellite, .station, .start, .end, .info, .status] {
            XCTAssertNotNil(located.fieldRects[key], "Missing field crop rect for \(key)")
        }
        // Start rect must merge the adjacent date box (x=0.46) with the time box (x=0.54..0.61)
        let startRect = try XCTUnwrap(located.fieldRects[.start])
        XCTAssertLessThanOrEqual(startRect.minX, 0.46)
        XCTAssertGreaterThanOrEqual(startRect.maxX, 0.61)

        // End rect must fall back to Page 0's `数传结束时间` column header around x=0.70
        let endRect = try XCTUnwrap(located.fieldRects[.end])
        XCTAssertEqual(endRect.midX, 0.70, accuracy: 0.06)
        XCTAssertEqual(endRect.minY, located.rowRect.minY, accuracy: 0.001)
    }

    func testLocateReturnsNilWhenNoRowMatchesConfidently() {
        let unrelatedPage: [PassPlan.TextBox] = [
            .init(text: "完全无关的文字", x: 0.1, y: 0.1, width: 0.3, height: 0.03),
            .init(text: "2026-01-01 00:00:00", x: 0.5, y: 0.1, width: 0.2, height: 0.03),
        ]
        let target = PassPlanRow(
            orbit: "999",
            satelliteID: "SAT-Z",
            satellite: "未知星",
            station: "不存在站-99",
            start: "2026-12-20 23:59:59",
            end: "2026-12-21 00:09:00",
            status: "等待数传"
        )
        XCTAssertNil(PassPlanFieldLocator.locate(row: target, layout: geometricLayout, inPages: [unrelatedPage]))
    }
}
