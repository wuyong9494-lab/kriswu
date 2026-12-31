import Foundation

/// 数传计划历史批次快照（持久化在 passplan-history.json，用于变更对比、增量重发与交接班回溯）。
public struct PassPlanBatchSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var label: String
    public var rows: [PassPlanRow]
    public var layout: PassPlan.Layout?
    public var batchRoutes: [String: String]
    public var ledger: PassPlan.DeliveryLedger
    public var sourceSummary: String
    /// Older archives are retained for manual review only.
    public var executionOwner: String?
    public var importedAt: Date?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        label: String,
        rows: [PassPlanRow],
        layout: PassPlan.Layout? = nil,
        batchRoutes: [String: String] = [:],
        ledger: PassPlan.DeliveryLedger = PassPlan.DeliveryLedger(),
        sourceSummary: String = "",
        executionOwner: String? = nil,
        importedAt: Date? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.label = label
        self.rows = rows
        self.layout = layout
        self.batchRoutes = batchRoutes
        self.ledger = ledger
        self.sourceSummary = sourceSummary
        self.executionOwner = executionOwner
        self.importedAt = importedAt
    }

    public var sendableCount: Int {
        rows.filter { !PassPlan.isExcludedFromSending($0) }.count
    }
}

public enum PassPlanBatchHistory {
    public static func append(_ snapshot: PassPlanBatchSnapshot, to list: [PassPlanBatchSnapshot], limit: Int = 20) -> [PassPlanBatchSnapshot] {
        guard !snapshot.rows.isEmpty else { return list }
        var next = list
        if let latest = next.first, latest.executionOwner == snapshot.executionOwner,
           latest.importedAt == snapshot.importedAt, latest.rows == snapshot.rows,
           latest.batchRoutes == snapshot.batchRoutes {
            next[0] = snapshot
            return next
        }
        next.insert(snapshot, at: 0)
        if next.count > limit {
            next = Array(next.prefix(limit))
        }
        return next
    }
}

/// 两次批次的差异结果（排除 test 行），支持定位受影响运营商并生成增量微信更新文案。
public struct PassPlanBatchDiff: Equatable, Sendable {
    public struct ModifiedRow: Equatable, Sendable {
        public let before: PassPlanRow
        public let after: PassPlanRow
        public let changedFields: [String]

        public init(before: PassPlanRow, after: PassPlanRow, changedFields: [String]) {
            self.before = before
            self.after = after
            self.changedFields = changedFields
        }
    }

    public let added: [PassPlanRow]
    public let removed: [PassPlanRow]
    public let modified: [ModifiedRow]
    public let unchangedCount: Int

    public init(added: [PassPlanRow], removed: [PassPlanRow], modified: [ModifiedRow], unchangedCount: Int) {
        self.added = added
        self.removed = removed
        self.modified = modified
        self.unchangedCount = unchangedCount
    }

    public var isEmpty: Bool {
        added.isEmpty && removed.isEmpty && modified.isEmpty
    }

    public var totalChanges: Int {
        added.count + removed.count + modified.count
    }

    public var summaryText: String {
        if isEmpty { return "与上一批次完全一致，无变化" }
        var parts: [String] = []
        if !added.isEmpty { parts.append("新增 \(added.count)") }
        if !modified.isEmpty { parts.append("变更 \(modified.count)") }
        if !removed.isEmpty { parts.append("取消 \(removed.count)") }
        return parts.joined(separator: " · ")
    }

