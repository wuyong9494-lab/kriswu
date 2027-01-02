import Foundation

extension DutySTK {
    static func example(_ name: String?) -> Bool {
        guard let name else { return false }
        return name.hasPrefix("模拟星") || name.uppercased().hasPrefix("SIM-")
    }
    struct Difference: Identifiable, Sendable {
        let id: Int
        let time: Date
        var referenceLine: Int?
        var localTime: Date?
        var revolution: Int?
        var referenceWindow: WindowInstants?
        var localWindow: WindowInstants?
        var residuals = [Metric:Double]()
        var issues = [String]()
        var outliers: [Metric] { Metric.allCases.filter { abs(residuals[$0] ?? 0) > $0.tolerance + 1e-9 } }
        var status: String {
            if !issues.isEmpty { return issues.joined(separator: "；") }
            return outliers.isEmpty ? "阈值内" : "超差"
        }
        mutating func apply(_ field: Metric, _ local: Double?, _ reference: Double) {
            guard let local, local.isFinite else { issues.append(field.rawValue + "无有效值"); return }
            var delta = local - reference
            if field == .azimuth { delta = delta.remainder(dividingBy:360) }
            residuals[field] = delta
        }
    }

    struct Summary: Identifiable, Sendable {
        let metric: Metric
        var id: Metric { metric }
        let count, failures: Int
        let mean, absoluteMean, rms, p95, maximum: Double
        let worst: Date
    }
    struct Result: Sendable {
        let title: String
        let inputs: [InputPair]
        var differences: [InputPair] { inputs.filter { $0.state == .different } }
        let conditions: [String]
        let matched: Int
        let referenceCount: Int
        var matchRate: Double? { referenceCount > 0 ? Double(matched)/Double(referenceCount) : nil }
        let rows: [Difference]
        let summary: [Summary]
        let missing, extra, flagged, failed: Int
        let warnings: [String]
        var withinLimits: Bool {
            !summary.isEmpty && !rows.isEmpty && missing + extra + flagged + failed == 0 && warnings.isEmpty
        }
        var verdict: String {
            if !differences.isEmpty { return "输入条件不同，偏差仅供排查" }
            if failed > 0 { return "有指标超差" }
            if !withinLimits { return "需人工核对" }
            return "所比指标在阈值内"
        }
        init(_ title: String, _ rows: [Difference], conditions: [String], warnings: [String] = [],
             missing: Int = 0, extra: Int = 0, inputs: [InputPair] = []) {
            self.title = title
            self.inputs = inputs
            self.conditions = conditions + inputs.map(\.description)
            let inconsistent = inputs.filter { $0.state == .different }.map { $0.id.title }
            self.warnings = warnings + (inconsistent.isEmpty ? [] : ["输入差异 · " + inconsistent.joined(separator:"、")])
            self.referenceCount = rows.filter { $0.referenceLine != nil }.count
            self.matched = rows.filter { $0.referenceLine != nil && $0.localTime != nil }.count
            self.rows = rows
            self.missing = missing
            self.extra = extra
            flagged = rows.filter { !$0.issues.isEmpty }.count
            failed = rows.filter { !$0.outliers.isEmpty }.count
            summary = Metric.allCases.compactMap { kind -> Summary? in
                let points = rows.compactMap { r in r.residuals[kind].map { ($0,r.time) } }
                guard let worst = points.max(by: { abs($0.0) < abs($1.0) }) else { return nil }
                let vals = points.map { abs($0.0) }.sorted()
                let n = Double(vals.count)
                let rms = sqrt(vals.reduce(0.0) { $0 + $1 * $1 } / n)
                return Summary(metric:kind, count:points.count,
                     failures:vals.filter { $0 > kind.tolerance + 1e-9 }.count,
                     mean:points.reduce(0.0) { $0 + $1.0 } / n,
                     absoluteMean:vals.reduce(0,+) / n, rms:rms, p95:vals[Int(ceil(n * 0.95))-1],
                     maximum:abs(worst.0), worst:worst.1)
            }
        }
    }

