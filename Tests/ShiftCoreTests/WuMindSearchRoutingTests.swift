import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindSearchRoutingTests: XCTestCase {
    func testOwnChatSelectsGatewayOnlyWhenNoPersonalSearchKeyAndSessionExists() {
        XCTAssertEqual(WuMindSearchRouting.firstRoute(usesOwnChat: true, hasPersonalKey: true, hasGatewaySession: true), .personal)
        XCTAssertEqual(WuMindSearchRouting.firstRoute(usesOwnChat: true, hasPersonalKey: false, hasGatewaySession: true), .gateway)
        XCTAssertEqual(WuMindSearchRouting.firstRoute(usesOwnChat: true, hasPersonalKey: false, hasGatewaySession: false), .unavailable)
        XCTAssertEqual(WuMindSearchRouting.firstRoute(usesOwnChat: false, hasPersonalKey: true, hasGatewaySession: true), .gateway)
    }

    func testOwnChatRequiresConsentBeforeSubmittingSearchToGateway() {
        XCTAssertTrue(WuMindSearchRouting.requiresGatewayConsent(usesOwnChat: true, route: .gateway))
        XCTAssertFalse(WuMindSearchRouting.requiresGatewayConsent(usesOwnChat: true, route: .personal))
        XCTAssertFalse(WuMindSearchRouting.requiresGatewayConsent(usesOwnChat: false, route: .gateway))
    }

    func testEvidenceRequiresReadableTextAndNeverTrustsAnEmptyFullTextFlag() {
        let items: [WuMindWebSearchResult] = [
            .init(title: "空", url: "https://example.com/no-body", snippet: " ", readStatus: "full_text"),
            .init(title: "链接", url: "javascript:alert(1)", snippet: "内容"),
            .init(title: "摘要", url: "https://example.com/news", snippet: "内容", readStatus: "full_text", extractedText: " "),
            .init(title: "原文", url: "https://example.com/read", snippet: "", readStatus: "full_text", extractedText: "正文"),
            .init(title: "失败", url: "https://example.com/fail", snippet: "摘要", readStatus: "fetch_failed")
        ]
        let usable = WuMindAgentTools.usableSearchResults(items)
        XCTAssertEqual(usable.map(\.title), ["摘要", "原文", "失败"])
        XCTAssertEqual(usable.map(\.isFullTextRead), [false, true, false])
        XCTAssertTrue(usable.last?.isFetchFailed == true)
        let observation = WuMindAgentTools.formatSearchObservation(query: "新闻", provider: "mock", results: items)
        XCTAssertTrue(observation.contains("已读原文 1 篇"))
        XCTAssertFalse(observation.contains("javascript:"))
    }

    func testArchivedSourcesUseActualDestinationAndRejectNonWebLinks() throws {
        let legacy = #"{"id":"1","title":"公告","domain":"spoof.example","url":"https://www.example.org/report","snippet":"摘要","verifiedRead":false}"#
        var source = try JSONDecoder().decode(WuMindWebCitation.self, from: Data(legacy.utf8))
        XCTAssertEqual(source.sourceLabel, "example.org")
        for badURL in ["javascript:alert(1)", "file:///tmp/report", "https://user:pass@example.org"] {
            source.url = badURL
            XCTAssertNil(source.sourceURL)
        }
    }

    func testAllFailureNeedsExplicitChoiceEvenWithoutBackupAndPartialEvidenceDoesNot() {
        let fallback = WuMindSearchRouting.decision(hasSearchEvidence: false, route: .personal, gatewayReady: true)
        XCTAssertTrue(fallback.shouldAsk)
        XCTAssertTrue(fallback.offerGateway)
        let failedGateway = WuMindSearchRouting.decision(hasSearchEvidence: false, route: .gateway, gatewayReady: true)
        XCTAssertTrue(failedGateway.shouldAsk)
        XCTAssertFalse(failedGateway.offerGateway)
        let unavailable = WuMindSearchRouting.decision(hasSearchEvidence: false, route: .unavailable, gatewayReady: false)
        XCTAssertTrue(unavailable.shouldAsk)
        XCTAssertFalse(unavailable.offerGateway)
        XCTAssertFalse(WuMindSearchRouting.decision(hasSearchEvidence: true, route: .personal, gatewayReady: true).shouldAsk)
    }

    func testFailedGatewayEnvelopeCannotSupplyEvidenceEvenWithLinks() throws {
        func status(_ flags: String) throws -> String {
            let json = """
            {\(flags)"query":"最新公告","provider":"tavily","costYuan":0,
             "results":[{"title":"公告","url":"https://example.org/report","snippet":"摘要"}]}
            """
            return try JSONDecoder().decode(WuMindWebSearchResponse.self, from: Data(json.utf8)).evidenceStatus
        }
        XCTAssertEqual(try status(#""ok":false,"status":"ok","#), "upstream_error")
        XCTAssertEqual(try status(#""code":"unauthorized","#), "unauthorized")
        XCTAssertEqual(try status(#""status":"no_results","#), "no_results")
        XCTAssertEqual(try status(#""ok":true,"status":"ok","#), "ok")
        XCTAssertEqual(try status(""), "ok")
    }

    func testSearchEvidenceNeedsContentAndReadableLink() throws {
        let json = """
        {"ok":true,"status":"ok","query":"公告","provider":"fixture","costYuan":0,
         "results":[{"title":"空页","url":"https://source.example/empty","snippet":"  ","readStatus":"full_text","extractedText":" "},
                    {"title":"坏链接","url":"https://source.example:65536/info","snippet":"摘要"}]}
        """
        let response = try JSONDecoder().decode(WuMindWebSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.evidenceStatus, "no_results")
        XCTAssertTrue(WuMindAgentTools.usableSearchResults(response.results).isEmpty)
        XCTAssertFalse(response.results[0].isFullTextRead)
        XCTAssertEqual(response.results[0].readStatusBadge, "仅搜到摘要")
        let fetch = #"{"ok":true,"url":"https://source.example/empty","readStatus":"full_text","extractedText":" "}"#
        XCTAssertFalse(try JSONDecoder().decode(WuMindWebFetchResponse.self, from: Data(fetch.utf8)).isFullTextRead)
    }

    func testWorkerSSEStringStatusPreservesFailureReason() async throws {
        let client = WuMindGatewayClient(dataTransport: { _ in fatalError("Unexpected request") }, streamTransport: { _, status, line in
            try status(200)
            try await line("event: error")
            try await line(#"data: {"ok":false,"status":"upstream_error","httpStatus":502,"code":"upstream_error","error":"联网搜索上游暂不可用。","costYuan":0,"results":[]}"#)
        })
        var failures: [String] = []
        for try await event in client.streamWebSearch(gatewayURL: "https://worker.example", userToken: "fixture", query: "公告") {
            guard case let .error(status, code, message) = event else { XCTFail("Expected an error event"); continue }
            XCTAssertEqual(status, 502)
            XCTAssertEqual(code, "upstream_error")
            failures.append(message)
        }
        XCTAssertEqual(failures, ["联网搜索上游暂不可用。"])
    }

    func testPersonalFailureDoesNotSubmitToAnotherProvider() async {
        let result = await WuMindAgentTools.directWebSearch(query: "新闻", tavilyKey: "tvly-mock", allowPublicFallback: false) {
            request in
            XCTAssertEqual(request.url?.host, "api.tavily.com")
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.summary.contains("Tavily"))
        XCTAssertTrue(result.searchResults.isEmpty)
    }

    func testEmptyOrInvalidBraveResultsAreNotEvidence() async {
        let result = await WuMindAgentTools.directWebSearch(query: "新闻", braveKey: "mock", allowPublicFallback: false) {
            request in
            XCTAssertEqual(request.url?.host, "api.search.brave.com")
            let json = #"{"web":{"results":[{"title":"invalid","url":"javascript:alert(1)"}]}}"#
            return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.searchResults.isEmpty)
    }

    func testPersonalTavilyReturnsStructuredRealCitationsAsSnippets() async {
        let result = await WuMindAgentTools.directWebSearch(query: "新闻", tavilyKey: "tvly-mock", allowPublicFallback: false) {
            request in
            let json = #"{"results":[{"title":"Report","url":"https://example.com/news","content":"Public snippet"}]}"#
            return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.searchResults.map(\.url), ["https://example.com/news"])
        XCTAssertEqual(result.searchResults.map(\.isFullTextRead), [false])
    }
}
