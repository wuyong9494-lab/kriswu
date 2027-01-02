import Foundation

/// Offline, explicit export only. Missing quantities remain empty.
enum DutyOrbitExchange {
    typealias Sheet = WuMindXLSXExporter.Sheet
    typealias Issue = DutySTK.Issue
    typealias Point = DutyGlobe.Point
    static func n(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format:"%.12g", locale: Locale(identifier:"en_US_POSIX"), value)
    }
    static func csv(_ sheet: Sheet) -> Data {
        func field(_ raw: String) -> String {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let formula = clean.first.map { "=+-@＝＋－＠".contains($0) } == true && Double(clean) == nil
            let value = (formula ? "'" : "") + raw
            if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
                return "\"" + value.replacingOccurrences(of:"\"", with:"\"\"") + "\""
            }
            return value
        }
        var body = "\u{feff}" + sheet.headers.map(field).joined(separator:",") + "\r\n"
        for row in sheet.rows { body += row.map(field).joined(separator:",") + "\r\n" }
        return Data(body.utf8)
    }

    static func audit(_ result: DutySTK.Result) -> [Sheet] {
        var headings = ["参考行","参考或未配对时刻 UTC","本地时刻 UTC","结论","超差项","报告圈次"]
        let metrics = result.summary.map(\.metric)
        headings += metrics.map { $0.rawValue + " Δ " + $0.unit }
        headings += DutySTK.Difference.windowHeaders
        let details = result.rows.map { r -> [String] in
            var cells = [r.referenceLine.map { String($0) } ?? "", DutySTK.stamp(r.time),
                         r.localTime.map(DutySTK.stamp) ?? "",r.status,r.outliers.map(\.rawValue).joined(separator:"、")]
            cells.append(r.revolution.map { String($0) } ?? "")
            cells += metrics.map { n(r.residuals[$0]) }
            cells += r.windowColumns
            return cells
        }
        let stats = result.summary.map { s in
            [s.metric.rawValue,s.metric.unit,n(s.metric.tolerance),String(s.count),String(s.failures),
             n(s.mean),n(s.absoluteMean),n(s.rms),n(s.p95),n(s.maximum),DutySTK.stamp(s.worst)]
        }
        var info = [["对账",result.title],["结论",result.verdict],["符号","本地减参考，位置与速度为三维差值的模"],
                    ["漏报",String(result.missing)],["多报",String(result.extra)],["需复核",String(result.flagged)]]
        info.append(["匹配 / 参考行",String(result.matched)+" / "+String(result.referenceCount)])
        info.append(["匹配率 %",n(result.matchRate.map { 100*$0 })])
        info += result.conditions.map { ["条件",$0] } + result.warnings.map { ["提示",$0] }
        return [.init(name:"逐行对账",headers:headings,rows:details),
                .init(name:"统计",headers:["指标","单位","阈值","有效","超差","均值","MAE","RMS","P95 绝对值","最大绝对值","最大偏差 UTC"],rows:stats),
                .init(name:"对账条件",headers:["项目","内容"],rows:info)]
    }

    static func imaging(_ report: DutyImaging.Report, source: String) -> [Sheet] {
        let header = ["卫星","目标","纬度°","经度°","椭球高 m","开始 UTC","结束 UTC","时长 s","参考时刻 UTC","侧摆° 右正",
                      "俯仰°","离轴°","入射°","斜距 km","太阳高度°","太阳方位°","估算 GSD m","区域覆盖 %","轨向",
                      "横向半视场°","推扫 s","焦距 mm","探元 μm","滚转偏角°","俯仰偏角°","跟踪限制 °/s","来源",
                      "星下点速度 km/s","估算幅宽 km","地形视线","太阳照射","光轴偏差°","目标在视场","光轴交点距离 km",
                      "里程 km","联合覆盖入选"]
        let selected = report.combined?.selection.map { Set($0.rows) }
        var chainage = [String:Double]()
        if let route = report.route {
            for (target,km) in zip(route.targets,route.chainage) { chainage[target.name] = km }
        }
        let rows = report.candidates.enumerated().map { index,r -> [String] in
            let p = r.target.point, g = r.best, s = r.sensor
            var cells = [r.track,r.target.name,n(p.latitude),n(p.longitude),n(1000*p.altitude)]
            cells += [DutySTK.stamp(r.window.start),DutySTK.stamp(r.window.end),n(r.duration),DutySTK.stamp(r.instant)]
            cells += [n(g.roll),n(g.pitch),n(g.offNadir),n(g.incidence),n(g.range),n(g.sunElevation),n(g.sunAzimuth)]
            cells += [n(r.groundSampleM),n(r.swath?.coveragePercent),g.direction,n(s?.halfAngle),n(s?.scanSeconds)]
            cells += [n(s?.focalMM),n(s?.pixelMicrons),n(s?.rollBias),n(s?.pitchBias),n(s?.trackingRate),source]
            cells += [n(r.groundSpeed),n(r.width),r.terrain?.visibility.rawValue ?? "",r.terrain?.sunlight.rawValue ?? ""]
            let inside = r.pointing?.inside.map { $0 ? "是" : "否" } ?? ""
            let included = selected.map { $0.contains(index) ? "是" : "否" } ?? ""
            cells += [n(r.pointing?.offset),inside,n(r.pointing?.missKM),n(chainage[r.target.name]),included]
            return cells
        }
        let gaps = report.revisits.map { r in
            [r.target.name,String(r.trackCount),String(r.windows),r.next.map(DutySTK.stamp) ?? "",
             n(r.meanSpacing),n(r.longestOutage),n(r.available)]
        }
        let l = report.limits
        var info = [["数据来源",source],["分析类型","几何机会估算，未确认实际姿态、气象或拍摄计划"],
                    ["起始 UTC",DutySTK.stamp(report.interval.lowerBound)],["截止 UTC",DutySTK.stamp(report.interval.upperBound)],
                    ["左 / 右 / 俯仰上限 °",[n(l.left),n(l.right),n(l.pitch)].joined(separator:" / ")],
                    ["最低太阳高度 °",n(l.sun)],["最短时长 s",n(l.duration)],["稳定时间 s",n(l.settle)],["最大 GSD m",n(l.maxGSD)]]
        info += [["地面高程",report.usedElevationGrid ? "本机椭球高网格插值" : "输入的 WGS84 椭球高"],
                 ["参与卫星",report.trackNames.joined(separator:"、")],["参与目标",report.targetNames.joined(separator:"、")],
                 ["缺失轨道",report.missing.joined(separator:"、")],["覆盖不完整",report.partial.joined(separator:"、")],
                 ["无法判定",String(report.indeterminate)],["区域合并覆盖 %",n(report.combined?.coveragePercent)],
                 ["重复覆盖 %",n(report.combined?.overlapPercent)]]
        if let route = report.route { info.append(["线路总长 km",n(route.kilometres)]) }
        if let pick = report.combined?.selection {
            info.append(["组合方法",pick.exact ? "离散覆盖模型下最少机会数" : "近似组合，不保证最少"])
            info.append(["入选数",String(pick.rows.count)])
            info.append(["入选覆盖 %",n(pick.percent)])
        }
        return [.init(name:"成像机会",headers:header,rows:rows),
                .init(name:"重访分析",headers:["目标","卫星数","合并窗口","下一次 UTC","平均间隔 s","最长空档 s","可用总时长 s"],rows:gaps),
                .init(name:"计算条件",headers:["项目","内容"],rows:info)]
    }

    static func states(_ track: DutyGlobe.Track, objectID: String? = nil, objectName: String? = nil, created: Date = Date()) throws -> Data {
        guard track.simulation == nil, track.samples.count >= 2 else { throw Issue("需要至少两个非演示轨道状态。") }
        let oem = objectID != nil
        func printable(_ value: String) -> Bool {
            (1...64).contains(value.count) && value.utf8.allSatisfy { (32...126).contains($0) && $0 != 61 }
                && !value.trimmingCharacters(in:.whitespaces).isEmpty
        }
        let label = objectName ?? track.name
        if let id = objectID, (!printable(id) || !printable(label)) {
            throw Issue("OEM 的卫星名称与国际标识须为 1–64 个可打印 ASCII 字符，且不含等号。也可导出地固 CSV。")
        }
        var body = oem ? "CCSDS_OEM_VERS = 2.0\nCREATION_DATE = \(DutySTK.stamp(created))\nORIGINATOR = ShiftReminder\n" :
            "Time (UTCG),x (km),y (km),z (km),vx (km/s),vy (km/s),vz (km/s)\r\n"
        let samples = track.samples
        var start = 0
        while start < samples.count {
            var end = start
            while end+1 < samples.count && samples[end].canInterpolate(to:samples[end+1]) { end += 1 }
            if let id = objectID {
                guard end > start else { throw Issue("轨道存在孤立点，无法生成有效 OEM 分段。可导出逐点 CSV。") }
                body += """

                META_START
                OBJECT_NAME = \(label)
                OBJECT_ID = \(id)
                CENTER_NAME = EARTH
                REF_FRAME = ITRF
                TIME_SYSTEM = UTC
                START_TIME = \(DutySTK.stamp(samples[start].date))
                STOP_TIME = \(DutySTK.stamp(samples[end].date))
                INTERPOLATION = HERMITE
                INTERPOLATION_DEGREE = 3
                META_STOP

                """
            }
            for i in start...end {
                let t = samples[i].date
                guard let state = track.state(at:t) else { throw Issue("缺少地固速度，无法完整导出状态。请换用含速度的轨道。") }
                let p = state.position, v = state.velocity
                let values = [p.x,p.y,p.z,v.x,v.y,v.z]
                guard values.allSatisfy(\.isFinite) else { throw Issue("状态含非有限数值。") }
                let parts = [DutySTK.stamp(t)] + values.map { String($0) }
                body += parts.joined(separator:oem ? " " : ",") + (oem ? "\n" : "\r\n")
            }
            start = end + 1
        }
        return Data(body.utf8)
    }
}

