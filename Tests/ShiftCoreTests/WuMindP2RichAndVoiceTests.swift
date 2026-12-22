import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindP2RichAndVoiceTests: XCTestCase {
    func testStructuredLaTeXFractionRadicalBigOpAndMatrix() {
        let frac = WuMindMathFormatter.parseStructured(#"\frac{a+b}{c}"#)
        XCTAssertEqual(frac, .fraction(numerator: .text("a+b"), denominator: .text("c")))

        let rad = WuMindMathFormatter.parseStructured(#"\sqrt[3]{x^2+1}"#)
        guard case .radical(let deg, let radicand) = rad else {
            return XCTFail("Expected radical node, got \(rad)")
        }
        XCTAssertEqual(deg, .text("3"))
        guard case .row(let inner) = radicand, inner.count >= 2 else {
            return XCTFail("Expected row inside radicand, got \(radicand)")
        }
        XCTAssertEqual(inner[0], .script(base: .text("x"), sub: nil, sup: .text("2")))

        let sum = WuMindMathFormatter.parseStructured(#"\sum_{i=1}^{n} x_i"#)
        guard case .row(let sumRow) = sum, sumRow.count == 2 else {
            return XCTFail("Expected bigOp + script row, got \(sum)")
        }
        XCTAssertEqual(sumRow[0], .bigOp(symbol: "∑", lower: .text("i=1"), upper: .text("n")))
        XCTAssertEqual(sumRow[1], .script(base: .text("x"), sub: .text("i"), sup: nil))

        let mat = WuMindMathFormatter.parseStructured(#"\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}"#)
        XCTAssertEqual(
            mat,
            .matrix(
                kind: .paren,
                rows: [
                    [.text("1"), .text("2")],
                    [.text("3"), .text("4")],
                ]
            )
        )

        // Malformed unclosed braces must never crash
        let broken = WuMindMathFormatter.parseStructured(#"\frac{a+b"#)
        if case .fraction = broken {
            XCTAssertTrue(true)
        } else {
            XCTFail("Expected graceful fraction AST fallback")
        }
    }

    func testExpandedMermaidParsers() {
        let stateSrc = """
        stateDiagram-v2
          state "等待支付" as Pending
          [*] --> Pending
          Pending --> Paid : 回调成功
          Paid --> [*]
        """
        guard case .stateDiagram(let sNodes, let sEdges) = WuMindMermaidParser.parse(stateSrc) else {
            return XCTFail("Expected stateDiagram")
        }
        XCTAssertEqual(sNodes.count, 4)
        XCTAssertEqual(sEdges.count, 3)
        XCTAssertEqual(sEdges[1].label, "回调成功")

        let classSrc = """
        classDiagram
          class User {
            +String name
            +login()
          }
          class Order
          User --> Order : places
        """
        guard case .classDiagram(let classes, let cRels) = WuMindMermaidParser.parse(classSrc) else {
            return XCTFail("Expected classDiagram")
        }
        XCTAssertEqual(classes.count, 2)
        XCTAssertEqual(classes[0].members.count, 2)
        XCTAssertEqual(cRels.count, 1)
        XCTAssertEqual(cRels[0].label, "places")

        let erSrc = """
        erDiagram
          USER {
            int id PK
            string name
          }
          ORDER {
            int id PK
            int user_id FK
          }
          USER ||--o{ ORDER : creates
        """
        guard case .erDiagram(let entities, let erRels) = WuMindMermaidParser.parse(erSrc) else {
            return XCTFail("Expected erDiagram")
        }
        XCTAssertEqual(entities.count, 2)
        XCTAssertEqual(entities[0].attributes.count, 2)
        XCTAssertEqual(erRels.count, 1)
        XCTAssertEqual(erRels[0].cardinality, "||--o{")

        let ganttSrc = """
        gantt
          title 发布排期
          dateFormat YYYY-MM-DD
          section 开发
            核心重构 : done, t1, 2026-12-20, 2d
            联调测试 : active, t2, after t1, 1d
        """
        guard case .gantt(let title, let sections) = WuMindMermaidParser.parse(ganttSrc) else {
            return XCTFail("Expected gantt")
        }
        XCTAssertEqual(title, "发布排期")
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].tasks.count, 2)
        XCTAssertEqual(sections[0].tasks[0].status, "done")
        XCTAssertEqual(sections[0].tasks[1].status, "active")

        let mmSrc = """
        mindmap
          root((WuMind))
            画布
              公式
              图表
            语音
              音色
        """
        guard case .mindmap(let root) = WuMindMermaidParser.parse(mmSrc) else {
            return XCTFail("Expected mindmap")
        }
        XCTAssertEqual(root.label, "WuMind")
        XCTAssertEqual(root.children.count, 2)
        XCTAssertEqual(root.children[0].children.count, 2)
        XCTAssertEqual(root.children[1].children.first?.label, "音色")
    }

    func testLiveProtocolVoicePersonaInstructionsAndUserTranscript() throws {
        XCTAssertEqual(AILiveProtocol.VoicePersona.all.count, 8)
        XCTAssertEqual(AILiveProtocol.VoicePersona.validatedID("coral"), "coral")
        XCTAssertEqual(AILiveProtocol.VoicePersona.validatedID("invalid_voice"), "alloy")

        let update = try AILiveProtocol.sessionUpdate(
            omitNoiseReduction: true,
            voice: "coral",
            instructions: "背景：讨论排班优化"
        )
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: update) as? [String: Any])
        let session = try XCTUnwrap(root["session"] as? [String: Any])
        let audio = try XCTUnwrap(session["audio"] as? [String: [String: Any]])
        XCTAssertEqual(audio["output"]?["voice"] as? String, "coral")
        let instructions = try XCTUnwrap(session["instructions"] as? String)
        XCTAssertTrue(instructions.contains("讨论排班优化"))

        let model = try XCTUnwrap(AILiveProtocol.models.first)
        let mintReq = try AILiveProtocol.tokenRequest(
            model: model,
            apiKey: "fake-key",
            voice: "bogus",
            instructions: "测试上下文"
        )
        let mintBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(mintReq.httpBody)) as? [String: Any])
        let mintSession = try XCTUnwrap(mintBody["session"] as? [String: Any])
        let mintAudio = try XCTUnwrap(mintSession["audio"] as? [String: [String: Any]])
        XCTAssertEqual(mintAudio["output"]?["voice"] as? String, "alloy")
        XCTAssertTrue((mintSession["instructions"] as? String)?.contains("测试上下文") == true)

        let eventBytes = Data(#"{"type":"conversation.item.input_audio_transcription.completed","transcript":"帮我查一下明天的班次"}"#.utf8)
        XCTAssertEqual(try AILiveProtocol.parse(eventBytes), .userTranscriptCompleted("帮我查一下明天的班次"))
    }
}
