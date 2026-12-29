import XCTest
@testable import ShiftCore

final class DutyHoursWorkbookTests: XCTestCase {
    typealias Book = DutyHoursWorkbook
    private let main = "xl/worksheets/sheet1.xml"

    // Intentionally synthetic. Real rosters or exports must not be kept in fixtures.
    private var sample: String {
        """
        <worksheet><sheetData>
        <row r="1"><c r="J1"><v>21</v></c><c r="K1"><v>23</v></c></row>
        <row r="2"><c r="A2" t="s"><v>0</v></c><c r="B2" t="s"><v>1</v></c><c r="C2" t="s"><v>2</v></c><c r="D2" t="s"><v>3</v></c><c r="E2" t="s"><v>4</v></c><c r="J2"><v>46327</v></c><c r="K2"><v>46357</v></c></row>
        <row r="3"><c r="J3" t="inlineStr"><is><t>出勤天数(21)</t></is></c><c r="K3" t="inlineStr"><is><t>出勤天数(23)</t></is></c></row>
        <row r="4" hidden="1"><c r="B4" t="s"><v>5</v></c><c r="C4" t="s"><v>6</v></c><c r="D4" t="s"><v>7</v></c><c r="E4" t="s"><v>8</v></c><c r="J4" s="21"/><c r="K4" t="n" s="23"></c></row>
        <row r="5"><c r="B5" t="s"><v>5</v></c><c r="C5" t="s"><v>9</v></c><c r="D5" t="s"><v>7</v></c><c r="E5" t="s"><v>8</v></c><c r="L5"><f>SUM(J5:K5)</f></c></row>
        <row r="8"><c r="B8" t="s"><v>5</v></c><c r="C8" t="s"><v>6</v></c><c r="D8" t="s"><v>10</v></c><c r="E8" t="s"><v>11</v></c></row>
        </sheetData><autoFilter ref="A3:K8"/><mergeCells><mergeCell ref="A2:A3"/></mergeCells></worksheet>
        """
    }

    private func archive(_ sheet: String, catalog: String = "<worksheet><sheetData/></worksheet>",
                         workbook: String = "<workbook/>") -> Data {
        let strings = ["部门","姓名","员工编号","项目编号","项目名称","同名测试","0010","P0","项目 &amp; 甲","0020","P1","项目乙"]
        let stringsXML = strings.map { "<si><t>\($0)</t></si>" }.joined()
        return zip([
            ("[Content_Types].xml", "<Types/>"),
            ("xl/workbook.xml", workbook),
            (main, sheet),
            ("xl/worksheets/sheet2.xml", catalog),
            ("xl/sharedStrings.xml", "<sst>\(stringsXML)</sst>"),
            ("xl/styles.xml", "<styleSheet/>")
        ])
    }

    func testHiddenRowsRepeatedNamesAndLeadingZeroIDs() throws {
        let book = try Book(data: archive(sample))
        XCTAssertEqual(book.months, [.init(key: "2026-11", days: 21), .init(key: "2026-12", days: 23)])
        XCTAssertEqual(book.lines.map(\.row), [4, 5, 8])
        XCTAssertEqual(book.lines.map(\.employeeID), ["0010", "0020", "0010"])
        XCTAssertEqual(book.lines.map(\.projectID), ["P0", "P0", "P1"])
        XCTAssertEqual(book.lines.first?.projectName, "项目 & 甲")
        XCTAssertTrue(book.catalog.isEmpty)
    }

