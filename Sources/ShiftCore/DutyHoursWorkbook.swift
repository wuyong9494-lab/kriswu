import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An immutable attendance template. A person's projects can be non-contiguous or
/// hidden by an Excel filter. Original Excel row numbers are the only write keys.
public struct DutyHoursWorkbook: Sendable {
    public struct Month: Codable, Hashable, Sendable {
        public let key: String // yyyy-MM
        public let days: Int

        public init(key: String, days: Int) {
            self.key = key
            self.days = days
        }
    }

    public struct Line: Hashable, Sendable {
        public let row: Int
        public let employeeID: String
        public let name: String
        public let projectID: String
        public let projectName: String
        public let joined: String
        public let departure: String
        public let start: String
        public let end: String
    }

    /// Civil dates throughout this file use yyyy-MM-dd. Empty means unspecified.
    public struct Project: Codable, Hashable, Sendable {
        public let code: String
        public let title: String
        public let start: String
        public let end: String

        public init(code: String, title: String, start: String, end: String) {
            self.code = code
            self.title = title
            self.start = start
            self.end = end
        }
    }

    public struct Addition: Sendable {
        public let sourceRow: Int
        public let project: Project
        public let values: [Double]

        public init(sourceRow: Int, project: Project, values: [Double]) {
            self.sourceRow = sourceRow
            self.project = project
            self.values = values
        }
    }

    public let months: [Month]
    public let lines: [Line]
    public let catalog: [Project]
    /// Only unambiguous raw catalog entries may be matched across months.
    let recommendationCatalog: [Project]
    public static let maximumFileSize = 8 * 1024 * 1024

    public enum Failure: LocalizedError, Equatable, Sendable {
        case file, layout, months, row(Int), filled(String), values, employment, project
        case delivery, deliveryCell(String)
        public var errorDescription: String? {
            switch self {
            case .file: return "请选用完整、未加密且不超过 8 MB 的 .xlsx 原表。"
            case .layout: return "未识别工时原表。请检查第一张表第 2 行的部门、姓名、员工编号和项目列。"
            case .months: return "请检查 J 列起的核对天数、月份和出勤天数表头，月份不能重复。"
            case let .row(n): return "第 \(n) 行的员工或项目资料缺失、冲突或重复，请核对原表。"
            case let .filled(cell): return "\(cell) 已有数据或公式。为防止覆盖，请使用未填写的原表。"
            case .values: return "填报行、月份或天数与原表不符，请刷新核对。"
            case .employment: return "请核对入职和离职日期。同一员工的离职日期须一致，原表已有的离职日期不可改写。"
            case .project: return "请核对新增项目的编号、名称和起止时间。同一员工不能重复添加相同项目。"
            case .delivery: return "导出文件未通过原表校验，已停止分享。请刷新后重新导出，仍失败请检查原表能否正常打开。"
            case let .deliveryCell(cell): return "导出后核对发现 \(cell) 与填报记录不一致，已停止分享。请核对该行明细后重新导出。"
            }
        }
    }

    private let archive: AttendanceArchive
    private let sheet: String
    private let slots: [Slot]
    private let styles: [Int: [Int: Int]]
    private let departments: [Int: String]
    private let hiddenRows: Set<Int>
    let lastRow: Int
    private let originalHeaders: [[Int: String]]