    static func compare(_ report: Report, track: Track, site: Site? = nil, interval: ClosedRange<Date>? = nil,
                        minimum: Double = 0, referenceLeftPositive: Bool = false, samples: String? = nil) throws -> Result {
        guard track.simulation == nil, !example(track.name), !example(report.object) else {
            throw Issue("模拟轨道不能用于精度验收。请先载入星历或真实根数。")
        }
        guard !report.rows.isEmpty, !report.needsSite || site != nil else { throw Issue("请指定与报告一致的站点或目标。") }
        let checks = report.checks(track:track,samples:samples,site:site,minimum:minimum,leftPositive:referenceLeftPositive)
        var conditions = [track.name + " · " + track.precisionLabel, "UTC · 地固系 · WGS84 椭球，无折射"] +
            (site.map { [$0.name + String(format:" · 纬 %.7f° 经 %.7f° 椭球高 %.2f m",$0.point.latitude,$0.point.longitude,$0.point.altitude*1000)] } ?? []) +
            (report.hasRoll ? [referenceLeftPositive ? "参照左正，已转换至右正" : "参照右正"] : [])
        let warnings = report.warnings(for:track.name,target:site?.name)
        if let info = track.precision {
            conditions += [info.frame + " · " + info.earthOrientation,info.method]
            if let epoch = info.epoch { conditions.append("基准历元 " + stamp(epoch)) }
        }
        if report.rows.first?.velocity != nil { conditions.append("RTN 以参照位置和地固速度加名义地球自转计算，不含极移速率。") }
        if report.windows {
            guard let station = site, let interval else { throw Issue("请指定与 STK 完全相同的分析区间。") }
            guard !report.hasImaging else { throw Issue("含侧摆或覆盖的窗口请从成像结果中对账。") }
            let result = try DutyGlobeAccess.solve(tracks:[track],stations:[station], interval:interval, minimum:minimum)
            let rows = result.windows.map { w in
                Local(window:w, fields:[.elevation:w.elevation,.range:w.rangeKM*1000])
            }
            let partial = (result.unavailable + result.partial).isEmpty ? [] : ["星历未完整覆盖时段，无法判定完整性"]
            return try align(report, local:rows, interval:interval,
                             conditions:conditions + [String(format:"最低仰角 %.4f° · 仅几何可见",minimum)],
                             warnings:warnings+partial, leftPositive:referenceLeftPositive, inputs:checks)
        }
        var rows: [Difference] = []
        for row in report.rows {
            if rows.count % 128 == 0 { try Task.checkCancellation() }
            var diff = Difference(id:rows.count, time:row.time, referenceLine:row.line, revolution:row.revolution)
            guard let p = track.position(at:row.time) else {
                diff.issues.append("星历越界或存在缺口")
                rows.append(diff); continue
            }
            diff.localTime = row.time
            let state = track.state(at:row.time)
            let xyz = state?.position ?? p.ecef
            if let ref = row.position {
                let delta = xyz*1000-ref
                diff.residuals[.position] = norm(delta)
                diff.residuals[.x] = delta.x
                diff.residuals[.y] = delta.y
                diff.residuals[.z] = delta.z
                if let vel = row.velocity {
                    if let v = state?.velocity {
                        diff.residuals[.velocity] = norm(v*1000-vel)
                    } else { diff.issues.append("无地固速度") }
                    // Reference defined Earth-fixed radial, along and cross axes. This is not inertial RIC.
                    if norm(ref) > 1 {
                        let radial = ref/norm(ref)
                        let omega = 7.2921150e-5
                        let inertial = vel + V(-ref.y * omega,ref.x * omega,0)
                        let projected = inertial - (inertial * radial).sum() * radial
                        if norm(projected) > 1e-6 {
                            let t = projected / norm(projected)
                            let normal = V(radial.y*t.z-radial.z*t.y,radial.z*t.x-radial.x*t.z,radial.x*t.y-radial.y*t.x)
                            diff.residuals[.inTrack] = (delta*t).sum()
                            diff.residuals[.normal] = (delta*normal).sum()
                        } else { diff.issues.append("参照速度不能确定轨道平面") }
                        diff.residuals[.radial] = (delta*radial).sum()
                        let tangent = vel - (vel*radial).sum()*radial
                        if norm(tangent) > 1e-6 {
                            let along = tangent/norm(tangent)
                            let cross = V(radial.y*along.z - radial.z*along.y,radial.z*along.x - radial.x*along.z,
                                          radial.x*along.y - radial.y*along.x)
                            diff.residuals[.along] = (delta*along).sum()
                            diff.residuals[.cross] = (delta*cross).sum()
                        }
                    }
                }
            }
            if let site, !row.fields.isEmpty {
                let observer = DutyGlobeAccess.Observer(site.point)
                let look = observer.look(at:xyz)
                let needsAngles = row.fields.keys.contains { [.roll,.pitch,.offNadir,.incidence].contains($0) }
                let g = needsAngles ? DutyImaging.geometry(track:track,target:site.point,at:row.time) : nil
                for (metric,reference) in row.fields {
                    let local: Double?
                    switch metric {
                    case .azimuth:
                        if abs(look.elevation) >= 89.999 { diff.issues.append("近天顶，方位角不稳定"); continue }
                        local = observer.azimuth(xyz)
                    case .elevation: local = look.elevation
                    case .range: local = look.rangeKM * 1000
                    case .roll: local = g?.roll
                    case .pitch: local = g?.pitch
                    case .offNadir: local = g?.offNadir
                    case .incidence: local = g?.incidence
                    default: local = nil
                    }
                    diff.apply(metric,local,metric == .roll && referenceLeftPositive ? -reference : reference)
                }
            }
            rows.append(diff)
        }
        return Result(report.title,rows,conditions:conditions,warnings:warnings,missing:rows.filter { $0.localTime == nil }.count,inputs:checks)
    }

