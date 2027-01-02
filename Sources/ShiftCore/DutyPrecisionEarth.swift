import Foundation

extension DutyPrecision {
    /// DUT1, LOD, pole coordinates and celestial pole offsets at 00:00 UTC.
    /// The table is explicit and local. It is never inferred from a satellite observation.
    struct EOP: Sendable {
        let utcDay: Int
        let dut1, xp, yp: Double     // s, arcsec, arcsec
        let lod: Double?             // ms, or nil if not published
        let dx, dy: Double?          // mas
        let leap: Int                // TAI-UTC in seconds
        let predicted: Bool
    }

    struct Table: Sendable {
        typealias Problem = DutyGlobeCSV.Problem
        static let byteLimit = 6 * 1024 * 1024
        static let header = "MJD,UT1_UTC_s,xp_arcsec,yp_arcsec,LOD_ms"
        static let longHeader = header + ",dX_mas,dY_mas,TAI_UTC_s"
        private let rows: [EOP]
        let identity = UUID()
        let first: Date
        let last: Date
        let source: String
        let includesPrediction: Bool
        let missingLOD: Bool
        let missingPole: Bool
        let inferredLeap: Bool

        var label: String {
            let a = first.ISO8601Format().prefix(10), b = last.ISO8601Format().prefix(10)
            return "\(a) – \(b) 00:00 UTC"
        }

        func status(at date: Date) -> String {
            if date < first { return "早于首条记录" }
            guard let entry = value(at:date) else { return "超出有效期" }
            var result = entry.predicted ? "含预报" : "有效"
            if entry.lod == nil { result += " · 缺日长" }
            if entry.dx == nil || entry.dy == nil { result += " · 缺天极偏移" }
            return result
        }

        private init(_ rows: [EOP], source: String, inferredLeap: Bool) {
            self.rows = rows
            self.source = source
            self.first = Self.instant(rows[0].utcDay)
            self.last = Self.instant(rows[rows.count-1].utcDay)
            self.includesPrediction = rows.contains(where: \.predicted)
            self.missingLOD = rows.contains { $0.lod == nil }
            self.missingPole = rows.contains { $0.dx == nil || $0.dy == nil }
            self.inferredLeap = inferredLeap
        }

        // IERS leap-second effective MJDs beginning with 1972-01-01 (TAI−UTC = 10).
        private static let jumps = [
            41317, 41499, 41683, 42048, 42413, 42778, 43144, 43509, 43874, 44239,
            44786, 45151, 45516, 46247, 47161, 47892, 48257, 48804, 49169, 49534,
            50083, 50630, 51179, 53736, 54832, 56109, 57204, 57754
        ]

        /// Resolve GPS-UTC against the UTC date, including the few seconds
        /// after nominal GPS midnight that still belong to the prior UTC day.
        static func sp3Offset(at date:Date, gps:Bool, orientation:Self?) throws -> Int {
            let mjd = Int(floor(date.timeIntervalSince1970 / 86400)) + 40587
            func leap(_ day:Int) -> Int? {
                if let t = orientation, let start = t.rows.first?.utcDay, t.rows.indices.contains(day-start) {
                    return t.rows[day-start].leap
                }
                return day < 61406 ? 9 + jumps.prefix(while:{ $0 <= day }).count : nil
            }
            if !gps { return leap(mjd) ?? -1 }
            for day in [mjd-1,mjd] {
                guard let offset = leap(day) else { continue }
                let utc = date.addingTimeInterval(-Double(offset - 19))
                if utc >= instant(day), utc < instant(day+1) { return offset }
            }
            throw Problem("GPS 时刻超出已知闰秒或落在闰秒中，请提供带 TAI−UTC 的地球定向表或改用 UTC。")
        }

        private static func instant(_ mjd: Int) -> Date {
            Date(timeIntervalSince1970: Double(mjd - 40587) * 86400)
        }