    public static func compare(previous: [PassPlanRow], current: [PassPlanRow], layout: PassPlan.Layout? = nil) -> PassPlanBatchDiff {
        let prevRows = previous.filter { !PassPlan.isExcludedFromSending($0) }
        let currRows = current.filter { !PassPlan.isExcludedFromSending($0) }

        var matchedPrev = Set<Int>()
        var matchedCurr = Set<Int>()
        var modified: [ModifiedRow] = []
        var unchanged = 0

        func planCode(of row: PassPlanRow) -> String {
            guard let layout else { return "" }
            for (i, slot) in layout.slots.enumerated() where i < row.cells.count {
                let compact = slot.label.lowercased().filter { !$0.isWhitespace }
                if ["计划编号", "计划号", "任务编号", "任务号", "作业编号", "计划编码", "任务编码"].contains(where: compact.contains) {
                    let v = row.cells[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { return v.lowercased() }
                }
            }
            return ""
        }

        func primaryKey(_ row: PassPlanRow) -> String {
            let sat = PassPlanBurstEngine.satelliteCompactKey(row.satelliteID.isEmpty ? row.satellite : row.satelliteID)
            let st = PassPlan.normalizedStationAlias(row.station)
            let orb = row.orbit.filter(\.isNumber)
            guard !sat.isEmpty, !st.isEmpty, !orb.isEmpty else { return "" }
            return "\(sat)|\(st)|\(orb)"
        }

        func secondaryKey(_ row: PassPlanRow) -> String {
            let sat = PassPlanBurstEngine.satelliteCompactKey(row.satelliteID.isEmpty ? row.satellite : row.satelliteID)
            let start = row.start.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sat.isEmpty, !start.isEmpty else { return "" }
            return "\(sat)|\(start)"
        }

        func recordMatch(prevIdx: Int, currIdx: Int) {
            matchedPrev.insert(prevIdx)
            matchedCurr.insert(currIdx)
            let before = prevRows[prevIdx]
            let after = currRows[currIdx]
            let changed = changedFieldNames(before: before, after: after)
            if changed.isEmpty {
                unchanged += 1
            } else {
                modified.append(ModifiedRow(before: before, after: after, changedFields: changed))
            }
        }

        // Reserve exact rows first. One station can have multiple windows on
        // a single orbit; their display order is not part of a change.
        func exactKey(_ row: PassPlanRow) -> [String] {
            [planCode(of: row), row.satellite, row.satelliteID, row.station, row.orbit,
             row.start, row.end, row.info, row.status, row.emergencyBadge == true ? "1" : "0"]
        }
        var exact: [[String]: [Int]] = [:]
        for (i, row) in prevRows.enumerated() { exact[exactKey(row), default: []].append(i) }
        for (j, row) in currRows.enumerated() {
            guard let i = exact[exactKey(row)]?.popLast() else { continue }
            recordMatch(prevIdx: i, currIdx: j)
        }

        // Priority 1: explicit plan code
        var prevByCode: [String: [Int]] = [:]
        for (i, row) in prevRows.enumerated() where !matchedPrev.contains(i) {
            let k = planCode(of: row)
            if !k.isEmpty { prevByCode[k, default: []].append(i) }
        }
        for (j, row) in currRows.enumerated() where !matchedCurr.contains(j) {
            let k = planCode(of: row)
            guard !k.isEmpty, let list = prevByCode[k], let i = list.first(where: { !matchedPrev.contains($0) }) else { continue }
            recordMatch(prevIdx: i, currIdx: j)
        }

        // Priority 2: (satellite, station, orbit)
        var prevByPrimary: [String: [Int]] = [:]
        for (i, row) in prevRows.enumerated() where !matchedPrev.contains(i) {
            let k = primaryKey(row)
            if !k.isEmpty { prevByPrimary[k, default: []].append(i) }
        }
        for (j, row) in currRows.enumerated() where !matchedCurr.contains(j) {
            let k = primaryKey(row)
            guard !k.isEmpty, let list = prevByPrimary[k], let i = list.first(where: { !matchedPrev.contains($0) }) else { continue }
            recordMatch(prevIdx: i, currIdx: j)
        }

        // Priority 3: (satellite, start)
        var prevBySecondary: [String: [Int]] = [:]
        for (i, row) in prevRows.enumerated() where !matchedPrev.contains(i) {
            let k = secondaryKey(row)
            if !k.isEmpty { prevBySecondary[k, default: []].append(i) }
        }
        for (j, row) in currRows.enumerated() where !matchedCurr.contains(j) {
            let k = secondaryKey(row)
            guard !k.isEmpty, let list = prevBySecondary[k], let i = list.first(where: { !matchedPrev.contains($0) }) else { continue }
            recordMatch(prevIdx: i, currIdx: j)
        }

        let added = currRows.enumerated().compactMap { matchedCurr.contains($0.offset) ? nil : $0.element }
        let removed = prevRows.enumerated().compactMap { matchedPrev.contains($0.offset) ? nil : $0.element }
        return PassPlanBatchDiff(added: added, removed: removed, modified: modified, unchangedCount: unchanged)
    }

    private static func changedFieldNames(before: PassPlanRow, after: PassPlanRow) -> [String] {
        var fields: [String] = []
        func check(_ label: String, _ a: String, _ b: String) {
            if a.trimmingCharacters(in: .whitespacesAndNewlines) != b.trimmingCharacters(in: .whitespacesAndNewlines) {
                fields.append(label)
            }
        }
        check("卫星", before.satellite, after.satellite)
        check("卫星编号", before.satelliteID, after.satelliteID)
        if (before.emergencyBadge == true) != (after.emergencyBadge == true) { fields.append("应急标记") }
        check("地面站", before.station, after.station)
        check("圈号", before.orbit, after.orbit)
        check("开始时间", before.start, after.start)
        check("结束时间", before.end, after.end)
        check("数传信息", before.info, after.info)
        check("状态", before.status, after.status)
        return fields
    }

    public func affectedOperators(rules: [PassPlan.OperatorRule], batchRoutes: [String: String] = [:]) -> Set<String> {
        var ops = Set<String>()
        func addRow(_ row: PassPlanRow) {
            let op = PassPlan.resolvedOperator(of: row.station, rules: rules, batchRoutes: batchRoutes) ?? PassPlan.unassigned
            ops.insert(op)
        }
        added.forEach(addRow)
        removed.forEach(addRow)
        for item in modified {
            addRow(item.before)
            addRow(item.after)
        }
        return ops
    }

    public func deltaMessage(forOperator op: String, rules: [PassPlan.OperatorRule], batchRoutes: [String: String] = [:]) -> String {
        func owner(_ row: PassPlanRow) -> String {
            PassPlan.resolvedOperator(of: row.station, rules: rules, batchRoutes: batchRoutes) ?? PassPlan.unassigned
        }
        func format(_ row: PassPlanRow) -> String {
            let sat = row.satellite.isEmpty ? row.satelliteID : row.satellite
            let orb = row.orbit.isEmpty ? "" : " 圈\(row.orbit)"
            let range = row.end.isEmpty ? row.start : "\(row.start) – \(row.end)"
            let info = row.info.isEmpty ? "" : "（\(row.info)）"
            return "\(sat)\(orb) | \(row.station) | \(range)\(info)"
        }
        let opAdded = added.filter { owner($0) == op }
        let opRemoved = removed.filter { owner($0) == op }
        let opModified = modified.filter { owner($0.before) == op || owner($0.after) == op }
        guard !opAdded.isEmpty || !opRemoved.isEmpty || !opModified.isEmpty else {
            return "【数传计划变更】\(op)：本批次无变动。"
        }
        var lines = ["【数传计划变更通知】\(op)"]
        if !opAdded.isEmpty {
            lines.append("新增 \(opAdded.count) 圈：")
            for row in opAdded { lines.append("+ \(format(row))") }
        }
        if !opModified.isEmpty {
            lines.append("调整 \(opModified.count) 圈：")
            for item in opModified {
                let tag = item.changedFields.joined(separator: "/")
                lines.append("~ \(format(item.after))（改动：\(tag)）")
            }
        }
        if !opRemoved.isEmpty {
            lines.append("取消 \(opRemoved.count) 圈：")
            for row in opRemoved { lines.append("- \(format(row))") }
        }
        lines.append("请以最新计划为准，收到请回复确认。")
        return lines.joined(separator: "\n")
    }
}

/// 人工纠偏词典：记录用户手动修正过的卫星名与地面站名，后续识别自动纠偏。
public struct PassPlanAliasDictionary: Codable, Equatable, Sendable {
    public var satelliteAliases: [String: String] = [:]
    public var stationAliases: [String: String] = [:]

