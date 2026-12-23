import XCTest
@testable import ShiftCore

final class WuMindProVideoModelsTests: XCTestCase {
    func testCharacterAssetCodableAndDramaBridge() throws {
        let asset = WuMindCharacterAsset(
            name: "林晚",
            roleSummary: "女主 · 冷静机智",
            wardrobeNotes: "黑色风衣与银色耳坠",
            appearancePrompt: "东亚年轻女性，高马尾，电影质感轮廓光",
            voicePreset: .warmFemale,
            frontPortraitBase64: "data:image/png;base64,FRONT",
            sidePortraitBase64: "data:image/png;base64,SIDE",
            fullBodyPortraitBase64: nil
        )
        XCTAssertEqual(asset.turnaroundCount, 2)
        XCTAssertEqual(asset.primaryPortraitBase64, "data:image/png;base64,FRONT")
        XCTAssertEqual(asset.allReferenceImagesBase64.count, 2)

        let data = try JSONEncoder().encode(asset)
        let decoded = try JSONDecoder().decode(WuMindCharacterAsset.self, from: data)
        XCTAssertEqual(decoded, asset)

        let dramaChar = decoded.toDramaCharacter()
        XCTAssertEqual(dramaChar.name, "林晚")
        XCTAssertEqual(dramaChar.referenceImageBase64, "data:image/png;base64,FRONT")
        XCTAssertTrue(dramaChar.appearanceTag.contains("黑色风衣"))

        let roundTripped = WuMindCharacterAsset.from(dramaChar)
        XCTAssertEqual(roundTripped.name, "林晚")
        XCTAssertEqual(roundTripped.frontPortraitBase64, "data:image/png;base64,FRONT")
    }

    func testCameraControl6AxisClampingAndFallback() {
        let cam = WuMindCameraControl6Axis(horizontal: 15, vertical: -12, pan: 3, tilt: 0, roll: 0, zoom: 5)
        XCTAssertEqual(cam.horizontal, 10)
        XCTAssertEqual(cam.vertical, -10)
        XCTAssertFalse(cam.isNeutral)
        let directive = cam.promptFallbackDirective ?? ""
        XCTAssertTrue(directive.contains("向右平移"))
        XCTAssertTrue(directive.contains("向下降镜"))
        XCTAssertTrue(directive.contains("向前推进"))
        XCTAssertTrue(WuMindCameraControl6Axis.neutral.isNeutral)
        XCTAssertNil(WuMindCameraControl6Axis.neutral.promptFallbackDirective)
    }

    func testMotionBrushPayloadVectorInferenceAndCodable() throws {
        let payload = WuMindMotionBrushPayload(
            strokes: [
                WuMindMotionBrushStroke(points: [
                    WuMindBrushPoint(x: 0.1, y: 0.8),
                    WuMindBrushPoint(x: 0.8, y: 0.2),
                ]),
            ],
            staticRegionBoxes: [
                WuMindNormalizedRect(x: 0.0, y: 0.0, width: 0.3, height: 0.3),
            ]
        )
        XCTAssertFalse(payload.isEmpty)
        XCTAssertEqual(payload.strokeCount, 1)
        let hint = payload.promptFallbackDirective ?? ""
        XCTAssertTrue(hint.contains("向右"))
        XCTAssertTrue(hint.contains("向上"))
        XCTAssertTrue(hint.contains("静止区域"))

        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(WuMindMotionBrushPayload.self, from: data)
        XCTAssertEqual(decoded, payload)
    }

    func testOfficialChannelStatusDecoding() throws {
        let raw = """
        {
          "officialChannels": {
            "klingDirect": true,
            "volcengineArkDirect": false,
            "aihubmix": true
          },
          "supportedProFeatures": {
            "lipSync": true,
            "nativeVideoExtend": true,
            "lastFrameExtendFallback": true,
            "motionBrush": true,
            "cameraControl6Axis": true,
            "arkLastFrameChain": false
          }
        }
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(WuMindOfficialChannelStatus.self, from: raw)
        XCTAssertTrue(status.hasAnyOfficialDirect)
        XCTAssertTrue(status.supportedProFeatures.lipSync)
        XCTAssertTrue(status.supportedProFeatures.motionBrush)
        XCTAssertFalse(status.officialChannels.volcengineArkDirect)
    }
}
