import Foundation

/// Offline reconciliation. Names are matched only from the report itself;
/// a file name, row order or approximate substring is never an identifier.
enum DutySTKBatch {
    typealias S = DutySTK
    typealias Issue = DutySTK.Issue
    static let fileCount = 64
    static let bytesLimit = 16 * 1024 * 1024
    static let groupLimit = 256

    struct Scope: Sendable {
        let tracks: [DutyGlobe.Track]
        let sites: [DutyGlobe.Station]
        var imaging: DutyImaging.Report?
        var names: [String] { imaging?.trackNames ?? tracks.map(\.name) }
        var locations: [String] { (imaging?.targets ?? sites).map(\.name) }
        var needsInterval: Bool { imaging == nil }
    }
    struct Input: Identifiable, Sendable {
        let id: Int
        let filename: String
        let report: S.Report
        var track: String?
        var site: String?
        var leftPositive = false
        var resolved: Bool { track != nil && (!report.needsSite || site != nil) }
        var identifier: String { [report.object, report.site].compactMap { $0 }.joined(separator:"  /  ") }
    }
    struct Context: Sendable {
        var interval: ClosedRange<Date>?
        var elevation = 0.0
    }
    struct Entry: Identifiable, Sendable {
        let id: Int
        let filename: String
        let name: String
        let site: String?
        let title: String
        var epoch: Date?
        var result: S.Result?
        var failure: String?
        var status: String { result?.verdict ?? "未计算" }
    }
    struct Output: Identifiable, Sendable {
        let id = UUID()
        let entries: [Entry]
        var successes: Int { entries.filter { $0.result?.withinLimits == true }.count }
        var skipped: Int { entries.filter { $0.result == nil }.count }
        var rows: Int { entries.reduce(0) { $0 + ($1.result?.rows.count ?? 0) } }
        var matched: Int { entries.reduce(0) { $0+($1.result?.matched ?? 0) } }
        var referenceCount: Int { entries.reduce(0) { $0+($1.result?.referenceCount ?? 0) } }
        var missing: Int { entries.reduce(0) { $0+($1.result?.missing ?? 0) } }
        var extra: Int { entries.reduce(0) { $0+($1.result?.extra ?? 0) } }
        var inconsistent: Int { entries.filter { $0.result?.differences.isEmpty == false }.count }
        var matchRate: Double? { referenceCount > 0 ? Double(matched)/Double(referenceCount) : nil }
        var valid: Bool { !entries.isEmpty && successes == entries.count }
        var worst: Entry? {
            entries.filter { $0.result?.summary.isEmpty == false && $0.result?.differences.isEmpty == true }.max { score($0) < score($1) }
        }
        private func score(_ entry: Entry) -> Double {
            entry.result?.summary.map { $0.maximum / $0.metric.tolerance }.max() ?? 0
        }
    }

