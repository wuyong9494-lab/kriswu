import Foundation

/// Topocentric positions, with true north at the top of the display. These
/// coordinates describe a line of sight, never device heading or radio lock.
struct DutySkyPlot: Sendable {
    struct Sight: Identifiable, Sendable {
        let id: String
        let azimuth: Double?
        let elevation: Double
        let rangeKM: Double
        let clearsMinimum: Bool

        var offset: SIMD2<Double> {
            let radius = max(0, 1 - elevation / 90)
            let angle = (azimuth ?? 0) * DutyGlobe.radians
            return .init(radius * sin(angle), -radius * cos(angle))
        }
    }

    let above: [Sight]
    let belowCount: Int
    let unavailable: Int

    init(tracks: [DutyGlobe.Track], site: DutyGlobe.Point, date: Date, minimum: Double) {
        let observer = DutyGlobeAccess.Observer(site)
        var sights = [Sight]()
        var below = 0, missing = 0
        for track in tracks {
            guard let position = track.position(at: date)?.ecef else { missing += 1; continue }
            let look = observer.look(at: position)
            guard look.rangeKM.isFinite, look.rangeKM > 0, look.elevation.isFinite else {
                missing += 1
                continue
            }
            guard look.elevation >= 0 else { below += 1; continue }
            let angle = look.elevation >= 89.999999 ? nil : observer.azimuth(position)
            sights.append(.init(id: track.id, azimuth: angle, elevation: look.elevation,
                                rangeKM: look.rangeKM, clearsMinimum: look.elevation >= minimum))
        }
        above = sights.sorted { a, b in
            if a.elevation != b.elevation { return a.elevation > b.elevation }
            return a.id < b.id
        }
        belowCount = below
        unavailable = missing
    }

    /// In a replay, dates outside the track are intentional. Never replace them
    /// with a recent time. For a regular query allow choosing the entire span.
    static func interval(from date: Date) -> ClosedRange<Date> {
        date...date.addingTimeInterval(86_400)
    }
}
