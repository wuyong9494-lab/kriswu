import Foundation

extension DutyRevisit {
    struct Removal: Sendable {
        let satellite: String
        let before, after: Double
        let dense: Bool
        var loss: Double { before - after }
    }

    /// Reintegrate every remaining projected scene on demand. Initial acquisition
    /// order or isolated single-satellite area would overstate the loss.
    static func remove(_ satellite: String, from report: DutyImaging.Report) throws -> Removal {
        try Task.checkCancellation()
        guard let region = report.region, let coverage = report.combined, coverage.trackNames.contains(satellite) else {
            throw Issue("该卫星没有可复算的区域投影。")
        }
        var rows = coverage.indices.compactMap { index -> DutyImaging.Candidate? in
            let scene = report.candidates[index]
            return scene.track == satellite ? nil : scene
        }
        let remaining = try DutyImagingCoverage.analyze(region:region, rows:&rows)
        guard rows.isEmpty || remaining != nil else { throw Issue("剩余投影未能合并，请检查本次区域。") }
        return Removal(satellite:satellite,before:coverage.coveragePercent,after:remaining?.coveragePercent ?? 0,
                       dense:coverage.highDensity || remaining?.highDensity == true)
    }

    static func sheets(_ result: Result, report: DutyImaging.Report, source: String,
                       removed: Removal? = nil) -> [DutyOrbitExchange.Sheet] {
        let n = DutyOrbitExchange.n
        let stamp = DutySTK.stamp
        var daily = [[String]](), gaps = [[String]](), members = [[String]](), cells = [[String]]()
        let scope = result.incomplete ? "星历或几何不完整，仅已知窗口" : "几何估算"
        for site in result.sites {
            for day in site.days {
                daily.append([site.id,String(stamp(day.id).prefix(10)),String(day.passes),String(day.candidates),scope])
            }
            for gap in site.timeline.gaps {
                gaps.append([site.id,stamp(gap.lowerBound),stamp(gap.upperBound),
                             n(gap.upperBound.timeIntervalSince(gap.lowerBound)),scope])
            }
            for change in site.changes {
                members.append([site.id,change.id,String(change.candidates),n(change.lostSeconds),
                                n(site.timeline.maxWait),n(change.waitWithout),scope])
            }
        }
        for grid in [result.geometric,result.projected].compactMap({ $0 }) {
            for cell in grid.cells {
                let t = cell.timeline
                let mode = grid.projected ? "视场投影·景中心时刻" : "地平线可见"
                var row = [mode,n(cell.location.latitude),n(cell.location.longitude),n(cell.location.altitude*1000)]
                row += [String(t.visits.count),n(t.meanPeriod),n(t.minPeriod),n(t.maxWait)]
                row += [cell.tracks.sorted().joined(separator:"、"),scope]
                cells.append(row)
            }
        }
        let summary = report.revisits.map { site -> [String] in
            let match = result.sites.first { $0.id == site.id }
            var row = [site.id,String(site.trackCount),String(site.windows),n(site.meanSpacing)]
            row += [n(match?.timeline.minPeriod),n(site.longestOutage),n(site.available),scope]
            return row
        }
        var sheets: [DutyOrbitExchange.Sheet] = [
            .init(name:"重访",headers:["目标","卫星数","合并窗口","平均间隔 s","最短间隔 s","最长等待 s","累计 s","范围"],rows:summary),
            .init(name:"每日",headers:["目标","UTC 日期","地平线过境次数","几何机会次数","范围"],rows:daily),
            .init(name:"逐星移除",headers:["目标","卫星","机会数","独占时长 s","原最长等待 s","移除后最长等待 s","范围"],rows:members),
            .init(name:"空档",headers:["目标","起始 UTC","截止 UTC","时长 s","范围"],rows:gaps)
        ]
        if !cells.isEmpty {
            sheets.append(.init(name:"区域采样",headers:["口径","纬度 °","经度 °","椭球高 m","合并次数","平均间隔 s",
                                                         "最短间隔 s","最长等待 s","卫星","范围"],rows:cells))
        }
        if let removed {
            sheets.append(.init(name:"区域移除复算",headers:["卫星","移除前 %","移除后 %","损失百分点","积分"],
                rows:[[removed.satellite,n(removed.before),n(removed.after),n(removed.loss),removed.dense ? "分层估计" : "边界积分"]]))
        }
        var info = [["来源",source],["开始 UTC",stamp(report.interval.lowerBound)],["结束 UTC",stamp(report.interval.upperBound)],
                    ["卫星",report.trackNames.joined(separator:"、")],["缺少星历",result.missing.joined(separator:"、")],
                    ["部分覆盖",result.partial.joined(separator:"、")],["无法判定过境",String(result.unverified)],
                    ["左摆上限 °",n(report.limits.left)],["右摆上限 °",n(report.limits.right)],["俯仰上限 °",n(report.limits.pitch)],
                    ["太阳高度下限 °",n(report.limits.sun)],["最小持续 s",n(report.limits.duration)],
                    ["稳定时间 s",n(report.limits.settle)],["最大 GSD m",n(report.limits.maxGSD)],
                    ["口径","按 UTC 开始日分组，重访按合并起点差，等待包含查询两端及星历缺口。未确认实际拍摄。"]]
        if report.region != nil {
            info += [["视场投影数",String(report.combined?.scenes ?? 0)],["区域候选数",String(report.candidates.count)],
                     ["注意","地平线可见按仰角 ≥ 0°，投影仅含可估算的景，使用景中心时刻。网格不代表精确覆盖面积。"]]
        }
        sheets.append(.init(name:"计算条件",headers:["项目","值"],rows:info))
        return sheets
    }
}
