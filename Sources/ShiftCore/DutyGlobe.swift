import Foundation

/// Earth-fixed visualization in km, decimal degrees and UTC. No orbital extrapolation of imported samples.
enum DutyGlobe {
    static let radius = 6_371.0
    static let radians = Double.pi / 180

    /// Right-handed scene axes. +Y is north, +Z is Greenwich, +X is 90° east.
    struct Vector: Sendable {
        var x: Double
        var y: Double
        var z: Double

        func dot(_ b: Self) -> Double { x * b.x + y * b.y + z * b.z }

        static func * (v: Self, k: Double) -> Self { Self(x: v.x * k, y: v.y * k, z: v.z * k) }

        static func + (a: Self, b: Self) -> Self { Self(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }

        func coordinate(altitude: Double = 0) -> Point {
            Point(latitude: atan2(y, hypot(x, z)) / radians, longitude: atan2(x, z) / radians, altitude: altitude)
        }
    }

    struct Point: Sendable {
        let latitude: Double
        let longitude: Double
        var altitude = 0.0

        var normal: Vector {
            let lat = latitude * radians, lon = longitude * radians
            return Vector(x: cos(lat) * sin(lon), y: sin(lat), z: cos(lat) * cos(lon))
        }

        /// Topocentric geometric elevation above a sea-level station on a spherical Earth.
        func elevation(at station: Point) -> Double {
            let c = min(1, max(-1, normal.dot(station.normal)))
            return atan2(c - radius / (radius + altitude), sqrt(1 - c * c)) / radians
        }

        func footprintAngle(minimumElevation: Double) -> Double {
            let e = minimumElevation * radians
            return acos(cos(e) * radius / (radius + altitude)) - e
        }

        func circle(angle: Double, segments: Int = 96) -> [Vector] {
            let lat = latitude * radians, lon = longitude * radians
            let east = Vector(x: cos(lon), y: 0, z: -sin(lon)) * sin(angle)
            let north = Vector(x: -sin(lat) * sin(lon), y: cos(lat), z: -sin(lat) * cos(lon)) * sin(angle)
            let center = normal * cos(angle)
            return (0...max(3, segments)).map { i in
                let phase = 2 * Double.pi * Double(i) / Double(max(3, segments))
                return center + east * cos(phase) + north * sin(phase)
            }
        }
    }

    struct Station: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let point: Point
    }

    struct Sample: Sendable {
        let date: Date
        let point: Point
    }

    struct Track: Identifiable, Sendable {
        /// Only analytically generated demo orbits have a period. Imported samples never enter this path.
        struct Circular: Sendable {
            let epoch: Date
            let altitude: Double
            let inclination: Double
            let phase: Double
            let node: Double

            func point(at date: Date) -> Point {
                let elapsed = date.timeIntervalSince(epoch)
                let u = phase * radians + elapsed * sqrt(398_600.44 / pow(radius + altitude, 3))
                let i = inclination * radians
                let lon = node * radians + atan2(sin(u) * cos(i), cos(u)) - elapsed * 2 * .pi / 86_164.09
                let lat = asin(sin(u) * sin(i))
                return Point(latitude: lat / radians, longitude: atan2(sin(lon), cos(lon)) / radians, altitude: altitude)
            }
        }

        var id: String { name }
        let name: String
        let samples: [Sample]
        var simulation: Circular?

