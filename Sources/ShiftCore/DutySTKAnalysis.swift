import Foundation

extension DutySTK {
    struct Trace: Sendable {
        struct Point: Identifiable, Sendable {
            let id: Int
            let time: Date
            let value: Double
        }
        struct Bucket: Identifiable, Sendable {
            let id: Int
            let title: String
            let count, failures: Int
            let rms, peak: Double
            let at: Date
        }
        let metric: Metric
        let buckets: [Bucket]
        let samples: [Point]
        let bounds: ClosedRange<Date>?
        let referenceEpoch: Date?
        let byOrbit: Bool
        let worst: Point?
        let hints: [String]
        init(result: Result, metric: Metric, epoch: Date?) {
            self.metric = metric
            referenceEpoch = epoch
            let first = result.rows.first?.time ?? Date(timeIntervalSince1970:0)
            let base = epoch ?? first
            let revolutions = result.rows.contains { $0.revolution != nil }
            byOrbit = revolutions
            var groups: [Int:[Point]] = [:], points = [Point]()
            for (index,row) in result.rows.enumerated() {
                guard let value = row.residuals[metric] else { continue }
                let p = Point(id:index,time:row.time,value:value)
                points.append(p)
                let offset = Int(floor(row.time.timeIntervalSince(base)/3600))
                let key = revolutions ? (row.revolution ?? -1) : offset
                groups[key,default:[]].append(p)
            }
            buckets = groups.keys.sorted().compactMap { key in
                guard let values = groups[key], let peak = values.max(by:{ abs($0.value) < abs($1.value) }) else { return nil }
                let rms = sqrt(values.reduce(0.0) { $0 + $1.value*$1.value }/Double(values.count))
                let failures = values.filter { abs($0.value) > metric.tolerance+1e-9 }.count
                let label = revolutions ? (key < 0 ? "圈次未提供" : "圈次 \(key)") : "\(key) 至 \(key+1) h"
                return Bucket(id:key,title:label,count:values.count,failures:failures,rms:rms,peak:abs(peak.value),at:peak.time)
            }
            if let lo = points.first, let hi = points.last { bounds = lo.time...hi.time } else { bounds = nil }
            worst = points.max(by:{ abs($0.value)<abs($1.value) })
            // Keep both extremes of each bin, including a single-sample spike.
            if points.count <= 600 { samples = points }
            else {
                let strideSize = (points.count+299)/300
                var sampled = [Point]()
                for start in stride(from:0,to:points.count,by:strideSize) {
                    let slice = points[start..<min(start+strideSize,points.count)]
                    if let lo = slice.min(by:{ $0.value < $1.value }), let hi = slice.max(by:{ $0.value < $1.value }) {
                        sampled.append(lo.id < hi.id ? lo : hi)
                        if hi.id != lo.id { sampled.append(lo.id < hi.id ? hi : lo) }
                    }
                }
                samples = sampled
            }
            var advice = [String]()
            if result.missing + result.extra > 0 { advice.append("优先核对起止时刻、站点椭球高、可见门限与星历缺口。") }
            if let stats = result.summary.first(where:{ $0.metric == metric }), stats.failures > 0 {
                if stats.count >= 3 && stats.rms > 0 && abs(stats.mean) > stats.rms*0.97 &&
                    ![.position,.velocity].contains(metric) {
                    advice.append("偏差以同向偏移为主，可先检查单位、时间基准和固定偏置。")
                }
                switch metric {
                case .roll,.pitch,.offNadir,.incidence: advice.append("核对右摆正向、指向参考轴、旋转顺序和实际安装偏角。")
                case .position,.velocity,.x,.y,.z,.inTrack,.normal,.radial,.along,.cross:
                    advice.append("检查 Fixed 地固系、EOP、初值历元和传播模型。沿迹偏差增长时也请检查外力与机动。")
                case .azimuth,.elevation,.range,.start,.stop,.peak: advice.append("检查折射、遮挡、最低仰角以及目标与卫星的观察方向。")
                case .coverage: advice.append("检查视场、区域边界、参考高程和曝光时间。")
                }
            }
            hints = advice
        }
    }
}

extension DutySTKBatch {
    /// Deliberately no imported names, report rows, coordinates, track states or file paths.
    struct History: Codable, Identifiable, Sendable {
        struct Statistic: Codable, Sendable {
            let name: String
            let count, failed: Int
            let rms, peak: Double
        }
        let id: UUID
        let created: Date
        let version: String
        let total, passed, skipped, missing, extra: Int
        let matched, referenceCount, inconsistent: Int?
        let catalogIDs: [String]
        let metrics: [Statistic]
        private let objects: [History]?
        func forObject(_ key: String) -> History? {
            objects?.first { row in row.catalogIDs.contains { equivalent($0,key) } }
        }
        init(_ output: Output, version: String, date: Date = Date(), includeObjects: Bool = true) {
            id = output.id
            created = date
            self.version = version
            total = output.entries.count
            passed = output.successes
            skipped = output.skipped
            missing = output.missing
            extra = output.extra
            referenceCount = output.referenceCount
            matched = output.matched
            inconsistent = output.inconsistent
            let matches = output.entries.compactMap { e in e.result != nil ? catalogID(e.name) : nil }
            catalogIDs = Array(Set(matches)).sorted()
            if includeObjects {
                let resolved = output.entries.filter { $0.result != nil && catalogID($0.name) != nil }
                let groups = Dictionary(grouping:resolved) { decimalID(catalogID($0.name) ?? "") }
                objects = groups.keys.sorted().map { key in
                    History(Output(entries:groups[key] ?? []),version:version,date:date,includeObjects:false)
                }
            } else { objects = nil }
            // Do not import a known scenario mismatch into aggregate error statistics.
            let comparable = output.entries.compactMap(\.result).filter { $0.differences.isEmpty }
            let grouped = Dictionary(grouping:comparable.flatMap(\.summary),by:\.metric)
            metrics = S.Metric.allCases.compactMap { metric in
                guard let records = grouped[metric] else { return nil }
                let n = records.reduce(0) { $0+$1.count }
                let failures = records.reduce(0) { $0+$1.failures }
                let squares = records.reduce(0.0) { $0 + $1.rms*$1.rms*Double($1.count) }
                let peak = records.map(\.maximum).max() ?? 0
                return Statistic(name:metric.rawValue,count:n,failed:failures,rms:sqrt(squares/Double(n)),peak:peak)
            }
        }
    }
}