    static func catalogID(_ name: String) -> String? {
        var key = name.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        if let r = key.range(of:" · ",options:.backwards) { key = String(key[r.upperBound...]) }
        if key.hasPrefix("NORAD ") { key = String(key.dropFirst(6)) }
        if (1...9).contains(key.count), key.utf8.allSatisfy({ (48...57).contains($0) }),
           let value = Int(key), value > 0 { return String(format:"%05d",value) }
        if key.count == 5, let first = key.first, "ABCDEFGHJKLMNPQRSTUVWXYZ".contains(first),
           key.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) { return key }
        return nil
    }
    /// TLE Alpha-5 encodes the first two decimal digits, omitting I and O.
    /// Keep source IDs unchanged for display and only normalize comparison keys.
    static func decimalID(_ raw: String) -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        if raw.count == 5, let first = raw.first, let code = alphabet.firstIndex(of:first),
           raw.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) {
            return String(code + 10) + raw.dropFirst()
        }
        return raw
    }

    static func equivalent(_ a: String,_ b: String) -> Bool {
        if a.caseInsensitiveCompare(b) == .orderedSame { return true }
        let left = catalogID(a), right = catalogID(b)
        if let left, let right { return decimalID(left) == decimalID(right) }
        if let base = b.range(of:" · ",options:.backwards), right != nil {
            return String(b[..<base.lowerBound]).caseInsensitiveCompare(a) == .orderedSame
        }
        return false
    }
    private static func unique(_ value: String?, options: [String], satellite: Bool) -> String? {
        guard let value else { return nil }
        let valid = options.filter { satellite ? equivalent(value,$0) : value.caseInsensitiveCompare($0) == .orderedSame }
        return valid.count == 1 ? valid.first : nil
    }
    static func read(_ files: [(String,Data)], scope: Scope) throws -> [Input] {
        guard (1...fileCount).contains(files.count), files.reduce(0, { $0 + $1.1.count }) <= bytesLimit else {
            throw Issue("一次最多 64 个文件，合计不超过 16 MB。")
        }
        let names = scope.names, locations = scope.locations
        var items = [Input](), count = 0
        for (name,bytes) in files {
            try Task.checkCancellation()
            let reports: [S.Report]
            do { reports = try S.grouped(bytes) }
            catch is CancellationError { throw CancellationError() }
            catch { throw Issue("「" + name + "」" + error.localizedDescription) }
            for report in reports {
                count += report.rows.count
                guard items.count < groupLimit, count <= S.maxRows else {
                    throw Issue("批次超过 256 组或 40000 行，请拆分报告。")
                }
                let star = unique(report.object,options:names,satellite:true)
                let ground = report.needsSite ? unique(report.site,options:locations,satellite:false) : nil
                items.append(.init(id:items.count,filename:name,report:report,track:star,site:ground))
            }
        }
        return items
    }

    static func execute(_ inputs: [Input], scope: Scope, context: Context,
                        fingerprint: ((DutyGlobe.Track) throws -> String)? = nil) throws -> Output {
        guard !inputs.isEmpty, inputs.count <= groupLimit else { throw Issue("请先载入有效的报告。") }
        // Bound slow access solves, independent of the number of samples in a file.
        let windowCount = inputs.filter { $0.report.windows && $0.resolved }.count
        if scope.imaging == nil && windowCount > 0 {
            guard let interval = context.interval, interval.upperBound > interval.lowerBound,
                  (0...90).contains(context.elevation) else { throw Issue("请核对场景区间与最低仰角。") }
            guard interval.upperBound.timeIntervalSince(interval.lowerBound) * Double(windowCount) <= 86400*256 else {
                throw Issue("单批可计算 256 个卫星与站点组合日，请按日期分批。")
            }
        }
        var fingerprints = [String:String]()
        var entries = [Entry](), rows = 0
        for input in inputs {
            try Task.checkCancellation()
            let report = input.report
            var item = Entry(id:input.id,filename:input.filename,name:input.track ?? report.object ?? "未指定卫星",
                             site:input.site ?? report.site,title:report.title)
            do {
                guard input.resolved, let name = input.track else { throw Issue("卫星或目标未唯一匹配") }
                let tracks = scope.tracks.filter { $0.name == name }
                guard tracks.count <= 1 else { throw Issue("本机轨道标识不唯一") }
                let orbit = tracks.first
                if let orbit {
                    guard orbit.simulation == nil, !S.example(name) else { throw Issue("模拟轨道无法用于精度验收") }
                    if fingerprints[name] == nil { fingerprints[name] = try fingerprint?(orbit) }
                    item.epoch = orbit.precision?.epoch
                }
                if let imaging = scope.imaging {
                    guard let target = input.site else { throw Issue("成像窗口缺少目标") }
                    item.result = try S.imaging(report,computed:imaging,track:name,target:target,leftPositive:input.leftPositive,
                                                orbit:orbit,samples:fingerprints[name])
                } else {
                    guard let track = orbit else { throw Issue("缺少本机轨道") }
                    let sites = scope.sites.filter { $0.name == input.site }
                    guard !report.needsSite || sites.count == 1 else { throw Issue("本机站点标识不唯一") }
                    item.result = try S.compare(report,track:track,site:report.needsSite ? sites.first : nil,
                                                interval:context.interval,minimum:context.elevation,referenceLeftPositive:input.leftPositive,
                                                samples:fingerprints[name])
                }
            } catch is CancellationError { throw CancellationError() }
            catch { item.failure = error.localizedDescription }
            rows += item.result?.rows.count ?? 0
            guard rows <= 80000 else { throw Issue("窗口明细超出 80000 行，请按日期拆分核对。") }
            entries.append(item)
        }
        return Output(entries:entries)
    }
    static func sheets(_ output: Output, details: Bool) -> [DutyOrbitExchange.Sheet] {
        var summary = [[String]](), stats = [[String]](), records = [[String]]()
        let metrics = S.Metric.allCases.filter { m in output.entries.contains { $0.result?.summary.contains { $0.metric == m } == true } }
        let idCols = ["组号","文件","卫星","目标","报告"]
        let number = DutyOrbitExchange.n
        for entry in output.entries {
            let meta = [String(entry.id+1),entry.filename,entry.name,entry.site ?? "",entry.title]
            guard let result = entry.result else {
                summary.append(meta+[entry.status,"","","","","",entry.failure ?? "","","","",""])
                continue
            }
            let counts = [String(result.rows.count),String(result.missing),String(result.extra),String(result.failed),String(result.flagged)]
            let checks = [result.warnings.joined(separator:" / "),result.conditions.joined(separator:" / ")]
            let matches = [String(result.matched),String(result.referenceCount),number(result.matchRate.map { 100*$0 })]
            summary.append(meta+[result.verdict]+counts+checks+matches)
            for s in result.summary {
                let identity = [s.metric.rawValue,s.metric.unit,number(s.metric.tolerance),String(s.count),String(s.failures)]
                let values = [number(s.mean),number(s.absoluteMean),number(s.rms),number(s.p95),number(s.maximum),S.stamp(s.worst)]
                stats.append(meta + identity + values)
            }
            guard details else { continue }
            for row in result.rows {
                let timing = [row.referenceLine.map(String.init) ?? "",row.revolution.map(String.init) ?? "",
                              S.stamp(row.time),row.localTime.map(S.stamp) ?? "",row.status]
                let residuals = metrics.map { number(row.residuals[$0]) }
                records.append(meta + timing + residuals + row.windowColumns)
            }
        }
        var sheets: [DutyOrbitExchange.Sheet] = [
            .init(name:"批次总览",headers:idCols+["结论","行数","漏报","多报","超差","待核","提示","条件","已匹配","参考行数","匹配率 %"],rows:summary),
            .init(name:"误差统计",headers:idCols+["指标","单位","阈值","有效","超差","均值","MAE","RMS","P95","最大绝对值","最差 UTC"],rows:stats)]
        if details {
            let head = idCols+["参考行","报告圈次","参考或未配对 UTC","本机 UTC","状态"]+metrics.map { $0.rawValue+" Δ "+$0.unit }
            sheets.append(.init(name:"逐行偏差",headers:head + S.Difference.windowHeaders,rows:records))
        }
        return sheets
    }
}
