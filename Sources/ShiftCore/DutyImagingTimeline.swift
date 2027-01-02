import Foundation

/// Evidence is sampled separately from the geometric window solver. In
/// particular, no amount of missing sensor metadata counts as a valid exposure.
struct DutyImagingTimeline: Sendable {
    typealias G = DutyImaging.Geometry
    typealias Candidate = DutyImaging.Candidate
    typealias Visibility = DutyImagingElevation.Visibility
    enum Layer: String, CaseIterable, Sendable {
        case angles = "侧摆与俯仰", sun = "太阳高度", sensor = "载荷限制", axis = "导入光轴"
        case terrain = "地形视线", light = "地形光照", cloud = "模型云量"
    }
    enum Status: Int, Sendable { case missing, within, excluded, reference }
    struct Evidence: Sendable {
        let status: Status
        let text: String
        init(_ state: Status, _ text: String) { self.status = state; self.text = text }
        static func visibility(_ state: Visibility?) -> Evidence {
            guard let state else { return .init(.missing,"未导入高程") }
            switch state {
            case .clear: return .init(.within,state.rawValue)
            case .blocked,.below: return .init(.excluded,state.rawValue)
            case .partial,.unresolved: return .init(.missing,state.rawValue)
            }
        }
    }
    struct Step: Sendable {
        let date: Date
        var items: [Layer:Evidence] = [:]
        subscript(_ layer: Layer) -> Evidence {
            items[layer] ?? Evidence(.missing,"无轨道几何")
        }
    }
    let steps: [Step]
    let spacing: Double
    let start: Date
    let end: Date
    func nearest(_ date: Date) -> Int {
        let seconds = min(end,max(start,date)).timeIntervalSince(start)
        return min(steps.count-1,max(0,Int((seconds/spacing).rounded())))
    }
    static func measure(track: DutyGlobe.Track, row: Candidate, report: DutyImaging.Report,
                        wholePass: Bool) throws -> Self {
        let window = wholePass ? row.pass : row.window
        let start = window.start, end = window.end, duration = end.timeIntervalSince(start)
        guard track.name == row.track, duration.isFinite, duration > 0, duration <= 604800 else {
            throw DutyImaging.Issue("轨道与所选窗口不对应，或窗口无效。")
        }
        let count = min(240,max(48,Int(ceil(duration))))
        let spacing = duration/Double(count)
        let solver = DutyImaging.Solver(pass:row.pass,track:track,limits:report.limits,sensor:row.sensor)
        var steps = [Step]()
        for i in 0...count {
            try Task.checkCancellation()
            let date = i == count ? end : start.addingTimeInterval(spacing*Double(i))
            var sample = Step(date:date)
            if let frame = DutyImaging.geometry(track:track,target:row.target.point,at:date) {
                sample.items = readings(frame,solver:solver,report:report,row:row)
            }
            steps.append(sample)
        }
        try Task.checkCancellation()
        return .init(steps:steps,spacing:spacing,start:start,end:end)
    }
    private static func readings(_ g: G,solver: DutyImaging.Solver,report: DutyImaging.Report,
                                 row: Candidate) -> [Layer:Evidence] {
        let limits = report.limits, sensor = row.sensor
        var values = [Layer:Evidence]()
        let r = g.roll - (sensor?.rollBias ?? 0), p = g.pitch - (sensor?.pitchBias ?? 0)
        let margin = min(limits.left+r,limits.right-r,limits.pitch-abs(p))
        values[.angles] = Evidence(margin >= -1e-10 ? .within : .excluded,
                                  String(format:"最小余量 %+.2f°",margin))
        if limits.sun > -90 {
            values[.sun] = Evidence(g.sunElevation >= limits.sun-1e-10 ? .within : .excluded,
                                   String(format:"%.2f° / ≥ %.2f°",g.sunElevation,limits.sun))
        } else {
            values[.sun] = Evidence(.reference,String(format:"%.2f° · 未设门限",g.sunElevation))
        }
        var flags = [Bool?]()
        if let ceiling = limits.maxGSD { flags.append(sensor?.groundSample(at:g).map { $0 <= ceiling+1e-10 }) }
        if let speed = sensor?.trackingRate { flags.append(solver.rate(at:g.instant).map { $0 <= speed+1e-10 }) }
        if flags.isEmpty {
            values[.sensor] = Evidence(.missing,"未设分辨率或跟踪率")
        } else if flags.contains(false) {
            values[.sensor] = Evidence(.excluded,"超过已设限制")
        } else if flags.contains(nil) {
            values[.sensor] = Evidence(.missing,"缺少载荷参数")
        } else {
            values[.sensor] = Evidence(.within,"满足已设限制")
        }
        if let attitude = report.attitude,let measured = attitude.axis(row.track,at:g.instant) {
            let v = row.target.point.ecef - g.satellite.ecef
            let d = measured.value - v/sqrt((v*v).sum())
            let err = 2*asin(min(1,sqrt((d*d).sum())/2))/DutyGlobe.radians
            let label = String(format:"偏差 %.3f°",err)
            if let cone = sensor?.halfAngle, sensor?.scanSeconds == nil {
                values[.axis] = Evidence(err <= cone ? .within : .excluded,label)
            } else { values[.axis] = Evidence(.reference,label+" · 仅角差") }
        } else {
            values[.axis] = Evidence(.missing,report.attitude == nil ? "未导入光轴" : "无匹配记录或间隔过大")
        }
        let profile = report.elevation?.profile(target:row.target.point,geometry:g)
        values[.terrain] = Evidence.visibility(profile?.visibility)
        values[.light] = Evidence.visibility(profile?.sunlight)
        return values
    }
    func table() -> DutyOrbitExchange.Sheet {
        let layers = Layer.allCases.filter { $0 != .cloud }
        let states = ["未核验","采样满足","采样不满足","参考"]
        let header = ["UTC"] + layers.flatMap { [$0.rawValue,$0.rawValue+"说明"] }
        let rows = steps.map { step in
            [DutySTK.stamp(step.date)] + layers.flatMap { [states[step[$0].status.rawValue],step[$0].text] }
        }
        return .init(name:"窗口采样",headers:header,rows:rows)
    }
}

extension DutyImaging.Candidate {
    /// A commanded angle after subtracting a user-supplied installation bias
    /// is still a geometric demand. It is not an attitude measurement.
    struct RollBudget: Sendable {
        let required: Double
        let left: Double
        let right: Double
        let calibrated: Bool
        var margin: Double { min(left + required,right - required) }
        var within: Bool { margin >= -1e-10 }
        var ratio: Double {
            let limit = required < 0 ? left : right
            if required == 0 { return 0 }
            guard limit > 0 else { return required < 0 ? -1 : 1 }
            return max(-1,min(1,required / limit))
        }
    }

    func budget(at geometry:DutyImaging.Geometry,limits:DutyImaging.Limits) -> RollBudget {
        RollBudget(required:geometry.roll - (sensor?.rollBias ?? 0),left:limits.left,
                   right:limits.right,calibrated:sensor?.rollBias != nil)
    }

    var evidenceSummary: String {
        if DutyOpportunity.conflicted(self) { return "地形或光轴冲突，需核验" }
        if pointing == nil && sensor?.halfAngle == nil { return "仅几何机会 · 缺姿态与视场" }
        if pointing == nil { return "仅几何机会 · 缺对应姿态" }
        if sensor?.halfAngle == nil || pointing?.inside == nil { return "仅几何机会 · 视场待确认" }
        return "候选时刻在所填视场内 · 任务未核实"
    }
}
