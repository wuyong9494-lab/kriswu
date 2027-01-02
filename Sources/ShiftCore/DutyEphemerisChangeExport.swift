import Foundation

extension DutyEphemerisChange {
    typealias Sheet = DutyOrbitExchange.Sheet

    /// A per-satellite time series. Keep each file bounded to 1,441 data points.
    static func samples(_ row:Change) -> Sheet {
        let n = DutyOrbitExchange.n
        let utc = DutySTK.stamp
        let prefix = [row.id,row.old.map { utc($0.epoch) } ?? "",row.new.map { utc($0.epoch) } ?? ""]
        let lines = row.samples.map { point in
            prefix+[utc(point.date),n(point.radial),n(point.along),n(point.normal),n(point.distance)]
        }
        return Sheet(name:"位置差",headers:["NORAD","A 历元 UTC","B 历元 UTC","采样 UTC",
                                         "B-A 径向 m","B-A 沿轨 m","B-A 法向 m","距离 m"],rows:lines)
    }

    /// Preserve each member of a split/merge with a common group number.
    /// Missing or clipped deltas are blank. Never coerce them to zero.
    static func sheets(_ report:Report) throws -> [Sheet] {
        let n = workbookNumber
        let utc = DutySTK.stamp
        var info = [["目录 A",report.reference],["目录 B",report.candidate],
                    ["A 未读入",String(report.rejectedA)],["B 未读入",String(report.rejectedB)],
                    ["开始 UTC",utc(report.range.lowerBound)],["结束 UTC",utc(report.range.upperBound)],
                    ["模型","SGP4 · TEME · 60 s 采样 · RTN 取 A 的径向、沿轨与法向"],
                    ["差值","B 减 A · 星历间差异，不能代表真实误差"],
                    ["窗口配对","同星同目标，重叠优先。无重叠时按唯一相近峰值 ≤ 120 s 配对，需复核。"],
                    ["窗口坐标转换",report.earth]]
        if let o = report.observation {
            let p = o.site.point
            info += [["目标",o.site.name],["纬度 °",n(p.latitude)],["经度 °",n(p.longitude)],
                     ["WGS84 椭球高 m",n(p.altitude*1000)],["过境最低仰角 °",n(o.minimum)]]
            if let l = o.imaging {
                info += [["成像","按几何地平线，不校验地形、姿态计划与实际载荷。"],
                         ["左摆上限 °",n(l.left)],["右摆上限 °",n(l.right)],["俯仰上限 °",n(l.pitch)],["太阳最低高度 °",n(l.sun)]]
            }
        }
        var summary = [[String]](), windows = [[String]]()
        for sat in report.rows {
            try Task.checkCancellation()
            let peak = sat.maximum
            var line = [sat.id,sat.name,sat.status.rawValue,sat.note ?? ""]
            for entry in [sat.old,sat.new] {
                line += [entry?.name ?? "",entry?.internationalID ?? "",entry?.format ?? "",
                         entry.map { utc($0.epoch) } ?? ""]
            }
            line += [n(sat.rms),n(peak?.distance),peak.map { utc($0.date) } ?? "",
                     n(peak?.radial),n(peak?.along),n(peak?.normal)]
            let fields = [("过境",sat.access),("成像",sat.imaging)]
            for (type,events) in fields {
                line.append(events.map { String($0.count) } ?? "")
                guard let events else { continue }
                for event in events {
                    let heading = [sat.id,type,String(event.id+1),event.kind.rawValue,event.nearbyOnly ? "是" : "否"]
                    let deltas = [n(event.startDelta),n(event.peakDelta),n(event.endDelta),n(event.rollDelta)]
                    for (tag,list) in [("A",event.old),("B",event.new)] {
                        for w in list {
                            guard windows.count < 25_000 else { throw Issue("窗口明细超过 25,000 行，请缩短时段或分批导出。") }
                            let record = [tag,utc(w.start),utc(w.peak),utc(w.end),n(w.roll),
                                          w.clippedStart ? "是" : "否",w.clippedEnd ? "是" : "否"]
                            windows.append(heading+record+deltas)
                        }
                    }
                }
            }
            line += [n(sat.accessShift),n(sat.imagingShift),n(sat.rollShift)]
            summary.append(line)
        }
        let fields = ["NORAD","名称","状态","备注","A 原名","A 国际编号","A 格式","A 历元 UTC",
                      "B 原名","B 国际编号","B 格式","B 历元 UTC","距离 RMS m","采样最大距离 m","最大值 UTC",
                      "该时刻径向 m","该时刻沿轨 m","该时刻法向 m","过境组数","成像组数",
                      "过境峰值最大偏移 s","成像中心最大偏移 s","侧摆最大偏移 °"]
        let headings = ["NORAD","类别","组号","变化","仅按近邻","目录","进入 UTC","峰值或中心 UTC","离开 UTC",
                        "侧摆 ° 右正","左截断","右截断","组进入差 s","组峰值或中心差 s","组离开差 s","组侧摆差 °"]
        info.append(["逐星最大偏移","按绝对值取最大，保留 B 减 A 的正负。仅统计完整且重叠的一一配对，缺项留空。"])
        return [Sheet(name:"逐星对比",headers:fields,rows:summary),Sheet(name:"窗口变化",headers:headings,rows:windows),
                Sheet(name:"条件与来源",headers:["项目","内容"],rows:info)]
    }

    /// The shared workbook writer recognises only plain decimal cells.
    /// Expand exponents on numerical fields only, leaving labels untouched.
    static func workbookNumber(_ value:Double?) -> String {
        let raw = DutyOrbitExchange.n(value)
        guard let i = raw.firstIndex(where:{ $0 == "e" || $0 == "E" }),
              let exponent = Int(raw[raw.index(after:i)...]) else { return raw }
        let sign = raw.hasPrefix("-") ? "-" : ""
        let digits = raw[..<i].filter { $0.isNumber }
        let split = exponent + 1
        if split <= 0 { return sign + "0." + String(repeating:"0",count:-split) + digits }
        if split >= digits.count { return sign + digits + String(repeating:"0",count:split-digits.count) }
        return sign + String(digits.prefix(split)) + "." + String(digits.dropFirst(split))
    }
}
