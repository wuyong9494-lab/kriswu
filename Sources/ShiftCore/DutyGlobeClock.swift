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