    public init(data: Data) throws {
        let archive = try AttendanceArchive(data)
        let workbook = try archive.xml("xl/workbook.xml")
        guard workbook.contains("<workbook"),
              workbook.range(of: #"date1904\s*=\s*['"](true|1)['"]"#, options: .regularExpression) == nil
        else { throw Failure.months }
        let xml = AttendanceXML()
        if archive.hasStrings { try xml.read(archive.xml("xl/sharedStrings.xml")) }
        let sheet = try archive.xml(AttendanceArchive.worksheet)
        try xml.read(sheet)
        let rows = xml.rows
        let headers = ["部门", "姓名", "员工编号", "项目编号", "项目名称"]
        guard headers.enumerated().allSatisfy({ rows[2]?[$0.offset] == $0.element }) else {
            throw Failure.layout
        }
        // Older templates may omit dates. Never reinterpret a different column
        // as an employment date or overwrite it with submitted personal data.
        for (offset, field) in ["项目开始", "项目结束", "入职", "离职"].enumerated() {
            if let header = rows[2]?[5 + offset], ![field + "时间", field + "日期"].contains(header) {
                throw Failure.layout
            }
        }
        var months: [Month] = []
        guard let last = rows[2]?.keys.max(), (9...20).contains(last) else { throw Failure.months }
        for column in 9...last {
            guard let raw = rows[2]?[column], let key = Self.monthKey(raw),
                  !months.contains(where: { $0.key == key }),
                  let limit = rows[1]?[column].flatMap(Double.init), (1...31).contains(limit),
                  limit.rounded() == limit, let unit = rows[3]?[column],
                  unit.hasPrefix("出勤天数") else { throw Failure.months }
            let printed = unit.filter(\.isNumber)
            guard printed.isEmpty || Int(printed) == Int(limit) else { throw Failure.months }
            months.append(Month(key: key, days: Int(limit)))
        }
        var lines: [Line] = []
        var names: [String: String] = [:]
        var projects: [String: Set<String>] = [:]
        var joins: [String: String] = [:], exits: [String: String] = [:]
        for row in rows.keys.sorted() where row > 3 {
            guard let cells = rows[row], !cells.isEmpty else { continue }
            guard let name = cells[1], let employee = cells[2], let project = cells[3], let title = cells[4],
                  !name.isEmpty, !employee.isEmpty, !project.isEmpty, !title.isEmpty,
                  names[employee] == nil || names[employee] == name,
                  projects[employee, default: []].insert(project).inserted else { throw Failure.row(row) }
            names[employee] = name
            let joined = Self.civilDate(cells[7])
            let departure = Self.civilDate(cells[8])
            guard (cells[8] == nil || !departure.isEmpty),
                  joins[employee] == nil || joins[employee] == joined,
                  exits[employee] == nil || exits[employee] == departure,
                  departure.isEmpty || joined <= departure else { throw Failure.employment }
            joins[employee] = joined
            exits[employee] = departure
            lines.append(Line(row: row, employeeID: employee, name: name, projectID: project, projectName: title,
                              joined: joined, departure: departure, start: Self.civilDate(cells[5]), end: Self.civilDate(cells[6])))
            for column in 9...last where cells[column] != nil {
                throw Failure.filled("\(Self.letters[column])\(row)")
            }
        }
        guard !lines.isEmpty else { throw Failure.layout }
        self.archive = archive
        self.sheet = sheet
        self.months = months
        self.lines = lines
        self.styles = xml.styles
        self.hiddenRows = xml.hiddenRows
        self.lastRow = xml.row
        originalHeaders = (1...3).map { rows[$0] ?? [:] }
        self.departments = rows.compactMapValues { $0[0] }
        var duplicates = Set<String>()
        let catalog = try Self.readCatalog(archive, shared: xml.strings, duplicates: &duplicates)
        self.catalog = catalog
        self.recommendationCatalog = duplicates.isEmpty ? catalog : catalog.filter {
            !duplicates.contains($0.code.precomposedStringWithCompatibilityMapping.uppercased())
        }
        slots = try Self.locations(in: sheet, lines: lines, count: months.count)
    }

    private static func readCatalog(_ archive: AttendanceArchive, shared: [String],
                                    duplicates: inout Set<String>) throws -> [Project] {
        let path = "xl/worksheets/sheet2.xml"
        guard archive.entries[path] != nil else { return [] }
        let xml = AttendanceXML()
        xml.strings = shared
        xml.captureStyles = false
        try xml.read(archive.xml(path))
        let rows = xml.rows
        guard rows[1]?[0] == "项目编号", rows[1]?[1] == "项目名称" else { return [] }
        var listed = Set<String>(), selected = Set<String>()
        return rows.keys.sorted().compactMap { r in
            guard r > 1, let cells = rows[r], let code = cells[0], !code.isEmpty else { return nil }
            let key = code.precomposedStringWithCompatibilityMapping.uppercased()
            if !listed.insert(key).inserted { duplicates.insert(key) }
            guard let title = cells[1], !title.isEmpty else { return nil }
            let start = civilDate(cells[7]), end = civilDate(cells[8])
            guard end.isEmpty || start <= end, selected.insert(key).inserted else { return nil }
            return Project(code: code, title: title, start: start, end: end)
        }
    }

    /// Incomplete submissions leave all the unsubmitted rows untouched, including
    /// their original blank styles. Zero in a submitted row is an explicit zero.
    public func export(values: [Int: [Double]], departures: [Int: String] = [:],
                       additions: [Addition] = []) throws -> Data {
        let plan = try prepareExport(values: values, departures: departures, additions: additions)
        let data = plan.parts.isEmpty ? Data(archive.original) : archive.replacing(plan.parts)
        try verifyExport(data, against: plan)
        return data
    }

    struct ExportPlan {
        let parts: [String: Data]
        let values: [Int: [Double]]
        let departures: [String: String]
        let additions: [Addition]
    }

    func prepareExport(values: [Int: [Double]], departures: [Int: String] = [:],
                       additions: [Addition] = []) throws -> ExportPlan {
        let rows = Dictionary(uniqueKeysWithValues: lines.map { ($0.row, $0) })
        func valid(_ days: [Double]) -> Bool {
            days.count == months.count && days.allSatisfy {
                $0.isFinite && (0...31).contains($0) && abs(($0 * 100).rounded() - $0 * 100) < 1e-8
            }
        }
        for (row, days) in values {
            guard rows[row] != nil, valid(days) else { throw Failure.values }
        }
        if values.isEmpty && departures.isEmpty && additions.isEmpty {
            return ExportPlan(parts: [:], values: [:], departures: [:], additions: [])
        }
        // A departure belongs to the employee, even when their projects are scattered.
        var exits: [String: String] = [:]
        for (row, date) in departures {
            guard let line = rows[row], Self.serial(date) != nil, line.joined <= date,
                  line.departure.isEmpty || line.departure == date,
                  exits[line.employeeID] == nil || exits[line.employeeID] == date else { throw Failure.employment }
            exits[line.employeeID] = date
        }
        let xml = sheet as NSString
        var out = ""
        var start = 0
        for slot in slots {
            let cell: String
            if slot.column == 8 {
                guard let person = rows[slot.row], let date = exits[person.employeeID],
                      person.departure.isEmpty else { continue }
                cell = try Self.dateCell(slot.open, date: date)
            } else {
                guard let days = values[slot.row] else { continue }
                cell = Self.numericCell(slot.open, value: days[slot.column - 9])
            }
            out += xml.substring(with: NSRange(location: start, length: slot.position.location - start))
            out += cell
            start = NSMaxRange(slot.position)
        }
        out += xml.substring(from: start)
        var replacements: [String: Data] = [:]
        if !additions.isEmpty {
            guard additions.count <= 4_000, let tail = out.range(of: "</sheetData>") else { throw Failure.layout }
            var codes = Dictionary(grouping: lines, by: \.employeeID).mapValues {
                Set($0.map { $0.projectID.precomposedStringWithCompatibilityMapping.uppercased() })
            }
            var appended = ""
            for (index, extra) in additions.enumerated() {
                let p = extra.project
                guard let line = rows[extra.sourceRow], valid(extra.values),
                      codes[line.employeeID, default: []].insert(p.code.precomposedStringWithCompatibilityMapping.uppercased()).inserted,
                      p.start.isEmpty || p.end.isEmpty || p.start <= p.end,
                      [p.code, p.title].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 8192 &&
                          $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) &&
                          !$0.unicodeScalars.contains { $0.value == 0xFFFE || $0.value == 0xFFFF } &&
                          $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw Failure.project }
                appended += try newRow(lastRow + index + 1, line: line, extra: extra,
                                       departure: exits[line.employeeID] ?? line.departure)
                guard appended.utf8.count <= Self.maximumFileSize else { throw Failure.file }
            }
            out.insert(contentsOf: appended, at: tail.lowerBound)
            out = try extendingRanges(out, by: additions.count, workbook: false)
            let path = "xl/workbook.xml"
            let workbook = try archive.xml(path)
            let expanded = try extendingRanges(workbook, by: additions.count, workbook: true)
            if expanded != workbook { replacements[path] = Data(expanded.utf8) }
        }
        replacements[AttendanceArchive.worksheet] = Data(out.utf8)
        return ExportPlan(parts: replacements, values: values, departures: exits, additions: additions)
    }

    /// Reopen the *finished ZIP*. Check values by row address independently of
    /// the writer, then check the exact XML patches and all untouched ZIP parts.
    func verifyExport(_ data: Data, against plan: ExportPlan) throws {
        do {
            let file = try AttendanceArchive(data, generated: true)
            let xml = AttendanceXML()
            xml.isExport = true
            if file.hasStrings { try xml.read(file.xml("xl/sharedStrings.xml")) }
            let main = try file.xml(AttendanceArchive.worksheet)
            try xml.read(main)
            guard xml.row == lastRow + plan.additions.count else { throw Failure.delivery }

            guard (1...3).map({ xml.rows[$0] ?? [:] }) == originalHeaders else { throw Failure.delivery }
            var observed = Array(repeating: 0, count: months.count)
            func checkDays(_ days: [Double]?, at row: Int) throws {
                for month in months.indices {
                    let col = month + 9
                    let address = "\(Self.letters[col])\(row)"
                    let cell = xml.rows[row]?[col]
                    if let days {
                        guard days.indices.contains(month), let cell, let value = Double(cell),
                              value == (days[month] * 100).rounded() / 100,
                              !xml.nonNumeric.contains(address) else { throw Failure.deliveryCell(address) }
                        observed[month] += Int((value * 100).rounded())
                    } else if cell != nil {
                        throw Failure.deliveryCell(address)
                    }
                }
            }

            func checkDate(_ expected: String, at row: Int, column: Int) throws {
                let raw = xml.rows[row]?[column]
                guard expected.isEmpty ? raw == nil : Self.civilDate(raw) == expected else {
                    throw Failure.deliveryCell("\(Self.letters[column])\(row)")
                }
            }

            for line in lines {
                let fields = [line.name, line.employeeID, line.projectID, line.projectName]
                for (offset, value) in fields.enumerated() where xml.rows[line.row]?[offset + 1] != value {
                    throw Failure.deliveryCell("\(Self.letters[offset + 1])\(line.row)")
                }
                try checkDays(plan.values[line.row], at: line.row)
                try checkDate(plan.departures[line.employeeID] ?? line.departure, at: line.row, column: 8)
            }
            let source = Dictionary(uniqueKeysWithValues: lines.map { ($0.row, $0) })
            for (offset, extra) in plan.additions.enumerated() {
                let row = lastRow + offset + 1
                guard let line = source[extra.sourceRow],
                      (xml.styles[row] ?? [:]) == (styles[line.row] ?? [:]).filter({ $0.key < 9 + months.count }),
                      xml.hiddenRows.contains(row) == hiddenRows.contains(line.row) else { throw Failure.delivery }
                let p = extra.project
                let text = [departments[line.row] ?? "", line.name, line.employeeID, p.code, p.title]
                for (column, value) in text.enumerated() where (xml.rows[row]?[column] ?? "") != Self.excelText(value) {
                    throw Failure.deliveryCell("\(Self.letters[column])\(row)")
                }
                try checkDate(p.start, at: row, column: 5)
                if p.end.isEmpty {
                    guard xml.rows[row]?[6] == "进行中" else { throw Failure.deliveryCell("G\(row)") }
                } else {
                    try checkDate(p.end, at: row, column: 6)
                }
                try checkDate(line.joined, at: row, column: 7)
                try checkDate(plan.departures[line.employeeID] ?? line.departure, at: row, column: 8)
                try checkDays(extra.values, at: row)
            }
            var expected = Array(repeating: 0, count: months.count)
            for fields in Array(plan.values.values) + plan.additions.map(\.values) {
                guard fields.count == months.count else { throw Failure.delivery }
                for i in months.indices { expected[i] += Int((fields[i] * 100).rounded()) }
            }
            guard observed == expected else { throw Failure.delivery }
            // Includes original formulae, frozen panes, filter criteria and
            // style attributes. No reserialization of unedited fragments.
            if let planned = plan.parts[AttendanceArchive.worksheet],
               !main.utf8.elementsEqual(planned) { throw Failure.delivery }
            try file.checkParts(from: archive, changes: plan.parts)
        } catch let error as Failure {
            if case .deliveryCell = error { throw error }
            throw Failure.delivery
        } catch { throw Failure.delivery }
    }

    /// Append after the last physical row. All original Excel row numbers, styles,
    /// formulae and filter choices remain in place. User text is never a formula.
    private func newRow(_ row: Int, line: Line, extra: Addition, departure: String) throws -> String {
        let project = extra.project
        let hidden = hiddenRows.contains(line.row) ? " hidden=\"1\"" : ""
        var result = "<row r=\"\(row)\"\(hidden)>"
        let source = styles[line.row] ?? [:]
        let texts = [departments[line.row] ?? "", line.name, line.employeeID, project.code, project.title]
        let dates = [project.start, project.end, line.joined, departure]
        for column in 0..<(9 + months.count) {
            let style = source[column].map { " s=\"\($0)\"" } ?? ""
            let tag = "<c r=\"\(Self.letters[column])\(row)\"\(style)>"
            if column < 5 {
                result += Self.textCell(tag, value: texts[column])
            } else if column == 6 && project.end.isEmpty {
                result += Self.textCell(tag, value: "进行中")
            } else if column < 9 {
                result += try Self.dateCell(tag, date: dates[column - 5])
            } else {
                result += Self.numericCell(tag, value: extra.values[column - 9])
            }
        }
        return result + "</row>"
    }

    private static func numericCell(_ tag: String, value: Double) -> String {
        let number = value.rounded() == value ? String(Int(value)) : String((value * 100).rounded() / 100)
        return tag + "<v>\(number)</v></c>"
    }

    private static func excelText(_ value: String) -> String {
        value.replacingOccurrences(of: #"_(?=x[0-9a-fA-F]{4}_)"#, with: "_x005F_", options: .regularExpression)
    }

    private static func textCell(_ tag: String, value: String) -> String {
        let escaped = excelText(value)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return tag.dropLast() + " t=\"inlineStr\"><is><t>\(escaped)</t></is></c>"
    }

    private static func dateCell(_ tag: String, date: String) throws -> String {
        guard !date.isEmpty else { return tag.dropLast() + "/>" }
        guard let day = serial(date) else { throw Failure.project }
        // Templates without a date style need an explicit date type, or Excel
        // would show a serial number instead of a date.
        if !tag.contains(" s=") {
            return tag.replacingOccurrences(of: #"\s+t\s*=\s*['"]n['"]"#, with: "", options: .regularExpression)
                .dropLast() + " t=\"d\"><v>\(date)</v></c>"
        }
        return tag + "<v>\(day)</v></c>"
    }

    private func extendingRanges(_ xml: String, by count: Int, workbook: Bool) throws -> String {
        // Limit workbook edits to the first sheet's local filter and print area.
        let prefix = workbook
            ? #"<definedName\b(?=[^>]*\blocalSheetId=['"]0['"])(?=[^>]*\bname=['"]_xlnm\.(?:_FilterDatabase|Print_Area)['"])[^>]*>[^<]+!\$[A-Z]+\$\d+:\$[A-Z]+\$"#
            : #"<(?:dimension|autoFilter|sortState|sortCondition)\b[^>]*?\bref=['"][A-Z]+\d+:[A-Z]+"#
        // A workbook may have style-only rows below the end of its data filter.
        let end = lines.last?.row ?? lastRow
        let pattern = try NSRegularExpression(pattern: prefix + "(\(end)|\(lastRow))(?=[\"'<])")
        let updated = NSMutableString(string: xml)
        for token in pattern.matches(in: xml, range: NSRange(location: 0, length: updated.length)).reversed() {
            updated.replaceCharacters(in: token.range(at: 1), with: String(lastRow + count))
        }
        return updated as String
    }

    private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static func civilDate(_ raw: String?) -> String {
        guard let raw else { return "" }
        if let n = Double(raw), n.isFinite, (61..<2_958_466).contains(n) {
            let parts = calendar.dateComponents([.year, .month, .day],
                from: Date(timeIntervalSince1970: (floor(n) - 25569) * 86400))
            guard let y = parts.year, let m = parts.month, let d = parts.day else { return "" }
            return String(format: "%04d-%02d-%02d", y, m, d)
        }
        let fields = raw.prefix(while: { $0 != "T" && $0 != " " }).split(whereSeparator: { "-/年月日".contains($0) })
        guard fields.count == 3, let y = Int(fields[0]), let m = Int(fields[1]), let d = Int(fields[2]),
              (1900...9999).contains(y), (1...12).contains(m), (1...31).contains(d) else { return "" }
        let result = String(format: "%04d-%02d-%02d", y, m, d)
        return serial(result) == nil ? "" : result
    }

    private static func serial(_ date: String) -> Int? {
        guard date.utf8.count == 10 else { return nil }
        let parts = date.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1900...9999).contains(y), (1...12).contains(m), (1...31).contains(d),
              date == String(format: "%04d-%02d-%02d", y, m, d) else { return nil }
        let components = DateComponents(year: y, month: m, day: d)
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        let n = Int(date.timeIntervalSince1970 / 86400) + 25569
        return n >= 61 ? n : nil
    }

    private static func monthKey(_ raw: String) -> String? {
        // Excel 1900 serial dates use 1899-12-30 as their epoch after February 1900.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts: DateComponents
        if let n = Double(raw), (36526...73050).contains(n), n.rounded() == n {
            let date = Date(timeIntervalSince1970: (n - 25569) * 86400)
            parts = calendar.dateComponents([.year, .month], from: date)
        } else {
            let fields = raw.prefix(10).split(whereSeparator: { "-/年月日".contains($0) })
            guard fields.count >= 2, let y = Int(fields[0]), let m = Int(fields[1]),
                  (2000...2099).contains(y), (1...12).contains(m) else { return nil }
            parts = DateComponents(year: y, month: m)
        }
        guard let year = parts.year, let month = parts.month else { return nil }
        return String(format: "%04d-%02d", year, month)
    }

    private struct Slot: Sendable {
        let row: Int
        let column: Int
        let position: NSRange
        let open: String
    }

    /// Locate only empty numeric cells in the validated XML. Store UTF-16 ranges
    /// rather than reserializing Excel XML, which would drop vendor extensions.
    private static func locations(in sheet: String, lines: [Line], count: Int) throws -> [Slot] {
        let xml = sheet as NSString
        let tokens = try NSRegularExpression(pattern: #"<c\s[^<>]*?\br\s*=\s*['"]([A-Z])([0-9]+)['"][^<>]*>|</row\s*>"#)
        let empty = try NSRegularExpression(pattern: #"\s*(?:<v\s*/>|<v\s*>\s*</v>)?\s*</c\s*>"#)
        let rowSet = Set(lines.map(\.row))
        let existingDates = Set(lines.filter { !$0.departure.isEmpty }.map(\.row))
        var row = 0, next = 8
        var result: [Slot] = []
        for token in tokens.matches(in: sheet, range: NSRange(location: 0, length: xml.length)) {
            let ending = token.range(at: 1).location == NSNotFound
            var column = 9 + count
            if !ending {
                guard let r = Int(xml.substring(with: token.range(at: 2))),
                      let c = letters.firstIndex(of: Character(xml.substring(with: token.range(at: 1)))) else {
                    throw Failure.layout
                }
                row = r
                column = c
            }
            defer { if ending { row = 0; next = 8 } }
            guard rowSet.contains(row), column >= 8 else { continue }
            if column == 8 && existingDates.contains(row) {
                next = 9
                continue
            }
            // Excel sometimes omits blank cells lacking a distinct style.
            while next < min(column, 9 + count) {
                let pos = NSRange(location: token.range.location, length: 0)
                result.append(Slot(row: row, column: next, position: pos, open: "<c r=\"\(letters[next])\(row)\">"))
                next += 1
            }
            guard !ending, column < 9 + count else { continue }
            guard next == column else { throw Failure.layout }
            let ref = "\(letters[column])\(row)"
            var range = token.range
            var open = xml.substring(with: range)
            guard open.range(of: #"\st\s*=\s*['"](?!n['"])"#, options: .regularExpression) == nil
            else { throw Failure.filled(ref) }
            if open.hasSuffix("/>") {
                open = String(open.dropLast(2)) + ">"
            } else {
                let start = NSMaxRange(range)
                let tail = NSRange(location: start, length: xml.length - start)
                guard let close = empty.firstMatch(in: sheet, options: .anchored, range: tail) else {
                    throw Failure.filled(ref)
                }
                range.length += close.range.length
            }
            result.append(Slot(row: row, column: column, position: range, open: open))
            next += 1
        }
        let days = result.filter { $0.column >= 9 }
        guard result.count == lines.count * (count + 1) - existingDates.count,
              days.count == lines.count * count, days.enumerated().allSatisfy({ index, slot in
                  slot.row == lines[index / count].row && slot.column == 9 + index % count
              }) else { throw Failure.layout }
        return result
    }
}

private typealias AttendanceError = DutyHoursWorkbook.Failure

/// Bounded, sparse XML reader. Never subscript shared strings using an unchecked
/// index or allocate an array sized by an untrusted Excel reference.
private final class AttendanceXML: NSObject, XMLParserDelegate {
    var rows: [Int: [Int: String]] = [:]
    var strings: [String] = []
    var captureStyles = true
    var styles: [Int: [Int: Int]] = [:]
    var hiddenRows = Set<Int>()
    var isExport = false
    var nonNumeric = Set<String>()
    private var value = "", type = "", address = ""
    private(set) var row = 0
    private var column = -1
    private var inCell = false, inString = false, reading = false, phonetics = false, formula = false
    // A tiny worksheet can reference the same long shared string many times.
    private var decodedBytes = 0
    private var depth = 0
    private var failure: AttendanceError?

    func read(_ text: String) throws {
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), failure == nil, depth == 0 else { throw failure ?? AttendanceError.file }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        guard depth <= 48 else { return parser.abortParsing() }
        switch name {
        case "si": inString = true; value = ""
        case "rPh": phonetics = true
        case "row":
            guard let n = Int(attributes["r"] ?? ""), n > row, n <= (isExport ? 54_000 : 50_000) else {
                failure = .layout
                return parser.abortParsing()
            }
            row = n
            column = -1
            if attributes["hidden"] == "1" || attributes["hidden"] == "true" { hiddenRows.insert(row) }
        case "c":
            guard let address = attributes["r"], let letter = address.first?.asciiValue,
                  (65...90).contains(letter), address.dropFirst() == String(row), row > 0,
                  Int(letter) - 65 > column, !inCell else {
                failure = .layout
                return parser.abortParsing()
            }
            inCell = true
            self.address = address
            column = Int(letter) - 65
            if captureStyles, let style = attributes["s"].flatMap(Int.init), style >= 0 {
                styles[row, default: [:]][column] = style
            }
            value = ""
            type = attributes["t"] ?? ""
            formula = false
        case "f": formula = true
        case "v", "t": reading = !phonetics
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard reading, inCell || inString else { return }
        value += string
        if value.utf8.count > (isExport ? 16_384 : 8192) { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
        switch name {
        case "si":
            guard strings.count < 100_000 else { return parser.abortParsing() }
            strings.append(value)
            inString = false
        case "rPh": phonetics = false
        case "v", "t": reading = false
        case "c":
            inCell = false
            if type == "s" {
                guard let index = Int(value), strings.indices.contains(index) else { return parser.abortParsing() }
                value = strings[index]
            }
            decodedBytes += value.utf8.count
            guard decodedBytes <= (isExport ? 24 : 12) * 1024 * 1024 else { return parser.abortParsing() }
            if isExport && column >= 9 && (formula || (!type.isEmpty && type != "n")) {
                nonNumeric.insert(address)
            }
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || formula { rows[row, default: [:]][column] = text }
        default: break
        }
    }
}

/// Keep every other local ZIP record (including compressed bytes) intact. Only
/// changed XML entries are stored uncompressed. Repair their CRCs and offsets.
private struct AttendanceArchive: Sendable {
    static let worksheet = "xl/worksheets/sheet1.xml"
    let original: [UInt8]
    let directory: Int
    let end: Int
    let entries: [String: Entry]
    var hasStrings: Bool { entries["xl/sharedStrings.xml"] != nil }

    struct Entry: Sendable {
        let record: Int, local: Int, method: Int, size: Int, crc: Int
        let payload: Range<Int>
    }

    init(_ data: Data, generated: Bool = false) throws {
        // Replaced XML is stored uncompressed; a valid output can exceed the
        // 8 MB *import* limit even when its template was only a few MB.
        let fileLimit = generated ? 40 * 1024 * 1024 : DutyHoursWorkbook.maximumFileSize
        guard (22...fileLimit).contains(data.count) else { throw AttendanceError.file }
        let b = [UInt8](data)
        func u16(_ n: Int) -> Int { Int(b[n]) | Int(b[n + 1]) << 8 }
        func u32(_ n: Int) -> Int { u16(n) | u16(n + 2) << 16 }
        guard let end = stride(from: b.count - 22, through: max(0, b.count - 65_557), by: -1)
            .first(where: { u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == b.count }),
              u32(end + 4) == 0, u16(end + 8) == u16(end + 10),
              (1...512).contains(u16(end + 10)), u32(end + 16) + u32(end + 12) == end
        else { throw AttendanceError.file }
        let directory = u32(end + 16)
        var entries: [String: Entry] = [:]
        var offset = directory, total = 0
        for _ in 0..<u16(end + 10) {
            guard offset + 46 <= end, u32(offset) == 0x02014b50 else { throw AttendanceError.file }
            let nameStart = offset + 46, nameLength = u16(offset + 28), nameEnd = nameStart + nameLength
            let local = u32(offset + 42), size = u32(offset + 24), method = u16(offset + 10)
            let flags = u16(offset + 8)
            total += size
            guard total <= (generated ? 56 : 32) * 1024 * 1024, size <= (generated ? 20 : 8) * 1024 * 1024, nameEnd <= end,
                  flags & 1 == 0, method == 0 || method == 8,
                  local + 30 + nameLength <= directory, u32(local) == 0x04034b50,
                  u16(local + 8) == method, u16(local + 6) == flags, u16(local + 26) == nameLength,
                  b[nameStart..<nameEnd].elementsEqual(b[(local + 30)..<(local + 30 + nameLength)]),
                  let name = String(bytes: b[nameStart..<nameEnd], encoding: .utf8),
                  !name.hasPrefix("/"), !name.contains("\\"), !name.contains(".."),
                  entries[name] == nil, !name.lowercased().hasSuffix("vbaproject.bin")
            else { throw AttendanceError.file }
            let start = local + 30 + nameLength + u16(local + 28)
            let stop = start + u32(offset + 20)
            guard stop <= directory, method != 0 || stop - start == size else { throw AttendanceError.file }
            if generated && flags & 8 == 0 {
                guard u32(local + 14) == u32(offset + 16), u32(local + 18) == u32(offset + 20),
                      u32(local + 22) == size else { throw AttendanceError.delivery }
            }
            entries[name] = Entry(record: offset, local: local, method: method, size: size,
                                  crc: u32(offset + 16), payload: start..<stop)
            offset = nameEnd + u16(offset + 30) + u16(offset + 32)
        }
        guard offset == end, entries[Self.worksheet] != nil, entries["[Content_Types].xml"] != nil
        else { throw AttendanceError.file }
        var limit = 0
        for entry in entries.values.sorted(by: { $0.local < $1.local }) {
            guard entry.local >= limit else { throw AttendanceError.file }
            limit = entry.payload.upperBound
        }
        self.original = b
        self.entries = entries
        self.directory = directory
        self.end = end
    }

    private func contents(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw AttendanceError.file }
        let raw = Array(original[entry.payload])
        guard let data = entry.method == 0 ? Data(raw) : XLSXReader.inflate(raw, size: entry.size),
              data.count == entry.size, Self.checksum(data) == entry.crc else { throw AttendanceError.file }
        return data
    }

    func xml(_ name: String) throws -> String {
        guard let text = String(data: try contents(name), encoding: .utf8), !text.contains("<!"), !text.utf8.contains(0)
        else { throw AttendanceError.file }
        return text
    }

    func checkParts(from template: Self, changes: [String: Data]) throws {
        guard entries.keys == template.entries.keys else { throw AttendanceError.delivery }
        for (name, source) in template.entries {
            if let changed = changes[name] {
                // The main sheet was already reopened, parsed and compared.
                if name != Self.worksheet, try contents(name) != changed { throw AttendanceError.delivery }
                continue
            }
            guard let entry = entries[name], entry.size == source.size, entry.method == source.method,
                  entry.crc == source.crc, original[entry.payload].elementsEqual(template.original[source.payload])
            else { throw AttendanceError.delivery }
            if name != Self.worksheet && name != "xl/sharedStrings.xml" { _ = try contents(name) }
        }
    }

    func replacing(_ changes: [String: Data]) -> Data {
        let sorted = entries.sorted { $0.value.local < $1.value.local }
        var out = [UInt8](), offsets: [Int: Int] = [:], cursor = 0
        for (i, pair) in sorted.enumerated() {
            let entry = pair.value
            offsets[entry.record] = out.count + entry.local - cursor
            guard let payload = changes[pair.key] else { continue }
            out.append(contentsOf: original[cursor..<entry.payload.lowerBound])
            out.append(contentsOf: payload)
            cursor = i + 1 < sorted.count ? sorted[i + 1].value.local : directory
        }
        let shift = out.count - cursor
        out.append(contentsOf: original[cursor...])
        func write(_ n: Int, _ value: Int, length: Int = 4) {
            for i in 0..<length { out[n + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        for (name, entry) in entries {
            let local = offsets[entry.record]!
            let record = entry.record + shift
            write(record + 42, local)
            guard let payload = changes[name] else { continue }
            let crc = Self.checksum(payload)
            for start in [local + 6, record + 8] {
                write(start, Int(out[start + 1] & 8) << 8, length: 2) // keep UTF-8 flag, remove data descriptor
                write(start + 2, 0, length: 2)
                write(start + 8, crc)
                write(start + 12, payload.count)
                write(start + 16, payload.count)
            }
        }
        write(end + shift + 16, directory + shift)
        return Data(out)
    }

    private static let crcTable = (0...255).map { n -> UInt32 in
        var v = UInt32(n)
        for _ in 0..<8 { v = (v >> 1) ^ (v & 1 == 1 ? 0xedb8_8320 : 0) }
        return v
    }

    static func checksum(_ data: Data) -> Int {
        var v = UInt32.max
        for b in data { v = Self.crcTable[Int(UInt8(truncatingIfNeeded: v) ^ b)] ^ (v >> 8) }
        return Int(~v)
    }
}
