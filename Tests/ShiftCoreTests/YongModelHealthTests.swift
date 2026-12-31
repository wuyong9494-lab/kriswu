import Foundation
import XCTest
@testable import ShiftCore

final class YongModelHealthTests: XCTestCase {
    private func model(_ price: Double) -> WuMindPricingItem {
        .init(id: "test", provider: "test", displayName: "", inputPricePerMillion: price, outputPricePerMillion: price * 2)
    }
    func testCatalogDoesNotCountAsProofOrOverrideIdentity() {
        var t = WuMindCallTraceRecord(clientRequestID: "1", selectedChannel: "managed", selectedProvider: "test", selectedModelID: "m1",
               requestedDeepThinking: false, attachedImageCount: 0, requestedWebSearch: false, actualModelID: "m1", upstreamRoute: "test",
               host: "", endpointPath: "", thinkingParamSent: "", imagesSentCount: 0)
        XCTAssertNil(YongModelHealth.chatOutcome(t, hasAnswer: true))
        t.succeeded = true
        XCTAssertEqual(YongModelHealth.chatOutcome(t, hasAnswer: true), .unconfirmed)
        t.providerReportedModelID = "M1"
        XCTAssertNil(YongModelHealth.chatOutcome(t, hasAnswer: false))
        XCTAssertEqual(YongModelHealth.chatOutcome(t, hasAnswer: true), .delivered)
        t.providerModelConflict = true
        XCTAssertEqual(YongModelHealth.chatOutcome(t, hasAnswer: true), .mismatch)
        t.providerModelConflict = nil
        t.actualModelID = "m2"
        XCTAssertEqual(YongModelHealth.chatOutcome(t, hasAnswer: true), .mismatch)
    }

    func testStatisticsExcludeDuplicatesFailuresAndMediaFromChatLatency() throws {
        var stats = YongModelHealth()
        for (id, ms) in [("one",100), ("two",800), ("two",300)] {
            stats.record(.init(key: id, model:"a", capability:.chat, outcome:.delivered, firstMs:ms))
        }
        stats.record(.init(key:"three",model:"a",capability:.chat,outcome:.denied,firstMs:1000))
        stats.record(.init(key:"three",model:"a",capability:.video,outcome:.delivered))
        let r = try XCTUnwrap(stats.results(.chat)["a"])
        XCTAssertEqual(r.delivered,2); XCTAssertEqual(r.total,3); XCTAssertEqual(r.median,200)
        XCTAssertEqual(r.last.outcome,.denied)
        XCTAssertEqual(stats.results(.video)["a"]?.total,1)
        XCTAssertNil(stats.results(.image)["a"])
        XCTAssertLessThan(YongModelHealth.rank(model(2),order:.speed,result:r),YongModelHealth.rank(model(1),order:.speed,result:nil))
    }

    func testFailuresAndWalletAreSeparate() {
        typealias E = WuMindGatewayClient.GatewayError
        XCTAssertNil(YongModelHealth.Outcome.gateway(E.insufficientBalance))
        XCTAssertNil(YongModelHealth.Outcome.gateway(E.unauthorized))
        XCTAssertNil(YongModelHealth.Outcome.gateway(CancellationError()))
        XCTAssertEqual(YongModelHealth.Outcome.gateway(E.upstreamBalanceInsufficient("")),.credit)
        XCTAssertEqual(YongModelHealth.Outcome.gateway(E.modelNotEnabled("")),.unavailable)
        XCTAssertEqual(YongModelHealth.Outcome.gateway(E.upstreamAuthFailed("")),.denied)
        XCTAssertTrue(YongModelHealth.wallet(verified:false,exempt:false,balance:0).contains("待核对"))
        XCTAssertTrue(YongModelHealth.wallet(verified:true,exempt:true,balance:0).contains("免扣费"))
        XCTAssertTrue(YongModelHealth.wallet(verified:true,exempt:false,balance:0).contains("余额不足"))
    }

    func testEstimateAndRetention() throws {
        XCTAssertEqual(try XCTUnwrap(YongModelHealth.estimate(model(5))),0.01,accuracy:0.00001)
        XCTAssertNil(YongModelHealth.estimate(model(0)))
        XCTAssertNil(YongModelHealth.estimate(model(.nan)))
        var s = YongModelHealth()
        for n in 0..<180 { s.record(.init(key:String(n),model:"a",capability:.chat,outcome:.delivered)) }
        XCTAssertEqual(s.samples.count,120)
        XCTAssertEqual(s.samples.last?.key,"60")
    }
}

