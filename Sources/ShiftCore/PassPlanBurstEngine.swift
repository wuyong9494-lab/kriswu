import Foundation

/// Source table kind inferred from Photo 1's header row during PassPlan multi-shot recognition.
public enum PassPlanTableKind: String, Codable, Equatable, Sendable {
    /// Web portal table: contains both `数传开始时间` and `数传结束时间`.
    /// Must extract BOTH preserving original values; unreadable end time -> flag "待核对" (never substitute another time).
    case webPage
    /// Exported/screen spreadsheet table: contains `数传开始时间` + `创建时间` (no `数传结束时间`).
    /// Must extract ONLY `数传开始时间` and COMPLETELY IGNORE `创建时间` (end time stays blank in UI & export).
    case spreadsheet
    /// Header did not clearly distinguish web vs spreadsheet.
    case unknown

    public var displayTitle: String {
        switch self {
        case .webPage: return "网页表（起止时间）"
        case .spreadsheet: return "导出表格（仅开始时间，已忽略创建时间）"
        case .unknown: return "待核对表格"
        }
    }
}

/// Multi-shot PassPlan batch recognition & cross-photo merge engine.
/// Handles:
/// 1. First-photo table-kind classification (`webPage` vs `spreadsheet`).
/// 2. Strict web vs spreadsheet time rules (spreadsheet NEVER reads `创建时间` as `数传结束时间`).
/// 3. Headerless continuation carryover across Photos 2, 3, ... with column-alignment checks
///    (misaligned continuation pages are flagged `"待核对"` instead of guessing by timestamp order).
/// 4. Smart cross-photo overlap deduplication:
///    - Priority 1: `计划编号` (when present)
///    - Priority 2: `(satellite, station, orbit/圈次, startTime)` + adjacent-row overlap context
///    - Merges duplicates keeping clearer/more-complete fields; flags key-field conflicts as `"待核对"`
///    - NEVER deduplicates by `startTime` alone (same `startTime` + different `station` MUST keep BOTH).
public enum PassPlanBurstEngine: Sendable {
    public struct PageInput: Equatable, Sendable {
        public var pageIndex: Int
        public var rows: [PassPlanRow]
        public var layout: PassPlan.Layout?
        public var hasOwnHeader: Bool
        /// Normalized column x-positions observed on this page (optional, for geometric alignment check).
        public var observedColumnXs: [Double]?
        /// Raw column count observed on this page (optional, for tabular alignment check).
        public var observedColumnCount: Int?

        public init(
            pageIndex: Int,
            rows: [PassPlanRow],
            layout: PassPlan.Layout?,
            hasOwnHeader: Bool,
            observedColumnXs: [Double]? = nil,
            observedColumnCount: Int? = nil
        ) {
            self.pageIndex = pageIndex
            self.rows = rows
            self.layout = layout
            self.hasOwnHeader = hasOwnHeader
            self.observedColumnXs = observedColumnXs
            self.observedColumnCount = observedColumnCount
        }
    }

    public struct BatchResult: Equatable, Sendable {
        public var tableKind: PassPlanTableKind
        public var layout: PassPlan.Layout?
        public var rows: [PassPlanRow]
        public var mergedDuplicateCount: Int
        public var conflictCount: Int
        public var alignmentWarningPages: [Int]

        public init(
            tableKind: PassPlanTableKind,
            layout: PassPlan.Layout?,
            rows: [PassPlanRow],
            mergedDuplicateCount: Int = 0,
            conflictCount: Int = 0,
            alignmentWarningPages: [Int] = []
        ) {
            self.tableKind = tableKind
            self.layout = layout
            self.rows = rows
            self.mergedDuplicateCount = mergedDuplicateCount
            self.conflictCount = conflictCount
            self.alignmentWarningPages = alignmentWarningPages
        }
    }

    // MARK: - 1. Table Kind Classification & Special Column Detection

    public static func isCreatedTimeHeader(_ label: String) -> Bool {
        let t = normalizedHeader(label)
        return t.contains("创建时间") || t.contains("制表时间") || t.contains("生成时间") || t == "创建"
    }

    public static func isEndTimeHeader(_ label: String) -> Bool {
        let t = normalizedHeader(label)
        if isCreatedTimeHeader(t) { return false }
        return t.contains("结束时间") || t.contains("数传结束") || t == "结束"
    }