    private static func norm(_ v: V) -> Double { sqrt((v*v).sum()) }
    struct Local {
        let window: DutyGlobeAccess.Window
        let fields: [Metric:Double]
    }

    static func imaging(_ report: Report, computed: DutyImaging.Report, track: String,
                        target: String, leftPositive: Bool, orbit: Track? = nil, samples: String? = nil) throws -> Result {
        guard report.windows else { throw Issue("请选择带起止时刻的成像窗口报告。逐时刻比较请用精度中心。") }
        guard !example(track), !example(report.object), computed.trackNames.contains(track),
              computed.targetNames.contains(target) else { throw Issue("请核对非演示轨道和本次计算的目标。") }
        let rows = computed.candidates.filter { $0.track == track && $0.target.name == target }.map { candidate in
            let geometry = candidate.best
            var fields: [Metric:Double] = [.roll:geometry.roll, .pitch:geometry.pitch, .incidence:geometry.incidence,
                .offNadir:geometry.offNadir, .range:geometry.range*1000, .elevation:90-geometry.incidence]
            fields[.coverage] = candidate.swath?.coveragePercent
            return Local(window:candidate.window, fields:fields)
        }
        var warnings = report.warnings(for:track,target:target)
        if computed.partial.contains(track) || computed.missing.contains(track) || computed.indeterminate > 0 {
            warnings.append("存在缺测或未判定窗口，需人工核对")
        }
        let l = computed.limits
        let conditions = [track+" · "+target,"成像窗口 · 在最小离轴时刻比较角度与斜距",leftPositive ? "参照左正，已转换至右正" : "参照右正",
                          "侧摆左 \(l.left)° 右 \(l.right)° · 俯仰 ±\(l.pitch)° · 太阳高度 ≥ \(l.sun)°",
                          "持续 ≥ \(l.duration) s · 稳定 \(l.settle) s"]
        let checks = report.checks(track:orbit,samples:samples,site:computed.targets.first { $0.name == target },
                                   minimum:nil,leftPositive:leftPositive,imaging:computed)
        return try align(report,local:rows,interval:computed.interval,conditions:conditions,warnings:warnings,
                         leftPositive:leftPositive,inputs:checks)
    }

