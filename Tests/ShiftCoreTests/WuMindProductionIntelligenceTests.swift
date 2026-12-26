import XCTest
@testable import ShiftCore

final class WuMindProductionIntelligenceTests: XCTestCase {

    private func makeCourtDramaProject() -> WuMindShortDramaProject {
        let emperor = WuMindDramaCharacter(name: "皇帝", roleSummary: "九五之尊", appearanceTag: "明黄龙袍", voicePreset: .deepMale)
        let prince = WuMindDramaCharacter(name: "太子", roleSummary: "锐气储君", appearanceTag: "玄青蟒袍", voicePreset: .steadyMale)
        let minister = WuMindDramaCharacter(name: "丞相", roleSummary: "老谋深算", appearanceTag: "绯红官袍", voicePreset: .deepMale)

        let shot1 = WuMindDramaShot(
            title: "金殿呈诏",
            cameraFraming: .medium,
            sceneSetting: "金銮殿烛火冷青",
            sceneGroup: "金銮殿",
            actionBeat: "太子步入大殿亮出缺角玉玺",
            emotionTone: "冷峻",
            storyBeatTag: "黄金钩子",
            visualPrompt: "太子高举缺角玉玺指向丞相",
            dialogue: "丞相，这枚假诏印迹你作何解释？",
            characterID: prince.id,
            appearingCharacterIDs: [prince.id, minister.id],
            durationSeconds: 6.0
        )
        let shot2 = WuMindDramaShot(
            title: "丞相失色",
            cameraFraming: .closeUp,
            sceneSetting: "金銮殿烛火冷青",
            sceneGroup: "金銮殿",
            actionBeat: "丞相浑身一震冷笑辩解",
            emotionTone: "阴冷",
            storyBeatTag: "反转高潮",
            visualPrompt: "丞相眼神闪躲后冷笑抬头",
            dialogue: "殿下血口喷人，老臣忠心耿耿。",
            characterID: minister.id,
            appearingCharacterIDs: [minister.id, emperor.id],
            durationSeconds: 6.0
        )
        let shot3 = WuMindDramaShot(
            title: "天子拍案",
            cameraFraming: .wide,
            sceneSetting: "金銮殿烛火冷青",
            sceneGroup: "金銮殿",
            actionBeat: "皇帝起身拍案震怒",
            emotionTone: "暴怒",
            storyBeatTag: "收尾悬念",
            visualPrompt: "皇帝居高临下俯视百官",
            dialogue: "来人，搜查相府密室！",
            characterID: emperor.id,
            appearingCharacterIDs: [emperor.id, minister.id, prince.id],
            durationSeconds: 5.0
        )

        let stageMap = WuMindSceneStageMap(
            actors: [
                WuMindStageActorPlacement(actorName: "太子", x: 0.25, y: 0.45, facingDegrees: 0),
                WuMindStageActorPlacement(actorName: "丞相", x: 0.75, y: 0.45, facingDegrees: 180)
            ],
            props: [WuMindStageProp(name: "缺角玉玺", x: 0.30, y: 0.45, holderActorName: "太子")],
            cameraRigs: [WuMindStageCameraRig(label: "主机位", x: 0.5, y: 0.85, lookAtX: 0.5, lookAtY: 0.45, lensMM: 50)],
            keyLightDegrees: 45,
            lightingMood: "金殿冷暖侧逆光"
        )
        let scene = WuMindDramaSceneAsset(name: "金銮殿", layoutDescription: "龙椅居中", stageMap: stageMap)

        let bible = WuMindStoryBible(
            seriesTitle: "一纸假诏",
            timelineSummary: "元熙十二年冬夜",
            characters: [
                WuMindCharacterLoreState(actorName: "太子", status: .alive, hiddenSecrets: ["手握先帝密旨"]),
                WuMindCharacterLoreState(actorName: "丞相", status: .alive, relationshipsSummary: "暗中与北境勾结")
            ],
            props: [WuMindPlotPropOwnership(propName: "缺角玉玺", ownerActorName: "太子")],
            foreshadows: [WuMindStoryForeshadow(title: "北境密信去向", introducedEpisode: 1, isResolved: false)]
        )

        return WuMindShortDramaProject(
            title: "一纸假诏",
            premise: "太子金殿揭穿丞相伪造圣旨",
            genre: .ancient,
            targetDurationSeconds: 60,
            characters: [emperor, prince, minister],
            shots: [shot1, shot2, shot3],
            sceneLibrary: [scene],
            storyBible: bible
        )
    }

