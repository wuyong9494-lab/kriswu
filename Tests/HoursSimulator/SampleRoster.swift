#if HOURS_HARNESS
import Foundation

/// No account, uploaded workbook, real employee or network request in the UI suite.
enum SampleRoster {
    static let names = ["陈舟","沈禾","吴越","方宁","罗欣","刘一","梅青","苏雨","林晓","许晨","叶青"]
    static func template() throws -> DutyHoursWorkbook {
        func cell(_ col: String, _ row: Int, _ value: String) -> String {
            "<c r=\"\(col)\(row)\" t=\"inlineStr\"><is><t>\(value)</t></is></c>"
        }
        let fields = ["部门","姓名","员工编号","项目编号","项目名称","项目开始时间","项目结束时间","入职时间","离职时间"]
        let headers = zip("ABCDEFGHI", fields).map { cell(String($0.0), 2, $0.1) }.joined()
        var data = """
        <worksheet><sheetData>
        <row r="1"><c r="J1"><v>21</v></c><c r="K1"><v>23</v></c></row>
        <row r="2">\(headers)<c r="J2"><v>46327</v></c><c r="K2"><v>46357</v></c></row>
        <row r="3">\(cell("J",3,"出勤天数"))\(cell("K",3,"出勤天数"))</row>
        """
        for n in 0..<39 {
            let row = n + 4
            let fields = ["模拟部门", n < names.count ? names[n] : "示例成员\(n+1)",
                          String(format:"%04d",n+1), "P000", "日常运行维护"]
            let values = zip("ABCDE", fields).map { cell(String($0.0),row,$0.1) }.joined()
            data += "<row r=\"\(row)\">\(values)\(cell("H",row,"2024-01-01"))</row>"
        }
        data += "</sheetData></worksheet>"
        let archive = zipParts([("[Content_Types].xml", "<Types/>"), ("xl/workbook.xml", "<workbook/>"),
                                ("xl/worksheets/sheet1.xml",data), ("xl/styles.xml","<styleSheet/>")])
        return try DutyHoursWorkbook(data: archive)
    }

    static func task(sample: Bool, closed: Bool) throws -> Item {
        let book = try template()
        let roster = book.lines.enumerated().map { n, line in
            Item.Participant(id: String(n+1), name: line.name, employeeID: line.employeeID, rows: [line.row])
        }
        let entries = roster.map { Item.Invitation.Entry(ref: $0.id, proof: "", box: "", count: 1) }
        let deadline = sample ? 1799110860 : Int(Date().timeIntervalSince1970) + 7*86400
        let invite = Item.Invitation(id: DutyHoursFiles.id, months: book.months, deadline: deadline, members: entries)
        var task = Item(invitation: invite, participants: roster, created: Date(), digest: "demo", originalName: "示例部门.xlsx")
        try task.index(book)
        let rows: [Item.Submission] = try roster.enumerated().map { n, person in
            let sent = n >= 8 || closed
            var row = Item.Submission(ref: person.id, version: 1, submittedAt: sent ? deadline-86400*7 : 0,
                                      returned: !sent && n == 0, values: sent || n == 0 ? [[21,23]] : nil)
            if !closed && (8...10).contains(n) {
                let addition = Item.Project(code: "P108", title: "测控链路联调", start: "", end: "")
                let values: [[Double]] = n == 8 ? [[21,19],[0,4]] : [[21, n == 9 ? 21 : 12]]
                let edits = Item.Changes(departure: n == 10 ? "2026-12-16" : "", additions: n == 8 ? [addition] : [])
                row = Item.Submission(ref: person.id, version: 1, submittedAt: deadline-86400*7,
                                      returned: false, values: values, addedCount: edits.additions.count, changes: edits)
                row.reviewNotes = try task.review(row, catalog: [:])
            }
            return row
        }
        try task.receive(.init(id: task.id, deadline: deadline, closed: closed, members: rows, enhanced: true))
        return task
    }
    /// Stored ZIP fixtures also run on platforms without Apple's Compression module.
    private static func zipParts(_ parts: [(String, String)]) -> Data {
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
#endif
