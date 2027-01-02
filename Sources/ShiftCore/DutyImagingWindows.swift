import Foundation

extension DutyImaging {
    /// Geometric limits configured by the analyst. They do not assert a capability of the spacecraft.
    struct Limits: Sendable, Codable, Equatable {
        let left, right, pitch, sun: Double
        var duration = 0.0
        var settle = 0.0
        var maxGSD: Double?

        func validate() throws {
            guard (0...90).contains(left), (0...90).contains(right), (0...90).contains(pitch),
                  (-90...90).contains(sun), (0...3_600).contains(duration), (0...3_600).contains(settle),
                  maxGSD.map({ $0 > 0 && $0.isFinite }) ?? true else {
                throw Issue("请核对左右侧摆、俯仰、光照、时长与分辨率条件。")
            }
        }
    }

    /// Explicit, user-supplied optics. Optional dimensions never acquire model defaults.
    /// An across-track and forward mounting bias are coordinate offsets, not a full attitude solution.
    struct Sensor: Sendable, Codable, Equatable {
        var halfAngle: Double?
        var scanSeconds: Double?
        var focalMM: Double?
        var pixelMicrons: Double?
        var rollBias: Double?
        var pitchBias: Double?
        var trackingRate: Double?

        func validate() throws {
            if let a = halfAngle, !(0.01...30).contains(a) { throw Issue("视场半角应为 0.01° 至 30°。") }
            if let d = scanSeconds, halfAngle == nil || !(0.01...300).contains(d) {
                throw Issue("估算推扫条带需输入横向半视场和 0.01 至 300 秒持续时间。")
            }
            guard (focalMM == nil) == (pixelMicrons == nil),
                  focalMM.map({ (0.1...1_000_000).contains($0) }) ?? true,
                  pixelMicrons.map({ (0.001...1_000).contains($0) }) ?? true else {
                throw Issue("估算地面采样距离需同时输入焦距（毫米）和探元尺寸（微米）。")
            }
            guard [rollBias, pitchBias].compactMap({ $0 }).allSatisfy({ (-90...90).contains($0) }),
                  trackingRate.map({ (0.001...360).contains($0) }) ?? true else {
                throw Issue("安装偏角限 ±90°，目标跟踪角速度上限为 0.001 至 360°/秒。")
            }
        }

        /// First-order worst-axis instantaneous pixel size on the local tangent plane.
        /// Does not include MTF, exposure blur, atmosphere, resampling or delivered product quality.
        func groundSample(at geometry: Geometry) -> Double? {
            let mu = cos(geometry.incidence * DutyGlobe.radians)
            guard let focalMM, let pixelMicrons, mu > 1e-6 else { return nil }
            return geometry.range * pixelMicrons / (focalMM * mu)
        }
    }

    enum Rejection: Int, Error { case unknown, roll, pitch, sun, sensor, duration }

    struct Solver {
        let pass: Window
        let track: Track
        let limits: Limits
        let sensor: Sensor?

        private struct Probe {
            let date: Date
            let margin: Double
            var accepted: Bool { margin >= -1e-10 }
        }

        private func frame(_ date: Date) -> Geometry? {
            geometry(track: track, target: pass.station.point, at: date)
        }

        /// Rate of the target's unit line of sight in the local orbital frame.
        func rate(at date: Date) -> Double? {
            let before = max(pass.start, date.addingTimeInterval(-0.05))
            let after = min(pass.end, date.addingTimeInterval(0.05))
            guard before < after, let a = frame(before), let b = frame(after) else { return nil }
            func vector(_ g: Geometry) -> V {
                let p = g.pitch * DutyGlobe.radians, r = g.roll * DutyGlobe.radians
                return V(sin(p), sin(r) * cos(p), cos(r) * cos(p))
            }
            let difference = vector(b) - vector(a)
            let theta = 2 * asin(min(1, sqrt((difference * difference).sum()) / 2))
            return theta / DutyGlobe.radians / after.timeIntervalSince(before)
        }

