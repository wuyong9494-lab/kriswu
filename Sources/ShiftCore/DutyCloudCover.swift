import Foundation

/// Current model estimates for a single rounded point. The satellite simulation clock is unrelated.
enum DutyCloudCover {
    static let refresh: TimeInterval = 900
    static let byteLimit = 16_384

    enum Issue: String, LocalizedError {
        case invalid = "未取得有效的云量数据，请稍后重试。"
        case expired = "模型时刻已过期或与设备时间不符，请核对时间后重试。"
        case limited = "云量服务已限流，15 分钟后再试。"
        case offline = "无法连接云量服务，请检查网络或稍后重试。"
        var errorDescription: String? { rawValue }
    }

    /// Quota state survives reopening a sheet, without retaining any coordinates.
    struct Quota {
        private(set) var available = Date.distantPast
        mutating func reserve(at now: Date) -> Bool {
            guard now >= available else { return false }
            available = now.addingTimeInterval(60)
            return true
        }

        mutating func throttle(at now: Date) {
            available = max(available, now.addingTimeInterval(refresh))
        }
    }

    struct Query: Hashable, Sendable {
        let latitude, longitude: String
        let url: URL

        init?(_ point: DutyGlobe.Point) {
            guard (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) else { return nil }
            func rounded(_ degrees: Double) -> String {
                let tenths = Int((degrees * 10).rounded())
                return (tenths < 0 ? "-" : "") + "\(abs(tenths) / 10).\(abs(tenths) % 10)"
            }
            latitude = rounded(point.latitude)
            longitude = rounded(point.longitude)
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = "api.open-meteo.com"
            parts.path = "/v1/forecast"
            parts.queryItems = [
                .init(name: "latitude", value: latitude), .init(name: "longitude", value: longitude),
                .init(name: "current", value: "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high"),
                .init(name: "timeformat", value: "unixtime"), .init(name: "cell_selection", value: "nearest")
            ]
            guard let url = parts.url else { return nil }
            self.url = url
        }
    }

    struct Snapshot: Sendable {
        let time: Date
        let intervalMinutes: Int
        let total: Int
        let low, mid, high: Int?

        enum Age { case fresh, stale, expired }
        func age(at date: Date) -> Age {
            let elapsed = date.timeIntervalSince(time)
            guard (-300...5_400).contains(elapsed) else { return .expired }
            return elapsed >= 1_800 ? .stale : .fresh
        }
    }

    private struct Response: Decodable {
        struct Current: Decodable {
            let time: Int
            let interval: Int
            let cloud_cover: Double
            let cloud_cover_low, cloud_cover_mid, cloud_cover_high: Double?
        }
        let latitude, longitude: Double
        let current: Current
        let current_units: [String: String]
    }

    static func parse(_ data: Data, for query: Query, now: Date) throws -> Snapshot {
        guard data.count <= byteLimit, let value = try? JSONDecoder().decode(Response.self, from: data),
              (-90...90).contains(value.latitude), (-180...180).contains(value.longitude),
              let lat = Double(query.latitude), let lon = Double(query.longitude) else { throw Issue.invalid }
        // A nearest model grid cell may straddle the date line, or have a different longitude near a pole.
        let cell = DutyGlobe.Point(latitude: value.latitude, longitude: value.longitude)
        let target = DutyGlobe.Point(latitude: lat, longitude: lon)
        let current = value.current, units = value.current_units
        guard target.normal.dot(cell.normal) >= cos(DutyGlobe.radians),
              units["time"] == "unixtime", units["interval"] == "seconds",
              (60...3_600).contains(current.interval), current.interval % 60 == 0 else { throw Issue.invalid }
        func percentage(_ key: String, _ raw: Double?) throws -> Int? {
            guard let raw else { return nil }
            guard units[key] == "%", (0...100).contains(raw) else { throw Issue.invalid }
            return Int(raw.rounded())
        }
        guard let total = try percentage("cloud_cover", current.cloud_cover) else { throw Issue.invalid }
        let snapshot = try Snapshot(
            time: Date(timeIntervalSince1970: Double(current.time)), intervalMinutes: current.interval / 60,
            total: total, low: percentage("cloud_cover_low", current.cloud_cover_low),
            mid: percentage("cloud_cover_mid", current.cloud_cover_mid),
            high: percentage("cloud_cover_high", current.cloud_cover_high)
        )
        guard snapshot.age(at: now) != .expired else { throw Issue.expired }
        return snapshot
    }
}