        static func parse(_ bytes: Data) throws -> Self {
            guard bytes.count <= byteLimit, let source = String(data: bytes, encoding: .utf8) else {
                throw Problem("地球定向文件需为 6 MB 以内的 UTF-8 文本。")
            }
            let lines = source.drop(while: { $0 == "\u{feff}" }).split(maxSplits: 32_000, whereSeparator: \.isNewline)
            guard lines.count >= 2, lines.count <= 32_000 else { throw Problem("请选择包含连续日期的地球定向表。") }
            let head = lines[0].trimmingCharacters(in: .whitespaces)
            let csv = head == header || head == longHeader
            var result = [EOP]()
            var trailingEmpty = false
            for (i, line) in lines.enumerated() {
                if csv && i == 0 { continue }
                if i % 512 == 0 { try Task.checkCancellation() }
                let invalid = Problem("请核对地球定向表的日期、列名、单位与闰秒。", line: i+1)
                guard line.utf8.count <= 512 else { throw invalid }
                var predicted = false
                let fields: [String]
                if csv {
                    fields = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard fields.count == (head == header ? 5 : 8) else { throw invalid }
                } else {
                    // IERS finals2000A.all Bulletin A columns, one-based inclusive:
                    // 8–15 MJD, 19–27 x, 38–46 y, 59–68 UT1, 80–86 LOD, 98–106 dX, 117–125 dY.
                    let row = Array(line.utf8)
                    guard row.count >= 15, row.allSatisfy({ $0 < 128 }) else { throw invalid }
                    func column(_ start: Int, _ end: Int) -> String {
                        guard row.count >= end else { return "" }
                        return String(decoding: row[(start-1)..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    }
                    if line.dropFirst(15).allSatisfy(\.isWhitespace) {
                        guard Double(column(8,15)) != nil else { throw invalid }
                        trailingEmpty = true
                        continue
                    }
                    let flags = [column(17,17), column(58,58)]
                    guard !trailingEmpty, flags.allSatisfy({ $0 == "I" || $0 == "P" }) else { throw invalid }
                    predicted = flags.contains("P") || column(96,96) == "P"
                    fields = [column(8,15), column(59,68), column(19,27), column(38,46),
                              column(80,86), column(98,106), column(117,125), ""]
                }
                guard let mjd = Double(fields[0]), (41317...70172).contains(mjd), let day = Int(exactly: mjd),
                      let ut = Double(fields[1]), abs(ut) <= 1,
                      let x = Double(fields[2]), let y = Double(fields[3]), abs(x) <= 2, abs(y) <= 2 else { throw invalid }
                let lod = Double(fields[4])
                if let lod {
                    guard abs(lod) <= 30 else { throw invalid }
                } else if !fields[4].isEmpty || csv { throw invalid }
                var dx: Double?, dy: Double?
                let historic = 9 + jumps.prefix(while: { $0 <= day }).count
                var leap = historic
                if fields.count == 8 {
                    if !fields[5].isEmpty || !fields[6].isEmpty {
                        guard let a = Double(fields[5]), let b = Double(fields[6]), abs(a) <= 20, abs(b) <= 20 else { throw invalid }
                        dx = a
                        dy = b
                    }
                    if csv {
                        guard let offset = Int(fields[7]), (10...65).contains(offset),
                              day >= 61406 || offset == historic else { throw invalid }
                        leap = offset
                    }
                }
                if let a = result.last {
                    // UT1-TAI is continuous even when DUT1 jumps at a leap second.
                    guard day == a.utcDay + 1, abs(leap - a.leap) <= 1,
                          abs(ut - a.dut1 - Double(leap - a.leap)) <= 0.04 else { throw invalid }
                }
                result.append(EOP(utcDay: day, dut1: ut, xp: x, yp: y, lod: lod, dx: dx, dy: dy,
                                  leap: leap, predicted: predicted))
            }
            guard result.count >= 2 else { throw Problem("至少需要两天的连续地球定向参数。") }
            return Self(result, source: csv ? "EOP CSV" : "IERS finals2000A · A",
                        inferredLeap: head != longHeader)
        }

        func verify(from start: Date, to stop: Date) throws {
            guard start <= stop, let a = value(at: start), let b = value(at: stop) else {
                throw Problem("地球定向表未覆盖计算时段，请更换文件或缩短时段。不会在表格之外推算。")
            }
            let range = (a.utcDay - rows[0].utcDay)...(b.utcDay - rows[0].utcDay)
            guard rows[range].allSatisfy({ $0.leap == a.leap }) else {
                throw Problem("时段跨越闰秒，请在闰秒前后分开导入。")
            }
        }

        func value(at date: Date) -> EOP? {
            guard date >= first, date <= last else { return nil }
            let elapsed = date.timeIntervalSince(first)
            let index = Int(elapsed / 86400)
            let a = rows[index]
            let dt = elapsed - Double(index) * 86400
            if index == rows.count - 1 || dt == 0 { return a }
            let b = rows[index + 1], jump = Double(b.leap - a.leap)
            let u = dt / (86400 + jump)
            func linear(_ left: Double, _ right: Double) -> Double { left + (right - left) * u }
            func optional(_ left: Double?, _ right: Double?) -> Double? {
                guard let left, let right else { return nil }
                return linear(left, right)
            }
            return EOP(utcDay: a.utcDay, dut1: linear(a.dut1, b.dut1 - jump),
                       xp: linear(a.xp, b.xp), yp: linear(a.yp, b.yp), lod: optional(a.lod, b.lod),
                       dx: optional(a.dx, b.dx), dy: optional(a.dy, b.dy), leap: a.leap,
                       predicted: a.predicted || b.predicted)
        }

        var summary: String {
            source + (includesPrediction ? " · 含预报段" : "") + (missingLOD ? " · 部分日长缺测" : "")
        }
    }
}