        /// Signed minimum constraint margin. Refine local extrema as well as sign changes
        /// so a short pitch/slant window between two rejected samples is not dropped.
        func candidates(_ region: DutyImagingRegion?) throws -> [Candidate] {
            var reason: Rejection = .unknown
            func probe(_ date: Date) -> Probe {
                guard let g = frame(date) else { return Probe(date: date, margin: -.infinity) }
                let r = g.roll - (sensor?.rollBias ?? 0), p = g.pitch - (sensor?.pitchBias ?? 0)
                var margin = min(limits.left + r, limits.right - r)
                var stage = Rejection.roll
                if margin >= -1e-10 { stage = .pitch }
                margin = min(margin, limits.pitch - abs(p))
                if margin >= -1e-10 { stage = .sun }
                margin = min(margin, g.sunElevation - limits.sun)
                if margin >= -1e-10 { stage = .sensor }
                if let cap = limits.maxGSD {
                    margin = min(margin, cap - (sensor?.groundSample(at: g) ?? .infinity))
                }
                if let limit = sensor?.trackingRate {
                    margin = min(margin, limit - (rate(at: date) ?? .infinity))
                }
                if margin >= -1e-10 { stage = .duration }
                if stage.rawValue > reason.rawValue { reason = stage }
                return Probe(date: date, margin: margin)
            }
            func refine(_ a: Date, _ b: Date, maximum: Bool) -> Probe {
                var left = a, right = b
                for _ in 0..<36 {
                    let dt = right.timeIntervalSince(left) / 3
                    if dt < 0.000001 { break }
                    let l = probe(left.addingTimeInterval(dt)), r = probe(right.addingTimeInterval(-dt))
                    if (l.margin < r.margin) == maximum { left = l.date } else { right = r.date }
                }
                return probe(left.addingTimeInterval(right.timeIntervalSince(left) / 2))
            }
            func edge(_ good: Probe, _ bad: Probe) -> Date {
                var inside = good.date, outside = bad.date
                for _ in 0..<48 {
                    let date = inside.addingTimeInterval(outside.timeIntervalSince(inside) / 2)
                    if date == inside || date == outside { break }
                    if probe(date).accepted { inside = date } else { outside = date }
                }
                return inside
            }
            let span = pass.end.timeIntervalSince(pass.start)
            let n = max(4, Int(ceil(span / 5)))
            var dates: [Date] = [pass.start, pass.peak, pass.end]
            for i in 1..<n { dates.append(pass.start.addingTimeInterval(span * Double(i) / Double(n))) }
            let lo = track.index(at: pass.start), hi = track.index(at: pass.end)
            for i in lo..<hi { dates.append(track.samples[i].date) }
            var probes = [Probe]()
            for (i, date) in dates.sorted().enumerated() where date != probes.last?.date {
                if i % 128 == 0 { try Task.checkCancellation() }
                probes.append(probe(date))
            }
            guard probes.count >= 2 else { throw Rejection.unknown }
            var extra = [Probe]()
            for i in 1..<(probes.count - 1) {
                if i % 128 == 0 { try Task.checkCancellation() }
                let a = probes[i-1], b = probes[i], c = probes[i+1]
                guard a.accepted == b.accepted, b.accepted == c.accepted else { continue }
                let high = !b.accepted
                let l = high ? a.margin : -a.margin, m = high ? b.margin : -b.margin, r = high ? c.margin : -c.margin
                if m >= l && m >= r && (m > l || m > r) {
                    extra.append(refine(a.date, c.date, maximum: high))
                }
            }
            // A shallow extremum may lie between an ephemeris boundary and its nearest sample.
            for (a,b) in [(probes[0], probes[1]), (probes[probes.count-1], probes[probes.count-2])] {
                if a.accepted == b.accepted, a.margin.isFinite,
                   a.accepted ? a.margin < b.margin : a.margin > b.margin {
                    extra.append(refine(min(a.date,b.date), max(a.date,b.date), maximum: !a.accepted))
                }
            }
            probes += extra
            probes.sort { $0.date < $1.date }
            var ranges = [ClosedRange<Date>]()
            var start: Date? = probes[0].accepted ? probes[0].date : nil
            for (a,b) in zip(probes, probes.dropFirst()) where a.accepted != b.accepted {
                if b.accepted { start = edge(b,a) }
                else if let entry = start {
                    let end = edge(a,b)
                    if end > entry { ranges.append(entry...end) }
                    start = nil
                }
            }
            if let start, start < pass.end { ranges.append(start...pass.end) }

            var result: [Candidate] = []
            for range in ranges {
                try Task.checkCancellation()
                let a = range.lowerBound.addingTimeInterval(limits.settle), b = range.upperBound
                let halfScan = (sensor?.scanSeconds ?? 0) / 2
                guard a < b, b.timeIntervalSince(a) >= max(2 * halfScan, limits.duration) else { continue }
                let first = a.addingTimeInterval(halfScan), last = b.addingTimeInterval(-halfScan)
                guard first <= last, let best = try best(in: first...last, valid: { probe($0).accepted }) else { continue }
                let window = Window(track: pass.track, station: pass.station, start: a, peak: best.instant, end: b,
                                    elevation: 90 - best.incidence, rangeKM: best.range,
                                    clippedStart: range.lowerBound == pass.start && pass.clippedStart,
                                    clippedEnd: b == pass.end && pass.clippedEnd)
                let swath = sensor.flatMap { DutyImagingSwath.make(sensor: $0, track: track, target: pass.station.point, best: best) }
                let mask = sensor?.halfAngle.flatMap { region?.footprint(at: best.satellite, halfAngle: $0) }
                result.append(Candidate(pass: pass, window: window, sensor: sensor, swath: swath, best: best, footprint: mask))
            }
            guard !result.isEmpty else { throw reason }
            return result
        }