extension DutyOrbitExchange {
    /// Cut local polygons crossing the date line into two exterior rings.
    static func rings(_ points: [Point]) throws -> [[[Double]]] {
        guard let first = points.first, points.count >= 3 else { throw Issue("区域缺少有效顶点。") }
        var path = points.map { [first.longitude + ($0.longitude-first.longitude).remainder(dividingBy:360),$0.latitude] }
        if path.first == path.last { path.removeLast() }
        guard path.count >= 3, zip(path, path.dropFirst()+[path[0]]).allSatisfy({ abs($0[0]-$1[0]) < 180 }) else {
            throw Issue("暂不支持围绕极点的多边形导出。")
        }
        func clip(_ bound: Double, _ lower: Bool) -> [[Double]] {
            var out = [[Double]]()
            var a = path.last!
            for b in path {
                let inside = lower ? b[0] <= bound : b[0] >= bound
                if inside != (lower ? a[0] <= bound : a[0] >= bound) {
                    out.append([bound,a[1]+(bound-a[0])/(b[0]-a[0])*(b[1]-a[1])])
                }
                if inside { out.append(b) }
                a = b
            }
            return out
        }
        var parts = [path]
        if path.contains(where: { $0[0] > 180 }) {
            parts = [clip(180,true),clip(180,false).map { [$0[0]-360,$0[1]] }]
        } else if path.contains(where: { $0[0] < -180 }) {
            parts = [clip(-180,false),clip(-180,true).map { [$0[0]+360,$0[1]] }]
        }
        let result = parts.compactMap { part -> [[Double]]? in
            guard part.count >= 3 else { return nil }
            var ring = part + [part[0]]
            var area = 0.0
            for (a,b) in zip(ring,ring.dropFirst()) { area += a[0]*b[1]-b[0]*a[1] }
            guard abs(area) > 1e-16 else { return nil }
            if area < 0 { ring.reverse() }
            return ring
        }
        guard !result.isEmpty else { throw Issue("多边形面积为零，无法导出。") }
        return result
    }

