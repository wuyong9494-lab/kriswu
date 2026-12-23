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
        return t.contains("计划编号") || t.contains("任务编号") || t.contains("计划id") || t.contains("任务id")
            || t.contains("计划号") || t.contains("任务号") || t.contains("作业编号")
            || t.contains("计划编码") || t.contains("任务编码") || t == "编号"
    }

    /// 判断列是否为会随截图/页码变化而不代表任务身份差异的辅助列（序号、行号、创建时间、裸「编号」等）。
    /// 明确的「计划编号/任务编号/计划号」等保留在去重键里，不被忽略。
    public static func isVolatileAuxiliaryHeader(_ label: String) -> Bool {
        if isCreatedTimeHeader(label) { return true }
        let t = normalizedHeader(label)
        if t.contains("计划编号") || t.contains("任务编号") || t.contains("计划id") || t.contains("任务id")
            || t.contains("计划号") || t.contains("任务号") || t.contains("作业编号")
            || t.contains("计划编码") || t.contains("任务编码") {
            return false
        }
        return t == "序号" || t == "no" || t == "no." || t == "#" || t == "行号" || t == "index" || t == "编号"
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

    /// Deduplicates overlapping rows across consecutive burst photos and unambiguous exact duplicates on the same page:
    /// - Priority 1: `计划编号` (plan code cell)
    /// - Priority 2A: Strong composite key `(satellite, station, orbit, startTime)` + compatible channel
    /// - Priority 2B: Exact-second physical uniqueness `(station, satellite, exact startTime)` catching 1-digit orbit OCR typos
    /// - Priority 2C: Same-orbit close-time match (`<= 5s` or dropped seconds) catching first-row / non-adjacent overlaps
    /// - Priority 2D: Exact-second 1-char station OCR typo match with matching orbit & satellite
    /// - Priority 3: Adjacent-row overlap context bridge
    /// - Same-page pass: only removes unambiguous exact duplicates via `exactDuplicateKey` (same exclusion status)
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
            var samePageExactKeys: [ExactDuplicateKey: Int] = [:]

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
                        layout: layout,
                        tableKind: tableKind
                    )
                    if merged.hadConflict {
                        conflictCount += 1
                    }
                    result[matchIdx] = merged.row
                    if let key = exactDuplicateKey(for: result[matchIdx], layout: layout),
                       samePageExactKeys[key] == nil {
                        samePageExactKeys[key] = matchIdx
                    }
                } else if let key = exactDuplicateKey(for: row, layout: layout),
                          let existingIdx = samePageExactKeys[key],
                          PassPlan.isExcludedFromSending(result[existingIdx]) == PassPlan.isExcludedFromSending(row) {
                    mergedCount += 1
                    let merged = mergeDuplicateRow(
                        existing: result[existingIdx],
                        incoming: row,
                        layout: layout,
                        tableKind: tableKind
                    )
                    if merged.hadConflict {
                        conflictCount += 1
                    }
                    result[existingIdx] = merged.row
                } else {
                    let insertedIdx = result.count
                    result.append(row)
                    if let key = exactDuplicateKey(for: row, layout: layout) {
                        samePageExactKeys[key] = insertedIdx
                    }
                }
            }
        }
        return (result, mergedCount, conflictCount)
    }

    public struct ExactDuplicateKey: Hashable, Sendable {
        public let station: String
        public let satellite: String
        public let orbit: String
        public let start: String
        public let end: String
        public let info: String
        public let status: String
        public let otherCells: [String]
    }

    /// 构造统一的归一化精确去重键（忽略 `序号` / `No.` / `行号` / `创建时间` / 裸 `编号` 等易变辅助列，
    /// 保留明确 `计划编号`、不同通道与状态差异；`test` 行及关键字段缺失行返回 `nil`）。
    public static func exactDuplicateKey(for row: PassPlanRow, layout: PassPlan.Layout? = nil) -> ExactDuplicateKey? {
        if PassPlan.isExcludedFromSending(row) { return nil }
        let station = normalizedStationForDedup(row.station)
        let rawSat = row.satelliteID.isEmpty ? row.satellite : row.satelliteID
        let satellite = satelliteCompactKey(rawSat)
        let normStart = normalizedTimeKey(row.start)
        let normEnd = normalizedTimeKey(row.end)
        guard !station.isEmpty, !satellite.isEmpty, PassPlan.isValidTime(normStart) else { return nil }
        let validEnd = PassPlan.isValidTime(normEnd) && normEnd > normStart
        guard normEnd.isEmpty || validEnd else { return nil }
        let other = layout?.slots.enumerated().compactMap { i, slot -> String? in
            guard slot.column == nil, !isVolatileAuxiliaryHeader(slot.label) else { return nil }
            return row.cells.indices.contains(i) ? normalizedToken(row.cells[i]) : ""
        } ?? []
        return ExactDuplicateKey(
            station: station,
            satellite: satellite,
            orbit: normalizedNumericToken(row.orbit),
            start: normStart,
            end: normEnd,
            info: normalizedToken(row.info),
            status: normalizedToken(row.status),
            otherCells: other
        )
    }

    /// 一键清理完全重复行（使用与 `PassPlan.reviewIssues` 相同的重复判定口径，仅对可发送行去重，
    /// 保留更完整的一条并永不误删不同通道或不同时间的计划；供用户主动确认清理）。
    public static func removingExactDuplicateRows(
        _ rows: [PassPlanRow],
        layout: PassPlan.Layout? = nil
    ) -> (rows: [PassPlanRow], removedCount: Int) {
        var kept: [PassPlanRow] = []
        kept.reserveCapacity(rows.count)
        var seenKeyToOutputIndex: [ExactDuplicateKey: Int] = [:]
        var removedCount = 0

        for row in rows {
            guard let key = exactDuplicateKey(for: row, layout: layout) else {
                kept.append(row)
                continue
            }
            if let existingIdx = seenKeyToOutputIndex[key] {
                // 保留原图切片或字段更完整的那一条
                if kept[existingIdx].region == nil && row.region != nil {
                    kept[existingIdx].region = row.region
                }
                if row.emergencyBadge == true {
                    kept[existingIdx].emergencyBadge = true
                }
                if row.cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count
                    > kept[existingIdx].cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count {
                    kept[existingIdx].cells = row.cells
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
            || t.contains("计划号") || t.contains("任务号") || t.contains("作业编号")
            || t.contains("计划编码") || t.contains("任务编码")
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

        let inStart = normalizedTimeKey(incoming.start)
        let inStation = normalizedStationForDedup(incoming.station)
        let inOrbit = normalizedToken(incoming.orbit)
        let inCode = codeColumn.flatMap { planCode(of: incoming, index: $0.index) }

        func codeCompatible(_ old: PassPlanRow) -> Bool {
            guard let col = codeColumn, col.isExplicitPlanCode,
                  let c1 = planCode(of: old, index: col.index),
                  let c2 = inCode else { return true }
            return tokensOrNumericEqual(c1, c2)
        }

        // Priority 1: Exact `计划编号` match across previous pages
        if let col = codeColumn, let incomingCode = inCode {
            let candidates = (0..<priorBoundary).filter { idx in
                guard !alreadyMatched.contains(idx),
                      let oldCode = planCode(of: existing[idx], index: col.index),
                      tokensOrNumericEqual(oldCode, incomingCode) else { return false }
                // 裸「编号」列偶尔是逐页重置的 1..500 序号：需至少满足开始时间/卫星/地面站之一相符，防止吞掉续页数据。
                if !col.isExplicitPlanCode, let n = Int(incomingCode), (1...500).contains(n) {
                    let sameStart = normalizedTimeKey(existing[idx].start) == inStart
                    let sameStation = normalizedStationForDedup(existing[idx].station) == inStation
                    let sameSat = satellitesMatch(existing[idx], incoming)
                    return sameStart || sameStation || sameSat
                }
                return true
            }
            if let chosen = chooseBestMatch(candidates, lastMatchedPriorIndex: lastMatchedPriorIndex) {
                return chosen
            }
        }

        // Priority 2: Composite key checks (STRICT RULE: NEVER match on `startTime` alone!)
        guard !inStart.isEmpty, !inStation.isEmpty else { return nil }

        var strongMatches: [Int] = []
        var exactSecondOrbitTypoMatches: [Int] = []
        var sameOrbitCloseTimeMatches: [Int] = []
        var exactSecondStationTypoMatches: [Int] = []

        for idx in 0..<priorBoundary where !alreadyMatched.contains(idx) {
            let old = existing[idx]
            guard codeCompatible(old) else { continue }
            guard satellitesMatch(old, incoming) else { continue }
            guard channelsCompatible(old.info, incoming.info) else { continue }

            let oldStart = normalizedTimeKey(old.start)
            let oldStation = normalizedStationForDedup(old.station)
            let oldOrbit = normalizedToken(old.orbit)
            let exactStart = oldStart == inStart
            let exactStation = oldStation == inStation
            let orbitsPresentAndMatch = !oldOrbit.isEmpty && !inOrbit.isEmpty && tokensOrNumericEqual(oldOrbit, inOrbit)
            let orbitCompatible = oldOrbit.isEmpty || inOrbit.isEmpty || orbitsPresentAndMatch

            if exactStart && exactStation {
                if orbitCompatible {
                    // Priority 2A: exact time + station + satellite + compatible orbit & channel
                    strongMatches.append(idx)
                } else if PassPlan.isValidTime(inStart) {
                    // Priority 2B: exact-second physical uniqueness catches 1-digit orbit OCR typo on ANY overlapping row
                    exactSecondOrbitTypoMatches.append(idx)
                }
            } else if exactStation && orbitsPresentAndMatch && isCloseStartTime(oldStart, inStart) {
                // Priority 2C: same orbit + station + satellite with dropped seconds / <=5s drift (including first row!)
                sameOrbitCloseTimeMatches.append(idx)
            } else if exactStart && PassPlan.isValidTime(inStart) && orbitsPresentAndMatch
                && stationsRoughlyMatch(old.station, incoming.station) {
                // Priority 2D: exact-second same orbit & satellite with 1-char station OCR typo (e.g. 驭星 vs 取星)
                exactSecondStationTypoMatches.append(idx)
            }
        }

        if let chosen = chooseBestMatch(strongMatches, lastMatchedPriorIndex: lastMatchedPriorIndex) {
            return chosen
        }
        if let chosen = chooseBestMatch(exactSecondOrbitTypoMatches, lastMatchedPriorIndex: lastMatchedPriorIndex) {
            return chosen
        }
        if let chosen = chooseBestMatch(sameOrbitCloseTimeMatches, lastMatchedPriorIndex: lastMatchedPriorIndex) {
            return chosen
        }
        if let chosen = chooseBestMatch(exactSecondStationTypoMatches, lastMatchedPriorIndex: lastMatchedPriorIndex) {
            return chosen
        }

        // Priority 3: Adjacent-row overlap context bridge.
        // 当已连续命中跨页重叠区时，若紧邻下一行因照片边缘轻微虚焦导致秒数丢失（:00 vs :12）或圈号差 1 位，
        // 只要地面站、卫星身份、通道均相容且开始时间接近（或同圈号），仍归并到重叠行并标出字段冲突供核对，
        // 避免残留一条多余的重复行阻断发送。
        if let last = lastMatchedPriorIndex {
            let nextIdx = last + 1
            if nextIdx < priorBoundary && !alreadyMatched.contains(nextIdx) {
                let old = existing[nextIdx]
                let sameStation = normalizedStationForDedup(old.station) == inStation
                let sameSat = satellitesMatch(old, incoming)
                if sameStation && sameSat && channelsCompatible(old.info, incoming.info) && codeCompatible(old) {
                    let oldStart = normalizedTimeKey(old.start)
                    let oldOrbit = normalizedToken(old.orbit)
                    let orbitCompatible = oldOrbit.isEmpty || inOrbit.isEmpty || tokensOrNumericEqual(oldOrbit, inOrbit)
                    if oldStart == inStart {
                        return nextIdx
                    }
                    if orbitCompatible, isCloseStartTime(oldStart, inStart) {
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
        layout: PassPlan.Layout?,
        tableKind: PassPlanTableKind
    ) -> (row: PassPlanRow, hadConflict: Bool) {
        var out = existing
        var conflicts: [String] = []

        func mergeField(_ fieldLabel: String, _ a: String, _ b: String,
                        isKeyField: Bool, normalizer: ((String) -> String)? = nil) -> String {
            let ca = a.trimmingCharacters(in: .whitespacesAndNewlines)
            let cb = b.trimmingCharacters(in: .whitespacesAndNewlines)
            if ca.isEmpty { return cb }
            if cb.isEmpty { return ca }
            let normalize = normalizer ?? Self.normalizedToken
            let na = normalize(ca)
            let nb = normalize(cb)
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
        out.satelliteID = mergeField("卫星ID", existing.satelliteID, incoming.satelliteID,
                                     isKeyField: true, normalizer: satelliteCompactKey)
        out.satellite = mergeField("卫星", existing.satellite, incoming.satellite,
                                   isKeyField: true, normalizer: satelliteCompactKey)
        out.station = mergeField("地面站", existing.station, incoming.station,
                                 isKeyField: true, normalizer: normalizedStationForDedup)
        out.start = mergeField("数传开始时间", existing.start, incoming.start,
                               isKeyField: true, normalizer: normalizedTimeKey)
        if tableKind == .spreadsheet {
            out.end = ""
        } else {
            out.end = mergeField("数传结束时间", existing.end, incoming.end,
                                 isKeyField: true, normalizer: normalizedTimeKey)
        }
        out.info = mergeField("数传信息", existing.info, incoming.info, isKeyField: false)
        out.status = mergeField("状态", existing.status, incoming.status, isKeyField: true)

        let e1 = PassPlan.emergencyColumnValue(existing, layout: layout)
        let e2 = PassPlan.emergencyColumnValue(incoming, layout: layout)

        // Preserve richer cells array when no conflict
        if incoming.cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count
            > existing.cells.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count {
            out.cells = incoming.cells
        }

        if let idx = layout?.emergencyIndex {
            if let v1 = e1, let v2 = e2, v1 != v2 {
                conflicts.append("是否应急不一致（\(v1 ? "是" : "不是") vs \(v2 ? "是" : "不是")）")
                if existing.cells.indices.contains(idx) {
                    while out.cells.count <= idx { out.cells.append("") }
                    out.cells[idx] = existing.cells[idx]
                }
            } else if e1 != nil && e2 == nil, existing.cells.indices.contains(idx) {
                while out.cells.count <= idx { out.cells.append("") }
                out.cells[idx] = existing.cells[idx]
            } else if e1 == nil && e2 != nil, incoming.cells.indices.contains(idx) {
                while out.cells.count <= idx { out.cells.append("") }
                out.cells[idx] = incoming.cells[idx]
            }
        }

        // Preserve original photo region if existing lacked one
        if out.region == nil && incoming.region != nil {
            out.region = incoming.region
        }

        // Preserve emergency/test safety flags conservatively
        if existing.testStatusDetected == true || incoming.testStatusDetected == true {
            out.testStatusDetected = true
        }
        if let b1 = existing.emergencyBadge, let b2 = incoming.emergencyBadge, b1 != b2 {
            out.emergencyBadge = true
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
        let idA = satelliteCompactKey(a.satelliteID)
        let idB = satelliteCompactKey(b.satelliteID)
        if !idA.isEmpty && !idB.isEmpty {
            return tokensOrNumericEqual(idA, idB)
        }
        let nameA = satelliteCompactKey(a.satellite)
        let nameB = satelliteCompactKey(b.satellite)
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

    /// 去重专用地面站归一化：统一全角、空白、破折号及下划线为 `-`，并移除末尾数字编号前导零（如 `喀什-01` → `喀什-1`）。
    public static func normalizedStationForDedup(_ s: String) -> String {
        let base = normalizedStation(s).replacingOccurrences(of: "_", with: "-")
        guard !base.isEmpty else { return "" }
        let chars = Array(base)
        var split = chars.count
        while split > 0, let ascii = chars[split - 1].asciiValue, (48...57).contains(ascii) {
            split -= 1
        }
        guard split < chars.count else { return base }
        let prefix = String(chars[..<split])
        let digits = String(chars[split...])
        let stripped = digits.drop(while: { $0 == "0" })
        return prefix + (stripped.isEmpty ? "0" : String(stripped))
    }

    private static func trailingDigits(of s: String) -> String {
        let chars = Array(s)
        var split = chars.count
        while split > 0, let ascii = chars[split - 1].asciiValue, (48...57).contains(ascii) {
            split -= 1
        }
        return split < chars.count ? String(chars[split...]) : ""
    }

    /// 精确匹配，或（长度 ≥ 4、末尾数字编号一致、编辑距离 == 1）容忍长站名 OCR 单字错识（如 `航天驭星-喀什01` vs `航天取星-喀什01`）。
    private static func stationsRoughlyMatch(_ a: String, _ b: String) -> Bool {
        let na = normalizedStationForDedup(a)
        let nb = normalizedStationForDedup(b)
        guard !na.isEmpty, !nb.isEmpty else { return false }
        if na == nb { return true }
        guard na.count >= 4, nb.count >= 4 else { return false }
        let digitsA = trailingDigits(of: na)
        let digitsB = trailingDigits(of: nb)
        if !digitsA.isEmpty || !digitsB.isEmpty {
            guard digitsA == digitsB else { return false }
        }
        return editDistanceIsOne(Array(na), Array(nb))
    }

    private static func editDistanceIsOne(_ a: [Character], _ b: [Character]) -> Bool {
        if a.count == b.count {
            var diffs = 0
            for (x, y) in zip(a, b) where x != y {
                diffs += 1
                if diffs > 1 { return false }
            }
            return diffs == 1
        }
        let shorter = a.count < b.count ? a : b
        let longer = a.count < b.count ? b : a
        guard longer.count == shorter.count + 1 else { return false }
        var i = 0
        var j = 0
        var skipped = false
        while i < shorter.count {
            if shorter[i] == longer[j] {
                i += 1
            } else {
                guard !skipped else { return false }
                skipped = true
            }
            j += 1
        }
        return true
    }

    /// 卫星标识归一化：去除连字符与下划线（如 `JL1GF03D-01` == `JL1GF03D01`），严禁混淆 `0BO1` 与 `0B01`。
    static func satelliteCompactKey(_ s: String) -> String {
        normalizedToken(s).filter { $0 != "-" && $0 != "_" }
    }

    /// 通道兼容性检查：不同通道（如 `通道1` vs `通道2`）绝不合并；同通道的单位/写法差异（如 `通道1:900M` vs `通道1:900Mbps`）兼容合并。
    private static func channelsCompatible(_ a: String, _ b: String) -> Bool {
        let na = normalizedToken(a)
        let nb = normalizedToken(b)
        if na.isEmpty || nb.isEmpty || na == nb { return true }
        let markersA = channelMarkers(in: na)
        let markersB = channelMarkers(in: nb)
        if !markersA.isEmpty && !markersB.isEmpty {
            return markersA == markersB
        }
        let ua = stripRateUnits(na)
        let ub = stripRateUnits(nb)
        if ua == ub { return true }
        if markersA.isEmpty && markersB.isEmpty {
            return ua.contains(ub) || ub.contains(ua)
        }
        return false
    }

    private static func channelMarkers(in normalized: String) -> Set<String> {
        let pattern = #"通道\d+|信道\d+|ch\d+|[ab]通道|[左右]旋"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let ns = normalized as NSString
        var markers = Set<String>()
        for match in regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length)) {
            markers.insert(ns.substring(with: match.range))
        }
        return markers
    }

    private static func stripRateUnits(_ s: String) -> String {
        s.replacingOccurrences(of: #"(mbps|kbps|gbps|bps|mhz|ghz|m)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "：", with: ":")
    }

    private static func normalizedToken(_ s: String) -> String {
        let folded = s.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let dashes = "-‐‑‒–—―−﹣－"
        return String(folded.filter { !$0.isWhitespace }.map { dashes.contains($0) ? "-" : $0 }).lowercased()
    }

    private static func normalizedNumericToken(_ s: String) -> String {
        let t = normalizedToken(s)
        guard !t.isEmpty,
              t.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }) else {
            return t
        }
        let stripped = t.drop(while: { $0 == "0" })
        return stripped.isEmpty ? "0" : String(stripped)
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

    private static func isCloseStartTime(_ a: String, _ b: String) -> Bool {
        if isCloseSameMinute(a, b) { return true }
        guard let da = parseStandardDate(a), let db = parseStandardDate(b) else { return false }
        return abs(da.timeIntervalSince(db)) <= 5.0
    }

    private static func parseStandardDate(_ s: String) -> Date? {
        guard s.count == 19 else { return nil }
        let chars = Array(s)
        guard chars[4] == "-", chars[7] == "-", chars[10] == " ", chars[13] == ":", chars[16] == ":" else {
            return nil
        }
        guard let year = Int(String(chars[0..<4])),
              let month = Int(String(chars[5..<7])),
              let day = Int(String(chars[8..<10])),
              let hour = Int(String(chars[11..<13])),
              let minute = Int(String(chars[14..<16])),
              let second = Int(String(chars[17..<19])) else {
            return nil
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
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
