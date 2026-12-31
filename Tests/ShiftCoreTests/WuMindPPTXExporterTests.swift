import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ShiftCore

/// Full OpenXML structural & functional regression tests for WUMIND's autonomous `.pptx` PowerPoint engine:
/// - Acceptance Scenario 1: Single-sentence "做一份 8 页年终工作总结" (zero fabricated metrics, real editable .pptx)
/// - Acceptance Scenario 2: PDF + Excel grounded report with citations, editable tables, and native charts backed by embedded .xlsx
/// - Automated quality self-repair (text overflow, element overlap, blank slides, chart/table alignment)
final class WuMindPPTXExporterTests: XCTestCase {

    func testStationViewsAndLogoKeepTheirAspectInPPTX() throws {
        let jpg = Data([0xff,0xd8, 0xff,0xe1,0,4,0,0, 0xff,0xc2,0,11,8,5,160,3,42,1,1,17,0])
        let png = Data([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82,0,0,6,64,0,0,3,132])
        XCTAssertEqual(WuMindSlideImage.aspect(jpg), 9.0/16.0)
        XCTAssertEqual(WuMindSlideImage.aspect(png), 16.0/9.0)
        for bytes in [jpg, png] {
            for n in 0..<bytes.count { XCTAssertNil(WuMindSlideImage.aspect(bytes.prefix(n))) }
        }
        XCTAssertNil(WuMindSlideImage.aspect(Data([255,216,255,225,0,0,255,217])))
        let frame = CGRect(x: 1120, y: 260, width: 690, height: 560)
        let fit = WuMindSlideImage.fitted(WuMindSlideImage.aspect(jpg), in: frame)
        XCTAssertEqual(fit.width, 315)
        XCTAssertEqual(fit.midX, frame.midX)
        XCTAssertEqual(fit.midY, frame.midY)
        let demo = WuMindPPTDeck(title: "模拟", subtitle: "", slides: [
            .init(id: 1, title: "封面", layout: .cover, bullets: []),
            .init(id: 2, title: "机位", bullets: ["站区"], imageDataBase64: jpg.base64EncodedString())
        ], logoDataBase64: png.base64EncodedString())
        let archive = unpackZIP(try WuMindPPTXExporter.make(deck: demo))
        let slide = String(decoding: try XCTUnwrap(archive["ppt/slides/slide2.xml"]), as: UTF8.self)
        let dims = WuMindPPTXExporter.computeSlideGeometry(for: "机位", hasLogo: true)
        let width = Int((Double(dims.contentHeight)*9/16).rounded())
        XCTAssertTrue(slide.contains("cx=\"\(width)\" cy=\"\(dims.contentHeight)\""))
        XCTAssertTrue(slide.contains("cx=\"782222\" cy=\"440000\""))
    }

    // MARK: - Acceptance Scenario 1: 一句话「做一份 8 页年终工作总结」不虚构业绩数字 + 真 .pptx