    public static func isPlanCodeHeader(_ label: String) -> Bool {
        let t = normalizedHeader(label)
        return t.contains("计划编号") || t.contains("任务编号") || t.contains("计划id") || t.contains("任务id") || t == "编号"
    }

    public static func planCodeColumnIndex(in layout: PassPlan.Layout?) -> Int? {
        layout?.slots.firstIndex { isPlanCodeHeader($0.label) }
    }

    public static func createdTimeColumnIndex(in layout: PassPlan.Layout?) -> Int? {
        layout?.slots.firstIndex { isCreatedTimeHeader($0.label) }
    }

    /// Classifies table kind strictly from header labels (Photo 1's header).
    public static func classifyTableKind(layout: PassPlan.Layout?) -> PassPlanTableKind {
        guard let layout else { return .unknown }
        let labels = layout.slots.map(\.label)
        let hasEndHeader = labels.contains(where: isEndTimeHeader) || layout.columns.contains(.end)
        let hasCreatedHeader = labels.contains(where: isCreatedTimeHeader)
        if hasEndHeader {
            return .webPage
        }
        if hasCreatedHeader || layout.columns.contains(.start) {
            return .spreadsheet
        }
        return .unknown
    }

    /// Sanitizes a layout so a `创建时间` column is NEVER accidentally mapped to `.end`.
    public static func sanitizedLayout(_ layout: PassPlan.Layout) -> PassPlan.Layout {
        let fixedSlots = layout.slots.map { slot -> PassPlan.Layout.Slot in
            if isCreatedTimeHeader(slot.label) && slot.column == .end {
                return PassPlan.Layout.Slot(label: slot.label, column: nil, x: slot.x)
            }
            return slot
        }
        return PassPlan.Layout(slots: fixedSlots)
    }

    // MARK: - 2. Strict Web vs Spreadsheet Time Enforcement

    /// Applies table-kind time rules to a single row:
    /// - `.spreadsheet`: strictly ignores `创建时间`, forces `end = ""`, strips false empty-end warnings.
    /// - `.webPage`: preserves both original `start` and `end`; if `end` is blank/unreadable -> flags `"待核对"`
    ///   without substituting `创建时间` or any other timestamp.
    public static func enforceTableTimeRules(
        on row: PassPlanRow,
        tableKind: PassPlanTableKind,
        layout: PassPlan.Layout?
    ) -> PassPlanRow {
        var r = row
        switch tableKind {
        case .spreadsheet:
            // Strictly ignore 创建时间: exported & displayed end time MUST stay blank!
            r.end = ""
            if let existingIssues = r.recognitionIssues {
                let cleaned = existingIssues.filter { !$0.contains("结束时间为空") && !$0.contains("结束时间没认全") }
                r.recognitionIssues = cleaned.isEmpty ? nil : cleaned
            }
        case .webPage:
            let endTrimmed = r.end.trimmingCharacters(in: .whitespacesAndNewlines)
            if endTrimmed.isEmpty || !PassPlan.isValidTime(endTrimmed) {
                // Never borrow 创建时间 or start time as a substitute!
                if let createdIdx = createdTimeColumnIndex(in: layout),
                   createdIdx < r.cells.count,
                   !endTrimmed.isEmpty,
                   PassPlan.normalizedTime(r.cells[createdIdx]) == PassPlan.normalizedTime(endTrimmed) {
                    r.end = ""
                }
                r = appendIssue(r, "待核对：网页表数传结束时间未识别完整，请对照原图确认")
            }
        case .unknown:
            break
        }
        return r
    }

    // MARK: - 3. Column Alignment Verification for Headerless Continuation Photos