extension YongModelHealthTests {
    func testThousandTurnsStayReachableWithBoundedWindow() {
        typealias W = WuMindTranscriptWindow
        for count in [0,1,96,160,161,192,193,1000,10000] {
            var first: Int? = nil
            var covered = Set<Int>()
            repeat {
                let window = W.range(count:count,retainedStart:first,detached:true)
                XCTAssertLessThanOrEqual(window.count,2*W.page)
                covered.formUnion(window)
                if window.lowerBound == 0 { break }
                let start = max(0,window.lowerBound-W.page)
                XCTAssertTrue(W.range(count:count,retainedStart:start,detached:true).contains(window.lowerBound))
                first = start
            } while true
            XCTAssertEqual(covered.count,count)
            for target in 0..<count {
                let first = W.start(count:count,retainedStart:0,target:target)
                XCTAssertTrue(W.range(count:count,retainedStart:first,detached:true).contains(target))
            }
            XCTAssertEqual(W.range(count:count,retainedStart:0,detached:false).upperBound,count)
        }
    }
    func testMissingSlotsOnUpgradeCannotReplacePriorWallet() {
        for id in ["", "WM-LOC-123", "WM-000000"] {
            XCTAssertFalse(WuMindGatewayCredential.permitsFirstRegistration(accountID:id,slotIsMissing:true,priorWallet:true))
        }
        XCTAssertTrue(WuMindGatewayCredential.permitsFirstRegistration(accountID:"",slotIsMissing:true))
    }
    func testFailedSourceDoesNotDisplaceReadableOriginal() {
        let broken = WuMindWebCitation(title:"a",domain:"apple.com",url:"https://www.apple.com/newsroom",verifiedRead:true,fetchFailed:true)
        let snippet = WuMindWebCitation(title:"b",domain:"swift.org",url:"https://www.swift.org/",verifiedRead:false)
        let article = WuMindWebCitation(title:"c",domain:"swift.org",url:"https://www.swift.org/blog/",verifiedRead:true)
        XCTAssertNil(WuMindWebCitation.primarySource([broken]))
        XCTAssertEqual(WuMindWebCitation.primarySource([broken,snippet])?.id,snippet.id)
        XCTAssertEqual(WuMindWebCitation.primarySource([broken,snippet,article])?.id,article.id)
    }
}

extension YongModelHealthTests {
    func testVideoOrientationNeverFallsThroughToFirstEntry() {
        let sizes = ["480x854","1280x720","1792x1024","1024x1024"]
        XCTAssertEqual(YongVideoPolicy.size(aspect:.square1x1,resolution:.hd720,advertised:sizes),"1024x1024")
        XCTAssertNil(YongVideoPolicy.size(aspect:.portrait9x16,resolution:.fhd1080,advertised:sizes))
        XCTAssertNil(YongVideoPolicy.size(aspect:.landscape16x9,resolution:.sd480,advertised:sizes))
        XCTAssertEqual(YongVideoPolicy.size(aspect:.landscape16x9,resolution:.fhd1080,advertised:sizes),"1792x1024")
    }
    func testReceiptDoesNotTreatHoldAsCharge() throws {
        var receipt = YongMediaReceipt()
        receipt.merge(estimate:1.2,reserved:2)
        XCTAssertNil(receipt.settled)
        receipt.merge(estimate:7,final:.init(promptTokens:0,completionTokens:0,reasoningTokens:0,costYuan:1.1,
                                           balanceYuan:99,reservedYuan:2,releasedYuan:0.9))
        receipt.merge(reserved:nil)
        XCTAssertEqual(receipt.estimate,1.2)
        XCTAssertEqual(receipt.released,0.9)
        XCTAssertEqual(receipt.settled,1.1)
        let data = try JSONEncoder().encode(receipt)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("balance"))
        XCTAssertEqual(try JSONDecoder().decode(YongMediaReceipt.self,from:data),receipt)
    }
}

extension YongModelHealthTests {
    func testFirstLastFrameAndSubjectLimitsCheckedBeforeSubmit() throws {
        var m = WuMindCatalogModel(id: "demo-i2v", displayName: "Demo", capabilities: ["video"],
                                   pricingMode: "per_second", unitPriceYuan: 1, enabled: true)
        m.supportedParams = try JSONDecoder().decode(WuMindCatalogSupportedParams.self, from: Data(#"{"supportsInputReference":true,"supportsFirstLastFrame":true,"supportsSubjectReference":true,"maxRefImages":2}"#.utf8))
        XCTAssertNotNil(YongVideoPolicy.issue(model:m,first:false,last:false,references:0))
        XCTAssertNotNil(YongVideoPolicy.issue(model:m,first:true,last:true,references:1))
        XCTAssertNil(YongVideoPolicy.issue(model:m,first:true,last:true,references:0))
        m.supportedParams?.supportsSubjectReference = false
        XCTAssertNotNil(YongVideoPolicy.issue(model:m,first:true,last:false,references:1))
    }
}
