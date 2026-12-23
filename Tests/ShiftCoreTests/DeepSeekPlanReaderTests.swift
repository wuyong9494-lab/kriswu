import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class DeepSeekPlanReaderTests: XCTestCase {
    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
    private static let key = "synthetic-test-key"
    private static let table = """
    {"complete":true,"row_count":1,
    "headers":["圈号","卫星ID","卫星名称","地面站","数传开始时间","数传结束时间","数传信息","状态","自定义列"],
    "rows":[{"cells":["201","0BO1","测试星","示例站","2026/11/23 09:06:12","2026/11/23 09:07:18","通道A","TEST","备注"],
    "uncertain":false,"emergency_badge":true,"warnings":["示例警告"]}]}
    """

    func testRequestAndReadingPreserveSourceValues() async throws {
        let response = try Self.body(Self.table)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.key)")
            let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            XCTAssertEqual(payload?["model"] as? String, "deepseek-flash")
            XCTAssertEqual((payload?["response_format"] as? [String: String])?["type"], "json_object")
            let message = (payload?["messages"] as? [[String: Any]])?.first
            let content = message?["content"] as? [[String: Any]]
            let image = content?.first(where: { ($0["type"] as? String) == "image_url" })?["image_url"] as? [String: String]
            XCTAssertEqual(image?["url"], "data:image/jpeg;base64,\(Self.jpeg.base64EncodedString())")
            XCTAssertEqual(image?["detail"], "high")
            return (response, Self.http(200))
        }
        let row = try XCTUnwrap(result.rows.first)
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(row.satelliteID, "0BO1")
        XCTAssertEqual(row.start, "2026-11-23 09:06:12")
        XCTAssertEqual(row.end, "2026-11-23 09:07:18")
        XCTAssertEqual(row.cells[4], "2026/11/23 09:06:12")
        XCTAssertEqual(row.station, "示例站")
        XCTAssertEqual(row.status, "TEST")
        XCTAssertEqual(row.testStatusDetected, true)
        XCTAssertEqual(row.emergencyBadge, true)
        XCTAssertEqual(row.recognitionIssues, ["原图黄色警告：示例警告"])
        XCTAssertEqual(result.layout?.slots.last?.label, "自定义列")
        XCTAssertEqual(row.cells.last, "备注")
        XCTAssertNil(row.region)
        XCTAssertNil(result.header)
        XCTAssertTrue(result.strips.isEmpty)
    }

    func testResilientParsingHandlesFencedJSONNumericCellsAndFlagsUncertainRowsForReview() async throws {
        // Real-world DeepSeek V4.1-Flash output: fenced markdown, numeric cell, omitted optional fields,
        // blank 是否应急, missing seconds, slight row_count drift, uncertain row -> imports WITH yellow review flags!
        let fenced = """
        ```json
        {
          "complete": false,
          "row_count": 3,
          "headers": ["圈号", "卫星名称", "地面站", "数传开始时间", "数传结束时间", "是否应急", "状态"],
          "rows": [
            {"cells": [201, "高分一号", "喀什-1", "2026-11-24T09:06", "2026-11-24 09:16:00", "", "待执行"], "uncertain": true},
            {"cells": ["202", "高分二号", "密云-2", "11-24 10:12:30", "11-24 10:22:30", null, "已确认"]}
          ]
        }
        ```
        """
        let response = try Self.body(fenced)
        let reading = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
            (response, Self.http(200))
        }
        XCTAssertEqual(reading.rows.count, 2)
        XCTAssertEqual(reading.rows[0].orbit, "201")
        XCTAssertEqual(reading.rows[0].station, "喀什-1")
        XCTAssertEqual(reading.rows[0].start, "2026-11-24 09:06:00")
        XCTAssertNotNil(reading.rows[0].recognitionIssues, "Uncertain / incomplete / missing-seconds rows must carry yellow review warnings")
        XCTAssertTrue(reading.rows[0].recognitionIssues?.contains(where: { $0.contains("不完整") }) == true)
        XCTAssertTrue(reading.rows[0].recognitionIssues?.contains(where: { $0.contains("存疑") }) == true)
        XCTAssertEqual(reading.rows[1].start, "2026-11-24 10:12:30")
        XCTAssertEqual(reading.rows[1].end, "2026-11-24 10:22:30")
    }

    func testUnusableOrEmptyTablesStillReject() async throws {
        let badTables = [
            // Invalid calendar date leaves zero valid rows
            Self.table.replacingOccurrences(of: "2026/11/23 09:06:12", with: "2026/02/30 09:06:12"),
            // Missing required station leaves zero valid rows
            Self.table.replacingOccurrences(of: "\"示例站\"", with: "\"\""),
            // Missing required headers
            #"{"headers":["列1","列2"],"rows":[]}"#,
            // Empty rows
            #"{"headers":["卫星名称","地面站","数传开始时间"],"rows":[]}"#
        ]
        for json in badTables {
            let response = try Self.body(json)
            do {
                _ = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
                    (response, Self.http(200))
                }
                XCTFail("Unexpectedly accepted unusable table: \(json)")
            } catch let error as DeepSeekPlanReader.Failure {
                XCTAssertEqual(error, .incompleteTable)
            }
        }
    }

    func testAllowsSheetWithoutAnEndColumnButPreservesEmptyTimeAsEmpty() async throws {
        let table = """
        {"complete":true,"row_count":1,
        "headers":["卫星名称","地面站","数传开始时间"],
        "rows":[{"cells":["测试星","示例站","2026-11-23 09:06:12"],"uncertain":false,"emergency_badge":false,"warnings":[]}]}
        """
        let response = try Self.body(table)
        let found = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
            (response, Self.http(200))
        }
        XCTAssertEqual(found.rows.first?.end, "")
        XCTAssertNil(found.rows.first?.recognitionIssues)
        XCTAssertNil(found.rows.first?.emergencyBadge)
    }

    func testTruncatedReplyNeverImports() async throws {
        for response in [try Self.body(Self.table, finish: "length"), try Self.body("not json at all")] {
            do {
                _ = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
                    (response, Self.http(200))
                }
                XCTFail("Accepted truncated or non-JSON provider reply")
            } catch let error as DeepSeekPlanReader.Failure {
                XCTAssertEqual(error, .invalidResponse)
            }
        }
    }

    func testStatusErrorsDoNotExposeProviderBody() async throws {
        let expected: [(Int, DeepSeekPlanReader.Failure)] = [
            (302, .invalidResponse), (401, .unauthorized), (402, .insufficientBalance),
            (429, .rateLimited), (503, .unavailable)
        ]
        for (code, expectedError) in expected {
            do {
                _ = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
                    (Data(Self.key.utf8), Self.http(code))
                }
                XCTFail("Accepted HTTP \(code)")
            } catch let error as DeepSeekPlanReader.Failure {
                XCTAssertEqual(error, expectedError)
                XCTAssertFalse(error.localizedDescription.contains(Self.key))
            }
        }
    }

    func testNoNetworkForMissingKeyOrInvalidJPEG() async throws {
        let invalid: [(Data, String, DeepSeekPlanReader.Failure)] = [
            (Self.jpeg, "\n", .missingKey),
            (Self.jpeg, "one\ntwo", .missingKey),
            (Data(), Self.key, .invalidImage)
        ]
        for (image, key, expected) in invalid {
            do {
                _ = try await DeepSeekPlanReader.read(imageData: image, apiKey: key) { _ in
                    XCTFail("Invalid request was sent")
                    return (Data(), Self.http(200))
                }
                XCTFail("Accepted invalid input")
            } catch let error as DeepSeekPlanReader.Failure {
                XCTAssertEqual(error, expected)
            }
        }
    }

    func testOCRPlusVisionFusionUsesOfficialOCREndpointAndKnownStations() async throws {
        final class Counter: @unchecked Sendable { var calls = 0 }
        let counter = Counter()
        let ocrJSON = """
        \n\n{"id":"ocr-1","object":"ocr.result","created":1762790000,"purpose":"rich_layout_recognition","page_count":1,"pages":[{"index":0,"text":"<｜ref｜>table<｜/ref｜><｜box｜>[[10,20,980,900]]<｜/box｜>| 圈号 | 卫星ID | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间 |\\n| 201 | 0BO1 | 试验一号 | 航天驭星-喀什01 | 2026-11-23 09:06:12 | 2026-11-23 09:07:18 |","finish_reason":"stop"}]}
        """
        let chatTable = """
        {"complete":true,"row_count":1,
        "headers":["圈号","卫星ID","卫星名称","地面站","数传开始时间","数传结束时间"],
        "rows":[{"cells":["201","0BO1","试验一号","航天驭星-喀什01","2026-11-23 09:06:12","2026-11-23 09:07:18"],
        "uncertain":false,"emergency_badge":false,"warnings":[]}]}
        """
        let chatResponse = try Self.body(chatTable)
        let result = try await DeepSeekPlanReader.read(
            imageData: Self.jpeg,
            apiKey: Self.key,
            knownStations: ["航天驭星", "喀什", "密云"],
            useOCR: true
        ) { request in
            counter.calls += 1
            if counter.calls == 1 {
                XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/tools/ocr")
                XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
                let bodyString = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
                let purposeRange = try XCTUnwrap(bodyString.range(of: "name=\"purpose\""))
                let fileRange = try XCTUnwrap(bodyString.range(of: "name=\"file\""))
                XCTAssertLessThan(purposeRange.lowerBound, fileRange.lowerBound, "purpose field must precede file field")
                XCTAssertTrue(bodyString.contains("rich_layout_recognition"))
                return (Data(ocrJSON.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
            } else {
                XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
                let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual((payload?["thinking"] as? [String: String])?["type"], "enabled")
                XCTAssertEqual(payload?["reasoning_effort"] as? String, "low")
                let messages = payload?["messages"] as? [[String: Any]]
                let content = messages?.first?["content"] as? [[String: Any]]
                let prompt = content?.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String ?? ""
                XCTAssertTrue(prompt.contains("航天驭星-喀什01"), "Cleaned OCR table text must be passed into chat prompt")
                XCTAssertFalse(prompt.contains("<｜box｜>"), "OCR coordinate markers must be stripped")
                XCTAssertTrue(prompt.contains("航天驭星、喀什、密云"), "Known station glossary must be passed for reference")
                return (chatResponse, Self.http(200))
            }
        }
        XCTAssertEqual(counter.calls, 2)
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows.first?.station, "航天驭星-喀什01")
    }

    func testOCRFailureGracefullyFallsBackToVisionAndRetriesBlankJSON() async throws {
        final class Counter: @unchecked Sendable { var calls = 0 }
        let counter = Counter()
        let blankResponse = try Self.body("   ")
        let validResponse = try Self.body(Self.table)

        let result = try await DeepSeekPlanReader.read(
            imageData: Self.jpeg,
            apiKey: Self.key,
            useOCR: true
        ) { request in
            counter.calls += 1
            if counter.calls == 1 {
                // Simulate OCR gateway timeout JSON on HTTP 200
                let err = #"{"error":{"message":"OCR did not finish in time","code":"gateway_timeout_error"}}"#
                return (Data(err.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
            } else if counter.calls == 2 {
                // Simulate DeepSeek JSON-mode blank-space response on thinking attempt
                return (blankResponse, Self.http(200))
            } else {
                // Retry attempt must disable thinking and set temperature = 0
                let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual((payload?["thinking"] as? [String: String])?["type"], "disabled")
                XCTAssertEqual(payload?["temperature"] as? Double, 0.0)
                return (validResponse, Self.http(200))
            }
        }
        XCTAssertEqual(counter.calls, 3)
        XCTAssertEqual(result.rows.count, 1)
    }

    func testExtractAnchorHeadersFromOCRHandlesMarkdownAndHTMLTables() {
        let md = """
        今日数传计划
        | 圈号 | 卫星ID | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间 | 状态 |
        | --- | --- | --- | --- | --- | --- | --- |
        | 201 | 0BO1 | 试验一号 | 喀什-1 | 2026-11-23 09:06:12 | 2026-11-23 09:16:12 | 待执行 |
        """
        XCTAssertEqual(
            DeepSeekPlanReader.extractAnchorHeadersFromOCR(md),
            ["圈号", "卫星ID", "卫星名称", "地面站", "数传开始时间", "数传结束时间", "状态"]
        )

        let html = """
        <table>
          <tr><th>卫星名称</th><th>地面站</th><th>数传开始时间</th><th>创建时间</th></tr>
          <tr><td>试验二号</td><td>密云-2</td><td>2026-11-23 10:00:00</td><td>2026-11-22 18:00:00</td></tr>
        </table>
        """
        XCTAssertEqual(
            DeepSeekPlanReader.extractAnchorHeadersFromOCR(html),
            ["卫星名称", "地面站", "数传开始时间", "创建时间"]
        )

        let irrelevant = "| 姓名 | 班次 | 备注 |\n| --- | --- | --- |\n| 张三 | 白班 | 无 |"
        XCTAssertNil(DeepSeekPlanReader.extractAnchorHeadersFromOCR(irrelevant))
    }

    func testFourPageBurstPreservesThinkingVerifiedHeadersOCRRetryAndZeroFalseReviewIssues() async throws {
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            var ocrCalls = 0
            var page2OCRAttempts = 0
            var chatCalls = 0
            var thinkingEnabledCount = 0
            var carriedCleanHeaderPrompts = 0
            var carriedRawStrayHeaderPrompts = 0
            var progressStages: [String] = []

            func recordOCR(isPage2: Bool) -> Int {
                lock.lock()
                defer { lock.unlock() }
                ocrCalls += 1
                if isPage2 {
                    page2OCRAttempts += 1
                    return page2OCRAttempts
                }
                return 1
            }

            func recordChat(thinking: Bool, carriedClean: Bool, carriedStray: Bool) {
                lock.lock()
                chatCalls += 1
                if thinking { thinkingEnabledCount += 1 }
                if carriedClean { carriedCleanHeaderPrompts += 1 }
                if carriedStray { carriedRawStrayHeaderPrompts += 1 }
                lock.unlock()
            }

            func recordProgress(_ stage: String) {
                lock.lock()
                progressStages.append(stage)
                lock.unlock()
            }
        }

        let recorder = Recorder()
        let ocrImages: [Data] = (0..<4).map { Data([0xFF, 0xD8, 0xFF, UInt8(0xE0 + $0), 0xAA, 0xBB, 0xFF, 0xD9]) }

        // Page 0 raw OCR deliberately includes an extra stray Excel row-number column `行号`:
        // Pages 1..3 MUST inherit Page 0's LLM-cleaned headers (without `行号`), never the raw OCR header!
        let page0OCR = """
        {"pages":[{"index":0,"text":"| 行号 | 圈号 | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间 |\\n| --- | --- | --- | --- | --- | --- |\\n| 1 | 101 | 试验一号 | 喀什-1 | 2026-11-24 08:00:00 | 2026-11-24 08:10:00 |\\n| 2 | 102 | 试验一号 | 密云-2 | 2026-11-24 09:00:00 | 2026-11-24 09:10:00 |"}]}
        """
        let pageOtherOCR: [Int: String] = [
            1: """
            {"pages":[{"index":0,"text":"| 102 | 试验一号 | 密云-2 | 2026-11-24 09:00:00 | 2026-11-24 09:10:00 |\\n| 103 | 试验二号 | 三亚-1 | 2026-11-24 10:00:00 | 2026-11-24 10:10:00 |"}]}
            """,
            2: """
            {"pages":[{"index":0,"text":"| 104 | 试验二号 | 喀什-1 | 2026-11-24 11:00:00 | 2026-11-24 11:10:00 |"}]}
            """,
            3: """
            {"pages":[{"index":0,"text":"| 105 | 试验三号 | 密云-2 | 2026-11-24 12:00:00 | 2026-11-24 12:10:00 |"}]}
            """
        ]

        let pageChatTables: [String: String] = [
            "101": """
            {"complete":true,"row_count":2,"headers":["圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
            "rows":[{"cells":["101","试验一号","喀什-1","2026-11-24 08:00:00","2026-11-24 08:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]},
                    {"cells":["102","试验一号","密云-2","2026-11-24 09:00:00","2026-11-24 09:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]}]}
            """,
            "103": """
            {"complete":true,"row_count":2,"headers":["圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
            "rows":[{"cells":["102","试验一号","密云-2","2026-11-24 09:00:00","2026-11-24 09:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]},
                    {"cells":["103","试验二号","三亚-1","2026-11-24 10:00:00","2026-11-24 10:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]}]}
            """,
            "104": """
            {"complete":true,"row_count":1,"headers":["圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
            "rows":[{"cells":["104","试验二号","喀什-1","2026-11-24 11:00:00","2026-11-24 11:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]}]}
            """,
            "105": """
            {"complete":true,"row_count":1,"headers":["圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
            "rows":[{"cells":["105","试验三号","密云-2","2026-11-24 12:00:00","2026-11-24 12:10:00"],"uncertain":false,"emergency_badge":false,"warnings":[]}]}
            """
        ]

        let result = try await DeepSeekPlanReader.readBurst(
            imagesData: ocrImages,
            visualImagesData: ocrImages,
            apiKey: Self.key,
            knownStations: ["喀什", "密云", "三亚"],
            useOCR: true,
            onProgress: { stage in
                recorder.recordProgress(stage)
            }
        ) { request in
            if request.url?.absoluteString == "https://api.deepseek.com/v1/tools/ocr" {
                let body = try XCTUnwrap(request.httpBody)
                if body.range(of: ocrImages[0]) != nil {
                    _ = recorder.recordOCR(isPage2: false)
                    return (Data(page0OCR.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                } else if body.range(of: ocrImages[1]) != nil {
                    _ = recorder.recordOCR(isPage2: false)
                    return (Data(pageOtherOCR[1]!.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                } else if body.range(of: ocrImages[2]) != nil {
                    let attempt = recorder.recordOCR(isPage2: true)
                    if attempt == 1 {
                        // Simulate transient 429 on OCR: must retry and succeed instead of dropping OCR to nil!
                        return (Data(), Self.http(429, url: "https://api.deepseek.com/v1/tools/ocr"))
                    }
                    return (Data(pageOtherOCR[2]!.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                } else {
                    _ = recorder.recordOCR(isPage2: false)
                    return (Data(pageOtherOCR[3]!.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                }
            } else {
                let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                let thinkingType = (payload?["thinking"] as? [String: String])?["type"]
                let effort = payload?["reasoning_effort"] as? String
                let thinking = (thinkingType == "enabled" && effort == "low")
                let messages = payload?["messages"] as? [[String: Any]]
                let content = messages?.first?["content"] as? [[String: Any]]
                let prompt = content?.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String ?? ""
                let carriedClean = prompt.contains("[圈号 | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间]")
                let carriedStray = prompt.contains("[行号 | 圈号 |")
                recorder.recordChat(thinking: thinking, carriedClean: carriedClean, carriedStray: carriedStray)

                let tableJSON: String
                if prompt.contains("| 101 |") { tableJSON = pageChatTables["101"]! }
                else if prompt.contains("| 103 |") { tableJSON = pageChatTables["103"]! }
                else if prompt.contains("| 104 |") { tableJSON = pageChatTables["104"]! }
                else { tableJSON = pageChatTables["105"]! }
                return (try Self.body(tableJSON), Self.http(200))
            }
        }

        XCTAssertEqual(recorder.ocrCalls, 5, "4 OCR pages + 1 automatic retry after Page 2 HTTP 429")
        XCTAssertEqual(recorder.chatCalls, 4)
        XCTAssertEqual(recorder.thinkingEnabledCount, 4, "All burst pages must keep thinking enabled for high accuracy")
        XCTAssertEqual(recorder.carriedCleanHeaderPrompts, 3, "Pages 1..3 must inherit Page 0 LLM-cleaned headers")
        XCTAssertEqual(recorder.carriedRawStrayHeaderPrompts, 0, "Raw uncleaned OCR columns must never leak into continuation headers")
        XCTAssertFalse(recorder.progressStages.isEmpty)
        XCTAssertEqual(result.rows.map(\.orbit), ["101", "102", "103", "104", "105"])
        XCTAssertTrue(result.rows.allSatisfy { $0.recognitionIssues == nil }, "Aligned clean rows must have zero false review issues")
    }

    func testThinkingModeLengthTruncationAutomaticallyFallsBackToNonThinkingAndSucceeds() async throws {
        final class Counter: @unchecked Sendable {
            var calls = 0
            var firstMaxTokens: Int?
            var secondThinkingType: String?
            var secondMaxTokens: Int?
        }
        let counter = Counter()
        let truncated = try Self.body(#"{"complete":true,"headers":["卫星名称","地面站","数传开始时间"],"rows":[{"cells":["某星"#, finish: "length")
        let valid = try Self.body(Self.table)

        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { request in
            counter.calls += 1
            let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            if counter.calls == 1 {
                counter.firstMaxTokens = payload?["max_tokens"] as? Int
                return (truncated, Self.http(200))
            } else {
                counter.secondThinkingType = (payload?["thinking"] as? [String: String])?["type"]
                counter.secondMaxTokens = payload?["max_tokens"] as? Int
                return (valid, Self.http(200))
            }
        }
        XCTAssertEqual(counter.calls, 2)
        XCTAssertEqual(counter.firstMaxTokens, 65_536, "Thinking mode must allocate 64K token budget for DeepSeek-V4.1-Flash-1214")
        XCTAssertEqual(counter.secondThinkingType, "disabled", "Truncated thinking response must fall back to deterministic non-thinking")
        XCTAssertEqual(counter.secondMaxTokens, 32_768)
        XCTAssertEqual(result.rows.count, 1)
    }

    func testDoubleBlankJSONModeFallsBackToPlainTextExtractionWithoutResponseFormat() async throws {
        final class Counter: @unchecked Sendable {
            var calls = 0
            var thirdHadResponseFormat = true
        }
        let counter = Counter()
        let blank = try Self.body("    ")
        let plainWithThink = try Self.body("""
        <think>先核对 {列名} 与时间格式。</think>
        ```json
        \(Self.table)
        ```
        """)

        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { request in
            counter.calls += 1
            if counter.calls <= 2 {
                return (blank, Self.http(200))
            }
            let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            counter.thirdHadResponseFormat = (payload?["response_format"] != nil)
            return (plainWithThink, Self.http(200))
        }
        XCTAssertEqual(counter.calls, 3)
        XCTAssertFalse(counter.thirdHadResponseFormat, "Third attempt must omit response_format to bypass JSON-mode whitespace quirk")
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows.first?.station, "示例站")
    }

    func testResilientDecodingHandlesNullHeadersOnContinuationAndCompactArrayRows() async throws {
        let json = """
        {
          "complete": "true",
          "row_count": "2",
          "headers": null,
          "rows": [
            ["102", "试验一号", "喀什-1", "2026-11-24 09:00:00", "2026-11-24 09:10:00"],
            {"cells": ["103", "试验二号", "密云-2", "2026-11-24 10:00:00", "2026-11-24 10:10:00"], "uncertain": "false", "warnings": "黄色提示"},
            null
          ]
        }
        """
        let response = try Self.body(json)
        let result = try await DeepSeekPlanReader.read(
            imageData: Self.jpeg,
            apiKey: Self.key,
            carriedHeaders: ["圈号", "卫星名称", "地面站", "数传开始时间", "数传结束时间"]
        ) { _ in
            (response, Self.http(200))
        }
        XCTAssertEqual(result.rows.count, 2)
        XCTAssertEqual(result.rows[0].orbit, "102")
        XCTAssertEqual(result.rows[0].station, "喀什-1")
        XCTAssertNil(result.rows[0].recognitionIssues)
        XCTAssertEqual(result.rows[1].orbit, "103")
        XCTAssertEqual(result.rows[1].recognitionIssues, ["原图黄色警告：黄色提示"])
    }

    func testBurstAutoDiscoversHeaderPageRemapsMissingNoColumnAndDedupsOverlapCleanly() async throws {
        // 模拟用户从相册乱序勾选 2 张图：第 0 张无表头（续拍页），第 1 张带表头（含 No. 与 计划编号），
        // 且第 0 张返回的表头省略了 No. 列导致列数少 1，并且含全角破折号与毫秒时间：
        // readBurst 必须自动以第 1 张为表头锚点，按表头 remap 对齐列位，准确去重重叠行且零串列误报！
        let images: [Data] = [
            Data([0xFF, 0xD8, 0xFF, 0xE1, 0x11, 0x22, 0xFF, 0xD9]),
            Data([0xFF, 0xD8, 0xFF, 0xE2, 0x33, 0x44, 0xFF, 0xD9])
        ]
        let ocrPage0Headerless = """
        {"pages":[{"index":0,"text":"| P-2002 | 202 | 试验二号 | 密云－２ | ２０２６-１２-１６ ０９：１５：００.０００ | 2026-12-16 09:25:00 |\\n| P-2003 | 203 | 试验三号 | 三亚-1 | 2026-12-16 10:00:00 | 2026-12-16 10:10:00 |"}]}
        """
        let ocrPage1WithHeaders = """
        {"pages":[{"index":0,"text":"| No. | 计划编号 | 圈号 | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间 |\\n| --- | --- | --- | --- | --- | --- | --- |\\n| 1 | P-2001 | 201 | 试验一号 | 喀什-1 | 2026-12-16 08:00:00 | 2026-12-16 08:10:00 |\\n| 2 | P-2002 | 202 | 试验二号 | 密云-2 | 2026-12-16 09:15:00 | 2026-12-16 09:25:00 |"}]}
        """
        let chatPage1 = """
        {"complete":true,"row_count":2,"headers":["No.","计划编号","圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
        "rows":[{"cells":["1","P-2001","201","试验一号","喀什-1","2026-12-16 08:00:00","2026-12-16 08:10:00"]},
                {"cells":["2","P-2002","202","试验二号","密云-2","2026-12-16 09:15:00","2026-12-16 09:25:00"]}]}
        """
        // Page 0 omits "No." column -> 6 columns instead of 7, must remap cleanly to Page 1's 7-column anchor layout!
        let chatPage0 = """
        {"complete":true,"row_count":2,"headers":["计划编号","圈号","卫星名称","地面站","数传开始时间","数传结束时间"],
        "rows":[{"cells":["P-2002","202","试验二号","密云－２","２０２６-１２-１６ ０９：１５：００.０００","2026-12-16 09:25:00"]},
                {"cells":["P-2003","203","试验三号","三亚-1","2026-12-16 10:00:00","2026-12-16 10:10:00"]}]}
        """

        final class PromptCheck: @unchecked Sendable {
            private let lock = NSLock()
            var sawAntiDedupRule = false
            var sawCarriedHeadersOnPage0 = false
            func mark(antiDedup: Bool, carried: Bool) {
                lock.lock()
                if antiDedup { sawAntiDedupRule = true }
                if carried { sawCarriedHeadersOnPage0 = true }
                lock.unlock()
            }
        }
        let check = PromptCheck()

        let result = try await DeepSeekPlanReader.readBurst(
            imagesData: images,
            visualImagesData: images,
            apiKey: Self.key,
            useOCR: true
        ) { request in
            if request.url?.absoluteString == "https://api.deepseek.com/v1/tools/ocr" {
                let body = try XCTUnwrap(request.httpBody)
                if body.range(of: images[0]) != nil {
                    return (Data(ocrPage0Headerless.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                } else {
                    return (Data(ocrPage1WithHeaders.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
                }
            } else {
                let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                let messages = payload?["messages"] as? [[String: Any]]
                let content = messages?.first?["content"] as? [[String: Any]]
                let prompt = content?.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String ?? ""
                let isPage0 = prompt.contains("P-2003")
                check.mark(
                    antiDedup: prompt.contains("严禁自行去重或省略") && prompt.contains("纵向合并单元格"),
                    carried: isPage0 && prompt.contains("[No. | 计划编号 | 圈号 | 卫星名称 | 地面站 | 数传开始时间 | 数传结束时间]")
                )
                return (try Self.body(isPage0 ? chatPage0 : chatPage1), Self.http(200))
            }
        }

        XCTAssertTrue(check.sawAntiDedupRule)
        XCTAssertTrue(check.sawCarriedHeadersOnPage0, "第 0 张无表头时必须自动以第 1 张表头作为锚点并回传给第 0 张")
        XCTAssertEqual(result.rows.count, 3, "重叠行 P-2002 必须跨页去重为 1 条，最终保留 3 条不重复计划")
        XCTAssertEqual(result.mergedDuplicateCount, 1)
        XCTAssertEqual(Set(result.rows.map(\.orbit)), ["201", "202", "203"])
        XCTAssertTrue(result.rows.allSatisfy { $0.recognitionIssues == nil }, "remap 对齐后不应产生误报待核对")
    }

    func testSinglePhotoDeepSeekDedupsExactDuplicatesAndPreservesChannelsAndTestRows() async throws {
        let singlePage = """
        {"complete":true,"row_count":4,
        "headers":["序号","圈号","卫星名称","地面站","数传开始时间","数传结束时间","数传信息","状态"],
        "rows":[
          {"cells":["1","301","试验一号","喀什-01","2026-12-20 08:00:00","2026-12-20 08:10:00","通道1","等待数传"]},
          {"cells":["2","301","试验一号","喀什-1","2026-12-20 08:00:00","2026-12-20 08:10:00","通道1","等待数传"]},
          {"cells":["3","301","试验一号","喀什-01","2026-12-20 08:00:00","2026-12-20 08:10:00","通道2","等待数传"]},
          {"cells":["4","301","试验一号","喀什-01","2026-12-20 08:00:00","2026-12-20 08:10:00","通道1","test"]}
        ]}
        """
        let response = try Self.body(singlePage)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
            (response, Self.http(200))
        }
        XCTAssertEqual(result.mergedDuplicateCount, 1)
        XCTAssertEqual(result.rows.count, 3, "同页完全重复行去重后，应保留不同通道及 test 状态行")
        XCTAssertEqual(result.rows.filter { PassPlan.isExcludedFromSending($0) }.count, 1)
        XCTAssertEqual(Set(result.rows.filter { !PassPlan.isExcludedFromSending($0) }.map(\.info)), ["通道1", "通道2"])
    }

    func testSpreadsheetHallucinatedBadgeDoesNotOverrideExplicitNoAndPromptDistinguishesColumns() async throws {
        let json = """
        {"complete":true,"row_count":1,
        "headers":["卫星","地面站","圈次","数传开始时间","创建时间","是否应急","是否重点保障"],
        "rows":[{"cells":["SAT-1","喀什-1","101","2026-12-20 08:00:00","2026-12-19 12:00:00","不是","是"],
        "uncertain":false,"emergency_badge":true,"warnings":[]}]}
        """
        final class PromptHolder: @unchecked Sendable { var text = "" }
        let holder = PromptHolder()
        let response = try Self.body(json)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { request in
            let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let content = ((payload?["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
            holder.text = content?.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String ?? ""
            return (response, Self.http(200))
        }
        let row = try XCTUnwrap(result.rows.first)
        XCTAssertNil(row.emergencyBadge)
        XCTAssertEqual(PassPlan.emergency(row, layout: result.layout), false, "导出表格不应被误标 emergency_badge 覆盖「不是」")
        XCTAssertTrue(row.recognitionIssues?.contains(where: { $0.contains("应急") }) == true)
        XCTAssertTrue(holder.text.contains("是否重点保障"), "提示词必须明确区分「是否应急」与「是否重点保障」")
        XCTAssertTrue(holder.text.contains("emergency_badge 一律填 false"))
    }

    func testWebTableLeadingEmergencyBadgeCellPreventsRightShift() async throws {
        let json = """
        {"complete":true,"row_count":1,
        "headers":["No.","圈号","卫星名称","地面站","数传开始时间","数传结束时间","状态"],
        "rows":[{"cells":["应急","1","201","试验一号","喀什-1","2026-12-20 08:00:00","2026-12-20 08:10:00","等待数传"],
        "uncertain":false,"emergency_badge":false,"warnings":[]}]}
        """
        let response = try Self.body(json)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
            (response, Self.http(200))
        }
        let row = try XCTUnwrap(result.rows.first)
        XCTAssertEqual(row.orbit, "201")
        XCTAssertEqual(row.station, "喀什-1")
        XCTAssertEqual(row.emergencyBadge, true)
        XCTAssertEqual(PassPlan.emergency(row, layout: result.layout), true)
    }

    func testHighResOCRCrossChecksEmergencyMismatchAndFillsBlankEmergencyCell() async throws {
        let ocrJSON = """
        {"pages":[{"index":0,"text":"| 计划编号 | 卫星 | 地面站 | 数传开始时间 | 创建时间 | 是否应急 | 是否重点保障 |\\n| --- | --- | --- | --- | --- | --- | --- |\\n| P-1 | SAT-1 | 喀什-1 | 2026-12-20 08:00:00 | 2026-12-19 10:00:00 | 不是 | 是 |\\n| P-2 | SAT-2 | 密云-2 | 2026-12-20 09:00:00 | 2026-12-19 10:00:00 | 是 | 不是 |\\n| P-3 | SAT-3 | 三亚-1 | 2026-12-20 10:00:00 | 2026-12-19 10:00:00 | 不是 | 不是 |"}]}
        """
        let chatJSON = """
        {"complete":true,"row_count":3,
        "headers":["计划编号","卫星","地面站","数传开始时间","创建时间","是否应急","是否重点保障"],
        "rows":[
          {"cells":["P-1","SAT-1","喀什-1","2026-12-20 08:00:00","2026-12-19 10:00:00","是","是"]},
          {"cells":["P-2","SAT-2","密云-2","2026-12-20 09:00:00","2026-12-19 10:00:00","不是","不是"]},
          {"cells":["P-3","SAT-3","三亚-1","2026-12-20 10:00:00","2026-12-19 10:00:00","","不是"]}
        ]}
        """
        let chatResponse = try Self.body(chatJSON)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key, useOCR: true) { request in
            if request.url?.absoluteString == "https://api.deepseek.com/v1/tools/ocr" {
                return (Data(ocrJSON.utf8), Self.http(200, url: "https://api.deepseek.com/v1/tools/ocr"))
            }
            return (chatResponse, Self.http(200))
        }
        XCTAssertEqual(result.rows.count, 3)
        XCTAssertTrue(result.rows[0].recognitionIssues?.contains(where: { $0.contains("AI：是 vs OCR：不是") }) == true)
        XCTAssertTrue(result.rows[1].recognitionIssues?.contains(where: { $0.contains("AI：不是 vs OCR：是") }) == true)
        XCTAssertEqual(PassPlan.emergency(result.rows[2], layout: result.layout), false)
        XCTAssertTrue(result.rows[2].recognitionIssues?.contains(where: { $0.contains("高精 OCR 补全（不是）") }) == true)
    }

    func testMergedAdjacentYesNoCellsSplitCleanlyInDeepSeekReading() async throws {
        let json = """
        {"complete":true,"row_count":3,
        "headers":["卫星","地面站","数传开始时间","创建时间","是否应急","是否重点保障"],
        "rows":[
          {"cells":["SAT-1","喀什-1","2026-12-20 08:00:00","2026-12-19 10:00:00","不是是",""]},
          {"cells":["SAT-2","密云-2","2026-12-20 09:00:00","2026-12-19 10:00:00","","不是不是"]},
          {"cells":["SAT-3","三亚-1","2026-12-20 10:00:00","2026-12-19 10:00:00","是不是",""]}
        ]}
        """
        let response = try Self.body(json)
        let result = try await DeepSeekPlanReader.read(imageData: Self.jpeg, apiKey: Self.key) { _ in
            (response, Self.http(200))
        }
        XCTAssertEqual(result.rows.map { PassPlan.emergency($0, layout: result.layout) }, [false, false, true])
        XCTAssertEqual(result.rows[0].cells[4], "不是")
        XCTAssertEqual(result.rows[0].cells[5], "是")
        XCTAssertEqual(result.rows[1].cells[4], "不是")
        XCTAssertEqual(result.rows[1].cells[5], "不是")
        XCTAssertEqual(result.rows[2].cells[4], "是")
        XCTAssertEqual(result.rows[2].cells[5], "不是")
    }

    private static func body(_ content: String, finish: String = "stop") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": finish, "message": ["content": content]]]])
    }

    private static func http(_ code: Int, url: String = "https://api.deepseek.com/chat/completions") -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: url)!,
                        statusCode: code, httpVersion: nil, headerFields: nil)!
    }
}