    /// Verifies whether a headerless continuation photo aligns with Photo 1's column layout.
    /// Returns true if aligned; false if column count or x-geometry deviates significantly.
    public static func isContinuationAligned(
        page: PageInput,
        anchorLayout: PassPlan.Layout
    ) -> Bool {
        if page.hasOwnHeader { return true }
        let anchorCount = anchorLayout.slots.count
        guard anchorCount >= 3 else { return true }

        if let obsCount = page.observedColumnCount, obsCount > 0 {
            // Allow at most 1 trailing/optional blank column difference; >1 means column shift!
            if abs(obsCount - anchorCount) > 1 {
                return false
            }
        }

        if let obsXs = page.observedColumnXs, obsXs.count >= 3 {
            let sortedAnchor = anchorLayout.slots.map(\.x).sorted()
            let sortedObs = obsXs.sorted()
            if abs(sortedObs.count - sortedAnchor.count) > 1 {
                return false
            }
            let pairs = min(sortedAnchor.count, sortedObs.count)
            let diffs = (0..<pairs).map { abs(sortedAnchor[$0] - sortedObs[$0]) }
            let meanDrift = diffs.reduce(0, +) / Double(max(1, pairs))
            let maxDrift = diffs.max() ?? 0
            // Significant horizontal column misalignment (>10% mean or >18% max page width)
            if meanDrift > 0.10 || maxDrift > 0.18 {
                return false
            }
        }

        // Also check row cell counts against anchor slot count if rows carry raw cells
        let nonEmptyCellCounts = page.rows.map(\.cells.count).filter { $0 > 0 }
        if !nonEmptyCellCounts.isEmpty {
            let badRows = nonEmptyCellCounts.filter { abs($0 - anchorCount) > 1 }.count
            if badRows * 2 > nonEmptyCellCounts.count {
                return false
            }
        }
        return true
    }

    // MARK: - 4. Full Multi-Shot Batch Pipeline (Header Carryover + Time Rules + Smart Overlap Dedup)

    /// Processes captured pages strictly in capture order:
    /// - Photo 1 establishes `tableKind` & `anchorLayout`.
    /// - Continuation photos inherit Photo 1's `tableKind` & `anchorLayout` when aligned;
    ///   misaligned pages are flagged `"待核对"` instead of guessing by timestamp order.
    /// - Enforces strict web vs spreadsheet time rules on every row.
    /// - Runs smart cross-photo overlap dedup (Priority 1: `计划编号`, Priority 2: `(sat, station, orbit, start)` + context).
    public static func processBurstPages(_ pages: [PageInput]) -> BatchResult {
        guard !pages.isEmpty else {
            return BatchResult(tableKind: .unknown, layout: nil, rows: [])
        }

        // 1. Anchor layout & table kind from first photo that detected headers
        let anchorLayout: PassPlan.Layout? = pages
            .first(where: { $0.hasOwnHeader && $0.layout != nil })
            .flatMap(\.layout)
            .map(sanitizedLayout)
            ?? pages.compactMap(\.layout).first.map(sanitizedLayout)

        let tableKind = classifyTableKind(layout: anchorLayout)
        var alignmentWarningPages: [Int] = []
        var normalizedPages: [[PassPlanRow]] = []

        for page in pages {
            let effectiveLayout = (page.hasOwnHeader ? page.layout.map(sanitizedLayout) : nil) ?? anchorLayout
            let aligned: Bool
            if let anchor = anchorLayout, !page.hasOwnHeader {
                aligned = isContinuationAligned(page: page, anchorLayout: anchor)
                if !aligned {
                    alignmentWarningPages.append(page.pageIndex)
                }
            } else {
                aligned = true
            }

            let processedRows = page.rows.map { raw -> PassPlanRow in
                var r = enforceTableTimeRules(on: raw, tableKind: tableKind, layout: effectiveLayout)
                if !aligned {
                    r = appendIssue(r, "待核对：第 \(page.pageIndex + 1) 张续拍列位与首张表头未对齐，请对照原图核对")
                }
                return r
            }
            normalizedPages.append(processedRows)
        }

        // 2. Smart cross-photo overlap deduplication preserving capture order
        let deduped = mergeBurstPages(normalizedPages, layout: anchorLayout, tableKind: tableKind)
        return BatchResult(
            tableKind: tableKind,
            layout: anchorLayout,
            rows: deduped.rows,
            mergedDuplicateCount: deduped.mergedCount,
            conflictCount: deduped.conflictCount,
            alignmentWarningPages: alignmentWarningPages
        )
    }