        private func best(in range: ClosedRange<Date>, valid: (Date) -> Bool) throws -> Geometry? {
            let start = range.lowerBound, end = range.upperBound
            let duration = end.timeIntervalSince(start)
            let n = min(256, max(6, Int(ceil(duration / 20))))
            let dt = duration / Double(n)
            var optimum: Geometry?
            func trial(_ t: Date) -> Double {
                guard let g = frame(t) else { return .infinity }
                if g.offNadir < (optimum?.offNadir ?? .infinity), valid(t) { optimum = g }
                return g.offNadir
            }
            if range.contains(pass.peak) { _ = trial(pass.peak) }
            for i in 0...n { _ = trial(i == n ? end : start.addingTimeInterval(dt * Double(i))) }
            guard let center = optimum?.instant else { return nil }
            var a = max(center.addingTimeInterval(-dt), start), b = min(center.addingTimeInterval(dt), end)
            for _ in 0..<42 {
                try Task.checkCancellation()
                let third = b.timeIntervalSince(a) / 3
                if third < 0.000001 { break }
                let l = a.addingTimeInterval(third), r = b.addingTimeInterval(-third)
                if trial(l) < trial(r) { b = r } else { a = l }
            }
            return optimum
        }
    }

    struct Revisit: Identifiable, Sendable {
        var id: String { target.name }
        let target: Station
        let trackCount, windows: Int
        let next: Date?
        let longestOutage, available: Double
        let meanSpacing: Double?
    }
}

extension DutyImaging.Report {
    /// Union simultaneous opportunities before counting revisit intervals, per target.
    /// The longest no-access gap includes the two ends of the requested period.
    var revisits: [DutyImaging.Revisit] {
        let grouped = Dictionary(grouping: candidates, by: { $0.target.name })
        return targets.map { target -> DutyImaging.Revisit in
            let rows = grouped[target.name] ?? []
            let sorted = rows.sorted { $0.window.start < $1.window.start }
            var end = interval.lowerBound, longest = 0.0, available = 0.0
            var starts = [Date]()
            for row in sorted {
                let start = row.window.start, stop = row.window.end
                if starts.isEmpty || start > end {
                    starts.append(start)
                    longest = max(longest, start.timeIntervalSince(end))
                }
                available += max(0, stop.timeIntervalSince(max(start,end)))
                end = max(end, stop)
            }
            longest = max(longest, interval.upperBound.timeIntervalSince(end))
            let count = starts.count
            let mean = count > 1 ? starts[count-1].timeIntervalSince(starts[0]) / Double(count-1) : nil
            return DutyImaging.Revisit(target: target, trackCount: Set(rows.map(\.track)).count,
                                       windows: count, next: starts.first, longestOutage: longest,
                                       available: available, meanSpacing: mean)
        }.sorted { $0.target.name.localizedStandardCompare($1.target.name) == .orderedAscending }
    }
}
