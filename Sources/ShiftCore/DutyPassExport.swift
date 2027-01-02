import Foundation

extension DutyPassAnalysis.Output {
    typealias Sheet = DutyOrbitExchange.Sheet

    static func catalog(_ track: DutyGlobe.Track) -> String? {
        // A user-supplied numeric CSV name is not necessarily a NORAD identifier.
        guard track.precision?.method.contains("SGP4") == true || track.name.uppercased().hasPrefix("NORAD ") else { return nil }
        return DutySTKBatch.catalogID(track.name)
    }

    func sheets() throws -> [Sheet] {
        guard !isExample else { throw DutySTK.Issue("演示轨道不可导出。") }
        let n = DutyOrbitExchange.n
        let utc = DutySTK.stamp
        let headers = ["卫星","NORAD","地面位置","纬度°","经度°","椭球高 m","开始 UTC","最高点 UTC","结束 UTC","持续 s",
                       "最大仰角°","最高点斜距 km","最近时刻 UTC","最近斜距 km","起点方位°","终点方位°",
                       "最高点方向","起点截断","终点截断","最低仰角°","轨道来源","星历历元 UTC","查询开始 UTC","查询结束 UTC"]
        let map = Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, $0) })
        let start = utc(interval.lowerBound), end = utc(interval.upperBound)
        let rows = try report.windows.map { w -> [String] in
            try Task.checkCancellation()
            let p = w.station.point, g = geometry[w.id], track = map[w.track]
            var row = [w.track, track.flatMap(Self.catalog) ?? "", w.station.name, n(p.latitude), n(p.longitude), n(p.altitude * 1000)]
            row += [utc(w.start), utc(w.peak), utc(w.end), n(w.end.timeIntervalSince(w.start)), n(w.elevation), n(w.rangeKM)]
            row += [g.map { utc($0.closest) } ?? "", n(g?.minimumKM), n(g?.entryAzimuth), n(g?.exitAzimuth), g?.direction ?? ""]
            row += [w.clippedStart ? "是" : "否", w.clippedEnd ? "是" : "否", n(minimum), source,
                    track?.precision?.epoch.map(utc) ?? "", start, end]
            return row
        }
        let conditions = [
            ["来源", source], ["开始 UTC", start], ["结束 UTC", end], ["最低仰角°", n(minimum)],
            ["模型", "WGS84 几何视线，不含地形、大气折射、天线限制和任务安排"],
            ["方位角", "自真北顺时针，天顶或地极无定义。截断时为已知边界方向"],
            ["可见并集 s", n(summary.covered)], ["同时可见至少两组 s", n(summary.simultaneous)],
            ["最大同时可见组合数", String(summary.maximumCount)],
            ["无连续星历", report.unavailable.joined(separator: "、")],
            ["仅部分时段", report.partial.joined(separator: "、")]
        ]
        let orbitRows = tracks.map { t in
            [t.name, Self.catalog(t) ?? "", t.precisionLabel, t.precision?.epoch.map(utc) ?? "",
             t.precision?.frame ?? "", t.precision?.method ?? "", t.precision?.earthOrientation ?? ""]
        }
        let siteRows = sites.map { s in [s.name, n(s.point.latitude), n(s.point.longitude), n(s.point.altitude * 1000)] }
        return [
            Sheet(name: "过境窗口", headers: headers, rows: rows),
            Sheet(name: "卫星", headers: ["名称","NORAD","来源","历元 UTC","参考系","算法","地球定向"], rows: orbitRows),
            Sheet(name: "站点", headers: ["名称","纬度°","经度°","椭球高 m"], rows: siteRows),
            Sheet(name: "计算条件", headers: ["项目","内容"], rows: conditions)
        ]
    }

    /// Time-enabled station markers only. A geometric pass provides no sensor footprint.
    func kml() throws -> Data {
        guard !isExample else { throw DutySTK.Issue("演示轨道不可导出。") }
        let utc = DutySTK.stamp
        let n = DutyOrbitExchange.n
        func xml(_ value: String) -> String {
            value.unicodeScalars.filter { $0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff }
                .map(String.init).joined().replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>过境站点 · \(xml(source))</name>
        <description>WGS84 几何可见 · 最低仰角 \(n(minimum))° · \(utc(interval.lowerBound)) 至 \(utc(interval.upperBound))</description>
        """
        let epochs = Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, $0.precision?.epoch.map(utc) ?? "未知") })
        for w in report.windows {
            try Task.checkCancellation()
            let p = w.station.point, clipped = w.clippedStart || w.clippedEnd
            out += """
            <Placemark><name>\(xml(w.track)) · \(xml(w.station.name))</name>
            <description>最高仰角 \(n(w.elevation))° · 历元 \(epochs[w.track] ?? "未知") · 椭球高 \(n(p.altitude * 1000)) m\(clipped ? " · 窗口截断" : "")</description>
            <TimeSpan><begin>\(utc(w.start))</begin><end>\(utc(w.end))</end></TimeSpan>
            <Point><coordinates>\(n(p.longitude)),\(n(p.latitude))</coordinates></Point></Placemark>
            """
        }
        out += "</Document></kml>"
        return Data(out.utf8)
    }
}
