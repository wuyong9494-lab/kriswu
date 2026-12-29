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

    private func archive(_ sheet: String) -> Data {
        let strings = ["部门","姓名","员工编号","项目编号","项目名称","同名测试","0010","P0","项目 &amp; 甲","0020","P1","项目乙"]
        let stringsXML = strings.map { "<si><t>\($0)</t></si>" }.joined()
        return zip([
            ("[Content_Types].xml", "<Types/>"),
            ("xl/workbook.xml", "<workbook/>"),
            (main, sheet),
            ("xl/worksheets/sheet2.xml", "<worksheet><sheetData/></worksheet>"),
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
