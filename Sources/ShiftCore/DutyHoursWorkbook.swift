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
    }

    public let months: [Month]
    public let lines: [Line]
    public static let maximumFileSize = 8 * 1024 * 1024

    public enum Failure: LocalizedError, Equatable, Sendable {
        case file, layout, months, row(Int), filled(String), values
        public var errorDescription: String? {
            switch self {
            case .file: return "请选用完整、未加密且不超过 8 MB 的 .xlsx 原表。"
            case .layout: return "未识别工时原表。请检查第一张表第 2 行的部门、姓名、员工编号和项目列。"
            case .months: return "请检查 J 列起的核对天数、月份和出勤天数表头，月份不能重复。"
            case let .row(n): return "第 \(n) 行的员工或项目资料缺失、冲突或重复，请核对原表。"
            case let .filled(cell): return "\(cell) 已有数据或公式。为防止覆盖，请使用未填写的原表。"
            case .values: return "填报行、月份或天数与原表不符，请刷新核对。"
            }
        }
    }

    private let archive: AttendanceArchive
    private let sheet: String
    private let slots: [Slot]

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
        for row in rows.keys.sorted() where row > 3 {
            guard let cells = rows[row], !cells.isEmpty else { continue }
            guard let name = cells[1], let employee = cells[2], let project = cells[3], let title = cells[4],
                  !name.isEmpty, !employee.isEmpty, !project.isEmpty, !title.isEmpty,
                  names[employee] == nil || names[employee] == name,
                  projects[employee, default: []].insert(project).inserted else { throw Failure.row(row) }
            names[employee] = name
            lines.append(Line(row: row, employeeID: employee, name: name, projectID: project, projectName: title))
            for column in 9...last where cells[column] != nil {
                throw Failure.filled("\(Self.letters[column])\(row)")
            }
        }
        guard !lines.isEmpty else { throw Failure.layout }
        self.archive = archive
        self.sheet = sheet
        self.months = months
        self.lines = lines
        slots = try Self.locations(in: sheet, lines: lines, count: months.count)
    }

    /// Incomplete submissions leave all the unsubmitted rows untouched, including
    /// their original blank styles. Zero in a submitted row is an explicit zero.
    public func export(values: [Int: [Double]]) throws -> Data {
        let rows = Set(lines.map(\.row))
        for (row, days) in values {
            guard rows.contains(row), days.count == months.count, days.allSatisfy({
                $0.isFinite && (0...31).contains($0) && abs(($0 * 100).rounded() - $0 * 100) < 1e-8
            }) else { throw Failure.values }
        }
        if values.isEmpty { return Data(archive.original) }
        let xml = sheet as NSString
        var out = ""
        var start = 0
        for slot in slots {
            guard let days = values[slot.row] else { continue }
            let value = days[slot.month]
            let number = value.rounded() == value ? String(Int(value)) : String((value * 100).rounded() / 100)
            out += xml.substring(with: NSRange(location: start, length: slot.position.location - start))
            out += slot.open + "<v>\(number)</v></c>"
            start = NSMaxRange(slot.position)
        }
        out += xml.substring(from: start)
        return archive.replacingSheet(with: Data(out.utf8))
    }

    private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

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
        let month: Int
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
        var row = 0, next = 9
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
            defer { if ending { row = 0; next = 9 } }
            guard rowSet.contains(row), column >= 9 else { continue }
            // Excel sometimes omits blank cells lacking a distinct style.
            while next < min(column, 9 + count) {
                let pos = NSRange(location: token.range.location, length: 0)
                result.append(Slot(row: row, month: next - 9, position: pos, open: "<c r=\"\(letters[next])\(row)\">"))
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
            result.append(Slot(row: row, month: column - 9, position: range, open: open))
            next += 1
        }
        guard result.count == lines.count * count,
              result.enumerated().allSatisfy({ index, slot in
                  slot.row == lines[index / count].row && slot.month == index % count
              }) else { throw Failure.layout }
        return result
    }
}

private typealias AttendanceError = DutyHoursWorkbook.Failure

/// Bounded, sparse XML reader. Never subscript shared strings using an unchecked
/// index or allocate an array sized by an untrusted Excel reference.
private final class AttendanceXML: NSObject, XMLParserDelegate {
    var rows: [Int: [Int: String]] = [:]
    private var strings: [String] = []
    private var value = "", type = ""
    private var row = 0, column = -1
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
            guard let n = Int(attributes["r"] ?? ""), n > row, n <= 50_000 else {
                failure = .layout
                return parser.abortParsing()
            }
            row = n
            column = -1
        case "c":
            guard let address = attributes["r"], let letter = address.first?.asciiValue,
                  (65...90).contains(letter), address.dropFirst() == String(row), row > 0,
                  Int(letter) - 65 > column, !inCell else {
                failure = .layout
                return parser.abortParsing()
            }
            inCell = true
            column = Int(letter) - 65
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
        if value.utf8.count > 8192 { parser.abortParsing() }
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
            guard decodedBytes <= 12 * 1024 * 1024 else { return parser.abortParsing() }
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || formula { rows[row, default: [:]][column] = text }
        default: break
        }
    }
}

/// Keep every other local ZIP record (including compressed bytes) intact. Only
/// the changed sheet is stored uncompressed; fix its CRC and the shifted offsets.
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

    init(_ data: Data) throws {
        guard (22...DutyHoursWorkbook.maximumFileSize).contains(data.count) else { throw AttendanceError.file }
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
            guard total <= 32 * 1024 * 1024, size <= 8 * 1024 * 1024, nameEnd <= end,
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

    func xml(_ name: String) throws -> String {
        guard let entry = entries[name] else { throw AttendanceError.file }
        let raw = Array(original[entry.payload])
        guard let data = entry.method == 0 ? Data(raw) : XLSXReader.inflate(raw, size: entry.size),
              data.count == entry.size, Self.checksum(data) == entry.crc,
              let text = String(data: data, encoding: .utf8), !text.contains("<!"), !text.utf8.contains(0)
        else { throw AttendanceError.file }
        return text
    }

    func replacingSheet(with payload: Data) -> Data {
        let sheet = entries[Self.worksheet]! // required at init
        let after = entries.values.map(\.local).filter { $0 > sheet.local }.min() ?? directory
        var out = Array(original[..<sheet.payload.lowerBound])
        out.append(contentsOf: payload)
        let shift = out.count - after
        out.append(contentsOf: original[after...])
        func write(_ n: Int, _ value: Int, length: Int = 4) {
            for i in 0..<length { out[n + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        let crc = Self.checksum(payload)
        for start in [sheet.local + 6, sheet.record + shift + 8] {
            write(start, Int(out[start + 1] & 8) << 8, length: 2) // keep UTF-8 flag, remove data descriptor
            write(start + 2, 0, length: 2)
            write(start + 8, crc)
            write(start + 12, payload.count)
            write(start + 16, payload.count)
        }
        for entry in entries.values where entry.local > sheet.local {
            write(entry.record + shift + 42, entry.local + shift)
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
