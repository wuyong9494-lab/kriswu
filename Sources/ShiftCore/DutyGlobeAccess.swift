import Foundation

extension DutyGlobe.Point {
    static let wgs84A = 6_378.137 // km
    static let wgs84E2 = 6.6943799901413165e-3

    /// Standard ECEF axes (Greenwich, 90° east, north), distinct from the rendering axes.
    var ecef: SIMD3<Double> {
        let n = normal
        let radius = Self.wgs84A / sqrt(1 - Self.wgs84E2 * n.y * n.y)
        return SIMD3((radius + altitude) * n.z, (radius + altitude) * n.x,
                     (radius * (1 - Self.wgs84E2) + altitude) * n.y)
    }
}

/// Offline geometric line of sight. No propagation beyond the track's own interpolation domain.
enum DutyGlobeAccess {
    struct Window: Identifiable, Sendable {
        struct ID: Hashable, Sendable {
            let track, station: String
            let start: Date
        }

        var id: ID { ID(track: track, station: station.name, start: start) }
        let track: String
        let station: DutyGlobe.Station
        let start, peak, end: Date
        let elevation, rangeKM: Double
        let clippedStart, clippedEnd: Bool
    }

    struct Report: Sendable {
        let windows: [Window]
        /// Coverage of the requested interval, independent of visibility.
        let unavailable, partial: [String]
    }

    private enum Problem: String, LocalizedError {
        case selection = "请选择卫星和地面站。"
        case interval = "请选择大于零且不超过 7 天的时间范围。"
        case minimum = "最低仰角应在 0° 至 90° 之间。"
        case geometry = "坐标或星历插值无效，请检查数据。"
        case limit = "可见时段超过 10,000 个，请缩短时间范围或减少查询对象。"
        var errorDescription: String? { rawValue }
    }

    /// Clockwise from geographic north. Lower boundary included, upper excluded.
    struct Horizon: Sendable, Equatable {
        let sectors: [Int]

        init?(_ sectors: [Int]) {
            guard sectors.count == 8, sectors.allSatisfy({ (0...89).contains($0) }) else { return nil }
            self.sectors = sectors
        }

        func sector(at azimuth: Double) -> Int {
            let value = azimuth.truncatingRemainder(dividingBy: 360)
            return Int((value < 0 ? value + 360 : value) / 45) % 8
        }
    }

    struct Observer {
        let origin, up, east, north: SIMD3<Double>

        init(_ station: DutyGlobe.Point) {
            origin = station.ecef
            let n = station.normal
            up = SIMD3(n.z, n.x, n.y)
            let longitude = station.longitude * DutyGlobe.radians
            east = SIMD3(-sin(longitude), cos(longitude), 0)
            north = SIMD3(-sin(station.latitude * DutyGlobe.radians) * cos(longitude),
                          -sin(station.latitude * DutyGlobe.radians) * sin(longitude),
                          cos(station.latitude * DutyGlobe.radians))
        }

        func azimuth(_ position: SIMD3<Double>) -> Double {
            let ray = position - origin
            let angle = atan2((ray * east).sum(), (ray * north).sum()) / DutyGlobe.radians
            return angle < 0 ? angle + 360 : angle
        }

        func look(at position: SIMD3<Double>) -> (elevation: Double, rangeKM: Double) {
            let ray = position - origin
            let height = (ray * up).sum()
            // Project before taking the length to preserve precision near the zenith.
            let projected = ray - up * height
            let horizontal = sqrt((projected * projected).sum())
            let range = sqrt((ray * ray).sum())
            // A co-located geodetic normal can leave roundoff after ECEF subtraction.
            let angle = atan2(height, horizontal < range * 1e-13 ? 0 : horizontal)
            return (angle / DutyGlobe.radians, range)
        }

        /// Sign of d(sin elevation)/dt, omitting the positive range³ denominator.
        func slope(_ position: SIMD3<Double>, _ delta: SIMD3<Double>) -> Double {
            let ray = position - origin
            return (delta * up).sum() * (ray * ray).sum() - (ray * up).sum() * (ray * delta).sum()
        }
    }

    private struct Observation {
        let date: Date
        let elevation, rangeKM: Double

