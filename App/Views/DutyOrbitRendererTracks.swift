import Foundation

extension DutyGlobe.Track {
    /// The time ruler uses the exact same discontinuities as propagation.
    /// Isolated samples are retained for jumping, never stretched over a gap.
    var orbitIntervals: [ClosedRange<Date>] {
        guard let first = samples.first else { return [] }
        var start = first.date, previous = first
        var result = [ClosedRange<Date>]()
        for next in samples.dropFirst() {
            if !previous.canInterpolate(to: next) {
                result.append(start...previous.date)
                start = next.date
            }
            previous = next
        }
        result.append(start...previous.date)
        return result
    }
}

/// Share one immutable frame across both renderers, the map and the HUD.
/// Embedding the optional replay and footprint inline in each SwiftUI view
/// otherwise copies even their empty storage through the view hierarchy.
final class DutyGlobeFrame {
    struct Vehicle: Identifiable {
        let id: String
        let point: DutyGlobe.Point
        let forward: DutyGlobe.Point?
        let palette: Int
    }

    struct Contact: Identifiable {
        var id: String { station.id }
        let station: DutyGlobe.Station
        let elevation: Double?
        let visible: Bool
    }

    var cluster: (([String]) -> Void)?
    let date: Date
    let track: DutyGlobe.Track?
    let tracks: [DutyGlobe.Track]
    let vehicles: [Vehicle]
    let focus: DutyGlobe.Point?
    let contacts: [Contact]
    let minimum: Double
    let sunlight: DutyGlobe.Point
    let labels: Bool
    let trails: Bool
    let layers: DutyOrbitLayers
    let survey: DutyOrbitSurvey
    let replay: DutyOrbitReplay?
    let projection: DutyWorldFootprint?
    let targetPoint: DutyGlobe.Point?

    init(data: DutyGlobe.Dataset, name: String, date: Date, minimum: Double,
         displayed: Set<String>? = nil, labels: Bool = true, trails: Bool = true,
         layers: DutyOrbitLayers, survey: DutyOrbitSurvey,
         replay: DutyOrbitReplay?, target: DutyGlobe.Point?) {
        self.layers = layers
        self.survey = survey
        self.replay = replay
        self.targetPoint = target
        self.minimum = minimum
        self.date = date
        self.labels = labels
        self.trails = trails
        sunlight = DutyGlobe.sun(at: date)
        let visible = data.tracks.filter { displayed?.contains($0.id) ?? true }
        tracks = visible
        track = visible.first { $0.id == name }
        vehicles = visible.compactMap { item in
            guard let point = item.position(at: date) else { return nil }
            return Vehicle(id: item.id, point: point, forward: item.position(at: date.addingTimeInterval(1)),
                           palette: item.id == name ? 0 : Self.tint(for: item.id))
        }
        let position = vehicles.first { $0.id == name }?.point
        focus = position
        if let track, let replay, position != nil {
            projection = DutyWorldFootprint.project(replay.candidate,track:track,at:date,
                                                     attitude:layers.useAttitude ? replay.attitude : nil)
        } else {
            projection = nil
        }
        contacts = data.stations.map { station in
            let elevation = position?.elevation(at: station.point)
            return Contact(station: station, elevation: elevation, visible: elevation.map { $0 >= minimum } ?? false)
        }
    }

    /// Stable when a neighbour is hidden, made primary or displayed again.
    static func tint(for name: String) -> Int {
        1 + name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 7 }
    }
}

/// Split at the observation instant, preserving the original timestamps
/// for tap-to-seek, discontinuities between OEM segments, and data gaps.
struct DutyOrbitStroke {
    let id: String
    let palette: Int
    let past: Bool
    let points: [DutyGlobe.Sample]
}

struct DutyOrbitStrokes {
    private var tracks: [DutyGlobe.Track] = []
    private var focus: String?
    private var stamp: Date?
    private var span = DutyArcFilter.Span.both
    private var leg = DutyArcFilter.Leg.both
    private(set) var strokes: [DutyOrbitStroke] = []

    private func unchanged(_ old: DutyGlobe.Track, _ next: DutyGlobe.Track) -> Bool {
        guard old.id == next.id else { return false }
        if let a = old.simulation, let b = next.simulation {
            return a.epoch == b.epoch && a.node == b.node && a.altitude == b.altitude
                && a.inclination == b.inclination && a.phase == b.phase
        }
        guard old.simulation == nil, next.simulation == nil, old.samples.count == next.samples.count else { return false }
        // The source can be reimported with the same names and epoch. A shared
        // immutable array means an identical track. A new buffer forces a redraw.
        return old.samples.withUnsafeBufferPointer { first in
            next.samples.withUnsafeBufferPointer { first.baseAddress == $0.baseAddress }
        }
    }

    @discardableResult
    mutating func update(_ frame: DutyGlobeFrame) -> Bool {
        let next = frame.trails ? (frame.layers.primaryOnly ? [frame.track].compactMap { $0 } : frame.tracks) : []
        if let stamp, abs(frame.date.timeIntervalSince(stamp)) < (next.count > 12 ? 30 : 10),
           span == frame.layers.arc, leg == frame.layers.leg,
           focus == frame.track?.id, tracks.count == next.count,
           zip(tracks, next).allSatisfy({ unchanged($0.0, $0.1) }) { return false }
        span = frame.layers.arc
        leg = frame.layers.leg
        stamp = frame.date
        tracks = next
        focus = frame.track?.id
        strokes.removeAll(keepingCapacity: true)
        for item in next.sorted(by: { $0.id != focus && $1.id == focus }) {
            let palette = item.id == focus ? 0 : DutyGlobeFrame.tint(for: item.id)
            for run in DutyArcFilter.path(item,at:frame.date,span:span,leg:leg) {
                guard let first = run.first, let last = run.last, run.count > 1 else { continue }
                if first.date < frame.date, frame.date < last.date,
                   let position = item.position(at: frame.date) {
                    let now = DutyGlobe.Sample(date: frame.date, point: position)
                    let past = Array(run.prefix { $0.date < frame.date }) + [now]
                    let future = [now] + Array(run.drop(while: { $0.date <= frame.date }))
                    strokes.append(.init(id: item.id, palette: palette, past: true, points: past))
                    strokes.append(.init(id: item.id, palette: palette, past: false, points: future))
                } else {
                    strokes.append(.init(id: item.id, palette: palette, past: last.date <= frame.date, points: run))
                }
            }
        }
        if span == .past { strokes.removeAll { !$0.past } }
        if span == .future { strokes.removeAll { $0.past } }
        return true
    }
}

extension DutyOrbitStrokes {
    /// Hit-test the drawn segments, never bridging an ephemeris gap or horizon.
    /// Interpolation here chooses the time only. Position is then evaluated by
    /// the same track's own propagator, independently of the drawing.
    func hit(_ point: CGPoint, wrap: CGFloat? = nil,
             project: (DutyGlobe.Point) -> CGPoint?) -> (id: String, date: Date)? {
        var nearest: (String, Date)?
        var radius: CGFloat = 15
        for stroke in strokes.reversed() {
            var prior: (point: CGPoint, date: Date)?
            for sample in stroke.points {
                guard let p = project(sample.point) else { prior = nil; continue }
                if let start = prior,
                   let hit = DutySurfaceSurvey.hit(point, from: start.point, to: p, wrap: wrap),
                   hit.distance < radius {
                    let duration = sample.date.timeIntervalSince(start.date)
                    radius = hit.distance
                    nearest = (stroke.id, start.date.addingTimeInterval(hit.fraction * duration))
                }
                prior = (p, sample.date)
            }
        }
        return nearest
    }
}