    /// Deduplicates overlapping rows across consecutive burst photos:
    /// - Priority 1: `计划编号` (plan code cell)
    /// - Priority 2: `(satellite/satelliteID, station, orbit/圈次, startTime)` reinforced by adjacent-row overlap
    /// - NEVER deduplicates by `startTime` alone (same `startTime`, different `station` -> BOTH kept!)
    /// - Merges confirmed duplicates keeping clearer/more-complete fields; flags key-field conflicts `"待核对"`.
    public static func mergeBurstPages(
        _ pages: [[PassPlanRow]],
        layout: PassPlan.Layout?,
        tableKind: PassPlanTableKind = .unknown
    ) -> (rows: [PassPlanRow], mergedCount: Int, conflictCount: Int) {
        let codeColumn = planCodeColumn(in: layout)
        var result: [PassPlanRow] = []
        var mergedCount = 0
        var conflictCount = 0

        for page in pages {
            let priorBoundary = result.count
            var matchedPriorIndices = Set<Int>()
            var lastMatchedPriorIndex: Int? = nil

            for row in page {
                if let matchIdx = findCrossPageDuplicateIndex(
                    for: row,
                    in: result,
                    priorBoundary: priorBoundary,
                    alreadyMatched: matchedPriorIndices,
                    lastMatchedPriorIndex: lastMatchedPriorIndex,
                    codeColumn: codeColumn
                ) {
                    matchedPriorIndices.insert(matchIdx)
                    lastMatchedPriorIndex = matchIdx
                    mergedCount += 1
                    let merged = mergeDuplicateRow(
                        existing: result[matchIdx],
                        incoming: row,
                        tableKind: tableKind
                    )
                    if merged.hadConflict {
                        conflictCount += 1
                    }
                    result[matchIdx] = merged.row
                } else {
                    result.append(row)
                }
            }
        }
        return (result, mergedCount, conflictCount)
    }

    /// 一键清理完全重复行（使用与 `PassPlan.reviewIssues` 相同的重复判定口径，仅对可发送行去重，
    /// 保留更完整的一条并永不误删不同通道或不同时间的计划；供用户主动确认清理）。
    public static func removingExactDuplicateRows(
        _ rows: [PassPlanRow],
        layout: PassPlan.Layout? = nil
    ) -> (rows: [PassPlanRow], removedCount: Int) {
        struct ExactKey: Hashable {
            let station: String
            let satellite: String
            let orbit: String
            let start: String
            let end: String
            let info: String
            let status: String
            let otherCells: [String]
        }

        var kept: [PassPlanRow] = []
        kept.reserveCapacity(rows.count)
        var seenKeyToOutputIndex: [ExactKey: Int] = [:]
        var removedCount = 0

        for row in rows {
            if PassPlan.isExcludedFromSending(row) {
                kept.append(row)
                continue
            }
            let station = PassPlan.normalizedStationAlias(row.station)
            let satellite = row.satelliteID.isEmpty ? row.satellite : row.satelliteID
            guard !station.isEmpty, !satellite.isEmpty, PassPlan.isValidTime(row.start) else {
                kept.append(row)
                continue
            }
            let validEnd = PassPlan.isValidTime(row.end) && row.end > row.start
            guard row.end.isEmpty || validEnd else {
                kept.append(row)
                continue
            }
            let other = layout?.slots.enumerated().compactMap { i, slot in
                slot.column == nil && row.cells.indices.contains(i) ? row.cells[i] : nil
            } ?? []
            let key = ExactKey(
                station: station,
                satellite: satellite,
                orbit: row.orbit,
                start: row.start,
                end: row.end,
                info: row.info,
                status: row.status,
                otherCells: other
            )
            if let existingIdx = seenKeyToOutputIndex[key] {
                // 保留原图切片或字段更完整的那一条
                if kept[existingIdx].region == nil && row.region != nil {
                    kept[existingIdx].region = row.region
                }
                removedCount += 1
            } else {
                seenKeyToOutputIndex[key] = kept.count
                kept.append(row)
            }
        }
        return (kept, removedCount)
    }

    // MARK: - Private Matching & Merging Helpers

    private struct PlanCodeColumn {
        let index: Int
        let isExplicitPlanCode: Bool
    }

