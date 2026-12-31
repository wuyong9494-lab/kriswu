import Foundation

/// No network, inference, macro content, or user-controlled formula/XML fragments.
/// The editable narrative and the computed data appendix are separate.
struct DutyReportDraft: Identifiable, Sendable {
    enum Format: String, CaseIterable, Sendable {
        case word = "docx", excel = "xlsx", slides = "pptx"
        var title: String {
            switch self {
            case .word: return "Word"
            case .excel: return "Excel"
            case .slides: return "PPT"
            }
        }
    }

    let id = UUID()
    let title: String
    let period: String
    var text: String
    let months: [DutyReport.Month]
    let holidayKnown: Bool

    func export(_ format: Format) throws -> Data {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf16.count <= 8000 else { throw CocoaError(.fileWriteInvalidFileName) }
        switch format {
        case .word: return word()
        case .excel: return excel()
        case .slides: return try slides()
        }
    }

    private var paragraphs: [String] {
        text.split(whereSeparator: \.isNewline).map { clean(String($0)) }
    }

    private func clean(_ s: String) -> String {
        String(s.unicodeScalars.filter {
            ($0.value >= 32 && $0.value != 65534 && $0.value != 65535) || $0.value == 9
        })
    }

    private func xml(_ s: String) -> String {
        clean(s).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private func package(_ files: [(String, String)], root: String, types: String) -> Data {
        let index = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>\(types)</Types>
        """
        let links = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="\(root)"/>
        </Relationships>
        """
        let all = [("[Content_Types].xml", index), ("_rels/.rels", links)] + files
        return WuMindPPTXExporter.storedZIP(all.map { ($0.0, Data($0.1.utf8)) })
    }

    private func word() -> Data {
        func line(_ s: String, heading: Bool = false) -> String {
            """
            <w:p><w:pPr><w:spacing w:after="220" w:line="390" w:lineRule="auto"/></w:pPr>
            <w:r><w:rPr>\(heading ? "<w:b/>" : "")<w:color w:val="\(heading ? "244C87" : "1D2939")"/>
            <w:sz w:val="\(heading ? 36 : 24)"/></w:rPr><w:t xml:space="preserve">\(xml(s))</w:t></w:r></w:p>
            """
        }
        let document = """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>\(line(title, heading: true))\(paragraphs.map { line($0) }.joined())</w:body></w:document>
        """
        return package([("word/document.xml", document)], root: "word/document.xml",
                       types: #"<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>"#)
    }

    private func excel() -> Data {
        let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let book = """
        <workbook xmlns="\(spreadsheet)" xmlns:r="\(relationships)"><sheets>
        <sheet name="报告" sheetId="1" r:id="rId1"/><sheet name="月度明细" sheetId="2" r:id="rId2"/>
        </sheets></workbook>
        """
        let links = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="\(relationships)/worksheet" Target="worksheets/sheet1.xml"/>
        <Relationship Id="rId2" Type="\(relationships)/worksheet" Target="worksheets/sheet2.xml"/>
        </Relationships>
        """
        func cell(_ s: String) -> String { #"<c t="inlineStr"><is><t xml:space="preserve">\#(xml(s))</t></is></c>"# }
        func num(_ i: Int) -> String { "<c><v>\(i)</v></c>" }
        func sheet(_ rows: [String], width: Int) -> String {
            let body = rows.map { "<row>" + $0 + "</row>" }.joined()
            return """
            <worksheet xmlns="\(spreadsheet)"><cols><col min="1" max="7" width="\(width)" customWidth="1"/></cols>
            <sheetData>\(body)</sheetData></worksheet>
            """
        }
        let headers = ["月份", "纳入天数", "期间天数", "工作量", "上班", "遥测", "其中节假日遥测"].map(cell).joined()
        let rows = months.map { month -> String in
            let info = cell(month.title) + num(month.days.count) + num(month.expected)
            if month.days.isEmpty { return info + String(repeating: cell("—"), count: 4) }
            return info + num(month.work) + num(month.present) + num(month.duty) + (holidayKnown ? num(month.holidayDuty) : cell("—"))
        }
        let types = """
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        """
        return package([("xl/workbook.xml", book), ("xl/_rels/workbook.xml.rels", links),
                        ("xl/worksheets/sheet1.xml", sheet(([title] + paragraphs).map(cell), width: 122)),
                        ("xl/worksheets/sheet2.xml", sheet([headers] + rows, width: 20))], root: "xl/workbook.xml", types: types)
    }

    private func slides() throws -> Data {
        typealias Slide = WuMindPPTDeck.Slide
        var pages = [Slide(id: 1, title: clean(title), layout: .cover, bullets: [period])]
        var bullets: [String] = []
        func appendPage() {
            pages.append(Slide(id: pages.count + 1, title: "工作回顾 · \(pages.count)", layout: .bullets, bullets: bullets))
            bullets = []
        }
        for paragraph in paragraphs {
            var remaining = paragraph[...]
            while !remaining.isEmpty {
                let part = remaining.prefix(46)
                bullets.append(String(part))
                remaining = remaining.dropFirst(part.count)
                if bullets.count == 3 { appendPage() }
            }
        }
        if !bullets.isEmpty { appendPage() }
        guard pages.count <= 96 else { throw CocoaError(.fileWriteOutOfSpace) }
        let data = months.filter { !$0.days.isEmpty }
        if data.count > 1 {
            let chart = WuMindPPTDeck.ChartData(kind: .bar, title: "工作量", unit: "天",
                                               categories: data.map { "\($0.start.month)月" },
                                               series: [.init(name: "工作量", values: data.map { Double($0.work) })])
            pages.append(Slide(id: pages.count + 1, title: "月度工作量", layout: .chart,
                               bullets: ["仅按纳入统计的日期汇总，缺失月份不展示。"], chart: chart))
        }
        return try WuMindPPTXExporter.make(deck: .init(title: clean(title), subtitle: period,
                                                      theme: .executiveBlue, slides: pages, webSearchUsed: false))
    }
}
