import Foundation

/// 解析后的单圈待执行过境计划（用于灵动岛倒计时与过境前 N 分钟强提醒）。
public struct UpcomingPass: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let satellite: String
    public let station: String
    public let orbit: String
    public let start: Date
    public let end: Date?
    public let info: String

    public init(id: String, satellite: String, station: String, orbit: String, start: Date, end: Date?, info: String) {
        self.id = id
        self.satellite = satellite
        self.station = station
        self.orbit = orbit
        self.start = start
        self.end = end
        self.info = info
    }
}

public enum PassPlanSchedule {
    /// 支持常见计划时间戳格式：yyyy-MM-dd HH:mm:ss、yyyy/MM/dd HH:mm、MM-dd HH:mm:ss、HH:mm:ss、HH:mm。
    public static func parseTimestamp(_ raw: String, referenceDate: Date, calendar: Calendar = .current) -> Date? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "T", with: " ")
            .replacingOccurrences(of: "/", with: "-")
        guard !trimmed.isEmpty else { return nil }

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone

        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "MM-dd HH:mm:ss",
            "MM-dd HH:mm",
            "HH:mm:ss",
            "HH:mm",
        ]
        let formatter = DateFormatter()
        formatter.calendar = gregorian
        formatter.timeZone = gregorian.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")

        let ref = gregorian.dateComponents([.year, .month, .day], from: referenceDate)
        for fmt in formats {
            formatter.dateFormat = fmt
            guard let parsed = formatter.date(from: trimmed) else { continue }
            var comps = gregorian.dateComponents([.year, .month, .day, .hour, .minute, .second], from: parsed)
            if !fmt.contains("yyyy") { comps.year = ref.year }
            if !fmt.contains("MM") {
                comps.month = ref.month
                comps.day = ref.day
            }
            return gregorian.date(from: comps)
        }
        return nil
    }

    public static func extractUpcomingPasses(from rows: [PassPlanRow], referenceDate: Date, calendar: Calendar = .current) -> [UpcomingPass] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone

        var result: [UpcomingPass] = []
        for (idx, row) in rows.enumerated() where !PassPlan.isExcludedFromSending(row) {
            guard let start = parseTimestamp(row.start, referenceDate: referenceDate, calendar: gregorian) else { continue }
            var end = parseTimestamp(row.end, referenceDate: start, calendar: gregorian)
            if let e = end, e < start, row.end.trimmingCharacters(in: .whitespaces).count <= 8 {
                end = gregorian.date(byAdding: .day, value: 1, to: e)
            }
            let effectiveEnd = end ?? start
            guard effectiveEnd > referenceDate else { continue }
            let sat = row.satellite.isEmpty ? row.satelliteID : row.satellite
            guard !sat.isEmpty || !row.station.isEmpty else { continue }
            result.append(UpcomingPass(
                id: "\(idx)|\(sat)|\(row.station)|\(row.orbit)|\(Int(start.timeIntervalSince1970))",
                satellite: sat.isEmpty ? "未知卫星" : sat,
                station: row.station.isEmpty ? "未标站" : row.station,
                orbit: row.orbit,
                start: start,
                end: end,
                info: row.info
            ))
        }
        return result.sorted { $0.start < $1.start }
    }
}