    /// A pair is only scored when the overlap is unique in both directions.
    /// Split/merged windows are flagged. Never match across revolutions by row number.
    static func align(_ report: Report, local: [Local], interval: ClosedRange<Date>,
                      conditions: [String], warnings: [String], leftPositive: Bool, inputs: [InputPair] = []) throws -> Result {
        let actual = local.sorted { $0.window.start < $1.window.start }
        let reference = report.rows
        var matches = Array(repeating:[Int](),count:reference.count)
        var hits = Array(repeating:0,count:actual.count)
        var lower = 0
        for (i,r) in reference.enumerated() {
            guard let end = r.end, r.time >= interval.lowerBound.addingTimeInterval(-0.001),
                  end <= interval.upperBound.addingTimeInterval(0.001) else {
                throw Issue("第 \(r.line) 行不在完整分析时段内。请核对起止时间和 UTC。")
            }
            while lower < actual.count && actual[lower].window.end <= r.time { lower += 1 }
            var j = lower
            while j < actual.count && actual[j].window.start < end {
                if actual[j].window.end > r.time {
                    hits[j] += 1
                    matches[i].append(j)
                }
                j += 1
            }
            if i % 128 == 0 { try Task.checkCancellation() }
        }
        var diffs: [Difference] = []
        for (i,r) in reference.enumerated() {
            var d = Difference(id:i,time:r.time,referenceLine:r.line,revolution:r.revolution)
            if let end = r.end { d.referenceWindow = WindowInstants(start:r.time,peak:r.peak,end:end) }
            if let j = matches[i].first, matches[i].count == 1, hits[j] == 1, let end = r.end {
                let w = actual[j].window
                d.localTime = w.start
                d.localWindow = WindowInstants(start:w.start,peak:w.peak,end:w.end)
                d.apply(.start, w.start.timeIntervalSince(r.time), 0)
                d.apply(.stop, w.end.timeIntervalSince(end), 0)
                if let time = r.peak { d.apply(.peak, w.peak.timeIntervalSince(time),0) }
                for (m,value) in r.fields {
                    d.apply(m,actual[j].fields[m],m == .roll && leftPositive ? -value : value)
                }
                if w.clippedStart || w.clippedEnd { d.issues.append("边界截断") }
                if w.end.timeIntervalSince(w.start) < 1 { d.issues.append("临界短窗口") }
            } else {
                d.issues.append(matches[i].isEmpty ? "未匹配 · 仅参照有" : "多重重叠 · 暂不配对")
            }
            diffs.append(d)
        }
        for (i,count) in hits.enumerated() where count == 0 {
            let w = actual[i].window
            let span = WindowInstants(start:w.start,peak:w.peak,end:w.end)
            diffs.append(Difference(id:diffs.count,time:w.start,localTime:w.start,localWindow:span,issues:["未匹配 · 仅本机有"]))
        }
        return Result("逐窗对账",diffs.sorted { $0.time < $1.time },
                      conditions:conditions + [stamp(interval.lowerBound)+" — "+stamp(interval.upperBound)],
                      warnings:warnings, missing:matches.filter(\.isEmpty).count, extra:hits.filter { $0==0 }.count,inputs:inputs)
    }

    /// Compare two independently loaded ephemerides at the reference's own epochs.
    static func referenceTrack(_ track: Track) throws -> Report {
        guard track.simulation == nil, !example(track.name), !track.samples.isEmpty, track.samples.count <= maxRows else {
            throw Issue("参照轨道需包含实际历元数据，最多 40000 行。")
        }
        let rows = track.samples.enumerated().map { i,row in
            Reference(line:i+1,time:row.date,position:(row.state?.position ?? row.point.ecef)*1000,velocity:row.state.map { $0.velocity*1000 })
        }
        return Report(rows: rows, columns:["地固星历"], ignored:[], object:track.name)
    }
}

extension DutySTK.Report {
    func warnings(for satellite: String, target: String?) -> [String] {
        var notes = ignored.isEmpty ? [] : ["未参与的列：" + ignored.joined(separator:"、")]
        if let object, !DutySTKBatch.equivalent(object, satellite) {
            notes.append("参照卫星名称 \(object) 与本机不同，请复核对象标识")
        }
        if let site, let target, site.caseInsensitiveCompare(target) != .orderedSame {
            notes.append("参照站点 \(site) 与本机名称不同，请复核坐标和高度")
        }
        return notes
    }
}
