import CoreImage
import UIKit
import UniformTypeIdentifiers
import Vision

/// 读数传计划：照片用手机自带的文字识别（不联网），表格文件、复制的表格直接读
enum PlanReader {
    enum Failure: LocalizedError {
        case noText, noTable
        var errorDescription: String? {
            switch self {
            case .noText: return "照片里没认出字：靠近一点、对准表格、别反光，再拍一张"
            case .noTable: return "没认出表头（卫星名称、地面站、数传开始时间这几列），表格要拍全表头那一行"
            }
        }
    }

    /// 怎么认（测试里比较几种设置；App 里都用 standard）
    struct Settings: Sendable {
        /// 不跳过小字：系统默认跳过不到图高 1/32 的字，一张照片里几十行的表，每行的字都比这小
        var smallText = true
        /// 按中文、英文的词纠正认错的字（表头、运营商名、站名开头当词库）
        var languageCorrection = true
        /// iOS 26 起也让系统直接按格子认表格，用它核对站名
        var tables = true
        /// 每张照片认几遍、每遍怎么认，几遍拼出来的一行行对着挑（哪种认法好看照片：密密麻麻的 Excel 分段认好，
        /// 有的网页照片分段认反而漏行、整张认好，摩尔纹重的去一下纹好）
        var passes = Pass.all
        /// 仅测试显式开启：输出阶段、尺寸、计数和耗时，不记录识别文字。
        var diagnostics = false

        struct Pass: Sendable, Hashable {
            /// 很长的图切成上下几段分别认
            var split = true
            /// 认之前轻轻模糊一下，压掉拍屏幕的摩尔纹
            var smooth = false

            static let all = [Pass(), Pass(smooth: true), Pass(split: false)]
        }

        static let standard = Settings()
    }

    /// 拆格复识的整张照片预算。先公平分给各 pass，再在该 pass 的各段间按顺序分配。
    /// 各段拿自己的固定份额，前段不会耗尽后段的复识额度。
    static func splitRereadBudgets(total: Int, stripCounts: [Int]) -> [[Int]] {
        let counts = stripCounts.map { max(0, $0) }
        let active = counts.indices.filter { counts[$0] > 0 }
        var result = counts.map { [Int](repeating: 0, count: $0) }
        let passShares = equalShares(total: max(0, total), count: active.count)
        for (offset, pass) in active.enumerated() {
            result[pass] = equalShares(total: passShares[offset], count: counts[pass])
        }
        return result
    }

    private static func equalShares(total: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let share = total / count, extra = total % count
        return (0..<count).map { share + ($0 < extra ? 1 : 0) }
    }

    struct SplitRereadBudget: Sendable {
        let limit: Int
        private(set) var used = 0
        var remaining: Int { limit - used }

        init(limit: Int) { self.limit = max(0, limit) }

        /// 拆一组必须够这一整组的额度；额度不足时一个也不花，保留原始 OCR 框。
        mutating func reserve(groupSize: Int) -> Bool {
            guard groupSize > 0, groupSize <= remaining else { return false }
            used += groupSize
            return true
        }
    }

    private struct Trace: Sendable {
        let enabled: Bool
        let stage: String
        let began: Date

        init(_ enabled: Bool, _ stage: String, _ details: String = "") {
            self.enabled = enabled
            self.stage = stage
            began = Date()
            if enabled { print("OCRSTAGE|\(stage)|start|\(details)") }
        }

        func end(_ details: String = "") {
            guard enabled else { return }
            let seconds = String(format: "%.3f", Date().timeIntervalSince(began))
            print("OCRSTAGE|\(stage)|end|seconds=\(seconds)|\(details)")
        }
    }

    private final class SendableCIContext: @unchecked Sendable {
        static let shared = SendableCIContext()
        let context = CIContext(options: [.cacheIntermediates: false])
    }

    private struct SendableImageBox: @unchecked Sendable {
        let image: UIImage
    }

    private struct PageOCRPayload: Sendable {
        let page: Int
        let picture: CGImage
        let readings: [[PassPlan.TextBox]]
        let table: PassPlan.Reading?
    }

    private struct PageFinalPayload: Sendable {
        let page: Int
        let rows: [PassPlanRow]
        let found: PassPlan.Layout
        let pageHasOwnHeader: Bool
        let header: PassPlan.Region?
        let strips: [PassPlan.Region: Data]
    }

