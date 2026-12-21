import Foundation

/// Pure, cross-platform locator that maps a `PassPlanRow` onto:
/// 1. Relative per-column rectangles inside an already-cropped row strip (offline OCR fast path), OR
/// 2. The exact visual row and per-field bounding rectangles across multi-page Vision `TextBox` results
///    (DeepSeek & multi-photo fallback path), with header-column x-range fallback for blank/garbled fields.
public enum PassPlanFieldLocator: Sendable {
    public enum FieldKey: Hashable, Sendable {
        case satellite
        case satelliteID
        case orbit
        case station
        case start
        case end
        case info
        case status
        case emergency
        case otherCell(Int)
    }

    public struct NormalizedRect: Equatable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var minX: Double { x }
        public var maxX: Double { x + width }
        public var minY: Double { y }
        public var maxY: Double { y + height }
        public var midX: Double { x + width * 0.5 }
        public var midY: Double { y + height * 0.5 }

        public func clamped() -> NormalizedRect? {
            guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else { return nil }
            let x0 = max(0, min(1, x))
            let y0 = max(0, min(1, y))
            let x1 = max(0, min(1, x + width))
            let y1 = max(0, min(1, y + height))
            let w = x1 - x0
            let h = y1 - y0
            guard w > 0.002, h > 0.002 else { return nil }
            return NormalizedRect(x: x0, y: y0, width: w, height: h)
        }
    }

    public struct LocatedRow: Equatable, Sendable {
        public let pageIndex: Int
        public let rowRect: NormalizedRect
        public let fieldRects: [FieldKey: NormalizedRect]
        public let score: Int

        public init(pageIndex: Int, rowRect: NormalizedRect, fieldRects: [FieldKey: NormalizedRect], score: Int) {
            self.pageIndex = pageIndex
            self.rowRect = rowRect
            self.fieldRects = fieldRects
            self.score = score
        }
    }

    // MARK: - 1. Geometric slicing for an existing single-row strip

    /// Slices an already-cropped row strip horizontally into per-field rectangles using geometric column x-positions.
    /// Returns empty when `layout` uses synthetic integer indices (`0, 1, 2, ...`) instead of normalized `0...1` coords.
    public static func stripFieldRects(for row: PassPlanRow, layout: PassPlan.Layout?) -> [FieldKey: NormalizedRect] {
        guard let region = row.region,
              let layout,
              layout.slots.count >= 2,
              region.left.isFinite, region.right.isFinite,
              region.right > region.left else {
            return [:]
        }
        let xs = layout.slots.map(\.x)
        // Exclude synthetic integer column indices from DeepSeek / Excel (0, 1, 2, ...).
        guard xs.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }),
              xs.contains(where: { $0 < 1.0 }),
              zip(xs, xs.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            return [:]
        }

        let span = region.right - region.left
        let pad = 0.015 * span
        var rects: [FieldKey: NormalizedRect] = [:]
        for s in layout.slots.indices {
            guard let key = fieldKey(forSlotIndex: s, in: layout) else { continue }
            let rawLeft = s > 0 ? (xs[s - 1] + xs[s]) * 0.5 : region.left
            let rawRight = s < xs.count - 1 ? (xs[s] + xs[s + 1]) * 0.5 : region.right
            let clampedLeft = max(region.left, min(region.right, rawLeft - pad))
            let clampedRight = max(region.left, min(region.right, rawRight + pad))
            guard clampedRight > clampedLeft else { continue }
            let relX = (clampedLeft - region.left) / span
            let relW = (clampedRight - clampedLeft) / span
            if let rect = NormalizedRect(x: relX, y: 0, width: relW, height: 1).clamped(),
               rects[key] == nil {
                rects[key] = rect
            }
        }
        return rects
    }

    // MARK: - 2. Multi-page Vision TextBox locator

    /// Locates `row` across multi-page Vision `TextBox` arrays and computes both a tight row crop and per-field crops.
    public static func locate(
        row: PassPlanRow,
        layout: PassPlan.Layout?,
        inPages pages: [[PassPlan.TextBox]]
    ) -> LocatedRow? {
        guard !pages.isEmpty else { return nil }

        let targetStart = extractTimeParts(row.start)
        let targetEnd = extractTimeParts(row.end)
        let normStation = normalizedCompact(row.station)
        let stationCore = extractStationCore(normStation)
        let normSatID = normalizedCompact(row.satelliteID)
        let normSat = normalizedCompact(row.satellite)
        let normOrbit = normalizedCompact(row.orbit)
        let normInfo = normalizedCompact(row.info)
        let normStatus = normalizedCompact(row.status)

        let pageLines = pages.map { clusterLines($0) }
        var bestCandidate: (pageIndex: Int, line: VisualLine, score: Int, hits: Int)?

        for (pageIndex, lines) in pageLines.enumerated() {
            for line in lines {
                let text = line.boxes.map { normalizedCompact($0.text) }.joined()
                guard !text.isEmpty else { continue }
                var score = 0
                var hits = 0

                if let full = targetStart.full, text.contains(full) {
                    score += 65
                    hits += 1
                } else if let hhmm = targetStart.hhmm, text.contains(hhmm) {
                    score += 40
                    hits += 1
                }

                if let full = targetEnd.full, text.contains(full) {
                    score += 40
                    hits += 1
                } else if let hhmm = targetEnd.hhmm, text.contains(hhmm) {
                    score += 25
                    hits += 1
                }

                if !normStation.isEmpty && normStation.count >= 2 {
                    if text.contains(normStation) {
                        score += 45
                        hits += 1
                    } else if let core = stationCore, text.contains(core) {
                        score += 25
                        hits += 1
                    }
                }

                if !normSatID.isEmpty && normSatID.count >= 2 && text.contains(normSatID) {
                    score += 45
                    hits += 1
                }

                if !normSat.isEmpty && normSat.count >= 2 && text.contains(normSat) {
                    score += 35
                    hits += 1
                }

                if !normOrbit.isEmpty && line.boxes.contains(where: { boxContainsBoundedToken($0.text, token: normOrbit) }) {
                    score += 30
                    hits += 1
                }

                if !normInfo.isEmpty && normInfo.count >= 2 && text.contains(normInfo) {
                    score += 18
                    hits += 1
                }

                if !normStatus.isEmpty && normStatus.count >= 2 && text.contains(normStatus) {
                    score += 12
                    hits += 1
                }

                for cell in row.cells {
                    let nc = normalizedCompact(cell)
                    if nc.count >= 3 && nc != normStation && nc != normSatID && nc != normSat
                        && nc != targetStart.full && nc != targetEnd.full && text.contains(nc) {
                        score += 10
                    }
                }

                guard (hits >= 2 && score >= 50) || score >= 85 else { continue }
                if let current = bestCandidate {
                    if score > current.score || (score == current.score && hits > current.hits) {
                        bestCandidate = (pageIndex, line, score, hits)
                    }
                } else {
                    bestCandidate = (pageIndex, line, score, hits)
                }
            }
        }

        guard let best = bestCandidate else { return nil }
        let lineMinX = best.line.boxes.map(\.x).min() ?? 0
        let lineMaxX = best.line.boxes.map { $0.x + $0.width }.max() ?? 1
        let lineMinY = best.line.boxes.map(\.y).min() ?? 0
        let lineMaxY = best.line.boxes.map { $0.y + $0.height }.max() ?? 1
        let lineHeight = max(0.012, lineMaxY - lineMinY)

        guard let rowRect = NormalizedRect(
            x: lineMinX - 0.025,
            y: lineMinY - lineHeight * 0.45,
            width: (lineMaxX - lineMinX) + 0.05,
            height: lineHeight * 1.9
        ).clamped() else {
            return nil
        }

        // Derive header column x-ranges from best page, falling back to page 0 (for continuation pages).
        let headerRanges: [Int: (minX: Double, maxX: Double)] = {
            if let layout {
                if let onPage = findHeaderColumnRanges(layout: layout, in: pageLines[best.pageIndex]) {
                    return onPage
                }
                if best.pageIndex > 0, let onFirst = findHeaderColumnRanges(layout: layout, in: pageLines[0]) {
                    return onFirst
                }
            }
            return [:]
        }()

        let fieldRects = buildFieldRects(
            row: row,
            layout: layout,
            bestLine: best.line,
            rowRect: rowRect,
            headerRanges: headerRanges
        )

        return LocatedRow(
            pageIndex: best.pageIndex,
            rowRect: rowRect,
            fieldRects: fieldRects,
            score: best.score
        )
    }

    // MARK: - Private Line Clustering & Field Matching

    private struct VisualLine {
        var boxes: [PassPlan.TextBox]
        var midY: Double
    }

    private static func clusterLines(_ rawBoxes: [PassPlan.TextBox]) -> [VisualLine] {
        let valid = rawBoxes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.height > 0 && $0.width > 0 }
        guard !valid.isEmpty else { return [] }
        let sortedHeights = valid.map(\.height).sorted()
        let medianHeight = sortedHeights[sortedHeights.count / 2]
        let tolerance = max(medianHeight * 0.65, 0.009)

        let sorted = valid.sorted { ($0.y + $0.height * 0.5) < ($1.y + $1.height * 0.5) }
        var lines: [VisualLine] = []
        for box in sorted {
            let cy = box.y + box.height * 0.5
            if let last = lines.last, abs(cy - last.midY) <= tolerance {
                var updated = last
                let count = Double(updated.boxes.count)
                updated.midY = (updated.midY * count + cy) / (count + 1)
                updated.boxes.append(box)
                lines[lines.count - 1] = updated
            } else {
                lines.append(VisualLine(boxes: [box], midY: cy))
            }
        }
        return lines.map { line in
            VisualLine(boxes: line.boxes.sorted { $0.x < $1.x }, midY: line.midY)
        }
    }

    private static func findHeaderColumnRanges(
        layout: PassPlan.Layout,
        in lines: [VisualLine]
    ) -> [Int: (minX: Double, maxX: Double)]? {
        guard !layout.slots.isEmpty else { return nil }
        var bestLine: VisualLine?
        var bestMatches: [Int: Double] = [:]

        for line in lines {
            var matches: [Int: Double] = [:]
            for (slotIndex, slot) in layout.slots.enumerated() {
                let normLabel = normalizedCompact(slot.label)
                guard !normLabel.isEmpty else { continue }
                if let matchedBox = line.boxes.first(where: { box in
                    let nb = normalizedCompact(box.text)
                    guard !nb.isEmpty else { return false }
                    return nb == normLabel || (normLabel.count >= 2 && nb.contains(normLabel)) || (nb.count >= 2 && normLabel.contains(nb))
                }) {
                    matches[slotIndex] = matchedBox.x + matchedBox.width * 0.5
                }
            }
            if matches.count > bestMatches.count {
                bestMatches = matches
                bestLine = line
            }
        }

        guard bestMatches.count >= 2, bestLine != nil else { return nil }
        let ordered = bestMatches.sorted { $0.value < $1.value }
        var ranges: [Int: (minX: Double, maxX: Double)] = [:]
        for (i, item) in ordered.enumerated() {
            let left: Double
            if i > 0 {
                left = (ordered[i - 1].value + item.value) * 0.5
            } else {
                let step = ordered.count > 1 ? (ordered[1].value - item.value) * 0.5 : 0.08
                left = max(0, item.value - step)
            }
            let right: Double
            if i < ordered.count - 1 {
                right = (item.value + ordered[i + 1].value) * 0.5
            } else {
                let step = ordered.count > 1 ? (item.value - ordered[i - 1].value) * 0.5 : 0.08
                right = min(1, item.value + step)
            }
            ranges[item.key] = (minX: max(0, left), maxX: min(1, right))
        }
        return ranges
    }

    private static func buildFieldRects(
        row: PassPlanRow,
        layout: PassPlan.Layout?,
        bestLine: VisualLine,
        rowRect: NormalizedRect,
        headerRanges: [Int: (minX: Double, maxX: Double)]
    ) -> [FieldKey: NormalizedRect] {
        var rects: [FieldKey: NormalizedRect] = [:]
        let boxes = bestLine.boxes

        func makeRect(fromX x0: Double, toX x1: Double, pad: Double = 0.015) -> NormalizedRect? {
            NormalizedRect(x: x0 - pad, y: rowRect.y, width: (x1 - x0) + pad * 2, height: rowRect.height).clamped()
        }

        func makeRect(forIndices indices: [Int]) -> NormalizedRect? {
            guard !indices.isEmpty else { return nil }
            let x0 = indices.map { boxes[$0].x }.min() ?? 0
            let x1 = indices.map { boxes[$0].x + boxes[$0].width }.max() ?? 1
            return makeRect(fromX: x0, toX: x1)
        }

        // Start & End times (with adjacent date box expansion)
        var startMatchedIndices: Set<Int> = []
        if let startIdx = matchTimeBoxIndices(target: row.start, in: boxes, excluding: []) {
            startMatchedIndices = Set(startIdx)
            if let rect = makeRect(forIndices: startIdx) {
                rects[.start] = rect
            }
        }
        if let endIdx = matchTimeBoxIndices(target: row.end, in: boxes, excluding: startMatchedIndices) {
            if let rect = makeRect(forIndices: endIdx) {
                rects[.end] = rect
            }
        }

        // Orbit (bounded token, never inside a timestamp)
        let normOrbit = normalizedCompact(row.orbit)
        if !normOrbit.isEmpty,
           let idx = boxes.indices.first(where: { boxContainsBoundedToken(boxes[$0].text, token: normOrbit) }),
           let rect = makeRect(forIndices: [idx]) {
            rects[.orbit] = rect
        }

        // Text-matched fields (1–3 adjacent boxes)
        let textTargets: [(FieldKey, String)] = [
            (.satellite, row.satellite),
            (.satelliteID, row.satelliteID),
            (.station, row.station),
            (.info, row.info),
            (.status, row.status),
        ]
        for (key, value) in textTargets {
            if let indices = matchSpanIndices(target: value, in: boxes),
               let rect = makeRect(forIndices: indices) {
                rects[key] = rect
            }
        }

        // Emergency badge / column
        if let layout, let emIdx = layout.emergencyIndex, let range = headerRanges[emIdx],
           let rect = makeRect(fromX: range.minX, toX: range.maxX, pad: 0.008) {
            rects[.emergency] = rect
        } else if let idx = boxes.indices.first(where: { i in
            let t = normalizedCompact(boxes[i].text)
            return (t == "应急" || t == "是" || t == "否" || t == "不是") && boxes[i].x < 0.15
        }), let rect = makeRect(forIndices: [idx]) {
            rects[.emergency] = rect
        }

        // Other columns
        if let layout {
            for s in layout.slots.indices where layout.slots[s].column == nil && s != layout.emergencyIndex {
                let value = row.cells.indices.contains(s) ? row.cells[s] : ""
                if let indices = matchSpanIndices(target: value, in: boxes),
                   let rect = makeRect(forIndices: indices) {
                    rects[.otherCell(s)] = rect
                }
            }
        }

        // Header column x-range fallback for blank or garbled/unmatched fields
        if let layout {
            for s in layout.slots.indices {
                guard let key = fieldKey(forSlotIndex: s, in: layout),
                      rects[key] == nil,
                      let range = headerRanges[s],
                      let rect = makeRect(fromX: range.minX, toX: range.maxX, pad: 0.006) else {
                    continue
                }
                rects[key] = rect
            }
        }

        return rects
    }

    private static func fieldKey(forSlotIndex index: Int, in layout: PassPlan.Layout) -> FieldKey? {
        if index == layout.emergencyIndex { return .emergency }
        guard layout.slots.indices.contains(index) else { return nil }
        if let col = layout.slots[index].column {
            switch col {
            case .satellite: return .satellite
            case .satelliteID: return .satelliteID
            case .orbit: return .orbit
            case .station: return .station
            case .start: return .start
            case .end: return .end
            case .info: return .info
            case .status: return .status
            case .number: return nil
            }
        }
        return .otherCell(index)
    }

    private static func matchTimeBoxIndices(
        target: String,
        in boxes: [PassPlan.TextBox],
        excluding: Set<Int>
    ) -> [Int]? {
        let parts = extractTimeParts(target)
        guard parts.full != nil || parts.hhmm != nil else { return nil }

        var matchedIdx: Int?
        if let full = parts.full {
            matchedIdx = boxes.indices.first { !excluding.contains($0) && normalizedCompact(boxes[$0].text).contains(full) }
        }
        if matchedIdx == nil, let hhmm = parts.hhmm {
            matchedIdx = boxes.indices.first { !excluding.contains($0) && normalizedCompact(boxes[$0].text).contains(hhmm) }
        }
        guard let core = matchedIdx else { return nil }
        var indices = [core]

        // Include immediately adjacent date box to the left (e.g. "2026-12-20" + "09:15:00")
        if core > 0, !excluding.contains(core - 1) {
            let prev = boxes[core - 1]
            let curr = boxes[core]
            let gap = curr.x - (prev.x + prev.width)
            if gap >= -0.01 && gap <= 0.05 && looksLikeDateToken(prev.text) {
                indices.insert(core - 1, at: 0)
            }
        }
        return indices
    }

    private static func matchSpanIndices(target: String, in boxes: [PassPlan.TextBox]) -> [Int]? {
        let nt = normalizedCompact(target)
        guard nt.count >= 2 else { return nil }

        // 1. Direct single-box exact or contains match
        if let single = boxes.indices.first(where: { normalizedCompact(boxes[$0].text) == nt }) {
            return [single]
        }
        if let single = boxes.indices.first(where: { normalizedCompact(boxes[$0].text).contains(nt) }) {
            return [single]
        }

        // 2. Span of 2–3 adjacent boxes whose concatenated normalized text matches/contains target
        for spanLen in 2...3 where spanLen <= boxes.count {
            for start in 0...(boxes.count - spanLen) {
                let end = start + spanLen
                let joined = boxes[start..<end].map { normalizedCompact($0.text) }.joined()
                if joined.contains(nt) {
                    return Array(start..<end)
                }
            }
        }

        // 3. Single box with substantial overlap (e.g. OCR slightly clipped a char or suffix)
        var best: (idx: Int, ratio: Double)?
        for i in boxes.indices {
            let nb = normalizedCompact(boxes[i].text)
            guard nb.count >= 2 else { continue }
            if nt.contains(nb) {
                let ratio = Double(nb.count) / Double(nt.count)
                if ratio >= 0.55 && (best == nil || ratio > best!.ratio) {
                    best = (i, ratio)
                }
            }
        }
        return best.map { [$0.idx] }
    }

    private static func extractTimeParts(_ raw: String) -> (full: String?, hhmm: String?) {
        let norm = normalizedCompact(raw)
        guard !norm.isEmpty else { return (nil, nil) }
        let fullRegex = #"\d{2}:\d{2}:\d{2}"#
        let hhmmRegex = #"\d{2}:\d{2}"#
        let full = norm.range(of: fullRegex, options: .regularExpression).map { String(norm[$0]) }
        let hhmm = norm.range(of: hhmmRegex, options: .regularExpression).map { String(norm[$0]) }
        return (full, hhmm)
    }

    private static func looksLikeDateToken(_ raw: String) -> Bool {
        let t = normalizedCompact(raw)
        return t.range(of: #"(20\d{2}[-/\.])?\d{1,2}[-/\.]\d{1,2}"#, options: .regularExpression) != nil
    }

    private static func boxContainsBoundedToken(_ raw: String, token: String) -> Bool {
        guard !token.isEmpty else { return false }
        let t = normalizedCompact(raw)
        // Avoid matching pure orbit numbers inside timestamps like 2026-12-20 or 09:15:00
        if t.contains(":") || t.range(of: #"20\d{2}-\d{2}"#, options: .regularExpression) != nil {
            return false
        }
        if t == token { return true }
        let pattern = "(?<![0-9a-z])" + NSRegularExpression.escapedPattern(for: token) + "(?![0-9a-z])"
        return t.range(of: pattern, options: .regularExpression) != nil
    }

    private static func extractStationCore(_ normStation: String) -> String? {
        guard normStation.count >= 4 else { return nil }
        if let dash = normStation.lastIndex(of: "-") {
            let suffix = String(normStation[normStation.index(after: dash)...])
            if suffix.count >= 2 { return suffix }
        }
        return String(normStation.suffix(min(4, normStation.count)))
    }

    private static func normalizedCompact(_ s: String) -> String {
        let folded = s.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let dashes = "-‐‑‒–—―−﹣－_"
        return String(folded.filter { !$0.isWhitespace }.map { dashes.contains($0) ? "-" : $0 }).lowercased()
    }
}
