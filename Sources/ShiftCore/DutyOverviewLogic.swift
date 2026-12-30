import Foundation

enum DutyCalendarMode: String, CaseIterable {
    case month = "月"
    case week = "周"
    case timeline = "时间轴"

    func days(containing day: DayKey, calendar: Calendar) -> [DayKey] {
        let date = day.date(calendar: calendar, hour: 12)
        if self == .week {
            let offset = (calendar.component(.weekday, from: date) + 5) % 7
            return (0..<7).map { day.adding(days: $0 - offset, calendar: calendar) }
        }
        guard let range = calendar.range(of: .day, in: .month, for: date) else { return [] }
        return range.map { DayKey(year: day.year, month: day.month, day: $0) }
    }
}

enum DutyShortcut: String, CaseIterable, Identifiable {
    case swap, department, leave, ledger, all
    var id: String { rawValue }

    static func read(_ stored: String) -> [Self] {
        CardOrder.resolve(stored: stored.components(separatedBy: ","), defaults: allCases.map(\.rawValue))
            .compactMap(Self.init(rawValue:))
    }

    var label: String {
        switch self {
        case .swap: return "找人换班"
        case .department: return "周工作台"
        case .leave: return "请假拼假"
        case .ledger: return "换班账本"
        case .all: return "全部功能"
        }
    }

    var symbol: String {
        switch self {
        case .swap: return "arrow.triangle.2.circlepath"
        case .department: return "checklist.checked"
        case .leave: return "calendar.badge.minus"
        case .ledger: return "book.closed"
        case .all: return "square.grid.2x2"
        }
    }
}

struct DutyPeriodTotals: Equatable, Identifiable {
    var id: Int
    var work: Int
    var telemetry: Int
    var covered: Int

    /// No data is distinct from zero days of work. Do not extrapolate partial quarters.
    static func quarters(from months: [Self]) -> [Self] {
        (1...4).compactMap { quarter in
            let values = months.filter { (quarter * 3 - 2...quarter * 3).contains($0.id) && $0.covered > 0 }
            guard !values.isEmpty else { return nil }
            return values.reduce(into: Self(id: quarter, work: 0, telemetry: 0, covered: 0)) {
                $0.work += $1.work
                $0.telemetry += $1.telemetry
                $0.covered += $1.covered
            }
        }
    }
}

struct DutyCityConditions: Decodable, Equatable {
    struct Current: Decodable, Equatable {
        let temperature_2m: Double
        let weather_code: Int
        let time: Int
    }
    let current: Current

    func usable(at now: Date) -> Bool {
        let age = now.timeIntervalSince1970 - Double(current.time)
        return (-300...5400).contains(age) && (-100...70).contains(current.temperature_2m)
    }

    var summary: (label: String, icon: String) {
        switch current.weather_code {
        case 0: return ("晴", "sun.max")
        case 1, 2: return ("多云", "cloud.sun")
        case 3: return ("阴", "cloud")
        case 45, 48: return ("雾", "cloud.fog")
        case 51...57: return ("毛毛雨", "cloud.drizzle")
        case 61...67, 80...82: return ("雨", "cloud.rain")
        case 71...77, 85, 86: return ("雪", "cloud.snow")
        case 95...99: return ("雷雨", "cloud.bolt.rain")
        default: return ("气温", "thermometer.medium")
        }
    }
}

struct DutyStationPosition: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    static func parse(latitude: String, longitude: String) -> Self? {
        func degree(_ input: String) -> Double? {
            Double(input.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "−", with: "-")
                .replacingOccurrences(of: ",", with: "."))
        }
        guard let lat = degree(latitude), let lon = degree(longitude) else { return nil }
        let value = Self(latitude: lat, longitude: lon)
        return value.isValid ? value : nil
    }
}
