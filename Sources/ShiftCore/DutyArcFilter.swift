import Foundation

/// All three map projections consume the same timed segments. Never join
/// different arcs on the far side of a pole, a data gap or an epoch boundary.
enum DutyArcFilter {
    enum Span: String, CaseIterable, Sendable {
        case both = "过去与未来", past = "过去", future = "未来", revolution = "当前圈"
    }
    enum Leg: String, CaseIterable, Sendable {
        case both = "升轨与降轨", north = "升轨", south = "降轨"
    }
    typealias Sample = DutyGlobe.Sample

    static func path(_ track: DutyGlobe.Track, at time: Date, span: Span, leg: Leg) -> [[Sample]] {
        let runs: [[Sample]]
        if span == .revolution {
            let search = time.addingTimeInterval(-100_800)...time.addingTimeInterval(100_800)
            guard let nodes = try? DutyWorldNavigation.crossings(track:track,range:search),
                  let start = nodes.last(where: { $0 <= time }), let end = nodes.first(where: { $0 > time }) else { return [] }
            let width = end.timeIntervalSince(start)
            let arc = track.sampledPath(around:start.addingTimeInterval(width/2), span:width)
            guard arc.count == 1, let first = arc.first?.first, let last = arc.first?.last,
                  abs(first.date.timeIntervalSince(start)) < 0.001, abs(last.date.timeIntervalSince(end)) < 0.001
            else { return [] }
            runs = arc
        } else {
            runs = track.sampledPath(around:time)
        }
        guard leg != .both else { return runs }
        var result = [[Sample]]()
        for run in runs {
            var arc = [Sample]()
            for (a,b) in zip(run,run.dropFirst()) {
                let delta = b.point.latitude - a.point.latitude
                if leg == .north ? delta > 0 : delta < 0 {
                    if arc.isEmpty { arc.append(a) }
                    arc.append(b)
                } else if !arc.isEmpty {
                    result.append(arc)
                    arc = []
                }
            }
            if !arc.isEmpty { result.append(arc) }
        }
        return result
    }
}