    func testVirtualStudio180AxisGuardAndPromptCompilation() {
        let project = makeCourtDramaProject()
        let stageMap = project.sceneLibrary[0].stageMap!
        let rigA = WuMindStageCameraRig(label: "A", x: 0.5, y: 0.85, lookAtX: 0.5, lookAtY: 0.45)
        let rigSameSide = WuMindStageCameraRig(label: "B", x: 0.3, y: 0.75, lookAtX: 0.7, lookAtY: 0.45)
        let rigCrossed = WuMindStageCameraRig(label: "C", x: 0.5, y: 0.15, lookAtX: 0.5, lookAtY: 0.45)

        XCTAssertFalse(WuMindProductionIntelligence.audit180DegreeAxis(previousRig: rigA, currentRig: rigSameSide, stageMap: stageMap).didCross180Axis)
        let crossed = WuMindProductionIntelligence.audit180DegreeAxis(previousRig: rigA, currentRig: rigCrossed, stageMap: stageMap)
        XCTAssertTrue(crossed.didCross180Axis)
        XCTAssertNotNil(crossed.suggestedMirroredY)
        XCTAssertGreaterThan(crossed.suggestedMirroredY ?? 0, 0.5)

        let compiled = WuMindProductionIntelligence.compileStageBlockingPrompt(stageMap: stageMap, cameraRig: rigA, appearingActorNames: ["太子", "丞相"])
        XCTAssertTrue(compiled.contains("画左"))
        XCTAssertTrue(compiled.contains("画右"))
        XCTAssertTrue(compiled.contains("缺角玉玺"))
    }

    func testSilentActorReactionCuesAutoFill() {
        let project = makeCourtDramaProject()
        let cues = WuMindProductionIntelligence.ensureReactionCuesForSilentActors(shot: project.shots[0], characters: project.characters)
        XCTAssertEqual(cues.count, 2)
        XCTAssertTrue(cues.contains(where: { $0.actorName == "太子" && $0.isSpeaking }))
        XCTAssertTrue(cues.contains(where: { $0.actorName == "丞相" && !$0.isSpeaking }))
        let text = WuMindProductionIntelligence.compilePerformanceDirectionPrompt(cues: cues)
        XCTAssertTrue(text.contains("闭口反应"))
    }

    func testStoryBibleDetectsDeceasedResurrectionAndSecretLeak() {
        var project = makeCourtDramaProject()
        project.storyBible.characters[1].status = .dead
        project.shots[1].dialogue = "我早知你手握先帝密旨！"
        project.episodeNumber = 4

        let conflicts = WuMindProductionIntelligence.auditLoreConsistency(project: project)
        XCTAssertTrue(conflicts.contains(where: { $0.severity == .error && $0.title.contains("已故") }))
        XCTAssertTrue(conflicts.contains(where: { $0.title.contains("秘密") }))
        XCTAssertTrue(conflicts.contains(where: { $0.title.contains("伏笔") }))
    }

