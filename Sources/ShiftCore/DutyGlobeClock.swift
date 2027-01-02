import Foundation

extension DutyGlobe {
    struct Clock: Sendable {
        enum Horizon: Int, CaseIterable, Sendable {
            case day = 24, threeDays = 72, week = 168
            var duration: TimeInterval { Double(rawValue) * 3_600 }
        }

        private(set) var start: Date
        private(set) var date: Date
        private(set) var horizon: Horizon = .day
        var end: Date { start.addingTimeInterval(horizon.duration) }
        var offset: TimeInterval { date.timeIntervalSince(start) }

        init(at date: Date) {
            self.date = date
            self.start = date
        }

        mutating func resize(to horizon: Horizon) {
            self.horizon = horizon
            if date >= end { start = date }
        }

        mutating func seek(_ target: Date) {
            if target < start || target > end { start = target }
            date = target
        }

        mutating func scrub(to seconds: Double) {
            date = start.addingTimeInterval(min(horizon.duration, max(0, seconds)))
        }

        mutating func restart(at date: Date) {
            start = date
            self.date = date
        }

        mutating func preparePlayback(interval: ClosedRange<Date>?) {
            if let interval, date < interval.lowerBound || date >= interval.upperBound {
                restart(at: interval.lowerBound)
            } else if date >= end {
                restart(at: max(start, interval?.lowerBound ?? start))
            }
        }

        mutating func advance(seconds: Double, until limit: Date?) -> Bool {
            let stop = min(end, limit ?? end)
            guard date < stop else { return false }
            date = min(stop, date.addingTimeInterval(max(0, seconds)))
            return date < stop
        }
    }
}

extension DutyGlobe {
    /// Presentation only. The shared UTC instant, the model and the reference
    /// comparison always stay unchanged when the user switches clocks.
    enum DisplayTime: String, CaseIterable, Sendable {
        case beijing = "北京时间"
        case utc = "UTC"

        var zone: TimeZone { TimeZone(secondsFromGMT: self == .utc ? 0 : 8*3600) ?? .gmt }

        func stamp(_ date: Date, milliseconds: Bool = true) -> String {
            let digits = milliseconds ? 1_000.0 : 1.0
            let rounded = (date.timeIntervalSince1970 * digits).rounded() / digits
            let local = Date(timeIntervalSince1970:rounded + Double(zone.secondsFromGMT()))
            return String(DutySTK.stamp(local).prefix(milliseconds ? 23 : 19)).replacingOccurrences(of:"T",with:" ")
        }
    }
}

extension DutyGlobeAccess.Report {
    /// Reuse the solved windows. No propagation or sorting is run on slider
    /// updates. When multiple stations overlap, retain the one nearest peak.
    func windows(for track:String, at target:DutyGlobe.Station?) -> [DutyGlobeAccess.Window] {
        windows.filter { window in
            guard window.track == track else { return false }
            guard let point = target?.point else { return true }
            let site = window.station.point
            return point.latitude == site.latitude && point.altitude == site.altitude
                && (point.longitude - site.longitude).remainder(dividingBy:360) == 0
        }
    }

    static func focused(_ windows:[DutyGlobeAccess.Window], time:Date) -> DutyGlobeAccess.Window? {
        var current: DutyGlobeAccess.Window?
        var next: DutyGlobeAccess.Window?
        for item in windows where item.end >= time {
            if item.start > time {
                if let next, next.start <= item.start { continue }
                next = item
            } else {
                if let current, abs(current.peak.timeIntervalSince(time)) <= abs(item.peak.timeIntervalSince(time)) { continue }
                current = item
            }
        }
        return current ?? next
    }
}