    private var datedSheet: String {
        sample.replacingOccurrences(of: "<sheetData>", with: #"<dimension ref="A1:L8"/><sheetData>"#)
            .replacingOccurrences(of: #"<c r="J4""#, with: #"<c r="F4" s="7"><v>46327</v></c><c r="H4" s="7"><v>45292</v></c><c r="I4" s="7"/><c r="J4""#)
            .replacingOccurrences(of: "<v>11</v></c></row>", with: #"<v>11</v></c><c r="H8"><v>2024/1/1</v></c></row>"#)
    }

    private var catalog: String {
        """
        <worksheet><sheetData>
        <row r="1"><c r="A1" t="s"><v>3</v></c><c r="B1" t="s"><v>4</v></c></row>
        <row r="2" hidden="1"><c r="A2" t="s"><v>6</v></c><c r="B2" t="s"><v>8</v></c><c r="H2"><v>46327</v></c><c r="I2"><v>2026年12月31日</v></c></row>
        <row r="3"><c r="A3" t="s"><v>6</v></c><c r="B3" t="s"><v>8</v></c></row>
        <row r="4"><c r="A4" t="s"><v>10</v></c></row>
        <row r="5"><c r="A5" t="s"><v>7</v></c><c r="B5" t="s"><v>11</v></c><c r="H5"><v>待立项</v></c></row>
        </sheetData></worksheet>
        """
    }

    func testProjectCatalogDatesAndExtendedExport() throws {
        let workbook = #"<workbook><definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0">Sheet1!$A$3:$K$8</definedName><definedName localSheetId="1" name="_xlnm._FilterDatabase">Sheet2!$A$3:$K$8</definedName></definedNames></workbook>"#
        let book = try Book(data: archive(datedSheet, catalog: catalog, workbook: workbook))
        XCTAssertEqual(book.lines[0].joined, "2024-01-01")
        XCTAssertEqual(book.lines[0].start, "2026-11-01")
        XCTAssertEqual(book.catalog, [.init(code: "0010", title: "项目 & 甲", start: "2026-11-01", end: "2026-12-31"),
                                      .init(code: "P0", title: "项目乙", start: "", end: "")])
        let manual = Book.Project(code: "009", title: "=1+2 & <文字>", start: "2026-11-01", end: "")
        let output = try book.export(values: [4: [10, 0]], departures: [4: "2026-12-31"], additions: [
            .init(sourceRow: 4, project: book.catalog[0], values: [11, 22.75]),
            .init(sourceRow: 4, project: manual, values: [0, 0.25])])
        let parts = try XCTUnwrap(XLSXReader.unzip(output, wanted: { _ in true }))
        let sheet = String(decoding: try XCTUnwrap(parts[main]), as: UTF8.self)
        let expanded = String(decoding: try XCTUnwrap(parts["xl/workbook.xml"]), as: UTF8.self)
        XCTAssertEqual(expanded, workbook.replacingOccurrences(of: "Sheet1!$A$3:$K$8", with: "Sheet1!$A$3:$K$10"))
        XCTAssertEqual(parts["xl/worksheets/sheet2.xml"], Data(catalog.utf8))
        for fragment in [#"<dimension ref="A1:L10"/>"#, #"<autoFilter ref="A3:K10"/>"#,
                         #"<c r="I4" s="7"><v>46387</v></c>"#, #"<c r="I8" t="d"><v>2026-12-31</v></c>"#,
                         #"<row r="9" hidden="1">"#, #"<c r="D9" t="inlineStr"><is><t>0010</t>"#,
                         #"<c r="F9" s="7"><v>46327</v></c>"#, #"<c r="I9" s="7"><v>46387</v></c>"#,
                         #"<c r="K9" s="23"><v>22.75</v></c>"#, #"<c r="K10" s="23"><v>0.25</v></c>"#,
                         #"<c r="E10" t="inlineStr"><is><t>=1+2 &amp; &lt;文字&gt;</t>"#, "<t>进行中</t>"] {
            XCTAssertTrue(sheet.contains(fragment), fragment)
        }
        XCTAssertFalse(sheet.contains(#"r="I5""#))
    }

    func testInvalidDepartureOrProjectCannotCorruptWorkbook() throws {
        let book = try Book(data: archive(datedSheet))
        for exits in [[4: "2023-12-31"], [4: "2026-02-29"], [4: "invalid"], [9: "2026-11-15"],
                      [4: "2026-11-15", 8: "2026-11-16"]] {
            XCTAssertThrowsError(try book.export(values: [:], departures: exits))
        }
        let departed = try Book(data: book.export(values: [:], departures: [8: "2026-11-15"]))
        XCTAssertEqual(departed.lines.map(\.departure), ["2026-11-15", "", "2026-11-15"])
        XCTAssertThrowsError(try departed.export(values: [:], departures: [4: "2026-11-16"]))
        let unfinished = Book.Project(code: "Demo", title: "项目", start: "", end: "")
        let item = Book.Addition(sourceRow: 4, project: unfinished, values: [1, 1])
        XCTAssertThrowsError(try book.export(values: [:], additions: [item, item]))
        XCTAssertThrowsError(try book.export(values: [:], additions: [.init(sourceRow: 4, project: unfinished, values: [1])]))
        for project in [Book.Project(code: "P1", title: "已存在", start: "", end: ""),
                        .init(code: "P2", title: "无效日期", start: "2026-11-31", end: ""),
                        .init(code: "P2", title: "倒序", start: "2026-11-02", end: "2026-11-01"),
                        .init(code: "P2", title: "无效控制符\u{0}", start: "", end: "")] {
            XCTAssertThrowsError(try book.export(values: [:], additions: [.init(sourceRow: 4, project: project, values: [0, 0])]))
        }
    }

    func testExportOnlyChangesAssignedCellsAndKeepsSheetXML() throws {
        let data = archive(sample)
        let book = try Book(data: data)
        XCTAssertEqual(try book.export(values: [:]), data)
        let result = try book.export(values: [8: [0, 0.25], 4: [21, 22.75], 5: [21, 23]])
        let expected = sample
            .replacingOccurrences(of: #"<c r="J4" s="21"/>"#, with: #"<c r="J4" s="21"><v>21</v></c>"#)
            .replacingOccurrences(of: #"<c r="K4" t="n" s="23"></c>"#, with: #"<c r="K4" t="n" s="23"><v>22.75</v></c>"#)
            .replacingOccurrences(of: #"<c r="L5">"#, with: #"<c r="J5"><v>21</v></c><c r="K5"><v>23</v></c><c r="L5">"#)
            .replacingOccurrences(of: "<v>11</v></c></row>", with: #"<v>11</v></c><c r="J8"><v>0</v></c><c r="K8"><v>0.25</v></c></row>"#)
        var parts = try XCTUnwrap(XLSXReader.unzip(data, wanted: { _ in true }))
        parts[main] = Data(expected.utf8)
        XCTAssertEqual(XLSXReader.unzip(result, wanted: { _ in true }), parts)
        XCTAssertThrowsError(try Book(data: result)) { error in
            XCTAssertEqual(error as? Book.Failure, .filled("J4"))
        }
        let partial = try book.export(values: [8: [7, 5]])
        let untouched = try XCTUnwrap(XLSXReader.unzip(partial, wanted: { $0 == main })?[main])
        XCTAssertTrue(String(decoding: untouched, as: UTF8.self).contains(#"<c r="J4" s="21"/>"#))
    }

    func testTaskExportsPartialThenFullWithoutChangingCollection() throws {
        typealias File = DutyHoursCollection
        let original = archive(sample)
        let book = try Book(data: original)
        let deadline = Int(Date().timeIntervalSince1970) + 86400
        func task(_ rows: [Int] = [4, 8]) -> File {
            let invitation = File.Invitation(id: "demo", months: book.months, deadline: deadline, members: [
                .init(ref: "a", proof: "", box: "", count: 2), .init(ref: "b", proof: "", box: "", count: 1)
            ])
            return File(invitation: invitation, participants: [
                .init(id: "a", name: "同名测试", employeeID: "0010", rows: rows),
                .init(id: "b", name: "同名测试", employeeID: "0020", rows: [5])
            ], created: Date(), digest: "demo", originalName: "部门.xlsx")
        }
        let pending = File.Submission(ref: "a", version: 0, submittedAt: 0, returned: false, values: nil)
        let accepted = File.Submission(ref: "b", version: 1, submittedAt: 1, returned: false, values: [[21, 23]])
        let partial = File.Status(id: "demo", deadline: deadline, closed: false, members: [accepted, pending])
        var file = task()
        XCTAssertThrowsError(try file.exportWorkbook(book, kind: .progress))
        try file.receive(partial)
        XCTAssertEqual(file.exportName, "部门_进度_1人共2人.xlsx")
        XCTAssertThrowsError(try file.exportWorkbook(book, kind: .full))
        let progress = try file.exportWorkbook(book, kind: .progress)
        XCTAssertEqual(progress, try book.export(values: [5: [21, 23]]))
        XCTAssertFalse(file.closed)
        var misplaced = task([8, 4])
        try misplaced.receive(partial)
        XCTAssertThrowsError(try misplaced.exportWorkbook(book, kind: .progress))

        let returned = File.Submission(ref: "b", version: 2, submittedAt: 0, returned: true, values: [[21, 23]])
        try file.receive(.init(id: "demo", deadline: deadline, closed: false, members: [pending, returned]))
        XCTAssertEqual(try file.exportWorkbook(book, kind: .progress), original)
        let a = File.Submission(ref: "a", version: 1, submittedAt: 3, returned: false, values: [[0, 1], [21, 22]])
        let b = File.Submission(ref: "b", version: 3, submittedAt: 3, returned: false, values: [[20, 23]])
        try file.receive(.init(id: "demo", deadline: deadline, closed: false, members: [a, b]))
        XCTAssertEqual(file.exportName, "部门.xlsx")
        XCTAssertEqual(try file.exportWorkbook(book, kind: .full),
                       try book.export(values: [4: [0, 1], 5: [20, 23], 8: [21, 22]]))
    }

    func testLiveTableMatchesNewProjectAndDepartureExportAndReturn() throws {
        typealias File = DutyHoursCollection
        let template = archive(datedSheet, catalog: catalog)
        let book = try Book(data: template)
        let deadline = Int(Date().timeIntervalSince1970) + 86400
        let invitation = File.Invitation(id: "demo", months: book.months, deadline: deadline, members: [
            .init(ref: "a", proof: "", box: "", count: 2), .init(ref: "b", proof: "", box: "", count: 1)
        ])
        var file = File(invitation: invitation, participants: [
            .init(id: "a", name: "同名测试", employeeID: "0010", rows: [4, 8]),
            .init(id: "b", name: "同名测试", employeeID: "0020", rows: [5])
        ], created: Date(), digest: "demo", originalName: "部门.xlsx")
        try file.index(book)
        let lookup = File.lookup(book.catalog)
        let b = File.Submission(ref: "b", version: 0, submittedAt: 0, returned: false, values: nil)
        var a = File.Submission(ref: "a", version: 1, submittedAt: 1, returned: false,
                                values: [[11, 0], [0, 20], [10, 3]], addedCount: 1)
        for date in ["2026-11-30", "2023-12-31", "2026-02-29", "2026-12-32"] {
            a.changes = .init(departure: date, additions: [book.catalog[0]])
            XCTAssertThrowsError(try file.review(a, catalog: lookup))
        }
        a.changes = .init(departure: "", additions: [.init(code: "ｐ０", title: "重复", start: "", end: "")])
        XCTAssertThrowsError(try file.review(a, catalog: lookup))
        a.changes = .init(departure: "", additions: [.init(code: "0010", title: "错配", start: "", end: "")])
        XCTAssertThrowsError(try file.review(a, catalog: lookup))
        a.changes = .init(departure: "", additions: [.init(code: "X", title: "手填", start: "2026-12-01", end: "")])
        XCTAssertEqual(try file.review(a, catalog: lookup).count, 2)
        a.changes = .init(departure: "2026-12-31", additions: [book.catalog[0]])
        a.reviewNotes = try file.review(a, catalog: lookup)
        try file.receive(.init(id: "demo", deadline: deadline, closed: false, members: [b, a], enhanced: true))
        let local = try JSONDecoder().decode(File.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(local.additionCount, 1)
        XCTAssertEqual(local.exceptions.count, 1)
        XCTAssertEqual(local.total(0), 21)
        XCTAssertEqual(local.total(1), 23)
        let rows = try local.tableRows()
        XCTAssertEqual(rows.filter { $0.days != nil }.count, 3)
        XCTAssertEqual(rows.filter { $0.matches("0020") }.count, 1)
        XCTAssertEqual(rows.filter { $0.departure == "2026-12-31" }.count, 3)
        XCTAssertEqual(rows.first(where: \.added)?.days, [10, 3])
        let expected = try book.export(values: [4: [11, 0], 8: [0, 20]], departures: [4: "2026-12-31"],
                                       additions: [.init(sourceRow: 4, project: book.catalog[0], values: [10, 3])])
        XCTAssertEqual(try local.exportWorkbook(book, kind: .progress), expected)
        let bad = File.Submission(ref: "a", version: 2, submittedAt: 2, returned: false, values: a.values,
                                  addedCount: 1, unreadable: true)
        try file.receive(.init(id: "demo", deadline: deadline, closed: false, members: [bad, b], enhanced: true))
        XCTAssertEqual(file.count, 0)
        XCTAssertEqual(file.exceptions.count, 1)
        XCTAssertEqual(try file.exportWorkbook(book, kind: .progress), template)
        let returned = File.Submission(ref: "a", version: 3, submittedAt: 2, returned: true, values: a.values, addedCount: 1)
        try file.receive(.init(id: "demo", deadline: deadline, closed: false, members: [returned, b], enhanced: true))
        XCTAssertEqual(file.exceptions.count, 0)
        XCTAssertEqual(try file.tableRows().count, 3)
        XCTAssertEqual(try file.exportWorkbook(book, kind: .progress), template)
    }

    func testRejectUnknownRowsInvalidMonthsAndDays() throws {
        let book = try Book(data: archive(sample))
        for invalid: [Int:[Double]] in [[0:[1,2]], [6:[1,2]], [4:[1]], [4:[1,2,3]], [4:[32,0]],
                                       [4:[.nan,0]], [4:[.infinity,0]], [4:[-1,0]], [4:[1.002,0]]] {
            XCTAssertThrowsError(try book.export(values: invalid))
        }
    }

    func testRefuseToOverwriteOrMisalign() throws {
        func bad(_ target: String, _ replacement: String) throws {
            let xml = sample.replacingOccurrences(of: target, with: replacement)
            XCTAssertNotEqual(xml, sample)
            XCTAssertThrowsError(try Book(data: archive(xml)))
        }
        try bad("46357", "46327")
        try bad("出勤天数(21)", "出勤天数(12)")
        try bad(#"<c r="J4" s="21"/>"#, #"<c r="J4"><f>1+2</f></c>"#)
        try bad(#"<c r="J4" s="21"/>"#, #"<c r="J4"><v>0</v></c>"#)
        try bad("D8", "D7")
        try bad(#"<c r="J2""#, #"<c r="I2" t="inlineStr"><is><t>其他资料</t></is></c><c r="J2""#)
        try bad("<v>10</v>", "<v>7</v>")
        try bad("<v>6</v>", "<v>-1</v>")
        try bad("C8", "C99999999999999999999999999")
        try bad("<worksheet>", "<!DOCTYPE worksheet><worksheet>")
        try bad("</worksheet>", "")
    }

    func testNewMonthAndVariableColumnCount() throws {
        let single = sample
            .replacingOccurrences(of: #"<c r="K[1-3]"[^>]*>.*?</c>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "46327", with: "2027-01-01")
        let book = try Book(data: archive(single))
        XCTAssertEqual(book.months, [.init(key: "2027-01", days: 21)])
        let result = try book.export(values: [4:[1.2]])
        let sheet = try XCTUnwrap(XLSXReader.unzip(result, wanted: { $0 == main })?[main])
        XCTAssertTrue(String(decoding: sheet, as: UTF8.self).contains(#"<c r="J4" s="21"><v>1.2</v></c><c r="K4" t="n" s="23"></c>"#))
    }

    func testDamagedAndOversizedZIPs() throws {
        let template = archive(sample)
        XCTAssertThrowsError(try Book(data: Data()))
        XCTAssertThrowsError(try Book(data: template.dropLast(1)))
        XCTAssertThrowsError(try Book(data: Data(repeating: 0, count: Book.maximumFileSize + 1)))
        var corrupted = template
        corrupted[try XCTUnwrap(corrupted.range(of: Data("46357".utf8))).lowerBound] = 53
        XCTAssertThrowsError(try Book(data: corrupted))
        var forged = template
        let record = try XCTUnwrap(forged.range(of: Data([0x50,0x4b,0x01,0x02]))).lowerBound
        forged.replaceSubrange((record + 24)..<(record + 28), with: [0xff,0xff,0xff,0xff])
        XCTAssertThrowsError(try Book(data: forged))
    }

    /// Stored ZIP fixtures also run on platforms without Apple's Compression module.
    private func zip(_ parts: [(String, String)]) -> Data {
        func word(_ n: Int) -> Data { Data([UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]) }
        func dword(_ n: Int) -> Data { word(n) + word(n >> 16) }
        var body = Data(), directory = Data()
        for (path, contents) in parts {
            let name = Data(path.utf8), data = Data(contents.utf8)
            var crc = UInt32.max
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc >> 1 ^ ((crc & 1 == 1) ? 0xedb8_8320 : 0) }
            }
            let info = word(20) + Data(count: 8) + dword(Int(~crc)) + dword(data.count) + dword(data.count) + word(name.count) + word(0)
            directory += dword(0x02014b50) + word(20) + info + Data(count: 10) + dword(body.count) + name
            body += dword(0x04034b50) + info + name + data
        }
        let end = dword(0x06054b50) + dword(0) + word(parts.count) + word(parts.count) + dword(directory.count) + dword(body.count) + word(0)
        return body + directory + end
    }
}