    static func map(_ report: DutyImaging.Report, source: String, format: String) throws -> Data {
        func xml(_ s: String) -> String {
            s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        }
        var features = [[String:Any]]()
        var kml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>几何估算 · \(xml(source))</name>
        <Style id="window"><LineStyle><color>fff1a435</color><width>2</width></LineStyle><PolyStyle><color>442deebb</color></PolyStyle></Style>
        """
        func add(_ name: String, _ points: [Point], _ row: DutyImaging.Candidate? = nil) throws {
            var props = ["name":name,"source":source,"type":"几何估算"]
            var geometry = [String:Any]()
            var shape = "", time = ""
            if let row {
                let start = DutySTK.stamp(row.swath?.start ?? row.window.start)
                let stop = DutySTK.stamp(row.swath?.end ?? row.window.end)
                props.merge(["start":start,"stop":stop,"rollDegRightPositive":n(row.best.roll),"opportunityUTC":DutySTK.stamp(row.instant)]) { a,_ in a }
                time = start == stop ? "<TimeStamp><when>\(start)</when></TimeStamp>" :
                    "<TimeSpan><begin>\(start)</begin><end>\(stop)</end></TimeSpan>"
            }
            if points.count == 1 {
                let p = points[0]
                geometry = ["type":"Point","coordinates":[p.longitude,p.latitude,p.altitude*1000]]
                shape = "<Point><coordinates>\(n(p.longitude)),\(n(p.latitude))</coordinates></Point>"
            } else {
                let polygons = try rings(points)
                geometry = ["type":"MultiPolygon","coordinates":polygons.map { [$0] }]
                let parts = polygons.map { ring -> String in
                    let coords = ring.map { n($0[0])+","+n($0[1]) }.joined(separator:" ")
                    return "<Polygon><outerBoundaryIs><LinearRing><coordinates>\(coords)</coordinates></LinearRing></outerBoundaryIs></Polygon>"
                }
                shape = "<MultiGeometry>" + parts.joined() + "</MultiGeometry>"
            }
            if format == "geojson" {
                features.append(["type":"Feature","geometry":geometry,"properties":props])
            } else {
                kml += "<Placemark><name>\(xml(name))</name>\(time)<styleUrl>#window</styleUrl>\(shape)</Placemark>\n"
            }
        }
        if let region = report.region { try add(region.center.name,region.vertices) }
        if let route = report.route {
            for (site, km) in zip(route.targets,route.chainage) { try add("线路 · " + n(km) + " km",[site.point]) }
        }
        for r in report.candidates {
            try Task.checkCancellation()
            let title = r.track + " · " + r.target.name + " · " + r.best.rollText
            try add(title,r.swath?.boundary ?? [r.target.point],r)
        }
        if format == "geojson" {
            return try JSONSerialization.data(withJSONObject:["type":"FeatureCollection","features":features],options:[.sortedKeys])
        }
        let data = Data((kml + "</Document></kml>").utf8)
        return format == "kmz" ? WuMindPPTXExporter.storedZIP([("doc.kml",data)]) : data
    }
}
