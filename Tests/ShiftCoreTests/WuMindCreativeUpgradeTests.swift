import XCTest
@testable import ShiftCore

final class WuMindCreativeUpgradeTests: XCTestCase {
    func testMissionGeometryAndGLBRoundTrip() throws {
        for preset in WuMindMissionPreset.allCases {
            let scene = preset.scene()
            let decoded = try JSONDecoder().decode(WuMindSpatialSceneDocument.self, from: JSONEncoder().encode(scene))
            XCTAssertEqual(decoded.nodes.map(\.id), scene.nodes.map(\.id))
            XCTAssertGreaterThanOrEqual(decoded.cameraPresets.count, 2)
            let surfaces = decoded.nodes.compactMap(WuMindMissionSurface.init)
            XCTAssertFalse(surfaces.isEmpty)
            for mesh in surfaces {
                XCTAssertEqual(mesh.positions.count, mesh.normals.count)
                XCTAssertTrue(mesh.positions.allSatisfy(\.isFinite))
                XCTAssertTrue(mesh.normals.allSatisfy(\.isFinite))
                XCTAssertEqual(mesh.indices.count % 3, 0)
                XCTAssertLessThan(Int(try XCTUnwrap(mesh.indices.max())), mesh.positions.count / 3)
            }
            let glb = try WuMindSpatialGLBExporter.exportGLB(scene: decoded)
            let report = try WuMindSpatialGLBExporter.validateGLB(glb)
            XCTAssertGreaterThanOrEqual(report.meshCount, decoded.nodes.count)
        }
    }

    func testBriefingsRetainEvidenceAndNativeEditing() throws {
        let sheet = WuMindExcelSheetProvenance(sheetName: "工时", cellRange: "A1:B4", headers: ["项目", "天数"],
                                               rows: [["一", "0"], ["二", "2"], ["三", "5"]])
        for preset in WuMindBriefingTemplate.allCases {
            let draft = preset.makeDeck(title: "", theme: .executiveBlue, extracts: [("背景.txt", "已完成核对")],
                                        sheets: [sheet], workbook: "统计.xlsx")
            XCTAssertEqual(draft.title, preset.rawValue)
            XCTAssertTrue(draft.slides.contains { $0.chart?.sourceRange == "工时!A1:B4" })
            XCTAssertTrue(draft.slides.contains { $0.bullets.contains { $0.contains("已完成核对") } })
            let pptx = try WuMindPPTXExporter.make(deck: draft)
            for marker in ["<p:fade/>", "<a:tbl>", "ppt/charts/chart", "ppt/embeddings/"] {
                XCTAssertNotNil(pptx.range(of: Data(marker.utf8)), marker)
            }
        }
    }

    func testEmptyOutlineAndLegacyDeckHaveNoInventedMetricsOrTransition() throws {
        var draft = WuMindBriefingTemplate.review.makeDeck(title: "评审", theme: .minimalIvory, extracts: [], sheets: [], workbook: nil)
        XCTAssertTrue(draft.slides.allSatisfy { $0.chart == nil })
        draft.fadeBetweenSlides = nil
        let deck = try JSONDecoder().decode(WuMindPPTDeck.self, from: JSONEncoder().encode(draft))
        XCTAssertNil(deck.fadeBetweenSlides)
        XCTAssertNil(try WuMindPPTXExporter.make(deck: deck).range(of: Data("<p:fade/>".utf8)))
    }
}