        let sector: Int
        let visible: Bool
        init(_ date: Date, _ position: SIMD3<Double>, _ observer: Observer, _ minimum: Double, _ mask: Horizon?) {
            self.date = date
            (elevation, rangeKM) = observer.look(at: position)
            if let mask {
                sector = mask.sector(at: observer.azimuth(position))
                visible = elevation >= max(minimum, Double(mask.sectors[sector]))
            } else {
                sector = 0
                visible = elevation >= minimum
            }
        }
    }

    private struct Pass {
        let start: Date
        let clipped: Bool
        var peak: Observation
    }

    static func solve(tracks: [DutyGlobe.Track], stations: [DutyGlobe.Station],
                      interval: ClosedRange<Date>, minimum: Double, horizons: [String: Horizon] = [:]) throws -> Report {
        try Task.checkCancellation()
        guard !tracks.isEmpty, !stations.isEmpty else { throw Problem.selection }
        let duration = interval.upperBound.timeIntervalSince(interval.lowerBound)
        guard duration > 0, duration <= 7 * 86_400 else { throw Problem.interval }
        guard (0...90).contains(minimum) else { throw Problem.minimum }
        let observers = try stations.map { station in
            let p = station.point
            guard (-90...90).contains(p.latitude), (-180...180).contains(p.longitude),
                  (-0.5...10).contains(p.altitude) else { throw Problem.geometry }
            return Observer(p)
        }

        let masks = stations.map { horizons[$0.name] }
        let maxStep = masks.contains(where: { $0 != nil }) ? 1.0 : 30.0
        var windows: [Window] = [], unavailable: [String] = [], partial: [String] = []
        for track in tracks {
            try Task.checkCancellation()
            var passes = [Pass?](repeating: nil, count: stations.count)
            var previousEnd: Date?
            var hasGap = false

            func close(_ i: Int, at date: Date, clipped: Bool) throws {
                guard let pass = passes[i] else { return }
                passes[i] = nil
                guard pass.start < date else { return } // Instantaneous threshold touch.
                guard windows.count < 10_000 else { throw Problem.limit }
                windows.append(Window(track: track.name, station: stations[i], start: pass.start,
                                      peak: pass.peak.date, end: date, elevation: pass.peak.elevation,
                                      rangeKM: pass.peak.rangeKM, clippedStart: pass.clipped, clippedEnd: clipped))
            }

            func position(_ date: Date) throws -> SIMD3<Double> {
                guard let p = track.position(at: date), p.latitude.isFinite,
                      p.longitude.isFinite, p.altitude.isFinite else { throw Problem.geometry }
                return p.ecef
            }

            func scan(_ start: Date, _ end: Date, arc: Double) throws {
                guard start < end else { return }
                if let previousEnd, previousEnd != start {
                    for i in stations.indices { try close(i, at: previousEnd, clipped: true) }
                    hasGap = true
                } else if previousEnd == nil {
                    hasGap = start != interval.lowerBound
                }
                // Keep all sample knots. Subdivide long or fast arcs, sharing positions and
                // one-sided motion estimates across all stations, including near data edges.
                let span = end.timeIntervalSince(start)
                // A cubic Hermite segment may turn twice even with identical endpoints.
                let steps = max(track.isOEM ? 4 : 1, Int(ceil(span / maxStep)), Int(ceil(arc / 5)))
                var a = start, x = try position(a)
                for step in 1...steps {
                    try Task.checkCancellation()
                    let b = step == steps ? end : start.addingTimeInterval(span * Double(step) / Double(steps))
                    guard b > a else { continue } // Below the resolution of Date.
                    let y = try position(b)
                    let dt = b.timeIntervalSince(a)
                    let epsilon = min(dt, max(dt * 1e-5, 0.000001))
                    let dx = try position(min(b, a.addingTimeInterval(epsilon))) - x
                    let dy = try y - position(max(a, b.addingTimeInterval(-epsilon)))
                    for (i, observer) in observers.enumerated() {
                        func sample(_ date: Date) throws -> Observation {
                            try Observation(date, position(date), observer, minimum, masks[i])
                        }
                        var left = Observation(a, x, observer, minimum, masks[i])
                        let right = Observation(b, y, observer, minimum, masks[i])
                        if a != previousEnd, left.visible {
                            passes[i] = Pass(start: a, clipped: true, peak: left)
                        }

                        func advance(to next: Observation, depth: Int = 0) throws {
                            // A sector change may open or close a window even on a rising arc.
                            // Subdivide across the discontinuity before refining either edge.
                            if left.sector != next.sector, depth < 18 {
                                let date = left.date.addingTimeInterval(next.date.timeIntervalSince(left.date) / 2)
                                if date > left.date, date < next.date {
                                    try advance(to: sample(date), depth: depth + 1)
                                    try advance(to: next, depth: depth + 1)
                                    return
                                }
                            }
                            if !left.visible, next.visible {
                                let start = try crossing(inside: next.date, outside: left.date, sample: sample)
                                let edge = try sample(start)
                                passes[i] = Pass(start: start, clipped: false, peak: edge.elevation > next.elevation ? edge : next)
                            } else if left.visible, !next.visible {
                                let end = try crossing(inside: left.date, outside: next.date, sample: sample)
                                let edge = try sample(end)
                                if let pass = passes[i], edge.elevation > pass.peak.elevation { passes[i]?.peak = edge }
                                try close(i, at: end, clipped: false)
                            } else if let pass = passes[i], next.elevation > pass.peak.elevation {
                                passes[i]?.peak = next
                            }
                            left = next
                        }

                        // A narrow pass (or dip) can have both endpoints on the same side
                        // of the mask. Split at the local extremum before solving crossings.
                        let p = observer.slope(x, dx), q = observer.slope(y, dy)
                        let possibleDip = p < 0 && q > 0 && left.visible && right.visible
                        if (p > 0 && q < 0) || possibleDip {
                            let extreme = try extremum(from: a, to: b, maximum: p > 0, sample: sample)
                            try advance(to: extreme)
                        }
                        try advance(to: right)
                    }
                    previousEnd = b
                    a = b
                    x = y
                }
            }

            if track.simulation != nil {
                try scan(interval.lowerBound, interval.upperBound, arc: 0)
            } else {
                let first = max(0, track.index(at: interval.lowerBound) - 1)
                let last = min(track.samples.count - 1, track.index(at: interval.upperBound))
                if first < last {
                    for i in first..<last {
                        if i % 256 == 0 { try Task.checkCancellation() }
                        let a = track.samples[i], b = track.samples[i + 1]
                        guard a.canInterpolate(to: b) else { continue }
                        let cosine = a.point.normal.dot(b.point.normal)
                        let arc = acos(max(-1, min(1, cosine))) / DutyGlobe.radians
                        try scan(max(a.date, interval.lowerBound), min(b.date, interval.upperBound), arc: arc)
                    }
                }
            }
            if let previousEnd {
                for i in stations.indices { try close(i, at: previousEnd, clipped: true) }
                if hasGap || previousEnd != interval.upperBound { partial.append(track.name) }
            } else {
                unavailable.append(track.name)
            }
        }
        windows.sort {
            ($0.start, $0.track, $0.station.name) < ($1.start, $1.track, $1.station.name)
        }
        try Task.checkCancellation()
        return Report(windows: windows, unavailable: unavailable, partial: partial)
    }