    /// 几张照片（计划长、往下翻着拍的）→ 合成一份。第一张要拍到表头；后面几张没拍到表头的，按前一张的列分。
    /// 网页上的表、电脑上打开的导出 Excel 都行：拍到什么表头，发出去的表就是什么表头。
    /// rules：运营商对照表（站名开头给文字识别当词库）
    static func read(pages images: [UIImage], rules: [PassPlan.OperatorRule] = [],
                     settings: Settings = .standard,
                     includeOriginalStrips: Bool = true,
                     onProgress: (@Sendable (String) async -> Void)? = nil) async throws -> PassPlan.Reading {
        try Task.checkCancellation()
        let words = PassPlan.vocabulary(rules)
        let totalPages = images.count
        guard totalPages > 0 else { throw Failure.noText }

        // Stage A: Upright + Vision OCR + iOS 26 Table OCR (independent across pages -> bounded concurrency = 2)
        if totalPages > 1 {
            await onProgress?("正在并行离线识字（0/\(totalPages) 张）…")
        }
        let imageBoxes = images.map(SendableImageBox.init)
        var ocrPayloads = Array<PageOCRPayload?>(repeating: nil, count: totalPages)
        let ocrConcurrency = min(2, totalPages)
        var completedOCR = 0
        try await withThrowingTaskGroup(of: PageOCRPayload?.self) { group in
            var nextIndex = 0
            for _ in 0..<ocrConcurrency {
                let page = nextIndex
                nextIndex += 1
                let box = imageBoxes[page]
                group.addTask {
                    try Task.checkCancellation()
                    guard let picture = upright(box.image) else { return nil }
                    let pageTrace = Trace(settings.diagnostics, "page\(page).ocr", "size=\(picture.width)x\(picture.height)")
                    defer { pageTrace.end() }
                    let readings = try await boxes(of: picture, words: words, settings: settings)
                    var table: PassPlan.Reading? = nil
                    if #available(iOS 26.0, *), settings.tables {
                        table = await tableReading(in: picture, words: words, settings: settings)
                    }
                    return PageOCRPayload(page: page, picture: picture, readings: readings, table: table)
                }
            }
            while let payload = try await group.next() {
                if let payload {
                    ocrPayloads[payload.page] = payload
                }
                completedOCR += 1
                if totalPages > 1 {
                    await onProgress?("正在并行离线识字（\(completedOCR)/\(totalPages) 张）…")
                }
                if nextIndex < totalPages {
                    let page = nextIndex
                    nextIndex += 1
                    let box = imageBoxes[page]
                    group.addTask {
                        try Task.checkCancellation()
                        guard let picture = upright(box.image) else { return nil }
                        let pageTrace = Trace(settings.diagnostics, "page\(page).ocr", "size=\(picture.width)x\(picture.height)")
                        defer { pageTrace.end() }
                        let readings = try await boxes(of: picture, words: words, settings: settings)
                        var table: PassPlan.Reading? = nil
                        if #available(iOS 26.0, *), settings.tables {
                            table = await tableReading(in: picture, words: words, settings: settings)
                        }
                        return PageOCRPayload(page: page, picture: picture, readings: readings, table: table)
                    }
                }
            }
        }
        try Task.checkCancellation()

        // Stage B (lightweight CPU, strictly ordered by page): parse passes & carry column positions forward
        struct ParsedPage: Sendable {
            let page: Int
            let picture: CGImage
            let result: PassPlan.Reading
            let pageReadings: [PassPlan.Reading]
            let found: PassPlan.Layout
            let pageHasOwnHeader: Bool
            let table: PassPlan.Reading?
        }

        var sawText = false
        /// 没拍到表头的照片按这个分列（照片里的左右位置）
        var positions: PassPlan.Layout?
        var parsedPages: [ParsedPage] = []
        var firstHeaderPage: Int? = nil

        for page in 0..<totalPages {
            guard let payload = ocrPayloads[page] else { continue }
            let readings = payload.readings
            sawText = sawText || readings.contains { !$0.isEmpty }
            let parseTrace = Trace(settings.diagnostics, "parse\(page)", "readings=\(readings.count)")
            if settings.diagnostics {
                let unshared = readings.map { PassPlan.read($0, fallback: positions) }
                print("OCRPARSES|page=\(page)|unsharedRows=\(unshared.map { $0.rows.count })|headers=\(unshared.map { $0.header != nil })")
            }
            let pageReadings = PassPlan.readPasses(readings, fallback: positions, rules: rules)
            parseTrace.end("rows=\(pageReadings.map { $0.rows.count })|headers=\(pageReadings.map { $0.header != nil })")
            let combineTrace = Trace(settings.diagnostics, "combine\(page)", "readings=\(pageReadings.count)")
            var result = PassPlan.combine(pageReadings, rules: rules)
            combineTrace.end("rows=\(result.rows.count)")

            let geometric: PassPlan.Reading? = result.header != nil ? result : pageReadings.filter { $0.header != nil }
                .max { PassPlan.score($0, rules: rules) < PassPlan.score($1, rules: rules) }
            let pageHasOwnHeader = (geometric?.header != nil) || (result.header != nil)
            if let latest = geometric?.layout { positions = PassPlanBurstEngine.sanitizedLayout(latest) }
            if result.header == nil { result.header = geometric?.header }

            if let table = payload.table {
                sawText = sawText || !table.rows.isEmpty
                if result.rows.isEmpty {
                    result = table
                }
            }
            guard let rawFound = result.layout else { continue }
            let found = PassPlanBurstEngine.sanitizedLayout(rawFound)
            if firstHeaderPage == nil && result.header != nil {
                firstHeaderPage = page
            }
            parsedPages.append(ParsedPage(
                page: page,
                picture: payload.picture,
                result: result,
                pageReadings: pageReadings,
                found: found,
                pageHasOwnHeader: pageHasOwnHeader,
                table: payload.table
            ))
        }

        // Stage C: Cell-level verification & optional original strip cropping (bounded concurrency = 2 across pages)
        if totalPages > 1 && !parsedPages.isEmpty {
            await onProgress?("正在核对站名、时间与编号（0/\(parsedPages.count) 张）…")
        }
        var finalized = Array<PageFinalPayload?>(repeating: nil, count: totalPages)
        let verifyConcurrency = min(2, max(1, parsedPages.count))
        var verifiedCount = 0
        let chosenHeaderPage = firstHeaderPage
        try await withThrowingTaskGroup(of: PageFinalPayload.self) { group in
            var cursor = 0
            func enqueue(_ item: ParsedPage) {
                group.addTask {
                    try Task.checkCancellation()
                    let page = item.page
                    let picture = item.picture
                    var result = item.result
                    let found = item.found

                    let candidates = PassPlan.endTimeRereadCandidates(result, from: item.pageReadings)
                    result.rows = await rereadEndTimes(result.rows, candidates: candidates, layout: found,
                                                       in: picture, settings: settings)

                    if let table = item.table, !result.rows.isEmpty, result.rows != table.rows {
                        let adoptTrace = Trace(settings.diagnostics, "tableMerge\(page)", "rows=\(result.rows.count)|tableRows=\(table.rows.count)")
                        let emptyOrbits = result.rows.filter { $0.orbit.isEmpty }.count
                        result.rows = PassPlan.adoptPhotoTable(result.rows, from: table.rows, layout: result.layout, rules: rules)
                        let restoredOrbits = emptyOrbits - result.rows.filter { $0.orbit.isEmpty }.count
                        adoptTrace.end("rows=\(result.rows.count)|orbitRestored=\(restoredOrbits)")
                    }

                    for i in result.rows.indices { result.rows[i].region?.page = page }
                    result.rows = await rereadStations(result.rows, layout: found, in: picture, rules: rules, words: words, settings: settings)
                    result.rows = await rereadRowMarkers(result.rows, layout: found, in: picture, settings: settings)
                    if found.columns.contains(.status) {
                        for i in result.rows.indices where !PassPlan.isExcludedFromSending(result.rows[i])
                            && result.rows[i].status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let issue = "状态没认出来，请核对原图是否为 test"
                            if !(result.rows[i].recognitionIssues ?? []).contains(issue) {
                                result.rows[i].recognitionIssues = (result.rows[i].recognitionIssues ?? []) + [issue]
                            }
                        }
                    }
                    result.rows = await reviewIdentifiers(result.rows, layout: found, in: picture, rules: rules, settings: settings)
                    for i in result.rows.indices {
                        let row = result.rows[i]
                        guard !PassPlan.isExcludedFromSending(row),
                              let column = identifierColumn(for: row, layout: found),
                              let field = found.slots[column].column else { continue }
                        result.rows[i] = PassPlan.requiringPhotoIdentifierReview(row, column: field)
                    }
                    result.rows = PassPlan.boundedRegions(result.rows)
                    result.header?.page = page
                    let pageHeader = (chosenHeaderPage == page) ? result.header : nil
                    var pageStrips: [PassPlan.Region: Data] = [:]
                    if includeOriginalStrips {
                        let regions = result.rows.compactMap(\.region) + (pageHeader.map { [$0] } ?? [])
                        pageStrips = await cut(regions, from: picture, diagnostics: settings.diagnostics)
                    }
                    return PageFinalPayload(
                        page: page,
                        rows: result.rows,
                        found: found,
                        pageHasOwnHeader: item.pageHasOwnHeader,
                        header: pageHeader,
                        strips: pageStrips
                    )
                }
            }
            for _ in 0..<min(verifyConcurrency, parsedPages.count) {
                enqueue(parsedPages[cursor])
                cursor += 1
            }
            while let done = try await group.next() {
                finalized[done.page] = done
                verifiedCount += 1
                if totalPages > 1 {
                    await onProgress?("正在核对站名、时间与编号（\(verifiedCount)/\(parsedPages.count) 张）…")
                }
                if cursor < parsedPages.count {
                    enqueue(parsedPages[cursor])
                    cursor += 1
                }
            }
        }

        var burstPages: [PassPlanBurstEngine.PageInput] = []
        var layout: PassPlan.Layout?
        var header: PassPlan.Region?
        var strips: [PassPlan.Region: Data] = [:]
        for page in 0..<totalPages {
            guard let done = finalized[page] else { continue }
            header = header ?? done.header
            strips.merge(done.strips) { old, _ in old }
            let target = layout ?? done.found
            layout = target
            let remapped = PassPlan.remap(done.rows, from: done.found, to: target)
            burstPages.append(
                PassPlanBurstEngine.PageInput(
                    pageIndex: page,
                    rows: remapped,
                    layout: done.found,
                    hasOwnHeader: done.pageHasOwnHeader,
                    observedColumnXs: done.found.slots.map(\.x),
                    observedColumnCount: remapped.first?.cells.count
                )
            )
        }

        guard sawText else { throw Failure.noText }
        let mergeTrace = Trace(settings.diagnostics, "pageMerge", "pages=\(burstPages.count)")
        let batch = PassPlanBurstEngine.processBurstPages(burstPages)
        let rows = batch.rows
        mergeTrace.end("rows=\(rows.count)|merged=\(batch.mergedDuplicateCount)|kind=\(batch.tableKind.rawValue)")
        guard !rows.isEmpty else { throw Failure.noTable }
        return PassPlan.Reading(
            rows: rows,
            layout: batch.layout ?? layout,
            header: header,
            strips: strips,
            mergedDuplicateCount: batch.mergedDuplicateCount
        )
    }

    /// 最要紧的两格再认一遍：每一行把「地面站」那一格（分家只看它）、没认出来的「是否应急」那一格（决定图下面那句话）
    /// 单独裁下来、放大了再认（一小格单独认，比一整张里一起认准得多）。
    /// 地面站：已知站名不被一次复识覆盖；未知站只有两次局部复识一致、且对得上明确对照表才修正。
    /// 是否应急：再认出「是 / 不是」就填上。冲突保留在行里，供核对页显示。
    static func rereadStations(_ rows: [PassPlanRow], layout: PassPlan.Layout, in image: CGImage,
                               rules: [PassPlan.OperatorRule], words: [String], settings: Settings) async -> [PassPlanRow] {
        let station = layout.slots.firstIndex { $0.column == .station }
        let urgent = layout.emergencyIndex
        guard station != nil || urgent != nil else { return rows }
        return await Task.detached(priority: .userInitiated) {
            let trace = Trace(settings.diagnostics, "stationCells", "rows=\(rows.count)")
            var output = rows
            let maxWorkers = min(4, max(1, rows.count))
            let totalAttempts = await withTaskGroup(of: (Int, PassPlanRow, Int).self, returning: Int.self) { group in
                var nextIdx = 0
                func enqueue(_ idx: Int) {
                    let row = rows[idx]
                    group.addTask {
                        guard let region = row.region else { return (idx, row, 0) }
                        let context = SendableCIContext.shared.context
                        var localAttempts = 0
                        func reread(column s: Int, using options: Settings) -> String? {
                            localAttempts += 1
                            guard let crop = Self.cropCell(column: s, of: region, layout: layout, from: image, context: context) else { return nil }
                            let text = Self.recognizeCell(crop, words: words, settings: options, smooth: false, diagnosticID: "column\(s)")?
                                .filter { !$0.isWhitespace }
                            return text?.isEmpty == false ? text : nil
                        }
                        var fixed = row
                        if let s = station, !rules.isEmpty,
                           let again = reread(column: s, using: settings) {
                            var candidates = [again]
                            if PassPlan.operatorName(of: row.station, rules: rules) == nil,
                               PassPlan.operatorName(of: again, rules: rules) != nil {
                                var independent = settings
                                independent.languageCorrection.toggle()
                                if let confirmation = reread(column: s, using: independent) {
                                    candidates.append(confirmation)
                                }
                            }
                            fixed = PassPlan.reviewStationReread(row, candidates: candidates, rules: rules)
                        }
                        if let e = urgent, PassPlan.emergency(fixed, layout: layout) == nil,
                           let again = reread(column: e, using: settings) {
                            var trial = fixed
                            while trial.cells.count <= e { trial.cells.append("") }
                            trial.cells[e] = again
                            if PassPlan.emergency(trial, layout: layout) != nil { fixed = trial }
                        }
                        return (idx, fixed, localAttempts)
                    }
                }
                for _ in 0..<min(maxWorkers, rows.count) {
                    enqueue(nextIdx)
                    nextIdx += 1
                }
                var sum = 0
                while let (idx, fixed, count) = await group.next() {
                    output[idx] = fixed
                    sum += count
                    if nextIdx < rows.count {
                        enqueue(nextIdx)
                        nextIdx += 1
                    }
                }
                return sum
            }
            trace.end("cropAttempts=\(totalAttempts)")
            return output
        }.value
    }

    /// 整格补读只用已限定的行带：列界取相邻表头中点，四角随行倾斜，不能再向邻行补像素。
    static func boundedCellRegion(column s: Int, of region: PassPlan.Region, layout: PassPlan.Layout) -> PassPlan.Region? {
        let xs = layout.slots.map(\.x)
        guard xs.indices.contains(s), xs.allSatisfy(\.isFinite),
              region.y0.isFinite, region.slope.isFinite, region.height.isFinite, region.height > 0,
              region.left.isFinite, region.right.isFinite else { return nil }
        let left = max(max(0, region.left), s > 0 ? (xs[s - 1] + xs[s]) / 2 : region.left)
        let right = min(min(1, region.right), s < xs.count - 1 ? (xs[s] + xs[s + 1]) / 2 : region.right)
        guard right > left else { return nil }
        let leftY = region.y0 + region.slope * left
        let rightY = region.y0 + region.slope * right
        let imageMargin = min(min(leftY, rightY), min(1 - leftY, 1 - rightY))
        let halfHeight = min(region.height * 0.45, imageMargin)
        guard halfHeight > 0 else { return nil }
        return PassPlan.Region(page: region.page, y0: region.y0, slope: region.slope, height: halfHeight * 2,
                               left: left, right: right)
    }

    /// 与发原图同样沿四角扶正，直接给 OCR 原始像素，不经过 JPEG，也不调用词框的外扩裁法。
    static func cropCell(column: Int, of region: PassPlan.Region, layout: PassPlan.Layout, from image: CGImage,
                         context: CIContext) -> CGImage? {
        guard let cell = boundedCellRegion(column: column, of: region, layout: layout),
              let straight = straightened(cell, source: CIImage(cgImage: image),
                                          width: Double(image.width), height: Double(image.height)),
              straight.extent.width > 2, straight.extent.height > 2 else { return nil }
        return context.createCGImage(straight, from: straight.extent)
    }

    /// 明确的卫星编号列；Excel 的「卫星」列只有出现字母数字代号时才参与编号核对。
    static func identifierColumn(for row: PassPlanRow, layout: PassPlan.Layout) -> Int? {
        if let index = layout.slots.firstIndex(where: { $0.column == .satelliteID }) { return index }
        guard let index = layout.slots.firstIndex(where: { $0.column == .satellite }),
              layout.slots[index].label.filter({ !$0.isWhitespace }) == "卫星" else { return nil }
        let scalars = row.satellite.unicodeScalars
        let hasLetter = scalars.contains { (65...90).contains($0.value) || (97...122).contains($0.value) }
        let hasDigit = scalars.contains { (48...57).contains($0.value) }
        let hasOtherLetter = scalars.contains { $0.value > 127 && CharacterSet.letters.contains($0) }
        return hasLetter && hasDigit && !hasOtherLetter ? index : nil
    }

    /// 只补读按完整计划身份对应的缺损/冲突结束格；每页最多 64 格，预算外保留原值与原有提示。
    static func rereadEndTimes(_ rows: [PassPlanRow], candidates: [Int: [String]], layout: PassPlan.Layout,
                               in image: CGImage, settings: Settings) async -> [PassPlanRow] {
        guard !candidates.isEmpty, let column = layout.slots.firstIndex(where: { $0.column == .end }) else { return rows }
        return await Task.detached(priority: .userInitiated) {
            let trace = Trace(settings.diagnostics, "endTimeCells", "targets=\(candidates.count)|limit=64")
            let targets = candidates.keys.sorted().filter { idx in
                rows.indices.contains(idx) && !PassPlan.isExcludedFromSending(rows[idx]) && rows[idx].region != nil
            }.prefix(64)
            var result = rows
            let targetList = Array(targets)
            let maxWorkers = min(4, max(1, targetList.count))
            let attempts = await withTaskGroup(of: (Int, PassPlanRow?, Int).self, returning: Int.self) { group in
                var cursor = 0
                func enqueue(_ index: Int) {
                    let row = rows[index]
                    let rowCandidates = candidates[index] ?? []
                    group.addTask {
                        guard let region = row.region,
                              let crop = Self.cropCell(column: column, of: region, layout: layout, from: image,
                                                       context: SendableCIContext.shared.context) else {
                            return (index, nil, 0)
                        }
                        let piece = Self.prepared(crop, smooth: false, enlarge: true)
                        let request = VNRecognizeTextRequest()
                        request.recognitionLevel = .accurate
                        request.recognitionLanguages = ["en-US"]
                        request.usesLanguageCorrection = false
                        request.customWords = []
                        guard (try? VNImageRequestHandler(cgImage: piece, orientation: .up).perform([request])) != nil else {
                            return (index, nil, 1)
                        }
                        let raw = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                        let updated = PassPlan.reviewEndTimeReread(row, candidates: rowCandidates, reread: raw, layout: layout)
                        return (index, updated, 1)
                    }
                }
                for _ in 0..<min(maxWorkers, targetList.count) {
                    enqueue(targetList[cursor])
                    cursor += 1
                }
                var sum = 0
                while let (index, updated, count) = await group.next() {
                    if let updated { result[index] = updated }
                    sum += count
                    if cursor < targetList.count {
                        enqueue(targetList[cursor])
                        cursor += 1
                    }
                }
                return sum
            }
            trace.end("cropAttempts=\(attempts)")
            return result
        }.value
    }

    /// 首列外侧不包含 Excel 行号栏，边界来自表头间距，不根据候选编号或真值猜裁框。
    static func identifierCellRegion(column: Int, of region: PassPlan.Region, layout: PassPlan.Layout) -> PassPlan.Region? {
        let xs = layout.slots.map(\.x)
        guard xs.indices.contains(column), xs.allSatisfy(\.isFinite) else { return nil }
        var bounded = region
        if xs.count > 1 {
            bounded.left = max(bounded.left, xs[0] - (xs[1] - xs[0]) / 2)
            let last = xs.count - 1
            bounded.right = min(bounded.right, xs[last] + (xs[last] - xs[last - 1]) / 2)
        }
        return boundedCellRegion(column: column, of: bounded, layout: layout)
    }

    /// 已有疑项或 test 的行无需再消耗识别请求；每页最多 100 格，未能核对的格子保留核对提示。
    static func reviewIdentifiers(_ rows: [PassPlanRow], layout: PassPlan.Layout, in image: CGImage,
                                  rules: [PassPlan.OperatorRule], settings: Settings) async -> [PassPlanRow] {
        let work: Task<[PassPlanRow], Never> = Task.detached(priority: .userInitiated) {
            let trace = Trace(settings.diagnostics, "identifierReview", "rows=\(rows.count)|limit=100")
            var result = rows
            struct Target: Sendable {
                let index: Int
                let column: Int
                let field: PassPlan.Column
                let canOCR: Bool
            }
            var targets: [Target] = []
            var ocrBudget = 0
            for i in rows.indices {
                let row = rows[i]
                guard !PassPlan.isExcludedFromSending(row),
                      PassPlan.problems(row, rules: rules, layout: layout).isEmpty,
                      let column = identifierColumn(for: row, layout: layout),
                      let field = layout.slots[column].column else { continue }
                let eligibleForOCR = ocrBudget < 100 && row.region != nil
                if eligibleForOCR { ocrBudget += 1 }
                targets.append(Target(index: i, column: column, field: field, canOCR: eligibleForOCR))
            }
            let maxWorkers = min(4, max(1, targets.count))
            let attempts = await withTaskGroup(of: (Int, PassPlanRow, Int).self, returning: Int.self) { group in
                var cursor = 0
                func enqueue(_ target: Target) {
                    let row = rows[target.index]
                    group.addTask {
                        var candidates: [String] = []
                        var didAttempt = 0
                        if target.canOCR, let region = row.region,
                           let cell = identifierCellRegion(column: target.column, of: region, layout: layout),
                           let straight = straightened(cell, source: CIImage(cgImage: image),
                                                       width: Double(image.width), height: Double(image.height)),
                           straight.extent.width > 2, straight.extent.height > 2 {
                            let scale = min(4, max(1, (80 / straight.extent.height).rounded(.up)))
                            let sized = straight.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                            if let crop = SendableCIContext.shared.context.createCGImage(sized, from: sized.extent) {
                                didAttempt = 1
                                let request = VNRecognizeTextRequest()
                                request.recognitionLevel = .accurate
                                request.recognitionLanguages = ["en-US"]
                                request.usesLanguageCorrection = false
                                request.customWords = []
                                if (try? VNImageRequestHandler(cgImage: crop, orientation: .up).perform([request])) != nil {
                                    let raw = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                                    candidates = [raw]
                                }
                            }
                        }
                        let updated = PassPlan.reviewIdentifierReread(row, column: target.field, candidates: candidates)
                        return (target.index, updated, didAttempt)
                    }
                }
                for _ in 0..<min(maxWorkers, targets.count) {
                    enqueue(targets[cursor])
                    cursor += 1
                }
                var sum = 0
                while let (idx, updated, count) = await group.next() {
                    result[idx] = updated
                    sum += count
                    if cursor < targets.count {
                        enqueue(targets[cursor])
                        cursor += 1
                    }
                }
                return sum
            }
            trace.end("cropAttempts=\(attempts)")
            return result
        }
        return await work.value
    }

    /// 网页的无表头「应急」在 No. 左边；test 和普通状态在最右状态列。
    /// 只补读有明确列位置的窄边栏，再交给核心按唯一行几何挂接；不根据红色背景推断。
    /// 长细栏分成有重叠的短段；每栏最多十二次请求，避免逐行复识或漏掉超长图尾部。
    static func rereadRowMarkers(_ rows: [PassPlanRow], layout: PassPlan.Layout, in image: CGImage,
                                 settings: Settings) async -> [PassPlanRow] {
        let trace = Trace(settings.diagnostics, "markers", "rows=\(rows.count)")
        defer { trace.end() }
        let regions: [PassPlan.Region] = rows.compactMap(\.region)
        guard !regions.isEmpty else { return rows }
        let bands: [MarkerBand] = rowMarkerBands(rows, layout: layout, regions: regions)
        guard !bands.isEmpty else { return rows }
        let work: Task<[PassPlanRow], Never> = Task.detached(priority: .userInitiated) { () -> [PassPlanRow] in
            let markers = scanRowMarkers(in: image, bands: bands, regions: regions, settings: settings)
            let marked = PassPlan.applyingRowMarkers(rows, markers: markers, layout: layout)
            let reviewed = PassPlan.applyingStatusReread(marked, readings: markers, layout: layout)
            if settings.diagnostics {
                let normal = markers.filter { PassPlan.isRecognizedPlanStatus($0.text) && !PassPlan.isTestStatus($0.text) }.count
                let tests = markers.filter { PassPlan.isTestStatus($0.text) }.count
                let restored = zip(rows, reviewed).filter { $0.status.isEmpty && !$1.status.isEmpty }.count
                print("OCRMARKERS|normal=\(normal)|test=\(tests)|restored=\(restored)")
            }
            return reviewed
        }
        return await work.value
    }

    private struct MarkerBand: Sendable {
        var left: Double
        var right: Double
    }

    private static func rowMarkerBands(_ rows: [PassPlanRow], layout: PassPlan.Layout,
                                       regions: [PassPlan.Region]) -> [MarkerBand] {
        let slots: [PassPlan.Layout.Slot] = layout.slots.sorted { $0.x < $1.x }
        guard slots.count > 1, slots.allSatisfy({ $0.x >= 0 && $0.x <= 1 }) else { return [] }
        let tableLeft: Double = regions.map(\.left).min() ?? 0
        let tableRight: Double = regions.map(\.right).max() ?? 1
        var bands: [MarkerBand] = []
        let first = slots[0]
        let needsBadge = rows.contains { PassPlan.emergency($0, layout: layout) != true }
        if first.column == .number, layout.emergencyIndex == nil, needsBadge {
            let gap: Double = slots[1].x - first.x
            let left: Double = max(tableLeft, first.x - gap * 1.5)
            let right: Double = first.x - gap * 0.45
            if right > left { bands.append(MarkerBand(left: left, right: right)) }
        }
        // 即使本轮填了普通状态，也独立核对右栏，防止错行的普通标签掩盖真正的 test。
        let needsStatus = rows.contains { !PassPlan.isExcludedFromSending($0) }
        if needsStatus, let index = slots.firstIndex(where: { $0.column == .status }) {
            var left = tableLeft
            var right = tableRight
            if index > 0 { left = (slots[index - 1].x + slots[index].x) / 2 }
            if index + 1 < slots.count { right = (slots[index].x + slots[index + 1].x) / 2 }
            if right > left { bands.append(MarkerBand(left: left, right: right)) }
        }
        return bands
    }

    private static func markerCrop(_ band: MarkerBand, regions: [PassPlan.Region],
                                   imageWidth: Int, imageHeight: Int) -> CGRect? {
        var top = Double.infinity
        var bottom = -Double.infinity
        for region in regions {
            let atLeft: Double = region.y0 + region.slope * band.left
            let atRight: Double = region.y0 + region.slope * band.right
            top = min(top, min(atLeft, atRight) - region.height / 2)
            bottom = max(bottom, max(atLeft, atRight) + region.height / 2)
        }
        guard top.isFinite, bottom.isFinite else { return nil }
        let w = Double(imageWidth)
        let h = Double(imageHeight)
        let proposed = CGRect(x: CGFloat(band.left * w), y: CGFloat(top * h),
                              width: CGFloat((band.right - band.left) * w), height: CGFloat((bottom - top) * h))
        let bounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        let rect = proposed.intersection(bounds).integral
        return !rect.isNull && rect.width > 4 && rect.height > 4 ? rect : nil
    }

    private static func scanRowMarkers(in image: CGImage, bands: [MarkerBand], regions: [PassPlan.Region],
                                       settings: Settings) -> [PassPlan.TextBox] {
        var markers: [PassPlan.TextBox] = []
        for band in bands {
            guard let rect = markerCrop(band, regions: regions, imageWidth: image.width, imageHeight: image.height) else { continue }
            let strips = markerStrips(height: Int(rect.height))
            if settings.diagnostics {
                print("OCRMARKERBAND|rect=\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))|strips=\(strips.count)")
            }
            for strip in strips {
                let piece = CGRect(x: rect.minX, y: rect.minY + CGFloat(strip.top),
                                   width: rect.width, height: CGFloat(strip.height))
                let found = markerTextBoxes(in: image, rect: piece, settings: settings)
                markers.append(contentsOf: found.filter { box in
                    shouldKeepMarker(box, in: strip, bandRect: rect, imageHeight: image.height)
                })
            }
        }
        return markers
    }

    /// 普通状态按交接中线去重；test / 应急在重叠内完整读到就保留。
    /// 两段对同一字框的位置可能略有抖动，不能让中线两侧的取舍把两份关键证据都丢掉。
    static func shouldKeepMarker(_ box: PassPlan.TextBox, in strip: PassPlan.Strip,
                                 bandRect: CGRect, imageHeight: Int) -> Bool {
        guard imageHeight > 0, bandRect.height > 0 else { return false }
        let h = Double(imageHeight)
        let relativeY = (box.midY * h - Double(bandRect.minY)) / Double(bandRect.height)
        if strip.keep.contains(relativeY) { return true }
        let emergency = box.text.filter { !$0.isWhitespace } == "应急"
        guard emergency || PassPlan.isTestStatus(box.text) else { return false }
        let top = Double(bandRect.minY) + Double(strip.top)
        let bottom = top + Double(strip.height)
        // 只额外保留完整落在片段内的证据，不让切边残词借用重叠例外。
        return box.y * h >= top + 1 && (box.y + box.height) * h <= bottom - 1
    }

    /// 窄栏若一次识别两三千像素高，小字容易漏掉。优先用约 600 像素高的短段，
    /// 重叠五分之一，并在重叠中线交接；超长图提高段高，仍完整覆盖且不超过十二段。
    /// keep 使用整条窄栏的相对坐标，识别结果本身仍使用原照片坐标。
    static func markerStrips(height: Int) -> [PassPlan.Strip] {
        guard height > 0 else { return [] }
        let limit = 12
        let coveredSpans = 1 + Double(limit - 1) * 0.8
        let size = max(600, Int(ceil(Double(height) / coveredSpans)))
        let overlap = size / 5
        guard height > size + overlap else {
            return [.init(top: 0, height: height, keep: -Double.infinity..<Double.infinity)]
        }
        var spans: [(top: Int, bottom: Int)] = []
        var top = 0
        while true {
            let bottom = min(top + size, height)
            spans.append((top, bottom))
            if bottom >= height { break }
            top = bottom - overlap
        }
        let h = Double(height)
        return spans.indices.map { i in
            let from = i == 0 ? -Double.infinity : Double(spans[i].top + spans[i - 1].bottom) / 2 / h
            let to = i == spans.count - 1 ? Double.infinity : Double(spans[i + 1].top + spans[i].bottom) / 2 / h
            return .init(top: spans[i].top, height: spans[i].bottom - spans[i].top, keep: from..<to)
        }
    }

    private static func markerTextBoxes(in image: CGImage, rect: CGRect, settings: Settings) -> [PassPlan.TextBox] {
        guard let crop = image.cropping(to: rect) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        // 状态中的英文代码按原文读，不能让词语纠错把别的词替成 test。
        request.usesLanguageCorrection = false
        if settings.smallText { request.minimumTextHeight = minimumTextHeight(crop.height) }
        let handler = VNImageRequestHandler(cgImage: crop, orientation: .up)
        guard (try? handler.perform([request])) != nil else { return [] }
        let w = Double(image.width)
        let h = Double(image.height)
        let originX = Double(rect.minX)
        let originY = Double(rect.minY)
        let cropWidth = Double(rect.width)
        let cropHeight = Double(rect.height)
        var boxes: [PassPlan.TextBox] = []
        for observation in request.results ?? [] {
            guard let text = observation.topCandidates(1).first?.string else { continue }
            let token = text.filter { !$0.isWhitespace }.lowercased()
            guard token == "应急" || PassPlan.isRecognizedPlanStatus(text) else { continue }
            let box = observation.boundingBox
            let x: Double = (originX + Double(box.minX) * cropWidth) / w
            let y: Double = (originY + (1 - Double(box.maxY)) * cropHeight) / h
            let width: Double = Double(box.width) * cropWidth / w
            let height: Double = Double(box.height) * cropHeight / h
            boxes.append(PassPlan.TextBox(text: text, x: x, y: y, width: width, height: height))
        }
        if settings.diagnostics {
            let normal = boxes.filter { PassPlan.isRecognizedPlanStatus($0.text) && !PassPlan.isTestStatus($0.text) }.count
            let tests = boxes.filter { PassPlan.isTestStatus($0.text) }.count
            print("OCRMARKERPASS|size=\(crop.width)x\(crop.height)|minHeight=\(request.minimumTextHeight)|observations=\(request.results?.count ?? 0)|accepted=\(boxes.count)|normal=\(normal)|test=\(tests)")
        }
        return boxes
    }

    // MARK: - 发原图：从照片上裁

    /// 从照片上裁下这几条（每一行、表头），各自扶正成长方形，存成 JPEG（宽最多 2400）
    static func cut(_ regions: [PassPlan.Region], from image: CGImage, diagnostics: Bool = false) async -> [PassPlan.Region: Data] {
        await Task.detached(priority: .userInitiated) {
            let trace = Trace(diagnostics, "cut", "size=\(image.width)x\(image.height)|regions=\(regions.count)")
            defer { trace.end() }
            let context = SendableCIContext.shared.context
            // 照片自动调一下明暗、对比（屏幕拍出来常常发灰）
            var source = CIImage(cgImage: image)
            for filter in source.autoAdjustmentFilters(options: [.redEye: false]) {
                filter.setValue(source, forKey: kCIInputImageKey)
                if let adjusted = filter.outputImage { source = adjusted }
            }
            let w = Double(image.width), h = Double(image.height)
            var result: [PassPlan.Region: Data] = [:]
            for region in regions {
                guard let straight = straightened(region, source: source, width: w, height: h),
                      straight.extent.width > 1 else { continue }
                let scale = min(1, 2400 / straight.extent.width)
                let sized = straight.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                if let data = context.jpegRepresentation(of: sized, colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                         options: [:]) {
                    result[region] = data
                }
            }
            return result
        }.value
    }

    private static func straightened(_ region: PassPlan.Region, source: CIImage, width: Double, height: Double) -> CIImage? {
        // CoreImage 的原点在左下；上下边沿同一条倾斜行，不能用包围矩形代替。
        func corner(_ x: Double, _ dy: Double) -> CIVector {
            CIVector(x: x * width, y: height - (region.y0 + region.slope * x + dy) * height)
        }
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(source, forKey: kCIInputImageKey)
        filter.setValue(corner(region.left, -region.height / 2), forKey: "inputTopLeft")
        filter.setValue(corner(region.right, -region.height / 2), forKey: "inputTopRight")
        filter.setValue(corner(region.right, region.height / 2), forKey: "inputBottomRight")
        filter.setValue(corner(region.left, region.height / 2), forKey: "inputBottomLeft")
        return filter.outputImage
    }

    /// 表格文件（Excel、CSV）
    static func read(file url: URL) throws -> PassPlan.Reading {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let table: [[String]]
        switch url.pathExtension.lowercased() {
        case "xlsx": table = XLSXReader.rows(data) ?? []
        case "csv": table = TabularTextParser.rows(String(decoding: data, as: UTF8.self), separator: ",")
        default: table = TabularTextParser.rows(String(decoding: data, as: UTF8.self), separator: "\t")
        }
        let reading = PassPlan.readTable(table)
        guard !reading.rows.isEmpty else { throw Failure.noTable }
        return reading
    }

    /// 剪贴板里的表格（网页、Excel 里选中复制的）
    @MainActor
    static func readClipboard() throws -> PassPlan.Reading {
        let board = UIPasteboard.general
        var tables: [[[String]]] = []
        if let data = board.data(forPasteboardType: UTType.html.identifier) {
            tables.append(TabularTextParser.htmlRows(String(decoding: data, as: UTF8.self)))
        }
        if let text = board.string {
            tables.append(TabularTextParser.rows(text, separator: "\t"))
        }
        guard let reading = tables.lazy.map(PassPlan.readTable).first(where: { !$0.rows.isEmpty }) else { throw Failure.noTable }
        return reading
    }

    // MARK: - 文字识别

    /// 这张照片要认的几遍：只有一段的照片分不分段一样，少认一遍
    private static func passes(of image: CGImage, settings: Settings) -> [Settings.Pass] {
        let single = PassPlan.strips(width: image.width, height: image.height).count == 1
        var seen = Set<Settings.Pass>()
        let list = settings.passes.map { single ? Settings.Pass(split: false, smooth: $0.smooth) : $0 }
            .filter { seen.insert($0).inserted }
        return list.isEmpty ? [Settings.Pass()] : list
    }

    /// 各遍保留所有分段和既定拆格额度，返回顺序与 passes 严格一致。
    private static func boxes(of image: CGImage, words: [String], settings: Settings) async throws -> [[PassPlan.TextBox]] {
        let list = passes(of: image, settings: settings)
        let stripCounts: [Int] = list.map { pass in
            pass.split ? PassPlan.strips(width: image.width, height: image.height).count : 1
        }
        let budgets = splitRereadBudgets(total: 400, stripCounts: stripCounts)
        let trace = Trace(settings.diagnostics, "allPasses", "size=\(image.width)x\(image.height)|strips=\(stripCounts)|splitBudgets=\(budgets)")
        defer { trace.end() }
        var found = Array<[PassPlan.TextBox]>(repeating: [], count: list.count)
        let maxWorkers = min(2, list.count)
        try await withThrowingTaskGroup(of: (Int, [PassPlan.TextBox]).self) { group in
            var nextIndex = 0
            func enqueue(_ idx: Int) {
                let pass = list[idx]
                let budget = budgets[idx]
                group.addTask {
                    try Task.checkCancellation()
                    let boxes = try await textBoxes(in: image, words: words, settings: settings, pass: pass,
                                                    splitBudgets: budget, diagnosticID: "pass\(idx)")
                    return (idx, boxes)
                }
            }
            for _ in 0..<maxWorkers {
                enqueue(nextIndex)
                nextIndex += 1
            }
            while let (idx, boxes) = try await group.next() {
                found[idx] = boxes
                if nextIndex < list.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
        }
        return found
    }

    /// 认出图里的字：每一块按空格再拆开（相邻两格偶尔被认成一块），各自带位置（整张图的 0–1，y 从上往下）。
    /// 很长的图切成上下重叠的几段分别认：整张一起认，字相对整张图太小，会被跳过或认错
    static func textBoxes(in image: CGImage, words: [String] = [], settings: Settings = .standard,
                          pass: Settings.Pass = Settings.Pass(), splitBudgets: [Int]? = nil,
                          diagnosticID: String = "singlePass") async throws -> [PassPlan.TextBox] {
        try await Task.detached(priority: .userInitiated) {
            let strips = pass.split ? PassPlan.strips(width: image.width, height: image.height)
                : [PassPlan.Strip(top: 0, height: image.height, keep: -Double.infinity..<Double.infinity)]
            let quotas = splitBudgets ?? splitRereadBudgets(total: 400, stripCounts: [strips.count])[0]
            if strips.count <= 1 {
                guard let strip = strips.first else { return [] }
                let quota = quotas.first ?? 0
                let found = try recognize(image, words: words, settings: settings, smooth: pass.smooth,
                                          splitBudget: quota, diagnosticID: "\(diagnosticID).strip0")
                return PassPlan.place(found, in: strip, imageHeight: image.height)
            }
            var ordered = Array<[PassPlan.TextBox]>(repeating: [], count: strips.count)
            let maxWorkers = min(2, strips.count)
            try await withThrowingTaskGroup(of: (Int, [PassPlan.TextBox]).self) { group in
                var cursor = 0
                func enqueue(_ index: Int) {
                    let strip = strips[index]
                    let quota = index < quotas.count ? quotas[index] : 0
                    group.addTask {
                        try Task.checkCancellation()
                        guard let piece = image.cropping(to: CGRect(x: 0, y: strip.top, width: image.width, height: strip.height)) else {
                            return (index, [])
                        }
                        let found = try recognize(piece, words: words, settings: settings, smooth: pass.smooth,
                                                  splitBudget: quota, diagnosticID: "\(diagnosticID).strip\(index)")
                        return (index, PassPlan.place(found, in: strip, imageHeight: image.height))
                    }
                }
                for _ in 0..<maxWorkers {
                    enqueue(cursor)
                    cursor += 1
                }
                while let (index, placed) = try await group.next() {
                    ordered[index] = placed
                    if cursor < strips.count {
                        enqueue(cursor)
                        cursor += 1
                    }
                }
            }
            return ordered.flatMap { $0 }
        }.value
    }

    /// 字最小多高（占图高的比例）：十来个像素高的字也认
    private static func minimumTextHeight(_ pixelHeight: Int) -> Float {
        Float(max(10 / Double(max(pixelHeight, 1)), 0.002))
    }

    private static func recognize(_ source: CGImage, words: [String], settings: Settings,
                                  smooth: Bool, splitBudget: Int, diagnosticID: String) throws -> [PassPlan.TextBox] {
        let mainTrace = Trace(settings.diagnostics, "mainOCR.\(diagnosticID)", "size=\(source.width)x\(source.height)")
        let image = prepared(source, smooth: smooth, enlarge: false)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = settings.languageCorrection
        if settings.languageCorrection { request.customWords = words }
        if settings.smallText { request.minimumTextHeight = minimumTextHeight(image.height) }
        // 系统另外找一遍「一块块的字」（按空隙分开，不管认不认得），用来把连成一长串的整行拆回一格格
        let blocks = VNDetectTextRectanglesRequest()
        blocks.reportCharacterBoxes = true
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request, blocks])
        mainTrace.end("observations=\(request.results?.count ?? 0)|blocks=\(blocks.results?.count ?? 0)")
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let spots = (blocks.results ?? []).map { block in
            (box: PassPlan.TextBox(text: "", x: block.boundingBox.minX, y: 1 - block.boundingBox.maxY,
                                   width: block.boundingBox.width, height: block.boundingBox.height),
             count: block.characterBoxes?.count ?? 0)
        }
        var result: [PassPlan.TextBox] = []
        let tokenTrace = Trace(settings.diagnostics, "tokens.\(diagnosticID)")
        let tokenBoxes: [PassPlan.TextBox] = (request.results ?? []).flatMap { tokens($0, aspect: aspect) }
        tokenTrace.end("boxes=\(tokenBoxes.count)")
        var budget = SplitRereadBudget(limit: splitBudget)
        var budgetLimitedGroups = 0
        var failedGroups = 0
        let splitTrace = Trace(settings.diagnostics, "splitOCR.\(diagnosticID)", "limit=\(budget.limit)")
        defer { splitTrace.end("cropAttempts=\(budget.used)|budgetLimitedGroups=\(budgetLimitedGroups)|failedGroups=\(failedGroups)|boxes=\(result.count)") }
        for box in tokenBoxes {
            // 认出的一块字（中文常把隔得很远的一整行认成一串，还会漏字）横跨好几块隔开的字
            let inside = spots.filter { spot in
                let midX = spot.box.x + spot.box.width / 2, midY = spot.box.y + spot.box.height / 2
                return spot.count > 0 && midX > box.x && midX < box.x + box.width && midY > box.y && midY < box.y + box.height
            }.sorted { $0.box.x < $1.box.x }
            guard inside.count > 1 else {
                result.append(box)
                continue
            }
            // 字数对得上：按每块几个字依次分
            let characters = Array(box.text)
            if inside.reduce(0, { $0 + $1.count }) == characters.count {
                var start = 0
                for spot in inside {
                    var piece = spot.box
                    piece.text = String(characters[start..<(start + spot.count)])
                    result.append(piece)
                    start += spot.count
                }
                continue
            }
            // 对不上才拆格复识；整张照片最多 400 次，已提前公平分给各 pass/strip。
            // 额度不够整组就保留原框，不拆一半，不消耗额度，也不丢掉原始字。
            guard budget.reserve(groupSize: inside.count) else {
                budgetLimitedGroups += 1
                result.append(box)
                continue
            }
            let separated = inside.compactMap {
                reread($0.box, in: image, words: words, settings: settings, smooth: smooth, diagnosticID: diagnosticID)
            }
            // 分格复识有一块失败，不能静默丢掉它：保留本轮原始识别，交给其他轮次核对。
            if separated.count == inside.count {
                result += separated
            } else {
                failedGroups += 1
                result.append(box)
            }
        }
        return result
    }

    /// 把一小块字（位置是这张图的 0–1）裁下来单独认
    private static func reread(_ spot: PassPlan.TextBox, in image: CGImage, words: [String], settings: Settings,
                               smooth: Bool, diagnosticID: String = "local") -> PassPlan.TextBox? {
        let w = Double(image.width), h = Double(image.height)
        let pad = spot.height * h * 0.3
        let rect = CGRect(x: spot.x * w - pad, y: spot.y * h - pad, width: spot.width * w + pad * 2, height: spot.height * h + pad * 2)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard rect.width > 2, rect.height > 2, let cut = image.cropping(to: rect) else { return nil }
        guard let text = recognizeCell(cut, words: words, settings: settings, smooth: smooth, diagnosticID: diagnosticID) else { return nil }
        var box = spot
        box.text = text
        return box
    }

    private static func recognizeCell(_ cut: CGImage, words: [String], settings: Settings,
                                      smooth: Bool, diagnosticID: String) -> String? {
        let trace = Trace(settings.diagnostics, "cellOCR.\(diagnosticID)", "size=\(cut.width)x\(cut.height)")
        defer { trace.end() }
        // 一小块字：放大到够高再认（小字放大了认得准）
        let piece = prepared(cut, smooth: smooth, enlarge: true)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = settings.languageCorrection
        if settings.languageCorrection { request.customWords = words }
        guard (try? VNImageRequestHandler(cgImage: piece, orientation: .up).perform([request])) != nil else { return nil }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return text
    }

    /// 认之前处理一下：smooth 轻轻模糊压掉摩尔纹；enlarge 一小块字不到 80 像素高就放大到 80 以上（最多 4 倍）
    private static func prepared(_ image: CGImage, smooth: Bool, enlarge: Bool) -> CGImage {
        let scale = enlarge ? min(4, max(1, (80 / Double(max(image.height, 1))).rounded(.up))) : 1
        guard smooth || scale > 1 else { return image }
        var picture = CIImage(cgImage: image)
        let extent = picture.extent
        if smooth {
            picture = picture.clampedToExtent().applyingGaussianBlur(sigma: 0.8).cropped(to: extent)
        }
        if scale > 1 {
            picture = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return SendableCIContext.shared.context.createCGImage(picture, from: picture.extent.integral) ?? image
    }

    /// iOS 26 起：系统直接认表格（按格子读）。照片里认出几张表的话，用读出行最多的那张
    @available(iOS 26.0, *)
    private static func tableReading(in image: CGImage, words: [String], settings: Settings) async -> PassPlan.Reading? {
        let trace = Trace(settings.diagnostics, "systemTable", "size=\(image.width)x\(image.height)")
        defer { trace.end() }
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "zh-Hans"),
                                                               Locale.Language(identifier: "en-US")]
        request.textRecognitionOptions.useLanguageCorrection = settings.languageCorrection
        if settings.languageCorrection { request.textRecognitionOptions.customWords = words }
        if settings.smallText { request.textRecognitionOptions.minimumTextHeightFraction = minimumTextHeight(image.height) }
        guard let observations = try? await request.perform(on: image, orientation: .up) else { return nil }
        // 每张表一行行的格子：按格子在第几列放（空着的格子补空）
        let grids: [[[String]]] = observations.flatMap(\.document.tables).map { table in
            table.rows.map { row in
                var cells: [String] = []
                for cell in row.sorted(by: { $0.columnRange.lowerBound < $1.columnRange.lowerBound }) {
                    while cells.count < cell.columnRange.lowerBound { cells.append("") }
                    guard cells.count == cell.columnRange.lowerBound else { continue }
                    cells.append(cell.content.text.transcript.replacingOccurrences(of: "\n", with: " "))
                }
                return cells
            }
        }
        return grids.map(PassPlan.readPhotoTable).max { $0.rows.count < $1.rows.count }
    }

    /// 照片转成正着的（相机拍的照片常常横着存、再标上「要转 90°」）：之后切段、换算位置都按正着的算
    private static func upright(_ image: UIImage) -> CGImage? {
        guard let cgImage = image.cgImage else { return nil }
        let orientation = image.imageOrientation
        guard orientation != .up else { return cgImage }
        let w = cgImage.width, h = cgImage.height
        let sideways = [.left, .leftMirrored, .right, .rightMirrored].contains(orientation)
        let (outW, outH) = sideways ? (h, w) : (w, h)
        guard let context = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cgImage }
        var t = CGAffineTransform.identity
        switch orientation {
        case .down, .downMirrored: t = t.translatedBy(x: CGFloat(outW), y: CGFloat(outH)).rotated(by: .pi)
        case .left, .leftMirrored: t = t.translatedBy(x: CGFloat(outW), y: 0).rotated(by: .pi / 2)
        case .right, .rightMirrored: t = t.translatedBy(x: 0, y: CGFloat(outH)).rotated(by: -.pi / 2)
        default: break
        }
        switch orientation {
        case .upMirrored, .downMirrored, .leftMirrored, .rightMirrored: t = t.translatedBy(x: CGFloat(w), y: 0).scaledBy(x: -1, y: 1)
        default: break
        }
        context.concatenate(t)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? cgImage
    }

    /// 一块认出的字拆成一格格：按空格拆；中间空得很开的也拆（隔得远的几个表头格子常被认成一整块）。
    /// aspect：图的宽比高（位置是按宽、高各自算的比例，比较空隙和字高要换成一样的单位）
    private static func tokens(_ observation: VNRecognizedTextObservation, aspect: Double) -> [PassPlan.TextBox] {
        guard let candidate = observation.topCandidates(1).first else { return [] }
        let text = candidate.string
        func box(_ rect: CGRect, _ string: String) -> PassPlan.TextBox {
            // Vision 的坐标原点在左下，换成从上往下
            PassPlan.TextBox(text: string, x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        }
        // 每个字的位置；拿不到（有的语言只给整块的）就只按空格拆
        var pieces: [(text: String, rect: CGRect)] = []
        for i in text.indices where !text[i].isWhitespace {
            guard let rect = try? candidate.boundingBox(for: i..<text.index(after: i))?.boundingBox else { pieces = []; break }
            pieces.append((String(text[i]), rect))
        }
        let whole = observation.boundingBox
        let perCharacter = pieces.count > 1 && pieces.contains { $0.rect.width < whole.width * 0.9 }
        guard perCharacter else {
            let parts = text.split(whereSeparator: \.isWhitespace)
            guard parts.count > 1 else { return [box(whole, text)] }
            return parts.compactMap { part in
                guard let rect = try? candidate.boundingBox(for: part.startIndex..<part.endIndex)?.boundingBox else { return nil }
                return box(rect, String(part))
            }
        }
        // 相邻两个字之间：原文有空格，或者空出来比一个字高还宽，就是两格
        let gapLimit = Double(whole.height) / aspect
        var groups: [[(text: String, rect: CGRect)]] = []
        var index = text.startIndex
        var previousEnd = text.startIndex
        var k = 0
        while index < text.endIndex {
            if text[index].isWhitespace { index = text.index(after: index); continue }
            let piece = pieces[k]
            let spaced = k > 0 && text[previousEnd..<index].contains(where: \.isWhitespace)
            let gap = k > 0 ? Double(piece.rect.minX - pieces[k - 1].rect.maxX) : 0
            if k == 0 || spaced || gap > gapLimit { groups.append([piece]) } else { groups[groups.count - 1].append(piece) }
            previousEnd = text.index(after: index)
            index = previousEnd
            k += 1
        }
        return groups.map { group in
            box(group.dropFirst().reduce(group[0].rect) { $0.union($1.rect) }, group.map(\.text).joined())
        }
    }
}
