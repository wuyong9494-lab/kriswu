import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindShortDramaEngineTests: XCTestCase {

    // MARK: - Crypto & Kling HS256 JWT

    func testSHA256AndHMACSHA256MatchStandardVectors() {
        // FIPS 180-4 SHA-256("abc")
        let shaHex = WuMindJWTAuth.sha256(Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(shaHex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        // RFC 4231 Test Case 2: key = "Jefe", data = "what do ya want for nothing?"
        let hmacHex = WuMindJWTAuth.hmacSHA256(
            key: Data("Jefe".utf8),
            message: Data("what do ya want for nothing?".utf8)
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hmacHex, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    }

    func testKlingHS256JWTStructureAndSignature() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let jwt = try WuMindJWTAuth.makeKlingHS256JWT(
            accessKey: "ak_test_123",
            secretKey: "sk_secret_456",
            issuedAt: fixedDate,
            ttlSeconds: 1800
        )
        let parts = jwt.split(separator: ".")
        XCTAssertEqual(parts.count, 3)

        func decodeB64URL(_ s: Substring) -> Data? {
            var str = String(s).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while str.count % 4 != 0 { str.append("=") }
            return Data(base64Encoded: str)
        }

        let headerJSON = String(data: try XCTUnwrap(decodeB64URL(parts[0])), encoding: .utf8)
        let payloadJSON = String(data: try XCTUnwrap(decodeB64URL(parts[1])), encoding: .utf8)
        XCTAssertEqual(headerJSON, "{\"alg\":\"HS256\",\"typ\":\"JWT\"}")
        XCTAssertEqual(payloadJSON, "{\"iss\":\"ak_test_123\",\"exp\":1700001800,\"nbf\":1699999995}")

        let expectedSig = WuMindJWTAuth.base64URLEncode(
            WuMindJWTAuth.hmacSHA256(
                key: Data("sk_secret_456".utf8),
                message: Data("\(parts[0]).\(parts[1])".utf8)
            )
        )
        XCTAssertEqual(String(parts[2]), expectedSig)
    }

    // MARK: - Official Seedance & Kling Clients (Mocked Transport)

    private static var fakeValidMP4: Data {
        // Minimal valid ISO BMFF ftyp header (16 bytes)
        Data([0x00, 0x00, 0x00, 0x10, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d, 0x00, 0x00, 0x02, 0x00])
    }

    func testVolcengineArkSeedanceSubmitPollAndCDNIsolation() async throws {
        let state = LockedArray<URLRequest>()
        let mp4Bytes = Self.fakeValidMP4

        let client = VolcengineArkSeedanceClient(pollIntervalNanoseconds: 1_000_000, maxPollAttempts: 5) { req in
            state.append(req)
            let url = try XCTUnwrap(req.url)
            if url.path == "/api/v3/contents/generations/tasks", req.httpMethod == "POST" {
                let json = #"{"id":"cgt-20261124-001","status":"queued"}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.path == "/api/v3/contents/generations/tasks/cgt-20261124-001", req.httpMethod == "GET" {
                let json = #"{"id":"cgt-20261124-001","status":"succeeded","content":{"video_url":"https://tos-cdn.volces.example/shot4.mp4"}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.host == "tos-cdn.volces.example" {
                return (mp4Bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("Unexpected request URL: \(url)")
            throw URLError(.badURL)
        }

        let result = try await client.generate(
            prompt: "暴雨夜监控中心近景推镜",
            aspectRatio: .portrait9x16,
            durationSeconds: 5,
            resolution: .hd720,
            referenceImageBase64: "AAAA",
            config: .init(apiKey: "ark-key-secret", modelID: "ep-2026-seedance")
        )

        XCTAssertEqual(result, mp4Bytes)
        let captured = state.snapshot()
        XCTAssertEqual(captured.count, 3)
        XCTAssertEqual(captured[0].value(forHTTPHeaderField: "Authorization"), "Bearer ark-key-secret")
        let submitBody = String(data: try XCTUnwrap(captured[0].httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(submitBody.contains("ep-2026-seedance"))
        XCTAssertTrue(submitBody.contains("data:image/jpeg;base64,AAAA"))
        XCTAssertTrue(submitBody.contains("--ratio 9:16"))
        // CDN download MUST NOT leak Ark API key
        XCTAssertNil(captured[2].value(forHTTPHeaderField: "Authorization"))
    }

    func testKlingDirectUsesSelectedOmniModelAndReturnsReceiptBeforePolling() async throws {
        let credential = UUID().uuidString
        for model in ["kling-v3-omni", "kling-video-o1"] {
            let urls = LockedArray<String>()
            let receipt = LockedArray<String>()
            let progress = LockedArray<String>()
            let bytes = Self.fakeValidMP4
            let c = KlingOfficialVideoClient(pollIntervalNanoseconds: 0, maxPollAttempts: 1) { request in
                let url = try XCTUnwrap(request.url)
                urls.append(url.path)
                let reply: Data
                if request.httpMethod == "POST" {
                    XCTAssertEqual(url.path, "/v1/videos/omni-video")
                    XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + credential)
                    let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String:Any])
                    XCTAssertEqual(payload["model_name"] as? String, model)
                    XCTAssertEqual((payload["image_list"] as? [[String:String]])?.first?["image_url"], "BBBB")
                    XCTAssertNil(payload["image"])
                    reply = Data(#"{"code":0,"data":{"task_id":"k-17","task_status":"submitted"}}"#.utf8)
                } else if url.host == "cdn.example.org" {
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    reply = bytes
                } else {
                    XCTAssertEqual(receipt.snapshot(), ["k-17"])
                    XCTAssertEqual(progress.snapshot().first, "k-17")
                    reply = Data(#"{"code":0,"data":{"task_id":"k-17","task_status":"succeed","task_result":{"videos":[{"id":1,"url":"https://cdn.example.org/o.mp4","duration":5}]}}}"#.utf8)
                }
                return (reply, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let result = try await c.generate(prompt: "城市天际线", referenceImageBase64: "data:image/png;base64,BBBB",
                config: .init(apiKey: "Bearer " + credential, modelName: model, baseURL: "https://mock.example.org/v1/"),
                onSubmitted: { receipt.append($0) }, onProgress: { if let id = $0.jobID { progress.append(id) } })
            XCTAssertEqual(result, bytes)
            XCTAssertEqual(urls.snapshot(), ["/v1/videos/omni-video", "/v1/videos/omni-video/k-17", "/o.mp4"])
        }
    }

    func testKlingResumeAfterInterruptionDoesNotResubmit() async throws {
        let log = LockedArray<String>()
        let ids = LockedArray<String>()
        let bytes = Self.fakeValidMP4
        let config = KlingOfficialVideoClient.Config(apiKey: UUID().uuidString, modelName: "kling-v3",
                                                     baseURL: "https://mock.example.org/v1/videos/text2video")
        let client = KlingOfficialVideoClient(pollIntervalNanoseconds: 0) { request in
            let url = try XCTUnwrap(request.url)
            log.append((request.httpMethod ?? "?") + " " + url.path)
            let reply: Data
            switch log.snapshot().count {
            case 1: reply = Data(#"{"code":0,"data":{"task_id":"original","task_status":"submitted"}}"#.utf8)
            case 2: throw URLError(.networkConnectionLost)
            case 3: reply = Data(#"{"code":0,"data":{"task_id":"original","task_status":"succeed","task_result":{"videos":[{"url":"https://cdn.example.org/out.mp4"}]}}}"#.utf8)
            default: reply = bytes
            }
            return (reply, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await client.generate(prompt: "城市", config: config, onSubmitted: { ids.append($0) })
            XCTFail("Expected interruption")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }
        let id = try XCTUnwrap(ids.snapshot().first)
        let video = try await client.resume(taskID: id, imageToVideo: false, config: config)
        XCTAssertEqual(video, bytes)
        XCTAssertEqual(log.snapshot(), ["POST /v1/videos/text2video", "GET /v1/videos/text2video/original",
                                         "GET /v1/videos/text2video/original","GET /out.mp4"])
    }

    func testKlingResumeRejectsInvalidReceiptsAndNeverLeaksServerPayload() async throws {
        let sent = LockedArray<String>()
        let id = UUID().uuidString
        let config = KlingOfficialVideoClient.Config(apiKey: id)
        let client = KlingOfficialVideoClient(pollIntervalNanoseconds: 0, maxPollAttempts: 1) { req in
            let url = try XCTUnwrap(req.url)
            sent.append(url.path)
            XCTAssertEqual(req.httpMethod, "GET")
            let response = url.lastPathComponent == "denied" ? id :
                (url.lastPathComponent == "wrong" ? #"{"code":0,"data":{"task_id":"unrelated","task_status":"failed"}}"# :
                 #"{"code":0,"data":{"task_id":"ended","task_status":"failed"}}"#)
            let status = url.lastPathComponent == "denied" ? 403 : 200
            return (Data(response.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        for job in ["", "../other", "wrong", "denied", "ended"] {
            do {
                _ = try await client.resume(taskID: job, imageToVideo: true, config: config)
                XCTFail("Unexpected success")
            } catch {
                XCTAssertEqual(error is KlingOfficialVideoClient.TaskFailure, job == "ended")
                XCTAssertFalse(error.localizedDescription.contains(id))
            }
        }
        XCTAssertEqual(sent.snapshot(), ["wrong", "denied", "ended"].map { "/v1/videos/image2video/" + $0 })
    }

    func testKlingOfficialClientRoutesImage2VideoAndIsolatesJWTFromCDN() async throws {
        let state = LockedArray<URLRequest>()
        let mp4Bytes = Self.fakeValidMP4

        let client = KlingOfficialVideoClient(pollIntervalNanoseconds: 1_000_000, maxPollAttempts: 5) { req in
            state.append(req)
            let url = try XCTUnwrap(req.url)
            if url.path == "/v1/videos/image2video", req.httpMethod == "POST" {
                let json = #"{"code":0,"message":"ok","data":{"task_id":"kl-998","task_status":"submitted"}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.path == "/v1/videos/image2video/kl-998", req.httpMethod == "GET" {
                let json = #"{"code":0,"message":"ok","data":{"task_id":"kl-998","task_status":"succeed","task_result":{"videos":[{"id":"v1","url":"https://cdn.klingai.example/kl998.mp4","duration":"5"}]}}}"#
                return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            if url.host == "cdn.klingai.example" {
                return (mp4Bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("Unexpected request URL: \(url)")
            throw URLError(.badURL)
        }

        let result = try await client.generate(
            prompt: "走廊监控视角特写，冷蓝雨夜",
            aspectRatio: .portrait9x16,
            durationSeconds: 5,
            referenceImageBase64: "data:image/png;base64,BBBB",
            config: .init(accessKey: "ak_demo", secretKey: "sk_demo", modelName: "kling-v1-6", mode: "pro")
        )

        XCTAssertEqual(result, mp4Bytes)
        let captured = state.snapshot()
        XCTAssertEqual(captured.count, 3)
        let authHeader = try XCTUnwrap(captured[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(authHeader.hasPrefix("Bearer "))
        XCTAssertEqual(authHeader.dropFirst("Bearer ".count).split(separator: ".").count, 3)

        let submitBody = String(data: try XCTUnwrap(captured[0].httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(submitBody.contains("\"image\":\"BBBB\""))
        XCTAssertTrue(submitBody.contains("\"aspect_ratio\":\"9:16\""))
        // CDN download MUST NOT leak Kling JWT
        XCTAssertNil(captured[2].value(forHTTPHeaderField: "Authorization"))
    }

    // MARK: - Storyboard, Selective Single-Shot Reshoot & Timeline Math

    func testSelectiveSingleShotReshootPreservesDialogueVoiceOldTakesAndRestOfTimeline() throws {
        var project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .seedance)
        XCTAssertEqual(project.shots.count, 6)
        XCTAssertEqual(WuMindShortDramaEngine.totalTrimmedDuration(for: project), 36.0)

        let shot4Original = project.shots[3]
        let shot1Before = project.shots[0]
        let shot5Before = project.shots[4]

        // Take 1 on Shot #4
        let take1 = WuMindShotTake(
            takeNumber: 1,
            engine: .seedance,
            modelID: "doubao-seedance-1-0-pro-250528",
            promptUsed: "初版中景",
            revisionNote: "首拍",
            videoFilename: "shot4_take1.mp4",
            durationSeconds: 6.0,
            estimatedCostYuan: 1.44,
            usedReferenceImage: true
        )
        project = WuMindShortDramaEngine.applySingleShotTake(
            project: project,
            shotID: shot4Original.id,
            take: take1
        )
        XCTAssertEqual(project.totalGenerations, 1)
        XCTAssertEqual(project.singleShotReshoots, 0)

        // Selective Reshoot ONLY on Shot #4: "换成近景，台词和声音不变"
        let char4 = project.character(for: project.shots[3])
        let plan = WuMindShortDramaEngine.composeReshootPrompt(
            shot: project.shots[3],
            instruction: "换成近景，台词和声音不变",
            keepDialogueAndVoice: true,
            character: char4,
            project: project
        )
        XCTAssertEqual(plan.updatedFraming, .closeUp)
        XCTAssertEqual(plan.preservedDialogue, shot4Original.dialogue)
        XCTAssertEqual(plan.preservedVoiceLabel, char4?.voicePreset.displayName)
        XCTAssertTrue(plan.finalGenerationPrompt.contains("近景"))

        let take2 = WuMindShotTake(
            takeNumber: 2,
            engine: .kling,
            modelID: "kling-v1-6",
            promptUsed: plan.finalGenerationPrompt,
            revisionNote: "换成近景，台词和声音不变",
            videoFilename: "shot4_take2.mp4",
            durationSeconds: 6.0,
            estimatedCostYuan: 1.80,
            usedReferenceImage: true
        )
        // Cross-engine consistency disclosure MUST warn when switching from Seedance to Kling
        let warning = WuMindShortDramaEngine.crossEngineConsistencyWarning(
            for: project,
            shotID: shot4Original.id,
            targetEngine: .kling
        )
        XCTAssertNotNil(warning)
        XCTAssertTrue(warning?.contains("无法保证") == true)

        project = WuMindShortDramaEngine.applySingleShotTake(
            project: project,
            shotID: shot4Original.id,
            take: take2,
            updatedFraming: plan.updatedFraming,
            updatedVisualPrompt: plan.updatedVisualPrompt,
            updatedDialogue: "不应被覆盖的台词",
            keepDialogueAndVoice: true
        )

        let shot4After = project.shots[3]
        XCTAssertEqual(shot4After.takes.count, 2, "旧版 Take 1 必须保留以便对比")
        XCTAssertEqual(shot4After.activeTake?.id, take2.id)
        XCTAssertEqual(shot4After.cameraFraming, .closeUp)
        XCTAssertEqual(shot4After.dialogue, shot4Original.dialogue, "锁定台词和声音不变时，台词不可改动")
        XCTAssertEqual(shot4After.characterID, shot4Original.characterID)
        XCTAssertEqual(project.shots[0], shot1Before, "其余镜头必须完全不动")
        XCTAssertEqual(project.shots[4], shot5Before, "其余镜头必须完全不动")
        XCTAssertEqual(project.totalGenerations, 2)
        XCTAssertEqual(project.singleShotReshoots, 1)
        XCTAssertEqual(project.estimatedTotalCostYuan, 3.24, accuracy: 0.01)

        // A/B switch back to Take 1 cleanly
        project = WuMindShortDramaEngine.switchActiveTake(project: project, shotID: shot4Original.id, takeID: take1.id)
        XCTAssertEqual(project.shots[3].activeTake?.id, take1.id)
    }

    func testTimelineReorderTrimClampingAndSubtitleCues() {
        var project = WuMindShortDramaEngine.sampleVerticalDrama()
        let firstID = project.shots[0].id
        let secondID = project.shots[1].id

        // Move shot 0 -> index 1
        project = WuMindShortDramaEngine.moveShot(project: project, fromIndex: 0, toIndex: 1)
        XCTAssertEqual(project.shots[0].id, secondID)
        XCTAssertEqual(project.shots[1].id, firstID)

        // Trim shot 0 to [1.0, 4.5] (3.5s) and disable subtitle on shot 1
        project = WuMindShortDramaEngine.updateTrim(project: project, shotID: secondID, trimStart: 1.0, trimEnd: 4.5)
        XCTAssertEqual(project.shots[0].trimmedDuration, 3.5, accuracy: 0.01)

        // Out-of-range trim safely clamps to >= 1.0s
        project = WuMindShortDramaEngine.updateTrim(project: project, shotID: firstID, trimStart: 5.8, trimEnd: 5.9)
        XCTAssertGreaterThanOrEqual(project.shots[1].trimmedDuration, 1.0)

        project.shots[1].subtitleEnabled = false
        let cues = WuMindShortDramaEngine.subtitleCues(for: project)
        XCTAssertEqual(cues.count, 5, "关闭第2镜字幕后仅导出其余5条字幕轨")
        XCTAssertEqual(cues[0].startSeconds, 0.0, accuracy: 0.01)
        XCTAssertEqual(cues[0].endSeconds, 3.5, accuracy: 0.01)
        // Cue after skipped shot starts right after shot 0 + shot 1 trimmed durations
        let expectedCue1Start = project.shots[0].trimmedDuration + project.shots[1].trimmedDuration
        XCTAssertEqual(cues[1].startSeconds, expectedCue1Start, accuracy: 0.05)

        // Global subtitle switch off -> empty cues
        project.globalSubtitlesEnabled = false
        XCTAssertTrue(WuMindShortDramaEngine.subtitleCues(for: project).isEmpty)
    }

    func testStoryboardJSONParsingWithMarkdownFenceAndFallback() {
        let fenced = """
        ```json
        {
          "title": "雾夜来电",
          "characters": [
            { "name": "苏澄", "roleSummary": "急诊医生", "appearanceTag": "白大褂，短发", "voice": "warmFemale" }
          ],
          "shots": [
            { "title": "第1镜", "framing": "近景", "cameraMovement": "缓推", "visualPrompt": "医院走廊冷光", "characterName": "苏澄", "dialogue": "这通电话来自三年前。", "durationSeconds": 5 }
          ]
        }
        ```
        """
        let parsed = WuMindShortDramaEngine.parseStoryboard(
            from: fenced,
            premise: "深夜急诊室接到三年前的求救电话",
            genre: .suspense,
            targetDurationSeconds: 30,
            defaultEngine: .kling
        )
        XCTAssertEqual(parsed.title, "雾夜来电")
        XCTAssertEqual(parsed.characters.count, 1)
        XCTAssertEqual(parsed.characters[0].voicePreset, .warmFemale)
        XCTAssertEqual(parsed.shots.count, 1)
        XCTAssertEqual(parsed.shots[0].cameraFraming, .closeUp)
        XCTAssertEqual(parsed.shots[0].preferredEngine, .kling)

        // Broken output falls back gracefully to a complete multi-shot storyboard
        let fallback = WuMindShortDramaEngine.parseStoryboard(
            from: "not json at all",
            premise: "电梯停电后陌生人拿出我的照片",
            genre: .suspense,
            targetDurationSeconds: 36,
            defaultEngine: .seedance
        )
        XCTAssertEqual(fallback.shots.count, 6)
        XCTAssertEqual(fallback.characters.count, 2)
    }

    func testSora2SixSecondTimelineGeneratesEightSecondsTrimsTo36sAndLabelsRoughCut() throws {
        var project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .sora2)
        XCTAssertEqual(project.shots.count, 6)
        XCTAssertEqual(WuMindShortDramaEngine.totalTrimmedDuration(for: project), 36.0, accuracy: 0.01)
        XCTAssertEqual(WuMindShortDramaEngine.renderedShotCount(for: project), 0)
        XCTAssertEqual(WuMindShortDramaEngine.exportKind(for: project), .roughCutPreview)
        XCTAssertEqual(WuMindShortDramaEngine.exportKind(for: project).title, "粗剪预览")

        // Shot 1 has 6.0s timeline, Sora 2 only allows [4, 8, 12] -> must plan 8s generation + trim to 6s, NEVER silently swap model
        let shot1 = project.shots[0]
        let plan = WuMindDramaVideoEngine.sora2.generationPlan(
            timelineSeconds: shot1.durationSeconds,
            aspectRatio: .portrait9x16,
            hasReferenceImage: true
        )
        XCTAssertEqual(plan.engine, .sora2)
        XCTAssertEqual(plan.timelineSeconds, 6.0, accuracy: 0.01)
        XCTAssertEqual(plan.generationDurationSeconds, 8)
        XCTAssertTrue(plan.needsTrimToTimeline)
        XCTAssertTrue(plan.requiresUserConfirmation)
        XCTAssertTrue(plan.canSubmit)
        XCTAssertEqual(plan.estimatedCostYuan, 5.76, accuracy: 0.01)
        XCTAssertTrue(plan.durationSummary.contains("生成 8 秒，剪入 6 秒"))
        XCTAssertNotNil(plan.referenceImageWarning, "选定不支持参考图的模型时必须立即提示，且不自动换模型")
        XCTAssertNotNil(plan.confirmationMessage)

        // Applying an 8s generated take to Shot 1 updates progress 0/6 -> 1/6 while keeping timeline strictly at 36.0s
        let take1 = WuMindShotTake(
            takeNumber: 1,
            engine: .sora2,
            modelID: "sora-2",
            promptUsed: shot1.visualPrompt,
            revisionNote: "首版生成",
            videoFilename: "shot1_take1.mp4",
            durationSeconds: Double(plan.generationDurationSeconds),
            estimatedCostYuan: plan.estimatedCostYuan,
            usedReferenceImage: false
        )
        let otherShotsBefore = Array(project.shots.dropFirst())
        project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: shot1.id, take: take1)
        XCTAssertEqual(WuMindShortDramaEngine.renderedShotCount(for: project), 1)
        XCTAssertEqual(project.shots[0].durationSeconds, 6.0, accuracy: 0.01)
        XCTAssertEqual(project.shots[0].trimmedDuration, 6.0, accuracy: 0.01)
        XCTAssertEqual(WuMindShortDramaEngine.totalTrimmedDuration(for: project), 36.0, accuracy: 0.01)
        XCTAssertEqual(Array(project.shots.dropFirst()), otherShotsBefore, "其余 5 镜严禁被改动")
        XCTAssertEqual(WuMindShortDramaEngine.exportKind(for: project), .roughCutPreview)

        // Single-shot reshoot replaces ONLY Shot 1 active take while keeping Take 1 for A/B rollback & total duration 36.0s
        let take2 = WuMindShotTake(
            takeNumber: 2,
            engine: .sora2,
            modelID: "sora-2",
            promptUsed: shot1.visualPrompt,
            revisionNote: "换成近景",
            videoFilename: "shot1_take2.mp4",
            durationSeconds: 8.0,
            estimatedCostYuan: 5.76,
            usedReferenceImage: false
        )
        project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: shot1.id, take: take2)
        XCTAssertEqual(project.shots[0].takes.count, 2)
        XCTAssertEqual(project.shots[0].activeTake?.id, take2.id)
        XCTAssertEqual(WuMindShortDramaEngine.renderedShotCount(for: project), 1)
        XCTAssertEqual(WuMindShortDramaEngine.totalTrimmedDuration(for: project), 36.0, accuracy: 0.01)
        XCTAssertEqual(Array(project.shots.dropFirst()), otherShotsBefore)

        // Once all 6 shots have generated takes, export kind upgrades from 粗剪预览 to 成片导出
        for shot in project.shots.dropFirst() {
            let t = WuMindShotTake(
                takeNumber: 1,
                engine: .sora2,
                modelID: "sora-2",
                promptUsed: shot.visualPrompt,
                revisionNote: "首版生成",
                videoFilename: "\(shot.id.uuidString).mp4",
                durationSeconds: 8.0,
                estimatedCostYuan: 5.76,
                usedReferenceImage: false
            )
            project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: shot.id, take: t)
        }
        XCTAssertEqual(WuMindShortDramaEngine.renderedShotCount(for: project), 6)
        XCTAssertEqual(WuMindShortDramaEngine.exportKind(for: project), .finalMaster)
        XCTAssertEqual(WuMindShortDramaEngine.totalTrimmedDuration(for: project), 36.0, accuracy: 0.01)
    }

    func testCharacterLockPromptsAndAudioDirectives() {
        let project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .seedance)
        let lin = project.characters[0]
        let shot = project.shots[0]

        XCTAssertFalse(project.visualStyleAnchor.isEmpty)
        XCTAssertTrue(project.autoLockCharacterPortraits)
        XCTAssertEqual(project.audioMode, .smartAuto)

        let portraitPrompt = WuMindShortDramaEngine.characterPortraitPrompt(for: lin, project: project)
        XCTAssertTrue(portraitPrompt.contains("3:4 竖版角色定妆照"))
        XCTAssertTrue(portraitPrompt.contains(lin.name))
        XCTAssertTrue(portraitPrompt.contains(lin.appearanceTag))
        XCTAssertTrue(portraitPrompt.contains(project.visualStyleAnchor))

        let kfPrompt = WuMindShortDramaEngine.shotKeyframePrompt(
            for: shot,
            character: lin,
            project: project,
            reshootInstruction: "改为近景特写"
        )
        XCTAssertTrue(kfPrompt.contains("严格锁脸锁装"))
        XCTAssertTrue(kfPrompt.contains(lin.appearanceTag))
        XCTAssertTrue(kfPrompt.contains("改为近景特写"))
        XCTAssertTrue(kfPrompt.contains(project.visualStyleAnchor))

        let genPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: lin,
            project: project,
            hasReferenceImage: true,
            requestNativeAudio: true
        )
        XCTAssertTrue(genPrompt.contains("统一画风锁定"))
        XCTAssertTrue(genPrompt.contains("【角色严格锁定｜禁止换脸换装】"))
        XCTAssertTrue(genPrompt.contains("首帧参考图锁定"))
        XCTAssertTrue(genPrompt.contains("【精准口型对白】"))
        XCTAssertTrue(genPrompt.contains(shot.dialogue))

        let noNativeAudioPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: lin,
            project: project,
            hasReferenceImage: false,
            requestNativeAudio: false
        )
        XCTAssertFalse(noNativeAudioPrompt.contains("首帧参考图锁定"))
        XCTAssertFalse(noNativeAudioPrompt.contains("【精准口型对白】"))
    }

    func testLegacyProjectCodableMigrationAndManagedReferenceSupport() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "旧版短剧",
          "premise": "测试旧存档兼容",
          "genre": "悬疑反转",
          "targetDurationSeconds": 36,
          "characters": [
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "name": "林岚",
              "roleSummary": "主角",
              "appearanceTag": "深蓝外套",
              "voicePreset": "brightFemale"
            }
          ],
          "shots": [
            {
              "id": "33333333-3333-3333-3333-333333333333",
              "title": "第1镜",
              "cameraFraming": "medium",
              "cameraMovement": "缓推",
              "visualPrompt": "暴雨监控室",
              "dialogue": "信号断了",
              "subtitleText": "信号断了",
              "characterID": "22222222-2222-2222-2222-222222222222",
              "durationSeconds": 6,
              "trimStartSeconds": 0,
              "trimEndSeconds": 6,
              "preferredEngine": "sora2",
              "takes": [
                {
                  "id": "44444444-4444-4444-4444-444444444444",
                  "takeNumber": 1,
                  "engine": "sora2",
                  "modelID": "sora-2",
                  "promptUsed": "p",
                  "revisionNote": "首版",
                  "videoFilename": "shot_1.mp4",
                  "durationSeconds": 8,
                  "estimatedCostYuan": 5.0,
                  "usedReferenceImage": false,
                  "createdAt": 0
                }
              ],
              "activeTakeID": "44444444-4444-4444-4444-444444444444",
              "subtitleEnabled": true
            }
          ],
          "globalSubtitlesEnabled": true,
          "globalVoiceoverEnabled": false,
          "totalGenerations": 1,
          "singleShotReshoots": 0,
          "estimatedTotalCostYuan": 5.0,
          "createdAt": 0,
          "updatedAt": 0
        }
        """
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.visualStyleAnchor, "")
        XCTAssertTrue(decoded.autoLockCharacterPortraits)
        XCTAssertEqual(decoded.audioMode, .smartAuto)
        XCTAssertTrue(decoded.shots[0].voiceoverEnabled)
        XCTAssertNil(decoded.shots[0].keyframeImageBase64)
        XCTAssertNil(decoded.shots[0].takes[0].hasNativeAudio)
        XCTAssertFalse(decoded.shots[0].takes[0].hasDubbedAudio)
        XCTAssertFalse(decoded.shots[0].takes[0].usedKeyframeAnchor)

        // Managed override clears reference-image warning for Sora/Veo/Runway when gateway supports input_reference
        let managedPlan = WuMindDramaVideoEngine.sora2.generationPlan(
            timelineSeconds: 6.0,
            aspectRatio: .portrait9x16,
            hasReferenceImage: true,
            customSupportsReferenceImage: true
        )
        XCTAssertTrue(managedPlan.referenceImageSupported)
        XCTAssertNil(managedPlan.referenceImageWarning)
        XCTAssertNil(decoded.defaultManagedModelID)
        XCTAssertEqual(decoded.transitionStyle, .hardCut)
        XCTAssertEqual(decoded.subtitleStyle, .dramaPill)
        XCTAssertNil(decoded.shots[0].endKeyframeImageBase64)
        XCTAssertNil(decoded.shots[0].cameraPreset)
        XCTAssertFalse(decoded.shots[0].userDidCustomTrim)
        XCTAssertFalse(decoded.shots[0].takes[0].usedLastFrame)
        XCTAssertFalse(decoded.shots[0].takes[0].usedSubjectReference)
        XCTAssertEqual(decoded.shots[0].effectiveClipDuration, 8.0, accuracy: 0.01)
        XCTAssertEqual(decoded.shots[0].effectiveExportDuration, 8.0, accuracy: 0.01)
    }

    func testFlagshipFullClipExportTrimResetAndSegmentSubtitles() {
        var project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .kling)
        let shot0 = project.shots[0]
        XCTAssertEqual(shot0.durationSeconds, 6.0, accuracy: 0.01)

        // Apply a 10s Kling take: storyboard timeline stays 6.0s, but full-clip export preserves ALL 10.0s!
        let take10 = WuMindShotTake(
            takeNumber: 1,
            engine: .kling,
            modelID: "kling-v3-omni",
            promptUsed: "kling full clip",
            revisionNote: "首拍",
            videoFilename: "shot0_kling.mp4",
            durationSeconds: 10.0,
            estimatedCostYuan: 9.2,
            usedReferenceImage: true,
            hasNativeAudio: true,
            usedKeyframeAnchor: true,
            usedLastFrame: true,
            usedSubjectReference: true
        )
        project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: shot0.id, take: take10)
        XCTAssertEqual(project.shots[0].durationSeconds, 6.0, accuracy: 0.01)
        XCTAssertEqual(project.shots[0].effectiveClipDuration, 10.0, accuracy: 0.01)
        XCTAssertEqual(project.shots[0].effectiveExportDuration, 10.0, accuracy: 0.01)
        XCTAssertEqual(WuMindShortDramaEngine.totalExportDuration(for: project, renderedOnly: true), 10.0, accuracy: 0.01)

        // Custom user trim allows trimming across the full 10.0s range
        project = WuMindShortDramaEngine.updateTrim(project: project, shotID: shot0.id, trimStart: 1.5, trimEnd: 8.5)
        XCTAssertTrue(project.shots[0].userDidCustomTrim)
        XCTAssertEqual(project.shots[0].effectiveExportDuration, 7.0, accuracy: 0.01)

        // Reset restores 100% of the 10.0s clip
        project = WuMindShortDramaEngine.resetTrimToFullClip(project: project, shotID: shot0.id)
        XCTAssertFalse(project.shots[0].userDidCustomTrim)
        XCTAssertEqual(project.shots[0].effectiveExportDuration, 10.0, accuracy: 0.01)

        // Exact measured segment timings drive subtitle cues with zero drift
        let cues = WuMindShortDramaEngine.subtitleCues(
            for: project,
            segmentTimings: [
                (shotIndex: 0, startSeconds: 0.0, endSeconds: 9.96),
                (shotIndex: 1, startSeconds: 9.61, endSeconds: 15.22),
            ]
        )
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].endSeconds, 9.96, accuracy: 0.01)
        XCTAssertEqual(cues[1].startSeconds, 9.61, accuracy: 0.01)
        XCTAssertEqual(cues[1].endSeconds, 15.22, accuracy: 0.01)

        // Camera motion preset & last-frame directive appear in generated prompt
        var customShot = project.shots[0]
        customShot.cameraPreset = .dollyZoom
        let prompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: customShot,
            character: project.character(for: customShot),
            project: project,
            hasReferenceImage: true,
            hasLastFrame: true,
            requestNativeAudio: true
        )
        XCTAssertTrue(prompt.contains("希区柯克变焦"))
        XCTAssertTrue(prompt.contains("【首尾帧过渡锁定】"))
    }

    func testFullMinuteEpisodeDurationAndDetailedDirectorScriptParsing() throws {
        let richJSON = """
        {
          "title": "时间回廊",
          "episodeSynopsis": "主控长林岚在暴雨夜发现明天的签名，揭开第七次循环真相。",
          "visualStyleAnchor": "电影级写实摄影，冷蓝与暖琥珀高对比",
          "characters": [
            { "name": "林岚", "roleSummary": "值班主控", "appearanceTag": "28岁中国女性，深蓝战术夹克", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "第1镜·暴雨告警",
              "storyBeatTag": "黄金钩子",
              "sceneSetting": "凌晨两点，玻璃幕墙总控中心，红色警报灯闪烁",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "actionBeat": "林岚猛然抬头，微侧面对镜头急促开口，嘴唇清晰可见",
              "visualPrompt": "9:16 电影写实画面，冷蓝屏光打亮林岚五官",
              "characterName": "林岚",
              "dialogue": "凌晨两点，三号站的链路，刚被人手动掐断了。",
              "emotionTone": "压抑震惊，语气急促",
              "sfxCue": "暴雨拍窗 + 警报蜂鸣",
              "durationSeconds": 8
            }
          ]
        }
        """
        var parsed = WuMindShortDramaEngine.parseStoryboard(
            from: richJSON,
            premise: "暴雨夜收到明天的告警",
            genre: .suspense,
            targetDurationSeconds: 120,
            defaultEngine: .kling
        )
        XCTAssertEqual(parsed.targetDurationSeconds, 120)
        XCTAssertEqual(parsed.episodeSynopsis, "主控长林岚在暴雨夜发现明天的签名，揭开第七次循环真相。")
        XCTAssertEqual(parsed.shots[0].storyBeatTag, "黄金钩子")
        XCTAssertEqual(parsed.shots[0].sceneSetting, "凌晨两点，玻璃幕墙总控中心，红色警报灯闪烁")
        XCTAssertEqual(parsed.shots[0].cameraPreset, .slowPushIn)
        XCTAssertEqual(parsed.shots[0].emotionTone, "压抑震惊，语气急促")
        XCTAssertEqual(parsed.shots[0].sfxCue, "暴雨拍窗 + 警报蜂鸣")
        XCTAssertEqual(parsed.shots[0].durationSeconds, 8.0, accuracy: 0.01)

        // Resolution & aspect ratio round-trip cleanly
        parsed.resolution = .fhd1080
        parsed.aspectRatio = .landscape16x9
        parsed.shots[0].preferredResolution = .sd480
        let encoded = try JSONEncoder().encode(parsed)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertEqual(decoded.resolution, .fhd1080)
        XCTAssertEqual(decoded.aspectRatio, .landscape16x9)
        XCTAssertEqual(decoded.shots[0].preferredResolution, .sd480)
        XCTAssertEqual(decoded.resolution.sizeString(for: decoded.aspectRatio), "1920x1080")
        XCTAssertEqual(WuMindDramaResolution.sd480.sizeString(for: .portrait9x16), "480x854")

        // Fallback scales cleanly beyond 60s for full episodes (90s -> ~15 shots)
        let fallback90 = WuMindShortDramaEngine.parseStoryboard(
            from: "invalid",
            premise: "电梯里的第九位乘客",
            genre: .suspense,
            targetDurationSeconds: 90,
            defaultEngine: .seedance
        )
        XCTAssertEqual(fallback90.shots.count, 15)
        XCTAssertFalse(fallback90.shots[0].sceneSetting.isEmpty)
        XCTAssertFalse(fallback90.shots[0].actionBeat.isEmpty)
    }

    func testDialogueSpeechAuditAndAntiDropDurationRecommendation() {
        let shortAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: "别开门，快走。", shotSeconds: 6.0)
        XCTAssertFalse(shortAudit.isOverBudget)
        XCTAssertEqual(shortAudit.suggestedTTSSpeed, 1.0, accuracy: 0.01)

        let longLine = "林岚，你确定现在坐在总控室里的那个人，真的是三小时前的你自己吗？"
        let longAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: longLine, shotSeconds: 5.0)
        XCTAssertTrue(longAudit.isOverBudget)
        XCTAssertGreaterThan(longAudit.recommendedMinShotSeconds, 5)
        XCTAssertGreaterThan(longAudit.suggestedTTSSpeed, 1.0)
        XCTAssertNotNil(longAudit.warningMessage)

        let shot = WuMindDramaShot(
            title: "长台词镜",
            sceneSetting: "总控中心冷光",
            actionBeat: "正对镜头说话",
            emotionTone: "冷静逼问",
            sfxCue: "低频心跳",
            visualPrompt: "人物正对镜头说话",
            dialogue: longLine,
            durationSeconds: 5.0
        )
        let recommendedKling = WuMindShortDramaEngine.recommendedGenerationDuration(
            for: shot,
            allowedDurations: [5, 10],
            autoExtendForDialogue: true
        )
        XCTAssertEqual(recommendedKling, 10, "长台词在可灵 [5, 10] 档位必须自动升到 10s 防止漏词截断")

        let project = WuMindShortDramaProject(
            title: "对白测试",
            premise: "测试口型",
            targetDurationSeconds: 60,
            aspectRatio: .landscape16x9,
            characters: [
                WuMindDramaCharacter(name: "陈默", roleSummary: "巡检员", appearanceTag: "黑色夹克短寸", voicePreset: .deepMale)
            ],
            shots: [shot]
        )
        var boundShot = shot
        boundShot.characterID = project.characters[0].id
        let prompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: boundShot,
            character: project.characters[0],
            project: project,
            hasReferenceImage: true,
            requestNativeAudio: true
        )
        XCTAssertTrue(prompt.contains("16:9 横屏"))
        XCTAssertTrue(prompt.contains("精准口型对白"))
        XCTAssertTrue(prompt.contains("口型与字音精准同步"))
        XCTAssertTrue(prompt.contains("低频心跳"))
    }

    func testCatalogModelResolutionTieredPricingAndRanking() {
        let economyModel = WuMindCatalogModel(
            id: "doubao-seedance-1-0-pro-fast-251015",
            displayName: "Seedance 1.0 Fast",
            capabilities: ["video"],
            pricingMode: "per_second",
            unitPriceYuan: 0.0674,
            officialUnitUSD: 0.0062,
            fxUsdToCny: 7.25,
            markupMultiplier: 1.5,
            pricingStatus: "priced",
            supportedParams: WuMindCatalogSupportedParams(
                resolutionPricesYuan: ["480p": 0.0674, "720p": 0.1338, "1080p": 0.3241],
                resolutionPricesUSD: ["480p": 0.0062, "720p": 0.0123, "1080p": 0.0298],
                costTier: "economy"
            ),
            enabled: true,
            probeStatus: "verified"
        )
        let balancedModel = WuMindCatalogModel(
            id: "kling-v3-omni",
            displayName: "Kling v3 Omni",
            capabilities: ["video"],
            pricingMode: "per_second",
            unitPriceYuan: 0.9189,
            officialUnitUSD: 0.0845,
            fxUsdToCny: 7.25,
            markupMultiplier: 1.5,
            pricingStatus: "priced",
            supportedParams: WuMindCatalogSupportedParams(
                resolutionPricesYuan: ["720p": 0.9189, "1080p": 1.2256],
                resolutionPricesUSD: ["720p": 0.0845, "1080p": 0.1127],
                costTier: "balanced"
            ),
            enabled: true,
            probeStatus: "verified"
        )
        let flagshipModel = WuMindCatalogModel(
            id: "doubao-seedance-2-5-260628",
            displayName: "Seedance 2.5",
            capabilities: ["video"],
            pricingMode: "per_second",
            unitPriceYuan: 1.1201,
            officialUnitUSD: 0.103,
            fxUsdToCny: 7.25,
            markupMultiplier: 1.5,
            pricingStatus: "priced",
            supportedParams: WuMindCatalogSupportedParams(
                resolutionPricesYuan: ["480p": 1.1201, "720p": 2.5121, "1080p": 6.1879],
                resolutionPricesUSD: ["480p": 0.103, "720p": 0.231, "1080p": 0.569],
                costTier: "flagship"
            ),
            enabled: true,
            probeStatus: "verified"
        )

        XCTAssertEqual(economyModel.videoCostTier, "economy")
        XCTAssertEqual(balancedModel.videoCostTier, "balanced")
        XCTAssertEqual(flagshipModel.videoCostTier, "flagship")
        XCTAssertLessThan(economyModel.videoCostTierRank, balancedModel.videoCostTierRank)
        XCTAssertLessThan(balancedModel.videoCostTierRank, flagshipModel.videoCostTierRank)

        XCTAssertEqual(economyModel.perSecondYuan(forResolution: "480p"), 0.0674, accuracy: 0.0001)
        XCTAssertEqual(economyModel.perSecondYuan(forResolution: "720p"), 0.1338, accuracy: 0.0001)
        XCTAssertEqual(economyModel.perSecondYuan(forResolution: "1080p"), 0.3241, accuracy: 0.0001)
        XCTAssertEqual(economyModel.estimatedVideoCostYuan(seconds: 5, resolution: "480p"), 0.337, accuracy: 0.0001)
        XCTAssertEqual(economyModel.estimatedVideoUpstreamUSD(seconds: 5, resolution: "480p") ?? 0, 0.031, accuracy: 0.0001)
        XCTAssertEqual(flagshipModel.estimatedVideoCostYuan(seconds: 5, resolution: "1080p"), 30.9395, accuracy: 0.001)
        XCTAssertEqual(flagshipModel.perSecondOfficialUSD(forResolution: "1080p") ?? 0, 0.569, accuracy: 0.0001)
        XCTAssertEqual(economyModel.pricingSummary(forResolution: "480p"), "¥0.07/秒")
        XCTAssertEqual(flagshipModel.pricingSummary(forResolution: "1080p"), "¥6.19/秒")
    }

    func testAIVideoSD480SizingAndDramaProjectDefaultResolution() {
        let model = AIVideoTool.Model(
            id: "doubao-seedance-1-0-pro-fast-251015",
            displayName: "Seedance 1.0 Fast",
            provider: .openAI,
            subtitle: "economy"
        )
        XCTAssertEqual(model.openAISize(for: .portrait9x16, resolution: .sd480), "480x854")
        XCTAssertEqual(model.openAISize(for: .landscape16x9, resolution: .sd480), "854x480")
        XCTAssertEqual(model.openAISize(for: .square1x1, resolution: .sd480), "480x480")
        XCTAssertEqual(WuMindDramaResolution.sd480.aiVideoResolution, .sd480)

        let project = WuMindShortDramaProject(
            title: "默认防崩脸测试",
            premise: "检验默认 720p 高清稳脸",
            characters: [],
            shots: []
        )
        XCTAssertEqual(project.resolution, .hd720)
    }

    func testTitleSanitizationShotHeaderDeduplicationAndFallbackUniqueness() {
        XCTAssertEqual(
            WuMindShortDramaEngine.sanitizedProjectTitle("暴雨夜监控中心突然断联,"),
            "暴雨夜监控中心突然断联"
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.sanitizedProjectTitle("  暴雨夜断联，。  "),
            "暴雨夜断联"
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.formattedShotHeader(title: "第1镜·开场钩子", index: 0),
            "01 · 开场钩子"
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.formattedShotHeader(title: "第 2 镜 · 镜2 - 紧张推进", index: 1),
            "02 · 紧张推进"
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.formattedShotHeader(title: "开场钩子", index: 0),
            "01 · 开场钩子"
        )

        let fallback = WuMindShortDramaEngine.parseStoryboard(
            from: "",
            premise: "暴雨夜监控中心突然断联，值班长发现篡改日志",
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertEqual(fallback.title, "暴雨夜监控中心突然断联")
        XCTAssertFalse(fallback.title.hasSuffix(","))
        XCTAssertFalse(fallback.title.hasSuffix("，"))
        XCTAssertEqual(fallback.shots.count, 10)
        XCTAssertEqual(Set(fallback.shots.map(\.dialogue)).count, 10, "Fallback shots must have unique dialogues")
        XCTAssertEqual(Set(fallback.shots.map(\.title)).count, 10, "Fallback shots must have unique titles")
        XCTAssertFalse(fallback.shots[0].title.hasPrefix("第"), "Fallback shot title must not include redundant 第N镜 prefix")

        let fencedJSON = """
        ```json
        {
          "title": "暗夜追光，",
          "characters": [
            { "name": "陈明", "roleSummary": "主角", "appearanceTag": "黑风衣", "voice": "steadyMale", }
          ],
          "shots": [
            { "title": "第 1 镜 · 破门而入", "framing": "特写", "visualPrompt": "冷光特写", "characterName": "陈明", "dialogue": "别关灯！", "durationSeconds": 6, },
          ],
        }
        ```
        """
        let parsed = WuMindShortDramaEngine.parseStoryboard(
            from: fencedJSON,
            premise: "暗夜追光",
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertEqual(parsed.title, "暗夜追光")
        XCTAssertEqual(parsed.shots.count, 1)
        XCTAssertEqual(parsed.shots[0].title, "破门而入")
        XCTAssertEqual(WuMindShortDramaEngine.formattedShotHeader(title: parsed.shots[0].title, index: 0), "01 · 破门而入")
    }

    func testSpeechPacingAndMultiEpisodeContinuity() throws {
        // Long clip with short dialogue triggers isUnderBudget warning
        let underAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: "快走，门开了。", shotSeconds: 15.0)
        XCTAssertFalse(underAudit.isOverBudget)
        XCTAssertTrue(underAudit.isUnderBudget)
        XCTAssertNotNil(underAudit.warningMessage)

        let normalAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: "凌晨三点零七分，有人动过底层日志！", shotSeconds: 6.0)
        XCTAssertFalse(normalAudit.isUnderBudget)

        let lead = WuMindDramaCharacter(
            name: "林岚",
            roleSummary: "值班长",
            appearanceTag: "28岁女性，深蓝战术夹克",
            voicePreset: .brightFemale
        )
        let shot = WuMindDramaShot(
            title: "开场钩子",
            cameraFraming: .closeUp,
            cameraMovement: "慢推",
            actionBeat: "抬头看向监控屏",
            visualPrompt: "冷蓝光影近景",
            dialogue: "快走，门开了。",
            characterID: lead.id,
            durationSeconds: 15.0
        )
        let project = WuMindShortDramaProject(
            title: "暴雨夜断联",
            premise: "暴雨夜监控中心突然断联",
            episodeSynopsis: "主控长发现备用链路被切断。",
            visualStyleAnchor: "冷蓝胶片写实",
            characters: [lead],
            shots: [shot]
        )
        XCTAssertEqual(project.episodeNumber, 1)
        XCTAssertEqual(project.seriesID, project.id)
        XCTAssertEqual(project.seriesTitle, "暴雨夜断联")

        let longPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: lead,
            project: project,
            requestNativeAudio: true,
            targetDurationSeconds: 15.0
        )
        XCTAssertTrue(longPrompt.contains("严禁拖慢语速"))

        let mutedPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: lead,
            project: project,
            requestNativeAudio: true,
            targetDurationSeconds: 6.0,
            muteSpokenDialogueForExternalDub: true
        )
        XCTAssertTrue(mutedPrompt.contains("纯表演无对白"))

        // Legacy JSON missing seriesID / seriesTitle / episodeNumber decodes cleanly
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "旧剧",
          "premise": "测试旧存档兼容",
          "characters": [],
          "shots": []
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(WuMindShortDramaProject.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.episodeNumber, 1)
        XCTAssertEqual(decodedLegacy.seriesID, decodedLegacy.id)
        XCTAssertEqual(decodedLegacy.seriesTitle, "旧剧")

        let nextPrompt = WuMindShortDramaEngine.nextEpisodeSystemPrompt(
            previousEpisode: project,
            nextEpisodeNumber: 2,
            directionHint: "林岚发现幕后黑手就是副站长",
            targetDurationSeconds: 60
        )
        XCTAssertTrue(nextPrompt.contains("第 2 集"))
        XCTAssertTrue(nextPrompt.contains("林岚"))
        XCTAssertTrue(nextPrompt.contains("快走，门开了。"))
        XCTAssertTrue(nextPrompt.contains("幕后黑手就是副站长"))
    }

    func testStrictJSONParsingAndTruncationSalvage() {
        XCTAssertNil(
            WuMindShortDramaEngine.parseStoryboardStrict(
                from: "",
                premise: "测试",
                genre: .suspense,
                targetDurationSeconds: 60
            )
        )
        XCTAssertNil(
            WuMindShortDramaEngine.parseStoryboardStrict(
                from: "抱歉，我现在无法生成剧本。",
                premise: "测试",
                genre: .suspense,
                targetDurationSeconds: 60
            )
        )

        let messyOutput = """
        <think>先设计两个立体角色，避免占位符。</think>
        好的，以下是完整剧本：
        ```json
        {
          "title": "雾港档案",
          "episodeSynopsis": "林夏在雾港码头发现失踪父亲的怀表。",
          "characters": [
            { "name": "林夏", "roleSummary": "女主", "appearanceTag": "26岁短发女性，卡其风衣", "voice": "brightFemale" }
          ],
          "shots": [
            {
              "title": "雾笛初响",
              "storyBeatTag": "黄金钩子",
              "sceneSetting": "深夜雾港码头",
              "framing": "近景",
              "cameraMovement": "缓慢推镜",
              "actionBeat": "林夏低头摊开掌心怀表，抬头直视镜头",
              "visualPrompt": "9:16 电影级画面，冷雾与钠灯交错",
              "characterName": "林夏",
              "dialogue": "表盖里面刻着我爸失踪当天的坐标。",
              "emotionTone": "压抑震惊",
              "sfxCue": "雾笛低鸣 + 海浪拍岸",
              "durationSeconds": "8秒"
            }
          ]
        }
        ```
        ⚠️ 输出已完成（提示文本不应破坏解析）
        """
        let parsed = WuMindShortDramaEngine.parseStoryboardStrict(
            from: messyOutput,
            premise: "雾港悬案",
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.title, "雾港档案")
        XCTAssertEqual(parsed?.characters.first?.name, "林夏")
        XCTAssertEqual(parsed?.shots.first?.durationSeconds, 8.0)

        let truncatedJSON = """
        {
          "title": "断电时刻",
          "characters": [
            { "name": "周明", "roleSummary": "工程师", "appearanceTag": "30岁男性", "voice": "steadyMale" }
          ],
          "shots": [
            { "title": "第一幕", "visualPrompt": "机房红灯闪烁", "dialogue": "主闸刚被拉断了。", "characterName": "周明", "durationSeconds": 6 },
            { "title": "第二幕", "visualPrompt": "备用灯亮起", "dialogue": "门外还有第二个人。", "characterName": "周明", "durationSeconds": "10s" },
            { "title": "被截断", "visualPrompt": "输出在这里突然中
        """
        let salvaged = WuMindShortDramaEngine.parseStoryboardStrict(
            from: truncatedJSON,
            premise: "机房悬案",
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertNotNil(salvaged)
        XCTAssertEqual(salvaged?.shots.count, 2)
        XCTAssertEqual(salvaged?.shots.last?.durationSeconds, 10.0)
    }

    func testFlexibleJSONFallbackHandlesNestedFieldsSnakeCaseAndNewlines() {
        let messyFlexible = """
        前置思考内容...</think>
        {
          "script": {
            "title": "凌晨零点信号",
            "episode_synopsis": "值班长查获内网异常日志。",
            "characters": [
              { "character_name": "林岚", "role": "主控长", "appearance_tag": "深蓝战术夹克", "voice_preset": "brightFemale" }
            ],
            "shots": [
              {
                "shot_title": "警报骤响",
                "story_beat_tag": "黄金钩子",
                "scene_setting": "暴雨夜总控室，冷蓝顶光",
                "shot_type": "近景",
                "camera_movement": "缓慢推镜",
                "actionBeat": { "start": "猛然抬头", "turn": "按停告警键开口" },
                "visual_prompt": "9:16 电影级画面
        雨水顺着落地窗滑落",
                "speaker": "林岚",
                "line": "三号站链路刚被人掐断了。",
                "emotion": "震惊克制",
                "sfxCue": ["暴雨拍窗", "低频心跳"],
                "duration_seconds": "8秒"
              }
            ]
          }
        }
        """
        let parsed = WuMindShortDramaEngine.parseStoryboardStrict(
            from: messyFlexible,
            premise: "暴雨夜值班室断联",
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.title, "凌晨零点信号")
        XCTAssertEqual(parsed?.characters.first?.name, "林岚")
        XCTAssertEqual(parsed?.shots.first?.durationSeconds, 8.0)
        XCTAssertTrue(parsed?.shots.first?.actionBeat.contains("猛然抬头") == true)
        XCTAssertTrue(parsed?.shots.first?.actionBeat.contains("按停告警键开口") == true)
        XCTAssertEqual(parsed?.shots.first?.sfxCue, "暴雨拍窗 + 低频心跳")
        XCTAssertTrue(parsed?.shots.first?.visualPrompt.contains("雨水顺着落地窗滑落") == true)
    }

    func testShotPreferredAudioModeRoundTripsAndDefaultsNilOnLegacyJSON() throws {
        var shot = WuMindDramaShot(
            title: "测试分镜",
            visualPrompt: "雨夜街角，霓虹倒影",
            dialogue: "站住，别动。",
            preferredAudioMode: .unifiedNeuralDubbing
        )
        let encoded = try JSONEncoder().encode(shot)
        let decoded = try JSONDecoder().decode(WuMindDramaShot.self, from: encoded)
        XCTAssertEqual(decoded.preferredAudioMode, .unifiedNeuralDubbing)

        shot.preferredAudioMode = nil
        let encodedNil = try JSONEncoder().encode(shot)
        let decodedNil = try JSONDecoder().decode(WuMindDramaShot.self, from: encodedNil)
        XCTAssertNil(decodedNil.preferredAudioMode)

        // Legacy JSON without preferredAudioMode key should decode cleanly as nil
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        obj.removeValue(forKey: "preferredAudioMode")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let decodedLegacy = try JSONDecoder().decode(WuMindDramaShot.self, from: legacyData)
        XCTAssertNil(decodedLegacy.preferredAudioMode)
        XCTAssertEqual(decodedLegacy.title, "测试分镜")
    }

    func testPickValueHandlesCaseCollidingKeysWithoutCrashing() {
        let jsonWithCaseCollision = """
        {
          "Title": "大写标题",
          "title": "小写标题",
          "Shots": [
            {
              "Title": "第一镜",
              "title": "第一镜重复键",
              "visualPrompt": "暴雨夜值班室，冷蓝屏幕反光",
              "dialogue": "信号异常，立刻排查。",
              "durationSeconds": 6
            }
          ]
        }
        """
        let parsed = WuMindShortDramaEngine.parseStoryboardStrict(
            from: jsonWithCaseCollision,
            premise: "暴雨夜值班室",
            genre: .suspense,
            targetDurationSeconds: 30
        )
        XCTAssertNotNil(parsed)
        XCTAssertFalse(parsed?.shots.isEmpty ?? true)
    }

    func testComposeReshootPromptDoesNotStackDuplicateDirectives() {
        let project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .seedance)
        var shot = project.shots[0]
        shot.visualPrompt = "冷蓝总控室远景，雨水滑落玻璃窗"
        let firstPlan = WuMindShortDramaEngine.composeReshootPrompt(
            shot: shot,
            instruction: "改成近景，眼神更凌厉",
            keepDialogueAndVoice: true,
            character: project.character(for: shot),
            project: project
        )
        shot.visualPrompt = firstPlan.updatedVisualPrompt
        let secondPlan = WuMindShortDramaEngine.composeReshootPrompt(
            shot: shot,
            instruction: "换成特写，增加逆光",
            keepDialogueAndVoice: false,
            character: project.character(for: shot),
            project: project
        )
        let occurrences = secondPlan.updatedVisualPrompt.components(separatedBy: "；本次单镜重拍修改要求：").count - 1
        XCTAssertEqual(occurrences, 1)
        XCTAssertTrue(secondPlan.updatedVisualPrompt.contains("换成特写，增加逆光"))
        XCTAssertFalse(secondPlan.updatedVisualPrompt.contains("改成近景，眼神更凌厉"))
    }

    func testShotTakeOriginalVideoFilenameCodableBackwardsCompatibility() throws {
        let take = WuMindShotTake(
            takeNumber: 1,
            engine: .seedance,
            modelID: "wan3.0-video",
            promptUsed: "test",
            revisionNote: "首版",
            videoFilename: "shot_1_take1.mp4",
            originalVideoFilename: "raw_shot_1_take1.mp4",
            durationSeconds: 6.0,
            estimatedCostYuan: 1.5,
            usedReferenceImage: false,
            hasNativeAudio: true,
            hasDubbedAudio: true
        )
        let encoded = try JSONEncoder().encode(take)
        let decoded = try JSONDecoder().decode(WuMindShotTake.self, from: encoded)
        XCTAssertEqual(decoded.originalVideoFilename, "raw_shot_1_take1.mp4")

        var legacyObj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacyObj.removeValue(forKey: "originalVideoFilename")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObj)
        let decodedLegacy = try JSONDecoder().decode(WuMindShotTake.self, from: legacyData)
        XCTAssertNil(decodedLegacy.originalVideoFilename)
        XCTAssertEqual(decodedLegacy.videoFilename, "shot_1_take1.mp4")
    }

    func testScriptImportSystemPromptAndParsePreservesDialogue() {
        let rawScript = """
        《海港密码》
        第一场 雾夜码头
        周野：别动，箱子里的航图已经被调包了。
        沈微：不可能，钥匙从昨晚到现在一直挂在我脖子上。
        """
        let prompt = WuMindShortDramaEngine.scriptImportSystemPrompt(
            rawScript: rawScript,
            genre: .suspense,
            targetDurationSeconds: 60,
            aspectRatio: .portrait9x16
        )
        XCTAssertTrue(prompt.contains("周野：别动，箱子里的航图已经被调包了。"))
        XCTAssertTrue(prompt.contains("严禁替换或捏造人物姓名"))
        XCTAssertTrue(prompt.contains("保留原文台词"))

        let importedJSON = """
        {
          "title": "海港密码",
          "episodeSynopsis": "雾夜码头周野发现箱中航图被调包，沈微坚称钥匙从未离身。",
          "visualStyleAnchor": "冷灰海雾电影写实摄影",
          "characters": [
            { "name": "周野", "roleSummary": "港务调查员", "appearanceTag": "30岁男性深色风衣", "voice": "deepMale" },
            { "name": "沈微", "roleSummary": "档案保管员", "appearanceTag": "26岁女性米白针织衫", "voice": "warmFemale" }
          ],
          "shots": [
            {
              "title": "码头拦阻",
              "storyBeatTag": "黄金钩子",
              "sceneSetting": "深夜雾中集装箱码头，橙色探照灯穿透海雾",
              "framing": "中景",
              "cameraMovement": "缓慢推镜",
              "cameraPreset": "slowPushIn",
              "actionBeat": "周野抬手按住箱盖，正面看向沈微说话",
              "visualPrompt": "9:16 雾夜码头，冷蓝海雾与暖橙灯光交错，周野神色紧绷面向镜头开口",
              "characterName": "周野",
              "dialogue": "别动，箱子里的航图已经被调包了。",
              "emotionTone": "压抑警告",
              "sfxCue": "海浪拍岸与远方汽笛",
              "durationSeconds": 6
            },
            {
              "title": "钥匙对质",
              "storyBeatTag": "冲突升级",
              "sceneSetting": "码头集装箱阴影下，探照灯斜照面庞",
              "framing": "近景",
              "cameraMovement": "固定机位",
              "cameraPreset": "staticLock",
              "actionBeat": "沈微攥紧颈间铜钥匙迎视镜头反驳",
              "visualPrompt": "9:16 竖屏近景，沈微眉心紧锁展示颈间铜钥匙，眼神坚定",
              "characterName": "沈微",
              "dialogue": "不可能，钥匙从昨晚到现在一直挂在我脖子上。",
              "emotionTone": "震惊而坚定",
              "sfxCue": "金属轻响与低频风声",
              "durationSeconds": 6
            }
          ]
        }
        """
        let parsed = WuMindShortDramaEngine.parseStoryboardStrict(
            from: importedJSON,
            premise: rawScript,
            genre: .suspense,
            targetDurationSeconds: 60
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.title, "海港密码")
        XCTAssertEqual(parsed?.characters.map(\.name), ["周野", "沈微"])
        XCTAssertEqual(parsed?.shots.first?.dialogue, "别动，箱子里的航图已经被调包了。")
        XCTAssertEqual(parsed?.shots.last?.dialogue, "不可能，钥匙从昨晚到现在一直挂在我脖子上。")
    }

    func testP1P2FieldsCodableBackwardsCompatibility() throws {
        var project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: .kling)
        project.bgmTrackPreset = .suspensePulse
        project.bgmVolume = 0.22
        project.bgmAutoDucking = true
        project.kenBurnsEnabled = true
        project.showSafeAreaGuides = true
        project.exportPreset = .smooth1080p60
        let take = WuMindShotTake(
            takeNumber: 1,
            engine: .kling,
            modelID: "kling-v3-omni",
            promptUsed: "test",
            revisionNote: "首版",
            videoFilename: "shot.mp4",
            durationSeconds: 5.0,
            estimatedCostYuan: 1.0,
            usedReferenceImage: true,
            gatewayJobID: "VID-TEST1234",
            upstreamRoute: "kling_official",
            isStarred: true
        )
        project.shots[0].takes = [take]
        project.shots[0].activeTakeID = take.id
        project.shots[0].extraReferenceImagesBase64 = ["data:image/jpeg;base64,AAA", "data:image/jpeg;base64,BBB"]

        let encoded = try JSONEncoder().encode(project)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertEqual(decoded.bgmTrackPreset, .suspensePulse)
        XCTAssertEqual(decoded.exportPreset, .smooth1080p60)
        XCTAssertTrue(decoded.kenBurnsEnabled)
        XCTAssertTrue(decoded.showSafeAreaGuides)
        XCTAssertEqual(decoded.shots[0].activeTake?.gatewayJobID, "VID-TEST1234")
        XCTAssertEqual(decoded.shots[0].activeTake?.upstreamRoute, "kling_official")
        XCTAssertEqual(decoded.shots[0].activeTake?.isStarred, true)
        XCTAssertEqual(decoded.shots[0].extraReferenceImagesBase64.count, 2)

        // Legacy payload missing all P1/P2 keys must still decode cleanly with defaults
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["bgmTrackPreset", "bgmCustomFilename", "bgmVolume", "bgmAutoDucking", "kenBurnsEnabled", "showSafeAreaGuides", "exportPreset"] {
            dict.removeValue(forKey: key)
        }
        let legacyDecoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertEqual(legacyDecoded.bgmTrackPreset, .none)
        XCTAssertEqual(legacyDecoded.exportPreset, .standard1080p30)
        XCTAssertFalse(legacyDecoded.kenBurnsEnabled)
        XCTAssertTrue(legacyDecoded.bgmAutoDucking)
    }

    func testContinuitySceneLockMultiCastSmartTransitionsAndDuration() throws {
        let xu = WuMindDramaCharacter(name: "许知夏", roleSummary: "女主", appearanceTag: "栗色卷发米色针织衫", voicePreset: .warmFemale)
        let lin = WuMindDramaCharacter(name: "林小满", roleSummary: "闺蜜", appearanceTag: "短发风衣", voicePreset: .brightFemale)
        let lu = WuMindDramaCharacter(name: "陆景川", roleSummary: "男主", appearanceTag: "黑西装短发", voicePreset: .deepMale)

        let cafe1 = WuMindDramaShot(
            title: "雨夜重逢",
            sceneSetting: "暖色咖啡馆与冷蓝雨夜形成强对比",
            visualPrompt: "9:16 咖啡馆木质卡座，许知夏抬头望向陆景川",
            dialogue: "怎么会是你？",
            characterID: xu.id,
            durationSeconds: 6.0
        )
        let cafe2 = WuMindDramaShot(
            title: "闺蜜让位",
            sceneSetting: "咖啡馆木质卡座暖灯氛围",
            visualPrompt: "9:16 咖啡馆内，林小满起身轻拍许知夏肩膀",
            dialogue: "人我带到了。",
            characterID: lin.id,
            durationSeconds: 6.0
        )
        let street = WuMindDramaShot(
            title: "雨夜撑伞",
            sceneSetting: "雨夜街头霓虹倒影",
            visualPrompt: "9:16 雨夜街头，陆景川撑伞走向路口",
            dialogue: "我送你回家。",
            characterID: lu.id,
            durationSeconds: 6.0
        )
        let flashback = WuMindDramaShot(
            title: "旧日回声",
            sceneSetting: "大学校园回忆阳光",
            visualPrompt: "9:16 回忆画面，大学校园梧桐树下陆景川递伞",
            dialogue: "那年我就记住你了。",
            characterID: lu.id,
            durationSeconds: 6.0
        )
        let customOverride = WuMindDramaShot(
            title: "收尾",
            sceneSetting: "咖啡馆木质卡座暖灯氛围",
            visualPrompt: "9:16 咖啡馆内许知夏微笑低头",
            dialogue: "这次换我追你。",
            characterID: xu.id,
            transitionToNext: .dipToBlack,
            durationSeconds: 6.0
        )

        let project = WuMindShortDramaProject(
            title: "今天换我追你",
            premise: "全程都在咖啡馆内重逢",
            transitionStyle: .smartAuto,
            characters: [xu, lin, lu],
            shots: [cafe1, cafe2, street, flashback, customOverride]
        )

        // Multi-cast detection picks speaker first, then co-star mentioned in visualPrompt
        let cast1 = WuMindShortDramaEngine.appearingCharacters(in: cafe1, project: project)
        XCTAssertEqual(cast1.map(\.name), ["许知夏", "陆景川"])

        // Same scene vs cross scene vs flashback smart transitions
        XCTAssertTrue(WuMindShortDramaEngine.isSameScene(cafe1, cafe2))
        XCTAssertFalse(WuMindShortDramaEngine.isSameScene(cafe1, street))
        XCTAssertTrue(WuMindShortDramaEngine.isFlashbackShot(flashback))
        XCTAssertEqual(WuMindShortDramaEngine.resolvedTransition(from: cafe1, to: cafe2, projectDefault: .smartAuto), .hardCut)
        XCTAssertEqual(WuMindShortDramaEngine.resolvedTransition(from: cafe2, to: street, projectDefault: .smartAuto), .crossDissolve)
        XCTAssertEqual(WuMindShortDramaEngine.resolvedTransition(from: street, to: flashback, projectDefault: .smartAuto), .flashWhite)
        XCTAssertEqual(WuMindShortDramaEngine.resolvedTransition(from: customOverride, to: cafe1, projectDefault: .smartAuto), .dipToBlack)

        // Keyframe reuse guard rejects rewritten umbrella scene for latte close-up
        let latteShot = WuMindDramaShot(
            title: "热拿铁心意",
            sceneSetting: "咖啡馆木桌特写",
            visualPrompt: "9:16 咖啡馆热拿铁爱心拉花特写，手指轻触杯身",
            dialogue: "你爱喝的我都记得。",
            characterID: lu.id,
            durationSeconds: 6.0
        )
        XCTAssertFalse(WuMindShortDramaEngine.isShotContentCompatibleForKeyframeReuse(old: street, new: latteShot))

        // Duration recommendation avoids jumping 6s + short line to 10s on [5, 10] ladder
        XCTAssertEqual(WuMindShortDramaEngine.recommendedGenerationDuration(for: cafe1, allowedDurations: [5, 10]), 5)
        var longShot = cafe1
        longShot.dialogue = "就在刚才你走进来的时候，我才突然发现自己这么多年其实一直没有忘记过那天晚上的约定。"
        XCTAssertEqual(WuMindShortDramaEngine.recommendedGenerationDuration(for: longShot, allowedDurations: [5, 10]), 10)

        // Codable round-trip for new continuity fields
        let encoded = try JSONEncoder().encode(project)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertTrue(decoded.sequentialContinuityMode)
        XCTAssertEqual(decoded.transitionStyle, .smartAuto)
        XCTAssertEqual(decoded.shots[4].transitionToNext, .dipToBlack)
    }

    func testDurationBudgetAndContinuationShotMergeFor120Seconds() {
        let budget120 = WuMindShortDramaEngine.recommendedShotCountRange(for: 120)
        XCTAssertEqual(budget120.targetShots, 16)
        XCTAssertEqual(budget120.minShots, 14)
        XCTAssertEqual(budget120.maxShots, 18)
        XCTAssertEqual(budget120.minTotalSeconds, 106)

        let budget180 = WuMindShortDramaEngine.recommendedShotCountRange(for: 180)
        XCTAssertEqual(budget180.targetShots, 24)
        XCTAssertEqual(budget180.minShots, 22)
        XCTAssertEqual(budget180.maxShots, 26)
        XCTAssertEqual(budget180.minTotalSeconds, 158)

        let lead = WuMindDramaCharacter(
            name: "许知夏",
            roleSummary: "女主",
            appearanceTag: "25岁女性，栗色卷发米色针织衫",
            voicePreset: .warmFemale,
            referenceImageBase64: "data:image/jpeg;base64,LOCKED_XU"
        )
        let coStar = WuMindDramaCharacter(
            name: "陆景川",
            roleSummary: "男主",
            appearanceTag: "27岁男性，黑风衣短发",
            voicePreset: .deepMale,
            referenceImageBase64: "data:image/jpeg;base64,LOCKED_LU"
        )
        let baseShots = (0..<8).map { idx in
            WuMindDramaShot(
                title: "第\(idx + 1)拍",
                sceneSetting: "暖色木质咖啡馆",
                sceneGroup: "咖啡馆",
                actionBeat: "对视开口",
                visualPrompt: "9:16 咖啡馆内，许知夏与陆景川对坐交流",
                dialogue: "我们把当年的误会说清楚吧。",
                characterID: idx % 2 == 0 ? lead.id : coStar.id,
                durationSeconds: idx % 2 == 0 ? 8.0 : 7.0
            )
        }
        let baseProject = WuMindShortDramaProject(
            title: "咖啡馆重逢",
            premise: "全程在咖啡馆内重逢解开误会",
            genre: .romance,
            targetDurationSeconds: 120,
            defaultManagedModelID: "kling-v3-omni",
            characters: [lead, coStar],
            shots: baseShots
        )

        let genPrompt = WuMindShortDramaEngine.storyboardSystemPrompt(
            premise: "全程在咖啡馆内重逢",
            genre: .romance,
            targetDurationSeconds: 120,
            aspectRatio: .portrait9x16
        )
        XCTAssertTrue(genPrompt.contains("16 个分镜"))
        XCTAssertTrue(genPrompt.contains("106~"))

        let importPrompt = WuMindShortDramaEngine.scriptImportSystemPrompt(
            rawScript: "许知夏：你怎么在这里？",
            genre: .romance,
            targetDurationSeconds: 120,
            aspectRatio: .portrait9x16,
            mode: .expandToDuration
        )
        XCTAssertTrue(importPrompt.contains("16 个分镜"))
        XCTAssertTrue(importPrompt.contains("106~"))

        var staleProject = baseProject
        staleProject.targetDurationSeconds = 60
        let polishPrompt = WuMindShortDramaEngine.scriptPolishSystemPrompt(
            for: staleProject,
            targetDurationOverride: 120,
            mode: .expandDurationSameScene
        )
        XCTAssertTrue(polishPrompt.contains("16 个分镜"))
        XCTAssertTrue(polishPrompt.contains("106~"))
        XCTAssertTrue(polishPrompt.contains("咖啡馆"))

        let nextEpPrompt = WuMindShortDramaEngine.nextEpisodeSystemPrompt(
            previousEpisode: baseProject,
            nextEpisodeNumber: 2,
            directionHint: "咖啡馆内摊牌",
            targetDurationSeconds: 120
        )
        XCTAssertTrue(nextEpPrompt.contains("16 个分镜"))
        XCTAssertTrue(nextEpPrompt.contains("106~"))

        let contPrompt = WuMindShortDramaEngine.continuationShotsSystemPrompt(
            existingProject: baseProject,
            remainingSeconds: 60,
            neededShots: 8
        )
        XCTAssertTrue(contPrompt.contains("8 个新分镜"))
        XCTAssertTrue(contPrompt.contains("咖啡馆"))
        XCTAssertTrue(contPrompt.contains("许知夏"))

        // Continuation project has NEW UUIDs for the same character names
        let contLead = WuMindDramaCharacter(name: "许知夏", roleSummary: "女主", appearanceTag: "栗色卷发", voicePreset: .warmFemale)
        let contCo = WuMindDramaCharacter(name: "陆景川", roleSummary: "男主", appearanceTag: "黑风衣", voicePreset: .deepMale)
        let contShots = (0..<8).map { idx in
            WuMindDramaShot(
                title: "续镜\(idx + 1)",
                sceneSetting: "暖色木质咖啡馆",
                sceneGroup: "咖啡馆",
                actionBeat: "情绪升级",
                visualPrompt: "9:16 咖啡馆内，许知夏起身挽留陆景川",
                dialogue: "这一次别再转身走了。",
                characterID: idx % 2 == 0 ? contLead.id : contCo.id,
                appearingCharacterIDs: [contLead.id, contCo.id],
                durationSeconds: idx % 2 == 0 ? 8.0 : 7.0
            )
        }
        let contProject = WuMindShortDramaProject(
            title: "咖啡馆重逢",
            premise: "续写",
            genre: .romance,
            targetDurationSeconds: 120,
            characters: [contLead, contCo],
            shots: contShots
        )

        let merged = WuMindShortDramaEngine.mergeContinuationShots(into: baseProject, continuation: contProject)
        XCTAssertEqual(merged.characters.count, 2, "Must not duplicate existing locked cast members")
        XCTAssertEqual(merged.shots.count, 16)
        let totalSec = merged.shots.reduce(0.0) { $0 + $1.durationSeconds }
        XCTAssertEqual(totalSec, 120.0, accuracy: 0.01)
        XCTAssertEqual(merged.shots[8].characterID, lead.id, "Continuation shot must remap speaker ID to locked base cast")
        XCTAssertEqual(merged.shots[9].characterID, coStar.id)
        XCTAssertEqual(merged.shots[8].appearingCharacterIDs, [lead.id, coStar.id])
        XCTAssertEqual(merged.shots[8].preferredManagedModelID, "kling-v3-omni")
        XCTAssertEqual(merged.character(for: merged.shots[8])?.referenceImageBase64, "data:image/jpeg;base64,LOCKED_XU")
    }

    func testAnatomyIntegrityGuardAndNoHeadPoseConflictWithReferenceFrame() {
        let hero = WuMindDramaCharacter(
            name: "沈衡",
            roleSummary: "男主",
            appearanceTag: "28岁东亚男性，黑色金纹朝服",
            voicePreset: .deepMale
        )
        let shot = WuMindDramaShot(
            title: "金殿问罪",
            sceneSetting: "庄严金殿，暖光斜射",
            sceneGroup: "金殿",
            actionBeat: "侧身伫立，神情冷峻开口",
            visualPrompt: "9:16 电影级画面，沈衡侧身站在大殿中央",
            dialogue: "今日殿上之事，究竟是谁在背后谋划？",
            characterID: hero.id,
            durationSeconds: 5.0
        )
        let project = WuMindShortDramaProject(
            title: "金殿问罪",
            premise: "朝堂悬案",
            genre: .suspense,
            characters: [hero],
            shots: [shot]
        )

        let portraitPrompt = WuMindShortDramaEngine.characterPortraitPrompt(for: hero, project: project)
        XCTAssertTrue(portraitPrompt.contains("单头"))
        XCTAssertTrue(portraitPrompt.contains("禁止双头"))

        let keyframePrompt = WuMindShortDramaEngine.shotKeyframePrompt(for: shot, character: hero, project: project)
        XCTAssertTrue(keyframePrompt.contains("单头"))
        XCTAssertTrue(keyframePrompt.contains("严禁双头"))

        let refVideoPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: hero,
            project: project,
            hasReferenceImage: true,
            requestNativeAudio: true
        )
        XCTAssertTrue(refVideoPrompt.contains("单头单脸"))
        XCTAssertTrue(refVideoPrompt.contains("顺应首帧人物自然朝向"))
        XCTAssertFalse(refVideoPrompt.contains("人物正对或微侧面对镜头"))

        let noRefVideoPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: hero,
            project: project,
            hasReferenceImage: false,
            requestNativeAudio: true
        )
        XCTAssertTrue(noRefVideoPrompt.contains("单头单脸"))
        XCTAssertTrue(noRefVideoPrompt.contains("人物正对或微侧面对镜头"))
    }

    func testFiveCharacterCourtDramaDirectorPipelineAndCostOptimizer() throws {
        // 5-character 60s《一纸假诏》court drama stress test
        let emperor = WuMindDramaCharacter(
            name: "皇帝",
            roleSummary: "天子",
            appearanceTag: "50岁威严帝王，玄金十二章冕服",
            voicePreset: .deepMale,
            actorKey: "actor_emperor",
            wardrobeTag: "玄金龙袍玉带"
        )
        let prince = WuMindDramaCharacter(
            name: "太子",
            roleSummary: "储君",
            appearanceTag: "24岁俊朗青年，月白银纹蟒袍",
            voicePreset: .steadyMale,
            actorKey: "actor_prince",
            wardrobeTag: "月白银纹蟒袍"
        )
        let chancellor = WuMindDramaCharacter(
            name: "丞相",
            roleSummary: "权臣",
            appearanceTag: "55岁鹰眼老臣，紫绯鹤补官袍",
            voicePreset: .deepMale,
            actorKey: "actor_chancellor",
            wardrobeTag: "紫绯仙鹤朝服"
        )
        let royalGuard = WuMindDramaCharacter(
            name: "侍卫长",
            roleSummary: "御前统领",
            appearanceTag: "30岁冷峻武将，玄铁明光铠",
            voicePreset: .steadyMale,
            actorKey: "actor_guard",
            wardrobeTag: "玄铁明光铠"
        )
        let historian = WuMindDramaCharacter(
            name: "史官",
            roleSummary: "起居注官",
            appearanceTag: "40岁清瘦文臣，青绿官服持简",
            voicePreset: .narrator,
            actorKey: "actor_historian",
            wardrobeTag: "青绿官服"
        )

        let hallScene = WuMindDramaSceneAsset(
            name: "太和金殿",
            layoutDescription: "高台龙椅居北，盘龙金柱分列两侧，汉白玉丹墀居中",
            lightingAndPalette: "低饱和青金晨光从高窗斜射，辅以暖色宫灯",
            keyProps: "缺角玉玺、明黄假诏书、青铜香炉",
            stagingMap: "皇帝居高台龙椅正中，太子立左前阶下，丞相立右侧，侍卫长守殿门左，史官立柱旁记录"
        )

        // 10 shots * 8s (short dialogue fits 5s!) to prove coarse [5, 10] ladder optimization saves 50% (100s -> 50s)
        let coarseShots = (0..<10).map { idx in
            WuMindDramaShot(
                title: "金殿对峙\(idx + 1)",
                sceneSetting: "庄严太和金殿晨光",
                sceneGroup: "太和金殿",
                actionBeat: "太子眼神如刃，丞相微僵闭口",
                visualPrompt: "9:16 太和金殿内，太子与丞相隔阶对峙",
                dialogue: "这道诏书印章缺了一角。",
                characterID: prince.id,
                appearingCharacterIDs: [prince.id, chancellor.id],
                durationSeconds: 8.0,
                cameraBlockingNote: "太子居中偏左面向右侧丞相，丞相闭口凝视"
            )
        }

        var courtProject = WuMindShortDramaProject(
            title: "一纸假诏",
            premise: "五人古风权谋剧全程在太和金殿内揭穿缺角玉玺假诏",
            genre: .ancient,
            targetDurationSeconds: 60,
            characters: [emperor, prince, chancellor, royalGuard, historian],
            shots: coarseShots,
            sceneLibrary: [hallScene],
            budgetCapYuan: 45.0
        )

        // Scene library & staging lock + anti-lip-bleed verification
        XCTAssertEqual(courtProject.sceneAsset(for: coarseShots[0])?.name, "太和金殿")
        let multiPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: coarseShots[0],
            character: prince,
            project: courtProject,
            hasReferenceImage: true,
            requestNativeAudio: true,
            appearingCharacters: [prince, chancellor]
        )
        XCTAssertTrue(multiPrompt.contains("【场景库与固定站位锁定】"))
        XCTAssertTrue(multiPrompt.contains("皇帝居高台龙椅正中"))
        XCTAssertTrue(multiPrompt.contains("【机位与视线调度】"))
        XCTAssertTrue(multiPrompt.contains("【防串嘴铁律】"))
        XCTAssertTrue(multiPrompt.contains("严禁非说话人跟着张嘴"))

        // Coarse [5, 10] ladder optimization saves wasted seconds (100s -> 50s = 50% savings)
        let optPlan = WuMindShortDramaEngine.optimizeShotDurationsForModelLadder(
            project: courtProject,
            allowedDurations: [5, 10]
        )
        XCTAssertEqual(optPlan.originalBilledSeconds, 100)
        XCTAssertEqual(optPlan.optimizedBilledSeconds, 50)
        XCTAssertEqual(optPlan.savedSeconds, 50)
        XCTAssertEqual(optPlan.savedPercent, 50.0, accuracy: 0.1)

        courtProject = WuMindShortDramaEngine.applyDurationOptimization(optPlan, to: courtProject)
        XCTAssertEqual(courtProject.shots[0].durationSeconds, 5.0, accuracy: 0.01)

        // Over-budget dialogue detection (>10s) & automatic split into 2 consecutive shots
        let longLine = "陛下明鉴，这份所谓传位诏书不仅字迹模仿先帝，而且右下角玉玺印泥尚新，连先帝十年前摔缺的那一角都对不上，请陛下当殿查验！"
        courtProject.shots[9].dialogue = longLine
        let splitPlan = WuMindShortDramaEngine.optimizeShotDurationsForModelLadder(
            project: courtProject,
            allowedDurations: [5, 10]
        )
        XCTAssertNotNil(splitPlan.splitSuggestions[courtProject.shots[9].id])
        let beforeCount = courtProject.shots.count
        courtProject = WuMindShortDramaEngine.splitOverBudgetDialogueShot(
            project: courtProject,
            shotID: courtProject.shots[9].id,
            allowedDurations: [5, 10]
        )
        XCTAssertEqual(courtProject.shots.count, beforeCount + 1)

        // Full-pipeline budget estimator skips locked shots & skips image fees when model lacks ref support
        courtProject.shots[0].isLocked = true
        let noRefBudget = WuMindShortDramaEngine.estimateEpisodeBudget(
            project: courtProject,
            perSecondYuan: 0.72,
            perSecondUSD: 0.0667,
            allowedDurations: [5, 10],
            modelSupportsReferenceImages: false
        )
        XCTAssertEqual(noRefBudget.lockedOrRenderedCount, 1)
        XCTAssertEqual(noRefBudget.imageCostYuan, 0.0, accuracy: 0.001)

        let refBudget = WuMindShortDramaEngine.estimateEpisodeBudget(
            project: courtProject,
            perSecondYuan: 1.5,
            perSecondUSD: 0.14,
            allowedDurations: [5, 10],
            modelSupportsReferenceImages: true
        )
        XCTAssertGreaterThan(refBudget.imageCostYuan, 0.0)
        XCTAssertTrue(refBudget.exceedsBudgetCap)

        // ASR transcript similarity & episode QA summary
        XCTAssertEqual(WuMindShortDramaEngine.dialogueTranscriptSimilarity(expected: "这道诏书，是假的！", actual: "这道诏书是假的"), 1.0, accuracy: 0.001)
        XCTAssertLessThan(WuMindShortDramaEngine.dialogueTranscriptSimilarity(expected: "这道诏书印章缺了一角", actual: "今天天气不错"), 0.35)

        courtProject.shots[0].qaReport = WuMindShotQAReport(status: .passed, score: 96, dialogueMatchRatio: 0.98, transcribedDialogue: "这道诏书印章缺了一角")
        let qaSummary = WuMindShortDramaEngine.buildEpisodeQASummary(for: courtProject)
        XCTAssertEqual(qaSummary.lockedShots, 1)
        XCTAssertEqual(qaSummary.passedShots, 1)

        // Codable round-trip & legacy JSON defaults
        let encoded = try JSONEncoder().encode(courtProject)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertEqual(decoded.sceneLibrary.count, 1)
        XCTAssertEqual(decoded.sceneLibrary[0].name, "太和金殿")
        XCTAssertEqual(decoded.characters[0].actorKey, "actor_emperor")
        XCTAssertEqual(decoded.shots[0].isLocked, true)
        XCTAssertEqual(decoded.shots[0].qaReport?.score, 96)
        XCTAssertEqual(decoded.budgetCapYuan, 45.0)
        XCTAssertFalse(decoded.allowSilentRefFallback)
    }

    func testCoarseLadderPacingFixOptionsAndRepairJSONParsing() {
        // 13 spoken chars + 3 punctuation -> est ~4.6s
        let shot13Line = "裴相，这印右下角，怎么缺了一块？"
        var shot13At6 = WuMindDramaShot(
            title: "公主入殿",
            sceneSetting: "金銮殿",
            visualPrompt: "特写",
            dialogue: shot13Line,
            durationSeconds: 6.0
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.recommendedGenerationDuration(for: shot13At6, allowedDurations: [5, 10]),
            5,
            "13字台词在 6s 目标下不应被粗档位 [5,10] 强行拉至 10s"
        )

        shot13At6.durationSeconds = 10.0
        let opts13At10 = WuMindShortDramaEngine.pacingFixOptions(for: shot13At6, allowedDurations: [5, 10])
        XCTAssertTrue(opts13At10.isUnderBudget)
        XCTAssertEqual(opts13At10.directDurationTarget, 5)
        XCTAssertFalse(opts13At10.canSplitShot)

        // 17 spoken chars + 3 punctuation -> est ~5.7s (under budget at 10s, cannot drop to 5s without tightening)
        let shot17 = WuMindDramaShot(
            title: "密令发难",
            sceneSetting: "金銮殿",
            visualPrompt: "中景",
            dialogue: "密令盖着太子印玺，铁证如山。请陛下废储！",
            durationSeconds: 10.0
        )
        let opts17 = WuMindShortDramaEngine.pacingFixOptions(for: shot17, allowedDurations: [5, 10])
        XCTAssertTrue(opts17.isUnderBudget)
        XCTAssertNil(opts17.directDurationTarget)
        XCTAssertEqual(opts17.tightenToDurationTarget, 5)

        // Over-budget dialogue (>10s) offers split option
        let shotLong = WuMindDramaShot(
            title: "当殿对质",
            sceneSetting: "金銮殿",
            visualPrompt: "近景",
            dialogue: "陛下明鉴，这份所谓传位诏书不仅字迹模仿先帝，而且右下角玉玺印泥尚新，连先帝十年前摔缺的那一角都对不上，请陛下当殿查验！",
            durationSeconds: 10.0
        )
        let optsLong = WuMindShortDramaEngine.pacingFixOptions(for: shotLong, allowedDurations: [5, 10])
        XCTAssertTrue(optsLong.isOverBudget)
        XCTAssertTrue(optsLong.canSplitShot)

        // parseDialoguePacingRepairMap: single JSON, markdown-wrapped batch repairs, and Chinese quotes
        let singleRaw = #"{"dialogue":"“裴相，你看这印玺缺角！”"}"#
        let singleMap = WuMindShortDramaEngine.parseDialoguePacingRepairMap(from: singleRaw)
        XCTAssertEqual(singleMap["dialogue"], "裴相，你看这印玺缺角！")

        let testID = UUID().uuidString
        let batchRaw = """
        ```json
        {"repairs":[{"id":"\(testID)","dialogue":"“密令印迹尚新，请陛下当殿彻查真伪！”"}]}
        ```
        """
        let batchMap = WuMindShortDramaEngine.parseDialoguePacingRepairMap(from: batchRaw)
        XCTAssertEqual(batchMap[testID], "密令印迹尚新，请陛下当殿彻查真伪！")
    }

    func testFaithfulScriptPolishPromptAndMergeGuard() {
        let charShen = WuMindDramaCharacter(
            name: "沈砚",
            roleSummary: "男主",
            appearanceTag: "黑风衣短发",
            voicePreset: .steadyMale,
            referenceImageBase64: "portrait_b64"
        )
        let charLin = WuMindDramaCharacter(
            name: "林清",
            roleSummary: "女主",
            appearanceTag: "米色大衣长发",
            voicePreset: .brightFemale,
            referenceImageBase64: "lin_b64"
        )
        let shot1 = WuMindDramaShot(
            title: "雨夜质问",
            sceneSetting: "老咖啡馆靠窗",
            sceneGroup: "咖啡馆",
            visualPrompt: "窗外下雨，两人对坐",
            dialogue: "你把密档藏在哪了？",
            characterID: charShen.id,
            appearingCharacterIDs: [charShen.id, charLin.id],
            durationSeconds: 6.0,
            isLocked: false
        )
        let shot2 = WuMindDramaShot(
            title: "冷静反击",
            sceneSetting: "老咖啡馆吧台",
            sceneGroup: "咖啡馆",
            visualPrompt: "林清端起黑咖啡冷笑",
            dialogue: "你确定真想知道答案？",
            characterID: charLin.id,
            appearingCharacterIDs: [charLin.id],
            durationSeconds: 6.0,
            isLocked: true
        )
        let sceneAsset = WuMindDramaSceneAsset(
            name: "咖啡馆",
            layoutDescription: "靠窗木桌与暖黄吊灯",
            anchorImageBase64: "scene_b64"
        )
        let original = WuMindShortDramaProject(
            title: "雨夜咖啡馆",
            premise: "暴雨夜两人在老咖啡馆围绕失踪密档正面交锋。",
            genre: .suspense,
            targetDurationSeconds: 60,
            characters: [charShen, charLin],
            shots: [shot1, shot2],
            sceneLibrary: [sceneAsset]
        )

        // 1. Faithful polish prompt locks title, real cast names, and exact shot count
        let faithfulPrompt = WuMindShortDramaEngine.scriptPolishSystemPrompt(
            for: original,
            targetDurationOverride: 90,
            allowedVideoDurations: [5, 10],
            mode: .faithfulDetail
        )
        XCTAssertTrue(faithfulPrompt.contains("保真精修模式"))
        XCTAssertTrue(faithfulPrompt.contains("雨夜咖啡馆"))
        XCTAssertTrue(faithfulPrompt.contains("沈砚"))
        XCTAssertTrue(faithfulPrompt.contains("林清"))
        XCTAssertTrue(faithfulPrompt.contains("恰好 2 个分镜"))
        XCTAssertTrue(faithfulPrompt.contains("你把密档藏在哪了？"))

        // 2. Duration expansion prompt keeps original lines and constrains additions to same scene
        let expandPrompt = WuMindShortDramaEngine.scriptPolishSystemPrompt(
            for: original,
            targetDurationOverride: 90,
            allowedVideoDurations: [5, 10],
            mode: .expandDurationSameScene
        )
        XCTAssertTrue(expandPrompt.contains("同场扩时长模式"))
        XCTAssertTrue(expandPrompt.contains("保留原草稿全部"))
        XCTAssertTrue(expandPrompt.contains("同一 `sceneGroup`"))

        // 3. Deterministic merge rejects rogue LLM rewrites
        let rogueChar = WuMindDramaCharacter(
            name: "顾北辰",
            roleSummary: "霸总",
            appearanceTag: "西装革履",
            voicePreset: .deepMale
        )
        let rogueShot1 = WuMindDramaShot(
            title: "海边告白",
            sceneSetting: "暖黄霓虹映在雨窗上，浅景深",
            sceneGroup: "海边",
            actionBeat: "沈砚微微前倾，指尖轻敲桌面，眼神压低",
            emotionTone: "压抑克制",
            sfxCue: "雨滴拍窗声与低沉咖啡机蒸汽",
            visualPrompt: "暖黄吊灯与窗外冷蓝雨夜形成强冷暖对比，35mm 镜头缓慢推近桌面对峙",
            dialogue: "今晚月色真美，我们去海边吧！",
            characterID: rogueChar.id,
            durationSeconds: 10.0
        )
        let rogueShot2 = WuMindDramaShot(
            title: "被篡改的锁镜",
            sceneSetting: "街头",
            sceneGroup: "街头",
            visualPrompt: "完全不同的画面",
            dialogue: "我从来没见过什么密档！",
            characterID: rogueChar.id,
            durationSeconds: 10.0
        )
        let hallucinatedShot3 = WuMindDramaShot(
            title: "凭空新增",
            sceneSetting: "天台",
            sceneGroup: "天台",
            visualPrompt: "多余的第 3 镜",
            dialogue: "我们走吧！",
            characterID: rogueChar.id,
            durationSeconds: 8.0
        )
        let roguePolished = WuMindShortDramaProject(
            title: "霸总复仇记",
            premise: "完全改写的霸总剧情",
            genre: .romance,
            targetDurationSeconds: 90,
            characters: [rogueChar],
            shots: [rogueShot1, rogueShot2, hallucinatedShot3],
            sceneLibrary: [WuMindDramaSceneAsset(name: "咖啡馆", layoutDescription: "补全布局细节")]
        )

        let merged = WuMindShortDramaEngine.mergePolishedProjectPreservingOriginal(
            original: original,
            polished: roguePolished,
            mode: .faithfulDetail
        )
        XCTAssertEqual(merged.project.title, "雨夜咖啡馆")
        XCTAssertEqual(merged.project.premise, original.premise)
        XCTAssertEqual(merged.project.shots.count, 2, "保真精修模式严禁新增分镜")
        XCTAssertEqual(merged.dialogueFidelityRestoredCount, 1)
        XCTAssertEqual(merged.preservedLockedShots, 1)

        // Shot 1 keeps original dialogue, speaker, sceneGroup, and duration while adopting enriched visual/audio details
        XCTAssertEqual(merged.project.shots[0].dialogue, "你把密档藏在哪了？")
        XCTAssertEqual(merged.project.shots[0].characterID, charShen.id)
        XCTAssertEqual(merged.project.shots[0].sceneGroup, "咖啡馆")
        XCTAssertEqual(merged.project.shots[0].durationSeconds, 6.0)
        XCTAssertTrue(merged.project.shots[0].visualPrompt.contains("冷暖对比"))
        XCTAssertTrue(merged.project.shots[0].sfxCue.contains("雨滴拍窗声"))

        // Locked shot 2 stays 100% unchanged
        XCTAssertEqual(merged.project.shots[1].dialogue, "你确定真想知道答案？")
        XCTAssertEqual(merged.project.shots[1].visualPrompt, shot2.visualPrompt)
        XCTAssertEqual(merged.project.shots[1].sceneGroup, "咖啡馆")

        // Real cast & portraits & scene anchor preserved
        XCTAssertEqual(merged.project.characters[0].id, charShen.id)
        XCTAssertEqual(merged.project.characters[0].name, "沈砚")
        XCTAssertEqual(merged.project.characters[0].referenceImageBase64, "portrait_b64")
        XCTAssertEqual(merged.project.sceneLibrary.first?.anchorImageBase64, "scene_b64")
    }

    func testStrictScriptImportModeAndContinuityOverlapAudit() throws {
        // 1. Strict import prompt forbids padding/rewriting and includes unidirectional timeline rule
        let strictPrompt = WuMindShortDramaEngine.scriptImportSystemPrompt(
            rawScript: "周野：先别走，听我说完。\n沈微转身推门走出咖啡馆。",
            genre: .suspense,
            targetDurationSeconds: 90,
            aspectRatio: .portrait9x16,
            mode: .strictOriginal
        )
        XCTAssertTrue(strictPrompt.contains("严格按原脚本自然拆镜"))
        XCTAssertTrue(strictPrompt.contains("时间线严格单向推进"))
        XCTAssertFalse(strictPrompt.contains("严禁偷工减料只输出 8 镜"))

        // 2. Causal rewind detection: Shot 1 departs silently, Shot 2 speaks "走之前..." in same scene
        let hero = WuMindDramaCharacter(name: "周野", roleSummary: "男主", appearanceTag: "黑夹克", voicePreset: .steadyMale)
        let rewindShot1 = WuMindDramaShot(
            title: "静默离场",
            sceneSetting: "咖啡馆靠门",
            sceneGroup: "咖啡馆",
            actionBeat: "周野神色冷峻，转身推门走出咖啡馆，没有回头。",
            visualPrompt: "中景，周野推门走出咖啡馆背影",
            dialogue: "",
            characterID: hero.id,
            durationSeconds: 5.0
        )
        let rewindShot2 = WuMindDramaShot(
            title: "临走放话",
            sceneSetting: "咖啡馆木桌旁",
            sceneGroup: "咖啡馆",
            actionBeat: "周野走之前回头冷冷盯着对方开口。",
            visualPrompt: "近景，周野目光压迫",
            dialogue: "你别后悔今天的选择。",
            characterID: hero.id,
            durationSeconds: 5.0
        )
        let rewindProject = WuMindShortDramaProject(
            title: "咖啡馆对峙",
            premise: "周野离开前放话",
            characters: [hero],
            shots: [rewindShot1, rewindShot2]
        )
        let rewindIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: rewindProject)
        XCTAssertTrue(rewindIssues.contains(where: { $0.kind == .causalRewind }), "应检出先离场后说话的时序倒置")

        // 3. Valid order: Shot 1 speaks while seated, Shot 2 stands up and exits silently -> 0 issues
        let cleanShot1 = WuMindDramaShot(
            title: "当面放话",
            sceneSetting: "咖啡馆木桌旁",
            sceneGroup: "咖啡馆",
            actionBeat: "周野坐在桌前身体微前倾，语气平静地把话说完。",
            visualPrompt: "近景，暖黄吊灯下周野正面开口，眼神冷静锐利。",
            dialogue: "你别后悔今天的选择。",
            characterID: hero.id,
            durationSeconds: 5.0
        )
        let cleanShot2 = WuMindDramaShot(
            title: "决然离去",
            sceneSetting: "咖啡馆玻璃门边",
            sceneGroup: "咖啡馆",
            actionBeat: "周野站起身，大步迈向门口推开玻璃门走了出去，留下一阵冷风。",
            visualPrompt: "全景，门口逆光轮廓，风铃晃动门慢慢合上。",
            dialogue: "",
            characterID: hero.id,
            durationSeconds: 5.0
        )
        let cleanProject = WuMindShortDramaProject(
            title: "咖啡馆对峙",
            premise: "说完再走",
            characters: [hero],
            shots: [cleanShot1, cleanShot2]
        )
        XCTAssertTrue(WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: cleanProject).isEmpty)

        // 4. Duplicate dialogue & high visual/action overlap
        let dupShot1 = WuMindDramaShot(
            title: "重复1",
            sceneSetting: "走廊",
            sceneGroup: "走廊",
            actionBeat: "主角猛地推开门走进去，目光紧盯着桌上的蓝色档案袋",
            visualPrompt: "冷蓝灯光下走廊尽头，主角推开门盯着蓝色档案袋一动不动",
            dialogue: "这份档案绝对不能落到他手里。",
            characterID: hero.id,
            durationSeconds: 6.0
        )
        let dupShot2 = WuMindDramaShot(
            title: "重复2",
            sceneSetting: "走廊",
            sceneGroup: "走廊",
            actionBeat: "主角猛地推开门走进去，目光紧盯着桌上的蓝色档案袋",
            visualPrompt: "冷蓝灯光下走廊尽头，主角推开门盯着蓝色档案袋一动不动",
            dialogue: "这份档案绝对不能落到他手里。",
            characterID: hero.id,
            durationSeconds: 6.0
        )
        let dupProject = WuMindShortDramaProject(title: "测试", premise: "测试", characters: [hero], shots: [dupShot1, dupShot2])
        let dupIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: dupProject)
        XCTAssertTrue(dupIssues.contains(where: { $0.kind == .duplicateDialogue }))
        XCTAssertTrue(dupIssues.contains(where: { $0.kind == .highOverlap }))

        // 5. parseContinuityRepairList handles markdown-fenced JSON
        let targetID = UUID()
        let rawRepair = """
        ```json
        {"repairs":[{"id":"\(targetID.uuidString)","actionBeat":"保持坐姿说完台词","visualPrompt":"近景聚焦眼神","dialogue":"你别后悔。"}]}
        ```
        """
        let parsed = WuMindShortDramaEngine.parseContinuityRepairList(from: rawRepair)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].id, targetID)
        XCTAssertEqual(parsed[0].actionBeat, "保持坐姿说完台词")
        XCTAssertEqual(parsed[0].dialogue, "你别后悔。")

        // 6. sourceScriptText Codable round-trip + backward compatibility when absent
        var withSource = cleanProject
        withSource.sourceScriptText = "第一场 周野：你别后悔今天的选择。"
        let encoded = try JSONEncoder().encode(withSource)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertEqual(decoded.sourceScriptText, "第一场 周野：你别后悔今天的选择。")

        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        dict.removeValue(forKey: "sourceScriptText")
        let legacyData = try JSONSerialization.data(withJSONObject: dict)
        let legacyDecoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: legacyData)
        XCTAssertNil(legacyDecoded.sourceScriptText)

        // 7. splitShotIntoTwoBeats produces distinct sequential prompts without duplicating identical action text
        let longShot = WuMindDramaShot(
            title: "长台词",
            sceneSetting: "办公室",
            sceneGroup: "办公室",
            actionBeat: "站起身整理西装，把文件拍在桌上。",
            visualPrompt: "暖光办公室中景，人物神情坚定",
            dialogue: "这份合同里每一条我都核对过了，如果你今天不签字，明天董事会上我会公开所有录音证据。",
            characterID: hero.id,
            durationSeconds: 10.0
        )
        let splitProj = WuMindShortDramaEngine.splitOverBudgetDialogueShot(
            project: WuMindShortDramaProject(title: "合同", premise: "测试", characters: [hero], shots: [longShot]),
            shotID: longShot.id,
            allowedDurations: [5, 10]
        )
        XCTAssertEqual(splitProj.shots.count, 2)
        XCTAssertTrue(splitProj.shots[0].actionBeat.contains("未离场"))
        XCTAssertTrue(splitProj.shots[1].visualPrompt.contains("不重复上一镜动作"))
        XCTAssertLessThan(
            WuMindShortDramaEngine.textBigramOverlap(splitProj.shots[0].visualPrompt, splitProj.shots[1].visualPrompt),
            0.55
        )
    }

    func testCinematographyFramingCutVehicleLogicAndWan3DurationCap() {
        let wuShao = WuMindDramaCharacter(
            name: "吴少",
            roleSummary: "男主",
            appearanceTag: "短发白衬衫黑西裤",
            voicePreset: .steadyMale,
            wardrobeTag: "白衬衫黑西裤"
        )
        let assistant = WuMindDramaCharacter(
            name: "助理",
            roleSummary: "女助理",
            appearanceTag: "齐肩发黑色职业装",
            voicePreset: .brightFemale,
            wardrobeTag: "黑色职业西装"
        )

        // 1. Tail-frame inheritance blocked across framing cuts and speaker cuts
        let shotMedAssistant = WuMindDramaShot(
            title: "办公桌汇报",
            cameraFraming: .medium,
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "中景",
            dialogue: "今晚酒会您还出席吗？",
            characterID: assistant.id,
            durationSeconds: 6.0
        )
        let shotCloseWu = WuMindDramaShot(
            title: "吴少回应",
            cameraFraming: .closeUp,
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "近景",
            dialogue: "推了吧。",
            characterID: wuShao.id,
            durationSeconds: 5.0
        )
        let shotMedWu = WuMindDramaShot(
            title: "吴少转身",
            cameraFraming: .medium,
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "中景",
            dialogue: "我要去乡下。",
            characterID: wuShao.id,
            durationSeconds: 5.0
        )
        let shotMedAssistant2 = WuMindDramaShot(
            title: "继续汇报",
            cameraFraming: .medium,
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "中景续接",
            dialogue: "好的，我这就去办。",
            characterID: assistant.id,
            durationSeconds: 5.0
        )
        XCTAssertFalse(WuMindShortDramaEngine.shouldInheritTailFrameAsKeyframe(from: shotMedAssistant, to: shotCloseWu))
        XCTAssertFalse(WuMindShortDramaEngine.shouldInheritTailFrameAsKeyframe(from: shotMedAssistant, to: shotMedWu))
        XCTAssertTrue(WuMindShortDramaEngine.shouldInheritTailFrameAsKeyframe(from: shotMedAssistant, to: shotMedAssistant2))

        // 2. Wan 3.0 coarse ladder [5, 10, 15, 20, 30] does NOT bloat ~31-char lines from 10s up to 15s
        let wanLine = "吴总，您父亲投的城南新酒店，周一交给您管。今晚王总那边的酒会，还是您出席。"
        let wanShot = WuMindDramaShot(
            title: "办公室决定推掉酒会",
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "中景",
            dialogue: wanLine,
            characterID: assistant.id,
            durationSeconds: 8.0
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.recommendedGenerationDuration(
                for: wanShot,
                allowedDurations: [5, 10, 15, 20, 30],
                autoExtendForDialogue: true
            ),
            10,
            "Wan 3.0 在 10s 已接近覆盖对白时不应虚标跳升至 15s 造成 5 秒自由发挥"
        )
        let veryLongShot = WuMindDramaShot(
            title: "超长对白",
            sceneSetting: "办公室",
            sceneGroup: "办公室",
            visualPrompt: "中景",
            dialogue: "吴总，城南新酒店的消防验收和隔音工程已经全部排期完毕，只是王总刚才又打来三次电话催今晚酒会的出席名单，您看我怎么回复他？",
            characterID: assistant.id,
            durationSeconds: 10.0
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.recommendedGenerationDuration(
                for: veryLongShot,
                allowedDurations: [5, 10, 15, 20, 30],
                autoExtendForDialogue: true
            ),
            20,
            "56 字对白自然语速约需 16.2s，15s 会截断尾句，Wan 3.0 应升至 20s"
        )

        // 3. Solo garage car keyframe & video prompts lock cast count = 1, t=0s, left-hand self-drive, anti-teleport
        let garageShot = WuMindDramaShot(
            title: "地下车库亮灯出发",
            cameraFraming: .wide,
            sceneSetting: "地下车库冷白顶棚灯",
            sceneGroup: "地下车库",
            actionBeat: "吴少走近黑色豪车车门，车灯骤然亮起。",
            visualPrompt: "地下车库里，黑色豪车静静停着，吴少走近拉开车门。",
            dialogue: "",
            characterID: wuShao.id,
            appearingCharacterIDs: [wuShao.id],
            durationSeconds: 5.0
        )
        let carProject = WuMindShortDramaProject(
            title: "周末透气",
            premise: "吴少独自开车去乡下透气。",
            characters: [wuShao, assistant],
            shots: [garageShot]
        )
        let kfPrompt = WuMindShortDramaEngine.shotKeyframePrompt(
            for: garageShot,
            character: wuShao,
            project: carProject,
            appearingCharacters: [wuShao],
            referenceLabels: ["吴少定妆照"],
            hasSceneReference: false,
            isSameFramingContinuation: false
        )
        XCTAssertTrue(kfPrompt.contains("单人镜头·严禁多余人物"))
        XCTAssertTrue(kfPrompt.contains("首帧起始瞬间 t=0s"))
        XCTAssertTrue(kfPrompt.contains("左侧主驾驶车门"))
        XCTAssertTrue(kfPrompt.contains("严禁开右侧副驾驶门"))

        let vidPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: garageShot,
            character: wuShao,
            project: carProject,
            hasReferenceImage: true,
            appearingCharacters: [wuShao]
        )
        XCTAssertTrue(vidPrompt.contains("单人镜头·严禁多余人物"))
        XCTAssertTrue(vidPrompt.contains("左侧主驾驶车门"))
        XCTAssertTrue(vidPrompt.contains("防瞬移铁律"))

        // 4. propOrLogicMismatch detects driver/passenger conflict & car color mismatch
        let passengerShot = WuMindDramaShot(
            title: "上车副驾",
            sceneSetting: "地下车库",
            sceneGroup: "地下车库",
            actionBeat: "吴少拉开副驾驶坐进去，司机启动黑色豪车。",
            visualPrompt: "黑色豪车车内，吴少坐副驾驶。",
            dialogue: "",
            characterID: wuShao.id,
            durationSeconds: 5.0
        )
        let selfDriveShot = WuMindDramaShot(
            title: "自驾出发",
            sceneSetting: "出库坡道",
            sceneGroup: "公路",
            actionBeat: "吴少坐在主驾驶自己开车握方向盘。",
            visualPrompt: "白色轿车内，吴少握方向盘。",
            dialogue: "",
            characterID: wuShao.id,
            durationSeconds: 5.0
        )
        let conflictProj = WuMindShortDramaProject(
            title: "车戏冲突",
            premise: "测试",
            characters: [wuShao],
            shots: [passengerShot, selfDriveShot]
        )
        let conflictIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: conflictProj)
        XCTAssertTrue(conflictIssues.contains(where: { $0.kind == WuMindContinuityIssueKind.propOrLogicMismatch && $0.summary.contains("副驾司机") }))
        XCTAssertTrue(conflictIssues.contains(where: { $0.kind == WuMindContinuityIssueKind.propOrLogicMismatch && $0.summary.contains("座驾颜色") }))
    }

    func testVoiceGenderInferenceOffScreenSkipSpeakerMatchAndSmartTrim() {
        // 1. Voice gender resolution prevents silent male defaults & contradicts wrong raw values
        XCTAssertEqual(
            WuMindShortDramaEngine.resolveVoicePreset(raw: nil, name: "助理", roleSummary: "干练女助理", appearanceTag: "齐肩黑发西装"),
            .brightFemale
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.resolveVoicePreset(raw: "steadyMale", name: "林晚", roleSummary: "女主", appearanceTag: "25岁女性，米白风衣"),
            .warmFemale
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.resolveVoicePreset(raw: "温柔女声", name: "苏瑶", roleSummary: "核心角色", appearanceTag: "现代装"),
            .warmFemale
        )
        XCTAssertEqual(
            WuMindShortDramaEngine.resolveVoicePreset(raw: "steadyMale", name: "朋友", roleSummary: "只通过车载电话出现的调侃声音", appearanceTag: "不出镜，仅电话音"),
            .steadyMale
        )

        // 2. Off-screen voice-only detection & exclusion from appearingCharacters
        let wuShao = WuMindDramaCharacter(
            name: "吴少",
            roleSummary: "男主",
            appearanceTag: "短发白衬衫黑西裤",
            voicePreset: .steadyMale
        )
        let assistant = WuMindDramaCharacter(
            name: "助理",
            roleSummary: "女助理",
            appearanceTag: "齐肩发黑色职业装",
            voicePreset: .brightFemale
        )
        let phoneFriend = WuMindDramaCharacter(
            name: "朋友",
            roleSummary: "只通过车载电话出现的调侃声音",
            appearanceTag: "不出镜，仅电话音",
            voicePreset: .steadyMale
        )
        XCTAssertTrue(WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(phoneFriend))
        XCTAssertFalse(WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(assistant))

        let phoneShot = WuMindDramaShot(
            title: "车内接听朋友电话",
            sceneSetting: "车内",
            sceneGroup: "车内",
            visualPrompt: "吴少坐在驾驶位听着朋友调侃。",
            dialogue: "你真回乡下找那个叫二牛的？",
            characterID: phoneFriend.id,
            appearingCharacterIDs: [wuShao.id, phoneFriend.id],
            durationSeconds: 6.0
        )
        let proj = WuMindShortDramaProject(
            title: "她等的人叫二牛",
            premise: "都市轻喜剧",
            characters: [wuShao, assistant, phoneFriend],
            shots: [phoneShot]
        )
        let onScreen = WuMindShortDramaEngine.appearingCharacters(in: phoneShot, project: proj)
        XCTAssertEqual(onScreen.map(\.name), ["吴少"])

        // 3. Self-addressing speaker match prevents "吴总，您..." attributing to "吴少"
        let speaker = WuMindShortDramaEngine.matchSpeakerCharacter(
            rawName: "吴少",
            dialogue: "吴总，您父亲投的城南新酒店，周一交给您管。",
            actionBeat: "助理递上文件夹汇报。",
            visualPrompt: "办公室中景",
            characters: [wuShao, assistant, phoneFriend]
        )
        XCTAssertEqual(speaker?.name, "助理")

        // 4. Portrait prompts lock gender explicitly
        let frontPrompt = WuMindShortDramaEngine.characterPortraitPrompt(for: assistant, project: proj)
        let sidePrompt = WuMindShortDramaEngine.characterSideProfilePrompt(for: assistant, project: proj)
        XCTAssertTrue(frontPrompt.contains("性别锁定：女性"))
        XCTAssertTrue(sidePrompt.contains("性别锁定：女性"))

        // 5. Video generation prompt injects nativePromptTimbre & gender lock
        let reportShot = WuMindDramaShot(
            title: "办公室汇报",
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "助理看向吴少汇报。",
            dialogue: "今晚王总那边的酒会，还是您出席。",
            characterID: assistant.id,
            durationSeconds: 6.0
        )
        let vidPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: reportShot,
            character: assistant,
            project: proj,
            requestNativeAudio: true
        )
        XCTAssertTrue(vidPrompt.contains("清亮干练的年轻女声"))
        XCTAssertTrue(vidPrompt.contains("必须使用女性嗓音"))
        XCTAssertTrue(vidPrompt.contains("严禁男女声错配"))

        // Multi-beat video prompt also injects per-speaker timbre
        let beatShot = WuMindDramaShot(
            title: "对白交锋",
            sceneSetting: "高层办公室",
            sceneGroup: "办公室",
            visualPrompt: "两人交谈",
            dialogue: "",
            characterID: assistant.id,
            durationSeconds: 8.0,
            dialogueBeats: [
                WuMindDialogueBeat(characterID: assistant.id, speakerName: "助理", text: "您还去吗？", startSeconds: 0.2, endSeconds: 2.0),
                WuMindDialogueBeat(characterID: wuShao.id, speakerName: "吴少", text: "推了吧。", startSeconds: 2.5, endSeconds: 4.0)
            ]
        )
        let beatPrompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: beatShot,
            character: assistant,
            project: proj,
            requestNativeAudio: true
        )
        XCTAssertTrue(beatPrompt.contains("清亮干练的年轻女声"))
        XCTAssertTrue(beatPrompt.contains("沉稳磁性的男声"))

        // 6. Smart trim cuts ~8s dead-air tail from a 15s Wan 3.0 clip with speech 0.5s–6.5s
        // 300 bins * 0.05s = 15.0s; bins 10..<130 = 0.5s..6.5s
        var envelope = Array(repeating: Float(0.02), count: 300)
        for i in 10..<130 {
            envelope[i] = 0.72
        }
        let window = WuMindShortDramaEngine.computeSmartTrimWindow(
            envelopeBins: envelope,
            binDurationSeconds: 0.05,
            clipDurationSeconds: 15.0,
            hasDialogue: true,
            estimatedSpeechSeconds: 6.0,
            targetShotSeconds: 6.5
        )
        XCTAssertNotNil(window)
        if let w = window {
            XCTAssertEqual(w.startSeconds, 0.25, accuracy: 0.06)
            XCTAssertEqual(w.endSeconds, 7.15, accuracy: 0.06)
        }

        // 7. AI generated disclosure defaults to Yong branding
        let disclosure = WuMindAIGeneratedDisclosure()
        XCTAssertEqual(disclosure.visibleWatermarkText, "AI生成 · Yong")
        XCTAssertTrue(disclosure.implicitMetadataTag.contains("服务提供方: Yong"))
    }

    func testNineAcceptanceGatesWithSixtySecondFarmingDramaBenchmark() throws {
        // Gate 1: Negation/polarity reversal NEVER scores 100%
        let reversedEval = WuMindShortDramaEngine.evaluateDialogueTranscript(
            expected: "我不爱你，我爱二牛。",
            actual: "我爱你，我不爱二牛。"
        )
        XCTAssertTrue(reversedEval.polarityReversed, "否定词互换必须检出语义反转")
        XCTAssertLessThanOrEqual(reversedEval.similarity, 0.35)
        XCTAssertLessThanOrEqual(
            WuMindShortDramaEngine.dialogueTranscriptSimilarity(expected: "我不爱你，我爱二牛。", actual: "我爱你，我不爱二牛。"),
            0.35
        )
        // Dropped negation must also trigger polarity reversal
        let droppedNegEval = WuMindShortDramaEngine.evaluateDialogueTranscript(
            expected: "这车不是借来的。",
            actual: "这车是借来的。"
        )
        XCTAssertTrue(droppedNegEval.polarityReversed)
        XCTAssertLessThanOrEqual(droppedNegEval.similarity, 0.35)
        // Exact match with different punctuation stays 1.0
        XCTAssertEqual(
            WuMindShortDramaEngine.dialogueTranscriptSimilarity(expected: "种地，有什么难的！", actual: "种地有什么难的"),
            1.0,
            accuracy: 0.001
        )

        // 5-character ensemble cast for 《种地！有什么难的》
        let lin = WuMindDramaCharacter(name: "林少", roleSummary: "都市少爷", appearanceTag: "白衬衫黑西裤", voicePreset: .steadyMale, referenceImageBase64: "front_lin", sideProfileImageBase64: "side_lin")
        let su = WuMindDramaCharacter(name: "苏晚", roleSummary: "女主", appearanceTag: "浅杏连衣裙", voicePreset: .warmFemale, referenceImageBase64: "front_su")
        let erniu = WuMindDramaCharacter(name: "二牛", roleSummary: "返乡青年", appearanceTag: "藏蓝工装", voicePreset: .deepMale, referenceImageBase64: "front_erniu")
        let uncle = WuMindDramaCharacter(name: "村长", roleSummary: "老村长", appearanceTag: "中山装", voicePreset: .deepMale, referenceImageBase64: "front_uncle")
        let aunt = WuMindDramaCharacter(name: "王婶", roleSummary: "热心村民", appearanceTag: "花衬衫", voicePreset: .brightFemale, referenceImageBase64: "front_aunt")

        // Gate 2: Multi-speaker dialogueBeats order & missing-line check
        let multiBeats = [
            WuMindDialogueBeat(characterID: su.id, speakerName: "苏晚", text: "我不爱你了，我喜欢二牛。", startSeconds: 0.2, endSeconds: 2.8),
            WuMindDialogueBeat(characterID: lin.id, speakerName: "林少", text: "种地有什么难的？", startSeconds: 3.0, endSeconds: 5.2),
        ]
        let outOfOrderEval = WuMindShortDramaEngine.evaluateDialogueTranscript(
            expected: "我不爱你了，我喜欢二牛。 种地有什么难的？",
            actual: "种地有什么难的 我不爱你了 我喜欢二牛",
            dialogueBeats: multiBeats
        )
        XCTAssertFalse(outOfOrderEval.outOfOrderSpeakers.isEmpty, "多人对白说反顺序必须被检出")

        // Gate 5: 5-character ensemble shot preserves ALL 5 on-screen actors (previously capped at 3)
        let ensembleShot = WuMindDramaShot(
            title: "村口五人对峙",
            sceneSetting: "乡下泥土村口",
            sceneGroup: "村口",
            actionBeat: "林少下黑色豪车，苏晚、二牛、村长、王婶齐聚村口。",
            visualPrompt: "黑色豪车停在村口，五人相对站立。",
            dialogue: "种地有什么难的？",
            characterID: lin.id,
            appearingCharacterIDs: [lin.id, su.id, erniu.id, uncle.id, aunt.id],
            keyframeImageBase64: "kf_ensemble",
            durationSeconds: 10.0,
            dialogueBeats: multiBeats
        )

        // Build clean 60s project (6 shots x 10s = 60.0s)
        let carArrive = WuMindDramaShot(
            title: "豪车驶出地下车库",
            sceneSetting: "地下车库",
            sceneGroup: "车库",
            actionBeat: "林少坐左侧主驾驶自己开车驶出车库。",
            visualPrompt: "黑色豪车驶出车库坡道。",
            dialogue: "",
            characterID: lin.id,
            appearingCharacterIDs: [lin.id],
            keyframeImageBase64: "kf_car",
            durationSeconds: 10.0
        )
        let arriveVillage = WuMindDramaShot(
            title: "黑色豪车停村口",
            sceneSetting: "乡下村口",
            sceneGroup: "村口",
            actionBeat: "林少停稳黑色豪车，拉左侧主驾驶门下车。",
            visualPrompt: "同一辆黑色豪车停在村口土路上。",
            dialogue: "",
            characterID: lin.id,
            appearingCharacterIDs: [lin.id],
            durationSeconds: 10.0
        )
        let fieldShot1 = WuMindDramaShot(title: "田埂立约", sceneSetting: "金黄稻田", sceneGroup: "稻田", actionBeat: "林少卷起袖子走到田埂。", visualPrompt: "稻田全景", dialogue: "三天内我包地。", characterID: lin.id, durationSeconds: 10.0)
        let fieldShot2 = WuMindDramaShot(title: "村长点头", sceneSetting: "金黄稻田", sceneGroup: "稻田", actionBeat: "村长递过锄头。", visualPrompt: "村长近景", dialogue: "说话算话。", characterID: uncle.id, durationSeconds: 10.0)
        let fieldShot3 = WuMindDramaShot(title: "二牛示范", sceneSetting: "金黄稻田", sceneGroup: "稻田", actionBeat: "二牛示范插秧。", visualPrompt: "二牛中景", dialogue: "先踩实泥。", characterID: erniu.id, durationSeconds: 10.0)

        let clean60s = WuMindShortDramaProject(
            title: "种地！有什么难的",
            premise: "都市少爷开黑色豪车回乡追爱，五人在村口与稻田交锋。",
            targetDurationSeconds: 60,
            characters: [lin, su, erniu, uncle, aunt],
            shots: [carArrive, arriveVillage, ensembleShot, fieldShot1, fieldShot2, fieldShot3],
            budgetCapYuan: 45.0
        )
        XCTAssertEqual(WuMindShortDramaEngine.appearingCharacters(in: ensembleShot, project: clean60s).count, 5)
        XCTAssertTrue(WuMindShortDramaEngine.buildEpisodeQASummary(for: clean60s).durationMeetsTarget, "正好 60.0s 应通过严格 59.5-60.5s 门禁")

        // Gate 3: 54s AND 80s BOTH fail strict 60s target (±0.5s)
        var short54 = clean60s
        short54.shots[5].durationSeconds = 4.0 // 54.0s
        XCTAssertFalse(WuMindShortDramaEngine.buildEpisodeQASummary(for: short54).durationMeetsTarget, "54s 不得通过严格 60s 门禁")
        var long80 = clean60s
        long80.shots[4].durationSeconds = 20.0
        long80.shots[5].durationSeconds = 20.0 // 80.0s
        XCTAssertFalse(WuMindShortDramaEngine.buildEpisodeQASummary(for: long80).durationMeetsTarget, "80s 不得通过严格 60s 门禁")
        XCTAssertTrue(WuMindShortDramaEngine.isStrictMasterDurationCompliant(actualSeconds: 59.5, targetSeconds: 60))
        XCTAssertTrue(WuMindShortDramaEngine.isStrictMasterDurationCompliant(actualSeconds: 60.5, targetSeconds: 60))
        XCTAssertFalse(WuMindShortDramaEngine.isStrictMasterDurationCompliant(actualSeconds: 59.4, targetSeconds: 60))
        XCTAssertFalse(WuMindShortDramaEngine.isStrictMasterDurationCompliant(actualSeconds: 60.6, targetSeconds: 60))

        // Gate 4: Hard budget check includes prep (2.0) + video (0.5) against cap 45.0 when already spent 44.0
        XCTAssertFalse(
            WuMindShortDramaEngine.canAffordNextAction(actualSpentYuan: 44.0, prepCostYuan: 2.0, videoCostYuan: 0.5, budgetCapYuan: 45.0),
            "44.0 + 2.0素材 + 0.5视频 = 46.5 > 45.0 必须拦截"
        )
        XCTAssertTrue(
            WuMindShortDramaEngine.canAffordNextAction(actualSpentYuan: 42.0, prepCostYuan: 2.0, videoCostYuan: 0.5, budgetCapYuan: 45.0)
        )

        // Gate 6 & Gate 9: Co-star portrait invalidation + take-bound QA invalidation
        let take1 = WuMindShotTake(
            takeNumber: 1,
            engine: .kling,
            modelID: "kling-v3",
            promptUsed: "p1",
            revisionNote: "首版",
            videoFilename: "shot_e_t1.mp4",
            durationSeconds: 10.0,
            estimatedCostYuan: 4.0,
            usedReferenceImage: true,
            gatewayJobID: "job-1"
        )
        var projectWithTake = clean60s
        projectWithTake.shots[2].takes = [take1]
        projectWithTake.shots[2].activeTakeID = take1.id
        projectWithTake.shots[2].qaReport = WuMindShotQAReport(
            status: .passed,
            score: 95,
            takeID: take1.id,
            videoFilename: take1.videoFilename
        )
        XCTAssertNotNil(projectWithTake.shots[2].activeTakeQAReport)

        // Redrawing Su (co-star in ensembleShot where primary characterID is Lin!) MUST invalidate ensembleShot
        let inv = WuMindShortDramaEngine.invalidateAffectedShotsForCharacterPortraitChange(project: projectWithTake, characterID: su.id)
        XCTAssertEqual(inv.project.characters.first(where: { $0.id == su.id })?.portraitRevision, 2)
        XCTAssertTrue(inv.invalidatedKeyframeShotIDs.contains(ensembleShot.id))
        XCTAssertTrue(inv.reviewNeededShotIDs.contains(ensembleShot.id))
        XCTAssertNil(inv.project.shots[2].keyframeImageBase64)
        XCTAssertTrue(inv.project.shots[2].needsVisualReview)

        // Adding Take 2 clears stale QA report and resets needsVisualReview
        let take2 = WuMindShotTake(
            takeNumber: 2,
            engine: .kling,
            modelID: "kling-v3",
            promptUsed: "p2",
            revisionNote: "重拍",
            videoFilename: "shot_e_t2.mp4",
            durationSeconds: 10.0,
            estimatedCostYuan: 4.0,
            usedReferenceImage: true,
            gatewayJobID: "job-2"
        )
        let afterTake2 = WuMindShortDramaEngine.applySingleShotTake(
            project: inv.project,
            shotID: ensembleShot.id,
            take: take2,
            updatedFraming: nil,
            updatedVisualPrompt: nil,
            updatedDialogue: nil,
            keepDialogueAndVoice: true
        )
        XCTAssertNil(afterTake2.shots[2].qaReport)
        XCTAssertNil(afterTake2.shots[2].activeTakeQAReport)
        XCTAssertFalse(afterTake2.shots[2].needsVisualReview)

        // Mismatched QA report bound to take1 must NOT validate take2
        var staleCheck = afterTake2
        staleCheck.shots[2].qaReport = WuMindShotQAReport(status: .passed, score: 99, takeID: take1.id, videoFilename: take1.videoFilename)
        XCTAssertNil(staleCheck.shots[2].activeTakeQAReport)
        XCTAssertEqual(WuMindShortDramaEngine.buildEpisodeQASummary(for: staleCheck).passedShots, 0)

        // Switching back to take1 preserves take1's matching QA; switching again to take2 clears it
        let switchedToTake1 = WuMindShortDramaEngine.switchActiveTake(project: staleCheck, shotID: ensembleShot.id, takeID: take1.id)
        XCTAssertEqual(switchedToTake1.shots[2].qaReport?.takeID, take1.id)
        let switchedToTake2 = WuMindShortDramaEngine.switchActiveTake(project: switchedToTake1, shotID: ensembleShot.id, takeID: take2.id)
        XCTAssertNil(switchedToTake2.shots[2].qaReport)

        // Continuity check: clean 《种地！有什么难的》 has no vehicle logic error; mutated car color triggers alert
        let cleanIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: clean60s)
        XCTAssertFalse(cleanIssues.contains(where: { $0.kind == WuMindContinuityIssueKind.propOrLogicMismatch }))
        var swappedCar = clean60s
        swappedCar.shots[1].title = "白色轿车停村口"
        swappedCar.shots[1].actionBeat = "林少停稳白色轿车，拉左侧主驾驶门下车。"
        swappedCar.shots[1].visualPrompt = "白色轿车停在村口土路上。"
        let swapIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: swappedCar)
        XCTAssertTrue(swapIssues.contains(where: { $0.kind == WuMindContinuityIssueKind.propOrLogicMismatch && $0.summary.contains("座驾颜色") }))

        // Codable backward-compatibility round-trip for new fields
        let encoded = try JSONEncoder().encode(inv.project)
        let decoded = try JSONDecoder().decode(WuMindShortDramaProject.self, from: encoded)
        XCTAssertEqual(decoded.characters.first(where: { $0.id == su.id })?.portraitRevision, 2)
        XCTAssertTrue(decoded.shots[2].needsVisualReview)
    }

    func testKlingOfficialClientDualModeBearerAndLegacyJWTAuth() throws {
        XCTAssertEqual(KlingOfficialVideoClient.defaultBaseURL, "https://api-beijing.klingai.com")

        // Single API Key returns raw Bearer token without JWT signing
        let apiKeyConfig = KlingOfficialVideoClient.Config(apiKey: "  kling_single_key_12345  ")
        XCTAssertEqual(try KlingOfficialVideoClient.resolveBearerToken(config: apiKeyConfig), "kling_single_key_12345")

        // When both single API Key and legacy AK/SK are set, single API Key takes priority
        let dualConfig = KlingOfficialVideoClient.Config(
            apiKey: "kling_priority_key",
            accessKey: "ak_legacy",
            secretKey: "sk_legacy"
        )
        XCTAssertEqual(try KlingOfficialVideoClient.resolveBearerToken(config: dualConfig), "kling_priority_key")

        // Legacy AK/SK falls back to 3-part HS256 JWT
        let legacyConfig = KlingOfficialVideoClient.Config(accessKey: "ak_legacy", secretKey: "sk_legacy")
        let jwt = try KlingOfficialVideoClient.resolveBearerToken(config: legacyConfig)
        XCTAssertEqual(jwt.split(separator: ".").count, 3)
    }

    func testNoSubtitleDirectiveAndSmartAutoDubDecision() {
        let character = WuMindDramaCharacter(
            name: "林少",
            roleSummary: "男主",
            appearanceTag: "白衬衫黑西裤",
            voicePreset: .steadyMale
        )
        let shot = WuMindDramaShot(
            title: "所有人都在等吴少",
            sceneSetting: "电梯厅",
            sfxCue: "",
            visualPrompt: "男主走向电梯厅，女秘书低头查看平板。",
            dialogue: "所有人都在等吴少。",
            characterID: character.id
        )
        let project = WuMindShortDramaProject(
            title: "都市短剧",
            premise: "电梯厅对峙",
            characters: [character],
            shots: [shot]
        )
        let prompt = WuMindShortDramaEngine.composeGenerationPrompt(
            for: shot,
            character: character,
            project: project,
            hasReferenceImage: true,
            requestNativeAudio: true
        )
        XCTAssertTrue(prompt.contains("严禁画面出现字幕与文字"))
        XCTAssertTrue(prompt.contains("strictly NO subtitles"))
        XCTAssertTrue(prompt.contains("一字不差"))

        // smartAuto auto-dubs when native speech mismatches or reverses polarity
        let mismatched = WuMindShortDramaEngine.WuMindDialogueTranscriptAudit(
            similarity: 0.25,
            orderPreservingScore: 0.20,
            polarityReversed: false
        )
        XCTAssertTrue(WuMindShortDramaEngine.shouldAutoDubNativeAudio(
            audioMode: .smartAuto,
            hasNativeAudio: true,
            hasExpectedDialogue: true,
            transcriptAudit: mismatched
        ))

        let reversed = WuMindShortDramaEngine.WuMindDialogueTranscriptAudit(
            similarity: 0.90,
            orderPreservingScore: 0.90,
            polarityReversed: true
        )
        XCTAssertTrue(WuMindShortDramaEngine.shouldAutoDubNativeAudio(
            audioMode: .smartAuto,
            hasNativeAudio: true,
            hasExpectedDialogue: true,
            transcriptAudit: reversed
        ))

        let matched = WuMindShortDramaEngine.WuMindDialogueTranscriptAudit(
            similarity: 0.92,
            orderPreservingScore: 0.92,
            polarityReversed: false
        )
        XCTAssertFalse(WuMindShortDramaEngine.shouldAutoDubNativeAudio(
            audioMode: .smartAuto,
            hasNativeAudio: true,
            hasExpectedDialogue: true,
            transcriptAudit: matched
        ))

        XCTAssertFalse(WuMindShortDramaEngine.shouldAutoDubNativeAudio(
            audioMode: .nativeOnly,
            hasNativeAudio: true,
            hasExpectedDialogue: true,
            transcriptAudit: mismatched
        ))

        XCTAssertTrue(WuMindShortDramaEngine.shouldAutoDubNativeAudio(
            audioMode: .unifiedNeuralDubbing,
            hasNativeAudio: true,
            hasExpectedDialogue: true,
            transcriptAudit: matched
        ))
    }
}

private final class LockedArray<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element] = []

    func append(_ element: Element) {
        lock.lock()
        storage.append(element)
        lock.unlock()
    }

    func snapshot() -> [Element] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
