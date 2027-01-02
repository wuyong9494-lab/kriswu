import Foundation

/// Offline chart projection for a short silent clip. The east/north axes are
/// tangent at the selected target (or middle subpoint), never a Web Mercator
/// longitude subtraction across the antimeridian. Do not draw the far side.
struct DutyWorldClip: Sendable {
    typealias Point = DutyGlobe.Point
    typealias XY = SIMD2<Double>
    struct Frame: Sendable {
        let date: Date
        let point: XY
        let altitude: Double
        let look: String?
        let coverage: [XY]
    }
    let frames: [Frame]
    let hasTarget: Bool
    let scaleKM: Double
    let outline: [XY]

    init(track: DutyGlobe.Track, range: ClosedRange<Date>, candidate: DutyImaging.Candidate?,
         count: Int = 144) throws {
        let invalid = DutyImaging.Issue("回放时段缺少连续星历，或范围超出局部投影。请缩短时段。")
        let duration = range.upperBound.timeIntervalSince(range.lowerBound)
        guard (2...300).contains(count), duration > 0, duration <= 3600,
              DutyWorldNavigation.videoSpan(track:track,at:range.lowerBound,range:range) == range,
              candidate == nil || candidate?.track == track.name else { throw invalid }
        let target = candidate?.target.point
        let midpoint = range.lowerBound.addingTimeInterval(duration/2)
        guard let origin = target ?? track.position(at:midpoint) else { throw invalid }
        let eye = DutyGlobeAccess.Observer(origin)
        var extent = 0.0
        func project(_ point: Point) throws -> XY {
            guard point.normal.dot(origin.normal) > 0 else { throw invalid }
            var surface = point
            surface.altitude = 0
            let delta = surface.ecef - eye.origin
            let p = XY((delta*eye.east).sum(),(delta*eye.north).sum())
            guard p.x.isFinite, p.y.isFinite else { throw invalid }
            extent = max(extent,abs(p.x),abs(p.y))
            return p
        }
        let swath = candidate?.swath
        let strip = try (swath?.boundary ?? []).map(project)
        var timeline = [Frame]()
        for i in 0..<count {
            try Task.checkCancellation()
            let date = i == count-1 ? range.upperBound : range.lowerBound.addingTimeInterval(duration * Double(i)/Double(count-1))
            guard let point = track.position(at:date) else { throw invalid }
            let xy = try project(point)
            let geometry = target.flatMap { DutyImaging.geometry(track:track,target:$0,at:date) }
            let projected = try (swath?.boundary(until:date) ?? []).map(project)
            timeline.append(Frame(date:date,point:xy,altitude:point.altitude,
                                  look:geometry.map { $0.rollText + "    " + $0.pitchText },
                                  coverage:projected))
        }
        scaleKM = max(1, extent*1.12)
        frames = timeline
        hasTarget = target != nil
        outline = strip
    }
}