    func testQualifiedCostRoutingAndCrossModelCompiler() {
        let project = makeCourtDramaProject()
        let cheap = WuMindCandidateVideoModelSpec(modelID: "cheap-flaky", displayName: "廉价", yuanPerSecondByRes: [.hd720: 0.5], allowedDurations: [5, 10])
        let reliable = WuMindCandidateVideoModelSpec(modelID: "kling-v3-omni", displayName: "可灵", yuanPerSecondByRes: [.hd720: 0.8], allowedDurations: [5, 10], supportsV2V: true)
        let lb = [
            WuMindModelQualityRecord(modelID: "cheap-flaky", sceneCategory: .multiDialogue, attempts: 6, passedCount: 1, rawYuanPerSecond: 0.5),
            WuMindModelQualityRecord(modelID: "kling-v3-omni", sceneCategory: .multiDialogue, attempts: 6, passedCount: 6, rawYuanPerSecond: 0.8)
        ]
        let decisions = WuMindProductionIntelligence.recommendShotRouting(for: project, availableModels: [cheap, reliable], leaderboard: lb)
        XCTAssertEqual(decisions.count, 3)
        XCTAssertEqual(decisions[0].recommendedModelID, "kling-v3-omni")

        let blockedV2V = WuMindProductionIntelligence.compileModelInstruction(
            shot: project.shots[0], project: project, modelID: "doubao-seedance-2-6-flash",
            resolution: .hd720, durationSeconds: 6, requiresV2V: true
        )
        XCTAssertFalse(blockedV2V.isReadyToSubmit)
        XCTAssertFalse(blockedV2V.blockingErrors.isEmpty)

        let okMask = WuMindProductionIntelligence.compileModelInstruction(
            shot: project.shots[0], project: project, modelID: "kling-v3-omni",
            resolution: .hd720, durationSeconds: 5, requiresRegionMask: true, klingOfficialDirect: true
        )
        XCTAssertTrue(okMask.isReadyToSubmit)
    }

    func testNonDestructiveRepairDiffMultiStyleCutAndNLDirector() {
        let project = makeCourtDramaProject()
        var subtitleOnly = project.shots[0]
        subtitleOnly.subtitleText = "微调标点！"
        let subDiff = WuMindProductionIntelligence.analyzeScriptEditImpact(oldShot: project.shots[0], newShot: subtitleOnly, project: project)
        XCTAssertEqual(subDiff.recommendedLevel, .subtitleOnly)
        XCTAssertEqual(subDiff.localRepairCostYuan, 0)

        var dialogueOnly = project.shots[0]
        dialogueOnly.dialogue = "丞相，你的把戏到此为止。"
        let dubDiff = WuMindProductionIntelligence.analyzeScriptEditImpact(oldShot: project.shots[0], newShot: dialogueOnly, project: project)
        XCTAssertEqual(dubDiff.recommendedLevel, .audioAndLipSync)
        XCTAssertGreaterThan(dubDiff.savingsYuan, 2.0)

        let suspense = WuMindProductionIntelligence.applyDirectorCutStyle(.suspenseSlow, to: project)
        XCTAssertEqual(suspense.bgmTrackPreset, .suspensePulse)
        XCTAssertEqual(suspense.postGradePreset, .noirSuspense)

        let nlPlan = WuMindProductionIntelligence.parseNLDirectorCommand("第2镜多留2秒，切换冷峻暗黑调色", project: project)
        XCTAssertEqual(nlPlan.actions.count, 2)
        let applied = WuMindProductionIntelligence.applyNLDirectorCommand(nlPlan, to: project)
        XCTAssertEqual(applied.shots[1].durationSeconds, 8.0, accuracy: 0.01)
        XCTAssertEqual(applied.postGradePreset, .noirSuspense)
    }