    func testAcceptanceScenario1_EightSlideYearEndSummaryNoFabricationAndValidPPTX() throws {
        let prompt = "做一份 8 页年终工作总结"
        XCTAssertEqual(WuMindPPTEngine.extractRequestedSlideCount(from: prompt, fallback: 6), 8)

        // Simulate an LLM response that accidentally hallucinates a concrete revenue number and a chart despite zero uploaded data.
        let simulatedJSON = """
        ```json
        {
          "title": "2026 年度工作总结与 2027 规划",
          "subtitle": "聚焦重点任务复盘、能力沉淀与来年目标对齐",
          "slides": [
            { "title": "2026 年度工作总结", "layout": "cover", "bullets": ["年度复盘与来年行动规划"], "speakerNotes": "各位领导、同事大家好，今天汇报我 2026 年度的核心工作复盘。" },
            { "title": "目录与汇报框架", "layout": "agenda", "bullets": ["年度核心任务回顾", "关键成果与亮点", "问题复盘与改进", "2027 年重点规划"], "speakerNotes": "整体汇报分为四个部分，重点交代真实产出与来年改进计划。" },
            { "title": "年度核心业绩指标", "layout": "metrics", "highlightMetric": "¥1,280万", "highlightLabel": "年度完成营收", "bullets": ["主线项目按期交付，保障核心业务平稳运行", "【待补】请填入实际完成率与考核口径"], "speakerNotes": "本页展示核心 KPI 指标，具体数字将在会前按财务口径核对填入。" },
            { "title": "季度推进趋势", "layout": "chart", "bullets": ["各季度节奏保持稳定推进"], "chart": { "kind": "bar", "title": "季度完成额", "unit": "万元", "categories": ["Q1","Q2","Q3","Q4"], "series": [{"name": "完成额", "values": [260, 310, 340, 370]}] }, "speakerNotes": "各季度推进节奏与关键节点说明。" },
            { "title": "重点项目与协同成果", "layout": "twoColumn", "bullets": ["建立标准化交付流程，缩短交接耗时", "跨团队协作打通关键阻塞环节", "沉淀复用文档与操作规范", "【待补】补充代表性项目名称与验收结果"], "speakerNotes": "重点汇报跨团队协同与方法沉淀。" },
            { "title": "问题剖析与反思", "layout": "table", "bullets": ["聚焦可落地的根因与改进措施"], "table": { "headers": ["问题类别", "现状描述", "改进措施"], "rows": [["需求变更", "中期需求波动导致返工", "建立冻结与评审机制"], ["进度监控", "【待补】具体延期环节", "引入周度风险预警"]] }, "speakerNotes": "直面不足，聚焦机制优化。" },
            { "title": "2027 年度目标与行动计划", "layout": "bullets", "bullets": ["明确 Q1 核心上线里程碑与责任分工", "【待补】核定年度 KPI 考核指标", "强化自动化测试与质量门禁建设"], "speakerNotes": "介绍明年一季度起跑计划与资源需求。" },
            { "title": "总结与致谢", "layout": "summary", "bullets": ["感谢团队支持，以上【待补】指标将在提交前补齐真实数据", "欢迎各位领导提出宝贵建议"], "speakerNotes": "感谢聆听，请各位领导批评指正。" }
          ]
        }
        ```
        """

        let parsed = WuMindPPTEngine.parseDeck(from: simulatedJSON, fallbackTopic: prompt, theme: .executiveBlue)
        let inspected = WuMindPPTEngine.inspectAndRepair(
            parsed,
            expectedSlideCount: 8,
            hasSourceMaterials: false,
            webSearchUsed: false
        )

        // 1. Exact 8 slides, zero fabricated business numbers!
        XCTAssertEqual(inspected.slides.count, 8)
        XCTAssertEqual(inspected.slides[2].highlightMetric, "【待补】", "无原始资料时绝不允许保留虚构营收数字")
        XCTAssertNil(inspected.slides[3].chart, "无原始资料时应把虚构图表降级为待补可编辑表格")
        XCTAssertNotNil(inspected.slides[3].table)
        XCTAssertGreaterThanOrEqual(inspected.qualityReport?.pendingPlaceholderCount ?? 0, 2)

        // 2. Export real `.pptx` & perform strict OpenXML package integrity audit
        let pptxData = try WuMindPPTXExporter.make(deck: inspected)
        let parts = try assertValidOpenXMLPPTX(pptxData, expectedSlides: 8, expectedCharts: 0)

        // Verify fabricated figure never enters slide XML and editable tables + notes exist
        let slide3XML = String(decoding: try XCTUnwrap(parts["ppt/slides/slide3.xml"]), as: UTF8.self)
        XCTAssertFalse(slide3XML.contains("1,280万"))
        XCTAssertTrue(slide3XML.contains("【待补】"))
        let slide6XML = String(decoding: try XCTUnwrap(parts["ppt/slides/slide6.xml"]), as: UTF8.self)
        XCTAssertTrue(slide6XML.contains("<a:tbl>"), "表格页必须输出 PowerPoint/WPS 原生可编辑 DrawingML 表格")
        let notes1XML = String(decoding: try XCTUnwrap(parts["ppt/notesSlides/notesSlide1.xml"]), as: UTF8.self)
        XCTAssertTrue(notes1XML.contains("2026 年度的核心工作复盘"))
    }

    // MARK: - Acceptance Scenario 2: PDF + Excel 资料 -> 带引用 + 可编辑表格 + 真 Excel 驱动图表 .pptx