    private static func planCodeColumn(in layout: PassPlan.Layout?) -> PlanCodeColumn? {
        guard let idx = planCodeColumnIndex(in: layout), let label = layout?.slots[idx].label else { return nil }
        let t = normalizedHeader(label)
        let explicit = t.contains("计划编号") || t.contains("任务编号") || t.contains("计划id") || t.contains("任务id")
        return PlanCodeColumn(index: idx, isExplicitPlanCode: explicit)
    }

    private static func findCrossPageDuplicateIndex(
        for incoming: PassPlanRow,
        in existing: [PassPlanRow],
        priorBoundary: Int,
        alreadyMatched: Set<Int>,
        lastMatchedPriorIndex: Int?,
        codeColumn: PlanCodeColumn?
    ) -> Int? {
        guard priorBoundary > 0 else { return nil }

        // Priority 1: Exact `计划编号` match across previous pages
        if let col = codeColumn, let incomingCode = planCode(of: incoming, index: col.index) {
            let candidates = (0..<priorBoundary).filter { idx in
                guard !alreadyMatched.contains(idx),
                      let oldCode = planCode(of: existing[idx], index: col.index),
                      tokensOrNumericEqual(oldCode, incomingCode) else { return false }
                // 裸「编号」列偶尔是逐页重置的 1..500 序号：需至少满足开始时间/卫星/地面站之一相符，防止吞掉续页数据。
                if !col.isExplicitPlanCode, let n = Int(incomingCode), (1...500).contains(n) {
                    let sameStart = normalizedTimeKey(existing[idx].start) == normalizedTimeKey(incoming.start)
                    let sameStation = normalizedStation(existing[idx].station) == normalizedStation(incoming.station)
                    let sameSat = satellitesMatch(existing[idx], incoming)
                    return sameStart || sameStation || sameSat
                }
                return true
            }
            if let chosen = chooseBestMatch(candidates, lastMatchedPriorIndex: lastMatchedPriorIndex) {
                return chosen
            }
        }

        // Priority 2: Composite key `(satellite, station, orbit, startTime)` (respecting parallel channel `info`)
        // STRICT RULE: NEVER match on `startTime` alone! Station AND satellite (or satelliteID) MUST match!
        let inStart = normalizedTimeKey(incoming.start)
        let inStation = normalizedStation(incoming.station)
        let inOrbit = normalizedToken(incoming.orbit)
        let inInfo = normalizedToken(incoming.info)
        guard !inStart.isEmpty, !inStation.isEmpty else { return nil }

        var strongMatches: [Int] = []
        for idx in 0..<priorBoundary where !alreadyMatched.contains(idx) {
            let old = existing[idx]
            // Must match start time AND station (width/dash-normalized) strictly
            guard normalizedTimeKey(old.start) == inStart,
                  normalizedStation(old.station) == inStation else { continue }
            // Must match satellite identity (satelliteID or satellite name)
            guard satellitesMatch(old, incoming) else { continue }
            // If both carry orbit/圈次, they MUST match (tolerating pure-numeric leading zeros like 0456 == 456)
            let oldOrbit = normalizedToken(old.orbit)
            if !oldOrbit.isEmpty && !inOrbit.isEmpty && !tokensOrNumericEqual(oldOrbit, inOrbit) {
                continue
            }
            // Parallel channels at the same station/time (e.g. 通道1 vs 通道2) are distinct plans: NEVER merge!
            let oldInfo = normalizedToken(old.info)
            if !oldInfo.isEmpty && !inInfo.isEmpty && oldInfo != inInfo {
                continue
            }
            // If both carry explicit plan codes and they differ, they are distinct plans!
            if let col = codeColumn, col.isExplicitPlanCode,
               let c1 = planCode(of: old, index: col.index),
               let c2 = planCode(of: incoming, index: col.index),
               !tokensOrNumericEqual(c1, c2) {
                continue
            }
            strongMatches.append(idx)
        }

        if let chosen = chooseBestMatch(strongMatches, lastMatchedPriorIndex: lastMatchedPriorIndex) {
            return chosen
        }

        // Priority 3: Adjacent-row overlap context bridge.
        // 当已连续命中跨页重叠区时，若紧邻下一行因照片边缘轻微虚焦导致秒数丢失（:00 vs :12）或圈号差 1 位，
        // 只要地面站、卫星身份、通道均相容且开始时间在同一分钟（或同圈号），仍归并到重叠行并标出字段冲突供核对，
        // 避免残留一条多余的重复行阻断发送。
        if let last = lastMatchedPriorIndex {
            let nextIdx = last + 1
            if nextIdx < priorBoundary && !alreadyMatched.contains(nextIdx) {
                let old = existing[nextIdx]
                let sameStation = normalizedStation(old.station) == inStation
                let sameSat = satellitesMatch(old, incoming)
                let oldInfo = normalizedToken(old.info)
                let infoCompatible = oldInfo.isEmpty || inInfo.isEmpty || oldInfo == inInfo
                let codeCompatible: Bool = {
                    guard let col = codeColumn, col.isExplicitPlanCode,
                          let c1 = planCode(of: old, index: col.index),
                          let c2 = planCode(of: incoming, index: col.index) else { return true }
                    return tokensOrNumericEqual(c1, c2)
                }()
                if sameStation && sameSat && infoCompatible && codeCompatible {
                    let oldStart = normalizedTimeKey(old.start)
                    let oldOrbit = normalizedToken(old.orbit)
                    let orbitCompatible = oldOrbit.isEmpty || inOrbit.isEmpty || tokensOrNumericEqual(oldOrbit, inOrbit)
                    if oldStart == inStart {
                        // 开始时间逐秒一致、地面站与卫星均相同，仅圈次在边缘虚焦差 1 位
                        return nextIdx
                    }
                    if orbitCompatible, isCloseSameMinute(oldStart, inStart) {
                        return nextIdx
                    }
                }
            }
        }
        return nil
    }