        /// Lower bound for irregular or sparse observations.
        func index(at date: Date) -> Int {
            var lo = 0, hi = samples.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if samples[mid].date < date { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func position(at date: Date) -> Point? {
            if let simulation { return simulation.point(at: date) }
            let i = index(at: date)
            guard i < samples.count else { return nil }
            let right = samples[i]
            if date == right.date { return right.point }
            guard i > 0 else { return nil }
            let left = samples[i - 1]
            let span = right.date.timeIntervalSince(left.date)
            guard span > 0, span <= 300 else { return nil }

            // Shortest great circle, including antimeridian crossings. Opposite endpoints are ambiguous.
            let t = date.timeIntervalSince(left.date) / span
            let a = left.point.normal, b = right.point.normal
            let arc = acos(min(1, max(-1, a.dot(b))))
            guard arc < Double.pi - 1e-7 else { return nil }
            let p = arc < 1e-7 ? a : a * (sin((1 - t) * arc) / sin(arc)) + b * (sin(t * arc) / sin(arc))
            return p.coordinate(altitude: left.point.altitude + (right.point.altitude - left.point.altitude) * t)
        }

        /// Break the drawing at gaps and include the endpoints of short imported segments.
        func path(around date: Date, span: TimeInterval = 6_000) -> [[Point]] {
            var result: [[Point]] = [], run: [Point] = []
            let start = date.addingTimeInterval(-span / 2), end = start.addingTimeInterval(span)
            if let simulation {
                return [(0...240).map { simulation.point(at: start.addingTimeInterval(Double($0) * span / 240)) }]
            }
            let first = max(0, index(at: start) - 1), last = min(samples.count, index(at: end) + 1)
            var previous: Sample?
            var drawn: Date?
            for i in first..<last {
                let current = samples[i]
                if let previous, current.date.timeIntervalSince(previous.date) > 300 ||
                    current.point.normal.dot(previous.point.normal) <= -1 + 1e-14 {
                    if run.count > 1 { result.append(run) }
                    run.removeAll(keepingCapacity: true)
                    drawn = nil
                }
                previous = current
                if let drawn, current.date.timeIntervalSince(drawn) < 10, i + 1 < last,
                   samples[i + 1].date.timeIntervalSince(current.date) <= 300 { continue }
                run.append(current.point)
                drawn = current.date
            }
            if run.count > 1 { result.append(run) }
            return result
        }
    }

    struct Dataset: Sendable {
        let tracks: [Track]
        let stations: [Station]

        var interval: ClosedRange<Date>? {
            guard let first = tracks.compactMap({ $0.samples.first?.date }).min(),
                  let last = tracks.compactMap({ $0.samples.last?.date }).max() else { return nil }
            return first...last
        }

        func addingStations(_ pins: [Station]) -> Self {
            var known = Set(stations.map(\.name))
            let additional = pins.filter { known.insert($0.name).inserted }
            return Self(tracks: tracks, stations: stations + additional)
        }

        static func demo(epoch: Date) -> Self {
            Self(tracks: [
                Track(name: "模拟星 01", samples: [], simulation: .init(epoch: epoch, altitude: 520, inclination: 97.4, phase: 32, node: 116)),
                Track(name: "模拟星 02", samples: [], simulation: .init(epoch: epoch, altitude: 710, inclination: 65, phase: 7, node: 73)),
                Track(name: "模拟星 03", samples: [], simulation: .init(epoch: epoch, altitude: 610, inclination: 51.6, phase: -19, node: 156))
            ], stations: [
                Station(name: "模拟站 A", point: Point(latitude: 36, longitude: 110)),
                Station(name: "模拟站 B", point: Point(latitude: 22, longitude: 82)),
                Station(name: "模拟站 C", point: Point(latitude: -26, longitude: 134))
            ])
        }
    }

    /// Approximate subsolar location using the Sun's apparent right ascension and Greenwich sidereal time.
    static func sun(at date: Date) -> Point {
        let days = date.timeIntervalSince1970 / 86_400 - 10_957.5
        let g = (357.529 + 0.98560028 * days) * radians
        let lambda = (280.459 + 0.98564736 * days + 1.915 * sin(g) + 0.020 * sin(2 * g)) * radians
        let obliquity = (23.439 - 0.00000036 * days) * radians
        let lon = atan2(cos(obliquity) * sin(lambda), cos(lambda)) - (280.46061837 + 360.98564736629 * days) * radians
        return Point(latitude: asin(sin(obliquity) * sin(lambda)) / radians, longitude: atan2(sin(lon), cos(lon)) / radians)
    }
}
