import Foundation

extension PassPlan {
    public struct ReviewIssue: Equatable, Sendable {
        public enum Category: Equatable, Sendable { case station, time, duplicate, yellow, other }
        public let category: Category
        public let message: String
    }

    /// A per-batch manual correction does not change the operator dictionary. It can only name an
    /// existing operator and never wins over two conflicting configured rule owners.
    public static func resolvedOperator(of station: String, rules: [OperatorRule],
                                        batchRoutes: [String: String] = [:]) -> String? {
        let key = normalizedStationAlias(station)
        if !key.isEmpty, let selected = batchRoutes[key], !selected.isEmpty, selected != unassigned,
           rules.contains(where: { $0.name == selected }),
           stationCandidates(of: station, rules: rules).count < 2 {
            return selected
        }
        return operatorName(of: station, rules: rules)
    }

    /// Stable row-index keys distinguish two equal rows without merging or deleting either.
    /// Dynamic checks are computed from current values, so saving an unchanged row cannot silence
    /// duplicates or possible resource overlaps. "Touching" endpoints are not overlaps.
    public static func reviewIssues(_ rows: [PassPlanRow], format: DeliveryFormat,
                                    rules: [OperatorRule] = [], layout: Layout? = nil,
                                    batchRoutes: [String: String] = [:]) -> [Int: [ReviewIssue]] {
        var result: [Int: [ReviewIssue]] = [:]
        func add(_ issue: ReviewIssue, at index: Int) {
            if result[index]?.contains(issue) != true { result[index, default: []].append(issue) }
        }
        struct Resource: Hashable { let station: String; let name: String }
        var duplicates: [PassPlanBurstEngine.ExactDuplicateKey: [Int]] = [:]
        var spans: [Resource: [Int]] = [:]

        for (index, row) in rows.enumerated() where !isExcludedFromSending(row) {
            let literalCandidates = stationCandidates(of: row.station, rules: rules)
            if rules.isEmpty {
                add(.init(category: .station, message: "尚未添加运营商对照表，不能分享"), at: index)
            }
            if literalCandidates.count > 1 {
                add(.init(category: .station, message: "站名对照表冲突：\(literalCandidates.joined(separator: "、"))，不能发送"),
                    at: index)
            }
            let resolved = resolvedOperator(of: row.station, rules: rules, batchRoutes: batchRoutes)
            if resolved == nil && literalCandidates.count < 2 {
                add(.init(category: .station, message: "站名未确定运营商，不能发送"), at: index)
            }
            var rowProblems = deliveryProblems(row, format: format, rules: rules, layout: layout)
            if format == .originalImage {
                // The review page makes the same safety promise for either output representation.
                rowProblems += deliveryProblems(row, format: .recognizedContent, rules: rules, layout: layout)
            }
            for problem in rowProblems {
                if problem.hasPrefix("分不出是哪家") { continue } // replaced by explicit route findings above
                let category: ReviewIssue.Category
                if problem.hasPrefix("原图黄色警告：") { category = .yellow }
                else if problem.contains("站名") || problem.contains("地面站") { category = .station }
                else if problem.contains("时间") || problem.contains("结束比开始") { category = .time }
                else { category = .other }
                add(.init(category: category, message: problem), at: index)
            }

            if let dupKey = PassPlanBurstEngine.exactDuplicateKey(for: row, layout: layout) {
                duplicates[dupKey, default: []].append(index)
            }
            let station = normalizedStationAlias(row.station)
            let satellite = row.satelliteID.isEmpty ? row.satellite : row.satelliteID
            guard !station.isEmpty, !satellite.isEmpty, isValidTime(row.start) else { continue }
            let validEnd = isValidTime(row.end) && row.end > row.start
            if validEnd {
                // A repeated station alone is not enough evidence: different channels can run in parallel.
                // With no channel recorded, compare only the same station and satellite.
                let info = row.info.filter { !$0.isWhitespace }
                let resource = info.isEmpty ? "星:\(satellite)" : "通道:\(info)"
                spans[.init(station: station, name: resource), default: []].append(index)
            }
        }
        for indices in duplicates.values where indices.count > 1 {
            for index in indices {
                add(.init(category: .duplicate, message: "发现 \(indices.count) 条相同计划，请对照原文后保留正确的一条"), at: index)
            }
        }
        for indices in spans.values where indices.count > 1 {
            let sorted = indices.sorted { a, b in
                if rows[a].start == rows[b].start { return a < b }
                return rows[a].start < rows[b].start
            }
            var longest = sorted[0]
            for current in sorted.dropFirst() {
                if rows[current].start < rows[longest].end,
                   !(rows[current].start == rows[longest].start && rows[current].end == rows[longest].end &&
                     result[current]?.contains(where: { $0.category == .duplicate }) == true &&
                     result[longest]?.contains(where: { $0.category == .duplicate }) == true) {
                    let issue = ReviewIssue(category: .time, message: "同站同通道（或未标通道的同一卫星）时间重叠，请核对")
                    add(issue, at: current)
                    add(issue, at: longest)
                }
                if rows[current].end > rows[longest].end { longest = current }
            }
        }
        return result
    }

