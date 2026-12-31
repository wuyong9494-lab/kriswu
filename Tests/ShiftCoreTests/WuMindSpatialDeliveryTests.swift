import Foundation
import XCTest
@testable import ShiftCore

final class WuMindSpatialDeliveryTests: XCTestCase {
    func testGodotArchiveUsesFixedPathsAndValidGeometry() throws {
        var scene = WuMindSpatial3DEngine.buildRedRiverTown()
        scene.title = "../external/未经核对.glb"
        scene.staging = .init()
        scene.staging?.pose = .point
        scene.staging?.framing = .vertical
        scene.cameraPresets[0].staging = scene.staging
        let source = try WuMindSpatial3DEngine.encodeProjectJSON(scene)
        let recovered = try WuMindSpatial3DEngine.decodeProjectJSON(source)
        XCTAssertEqual(recovered.cameraPresets[0].staging?.pose, .point)
        XCTAssertEqual(recovered.staging?.framing, .vertical)
        let geometry = try WuMindSpatialGLBExporter.exportGLB(scene: scene)
        let info = try WuMindSpatialDelivery.inspect(geometry)
        XCTAssertFalse(info.hasRig)
        XCTAssertGreaterThan(info.materials, 0)
        let zip = try WuMindSpatialDelivery.archive(scene: scene, source: source, geometry: geometry,
            plan: Data("%PDF-1.5".utf8), preview: nil, presetID: scene.cameraPresets.last?.id)
        XCTAssertTrue(zip.starts(with: [0x50,0x4b,0x03,0x04]))
        for entry in ["project.godot","Scene.glb","Scene.tscn","Plan.pdf","Scene.wumind3d.json","README.txt","res://Scene.glb","res://Scene.tscn","Camera3D"] {
            XCTAssertNotNil(zip.range(of: Data(entry.utf8)), entry)
        }
        let tscn = WuMindSpatial3DEngine.exportGodotSceneTSCN(scene: scene, glbFilename: "../x.glb")
        XCTAssertTrue(tscn.contains("res://Scene.glb"))
        XCTAssertFalse(tscn.contains("../x.glb"))
        XCTAssertThrowsError(try WuMindSpatialDelivery.archive(scene: scene, source: source, geometry: geometry.dropLast(),
            plan: Data("%PDF-".utf8), preview: nil, presetID: nil))
        XCTAssertThrowsError(try WuMindSpatialDelivery.archive(scene: scene, source: source, geometry: geometry,
            plan: Data(), preview: nil, presetID: nil))
    }

    func testContinuityLockAndRoughCutDoNotChangeOtherShots() throws {
        let actor = WuMindDramaCharacter(name: "巡检员", roleSummary: "交接", appearanceTag: "短发", voicePreset: .deepMale)
        var a = WuMindDramaShot(title: "一", sceneSetting: "办公室", sceneGroup: "办公室", visualPrompt: "巡检员", dialogue: "", characterID: actor.id, durationSeconds: 6)
        a.userDidCustomTrim = true
        a.trimStartSeconds = 1
        a.trimEndSeconds = 4
        let b = WuMindDramaShot(title: "二", visualPrompt: "远景", dialogue: "", durationSeconds: 8)
        var p = WuMindShortDramaProject(title: "测试", premise: "模拟", targetDurationSeconds: 60,
                                        aspectRatio: .landscape16x9, characters: [actor], shots: [a,b])
        p.sceneLibrary = [.init(name: "办公室", keyProps: "蓝文件夹")]
        p.shots[0].continuity = WuMindDramaContinuity(shot: a, project: p)
        let stored = try JSONEncoder().encode(p)
        let copy = try JSONDecoder().decode(WuMindShortDramaProject.self, from: stored)
        XCTAssertNil(copy.shots[0].continuityIssue(in: copy))
        XCTAssertEqual(copy.editBeats.map(\.start), [0,3])
        XCTAssertEqual(copy.editBeats.map(\.end), [3,11])
        p.characters[0].wardrobeTag = "蓝色工作服"
        XCTAssertTrue(p.shots[0].continuityIssue(in: p)?.contains("服装") == true)
        p.sceneLibrary[0].keyProps = "黄文件夹"
        XCTAssertTrue(p.shots[0].continuityIssue(in: p)?.contains("道具") == true)
        XCTAssertNil(p.shots[1].continuityIssue(in: p))
        XCTAssertEqual(p.editBeats.first?.status, "需核对")
        XCTAssertEqual(p.shots[1], b)
        p.shots[0].pendingGatewayJobID = "demo"
        XCTAssertEqual(p.editBeats.first?.status, "待确认")
    }
}