    private static func chooseBestMatch(_ candidates: [Int], lastMatchedPriorIndex: Int?) -> Int? {
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 { return candidates[0] }
        if let last = lastMatchedPriorIndex {
            if let adjacent = candidates.first(where: { $0 == last + 1 }) {
                return adjacent
            }
            if let forward = candidates.first(where: { $0 > last }) {
                return forward
            }
        }
        // 多页向下翻拍时重叠区域总在上一页末尾，优先匹配最靠近页尾的候选行。
        return candidates.last
    }

    private static func mergeDuplicateRow(
        existing: PassPlanRow,
        incoming: PassPlanRow,
        tableKind: PassPlanTableKind
    ) -> (row: PassPlanRow, hadConflict: Bool) {
        var out = existing
        var conflicts: [String] = []

        func mergeField(_ fieldLabel: String, _ a: String, _ b: String, isKeyField: Bool, isStation: Bool = false) -> String {
            let ca = a.trimmingCharacters(in: .whitespacesAndNewlines)
            let cb = b.trimmingCharacters(in: .whitespacesAndNewlines)
            if ca.isEmpty { return cb }
            if cb.isEmpty { return ca }
            let na = isStation ? normalizedStation(ca) : normalizedToken(ca)
            let nb = isStation ? normalizedStation(cb) : normalizedToken(cb)
            if tokensOrNumericEqual(na, nb) {
                return cb.count > ca.count ? cb : ca
            }
            if isKeyField {
                conflicts.append("\(fieldLabel)不一致（\(ca) vs \(cb)）")
            }
            // Keep existing value intact without silently overwriting on conflict; user sees conflict tag
            return ca
        }

        out.orbit = mergeField("圈次", existing.orbit, incoming.orbit, isKeyField: true)
        out.satelliteID = mergeField("卫星ID", existing.satelliteID, incoming.satelliteID, isKeyField: true)
        out.satellite = mergeField("卫星", existing.satellite, incoming.satellite, isKeyField: true)
        out.station = mergeField("地面站", existing.station, incoming.station, isKeyField: true, isStation: true)
        out.start = mergeField("数传开始时间", existing.start, incoming.start, isKeyField: true)
        if tableKind == .spreadsheet {
            out.end = ""
        } else {
            out.end = mergeField("数传结束时间", existing.end, incoming.end, isKeyField: true)
        }
        out.info = mergeField("数传信息", existing.info, incoming.info, isKeyField: false)
        out.status = mergeField("状态", existing.status, incoming.status, isKeyField: true)

        // Preserve richer cells array when no conflict
        if incoming.cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count
            > existing.cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count {
            out.cells = incoming.cells
        }

        // Preserve original photo region if existing lacked one
        if out.region == nil && incoming.region != nil {
            out.region = incoming.region
        }

        // Preserve emergency/test safety flags conservatively
        if existing.testStatusDetected == true || incoming.testStatusDetected == true {
            out.testStatusDetected = true
        }
        if let e1 = existing.emergencyBadge, let e2 = incoming.emergencyBadge, e1 != e2 {
            conflicts.append("应急标记不一致")
        } else {
            out.emergencyBadge = existing.emergencyBadge ?? incoming.emergencyBadge
        }

        // Retain union of existing issues + any new conflict warnings
        var mergedIssues = existing.recognitionIssues ?? []
        for issue in incoming.recognitionIssues ?? [] where !mergedIssues.contains(issue) {
            mergedIssues.append(issue)
        }
        if !conflicts.isEmpty {
            let msg = "待核对：跨页重叠行存在字段冲突（\(conflicts.joined(separator: "；"))），请对照原图确认"
            if !mergedIssues.contains(msg) {
                mergedIssues.append(msg)
            }
        }
        out.recognitionIssues = mergedIssues.isEmpty ? nil : mergedIssues
        return (out, !conflicts.isEmpty)
    }

