import Foundation

/// Floating-point units follow CCSDS OEM (km and km/s). Only the derived track is used
/// in the explorer. Replacing an orientation table never changes an existing calculation.
enum DutyPrecision {
    struct Info: Sendable {
        let label: String
        let epoch: Date?
        let frame: String
        let earthOrientation: String
        let method: String
        var notes: [String] = []
    }
}

extension DutyGlobe.Track {
    var precisionLabel: String {
        if simulation != nil { return "模拟轨道" }
        return precision?.label ?? (isOEM ? "地固系状态" : "CSV · 仅位置")
    }

    /// Position and time derivative in the same rotating frame. Do not invent a velocity
    /// for a CSV, bridge missing segments, or extrapolate an approved prediction.
    func state(at date: Date) -> DutyGlobeOEM.State? {
        guard simulation == nil, date.timeIntervalSince1970.isFinite else { return nil }
        let i = index(at: date)
        guard i < samples.count else { return nil }
        let end = samples[i]
        if end.date == date { return end.state }
        guard i > 0 else { return nil }
        let start = samples[i - 1]
        guard start.canInterpolate(to: end), let a = start.state, let b = end.state else { return nil }
        if let directState { return directState(date) }
        let span = end.date.timeIntervalSince(start.date)
        return a.hermite(to: b, fraction: date.timeIntervalSince(start.date)/span, span: span)
    }
}

extension DutyGlobeOEM.State {
    func hermite(to end: Self, fraction t: Double, span: Double) -> Self {
        let u = 1 - t
        let left = position * ((1 + 2 * t) * u * u) + velocity * (span * t * u * u)
        let right = end.position * ((1 + 2 * u) * t * t) - end.velocity * (span * u * t * t)
        let dPosition = (end.position - position) * (6 * u * t / span)
        let dVelocity = velocity * (u * (1 - 3 * t)) + end.velocity * (t * (3 * t - 2))
        return Self(segment: segment, position: left + right, velocity: dPosition + dVelocity)
    }
}

extension DutyGlobe.Track {
    /// Hermite cardinal basis using the position and derivative at each node.
    /// Keep the stencil inside one continuous OEM segment. Avoid amplifying
    /// noise on clusters of irregular epochs or extrapolating across gaps.
    func hermite(at date: Date, upper: Int, degree: Int) -> DutyGlobeOEM.State? {
        let count = (degree + 1) / 2
        guard (3...5).contains(count), upper > 0, upper < samples.count else { return nil }
        var first = upper - 1, last = upper
        // Keep one stencil per interval to avoid switching polynomials at its midpoint.
        let center = samples[first].date.addingTimeInterval(samples[last].date.timeIntervalSince(samples[first].date) / 2)
        while last - first + 1 < count {
            let left = first > 0 && samples[first - 1].canInterpolate(to: samples[first])
            let right = last + 1 < samples.count && samples[last].canInterpolate(to: samples[last + 1])
            guard left || right else { return nil }
            if left && (!right || center.timeIntervalSince(samples[first - 1].date) <= samples[last + 1].date.timeIntervalSince(center)) {
                first -= 1
            } else { last += 1 }
        }
        let span = samples[last].date.timeIntervalSince(samples[first].date)
        for i in (first+1)...last {
            let gap = samples[i].date.timeIntervalSince(samples[i-1].date)
            guard gap >= span / Double(count * 3) else { return nil }
        }
        var p = SIMD3<Double>.zero, v = SIMD3<Double>.zero
        guard let origin = samples[upper].state else { return nil }
        for i in first...last {
            guard let a = samples[i].state else { return nil }
            let dt = date.timeIntervalSince(samples[i].date)
            var value = 1.0, derivative = 0.0, slope = 0.0
            for j in first...last where j != i {
                let scale = 1 / samples[i].date.timeIntervalSince(samples[j].date)
                let term = date.timeIntervalSince(samples[j].date) * scale
                derivative = derivative * term + value * scale
                value *= term
                slope += scale
            }
            let difference = a.position - origin.position
            let weight = value * value
            let tangent = a.velocity - difference * (2 * slope)
            let interpolant = difference + tangent * dt
            p += interpolant * weight
            v += tangent * weight + interpolant * (2 * value * derivative)
        }
        p += origin.position
        guard (p*p).sum() > pow(DutyGlobe.Point.wgs84A,2), (v*v).sum() <= 400 else { return nil }
        return .init(segment: origin.segment, position: p, velocity: v)
    }
}