    private func mediaFixture() throws -> (WuMindShortDramaProject, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var project = makeCourtDramaProject()
        let take = WuMindShotTake(takeNumber: 1, engine: .seedance, modelID: "fixture", promptUsed: "",
                                  revisionNote: "", videoFilename: "take & one.mp4", durationSeconds: 6,
                                  estimatedCostYuan: 4, usedReferenceImage: false, gatewayJobID: "job",
                                  billedSeconds: 6, actualCostYuan: 3)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent(take.videoFilename))
        project.shots[0].takes = [take]
        project.shots[0].activeTakeID = take.id
        project.shots[0].pendingGatewayJobID = "pending"
        project.shots[0].pendingIdempotencyKey = "original"
        project.shots[0].pendingSubmittedAt = Date()
        return (project, folder)
    }

    func testReusingShotDetachesPaidJobAndOwnsItsFile() throws {
        let (project, folder) = try mediaFixture()
        let original = project.shots[0]
        let copy = try WuMindDramaMediaTransfer.clone(original, from: folder, into: folder)
        XCTAssertNotEqual(original.id, copy.id)
        XCTAssertFalse(copy.hasPendingVideo)
        XCTAssertNil(copy.pendingSubmittedAt)
        XCTAssertTrue(original.hasPendingVideo)
        let take = try XCTUnwrap(copy.activeTake)
        XCTAssertNotEqual(take.id, original.activeTakeID)
        XCTAssertNil(take.gatewayJobID)
        XCTAssertEqual(take.actualCostYuan, 0)
        XCTAssertEqual(take.estimatedCostYuan, 0)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(try XCTUnwrap(original.activeTake).videoFilename))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(take.videoFilename)), Data([1, 2, 3]))
        XCTAssertThrowsError(try WuMindDramaMediaTransfer.clone(original, from: folder, into: folder))
    }

    func testTimelineFolderIncludesOnlyActiveMediaAndRealSubtitleCues() throws {
        var (project, folder) = try mediaFixture()
        project.globalSubtitlesEnabled = true
        project.shots[0].subtitleEnabled = false
        project.shots[0].subtitleText = "disabled"
        project.shots[0].userDidCustomTrim = true
        project.shots[0].trimStartSeconds = 1
        project.shots[0].trimEndSeconds = 4
        project.shots[1].subtitleText = "visible"
        project.shots[1].subtitleEnabled = true
        project.shots[1].takes = []
        project.shots[2].takes = project.shots[0].takes
        project.shots[2].subtitleEnabled = false
        try Data([4]).write(to: folder.appendingPathComponent("unused.mp4"))
        let dir = try WuMindDramaMediaTransfer.stage(project, media: folder, temporary: folder)
        let xml = try String(contentsOf: dir.appendingPathComponent("project.fcpxml"), encoding: .utf8)
        XCTAssertTrue(xml.contains("src=\"media/shot_1.mp4\""))
        XCTAssertTrue(xml.contains("start=\"30/30s\" duration=\"90/30s\""))
        XCTAssertTrue(xml.contains("<gap "))
        XCTAssertFalse(xml.contains("shot_2.mp4"))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("media").path)
        XCTAssertEqual(files, ["shot_1.mp4"])
        let captions = try String(contentsOf: dir.appendingPathComponent("subtitles.srt"), encoding: .utf8)
        XCTAssertTrue(captions.hasPrefix("1\n00:00:03,000 --> "))
        XCTAssertTrue(captions.contains("visible"))
        XCTAssertFalse(captions.contains("disabled"))
        let json = try Data(contentsOf: dir.appendingPathComponent("timeline_manifest.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let clips = try XCTUnwrap(root["clips"] as? [[String: Any]])
        XCTAssertEqual(clips[0]["sourceStartSeconds"] as? Double, 1)
        XCTAssertEqual(clips[2]["fileName"] as? String, "shot_1.mp4")
    }

    func testExportRejectsBrokenOrEscapedMediaWithoutLeavingPartialFiles() throws {
        var (project, folder) = try mediaFixture()
        let manager = FileManager.default
        try manager.createSymbolicLink(at: folder.appendingPathComponent("link.mp4"),
                                       withDestinationURL: folder.appendingPathComponent("take & one.mp4"))
        try Data().write(to: folder.appendingPathComponent("empty.mp4"))
        let before = try manager.contentsOfDirectory(atPath: folder.path).sorted()
        for filename in ["../take.mp4", "missing.mp4", "link.mp4", "empty.mp4"] {
            project.shots[0].takes[0].videoFilename = filename
            XCTAssertThrowsError(try WuMindDramaMediaTransfer.stage(project, media: folder, temporary: folder))
            XCTAssertThrowsError(try WuMindDramaMediaTransfer.clone(project.shots[0], from: folder, into: folder))
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), before)
    }

    func testSemanticAssetSearchAndFCPXMLExport() {
        let project = makeCourtDramaProject()
        let hits = WuMindProductionIntelligence.searchSeriesAssets(query: "冷笑", across: [project])
        XCTAssertEqual(hits.first?.shotIndex, 1)

        let xml = WuMindProductionIntelligence.exportFCPXML(project: project)
        XCTAssertTrue(xml.contains("<fcpxml version=\"1.10\">"))
        XCTAssertTrue(xml.contains("金殿呈诏"))
    }

    func testWaveBSceneMergeSplitV2VDeconstructMultilingualPromoAndRegionGate() {
        var project = makeCourtDramaProject()
        let candidates = WuMindWaveBProduction.analyzeSceneMergeCandidates(project: project, modelLongTakePassRate: 0.78, yuanPerSecond: 0.72)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].isRecommended)

        let risky = WuMindWaveBProduction.analyzeSceneMergeCandidates(project: project, modelLongTakePassRate: 0.45, yuanPerSecond: 0.72)
        XCTAssertFalse(risky[0].isRecommended)

        project = WuMindWaveBProduction.splitLongTakeAcrossShots(
            project: project,
            shotIDs: candidates[0].shotIDs,
            takeFileName: "merged_court.mp4",
            totalClipDuration: 17.0,
            modelID: "kling-v3-omni",
            costYuan: 12.0
        )
        XCTAssertEqual(project.shots[0].trimStartSeconds, 0.0, accuracy: 0.1)
        XCTAssertEqual(project.shots[2].trimEndSeconds, 17.0, accuracy: 0.2)

        XCTAssertFalse(WuMindWaveBProduction.validateV2VSupport(modelID: "wan3.0-video", klingOfficialDirect: false).supported)
        XCTAssertTrue(WuMindWaveBProduction.validateV2VSupport(modelID: "kling-v3-omni", klingOfficialDirect: true).supported)
        XCTAssertFalse(WuMindWaveBProduction.validateRegionEditSupport(modelID: "kling-v3-omni", klingOfficialDirect: false).supported)
        XCTAssertTrue(WuMindWaveBProduction.validateRegionEditSupport(modelID: "kling-v3-omni", klingOfficialDirect: true).supported)

        let breakdownJSON = "{\"sourceTitle\":\"demo\",\"totalDurationSeconds\":12,\"avgShotLength\":4,\"pacingStyle\":\"强反转\",\"beats\":[{\"index\":1,\"startSeconds\":0,\"endSeconds\":4,\"framing\":\"特写\",\"cameraMotion\":\"急推\",\"pacingNote\":\"钩子\",\"conflictBeat\":\"危机\"}]}"
        XCTAssertEqual(WuMindWaveBProduction.parseReferenceBreakdown(from: breakdownJSON)?.beats.count, 1)

        let mlJSON = "{\"items\":[{\"shotIndex\":1,\"translated\":\"Minister, explain this forged seal now!\"}]}"
        let tracks = WuMindWaveBProduction.parseLocalizedDialogues(from: mlJSON, project: project, language: .enUS)
        XCTAssertNotNil(tracks[project.shots[0].id])
        XCTAssertTrue(tracks[project.shots[0].id]?.withinTimingBudget == true)

        let promo = WuMindWaveBProduction.buildPromoPlan(project: project, cutKind: .trailer15s)
        XCTAssertFalse(promo.selectedShotIDs.isEmpty)
        XCTAssertEqual(promo.platformSpecs.count, 3)
    }
}