    /// Return the visible side of each bracket, even for very short passes.
    private static func crossing(inside: Date, outside: Date,
                                 sample: (Date) throws -> Observation) throws -> Date {
        var visible = inside, hidden = outside
        for _ in 0..<40 {
            let mid = visible.addingTimeInterval(hidden.timeIntervalSince(visible) / 2)
            if mid == visible || mid == hidden { break }
            if try sample(mid).visible { visible = mid } else { hidden = mid }
        }
        return visible
    }

    /// Golden-section search keeps one observation per iteration.
    private static func extremum(from start: Date, to end: Date, maximum: Bool,
                                 sample: (Date) throws -> Observation) throws -> Observation {
        var a = start, b = end
        let ratio = (sqrt(5.0) - 1) / 2
        func probe(_ x: Date, _ y: Date) throws -> Observation {
            try sample(x.addingTimeInterval(y.timeIntervalSince(x) * ratio))
        }
        var l = try probe(b, a), r = try probe(a, b)
        for _ in 0..<44 {
            guard l.date < r.date else { break }
            if (l.elevation < r.elevation) == maximum {
                a = l.date
                l = r
                r = try probe(a, b)
            } else {
                b = r.date
                r = l
                l = try probe(b, a)
            }
        }
        return (l.elevation < r.elevation) == maximum ? r : l
    }
}