    func testAcceptanceScenario2_PDFAndExcelSourcesEditableChartEmbeddedXLSXAndCitations() throws {
        // 1. Parse real CSV/Excel-like source + PDF-like text via WuMindAttachmentParser
        let csvRaw = "季度,实际营收(万元),目标营收(万元)\nQ1,128.5,120\nQ2,156.0,150\nQ3,189.2,180\nQ4,234.8,210\n"
        let csvDoc = try WuMindAttachmentParser.extract(data: Data(csvRaw.utf8), filename: "2026经营台账.csv")
        XCTAssertTrue(csvDoc.extractedText.contains("234.8"))

        // 2. Build grounded presentation referencing uploaded PDF & Excel
        var deck = WuMindPPTDeck(
            title: "2026 年度经营分析与项目复盘汇报",
            subtitle: "数据来源：2026经营台账.xlsx · 年度项目审计报告.pdf",
            theme: .minimalIvory,
            slides: [
                .init(
                    id: 1,
                    title: "2026 年度经营分析汇报",
                    layout: .cover,
                    bullets: ["基于财务台账与项目审计原文生成，全部数字可溯源"],
                    speakerNotes: "本次汇报全部数据严格引用 2026 经营台账与项目审计报告。",
                    citations: ["来源：2026经营台账.xlsx", "来源：年度项目审计报告.pdf"]
                ),
                .init(
                    id: 2,
                    title: "各季度营收达成与目标对比",
                    layout: .chart,
                    bullets: [
                        "全年四个季度均超额完成目标，Q4 达到 234.8 万元",
                        "Q4 同比 Q1 增长 82.7%，增长斜率持续抬升",
                        "建议在 PowerPoint / WPS 中点击「编辑数据」直接联动更新"
                    ],
                    speakerNotes: "从右侧柱状图可见，四个季度实际营收均高于预算目标，Q4 突破 234.8 万元。",
                    chart: .init(
                        kind: .bar,
                        title: "2026 季度实际营收 vs 目标",
                        unit: "万元",
                        categories: ["Q1", "Q2", "Q3", "Q4"],
                        series: [
                            .init(name: "实际营收", values: [128.5, 156.0, 189.2, 234.8]),
                            .init(name: "目标营收", values: [120.0, 150.0, 180.0, 210.0])
                        ]
                    ),
                    citations: ["来源：2026经营台账.xlsx · Sheet1"]
                ),
                .init(
                    id: 3,
                    title: "重点项目交付核查表",
                    layout: .table,
                    bullets: ["核心里程碑均按审计报告节点验收，缺失发票项已标待补"],
                    speakerNotes: "下表逐项核对三大重点项目交付状态与原文出处。",
                    table: .init(
                        headers: ["项目名称", "合同额(万)", "验收状态", "出处"],
                        rows: [
                            ["测控平台一期", "180.0", "已验收", "审计报告.pdf 第 3 页"],
                            ["数据中台升级", "210.5", "试运行", "审计报告.pdf 第 7 页"],
                            ["备件保供协议", "【待补】", "待签章", "需补充盖章扫描件"]
                        ]
                    ),
                    citations: ["来源：年度项目审计报告.pdf · 第 3-7 页"],
                    pendingItems: ["待补：备件保供协议最终合同金额"]
                ),
                .init(
                    id: 4,
                    title: "各业务线占比与趋势（折线图）",
                    layout: .chart,
                    bullets: ["核心测控业务占比稳步提升"],
                    speakerNotes: "展示核心业务占比变化趋势。",
                    chart: .init(
                        kind: .line,
                        title: "毛利率变化趋势",
                        unit: "%",
                        categories: ["Q1", "Q2", "Q3", "Q4"],
                        series: [.init(name: "综合毛利率", values: [41.2, 43.5, 45.8, 48.1])]
                    ),
                    citations: ["来源：2026经营台账.xlsx · 利润率表"]
                ),
                .init(
                    id: 5,
                    title: "总结与下阶段行动建议",
                    layout: .summary,
                    bullets: [
                        "保持高毛利测控产品线投入，延续 Q4 增长动能",
                        "优先补齐备件保供协议合同额并完成归档"
                    ],
                    speakerNotes: "总结本年度经营亮点与下一步落地分工。",
                    citations: ["来源：年度项目审计报告.pdf · 第 12 页"]
                )
            ],
            audience: .executive,
            sourceFiles: ["2026经营台账.xlsx", "年度项目审计报告.pdf"]
        )

        deck = WuMindPPTEngine.inspectAndRepair(deck, expectedSlideCount: nil, hasSourceMaterials: true, webSearchUsed: false)
        XCTAssertEqual(deck.qualityReport?.editableChartsCount, 2)
        XCTAssertEqual(deck.qualityReport?.editableTablesCount, 1)
        XCTAssertGreaterThanOrEqual(deck.qualityReport?.citationsCount ?? 0, 5)

        // 3. Export `.pptx` and verify EVERY OpenXML part + nested Excel `.xlsx` workbook!
        let pptxData = try WuMindPPTXExporter.make(deck: deck)
        let parts = try assertValidOpenXMLPPTX(pptxData, expectedSlides: 5, expectedCharts: 2)

        // Check chart1.xml links to Microsoft_Excel_Worksheet1.xlsx and embeds live editable workbook!
        let chart1XML = String(decoding: try XCTUnwrap(parts["ppt/charts/chart1.xml"]), as: UTF8.self)
        XCTAssertTrue(chart1XML.contains("<c:barChart>"))
        XCTAssertTrue(chart1XML.contains("<c:externalData r:id=\"rId1\">"))
        XCTAssertTrue(chart1XML.contains("234.8"))

        let xlsx1Data = try XCTUnwrap(parts["ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx"], "图表必须内嵌可编辑 Excel 工作簿")
        let xlsx1Parts = unpackZIP(xlsx1Data)
        XCTAssertEqual(
            Set(xlsx1Parts.keys),
            ["[Content_Types].xml", "_rels/.rels", "xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/styles.xml", "xl/worksheets/sheet1.xml"]
        )
        for (_, xmlBytes) in xlsx1Parts {
            XCTAssertTrue(XMLParser(data: xmlBytes).parse(), "内嵌 Excel 工作簿中每个 XML 必须严格合法")
        }
        let sheet1XML = String(decoding: try XCTUnwrap(xlsx1Parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet1XML.contains("实际营收"))
        XCTAssertTrue(sheet1XML.contains("<v>234.8</v>"))
        XCTAssertTrue(sheet1XML.contains("<v>210</v>"))

        // 4. Simulate user editing 1 slide title + 1 chart numeric value and re-exporting!
        deck.slides[1].title = "各季度营收达成（已人工复核）"
        deck.slides[1].chart?.series[0].values[3] = 260.5
        let editedData = try WuMindPPTXExporter.make(deck: deck)
        let editedParts = try assertValidOpenXMLPPTX(editedData, expectedSlides: 5, expectedCharts: 2)
        let editedSlide2 = String(decoding: try XCTUnwrap(editedParts["ppt/slides/slide2.xml"]), as: UTF8.self)
        XCTAssertTrue(editedSlide2.contains("各季度营收达成（已人工复核）"))
        let editedSheet1 = String(
            decoding: try XCTUnwrap(unpackZIP(try XCTUnwrap(editedParts["ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx"]))["xl/worksheets/sheet1.xml"]),
            as: UTF8.self
        )
        XCTAssertTrue(editedSheet1.contains("<v>260.5</v>"))
    }

    // MARK: - Automated Quality Inspector Self-Repair Test

    func testQualityInspectorRepairsOverflowOverlapBlankSlidesAndMismatchedChartSeries() throws {
        let malformed = WuMindPPTDeck(
            title: "这是一份非常非常非常非常非常非常非常长而且明显会溢出的超长演示文稿主标题用于测试自动压缩防溢出",
            subtitle: "测试副标题",
            theme: .midnightTech,
            slides: [
                .init(id: 1, title: "封面", layout: .cover, bullets: ["副说明"]),
                .init(id: 2, title: "", layout: .bullets, bullets: []), // completely blank slide!
                .init(
                    id: 3,
                    title: "碰撞与溢出测试页",
                    layout: .chart,
                    bullets: ["1", "2", "3", "4", "5", "6", "7"], // exceeds max bullets!
                    table: .init(headers: ["A", "B"], rows: [["1"]]), // collides with chart + mismatched col count!
                    chart: .init(
                        kind: .pie,
                        title: "占比",
                        categories: ["甲", "乙", "丙"],
                        series: [
                            .init(name: "S1", values: [50, 30]), // missing 3rd value!
                            .init(name: "S2", values: [10, 20, 30]) // pie only allows 1 series!
                        ]
                    )
                ),
                .init(id: 4, title: "总结", layout: .summary, bullets: ["收尾要点"])
            ]
        )

        let repaired = WuMindPPTEngine.inspectAndRepair(malformed, expectedSlideCount: nil, hasSourceMaterials: true, webSearchUsed: false)
        let report = try XCTUnwrap(repaired.qualityReport)

        XCTAssertEqual(repaired.slides.count, 3, "空白页必须自动剔除")
        XCTAssertGreaterThan(report.blankSlidesFixedCount, 0)
        XCTAssertGreaterThan(report.overflowFixedCount, 0)
        XCTAssertGreaterThan(report.overlapFixedCount, 0)
        XCTAssertGreaterThan(report.dataConsistencyFixedCount, 0)

        let chartSlide = repaired.slides[1]
        XCTAssertNil(chartSlide.table, "同页表格与图表冲突必须保留主视觉元素避免遮挡")
        XCTAssertEqual(chartSlide.chart?.series.count, 1, "饼图只保留单序列")
        XCTAssertEqual(chartSlide.chart?.series.first?.values.count, 3, "序列长度必须对齐类目数")
        XCTAssertLessThanOrEqual(chartSlide.bullets.count, 4)

        // Export pie chart `.pptx` and verify strict XML validity
        let pptx = try WuMindPPTXExporter.make(deck: repaired)
        let parts = try assertValidOpenXMLPPTX(pptx, expectedSlides: 3, expectedCharts: 1)
        let pieXML = String(decoding: try XCTUnwrap(parts["ppt/charts/chart1.xml"]), as: UTF8.self)
        XCTAssertTrue(pieXML.contains("<c:pieChart>"))
        XCTAssertFalse(pieXML.contains("<c:catAx>"), "ECMA-376 规定饼图不得包含 catAx/valAx")
    }

    // MARK: - P1 Data Fidelity: Blank Cells vs Genuine Zero, Percentages & Custom Units

    func testExcelChartPreservesBlankCellsGenuineZeroPercentagesAndCustomUnits() throws {
        // Sheet 1: Custom unit "台" in header, genuine "0", genuine blank "" and "-" (must NOT become 0!)
        let volumeSheet = WuMindExcelSheetProvenance(
            sheetName: "设备出货",
            cellRange: "A1:C5",
            headers: ["季度", "出货量（台）", "退货量（台）"],
            rows: [
                ["Q1", "120", "0"],
                ["Q2", "", "2"],
                ["Q3", "185", "-"],
                ["Q4", "0", "1"]
            ]
        )
        let volumeChart = try XCTUnwrap(volumeSheet.extractChartData(preferredKind: .bar))
        XCTAssertEqual(volumeChart.unit, "台", "必须从表头准确提取单位「台」，严禁硬编码「万元」")
        XCTAssertEqual(volumeChart.sourceRange, "设备出货!A1:C5")
        XCTAssertEqual(volumeChart.series.count, 2)
        // Series 0 ("出货量（台）"): [120, nil, 185, 0] — Q2 blank stays nil, Q4 genuine 0 stays 0.0!
        XCTAssertEqual(volumeChart.series[0].values, [120.0, nil, 185.0, 0.0])
        // Series 1 ("退货量（台）"): [0, 2, nil, 1] — Q1 genuine 0 stays 0.0, Q3 "-" stays nil!
        XCTAssertEqual(volumeChart.series[1].values, [0.0, 2.0, nil, 1.0])

        // Sheet 2: Pure percentage sheet with blank cell and genuine "0%"
        let marginSheet = WuMindExcelSheetProvenance(
            sheetName: "毛利率趋势",
            cellRange: "A1:B5",
            headers: ["季度", "毛利率（%）"],
            rows: [
                ["Q1", "32.5%"],
                ["Q2", ""],
                ["Q3", "0%"],
                ["Q4", "41.0%"]
            ]
        )
        let marginChart = try XCTUnwrap(marginSheet.extractChartData(preferredKind: .line))
        XCTAssertEqual(marginChart.unit, "%")
        XCTAssertEqual(marginChart.sourceRange, "毛利率趋势!A1:B5")
        XCTAssertEqual(marginChart.series.first?.isPercentage, true)
        let pctVals = try XCTUnwrap(marginChart.series.first?.values)
        XCTAssertEqual(pctVals.count, 4)
        XCTAssertEqual(try XCTUnwrap(pctVals[0]), 0.325, accuracy: 0.0001)
        XCTAssertNil(pctVals[1], "空白百分比单元格必须保持 nil")
        XCTAssertEqual(try XCTUnwrap(pctVals[2]), 0.0, accuracy: 0.0001, "真实 0% 必须保留为 0.0")
        XCTAssertEqual(try XCTUnwrap(pctVals[3]), 0.41, accuracy: 0.0001)

        // Export both charts into a real `.pptx` and verify BOTH chart XML and embedded `.xlsx`!
        let deck = WuMindPPTDeck(
            title: "数据保真验收",
            subtitle: "空白单元格与百分比测试",
            theme: .executiveBlue,
            slides: [
                .init(id: 1, title: "封面", layout: .cover, bullets: ["核验空值、0、百分比与自定义单位"]),
                .init(id: 2, title: "出货量对比", layout: .chart, bullets: ["验证空单元格不转 0"], chart: volumeChart, citations: ["来源：设备出货!A1:C5"]),
                .init(id: 3, title: "毛利率变化", layout: .chart, bullets: ["验证百分比与空值断点"], chart: marginChart, citations: ["来源：毛利率趋势!A1:B5"])
            ]
        )
        let pptxData = try WuMindPPTXExporter.make(deck: deck)
        let parts = try assertValidOpenXMLPPTX(pptxData, expectedSlides: 3, expectedCharts: 2)

        // Check Chart 1 XML + embedded XLSX (Volume)
        let chart1XML = String(decoding: try XCTUnwrap(parts["ppt/charts/chart1.xml"]), as: UTF8.self)
        XCTAssertTrue(chart1XML.contains("<c:dispBlanksAs val=\"gap\"/>"))
        XCTAssertTrue(chart1XML.contains("（台）"), "图表标题应带真实单位（台）")
        XCTAssertFalse(chart1XML.contains("万元"), "绝不能出现硬编码的万元")
        // Q4 (idx=3) genuine 0 in Series 0 MUST appear, while Q2 (idx=1) blank MUST be omitted from Series 0!
        XCTAssertTrue(chart1XML.contains("<c:pt idx=\"3\"><c:v>0</c:v></c:pt>"), "真实 0 必须写入图表点")

        let xlsx1Parts = unpackZIP(try XCTUnwrap(parts["ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx"]))
        let sheet1XML = String(decoding: try XCTUnwrap(xlsx1Parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet1XML.contains("<c r=\"B2\"><v>120</v></c>"))
        XCTAssertFalse(sheet1XML.contains("r=\"B3\""), "Q2 出货量空白单元格 B3 在内嵌 Excel 中必须留空而非写 0")
        XCTAssertTrue(sheet1XML.contains("<c r=\"B5\"><v>0</v></c>"), "Q4 真实 0 必须保留在 B5")
        XCTAssertTrue(sheet1XML.contains("<c r=\"C2\"><v>0</v></c>"), "Q1 真实 0 必须保留在 C2")
        XCTAssertFalse(sheet1XML.contains("r=\"C4\""), "Q3 缺失单元格 C4 在内嵌 Excel 中必须留空")

        // Check Chart 2 XML + embedded XLSX (Percentage)
        let chart2XML = String(decoding: try XCTUnwrap(parts["ppt/charts/chart2.xml"]), as: UTF8.self)
        XCTAssertTrue(chart2XML.contains("<c:formatCode>0.0%</c:formatCode>"))
        XCTAssertTrue(chart2XML.contains("<c:numFmt formatCode=\"0.0%\" sourceLinked=\"1\"/>"))
        let numCacheStart = try XCTUnwrap(chart2XML.range(of: "<c:numCache>"))
        let numCacheEnd = try XCTUnwrap(chart2XML.range(of: "</c:numCache>"))
        let chart2NumCache = String(chart2XML[numCacheStart.lowerBound..<numCacheEnd.upperBound])
        XCTAssertFalse(chart2NumCache.contains("<c:pt idx=\"1\">"), "Q2 空白百分比点在 chart2.xml 的 numCache 中必须省略以触发 gap")
        XCTAssertTrue(chart2NumCache.contains("<c:pt idx=\"2\"><c:v>0</c:v></c:pt>"), "Q3 真实 0% 必须写入 numCache")

        let xlsx2Parts = unpackZIP(try XCTUnwrap(parts["ppt/embeddings/Microsoft_Excel_Worksheet2.xlsx"]))
        let sheet2XML = String(decoding: try XCTUnwrap(xlsx2Parts["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet2XML.contains("<c r=\"B2\" s=\"1\"><v>0.325</v></c>"))
        XCTAssertFalse(sheet2XML.contains("r=\"B3\""), "Q2 空白百分比单元格 B3 必须留空")
        XCTAssertTrue(sheet2XML.contains("<c r=\"B4\" s=\"1\"><v>0</v></c>"))
    }

    // MARK: - Strict OpenXML Package Integrity Validator

    @discardableResult
    private func assertValidOpenXMLPPTX(
        _ data: Data,
        expectedSlides: Int,
        expectedCharts: Int
    ) throws -> [String: Data] {
        let parts = unpackZIP(data)
        XCTAssertFalse(parts.isEmpty, "PPTX ZIP 解包为空")

        let required = [
            "[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "docProps/app.xml",
            "ppt/presentation.xml", "ppt/_rels/presentation.xml.rels",
            "ppt/presProps.xml", "ppt/viewProps.xml", "ppt/tableStyles.xml",
            "ppt/theme/theme1.xml", "ppt/slideMasters/slideMaster1.xml",
            "ppt/slideMasters/_rels/slideMaster1.xml.rels",
            "ppt/slideLayouts/slideLayout1.xml", "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
            "ppt/notesMasters/notesMaster1.xml", "ppt/notesMasters/_rels/notesMaster1.xml.rels"
        ]
        for req in required {
            XCTAssertNotNil(parts[req], "缺少必需 OpenXML 部件：\(req)")
        }

        // 1. Every XML & .rels part must strictly parse cleanly
        for (path, bytes) in parts where path.hasSuffix(".xml") || path.hasSuffix(".rels") {
            XCTAssertTrue(XMLParser(data: bytes).parse(), "XML 语法非法：\(path)")
        }

        // 2. Verify exact slide & notesSlide & chart counts
        for i in 1...expectedSlides {
            XCTAssertNotNil(parts["ppt/slides/slide\(i).xml"], "缺少 slide\(i).xml")
            XCTAssertNotNil(parts["ppt/slides/_rels/slide\(i).xml.rels"], "缺少 slide\(i).xml.rels")
            XCTAssertNotNil(parts["ppt/notesSlides/notesSlide\(i).xml"], "缺少 notesSlide\(i).xml")
            XCTAssertNotNil(parts["ppt/notesSlides/_rels/notesSlide\(i).xml.rels"], "缺少 notesSlide\(i).xml.rels")
        }
        if expectedCharts > 0 {
            for c in 1...expectedCharts {
                XCTAssertNotNil(parts["ppt/charts/chart\(c).xml"], "缺少 chart\(c).xml")
                XCTAssertNotNil(parts["ppt/charts/_rels/chart\(c).xml.rels"], "缺少 chart\(c).xml.rels")
                XCTAssertNotNil(parts["ppt/embeddings/Microsoft_Excel_Worksheet\(c).xlsx"], "缺少内嵌 Excel 工作簿 \(c)")
            }
        }

        // 3. Verify EVERY Relationship Target in EVERY .rels file resolves to an existing ZIP entry!
        let targetRegex = try NSRegularExpression(pattern: #"Target="([^"]+)""#)
        for (relsPath, bytes) in parts where relsPath.hasSuffix(".rels") {
            let xml = String(decoding: bytes, as: UTF8.self)
            let baseDir: String
            if relsPath == "_rels/.rels" {
                baseDir = ""
            } else {
                // e.g. "ppt/slides/_rels/slide1.xml.rels" -> "ppt/slides"
                baseDir = ((relsPath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            }
            let ns = xml as NSString
            for match in targetRegex.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
                let target = ns.substring(with: match.range(at: 1))
                let resolved = resolveRelativeOPCPath(baseDir: baseDir, target: target)
                XCTAssertNotNil(parts[resolved], "断链关系：\(relsPath) -> \(target)（解析为 \(resolved)）")
            }
        }

        // 4. Verify EVERY Override PartName in [Content_Types].xml exists in the ZIP!
        let ctXML = String(decoding: try XCTUnwrap(parts["[Content_Types].xml"]), as: UTF8.self)
        let partRegex = try NSRegularExpression(pattern: #"PartName="/([^"]+)""#)
        let ctNS = ctXML as NSString
        for match in partRegex.matches(in: ctXML, range: NSRange(location: 0, length: ctNS.length)) {
            let partPath = ctNS.substring(with: match.range(at: 1))
            XCTAssertNotNil(parts[partPath], "[Content_Types].xml 声明了不存在的部件：\(partPath)")
        }

        // 5. Verify unique cNvPr id per slide (duplicate shape IDs trigger PowerPoint Repair!)
        let idRegex = try NSRegularExpression(pattern: #"<p:cNvPr id="(\d+)""#)
        for i in 1...expectedSlides {
            let sXML = String(decoding: try XCTUnwrap(parts["ppt/slides/slide\(i).xml"]), as: UTF8.self)
            let ns = sXML as NSString
            let ids = idRegex.matches(in: sXML, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
            XCTAssertEqual(ids.count, Set(ids).count, "slide\(i).xml 存在重复的 cNvPr id，会触发 PowerPoint 修复弹窗")
        }

        return parts
    }

    private func resolveRelativeOPCPath(baseDir: String, target: String) -> String {
        var components = baseDir.isEmpty ? [] : baseDir.split(separator: "/").map(String.init)
        for seg in target.split(separator: "/").map(String.init) {
            if seg == ".." {
                if !components.isEmpty { components.removeLast() }
            } else if seg != "." && !seg.isEmpty {
                components.append(seg)
            }
        }
        return components.joined(separator: "/")
    }

    private func unpackZIP(_ data: Data) -> [String: Data] {
        let bytes = Array(data)
        func le(_ start: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | (Int(bytes[start + $1]) << (8 * $1)) }
        }
        var index = 0
        var out: [String: Data] = [:]
        while index + 30 <= bytes.count, le(index, 4) == 0x0403_4B50 {
            let nameLen = le(index + 26, 2)
            let extraLen = le(index + 28, 2)
            let size = le(index + 18, 4)
            let bodyStart = index + 30 + nameLen + extraLen
            guard bodyStart + size <= bytes.count else { return [:] }
            let name = String(decoding: bytes[(index + 30)..<(index + 30 + nameLen)], as: UTF8.self)
            out[name] = Data(bytes[bodyStart..<(bodyStart + size)])
            index = bodyStart + size
        }
        return out
    }
}

extension WuMindPPTXExporterTests {
    func testSignedMultiSeriesGeometryMatchesEditablePowerPointAndWorkbook() throws {
        let chart = WuMindPPTDeck.ChartData(kind: .bar, title: "计划偏差", unit: "人天",
                                            categories: ["任务 A", "任务 B", "任务 C", "  "],
                                            series: [.init(name: "上周", values: [3, -2, 2, 0]),
                                                     .init(name: "本周", values: [2, 1, nil, 0])])
        let plot = WuMindPPTChartPlot(chart)
        XCTAssertEqual(plot.chart.categories.last, "项 4")
        XCTAssertEqual(plot.y(-2), 1, accuracy: 0.0001)
        XCTAssertEqual(plot.y(0), 0.6, accuracy: 0.0001)
        XCTAssertEqual(plot.y(3), 0, accuracy: 0.0001)
        XCTAssertEqual(plot.valueLabel(1, 2), "—")
        XCTAssertEqual(plot.valueLabel(1, 3), "0")
        let deck = WuMindPPTDeck(title: "检验", subtitle: "口径", theme: .executiveBlue,
                                 slides: [.init(id: 1, title: chart.title, layout: .chart, bullets: [], chart: chart)])
        let ppt = try WuMindPPTXExporter.make(deck: deck)
        let parts = try assertValidOpenXMLPPTX(ppt, expectedSlides: 1, expectedCharts: 1)
        let xml = String(decoding: try XCTUnwrap(parts["ppt/charts/chart1.xml"]), as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<c:ser>").count, 3)
        XCTAssertTrue(xml.contains("<c:v>-2</c:v>"))
        XCTAssertTrue(xml.contains("<c:invertIfNegative val=\"0\"/>"))
        let workbook = unpackZIP(try XCTUnwrap(parts["ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx"]))
        let sheet = String(decoding: try XCTUnwrap(workbook["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet.contains("<c r=\"B3\"><v>-2</v></c>"))
        XCTAssertTrue(sheet.contains("<c r=\"C5\"><v>0</v></c>"))
        XCTAssertFalse(sheet.contains("r=\"C4\""))
    }

    func testPieRulesMissingPercentAndMixedExtremes() throws {
        var source = WuMindPPTDeck.ChartData(kind: .pie, title: "比例", categories: ["甲", "乙", "丙", "丁"],
                                             series: [.init(name: "A", values: [0.25, .nan, 0.75], isPercentage: true)])
        let plot = WuMindPPTChartPlot(source)
        XCTAssertEqual(plot.pieShares, [0.25, 0, 0.75, 0])
        XCTAssertEqual(plot.valueLabel(0, 0), "25%")
        XCTAssertEqual(plot.valueLabel(0, 1), "—")
        source.series[0].values = [0, 0, nil]
        XCTAssertEqual(WuMindPPTChartPlot(source).chart.kind, .bar)
        source.series[0].values = [.greatestFiniteMagnitude, -.greatestFiniteMagnitude]
        let signed = WuMindPPTChartPlot(source)
        XCTAssertEqual(signed.chart.kind, .bar)
        XCTAssertEqual(signed.y(0), 0.5)
        source.series = [.init(name: "A", values: [3, nil, 2]), .init(name: "B", values: [2, nil, 1])]
        XCTAssertEqual(WuMindPPTChartPlot(source).chart.series.count, 2)
        XCTAssertEqual(WuMindPPTChartPlot(source).chart.kind, .bar)
        source.kind = .line
        XCTAssertEqual(WuMindPPTChartPlot(source).chart.series[0].values, [3, nil, 2, nil])
    }
}