    private static func satellitesMatch(_ a: PassPlanRow, _ b: PassPlanRow) -> Bool {
        let idA = normalizedToken(a.satelliteID)
        let idB = normalizedToken(b.satelliteID)
        if !idA.isEmpty && !idB.isEmpty {
            return tokensOrNumericEqual(idA, idB)
        }
        let nameA = normalizedToken(a.satellite)
        let nameB = normalizedToken(b.satellite)
        if !nameA.isEmpty && !nameB.isEmpty {
            return tokensOrNumericEqual(nameA, nameB)
        }
        // Cross-check if one side stored ID in `satellite` column
        if !idA.isEmpty && !nameB.isEmpty { return tokensOrNumericEqual(idA, nameB) }
        if !nameA.isEmpty && !idB.isEmpty { return tokensOrNumericEqual(nameA, idB) }
        return false
    }

    private static func planCode(of row: PassPlanRow, index: Int?) -> String? {
        guard let idx = index, idx < row.cells.count else { return nil }
        let clean = normalizedToken(row.cells[idx])
        return clean.isEmpty ? nil : clean
    }

    private static func normalizedHeader(_ s: String) -> String {
        normalizedToken(s)
    }

    private static func normalizedStation(_ s: String) -> String {
        PassPlan.normalizedStationAlias(s).lowercased()
    }

    private static func normalizedToken(_ s: String) -> String {
        let folded = s.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let dashes = "-‐‑‒–—―−﹣－"
        return String(folded.filter { !$0.isWhitespace }.map { dashes.contains($0) ? "-" : $0 }).lowercased()
    }

    /// 精确相等，或双方均为纯数字时忽略前导零（如 JSON 整数 123 与字符串 "00123"）；含字母编号（如 0BO1 vs 0B01）严禁混淆。
    private static func tokensOrNumericEqual(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard !a.isEmpty, !b.isEmpty,
              a.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }),
              b.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }) else {
            return false
        }
        let sa = a.drop(while: { $0 == "0" })
        let sb = b.drop(while: { $0 == "0" })
        return (sa.isEmpty ? "0" : String(sa)) == (sb.isEmpty ? "0" : String(sb))
    }

    private static func normalizedTimeKey(_ s: String) -> String {
        let norm = PassPlan.normalizedTime(s).trimmingCharacters(in: .whitespacesAndNewlines)
        return norm.isEmpty ? normalizedToken(s) : norm
    }

    private static func isCloseSameMinute(_ a: String, _ b: String) -> Bool {
        guard a.count == 19, b.count == 19, a.prefix(16) == b.prefix(16),
              let secA = Int(a.suffix(2)), let secB = Int(b.suffix(2)) else {
            return false
        }
        return secA == 0 || secB == 0 || abs(secA - secB) <= 5
    }

    private static func appendIssue(_ row: PassPlanRow, _ issue: String) -> PassPlanRow {
        var r = row
        var list = r.recognitionIssues ?? []
        if !list.contains(issue) {
            list.append(issue)
        }
        r.recognitionIssues = list
        return r
    }
}
