import Foundation

/// One rounded point per request. Neither pass times nor orbital identifiers leave the device.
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
                .init(name: "timeformat", value: "unixtime"), .init(name: "cell_selection", value: "nearest"),
                .init(name: "hourly", value: "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high"),
                .init(name: "forecast_days", value: "8")
            ]
            guard let url = parts.url else { return nil }
            self.url = url
        }
    }

    struct Forecast: Sendable {
        let time: Date
        let total, low, mid, high: Int?
    }

    struct Snapshot: Sendable {
        let received: Date
        let grid: DutyGlobe.Point
        let forecasts: [Int: Forecast]

        /// Never fill a missing hour with a neighbouring observation.
        func forecast(at instant: Date, now: Date) -> Forecast? {
            let delta = instant.timeIntervalSince(received)
            guard delta >= 0, delta <= 8 * 86_400, age(at: now) == .fresh,
                  instant >= now else { return nil }
            let hour = (instant.timeIntervalSince1970 / 3600).rounded()
            return forecasts[Int(hour) * 3600]
        }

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

    /// A malformed hourly product must not turn missing layers into zeros, or hide valid current readings.
    private struct Outlook: Decodable {
        struct Hours: Decodable {
            let time: [Int]
            let cloud_cover, cloud_cover_low, cloud_cover_mid, cloud_cover_high: [Double?]
        }
        let hourly: Hours
        let hourly_units: [String: String]
        func validated(now: Date) -> [Int: Forecast] {
            let h = hourly
            let series = [h.cloud_cover, h.cloud_cover_low, h.cloud_cover_mid, h.cloud_cover_high]
            guard (1...192).contains(h.time.count),
                  hourly_units["time"] == "unixtime",
                  ["cloud_cover", "cloud_cover_low", "cloud_cover_mid", "cloud_cover_high"]
                    .allSatisfy({ hourly_units[$0] == "%" }),
                  series.allSatisfy({ $0.count == h.time.count }) else { return [:] }
            var result = [Int: Forecast]()
            for (i, stamp) in h.time.enumerated() {
                let date = Date(timeIntervalSince1970: Double(stamp))
                guard stamp % 3600 == 0, (-86400...691200).contains(date.timeIntervalSince(now)),
                      (i == 0 || stamp > h.time[i - 1]) else { return [:] }
                let values = series.map { row -> Int? in
                    guard let value = row[i], (0...100).contains(value) else { return nil }
                    return Int(value.rounded())
                }
                result[stamp] = .init(time: date, total: values[0], low: values[1], mid: values[2], high: values[3])
            }
            return result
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
        let outlook = try? JSONDecoder().decode(Outlook.self, from: data)
        let snapshot = try Snapshot(
            received: now, grid: cell, forecasts: outlook?.validated(now: now) ?? [:],
            time: Date(timeIntervalSince1970: Double(current.time)), intervalMinutes: current.interval / 60,
            total: total, low: percentage("cloud_cover_low", current.cloud_cover_low),
            mid: percentage("cloud_cover_mid", current.cloud_cover_mid),
            high: percentage("cloud_cover_high", current.cloud_cover_high)
        )
        guard snapshot.age(at: now) != .expired else { throw Issue.expired }
        return snapshot
    }
}