    public init(satelliteAliases: [String: String] = [:], stationAliases: [String: String] = [:]) {
        self.satelliteAliases = satelliteAliases
        self.stationAliases = stationAliases
    }

    public var isEmpty: Bool {
        satelliteAliases.isEmpty && stationAliases.isEmpty
    }

    public var totalCount: Int {
        satelliteAliases.count + stationAliases.count
    }

    private static func isLearnableToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        let isPureDigits = trimmed.allSatisfy(\.isNumber)
        return !isPureDigits
    }

    private static func lookupKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    @discardableResult
    public mutating func recordCorrection(before: PassPlanRow, after: PassPlanRow) -> [(field: String, from: String, to: String)] {
        var learned: [(field: String, from: String, to: String)] = []

        let satBefore = before.satellite.trimmingCharacters(in: .whitespacesAndNewlines)
        let satAfter = after.satellite.trimmingCharacters(in: .whitespacesAndNewlines)
        if satBefore != satAfter, Self.isLearnableToken(satBefore), Self.isLearnableToken(satAfter) {
            let key = Self.lookupKey(satBefore)
            if satelliteAliases[key] != satAfter {
                satelliteAliases[key] = satAfter
                learned.append(("卫星名称", satBefore, satAfter))
            }
        }

        let stBefore = before.station.trimmingCharacters(in: .whitespacesAndNewlines)
        let stAfter = after.station.trimmingCharacters(in: .whitespacesAndNewlines)
        if stBefore != stAfter, Self.isLearnableToken(stBefore), Self.isLearnableToken(stAfter) {
            let key = Self.lookupKey(stBefore)
            if stationAliases[key] != stAfter {
                stationAliases[key] = stAfter
                learned.append(("地面站", stBefore, stAfter))
            }
        }
        return learned
    }

    public func apply(to rows: [PassPlanRow]) -> (rows: [PassPlanRow], appliedCount: Int) {
        guard !isEmpty else { return (rows, 0) }
        var count = 0
        let updated = rows.map { row -> PassPlanRow in
            var copy = row
            let satKey = Self.lookupKey(copy.satellite)
            if let mapped = satelliteAliases[satKey], mapped != copy.satellite {
                copy.satellite = mapped
                count += 1
            }
            let stKey = Self.lookupKey(copy.station)
            if let mapped = stationAliases[stKey], mapped != copy.station {
                copy.station = mapped
                count += 1
            }
            return copy
        }
        return (updated, count)
    }
}