    /// 非阻塞业务体检：检测紧邻圈次（间隔 < 5 分钟）、单圈时长异常（> 3 小时疑似跨日）及同星圈号跳变。
    /// 不修改原有 reviewIssues，避免真实紧凑计划被误拦截。
    public static func operationalAudits(_ rows: [PassPlanRow], layout: Layout? = nil) -> [Int: [ReviewIssue]] {
        var result: [Int: [ReviewIssue]] = [:]
        func add(_ issue: ReviewIssue, at index: Int) {
            if result[index]?.contains(issue) != true {
                result[index, default: []].append(issue)
            }
        }
        let cal = Calendar(identifier: .gregorian)
        struct TimedRow {
            let index: Int
            let row: PassPlanRow
            let start: Date
            let end: Date?
            let stationKey: String
            let resourceKey: String
            let satKey: String
        }
        var timed: [TimedRow] = []
        for (index, row) in rows.enumerated() where !isExcludedFromSending(row) {
            guard let start = PassPlanSchedule.parseTimestamp(row.start, referenceDate: Date(), calendar: cal) else { continue }
            var end = PassPlanSchedule.parseTimestamp(row.end, referenceDate: start, calendar: cal)
            if let e = end, e < start, row.end.count <= 8 {
                end = cal.date(byAdding: .day, value: 1, to: e)
            }
            if let e = end, e.timeIntervalSince(start) > 10_800 {
                add(.init(category: .time, message: "单圈时长超过 3 小时，疑似跨日或起止时间有误"), at: index)
            }
            let stationKey = normalizedStationAlias(row.station)
            let satRaw = row.satelliteID.isEmpty ? row.satellite : row.satelliteID
            let satKey = PassPlanBurstEngine.satelliteCompactKey(satRaw)
            let info = row.info.filter { !$0.isWhitespace }
            let resourceKey = info.isEmpty ? "星:\(satKey)" : "通道:\(info)"
            timed.append(TimedRow(index: index, row: row, start: start, end: end,
                                  stationKey: stationKey, resourceKey: resourceKey, satKey: satKey))
        }

        // 1. 同站同资源紧邻圈次间隔 < 5 分钟
        let byResource = Dictionary(grouping: timed.filter { !$0.stationKey.isEmpty }) { "\($0.stationKey)|\($0.resourceKey)" }
        for group in byResource.values where group.count > 1 {
            let sorted = group.sorted { $0.start == $1.start ? $0.index < $1.index : $0.start < $1.start }
            for idx in 1..<sorted.count {
                let prev = sorted[idx - 1]
                let curr = sorted[idx]
                guard let prevEnd = prev.end, prevEnd <= curr.start else { continue }
                let gap = curr.start.timeIntervalSince(prevEnd)
                if gap > 0 && gap < 300 {
                    let minutes = max(1, Int((gap / 60).rounded()))
                    let issue = ReviewIssue(category: .time, message: "同站紧邻圈次间隔仅 \(minutes) 分钟，请确认天线切换时间")
                    add(issue, at: prev.index)
                    add(issue, at: curr.index)
                }
            }
        }

        // 2. 同星同日圈号倒退或异常跳变 (> 20)
        let bySatDay = Dictionary(grouping: timed.filter { !$0.satKey.isEmpty }) { item -> String in
            let c = cal.dateComponents([.year, .month, .day], from: item.start)
            return "\(item.satKey)|\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
        }
        for group in bySatDay.values where group.count > 1 {
            let sorted = group.sorted { $0.start == $1.start ? $0.index < $1.index : $0.start < $1.start }
            var prevOrbit: Int?
            for item in sorted {
                let digits = item.row.orbit.filter(\.isNumber)
                guard !digits.isEmpty, let num = Int(digits) else { continue }
                if let prev = prevOrbit {
                    if num < prev || num - prev > 20 {
                        add(.init(category: .other, message: "同星圈号跳变（\(prev) → \(num)），请核对"), at: item.index)
                    }
                }
                prevOrbit = num
            }
        }
        _ = layout
        return result
    }

    /// Sharing is neither recipient selection nor proof of receipt. Only explicit manual verification
    /// adds a timestamp suitable for handover; new content invalidates that timestamp.
    public struct DeliveryLedger: Codable, Equatable, Sendable {
        public private(set) var requested: Set<String> = []
        public private(set) var handedOff: Set<String> = []
        public private(set) var confirmedReceipts: [String: Date] = [:]

        public init() {}

        enum CodingKeys: String, CodingKey {
            case requested, handedOff, confirmedReceipts
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            requested = try c.decodeIfPresent(Set<String>.self, forKey: .requested) ?? []
            handedOff = try c.decodeIfPresent(Set<String>.self, forKey: .handedOff) ?? []
            confirmedReceipts = try c.decodeIfPresent([String: Date].self, forKey: .confirmedReceipts) ?? [:]
        }

        public mutating func requestShare(_ operatorName: String) { requested.insert(operatorName) }

        public mutating func reportHandoff(_ operatorName: String, completed: Bool) {
            if completed && requested.contains(operatorName) { handedOff.insert(operatorName) }
        }

        @discardableResult
        public mutating func confirmReceipt(_ operatorName: String, at time: Date) -> Bool {
            guard requested.contains(operatorName), confirmedReceipts[operatorName] == nil else { return false }
            confirmedReceipts[operatorName] = time
            return true
        }

        public mutating func invalidate(_ operatorName: String) {
            requested.remove(operatorName)
            handedOff.remove(operatorName)
            confirmedReceipts.removeValue(forKey: operatorName)
        }
    }
}
