import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 发数传计划这一次的状态：读到的计划、哪几家已经发了。只在内存里（离开这一页再回来还在，关掉 App 就没了）
struct PassPlanSession: Equatable {
    /// 每次读取都是一批新原图；发出状态不参与图片是否过期的判断。
    var sourceID = UUID()
    /// 每次修改行、表头或本批归属时递增，用于 O(1) 缓存命中判断（避免 200 行逐字段深比较拖慢主线程）。
    var revision: Int = 0
    var fromPhotos = false
    var fromDeepSeek = false
    var rows: [PassPlanRow] = [] {
        didSet { if rows != oldValue { revision &+= 1 } }
    }
    /// 读到的那张表的列（发出去的表照它）；补的、演示的是 nil，用默认的列
    var layout: PassPlan.Layout? {
        didSet { if layout != oldValue { revision &+= 1 } }
    }
    var delivery = PassPlan.DeliveryLedger()
    var confirmedReceipts: [String: Date] { delivery.confirmedReceipts }
    var changesRecordedAt: Date?
    var batchRoutes: [String: String] = [:] {
        didSet { if batchRoutes != oldValue { revision &+= 1 } }
    }
    /// 已明确选择的整页照片，仅本批在内存留存；sourcePages 保存多图批次全部页面以便核对页自动定位并逐项裁剪。
    var sourcePage: Data?
    var sourcePages: [Data] = []
    /// 发原图用：表头那一条在照片里的位置，和每一条（表头、每一行）从照片上裁下来的图
    var header: PassPlan.Region?
    var strips: [PassPlan.Region: Data] = [:]
}

/// 发送内容决定检查范围，不能因页面开着「发原图」就放宽文字分享。
enum PassPlanShareItem {
    case originalImage(UIImage)
    case renderedImage(UIImage)
    case text(String)

    var format: PassPlan.DeliveryFormat {
        if case .originalImage = self { return .originalImage }
        return .recognizedContent
    }

    var value: Any {
        switch self {
        case .originalImage(let image), .renderedImage(let image): return image
        case .text(let text): return text
        }
    }
}

/// 发数传计划：优先支持原相机直拍与相册选图（可选文档扫描/Excel/粘贴），
/// 支持 DeepSeek AI 或本机离线视觉识别、逐条手动修改识别错误，并按运营商对照表顺序一键依次发送。
struct PassPlanView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    /// 打开时带进来的计划（分享过来的 Excel、截图演示）
    private let initial: PassPlan.Reading?
    /// 从快捷指令「拍数传计划」打开：直接进原相机拍照
    private let autoScan: Bool

    @State private var entryState = PassPlanEntryState()
    @State private var reading = false
    @State private var readingStage = ""
    @State private var readingGeneration = UUID()
    @State private var readingTask: Task<Void, Never>?
    @State private var problem: String?
    @State private var scanning = false
    @State private var showingCamera = false
    @State private var showingBurstCamera = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var lastCloudImage: UIImage?
    @State private var capturedPages: [UIImage] = []
    @State private var pendingPhotoSheet: PendingPhotoSheet?
    @State private var showingCloudKey = false
    @State private var cloudKeyConfigured = false
    @State private var preferCloudRecognition = true
    @State private var importing = false
    @State private var editing: EditingRow?
    /// 给这个站新建一家运营商
    @State private var newOperatorFor: String?
    @State private var newOperatorName = ""
    /// 每家的图（后台离屏线程渲染，不阻塞主线程）
    @State private var images: [String: UIImage] = [:]
    @State private var renderedSignature: RenderSignature?
    /// 长列表运营商展开状态（200 条计划下默认每家展示前 12 条，一键展开全部，滚动丝滑零卡顿）
    @State private var expandedOperators: Set<String> = []
    /// 派生缓存：仅在数据签名变化时 O(N) 重算一次，分享/勾选已发/切微信回来 0ms 零重算
    @State private var cachedDerived = DerivedPlanSnapshot()
    @State private var cachedDerivedSignature: DataSignature?
    @State private var clearing = false
    @State private var onlyReview = false
    @State private var showingSettings = false
    @State private var sharePreview: PendingPreview?
    @State private var pendingReceipt: String?
    @State private var activeSystemShare: UUID?
    @State private var lastDispatchedOperator: String?
    @State private var unconfirmedShare: UnconfirmedSharePrompt?
    @State private var pendingRoute: PendingRoute?
    @State private var blockedReview: BlockedReviewAlert?
    @AppStorage("passPlan.autoAdvanceWeChat") private var autoAdvanceWeChat = true
    @State private var autoAdvanceTask: Task<Void, Never>?
    @State private var autoAdvanceGeneration = UUID()
    @State private var autoAdvanceState = PassPlanAutoAdvanceState()
    @State private var confirmingDedup = false
    @State private var isViewVisible = false
    @State private var scrollTargetOperator: String?

    private var pendingAutoNextOperator: String? {
        autoAdvanceState.pending?.targetOperator
    }

    private static let collapsedRowLimit = 12

    private struct UnconfirmedSharePrompt: Identifiable {
        let id = UUID()
        let name: String
        let step: Int
        let total: Int
        let useText: Bool
        let snapshotSignature: RenderSignature
    }

    private struct PendingPreview: Identifiable {
        let id = UUID()
        let signature: RenderSignature
        let names: [String]
        let useText: Bool
        let format: PassPlan.DeliveryFormat
    }

    private struct PendingRoute: Identifiable {
        let id = UUID()
        let sourceID: UUID
        let station: String
        let name: String
    }

    private struct BlockedReviewAlert: Identifiable {
        let id = UUID()
        let rowIndex: Int
        let row: PassPlanRow
        let format: PassPlan.DeliveryFormat
        let summary: String
        let issues: String
    }

    private struct PendingPhotoSheet: Identifiable {
        enum Payload {
            case album([PhotosPickerItem])
            case capture([UIImage], allowContinueNativeCamera: Bool)
        }

        let id = UUID()
        let payload: Payload

        var count: Int {
            switch payload {
            case .album(let items): return items.count
            case .capture(let images, _): return images.count
            }
        }

        var allowContinueNativeCamera: Bool {
            switch payload {
            case .album: return false
            case .capture(_, let allow): return allow
            }
        }

        var capturedImages: [UIImage] {
            switch payload {
            case .album: return []
            case .capture(let images, _): return images
            }
        }
    }

    /// O(1) 轻量渲染签名（不再保存/深比较 200 个 PassPlanRow 结构体）
    private struct RenderSignature: Equatable {
        var sourceID: UUID
        var revision: Int
        var rules: [PassPlan.OperatorRule]
        var normalCaption: String
        var urgentCaption: String
        var original: Bool
        var skipped: [String]
        var fromPhotos: Bool
        var fromDeepSeek: Bool
    }

    private struct DataSignature: Equatable {
        var sourceID: UUID
        var revision: Int
        var rules: [PassPlan.OperatorRule]
        var skipped: [String]
        var imageFormat: PassPlan.DeliveryFormat
        var fromDeepSeek: Bool
    }

    private struct IndexedPassRow: Identifiable {
        let offset: Int
        let element: PassPlanRow
        var id: Int { offset }
    }

    private struct UnassignedStationSummary: Identifiable {
        let station: String
        let count: Int
        let conflicting: Bool
        let likely: String?
        let reason: String
        let normalizedNonEmpty: Bool
        var id: String { station }
    }

    private struct DerivedPlanSnapshot {
        var audit: Audit = [:]
        var grouped: GroupedPlans = GroupedPlans(all: [], sendable: [], resting: [], excluded: 0, doubtful: 0, idle: [])
        var allIndexedByOperator: [String: [IndexedPassRow]] = [:]
        var reviewIndexedByOperator: [String: [IndexedPassRow]] = [:]
        var issueCountByOperator: [String: Int] = [:]
        var urgentOperators: Set<String> = []
        var missingOriginalByOperator: [String: Int] = [:]
        var hasOriginalHeader: Bool = false
        var rowModels: [Int: PassPlanRowCardBody.Model] = [:]
        var stripDataByOffset: [Int: Data] = [:]
        var excludedRows: [IndexedPassRow] = []
        var unassignedStations: [UnassignedStationSummary] = []
        var sortedRuleNames: [String] = []
        var removableDuplicateCount: Int = 0
    }

    private struct EditingRow: Identifiable {
        let id = UUID()
        var sourceID: UUID
        var index: Int?
        var row: PassPlanRow
        var sourceImage: UIImage?
        var sourceHeader: UIImage?
        var sourcePageData: Data?
        var sourcePages: [Data] = []
        var sourcePageCacheKey: String = ""
        var format: PassPlan.DeliveryFormat
        var sortedRuleNames: [String] = []
        var canBatchRoute: Bool = false
    }

    init(reading: PassPlan.Reading? = nil, autoScan: Bool = false) {
        initial = reading
        self.autoScan = autoScan
    }

    private var rows: [PassPlanRow] { store.passPlan.rows }
    private var layout: PassPlan.Layout? { store.passPlan.layout }
    /// 运营商对照表（没填名字的那行不算）
    private var rules: [PassPlan.OperatorRule] { store.settings.passPlanOperators.filter { !$0.name.isEmpty } }

    private var renderSignature: RenderSignature {
        RenderSignature(
            sourceID: store.passPlan.sourceID,
            revision: store.passPlan.revision,
            rules: rules,
            normalCaption: store.settings.passPlanCaption,
            urgentCaption: store.settings.passPlanUrgentCaption,
            original: store.settings.passPlanOriginal,
            skipped: store.settings.passPlanSkipped,
            fromPhotos: store.passPlan.fromPhotos,
            fromDeepSeek: store.passPlan.fromDeepSeek
        )
    }

    private var dataSignature: DataSignature {
        DataSignature(
            sourceID: store.passPlan.sourceID,
            revision: store.passPlan.revision,
            rules: rules,
            skipped: store.settings.passPlanSkipped,
            imageFormat: imageFormat,
            fromDeepSeek: store.passPlan.fromDeepSeek
        )
    }

    private var imagesAreCurrent: Bool { !reading && renderedSignature == renderSignature }

    private var imageFormat: PassPlan.DeliveryFormat {
        store.settings.passPlanOriginal && store.passPlan.fromPhotos ? .originalImage : .recognizedContent
    }

    private func imageItem(_ image: UIImage) -> PassPlanShareItem {
        imageFormat == .originalImage ? .originalImage(image) : .renderedImage(image)
    }

    private typealias Audit = [Int: [PassPlan.ReviewIssue]]

    private func effectiveAudit(format: PassPlan.DeliveryFormat) -> Audit {
        let raw = PassPlan.reviewIssues(rows, format: format, rules: rules, layout: layout,
                                        batchRoutes: store.passPlan.batchRoutes)
        guard rules.isEmpty else { return raw }
        // 未建对照表时仍允许按站名「-」前分组预览与依次发送，只保留真实的数据疑项。
        var filtered: Audit = [:]
        for (index, issues) in raw {
            let kept = issues.filter { !$0.message.contains("尚未添加运营商对照表") }
            if !kept.isEmpty { filtered[index] = kept }
        }
        return filtered
    }

    private func resolved(_ station: String) -> String? {
        PassPlan.resolvedOperator(of: station, rules: rules, batchRoutes: store.passPlan.batchRoutes)
    }

    private var allGroups: [OperatorGroup] {
        PassPlan.grouped(rows, rules: rules, batchRoutes: store.passPlan.batchRoutes)
    }

    /// 图下面那句话（这一家有应急计划就是「……应急计划优先推送」）
    private func caption(_ rows: [PassPlanRow]) -> String {
        PassPlan.caption(rows, layout: layout, normal: store.settings.passPlanCaption, urgent: store.settings.passPlanUrgentCaption)
    }

    /// 分得出是哪家、要发的（标了「不用发」的不算，严格按运营商对照表顺序）
    private var sendable: [OperatorGroup] {
        if cachedDerivedSignature == dataSignature {
            return cachedDerived.grouped.sendable
        }
        let skipped = Set(store.settings.passPlanSkipped)
        return allGroups.filter { $0.name != PassPlan.unassigned && !skipped.contains($0.name) }
    }

    private func isDispatched(_ name: String) -> Bool {
        store.passPlan.delivery.handedOff.contains(name) || store.passPlan.confirmedReceipts[name] != nil
    }

    private typealias OperatorGroup = (name: String, rows: [PassPlanRow])

    private struct IndexedOperatorGroup: Identifiable {
        let orderNumber: Int
        let group: OperatorGroup
        var id: String { group.name }
    }

    private struct GroupedPlans {
        var all: [OperatorGroup]
        var sendable: [OperatorGroup]
        var resting: [OperatorGroup]
        var excluded: Int
        var doubtful: Int
        var idle: [String]
    }

    private func buildDerivedSnapshot() -> DerivedPlanSnapshot {
        let format = imageFormat
        let isOriginal = (format == .originalImage)
        let checks = effectiveAudit(format: format)
        let currentRows = rows
        let currentRules = rules
        let currentLayout = layout
        let sourceID = store.passPlan.sourceID
        let strips = store.passPlan.strips
        let batchRoutes = store.passPlan.batchRoutes
        let skipped = Set(store.settings.passPlanSkipped)
        let all = PassPlan.grouped(currentRows, rules: currentRules, batchRoutes: batchRoutes)
        let sendableGroups = all.filter { $0.name != PassPlan.unassigned && !skipped.contains($0.name) }
        let restingGroups = all.filter { skipped.contains($0.name) }

        var allByOp: [String: [IndexedPassRow]] = [:]
        var reviewByOp: [String: [IndexedPassRow]] = [:]
        var issueCounts: [String: Int] = [:]
        var urgentOps = Set<String>()
        var missingOrigByOp: [String: Int] = [:]
        var models: [Int: PassPlanRowCardBody.Model] = [:]
        models.reserveCapacity(currentRows.count)
        var stripDataMap: [Int: Data] = [:]
        var excluded: [IndexedPassRow] = []

        // 单次 O(N) 遍历完成全部按运营商分桶、待核对统计、行卡片展示模型预计算（滚动期间零解析/零拼接/零布局抖动）
        for (offset, row) in currentRows.enumerated() {
            let item = IndexedPassRow(offset: offset, element: row)
            let isExcluded = PassPlan.isExcludedFromSending(row)
            let issues = checks[offset] ?? []
            let problems = issues.map(\.message)
            let flagged = !isExcluded && !problems.isEmpty
            let isUrgent = PassPlan.emergency(row, layout: currentLayout) == true
            let timeText = [PassPlan.shortTime(row.start), PassPlan.shortTime(row.end)]
                .filter { !$0.isEmpty }
                .joined(separator: " – ")
            let satText = row.satellite.isEmpty ? row.satelliteID : row.satellite
            let metaText = [row.station, row.orbit.isEmpty ? "" : "圈 \(row.orbit)",
                            row.satellite.isEmpty ? "" : row.satelliteID, row.info]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            let stripData: Data? = isOriginal ? row.region.flatMap { strips[$0] } : nil
            let stripCacheKey = stripData.map {
                "passplan-\(sourceID.uuidString)-\(offset)-\(row.orbit)-\(row.satelliteID)-\(row.start)-\($0.count)"
            } ?? ""
            let stripAspect = stripData.flatMap(WuMindThumbnailCache.imageAspectRatio(from:))
            if let stripData {
                stripDataMap[offset] = stripData
            }
            models[offset] = PassPlanRowCardBody.Model(
                isOriginalImage: isOriginal,
                station: row.station,
                timeText: timeText,
                satText: satText,
                metaText: metaText,
                isUrgent: isUrgent,
                isExcluded: isExcluded,
                flagged: flagged,
                problemsText: problems.joined(separator: "；"),
                reviewedText: (row.reviewedWarnings?.isEmpty == false) ? (row.reviewedWarnings ?? []).joined(separator: "；") : "",
                stripCacheKey: stripCacheKey,
                stripByteCount: stripData?.count ?? 0,
                stripAspectRatio: stripAspect
            )

            if isExcluded {
                excluded.append(item)
                continue
            }
            let opName = PassPlan.resolvedOperator(of: row.station, rules: currentRules, batchRoutes: batchRoutes) ?? PassPlan.unassigned
            allByOp[opName, default: []].append(item)
            if isUrgent {
                urgentOps.insert(opName)
            }
            if isOriginal, stripData == nil {
                missingOrigByOp[opName, default: 0] += 1
            }
            if !issues.isEmpty {
                reviewByOp[opName, default: []].append(item)
                issueCounts[opName, default: 0] += 1
            }
        }

        let grouped = GroupedPlans(
            all: all,
            sendable: sendableGroups,
            resting: restingGroups,
            excluded: excluded.count,
            doubtful: checks.keys.count,
            idle: PassPlan.idle(currentRows, rules: currentRules, batchRoutes: batchRoutes)
        )

        var unassignedSummaries: [UnassignedStationSummary] = []
        if let lost = all.first(where: { $0.name == PassPlan.unassigned }) {
            let cloud = store.passPlan.fromDeepSeek
            let sendableOnly = PassPlan.sendableRows(currentRows)
            var countsByStation: [String: Int] = [:]
            for r in lost.rows { countsByStation[r.station, default: 0] += 1 }
            for station in countsByStation.keys.sorted() {
                let candidates = PassPlan.stationCandidates(of: station, rules: currentRules)
                let conflicting = candidates.count > 1
                let nearAliases = cloud && !conflicting ? PassPlan.nearbyStationAliases(of: station, rules: currentRules) : []
                let similar = conflicting ? nil : PassPlan.likelyOperator(of: station, rules: currentRules)
                let neighbor = conflicting ? nil : PassPlan.neighborOperator(of: station, in: sendableOnly, rules: currentRules)
                let likely = similar ?? neighbor
                let reason = conflicting ? " · 对照表冲突：\(candidates.joined(separator: "、"))"
                    : !nearAliases.isEmpty ? " · 相近站名：\(nearAliases.joined(separator: "、"))"
                    : similar.map { " · 猜测：像「\($0)」" } ?? neighbor.map { " · 猜测：邻近「\($0)」" } ?? ""
                unassignedSummaries.append(UnassignedStationSummary(
                    station: station,
                    count: countsByStation[station] ?? 0,
                    conflicting: conflicting,
                    likely: likely,
                    reason: reason,
                    normalizedNonEmpty: !PassPlan.normalizedStationAlias(station).isEmpty
                ))
            }
        }

        let exactDupRemoved = PassPlanBurstEngine.removingExactDuplicateRows(currentRows, layout: currentLayout).removedCount

        return DerivedPlanSnapshot(
            audit: checks,
            grouped: grouped,
            allIndexedByOperator: allByOp,
            reviewIndexedByOperator: reviewByOp,
            issueCountByOperator: issueCounts,
            urgentOperators: urgentOps,
            missingOriginalByOperator: missingOrigByOp,
            hasOriginalHeader: store.passPlan.header.flatMap { strips[$0] } != nil,
            rowModels: models,
            stripDataByOffset: stripDataMap,
            excludedRows: excluded,
            unassignedStations: unassignedSummaries,
            sortedRuleNames: Array(Set(currentRules.map(\.name))).sorted(),
            removableDuplicateCount: exactDupRemoved
        )
    }

    private func refreshDerivedIfNeeded() {
        let sig = dataSignature
        guard cachedDerivedSignature != sig else { return }
        cachedDerived = buildDerivedSnapshot()
        cachedDerivedSignature = sig
    }

    private var currentDerived: DerivedPlanSnapshot {
        cachedDerivedSignature == dataSignature ? cachedDerived : buildDerivedSnapshot()
    }

    var body: some View {
        namingContent
            .onAppear {
                isViewVisible = true
                prepareOnAppear()
                loadCloudKeyStatus()
                refreshDerivedIfNeeded()
                resumePendingAutoAdvanceIfNeeded()
            }
            .onDisappear {
                // 相机、文档扫描、识别弹窗、行编辑或系统微信分享面板盖在上方时，本页并未退出导航栈；
                // 绝不误置 isViewVisible=false 或掐断待跳下一家队列。
                let coveredByModalOrShare = ActivityShare.hasActiveSession
                    || showingCamera
                    || showingBurstCamera
                    || scanning
                    || pendingPhotoSheet != nil
                    || editing != nil
                    || sharePreview != nil
                guard !coveredByModalOrShare else { return }
                isViewVisible = false
                cancelAutoAdvance()
                unconfirmedShare = nil
                lastDispatchedOperator = nil
                activeSystemShare = nil
            }
            .onChange(of: initial) { _ in prepareOnAppear() }
            .onChange(of: autoScan) { _ in prepareOnAppear() }
            .onChange(of: dataSignature) { _ in refreshDerivedIfNeeded() }
            .onChange(of: store.passPlan.sourceID) { _ in
                expandedOperators.removeAll()
                cancelAutoAdvance()
            }
            .onChange(of: rules) { _ in invalidateAllDelivery() }
            .onChange(of: store.settings.passPlanSkipped) { _ in invalidateAllDelivery() }
            .onChange(of: store.settings.passPlanCaption) { _ in invalidateAllDelivery() }
            .onChange(of: store.settings.passPlanUrgentCaption) { _ in invalidateAllDelivery() }
            .onChange(of: store.settings.passPlanOriginal) { _ in invalidateAllDelivery() }
            .onChange(of: renderedSignature) { _ in
                resumePendingAutoAdvanceIfNeeded()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    if !ActivityShare.hasActiveSession {
                        if activeSystemShare != nil {
                            activeSystemShare = nil
                        }
                        ActivityShare.dismissStaleShareSheetIfIdle()
                    }
                    resumePendingAutoAdvanceIfNeeded()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                if !ActivityShare.hasActiveSession {
                    if activeSystemShare != nil {
                        activeSystemShare = nil
                    }
                    ActivityShare.dismissStaleShareSheetIfIdle()
                }
                resumePendingAutoAdvanceIfNeeded()
            }
            .task(id: renderSignature) { await renderImagesAsync() }
    }

    // MARK: - 主页面布局

    private var planBody: some View {
        let snap = currentDerived
        return ScrollViewReader { proxy in
            ScrollView {
                // 单层扁平 LazyVStack：每条计划行直接由外层 LazyVStack 懒回收，
                // 彻底消除嵌套 LazyVStack 与长卡片动态阴影重绘导致的翻动卡顿。
                LazyVStack(spacing: 0) {
                    captureCard
                        .padding(.bottom, DS.Space.m)
                    if !rows.isEmpty {
                        sequentialDispatchCard(snap)
                            .padding(.bottom, DS.Space.m)
                        planCards(snap)
                    }
                    settingsCard
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.top, DS.Space.s)
                .padding(.bottom, DS.Space.xl)
                .frame(maxWidth: DS.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scrollTargetOperator) { target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo("op-header-\(target)", anchor: .top)
                }
                scrollTargetOperator = nil
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stickyNextDispatchBar(snap)
        }
        .accessibilityIdentifier("passplan.scroll")
        .appBackground()
    }

    /// 底部常驻「连发下一家」操作栏（预混合实心高对比表面，零毛玻璃逐帧重绘，滚动丝滑）：
    /// - 自动跳下一家期间展示清晰进度、一键「暂停 / 撤回」与「立即发」；
    /// - 若微信内嵌扩展报异常未确认，直接在底部就手给出「已发完，发下一家 / 重发」，无论滚到哪一页都不会漏看。
    @ViewBuilder
    private func stickyNextDispatchBar(_ snap: DerivedPlanSnapshot) -> some View {
        let names = snap.grouped.sendable.map(\.name)
        let sentCount = names.filter(isDispatched).count
        let unsent = names.filter { !isDispatched($0) }
        if !reading, !rows.isEmpty, let prompt = unconfirmedShare {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(DS.Palette.warning)
                    Text("刚才在微信里发完「\(prompt.name)」了吗？")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("关闭") { unconfirmedShare = nil }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: DS.Space.xs) {
                    Button {
                        confirmUnconfirmedShare(prompt)
                    } label: {
                        Text("已发完，发下一家")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(DS.Palette.success, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())

                    Button {
                        retryUnconfirmedShare(prompt)
                    } label: {
                        Text("重发这家")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                                    .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 10)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
            .background(DS.Palette.cardSurface.opacity(0.98))
            .overlay(alignment: .top) { Divider() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if !reading, !rows.isEmpty, sentCount > 0, let nextName = unsent.first {
            let nextStep = (names.firstIndex(of: nextName) ?? 0) + 1
            let canSendImage = imagesAreCurrent && images[nextName] != nil
            let autoPending = pendingAutoNextOperator == nextName
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    if autoPending {
                        DSSpinner(size: 13)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(DS.Palette.success)
                    }
                    Text(
                        autoPending
                            ? "已发「\(lastDispatchedOperator ?? "")」· 即将自动弹第 \(nextStep)/\(names.count) 家"
                            : (lastDispatchedOperator.map { "已发「\($0)」· 进度 \(sentCount)/\(names.count)" }
                               ?? "已发 \(sentCount)/\(names.count) 家")
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if autoPending {
                        Button("暂停") {
                            cancelAutoAdvance()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    }
                    if let lastSent = lastDispatchedOperator, isDispatched(lastSent) {
                        Button("撤回") {
                            undoLastDispatched(lastSent)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                    }
                }
                HStack(spacing: DS.Space.xs) {
                    Button {
                        cancelAutoAdvance()
                        sendOperator(nextName, step: nextStep, total: names.count, useText: false, autoContinue: true)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "paperplane.fill")
                                .font(.subheadline.weight(.bold))
                            Text(autoPending
                                 ? "立即发下一家（\(nextStep)/\(names.count)）：\(nextName)"
                                 : "发下一家到微信（\(nextStep)/\(names.count)）：\(nextName)")
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            canSendImage ? DS.Palette.accentFill : Color.gray.opacity(0.45),
                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        )
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(!canSendImage || activeSystemShare != nil)
                    .accessibilityIdentifier("passplan.sticky.next")

                    Button {
                        cancelAutoAdvance()
                        sendOperator(nextName, step: nextStep, total: names.count, useText: true, autoContinue: true)
                    } label: {
                        Label("文字", systemImage: "text.alignleft")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                                    .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                            )
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(activeSystemShare != nil)
                }
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.top, 10)
            .padding(.bottom, 10)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
            .background(DS.Palette.cardSurface.opacity(0.98))
            .overlay(alignment: .top) {
                Divider()
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - 顶部采集与识别卡（原相机优先 + 相册直选 + 辅助工具）

    private var captureCard: some View {
        let usingCloud = preferCloudRecognition && cloudKeyConfigured
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            // 标题与识别引擎切换（使用高对比 accentFill + 实心胶囊，换任意主题色均清晰可读）
            HStack(alignment: .center, spacing: DS.Space.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("数传计划识别")
                        .font(DS.Font.headline)
                        .foregroundStyle(.primary)
                    Text(usingCloud ? "当前：DeepSeek 高精 OCR + AI 校验" : "当前：本机离线识别（无需 API Key）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                Button {
                    if cloudKeyConfigured {
                        withAnimation(DS.Motion.snappy) { preferCloudRecognition.toggle() }
                    } else {
                        showingCloudKey = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: usingCloud ? "sparkles" : "iphone.gen3")
                            .font(.caption2.weight(.bold))
                        Text(usingCloud ? "DeepSeek" : (cloudKeyConfigured ? "本机离线" : "配 Key"))
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(usingCloud ? DS.Palette.accentFill : DS.Palette.cardElevated, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(usingCloud ? Color.white.opacity(0.18) : DS.Palette.hairline, lineWidth: 1)
                    )
                    .foregroundStyle(usingCloud ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .disabled(reading)
            }

            // 两大核心主按钮：系统原相机拍照 + 从相册单选/连选多张
            let captureLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: DS.Space.s)) : AnyLayout(HStackLayout(spacing: DS.Space.s))
            captureLayout {
                Button {
                    startCapture(useDocumentScanner: false)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "camera.fill")
                                .font(.title3.weight(.semibold))
                            Spacer()
                            Text("推荐")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.24), in: Capsule())
                        }
                        Text("原相机拍照")
                            .font(.headline.weight(.bold))
                        Text("调用 iOS 原生相机 · 自动微距")
                            .font(.caption)
                            .opacity(0.92)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(.white)
                    .padding(DS.Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: [DS.Palette.accentFill, DS.Palette.accentFill.blended(with: .black, 0.18)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                    )
                }
                .buttonStyle(PressableStyle())
                .disabled(reading)
                .accessibilityIdentifier("passplan.capture.camera")

                orderedAlbumPickerButton
                    .buttonStyle(.plain)
                    .disabled(reading)
                    .accessibilityIdentifier("passplan.capture.album")
            }

            // 辅助功能轻量网格（保留连续快拍、文档扫描、Excel、粘贴表格与地面站配置）
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.xs), count: typeSize.isAccessibilitySize ? 1 : 2),
                      spacing: DS.Space.xs) {
                secondaryActionPill(title: "多张连拍", icon: "camera.on.rectangle.fill", tint: DS.Palette.accent) {
                    startBurstCapture()
                }
                .disabled(reading)
                .accessibilityIdentifier("passplan.capture.burst")

                secondaryActionPill(title: "文档扫描", icon: "doc.viewfinder", tint: DS.Palette.info) {
                    startCapture(useDocumentScanner: true)
                }
                .disabled(reading)
                .accessibilityIdentifier("passplan.capture.scanner")

                secondaryActionPill(title: "导入 Excel", icon: "tablecells", tint: DS.Palette.success) {
                    importing = true
                }
                .disabled(reading)

                secondaryActionPill(title: "粘贴表格", icon: "doc.on.clipboard", tint: DS.Palette.warning) {
                    read { try PlanReader.readClipboard() }
                }
                .disabled(reading)

                NavigationLink {
                    PassPlanOperatorsView()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.number")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                        Text("地面站与运营商")
                            .font(DS.Font.callout)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("passplan.operators.open")
            }

            if reading {
                // 高对比度识别进度条：固定实心 cardElevated + .primary 主文字，切换任意 App 主题色或深浅模式都一清二楚
                HStack(spacing: DS.Space.xs) {
                    DSSpinner(size: 16)
                    Text(readingStage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button {
                        cancelReading()
                    } label: {
                        Text("取消")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DS.Palette.danger)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(DS.Palette.danger.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        .strokeBorder(DS.Palette.accent.opacity(0.55), lineWidth: 1.2)
                )
            }

            if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(DS.Palette.danger)
                    if lastCloudImage != nil, let diag = DeepSeekPlanReader.lastDiagnosticSummary, !diag.isEmpty {
                        Text("诊断码：\(diag)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    if let fallbackImage = lastCloudImage {
                        Button {
                            processLocalPhotos([fallbackImage])
                        } label: {
                            Label("改用本机离线识别这张图", systemImage: "text.viewfinder")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(DS.Palette.accentFill, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(reading)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        .strokeBorder(DS.Palette.danger.opacity(0.28), lineWidth: 1)
                )
            }
        }
        .card()
    }

    @ViewBuilder
    private var orderedAlbumPickerButton: some View {
        if #available(iOS 17.0, *) {
            PhotosPicker(
                selection: $pickedPhotos,
                maxSelectionCount: 12,
                selectionBehavior: .ordered,
                matching: .images
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                        Spacer()
                    }
                    Text("从相册选图")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("支持单张或按顺序连选多张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                        .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                )
            }
        } else {
            PhotosPicker(
                selection: $pickedPhotos,
                maxSelectionCount: 12,
                matching: .images
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                        Spacer()
                    }
                    Text("从相册选图")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("支持单张或按顺序连选多张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                        .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                )
            }
        }
    }

    private func secondaryActionPill(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: - 按顺序发送总控卡

    private func sequentialDispatchCard(_ snap: DerivedPlanSnapshot) -> some View {
        let grouped = snap.grouped
        let groups = grouped.sendable
        let names = groups.map(\.name)
        let sentCount = names.filter(isDispatched).count
        let unsent = names.filter { !isDispatched($0) }
        let nextName = unsent.first
        let lostCount = grouped.all.first { $0.name == PassPlan.unassigned }?.rows.count ?? 0
        let targetName = nextName ?? names.first
        let targetStep = targetName.flatMap { names.firstIndex(of: $0) }.map { $0 + 1 } ?? 1
        let canSendTargetImage = !reading && imagesAreCurrent && targetName.flatMap({ images[$0] }) != nil

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            // 顶部总览指标条
            HStack(spacing: DS.Space.xs) {
                metricPill(title: "计划条数", value: "\(rows.count)", tint: DS.Palette.accent)
                metricPill(title: "发送进度", value: "\(sentCount)/\(groups.count) 家",
                           tint: sentCount == groups.count && !groups.isEmpty ? DS.Palette.success : DS.Palette.info)
                metricPill(title: "待核对", value: "\(grouped.doubtful) 条",
                           tint: grouped.doubtful > 0 ? DS.Palette.warning : DS.Palette.success)
            }

            // 按顺序发送队列可视化进度条
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Label("按顺序发送队列", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if groups.count > 1 {
                            Button {
                                autoAdvanceWeChat.toggle()
                                if !autoAdvanceWeChat { cancelAutoAdvance() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: autoAdvanceWeChat ? "bolt.circle.fill" : "pause.circle")
                                        .font(.caption2.weight(.bold))
                                    Text(autoAdvanceWeChat ? "自动跳下一家" : "手动点下一家")
                                        .font(.caption2.weight(.bold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    autoAdvanceWeChat ? DS.Palette.accentFill : DS.Palette.cardElevated,
                                    in: Capsule()
                                )
                                .foregroundStyle(autoAdvanceWeChat ? Color.white : Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        if sentCount > 0 {
                            Button("重置进度") { invalidateAllDelivery() }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DS.Palette.accent)
                        }
                    }

                    let indexedGroups = groups.enumerated().map { IndexedOperatorGroup(orderNumber: $0.offset + 1, group: $0.element) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(indexedGroups) { entry in
                                let group = entry.group
                                let sent = isDispatched(group.name)
                                let isNext = group.name == nextName
                                let hasIssue = (snap.issueCountByOperator[group.name] ?? 0) > 0
                                Button {
                                    openPreview([group.name], useText: false)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("\(entry.orderNumber)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .frame(width: 17, height: 17)
                                            .background(sent ? DS.Palette.success : (isNext ? DS.Palette.accentFill : DS.Palette.hairline), in: Circle())
                                            .foregroundStyle(sent || isNext ? .white : .secondary)
                                        Text(group.name)
                                            .font(.caption.weight(isNext ? .bold : .semibold))
                                            .foregroundStyle(isNext ? DS.Palette.accent : .primary)
                                        if sent {
                                            Image(systemName: "checkmark")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(DS.Palette.success)
                                        } else if hasIssue {
                                            Circle()
                                                .fill(DS.Palette.warning)
                                                .frame(width: 6, height: 6)
                                        } else if isNext {
                                            Text("下一家")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(DS.Palette.accent)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isNext ? DS.Palette.accentSoft : (sent ? DS.Palette.success.opacity(0.10) : DS.Palette.surfaceSunken),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(isNext ? DS.Palette.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if let nextWaiting = pendingAutoNextOperator {
                    HStack(spacing: 8) {
                        DSSpinner(size: 14)
                        Text(lastDispatchedOperator.map { "已发「\($0)」，正在自动跳到下一家「\(nextWaiting)」…" }
                             ?? "正在自动跳到下一家「\(nextWaiting)」…")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button("暂停") { cancelAutoAdvance() }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        if let lastSent = lastDispatchedOperator, isDispatched(lastSent) {
                            Button("撤回") { undoLastDispatched(lastSent) }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DS.Palette.accent)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                            .strokeBorder(DS.Palette.accent.opacity(0.45), lineWidth: 1)
                    )
                } else if let prompt = unconfirmedShare {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "questionmark.circle.fill")
                                .foregroundStyle(DS.Palette.warning)
                            Text("刚才在微信里发完「\(prompt.name)」了吗？")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Button("关闭") { unconfirmedShare = nil }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Button {
                                confirmUnconfirmedShare(prompt)
                            } label: {
                                Text("已发完，马上发下一家")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(DS.Palette.success, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                retryUnconfirmedShare(prompt)
                            } label: {
                                Text("重发「\(prompt.name)」")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(DS.Palette.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(DS.Palette.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous).stroke(DS.Palette.warning.opacity(0.35), lineWidth: 1))
                } else if let lastSent = lastDispatchedOperator, isDispatched(lastSent) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(DS.Palette.success)
                        Text("已标记「\(lastSent)」已发")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("没发出？撤回") {
                            undoLastDispatched(lastSent)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DS.Palette.success.opacity(0.10), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                }

                // 主操作按钮：开启「自动跳下一家」时，发完当前家返回 App 后自动收尾并无缝弹出下一家微信分享
                Button {
                    cancelAutoAdvance()
                    if unsent.isEmpty {
                        invalidateAllDelivery()
                    }
                    if let target = targetName {
                        sendOperator(target, step: unsent.isEmpty ? 1 : targetStep, total: names.count, useText: false, autoContinue: true)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: unsent.isEmpty ? "arrow.clockwise" : "paperplane.fill")
                            .font(.subheadline.weight(.bold))
                        Text(sequentialButtonTitle(names: names, unsent: unsent, targetStep: targetStep))
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        LinearGradient(
                            colors: canSendTargetImage
                                ? [DS.Palette.accentFill, DS.Palette.accentFill.blended(with: .black, 0.16)]
                                : [Color.gray.opacity(0.45), Color.gray.opacity(0.45)],
                            startPoint: .leading, endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                    )
                }
                .buttonStyle(PressableStyle())
                .disabled(!canSendTargetImage || activeSystemShare != nil)
                .accessibilityIdentifier("passplan.sequential.send")

                // 次级操作行：发当前这家文字 / 总览预览 / 补一条
                HStack(spacing: DS.Space.xs) {
                    Button {
                        cancelAutoAdvance()
                        if let target = targetName {
                            sendOperator(target, step: targetStep, total: names.count, useText: true, autoContinue: true)
                        }
                    } label: {
                        Label("发这一家文字", systemImage: "text.alignleft")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(reading || targetName == nil || activeSystemShare != nil)

                    Button {
                        openPreview(names, useText: false)
                    } label: {
                        Label("总览预览", systemImage: "eye")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(reading)
                    .accessibilityIdentifier("passplan.preview.open")

                    Button {
                        editing = EditingRow(sourceID: store.passPlan.sourceID, index: nil, row: PassPlanRow(), format: .recognizedContent)
                    } label: {
                        Label("补一条", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(reading)
                }
            } else {
                Button {
                    editing = EditingRow(sourceID: store.passPlan.sourceID, index: nil, row: PassPlanRow(), format: .recognizedContent)
                } label: {
                    Label("手动补录一条计划", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        .foregroundStyle(DS.Palette.accent)
                }
                .buttonStyle(.plain)
            }

            // 筛选条 + 简洁状态提示（默认显示全部，点击任意行即可手动修改）
            Picker("查看范围", selection: $onlyReview) {
                Text("全部（\(rows.count)）").tag(false)
                Text("仅存疑（\(grouped.doubtful)）").tag(true)
            }
            .pickerStyle(.segmented)

            if onlyReview && grouped.doubtful == 0 {
                Label("没有标黄存疑项，切换到「全部」可查看或修改任意一条计划。", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.success)
            }
            if snap.removableDuplicateCount > 0 {
                HStack(spacing: 8) {
                    Label("检测到 \(snap.removableDuplicateCount) 条完全重复计划，可核对或一键清理", systemImage: "doc.on.doc.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("一键去重") {
                        confirmingDedup = true
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(DS.Palette.accentFill, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("passplan.dedup.clean")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(DS.Palette.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
            }
            if lostCount > 0 {
                Label("\(lostCount) 条暂未归属到运营商，请在下方先指定归属或点开修改站名。", systemImage: "questionmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.warning)
            }
            if grouped.excluded > 0 {
                Label("\(grouped.excluded) 条 test 状态计划已自动排除，不参与发送。", systemImage: "nosign")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if rules.isEmpty {
                Text("当前按站名「-」前自动分组；在「运营商对照表」中可固定各家发送顺序。点按钮调起微信分享直接选群即可。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(autoAdvanceWeChat
                     ? "按对照表顺序连发微信：发完当前家切回本 App 后自动滚到并弹出下一家，点面板 × 随时暂停；点任意计划可修改。"
                     : "已切换手动模式：发完一家返回后，点底部或顶部主按钮发下一家；点任意计划可修改。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !grouped.idle.isEmpty && !onlyReview {
                Text("本批无计划：\(grouped.idle.joined(separator: "、"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("passplan.sequential.card")
    }

    private func metricPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
    }

    private func sequentialButtonTitle(names: [String], unsent: [String], targetStep: Int) -> String {
        guard let first = names.first else { return "发图片到微信" }
        if unsent.isEmpty {
            return names.count == 1
                ? "再发一遍：\(first)"
                : "全部 \(names.count) 家已发 · 重发第 1 家：\(first)"
        }
        let next = unsent[0]
        if names.count == 1 {
            return "发图片到微信：\(next)"
        }
        if unsent.count == names.count {
            return "发第 1/\(names.count) 家到微信：\(next)"
        }
        return "发下一家到微信（\(targetStep)/\(names.count)）：\(next)"
    }

    // MARK: - 运营商扁平懒加载列表（单层 LazyVStack，200 条/长图 120Hz 零卡顿）

    @ViewBuilder
    private func planCards(_ snap: DerivedPlanSnapshot) -> some View {
        let grouped = snap.grouped
        let nextUnsent = grouped.sendable.map(\.name).first(where: { !isDispatched($0) })
        if let lost = grouped.all.first(where: { $0.name == PassPlan.unassigned }) {
            unassignedSection(lost.rows, known: grouped.sendable.map(\.name), snap: snap)
        }

        let visibleSendable = grouped.sendable.enumerated().compactMap { offset, group -> IndexedOperatorGroup? in
            (!onlyReview || !(snap.reviewIndexedByOperator[group.name]?.isEmpty ?? true))
                ? IndexedOperatorGroup(orderNumber: offset + 1, group: group)
                : nil
        }
        ForEach(visibleSendable) { entry in
            operatorSection(
                entry.group,
                orderNumber: entry.orderNumber,
                nextUnsentName: nextUnsent,
                snap: snap
            )
        }

        let resting = grouped.resting.filter { !onlyReview || !(snap.reviewIndexedByOperator[$0.name]?.isEmpty ?? true) }
        if !resting.isEmpty {
            restingSection(resting, snap: snap)
        }

        if !onlyReview, grouped.excluded > 0 {
            excludedCard(snap.excludedRows, snap: snap)
                .padding(.bottom, DS.Space.m)
        }
    }

    private func rowsBucket(for name: String, in snap: DerivedPlanSnapshot) -> [IndexedPassRow] {
        onlyReview ? (snap.reviewIndexedByOperator[name] ?? []) : (snap.allIndexedByOperator[name] ?? [])
    }

    private func flatSectionFill(tint: Color?) -> Color {
        guard let tint else { return DS.Palette.cardSurface }
        return DS.Palette.cardSurface.blended(with: tint, 0.07)
    }

    private func flatSectionBorder(tint: Color?) -> Color {
        guard let tint else { return DS.Palette.hairline }
        return tint.opacity(0.28)
    }

    @ViewBuilder
    private func operatorSection(_ group: OperatorGroup, orderNumber: Int, nextUnsentName: String?, snap: DerivedPlanSnapshot) -> some View {
        let name = group.name
        let urgent = snap.urgentOperators.contains(name)
        let dispatched = isDispatched(name)
        let confirmed = store.passPlan.confirmedReceipts[name] != nil
        let allVisibleRows = rowsBucket(for: name, in: snap)
        let isExpanded = onlyReview || expandedOperators.contains(name) || allVisibleRows.count <= Self.collapsedRowLimit
        let displayedRows = isExpanded ? allVisibleRows : Array(allVisibleRows.prefix(Self.collapsedRowLimit))
        let hiddenCount = max(0, allVisibleRows.count - displayedRows.count)
        let hiddenIssuesCount = hiddenCount > 0
            ? allVisibleRows.dropFirst(Self.collapsedRowLimit).filter { snap.audit[$0.offset] != nil }.count
            : 0
        let canShareImage = !reading && imagesAreCurrent && images[name] != nil
        let tint: Color? = urgent ? DS.Palette.danger : (dispatched ? DS.Palette.success : nil)
        let fill = flatSectionFill(tint: tint)
        let border = flatSectionBorder(tint: tint)
        let shouldAutoContinueFromCard = autoAdvanceWeChat && !dispatched

        // 1) 运营商卡片头部（独立圆角顶栏 + ScrollViewReader 锚点）
        HStack(spacing: DS.Space.xs) {
            Text("#\(orderNumber)")
                .font(.caption.weight(.bold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(dispatched ? DS.Palette.success.opacity(0.16) : DS.Palette.accentSoft, in: Capsule())
                .foregroundStyle(dispatched ? DS.Palette.success : DS.Palette.accent)

            Text(name)
                .font(DS.Font.headline)
                .foregroundStyle(.primary)

            Text("\(group.rows.count) 条")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if urgent {
                Text("应急")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DS.Palette.danger, in: Capsule())
            }

            if confirmed {
                Label("已确认", systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Palette.success)
            } else if dispatched {
                Label("已发", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Palette.success)
            }

            Spacer(minLength: 4)

            Menu {
                if !dispatched {
                    Button {
                        markOperatorDispatched(name)
                    } label: {
                        Label("标为已发（跳到下一家）", systemImage: "checkmark.circle")
                    }
                }
                if !confirmed {
                    Button {
                        markOperatorConfirmed(name)
                    } label: {
                        Label("标记对方已收到", systemImage: "checkmark.seal")
                    }
                }
                if dispatched || store.passPlan.delivery.requested.contains(name) {
                    Button {
                        invalidateDelivery(name)
                    } label: {
                        Label("重置为未发送", systemImage: "arrow.uturn.backward")
                    }
                }
                Button {
                    openPreview([name], useText: false)
                } label: {
                    Label("预览图片与内容", systemImage: "eye")
                }
                Divider()
                Button(role: .destructive) {
                    store.settings.passPlanSkipped.append(name)
                } label: {
                    Label("标为不用发", systemImage: "eye.slash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.m)
        .padding(.bottom, DS.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2))
        .overlay(alignment: .top) {
            SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2)
                .stroke(border, lineWidth: 0.85)
        }
        .id("op-header-\(name)")

        // 2) 计划逐行（直接作为外层单一 LazyVStack 子项懒回收，零嵌套 LazyVStack 与长卡阴影重绘）
        ForEach(displayedRows) { item in
            rowCard(item.element, at: item.offset, snap: snap)
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, 4)
                .background(fill)
                .overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 0.85) }
                .overlay(alignment: .trailing) { Rectangle().fill(border).frame(width: 0.85) }
        }

        // 3) 展开/收起长表行
        if !onlyReview && allVisibleRows.count > Self.collapsedRowLimit {
            Button {
                withAnimation(DS.Motion.snappy) {
                    if expandedOperators.contains(name) {
                        expandedOperators.remove(name)
                    } else {
                        expandedOperators.insert(name)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                    if isExpanded {
                        Text("收起列表（仅显示前 \(Self.collapsedRowLimit) 条）")
                    } else if hiddenIssuesCount > 0 {
                        Text("展开其余 \(hiddenCount) 条（含 \(hiddenIssuesCount) 条待核对）")
                    } else {
                        Text("展开其余 \(hiddenCount) 条计划（共 \(allVisibleRows.count) 条）")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(hiddenIssuesCount > 0 && !isExpanded ? DS.Palette.warning : DS.Palette.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    (hiddenIssuesCount > 0 && !isExpanded ? DS.Palette.warning.opacity(0.10) : DS.Palette.accentSoft),
                    in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 4)
            .background(fill)
            .overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 0.85) }
            .overlay(alignment: .trailing) { Rectangle().fill(border).frame(width: 0.85) }
        }

        // 4) 运营商卡片底部：缺少切片提示 + 单家直发操作行
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            outputDescription(forOperator: name, snap: snap)

            HStack(spacing: DS.Space.xs) {
                Button {
                    cancelAutoAdvance()
                    sendOperator(
                        name,
                        step: orderNumber,
                        total: snap.grouped.sendable.count,
                        useText: false,
                        autoContinue: shouldAutoContinueFromCard
                    )
                } label: {
                    Label(dispatched ? "重发图片" : "发图片", systemImage: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            canShareImage ? DS.Palette.accentFill : Color.gray.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        )
                        .foregroundStyle(.white)
                }
                .buttonStyle(PressableStyle())
                .disabled(!canShareImage || activeSystemShare != nil)

                Button {
                    cancelAutoAdvance()
                    sendOperator(
                        name,
                        step: orderNumber,
                        total: snap.grouped.sendable.count,
                        useText: true,
                        autoContinue: shouldAutoContinueFromCard
                    )
                } label: {
                    Label("发文字", systemImage: "text.alignleft")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(PressableStyle())
                .disabled(reading || activeSystemShare != nil)

                Button {
                    openPreview([name], useText: false)
                } label: {
                    Image(systemName: "eye")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(PressableStyle())
                .disabled(reading)
                .accessibilityLabel("预览 \(name) 计划图片")
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.xs)
        .padding(.bottom, DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2))
        .overlay(alignment: .bottom) {
            SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2)
                .stroke(border, lineWidth: 0.85)
        }
        .padding(.bottom, DS.Space.m)
    }

    @ViewBuilder
    private func unassignedSection(_ rows: [PassPlanRow], known: [String], snap: DerivedPlanSnapshot) -> some View {
        let names = (rules.map(\.name) + known).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let cloud = store.passPlan.fromDeepSeek
        let unassignedRows = rowsBucket(for: PassPlan.unassigned, in: snap)
        let fill = flatSectionFill(tint: DS.Palette.warning)
        let border = flatSectionBorder(tint: DS.Palette.warning)

        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Label("\(PassPlan.unassigned) · \(rows.count) 条", systemImage: "questionmark.circle.fill")
                    .font(DS.Font.headline)
                    .foregroundStyle(DS.Palette.warning)
                Spacer()
            }

            ForEach(snap.unassignedStations) { summary in
                let station = summary.station
                HStack(spacing: DS.Space.xs) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.isEmpty ? "（未识别出站名）" : station)
                            .font(.subheadline.weight(.semibold))
                        Text("\(summary.count) 条" + summary.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !cloud, let likely = summary.likely {
                        Button("算\(likely)") { assign(station, to: likely) }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(DS.Palette.accentFill, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    if summary.conflicting {
                        NavigationLink {
                            PassPlanOperatorsView()
                        } label: {
                            Text("修正对照表")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(DS.Palette.warning.opacity(0.15), in: Capsule())
                                .foregroundStyle(DS.Palette.warning)
                        }
                    } else if summary.normalizedNonEmpty {
                        Menu {
                            if !snap.sortedRuleNames.isEmpty {
                                Menu("仅限本批归属") {
                                    ForEach(snap.sortedRuleNames, id: \.self) { name in
                                        Button(name) {
                                            pendingRoute = PendingRoute(sourceID: store.passPlan.sourceID, station: station, name: name)
                                        }
                                    }
                                }
                            }
                            ForEach(names, id: \.self) { name in
                                Button(name == summary.likely ? "记住归 \(name)（推荐）" : "记住归 \(name)") { assign(station, to: name) }
                            }
                            Button {
                                newOperatorName = ""
                                newOperatorFor = station
                            } label: {
                                Label("新建一家运营商…", systemImage: "plus")
                            }
                        } label: {
                            Label(cloud || summary.likely == nil ? "分给哪家" : "改归属", systemImage: "arrow.turn.down.right")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(DS.Palette.accentSoft, in: Capsule())
                                .foregroundStyle(DS.Palette.accent)
                        }
                    }
                }
                .padding(10)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.m)
        .padding(.bottom, DS.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2))
        .overlay(alignment: .top) {
            SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2)
                .stroke(border, lineWidth: 0.85)
        }

        ForEach(unassignedRows) { item in
            rowCard(item.element, at: item.offset, snap: snap)
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, 4)
                .background(fill)
                .overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 0.85) }
                .overlay(alignment: .trailing) { Rectangle().fill(border).frame(width: 0.85) }
        }

        Text("点「分给哪家」即可归类；若站名识别有错字，点上方任意一条直接修改。")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Space.m)
            .padding(.top, DS.Space.xs)
            .padding(.bottom, DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2))
            .overlay(alignment: .bottom) {
                SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2)
                    .stroke(border, lineWidth: 0.85)
            }
            .padding(.bottom, DS.Space.m)
    }

    @ViewBuilder
    private func restingSection(_ groups: [OperatorGroup], snap: DerivedPlanSnapshot) -> some View {
        let fill = flatSectionFill(tint: nil)
        let border = flatSectionBorder(tint: nil)

        Text("不用发的运营商")
            .font(DS.Font.headline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Space.m)
            .padding(.top, DS.Space.m)
            .padding(.bottom, DS.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2))
            .overlay(alignment: .top) {
                SectionCardCornerShape(corners: [.topLeft, .topRight], radius: DS.Radius.l + 2)
                    .stroke(border, lineWidth: 0.85)
            }

        ForEach(groups, id: \.name) { group in
            HStack {
                Text("\(group.name) · \(group.rows.count) 条")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复发送") {
                    store.settings.passPlanSkipped.removeAll { $0 == group.name }
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(DS.Palette.accentSoft, in: Capsule())
                .foregroundStyle(DS.Palette.accent)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 6)
            .background(fill)
            .overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 0.85) }
            .overlay(alignment: .trailing) { Rectangle().fill(border).frame(width: 0.85) }

            ForEach(rowsBucket(for: group.name, in: snap)) { item in
                rowCard(item.element, at: item.offset, snap: snap)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, 4)
                    .background(fill)
                    .overlay(alignment: .leading) { Rectangle().fill(border).frame(width: 0.85) }
                    .overlay(alignment: .trailing) { Rectangle().fill(border).frame(width: 0.85) }
            }
        }

        Color.clear
            .frame(height: DS.Space.m)
            .background(fill, in: SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2))
            .overlay(alignment: .bottom) {
                SectionCardCornerShape(corners: [.bottomLeft, .bottomRight], radius: DS.Radius.l + 2)
                    .stroke(border, lineWidth: 0.85)
            }
            .padding(.bottom, DS.Space.m)
    }

    private func excludedCard(_ excluded: [IndexedPassRow], snap: DerivedPlanSnapshot) -> some View {
        DisclosureGroup {
            VStack(spacing: DS.Space.xs) {
                ForEach(excluded) { item in
                    rowCard(item.element, at: item.offset, snap: snap)
                }
            }
            .padding(.top, DS.Space.xs)
        } label: {
            Label("已排除 \(excluded.count) 条 test 计划（不发送）", systemImage: "nosign")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: - 单条可编辑计划行卡片（O(1) 预计算模型，滚动零解析零重绘）

    private func rowCard(_ row: PassPlanRow, at index: Int, snap: DerivedPlanSnapshot) -> some View {
        let sourceID = store.passPlan.sourceID
        let stripData = snap.stripDataByOffset[index]
        let model = snap.rowModels[index] ?? PassPlanRowCardBody.Model(
            isOriginalImage: imageFormat == .originalImage,
            station: row.station,
            timeText: "",
            satText: row.satellite.isEmpty ? row.satelliteID : row.satellite,
            metaText: row.station,
            isUrgent: false,
            isExcluded: PassPlan.isExcludedFromSending(row),
            flagged: false,
            problemsText: "",
            reviewedText: "",
            stripCacheKey: "",
            stripByteCount: 0,
            stripAspectRatio: nil
        )

        return Button {
            edit(row, at: index, sourceID: sourceID)
        } label: {
            PassPlanRowCardBody(model: model, stripData: stripData)
                .equatable()
        }
        .buttonStyle(.plain)
        .disabled(reading)
        .accessibilityIdentifier("passplan.row.edit")
    }

    // MARK: - 底部折叠设置卡

    private var settingsCard: some View {
        DisclosureGroup(isExpanded: $showingSettings) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Divider()
                NavigationLink {
                    PassPlanOperatorsView()
                } label: {
                    HStack {
                        Label("运营商对照表与发送顺序", systemImage: "list.number")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(rules.isEmpty ? "未配置" : "\(rules.count) 家")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }

                Divider()

                Button {
                    showingCloudKey = true
                } label: {
                    HStack {
                        Label("DeepSeek API Key", systemImage: "key.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(cloudKeyConfigured ? "已配置" : "未设置")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(cloudKeyConfigured ? DS.Palette.success : .secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                Divider()

                Toggle(isOn: $store.settings.passPlanOriginal) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("图片优先裁切原图")
                            .font(.subheadline.weight(.medium))
                        Text(store.settings.passPlanOriginal
                             ? "本机离线识别时裁切原照片各行；手动修改文字后建议关闭此项以发重绘表格"
                             : "根据核对修改后的文字重新绘制清晰白底表格图")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("图片附带提示语")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    DraftTextField("普通计划提示语（例如：麻烦确认一下数传计划）", value: store.settings.passPlanCaption) {
                        store.settings.passPlanCaption = $0
                    }
                    .textFieldStyle(DSFieldStyle())
                    DraftTextField("应急计划提示语（含应急行时自动使用）", value: store.settings.passPlanUrgentCaption) {
                        store.settings.passPlanUrgentCaption = $0
                    }
                    .textFieldStyle(DSFieldStyle())
                }

                Divider()

                Toggle("每天定时提醒发计划", isOn: $store.settings.passPlanReminder)
                    .font(.subheadline.weight(.medium))
                if store.settings.passPlanReminder {
                    DatePicker("提醒时间", selection: reminderTime, displayedComponents: .hourAndMinute)
                        .font(.subheadline)
                }

                Divider()

                Button {
                    let text = ActivityShare.recentTraceText
                    if text.isEmpty {
                        ToastCenter.shared.show("暂无最近的分享诊断记录", style: .info)
                    } else {
                        UIPasteboard.general.string = text
                        ToastCenter.shared.show("已复制最近分享诊断日志", style: .success)
                    }
                } label: {
                    Label("复制最近分享诊断日志", systemImage: "doc.on.doc")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("passplan.settings.copyTrace")
            }
            .padding(.top, DS.Space.xs)
        } label: {
            HStack {
                Label("发送与提醒设置", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(store.settings.passPlanOriginal ? "原图优先" : "重绘表格")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    // MARK: - 导航、弹窗与输入

    private var navigationContent: some View {
        planBody
            .hidesFloatingTabBar()
            .navigationTitle("发数传计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !rows.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空", role: .destructive) { clearing = true }
                    }
                }
            }
    }

    private var reviewContent: some View {
        navigationContent
            .confirmationDialog("把读到的计划全部清空？", isPresented: $clearing, titleVisibility: .visible) {
                Button("全部清空", role: .destructive) {
                    cancelAutoAdvance()
                    restoreReminderIfNeeded()
                    store.passPlan = PassPlanSession()
                    problem = nil
                }
            }
            .alert(item: $pendingRoute) { chosen in
                Alert(title: Text("仅修改本批归属？"),
                      message: Text("把「\(chosen.station)」仅在本批归给「\(chosen.name)」，不改动运营商对照表。"),
                      primaryButton: .default(Text("确认")) { applyBatchRoute(chosen) },
                      secondaryButton: .cancel())
            }
            .alert(item: $blockedReview) { item in
                Alert(
                    title: Text("先核对或修改这一条"),
                    message: Text("\(item.summary)\n\n\(item.issues)"),
                    primaryButton: .default(Text("去修改")) {
                        edit(item.row, at: item.rowIndex, sourceID: store.passPlan.sourceID, format: item.format)
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
    }

    private var captureContent: some View {
        reviewContent
            .fullScreenCover(isPresented: $scanning, onDismiss: { handleCapturedPhotoDismiss(allowContinueNativeCamera: false) }) {
                DocumentScanner { pages in acceptCapturedPages(pages) }
                    .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showingCamera, onDismiss: { handleCapturedPhotoDismiss(allowContinueNativeCamera: true) }) {
                CameraPicker { image in capturedPages.append(image) }
                    .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showingBurstCamera, onDismiss: { handleCapturedPhotoDismiss(allowContinueNativeCamera: false) }) {
                PassPlanBurstCameraView { pages in acceptCapturedPages(pages) }
            }
            .onChange(of: pickedPhotos) { items in
                guard !items.isEmpty else { return }
                pickedPhotos = []
                guard !reading else { return }
                handleSelectedAlbumItems(items)
            }
            .sheet(item: $pendingPhotoSheet) { sheet in
                recognitionModeSheet(for: sheet)
                    .presentationDetents([.height(sheet.allowContinueNativeCamera ? 430 : 370), .medium])
                    .presentationDragIndicator(.visible)
            }
    }

    /// 独立高对比度识别方式选择面板：使用 `.sheet(item:)` 绑定不可变载荷，
    /// 彻底修复首次拍完照 SwiftUI 读取旧 `nil` 状态导致漏掉「继续用原相机拍下一张」按钮的问题。
    private func recognitionModeSheet(for sheet: PendingPhotoSheet) -> some View {
        let count = sheet.count
        let allowContinue = sheet.allowContinueNativeCamera
        let useCloudPrimary = preferCloudRecognition && cloudKeyConfigured
        return ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(allowContinue ? "已拍 \(count) 张照片 · 选择下一步" : "已准备 \(count) 张照片 · 选择操作")
                        .font(DS.Font.headline)
                        .foregroundStyle(.primary)
                    Text(useCloudPrimary
                         ? "DeepSeek 模式先调用官方高精 OCR 逐字读取全分辨率中文与表格，再结合原图和地面站词表复核应急角标与黄色警告。"
                         : "可继续用原相机拍下一页，或直接开始本机离线识别（多页自动沿用表头并去重）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if useCloudPrimary {
                    Button {
                        pendingPhotoSheet = nil
                        processCloudPhoto(sheet)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.subheadline.weight(.bold))
                            Text("用 DeepSeek 高精 OCR + AI 分析（\(count) 张）")
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            LinearGradient(
                                colors: [DS.Palette.accentFill, DS.Palette.accentFill.blended(with: .black, 0.16)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        )
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("passplan.confirm.deepseek")

                    if allowContinue {
                        continueCameraButton(count: count, keeping: sheet.capturedImages)
                    }

                    Button {
                        pendingPhotoSheet = nil
                        processLocalPendingPhoto(sheet)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "iphone.gen3")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("改用本机离线识别（不联网）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                                .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    Button {
                        pendingPhotoSheet = nil
                        processLocalPendingPhoto(sheet)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "iphone.gen3")
                                .font(.subheadline.weight(.bold))
                            Text("开始本机离线识别（\(count) 张）")
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            LinearGradient(
                                colors: [DS.Palette.accentFill, DS.Palette.accentFill.blended(with: .black, 0.16)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                        )
                    }
                    .buttonStyle(PressableStyle())

                    if allowContinue {
                        continueCameraButton(count: count, keeping: sheet.capturedImages)
                    }

                    if cloudKeyConfigured {
                        Button {
                            pendingPhotoSheet = nil
                            processCloudPhoto(sheet)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(DS.Palette.accent)
                                Text("改用 DeepSeek 高精 OCR + AI 分析（\(count) 张）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                                    .strokeBorder(DS.Palette.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("passplan.confirm.deepseek")
                    }
                }

                Button {
                    pendingPhotoSheet = nil
                    capturedPages = []
                } label: {
                    Text("取消")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
            .padding(DS.Space.m)
        }
        .background(DS.Palette.background.ignoresSafeArea())
    }

    private func continueCameraButton(count: Int, keeping images: [UIImage]) -> some View {
        Button {
            pendingPhotoSheet = nil
            continueNativeCameraCapture(keeping: images)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Palette.accent)
                Text("继续用原相机拍下一张（已拍 \(count) 张）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                    .strokeBorder(DS.Palette.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("passplan.confirm.continueCamera")
    }

    private var editingContent: some View {
        captureContent
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .data,
                                                .commaSeparatedText, .tabSeparatedText, .plainText]) { result in
                readImportedFile(result)
            }
            .sheet(item: $editing) { target in editorView(target) }
            .sheet(item: $sharePreview, onDismiss: { pendingReceipt = nil }) { request in
                sharePreviewView(request)
            }
            .sheet(isPresented: $showingCloudKey, onDismiss: loadCloudKeyStatus) {
                DeepSeekPlanKeyView()
            }
    }

    private var namingContent: some View {
        editingContent
            .confirmationDialog("一键清理完全重复的计划行？", isPresented: $confirmingDedup, titleVisibility: .visible) {
                Button("保留每组首条并清理重复", role: .destructive) {
                    deduplicateExactRows()
                }
            } message: {
                Text("仅清理站名、卫星、圈号、起止时间、通道与状态完全一致的重复行；不同通道或不同时间的计划均会保留。")
            }
            .alert("新的一家运营商", isPresented: newOperatorPresented) {
                TextField("运营商名字", text: $newOperatorName)
                Button("保存", action: saveOperatorName)
                Button("取消", role: .cancel) { newOperatorFor = nil }
            } message: {
                if store.passPlan.fromDeepSeek {
                    Text("只把完整站名「\(newOperatorFor ?? "")」记给这一家；不会影响相似站名。")
                } else {
                    Text("「\(newOperatorFor.map(PassPlan.suggestedPrefix(of:)) ?? "")」开头的站以后都算这一家")
                }
            }
    }

    private var newOperatorPresented: Binding<Bool> {
        Binding(get: { newOperatorFor != nil }, set: { if !$0 { newOperatorFor = nil } })
    }

    private func editorView(_ target: EditingRow) -> some View {
        NavigationStack {
            PassPlanRowEditor(
                sourceID: target.sourceID,
                row: target.row,
                layout: layout,
                rules: rules,
                isNew: target.index == nil,
                sourceImage: target.sourceImage,
                sourceHeader: target.sourceHeader,
                sourcePageData: target.sourcePageData,
                sourcePages: target.sourcePages,
                sourcePageCacheKey: target.sourcePageCacheKey,
                sendsOriginal: target.format == .originalImage,
                sortedRuleNames: target.sortedRuleNames,
                canBatchRoute: target.canBatchRoute,
                onBatchRoute: { chosenName in
                    pendingRoute = PendingRoute(sourceID: target.sourceID, station: target.row.station, name: chosenName)
                }
            ) { saved in
                saveEditedRow(saved, for: target)
            }
        }
    }

    private func saveEditedRow(_ saved: PassPlanRow?, for target: EditingRow) {
        guard target.sourceID == store.passPlan.sourceID else {
            ToastCenter.shared.show("计划已经更新，请重新打开要修改的那一条", style: .warning)
            return
        }
        if let i = target.index {
            guard store.passPlan.rows.indices.contains(i), store.passPlan.rows[i] == target.row else {
                ToastCenter.shared.show("这一条已经变化，请重新打开修改", style: .warning)
                return
            }
            let old = store.passPlan.rows[i]
            if let saved {
                store.passPlan.rows[i] = saved
                // 如果用户手动修正了文字内容，而当前开着「发原图」，提醒用户自动切回重绘表格或保持文字更新
                if editedTextFields(old, saved), store.settings.passPlanOriginal, store.passPlan.fromPhotos {
                    store.settings.passPlanOriginal = false
                    ToastCenter.shared.show("已保存修改，并自动切换为重绘表格图以体现修改内容", style: .success)
                } else if !editedTextFields(old, saved),
                          old.recognitionIssues != nil, saved.recognitionIssues == nil {
                    ToastCenter.shared.show("已标为已核对", style: .success)
                }
            } else {
                store.passPlan.rows.remove(at: i)
            }
            if saved.map({ editedPayload(old, $0) }) != false { store.passPlan.changesRecordedAt = Date() }
            if let name = resolved(old.station), saved.map({ editedPayload(old, $0) }) != false {
                invalidateDelivery(name)
            }
        } else if let saved {
            store.passPlan.rows.append(saved)
            store.passPlan.changesRecordedAt = Date()
        }
        if let saved, let name = resolved(saved.station), target.index == nil || editedPayload(target.row, saved) {
            invalidateDelivery(name)
        }
    }

    // MARK: - 拍照与选图流程（默认 iOS 系统原相机，不强制扫描，支持多页与相册连选）

    private func startCapture(useDocumentScanner: Bool = false) {
        guard !reading else { return }
        capturedPages = []
        problem = nil
        if useDocumentScanner && DocumentScanner.isSupported {
            scanning = true
        } else {
            showingCamera = true
        }
    }

    private func startBurstCapture() {
        guard !reading else { return }
        capturedPages = []
        problem = nil
        showingBurstCamera = true
    }

    private func continueNativeCameraCapture(keeping existing: [UIImage]) {
        capturedPages = existing
        pendingPhotoSheet = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            showingCamera = true
        }
    }

    private func acceptCapturedPages(_ pages: [UIImage]) {
        capturedPages = pages
    }

    private func handleCapturedPhotoDismiss(allowContinueNativeCamera: Bool) {
        let pages = capturedPages
        guard !pages.isEmpty else { return }
        capturedPages = []
        guard !reading else { return }
        loadCloudKeyStatus()
        if allowContinueNativeCamera || (preferCloudRecognition && cloudKeyConfigured) {
            Task { @MainActor in
                await Task.yield()
                pendingPhotoSheet = PendingPhotoSheet(
                    payload: .capture(pages, allowContinueNativeCamera: allowContinueNativeCamera)
                )
            }
        } else {
            processLocalPhotos(pages)
        }
    }

    private func handleSelectedAlbumItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        loadCloudKeyStatus()
        if preferCloudRecognition && cloudKeyConfigured {
            pendingPhotoSheet = PendingPhotoSheet(payload: .album(items))
        } else {
            processLocalAlbumItems(items)
        }
    }

    private func loadCloudKeyStatus() {
        let configured = !(Keychain.get(.deepSeekPlanAPIKey) ?? "").isEmpty
        cloudKeyConfigured = configured
        if !configured {
            preferCloudRecognition = false
        }
    }

    private static func stationGlossary(from rules: [PassPlan.OperatorRule]) -> [String] {
        var seen = Set<String>()
        var list: [String] = []
        for rule in rules {
            for candidate in [rule.name] + rule.prefixes + (rule.exactStations ?? []) {
                let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, seen.insert(clean).inserted {
                    list.append(clean)
                }
            }
        }
        return list
    }

    private func processCloudPhoto(_ sheet: PendingPhotoSheet) {
        capturedPages = []
        guard let key = Keychain.get(.deepSeekPlanAPIKey), !key.isEmpty else {
            showingCloudKey = true
            problem = "请先设置 DeepSeek API Key，或切换到「本机离线」直接识别。"
            return
        }
        let stationHints = Self.stationGlossary(from: rules)
        readBatch(fromDeepSeek: true) {
            let images: [UIImage]
            do {
                switch sheet.payload {
                case .album(let selectedItems):
                    readingStage = "正在载入 \(selectedItems.count) 张图片…"
                    var loaded: [UIImage] = []
                    loaded.reserveCapacity(selectedItems.count)
                    for selected in selectedItems {
                        if let bytes = try await selected.loadTransferable(type: Data.self),
                           let selectedImage = UIImage(data: bytes) {
                            loaded.append(selectedImage)
                        }
                    }
                    guard !loaded.isEmpty else { throw DeepSeekPlanPhoto.Failure.unreadable }
                    images = loaded
                case .capture(let captured, _):
                    guard !captured.isEmpty else { throw DeepSeekPlanPhoto.Failure.unreadable }
                    images = captured
                }
                lastCloudImage = images.first
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw DeepSeekPlanPhoto.Failure.unreadable
            }
            readingStage = images.count > 1
                ? "正在后台准备 \(images.count) 张高清原图…"
                : "正在后台准备高清原图…"
            let prepared = try await DeepSeekPlanPhoto.prepareBurst(images)
            try Task.checkCancellation()
            let readingResult: PassPlan.Reading
            if prepared.count == 1 {
                readingStage = "正在用 DeepSeek 高精 OCR + AI 逐字识别表格…"
                readingResult = try await DeepSeekPlanReader.read(
                    imageData: prepared[0].ocrJPEG,
                    visualImageData: prepared[0].visualJPEG,
                    apiKey: key,
                    knownStations: stationHints,
                    useOCR: true
                )
            } else {
                readingStage = "正在高精 OCR 识字（0/\(prepared.count) 张）…"
                let reportStage: @MainActor @Sendable (String) -> Void = { readingStage = $0 }
                readingResult = try await DeepSeekPlanReader.readBurst(
                    imagesData: prepared.map(\.ocrJPEG),
                    visualImagesData: prepared.map(\.visualJPEG),
                    apiKey: key,
                    knownStations: stationHints,
                    useOCR: true
                ) { stage in
                    await reportStage(stage)
                }
            }
            lastCloudImage = nil
            return (readingResult, prepared.map(\.ocrJPEG))
        }
    }

    private func processLocalPendingPhoto(_ sheet: PendingPhotoSheet) {
        capturedPages = []
        switch sheet.payload {
        case .album(let selectedItems):
            processLocalAlbumItems(selectedItems)
        case .capture(let captured, _):
            processLocalPhotos(captured)
        }
    }

    private func processLocalAlbumItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let includeOriginalStrips = store.settings.passPlanOriginal
        readBatch(fromDeepSeek: false) {
            readingStage = "正在载入 \(items.count) 张图片…"
            var loaded: [UIImage] = []
            loaded.reserveCapacity(items.count)
            for item in items {
                if let bytes = try await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: bytes) {
                    loaded.append(image)
                }
            }
            guard !loaded.isEmpty else {
                throw DeepSeekPlanPhoto.Failure.unreadable
            }
            var encodedPages: [Data] = []
            encodedPages.reserveCapacity(loaded.count)
            for image in loaded {
                if let encoded = await DeepSeekPlanPhoto.jpegWithoutMetadataAsync(image) {
                    encodedPages.append(encoded)
                }
            }
            readingStage = loaded.count > 1
                ? "正在并行离线识别 \(loaded.count) 张照片（沿用首张表头 + 智能去重）…"
                : "正在用本机离线视觉识别表格…"
            let reportStage: @MainActor @Sendable (String) -> Void = { readingStage = $0 }
            let found = try await PlanReader.read(
                pages: loaded,
                rules: rules,
                includeOriginalStrips: includeOriginalStrips
            ) { stage in
                await reportStage(stage)
            }
            lastCloudImage = nil
            return (found, encodedPages)
        }
    }

    private func processLocalPhotos(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        let includeOriginalStrips = store.settings.passPlanOriginal
        readBatch(fromDeepSeek: false) {
            var encodedPages: [Data] = []
            encodedPages.reserveCapacity(images.count)
            for image in images {
                if let encoded = await DeepSeekPlanPhoto.jpegWithoutMetadataAsync(image) {
                    encodedPages.append(encoded)
                }
            }
            readingStage = images.count > 1
                ? "正在并行离线识别 \(images.count) 张照片（沿用首张表头 + 智能去重）…"
                : "正在用本机离线视觉识别表格…"
            let reportStage: @MainActor @Sendable (String) -> Void = { readingStage = $0 }
            let found = try await PlanReader.read(
                pages: images,
                rules: rules,
                includeOriginalStrips: includeOriginalStrips
            ) { stage in
                await reportStage(stage)
            }
            lastCloudImage = nil
            return (found, encodedPages)
        }
    }

    private func readImportedFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        read { try PlanReader.read(file: url) }
    }

    private func saveOperatorName() {
        let name = newOperatorName.trimmingCharacters(in: .whitespaces)
        if let station = newOperatorFor, !name.isEmpty { assign(station, to: name) }
        newOperatorFor = nil
    }

    private func prepareOnAppear() {
        let actions = entryState.consume(initial: initial, autoScan: autoScan)
        if let initial = actions.reading {
            restoreReminderIfNeeded()
            store.passPlan = PassPlanSession(
                fromPhotos: initial.header != nil || initial.rows.contains { $0.region != nil },
                rows: initial.rows, layout: initial.layout, header: initial.header, strips: initial.strips
            )
        }
        if actions.autoScan {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                startCapture(useDocumentScanner: false)
            }
        }
    }

    // MARK: - 读、改、发逻辑

    private func indexedRows(for name: String, audit: Audit, includeAll: Bool = false) -> [(offset: Int, element: PassPlanRow)] {
        rows.enumerated().filter {
            !PassPlan.isExcludedFromSending($0.element)
                && (resolved($0.element.station) ?? PassPlan.unassigned) == name
                && (includeAll || !onlyReview || audit[$0.offset] != nil)
        }
    }

    @ViewBuilder
    private func outputDescription(forOperator name: String, snap: DerivedPlanSnapshot) -> some View {
        if store.settings.passPlanOriginal && store.passPlan.fromPhotos {
            let missing = snap.missingOriginalByOperator[name] ?? 0
            let hasHeader = snap.hasOriginalHeader
            if missing > 0 || !hasHeader {
                VStack(alignment: .leading, spacing: 6) {
                    Label(missing > 0 ? "这家有 \(missing) 条缺少原图切片，暂不能拼原图" : "未裁出完整表头，暂不能拼原图",
                          systemImage: "photo.badge.exclamationmark")
                    Button("切换为重绘表格图") { store.settings.passPlanOriginal = false }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
                .font(.caption)
                .foregroundStyle(DS.Palette.warning)
            }
        }
    }

    private func read(_ work: @escaping @MainActor () async throws -> PassPlan.Reading) {
        readBatch(fromDeepSeek: false) { (try await work(), []) }
    }

    private func readBatch(fromDeepSeek: Bool,
                           _ work: @escaping @MainActor () async throws -> (PassPlan.Reading, [Data])) {
        guard !reading else { return }
        let sourceID = store.passPlan.sourceID
        let generation = UUID()
        readingGeneration = generation
        reading = true
        readingStage = fromDeepSeek ? "正在载入图片…" : "正在识别计划…"
        problem = nil
        readingTask = Task {
            defer {
                if readingGeneration == generation {
                    reading = false
                    readingStage = ""
                    readingTask = nil
                }
            }
            do {
                let (result, sourcePages) = try await work()
                guard readingGeneration == generation, store.passPlan.sourceID == sourceID else { return }
                let found = result.rows
                restoreReminderIfNeeded()
                withAnimation(DS.Motion.snappy) {
                    store.passPlan = PassPlanSession(
                        fromPhotos: !fromDeepSeek && (result.header != nil || !result.strips.isEmpty),
                        fromDeepSeek: fromDeepSeek,
                        rows: found,
                        layout: result.layout,
                        sourcePage: sourcePages.first,
                        sourcePages: sourcePages,
                        header: result.header,
                        strips: result.strips
                    )
                    onlyReview = false
                }
                refreshDerivedIfNeeded()
                let snap = currentDerived
                let doubtful = snap.grouped.doubtful
                let excluded = snap.grouped.excluded
                let lost = snap.grouped.all.first { $0.name == PassPlan.unassigned }?.rows.count ?? 0
                let families = snap.grouped.all.filter { $0.name != PassPlan.unassigned }.count
                var message = "\(fromDeepSeek ? "DeepSeek " : "")识别出 \(found.count) 条，分成 \(families) 家"
                if result.mergedDuplicateCount > 0 { message += "（已自动合并 \(result.mergedDuplicateCount) 条重复）" }
                if excluded > 0 { message += "（已排除 \(excluded) 条 test）" }
                if lost > 0 { message += "；\(lost) 条待选归属" } else if doubtful > 0 { message += "；\(doubtful) 条标黄待核对" }
                ToastCenter.shared.show(message, style: doubtful > 0 || lost > 0 ? .warning : .success)
            } catch {
                guard readingGeneration == generation, store.passPlan.sourceID == sourceID else { return }
                problem = error.localizedDescription
            }
        }
    }

    private func cancelReading() {
        readingTask?.cancel()
        readingGeneration = UUID()
        readingTask = nil
        reading = false
        readingStage = ""
    }

    private func edit(_ row: PassPlanRow, at index: Int, sourceID: UUID, format: PassPlan.DeliveryFormat? = nil) {
        guard !reading else { return }
        guard sourceID == store.passPlan.sourceID, rows.indices.contains(index), rows[index] == row else {
            ToastCenter.shared.show("这一条已经变化，请重新打开修改", style: .warning)
            return
        }
        cancelAutoAdvance()
        let allPages: [Data] = !store.passPlan.sourcePages.isEmpty
            ? store.passPlan.sourcePages
            : (store.passPlan.sourcePage.map { [$0] } ?? [])
        let preferredPage = row.region.flatMap { allPages.indices.contains($0.page) ? allPages[$0.page] : nil }
        let pageData = preferredPage ?? allPages.first
        let pageKey = pageData.map { "passplan-page-\(sourceID.uuidString)-\(row.region?.page ?? 0)-\($0.count)" } ?? ""
        let canBatchRoute = !PassPlan.isExcludedFromSending(row)
            && !PassPlan.normalizedStationAlias(row.station).isEmpty
            && !currentDerived.sortedRuleNames.isEmpty
            && PassPlan.stationCandidates(of: row.station, rules: rules).count < 2
        editing = EditingRow(
            sourceID: sourceID,
            index: index,
            row: row,
            sourceImage: row.region.flatMap { store.passPlan.strips[$0] }.flatMap(UIImage.init(data:)),
            sourceHeader: store.passPlan.header.flatMap { store.passPlan.strips[$0] }.flatMap(UIImage.init(data:)),
            sourcePageData: pageData,
            sourcePages: allPages,
            sourcePageCacheKey: pageKey,
            format: format ?? .recognizedContent,
            sortedRuleNames: currentDerived.sortedRuleNames,
            canBatchRoute: canBatchRoute
        )
    }

    private func delete(_ row: PassPlanRow, at index: Int, sourceID: UUID) {
        guard !reading else { return }
        guard sourceID == store.passPlan.sourceID, rows.indices.contains(index), rows[index] == row else {
            ToastCenter.shared.show("这一条已经变化，请重新操作", style: .warning)
            return
        }
        store.passPlan.rows.remove(at: index)
        store.passPlan.changesRecordedAt = Date()
        if let name = resolved(row.station) { invalidateDelivery(name) }
    }

    // MARK: - 逐家发送（稳健前台自动跳下一家、零后台强关、零锁死）

    private func firstBlockingReview(for names: [String], format: PassPlan.DeliveryFormat) -> BlockedReviewAlert? {
        let checks = (format == imageFormat) ? currentDerived.audit : effectiveAudit(format: format)
        let byOp = (format == imageFormat) ? currentDerived.allIndexedByOperator : nil
        for name in names {
            let items: [IndexedPassRow] = byOp?[name] ?? indexedRows(for: name, audit: checks, includeAll: true)
                .map { IndexedPassRow(offset: $0.offset, element: $0.element) }
            for item in items {
                if let issues = checks[item.offset], !issues.isEmpty {
                    let label = item.element.satellite.isEmpty ? item.element.satelliteID : item.element.satellite
                    return BlockedReviewAlert(
                        rowIndex: item.offset,
                        row: item.element,
                        format: format,
                        summary: "\(name) · \(label.isEmpty ? "未命名卫星" : label)（\(item.element.station)）",
                        issues: issues.map(\.message).joined(separator: "；")
                    )
                }
            }
        }
        return nil
    }

    /// 弹出当前这一家的微信系统分享面板（零前置弹窗、零后台强关、零竞态锁死）：
    /// - 跳入微信发完切回本 App 或微信内嵌完成时，立即将这一家标为「已发」、滚到下一家；
    /// - 若开启「自动跳下一家」且 `autoContinue == true`，等待前台完全稳定且无残留面板后自动弹出下一家；
    /// - 关闭面板（×）或点本机操作（拷贝/存图）立刻停止自动连发，绝不误标、绝不循环乱弹。
    private func sendOperator(_ name: String, step: Int, total: Int, useText: Bool, autoContinue: Bool = false) {
        guard !reading, !name.isEmpty else { return }
        isViewVisible = true
        if activeSystemShare != nil {
            guard !ActivityShare.hasActiveSession else { return }
            activeSystemShare = nil
        }

        let format: PassPlan.DeliveryFormat = useText ? .recognizedContent : imageFormat
        if let blocker = firstBlockingReview(for: [name], format: format) {
            ActivityShare.recordTrace("sendOperator blocked step=\(step)/\(total)")
            cancelAutoAdvance()
            blockedReview = blocker
            return
        }

        guard let group = sendable.first(where: { $0.name == name }) else { return }
        let snapshotSignature = renderSignature

        let item: PassPlanShareItem
        if useText {
            let message = PassPlan.message(name: name, rows: group.rows, layout: layout, caption: caption(group.rows))
            guard !message.isEmpty else { return }
            item = .text(message)
        } else {
            guard imagesAreCurrent, let image = images[name] else {
                ActivityShare.recordTrace("sendOperator skipped: image not ready step=\(step)/\(total)")
                ToastCenter.shared.show("图片正在生成中，请稍候再试", style: .warning)
                return
            }
            item = imageItem(image)
        }

        unconfirmedShare = nil
        let title = total > 1 ? "\(step)/\(total) · \(name)数传计划" : "\(name)数传计划"
        let activityID = UUID()
        activeSystemShare = activityID
        store.passPlan.delivery.requestShare(name)
        let payload = SharePayload(item.value, title: title, preview: useText ? nil : images[name])
        ActivityShare.recordTrace("sendOperator step=\(step)/\(total) text=\(useText) auto=\(autoContinue)")

        ActivityShare.presentWithOutcome([payload], excluding: ActivityShare.chatOnly) { outcome in
            ActivityShare.recordTrace("sendOperator callback step=\(step)/\(total) outcome=\(ActivityShare.outcomeLabel(outcome)) state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
            if activeSystemShare == activityID {
                activeSystemShare = nil
            }
            guard snapshotSignature.sourceID == store.passPlan.sourceID,
                  snapshotSignature.revision == store.passPlan.revision else {
                cancelAutoAdvance()
                return
            }
            switch outcome {
            case .dispatched:
                unconfirmedShare = nil
                store.passPlan.delivery.reportHandoff(name, completed: true)
                lastDispatchedOperator = name
                let allNames = currentDerived.grouped.sendable.map(\.name)
                if let nextName = allNames.first(where: { !isDispatched($0) }) {
                    scrollTargetOperator = nextName
                    if autoContinue && autoAdvanceWeChat {
                        scheduleAutoAdvance(
                            to: nextName,
                            allNames: allNames,
                            useText: useText,
                            snapshotSignature: snapshotSignature
                        )
                    }
                } else {
                    cancelAutoAdvance()
                    markAllSentIfComplete()
                }
            case .unconfirmedExternal:
                cancelAutoAdvance()
                store.passPlan.delivery.reportHandoff(name, completed: false)
                lastDispatchedOperator = nil
                unconfirmedShare = UnconfirmedSharePrompt(
                    name: name,
                    step: step,
                    total: total,
                    useText: useText,
                    snapshotSignature: snapshotSignature
                )
            case .cancelled:
                store.passPlan.delivery.reportHandoff(name, completed: false)
                // 若并非用户在前台点 × 取消，而是弹起瞬间恰逢应用切换离屏：保留本家待弹挂载，回到前台继续自动弹出。
                if ActivityShare.currentAppState != .active, autoContinue, autoAdvanceWeChat, !isDispatched(name) {
                    let allNames = currentDerived.grouped.sendable.map(\.name)
                    scheduleAutoAdvance(
                        to: name,
                        allNames: allNames,
                        useText: useText,
                        snapshotSignature: snapshotSignature
                    )
                } else {
                    cancelAutoAdvance()
                }
            }
        }
    }

    private func scheduleAutoAdvance(
        to nextName: String,
        allNames: [String],
        useText: Bool,
        snapshotSignature: RenderSignature
    ) {
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        autoAdvanceState.arm(
            PassPlanAutoAdvanceState.Pending(
                targetOperator: nextName,
                useText: useText,
                sourceID: snapshotSignature.sourceID,
                revision: snapshotSignature.revision,
                allNames: allNames
            )
        )
        ActivityShare.recordTrace("scheduleAutoAdvance count=\(allNames.count) text=\(useText)")
        resumePendingAutoAdvanceIfNeeded()
    }

    /// 事件驱动自动跳下一家：
    /// - 若用户此时还在微信里（`.background` / `.inactive`）或上一面板仍在释放，绝不超时取消，
    ///   静待下一次 `didBecomeActiveNotification` / `scenePhase == .active` / `renderedSignature` 唤醒；
    /// - 回到前台且界面落稳 350ms 后，由纯 Swift `PassPlanAutoAdvanceState` 统一校验并弹出下一家。
    private func resumePendingAutoAdvanceIfNeeded() {
        guard autoAdvanceState.pending != nil else { return }
        autoAdvanceTask?.cancel()
        let generation = UUID()
        autoAdvanceGeneration = generation
        ActivityShare.recordTrace("resumeAutoAdvance state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
        autoAdvanceTask = Task { @MainActor in
            defer {
                if autoAdvanceGeneration == generation {
                    autoAdvanceTask = nil
                }
            }
            let idle = await ActivityShare.waitUntilForegroundAndIdle(maxWaitMs: 1200)
            guard !Task.isCancelled, autoAdvanceGeneration == generation else { return }
            // 尚未回到前台活跃态或分享面板仍忙：保留 autoAdvanceState.pending 挂载，等待下次 didBecomeActive 唤醒！
            guard idle, ActivityShare.currentAppState == .active else {
                ActivityShare.recordTrace("resumeAutoAdvance waiting idle=\(idle) state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
                return
            }

            // 350ms 视觉落稳窗口（滚动到下一家标题并给用户看清「已发上一家」，可随时点「暂停/撤回」）
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, autoAdvanceGeneration == generation else { return }

            let stillIdle = await ActivityShare.waitUntilForegroundAndIdle(maxWaitMs: 600)
            guard !Task.isCancelled, autoAdvanceGeneration == generation else { return }
            guard stillIdle, ActivityShare.currentAppState == .active else {
                ActivityShare.recordTrace("resumeAutoAdvance stillWaiting idle=\(stillIdle) state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
                return
            }

            guard let target = autoAdvanceState.pending?.targetOperator else { return }
            let decision = autoAdvanceState.evaluate(
                appState: ActivityShare.currentAppState,
                isViewVisible: isViewVisible,
                autoAdvanceEnabled: autoAdvanceWeChat,
                hasActiveShareSession: ActivityShare.hasActiveSession,
                isShareSheetBusy: ActivityShare.isBusy,
                isReading: reading,
                hasBlockingModal: editing != nil || sharePreview != nil || blockedReview != nil || unconfirmedShare != nil,
                currentSourceID: store.passPlan.sourceID,
                currentRevision: store.passPlan.revision,
                isTargetDispatched: isDispatched(target),
                imageReady: imagesAreCurrent && images[target] != nil,
                isRenderingImages: !imagesAreCurrent
            )
            switch decision {
            case .idle:
                ActivityShare.recordTrace("autoAdvance decision=idle")
                return
            case .waitForForeground:
                ActivityShare.recordTrace("autoAdvance decision=waitForForeground")
                return
            case .cancel:
                ActivityShare.recordTrace("autoAdvance decision=cancel")
                return
            case .present(let nextName, let nextStep, let total, let useText):
                ActivityShare.recordTrace("autoAdvance decision=present step=\(nextStep)/\(total) text=\(useText)")
                sendOperator(nextName, step: nextStep, total: total, useText: useText, autoContinue: true)
            }
        }
    }

    private func cancelAutoAdvance() {
        autoAdvanceGeneration = UUID()
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        autoAdvanceState.cancel()
    }

    private func deduplicateExactRows() {
        guard !reading else { return }
        let cleaned = PassPlanBurstEngine.removingExactDuplicateRows(store.passPlan.rows, layout: layout)
        guard cleaned.removedCount > 0 else {
            ToastCenter.shared.show("当前没有完全重复的计划行", style: .info)
            return
        }
        cancelAutoAdvance()
        store.passPlan.rows = cleaned.rows
        store.passPlan.changesRecordedAt = Date()
        invalidateAllDelivery()
        ToastCenter.shared.show("已一键清理 \(cleaned.removedCount) 条完全重复计划", style: .success)
    }

    private func confirmUnconfirmedShare(_ prompt: UnconfirmedSharePrompt) {
        unconfirmedShare = nil
        guard prompt.snapshotSignature.sourceID == store.passPlan.sourceID,
              prompt.snapshotSignature.revision == store.passPlan.revision else { return }
        if !store.passPlan.delivery.requested.contains(prompt.name) {
            store.passPlan.delivery.requestShare(prompt.name)
        }
        store.passPlan.delivery.reportHandoff(prompt.name, completed: true)
        lastDispatchedOperator = prompt.name
        let allNames = currentDerived.grouped.sendable.map(\.name)
        if let nextName = allNames.first(where: { !isDispatched($0) }) {
            scrollTargetOperator = nextName
            if autoAdvanceWeChat {
                let nextStep = (allNames.firstIndex(of: nextName) ?? 0) + 1
                sendOperator(nextName, step: nextStep, total: allNames.count, useText: prompt.useText, autoContinue: true)
            }
        } else {
            markAllSentIfComplete()
        }
    }

    private func retryUnconfirmedShare(_ prompt: UnconfirmedSharePrompt) {
        unconfirmedShare = nil
        guard prompt.snapshotSignature.sourceID == store.passPlan.sourceID,
              prompt.snapshotSignature.revision == store.passPlan.revision else { return }
        sendOperator(prompt.name, step: prompt.step, total: prompt.total, useText: prompt.useText, autoContinue: autoAdvanceWeChat)
    }

    private func undoLastDispatched(_ name: String) {
        cancelAutoAdvance()
        lastDispatchedOperator = nil
        invalidateDelivery(name)
    }

    private func markOperatorDispatched(_ name: String) {
        cancelAutoAdvance()
        if !store.passPlan.delivery.requested.contains(name) {
            store.passPlan.delivery.requestShare(name)
        }
        store.passPlan.delivery.reportHandoff(name, completed: true)
        lastDispatchedOperator = name
        let allNames = currentDerived.grouped.sendable.map(\.name)
        if let nextName = allNames.first(where: { !isDispatched($0) }) {
            scrollTargetOperator = nextName
        }
        markAllSentIfComplete()
    }

    private func markAllSentIfComplete() {
        let allNames = sendable.map(\.name)
        let hasUnassigned = allGroups.contains(where: { $0.name == PassPlan.unassigned })
        if !hasUnassigned, !allNames.isEmpty, allNames.allSatisfy(isDispatched) {
            store.settings.passPlanSentDay = .today
            Task { await store.schedulePlanReminder() }
            ToastCenter.shared.show("全部 \(allNames.count) 家计划已发送完成", style: .success)
        }
    }

    private func markOperatorConfirmed(_ name: String) {
        if !store.passPlan.delivery.requested.contains(name) {
            store.passPlan.delivery.requestShare(name)
            store.passPlan.delivery.reportHandoff(name, completed: true)
        }
        _ = store.passPlan.delivery.confirmReceipt(name, at: Date())
        let names = Set(sendable.map(\.name))
        let hasUnassigned = allGroups.contains(where: { $0.name == PassPlan.unassigned })
        if !hasUnassigned, !names.isEmpty, names.isSubset(of: Set(store.passPlan.confirmedReceipts.keys)) {
            store.settings.passPlanSentDay = .today
            ToastCenter.shared.show("本批各家均已确认收到", style: .success)
            Task { await store.schedulePlanReminder() }
        }
    }

    // MARK: - 发送前总览预览（无目标群名限制）

    private func openPreview(_ names: [String], useText: Bool) {
        guard !reading, !names.isEmpty else { return }
        cancelAutoAdvance()
        sharePreview = PendingPreview(signature: renderSignature, names: names, useText: useText,
                                      format: useText ? .recognizedContent : imageFormat)
    }

    private func sharePreviewView(_ request: PendingPreview) -> some View {
        let current = request.signature == renderSignature && !reading
        let snap = currentDerived
        let groups = snap.grouped.sendable.filter { request.names.contains($0.name) }
        let checks = current ? (request.format == imageFormat ? snap.audit : effectiveAudit(format: request.format)) : [:]
        let unassignedCount = snap.grouped.all.first(where: { $0.name == PassPlan.unassigned })?.rows.count ?? 0

        return NavigationStack {
            List {
                Section {
                    Text("确认每家条数与图片无误后，点每家下方的「打开分享面板」直接在微信中选择群发送，无需提前填写群名。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if unassignedCount > 0 {
                        Label("\(unassignedCount) 条未确定归属或冲突的计划不在本次分享中。", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(DS.Palette.warning)
                    }
                }
                if !current {
                    Section {
                        Label("本批计划或分组已变更，请关闭后重新预览。", systemImage: "arrow.clockwise")
                            .foregroundStyle(DS.Palette.warning)
                    }
                } else {
                    ForEach(groups, id: \.name) { group in
                        sharePreviewSection(group, request: request, checks: checks, snap: snap)
                    }
                }
            }
            .navigationTitle("发送前预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { sharePreview = nil }
                        .accessibilityIdentifier("passplan.preview.close")
                }
            }
            .confirmationDialog("确认对方已收到？", isPresented: receiptPresented, titleVisibility: .visible) {
                Button("已确认收到") {
                    if let name = pendingReceipt { confirmReceipt(name, request: request) }
                    pendingReceipt = nil
                }
                Button("取消", role: .cancel) { pendingReceipt = nil }
            } message: {
                Text("记录「\(pendingReceipt ?? "")」已收到本批数传计划，便于值班交接核对。")
            }
        }
    }

    private var receiptPresented: Binding<Bool> {
        Binding(get: { pendingReceipt != nil }, set: { if !$0 { pendingReceipt = nil } })
    }

    private func sharePreviewSection(_ group: OperatorGroup, request: PendingPreview,
                                     checks: Audit, snap: DerivedPlanSnapshot) -> some View {
        let name = group.name
        let indices = (snap.allIndexedByOperator[name] ?? []).map(\.offset)
        let checked = indices.flatMap { checks[$0] ?? [] }
        var shown = Set<String>()
        let distinctMessages = checked.map(\.message).filter { shown.insert($0).inserted }
        let content = request.useText ? PassPlan.message(name: name, rows: group.rows, layout: layout,
                                                           caption: caption(group.rows)) : nil
        let photo = !request.useText && imagesAreCurrent ? images[name] : nil
        let enabled = checked.isEmpty && ((content?.isEmpty == false) || photo != nil)

        return Section {
            LabeledContent("包含计划", value: "\(group.rows.count) 条（不含 test）")
            LabeledContent("分享内容", value: request.useText ? "纯文字" : (request.format == .originalImage ? "原照裁切图" : "重绘表格图"))
            if let content {
                Text(content).font(.footnote.monospaced()).textSelection(.enabled)
            } else if let photo {
                LongPlanImagePreview(image: photo, cacheKey: "\(request.signature.sourceID)-\(request.signature.revision)-\(name)")
                    .accessibilityLabel("将交给系统分享的实际图片")
            } else {
                Text(imagesAreCurrent ? "没有可用附件；请核对或切换重绘表格图。" : "正在准备预览图片…")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !distinctMessages.isEmpty {
                ForEach(Array(distinctMessages.enumerated()), id: \.offset) { _, message in
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                Button("返回修改存疑项") { onlyReview = true; sharePreview = nil }
            }
            Button {
                openSystemShare(name, request: request)
            } label: {
                Label("打开分享面板", systemImage: "square.and.arrow.up")
            }
            .disabled(!enabled || activeSystemShare != nil)
            .accessibilityIdentifier("passplan.preview.share")

            if let date = store.passPlan.confirmedReceipts[name] {
                Label("已确认收到 · \(date.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(DS.Palette.success)
            } else if store.passPlan.delivery.requested.contains(name) {
                Text(store.passPlan.delivery.handedOff.contains(name)
                     ? "已交给系统分享，可点下方标记对方已收到。"
                     : "已打开系统分享。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("标记对方已收到") { pendingReceipt = name }
                    .disabled(!enabled || activeSystemShare != nil)
            }
        } header: {
            Text(name)
        }
    }

    private func openSystemShare(_ name: String, request: PendingPreview) {
        guard !reading, request.signature == renderSignature, request.names.contains(name),
              let group = sendable.first(where: { $0.name == name }) else { return }
        if activeSystemShare != nil {
            guard !ActivityShare.hasActiveSession else { return }
            activeSystemShare = nil
        }
        let checks = (request.format == imageFormat) ? currentDerived.audit : effectiveAudit(format: request.format)
        let opRows = currentDerived.allIndexedByOperator[name] ?? []
        guard !opRows.contains(where: { checks[$0.offset] != nil }) else { return }
        let item: PassPlanShareItem
        if request.useText {
            let message = PassPlan.message(name: name, rows: group.rows, layout: layout, caption: caption(group.rows))
            guard !message.isEmpty else { return }
            item = .text(message)
        } else {
            guard imagesAreCurrent, let image = images[name] else { return }
            item = imageItem(image)
        }
        let activityID = UUID()
        activeSystemShare = activityID
        store.passPlan.delivery.requestShare(name)
        let payload = SharePayload(item.value, title: "\(name)数传计划", preview: request.useText ? nil : images[name])
        ActivityShare.recordTrace("openSystemShare text=\(request.useText)")
        ActivityShare.presentWithOutcome([payload], excluding: ActivityShare.chatOnly) { outcome in
            ActivityShare.recordTrace("openSystemShare callback outcome=\(ActivityShare.outcomeLabel(outcome)) state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
            if activeSystemShare == activityID {
                activeSystemShare = nil
            }
            guard request.signature == renderSignature else { return }
            store.passPlan.delivery.reportHandoff(name, completed: outcome == .dispatched)
            if outcome == .dispatched {
                lastDispatchedOperator = name
                markAllSentIfComplete()
            }
        }
    }

    private func confirmReceipt(_ name: String, request: PendingPreview) {
        let checks = (request.format == imageFormat) ? currentDerived.audit : effectiveAudit(format: request.format)
        let opRows = currentDerived.allIndexedByOperator[name] ?? []
        guard !reading, activeSystemShare == nil, request.signature == renderSignature, request.names.contains(name),
              sendable.contains(where: { $0.name == name }),
              !opRows.contains(where: { checks[$0.offset] != nil }),
              store.passPlan.delivery.confirmReceipt(name, at: Date()) else { return }
        let names = Set(sendable.map(\.name))
        let hasUnassigned = allGroups.contains(where: { $0.name == PassPlan.unassigned })
        guard !hasUnassigned, !names.isEmpty, names.isSubset(of: Set(store.passPlan.confirmedReceipts.keys)) else { return }
        store.settings.passPlanSentDay = .today
        ToastCenter.shared.show("本批各家均已确认收到", style: .success)
        Task { await store.schedulePlanReminder() }
    }

    private func applyBatchRoute(_ chosen: PendingRoute) {
        let key = PassPlan.normalizedStationAlias(chosen.station)
        guard !reading, chosen.sourceID == store.passPlan.sourceID, !key.isEmpty,
              rules.contains(where: { $0.name == chosen.name }), !chosen.name.isEmpty,
              PassPlan.stationCandidates(of: chosen.station, rules: rules).count < 2 else { return }
        let old = resolved(chosen.station)
        guard old != chosen.name else { return }
        store.passPlan.batchRoutes[key] = chosen.name
        store.passPlan.changesRecordedAt = Date()
        if let old { invalidateDelivery(old) }
        invalidateDelivery(chosen.name)
        ToastCenter.shared.show("仅本批改为「\(chosen.name)」", style: .success)
    }

    private func invalidateDelivery(_ name: String) {
        cancelAutoAdvance()
        if lastDispatchedOperator == name { lastDispatchedOperator = nil }
        let wasConfirmed = store.passPlan.confirmedReceipts[name] != nil
        store.passPlan.delivery.invalidate(name)
        if wasConfirmed { restoreReminderIfNeeded() }
    }

    private func invalidateAllDelivery() {
        cancelAutoAdvance()
        lastDispatchedOperator = nil
        unconfirmedShare = nil
        let hadReceipts = !store.passPlan.confirmedReceipts.isEmpty
        store.passPlan.delivery = PassPlan.DeliveryLedger()
        if hadReceipts { restoreReminderIfNeeded() }
    }

    private func restoreReminderIfNeeded() {
        if store.settings.passPlanSentDay == .today {
            store.settings.passPlanSentDay = nil
            Task { await store.schedulePlanReminder() }
        }
    }

    private func editedTextFields(_ old: PassPlanRow, _ new: PassPlanRow) -> Bool {
        old.orbit != new.orbit || old.satelliteID != new.satelliteID || old.satellite != new.satellite
            || old.start != new.start || old.end != new.end || old.info != new.info || old.cells != new.cells
    }

    private func editedPayload(_ old: PassPlanRow, _ new: PassPlanRow) -> Bool {
        editedTextFields(old, new) || old.station != new.station || old.status != new.status
            || PassPlan.isExcludedFromSending(old) != PassPlan.isExcludedFromSending(new)
            || PassPlan.emergency(old, layout: layout) != PassPlan.emergency(new, layout: layout)
    }

    /// 云端识别只学习已确认的完整站名；原本机入口保留显式前缀学习。
    private func assign(_ station: String, to name: String) {
        let cloud = store.passPlan.fromDeepSeek
        let alias = station.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = PassPlan.suggestedPrefix(of: station)
        guard !name.isEmpty,
              !PassPlan.normalizedStationAlias(cloud ? alias : prefix).isEmpty else { return }
        var proposed = store.settings.passPlanOperators
        let i: Int
        if let existing = proposed.firstIndex(where: { $0.name == name }) {
            i = existing
        } else {
            i = proposed.endIndex
            proposed.append(PassPlan.OperatorRule(name: name, prefixes: []))
        }
        if cloud {
            var stations = proposed[i].exactStations ?? []
            if !stations.contains(where: { PassPlan.normalizedStationAlias($0) == PassPlan.normalizedStationAlias(alias) }) {
                stations.append(alias)
            }
            proposed[i].exactStations = stations
        } else {
            if !proposed[i].prefixes.contains(prefix) { proposed[i].prefixes.append(prefix) }
        }
        guard PassPlan.operatorName(of: station, rules: proposed.filter { !$0.name.isEmpty }) == name else {
            ToastCenter.shared.show("没有保存：站名有冲突，请到「运营商对照表」核对", style: .warning)
            return
        }
        store.settings.passPlanOperators = proposed
        store.passPlan.changesRecordedAt = Date()
        ToastCenter.shared.show(cloud ? "已记住完整站名「\(alias)」属于\(name)" : "以后「\(prefix)」开头的站都算\(name)", style: .success)
    }

    /// 提醒时间（DatePicker 用 Date）
    private var reminderTime: Binding<Date> {
        Binding(get: {
            let t = store.settings.passPlanReminderTime
            return DayKey.today.date(calendar: .current, hour: t.hour, minute: t.minute)
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            store.settings.passPlanReminderTime = ClockTime(hour: c.hour ?? 15, minute: c.minute ?? 0)
        })
    }

    /// 后台离屏并发渲染各运营商发群表格图（含原图拼接与重绘表格）：
    /// - 100% 脱离主线程执行（200 条计划不卡 UI）；
    /// - 输出标准 8-bit sRGB @2x 高清白底表图并控制总像素上限，彻底避免微信分享扩展内存超限中断或卡顿。
    private func renderImagesAsync() async {
        let signature = renderSignature
        guard !reading else { return }
        if renderedSignature == signature { return }

        let groups = currentDerived.grouped.sendable
        guard !groups.isEmpty else {
            images = [:]
            renderedSignature = signature
            return
        }

        struct SendableImageResult: @unchecked Sendable {
            let name: String
            let image: UIImage
        }

        let currentLayout = layout
        let normalCap = store.settings.passPlanCaption
        let urgentCap = store.settings.passPlanUrgentCaption

        if store.settings.passPlanOriginal && store.passPlan.fromPhotos {
            struct OriginalJob: Sendable {
                let name: String
                let rows: [PassPlanRow]
                let caption: String
            }
            let headerRegion = store.passPlan.header
            let stripsCopy = store.passPlan.strips
            let originalJobs: [OriginalJob] = groups.map { group in
                let cap = PassPlan.caption(PassPlan.sendableRows(group.rows), layout: currentLayout, normal: normalCap, urgent: urgentCap)
                return OriginalJob(name: group.name, rows: group.rows, caption: cap)
            }
            let stitched: [SendableImageResult] = await Task.detached(priority: .userInitiated) {
                var list: [SendableImageResult] = []
                list.reserveCapacity(originalJobs.count)
                for job in originalJobs {
                    if Task.isCancelled { return [] }
                    let rendered: UIImage? = autoreleasepool {
                        PassPlanOriginal.image(
                            name: job.name,
                            rows: job.rows,
                            header: headerRegion,
                            strips: stripsCopy,
                            caption: job.caption
                        )
                    }
                    if let rendered {
                        list.append(SendableImageResult(name: job.name, image: rendered))
                    }
                }
                return list
            }.value
            guard !Task.isCancelled, renderSignature == signature else { return }
            var made: [String: UIImage] = [:]
            made.reserveCapacity(stitched.count)
            for item in stitched {
                made[item.name] = item.image
            }
            images = made
            renderedSignature = signature
            return
        }

        struct RenderJob: Sendable {
            let name: String
            let rows: [PassPlanRow]
            let layout: PassPlan.Layout?
            let caption: String
        }

        let jobs: [RenderJob] = groups.map { group in
            let cap = PassPlan.caption(group.rows, layout: currentLayout, normal: normalCap, urgent: urgentCap)
            return RenderJob(name: group.name, rows: group.rows, layout: currentLayout, caption: cap)
        }

        let rendered: [SendableImageResult] = await Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: SendableImageResult?.self) { group in
                for job in jobs {
                    group.addTask {
                        guard !Task.isCancelled else { return nil }
                        let image: UIImage? = autoreleasepool {
                            PassPlanSheetRenderer.render(
                                name: job.name,
                                rows: job.rows,
                                layout: job.layout,
                                caption: job.caption
                            )
                        }
                        guard let image else { return nil }
                        return SendableImageResult(name: job.name, image: image)
                    }
                }
                var list: [SendableImageResult] = []
                list.reserveCapacity(jobs.count)
                for await item in group {
                    if let item { list.append(item) }
                }
                return list
            }
        }.value

        guard !Task.isCancelled, renderSignature == signature else { return }
        var made: [String: UIImage] = [:]
        made.reserveCapacity(rendered.count)
        for item in rendered {
            made[item.name] = item.image
        }
        images = made
        renderedSignature = signature
    }
}

/// iOS 16.2+ 兼容单侧圆角形状：用于扁平分组卡片顶栏/底栏，零动态阴影重绘。
private struct SectionCardCornerShape: Shape {
    let corners: UIRectCorner
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}

/// 超长表格/原图预览切片视图：将 4000~8000px 超长图在后台切成 ≤1024px 的 GPU 友好分片再懒渲染，
/// 预览翻动 120Hz 顺滑不卡顿，同时实际微信分享仍发送完整高清原图。
private struct LongPlanImagePreview: View {
    private struct SendableImageBox: @unchecked Sendable {
        let image: UIImage
    }

    let image: UIImage
    let cacheKey: String
    @State private var tiles: [UIImage] = []

    private var aspectRatio: CGFloat {
        let h = max(1, image.size.height)
        return max(0.05, image.size.width / h)
    }

    var body: some View {
        Group {
            if !tiles.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                        Image(uiImage: tile)
                            .resizable()
                            .scaledToFit()
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DS.Palette.surfaceSunken)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay {
                        ProgressView()
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: cacheKey) {
            let box = SendableImageBox(image: image)
            let sliced: [SendableImageBox] = await Task.detached(priority: .userInitiated) {
                Self.buildDisplayTiles(from: box.image).map(SendableImageBox.init(image:))
            }.value
            if !Task.isCancelled {
                tiles = sliced.map(\.image)
            }
        }
    }

    private nonisolated static func buildDisplayTiles(from source: UIImage) -> [UIImage] {
        guard let cg = source.cgImage else { return [source] }
        let srcW = cg.width
        let srcH = cg.height
        guard srcW > 0, srcH > 0 else { return [source] }
        let maxTileWidth = 1024
        let maxTileHeight = 1024
        if srcW <= maxTileWidth && srcH <= maxTileHeight {
            return [source]
        }

        let scale = min(1.0, CGFloat(maxTileWidth) / CGFloat(srcW))
        let outW = max(1, Int((CGFloat(srcW) * scale).rounded()))
        let srcSliceHeight = max(256, Int((CGFloat(maxTileHeight) / max(scale, 0.1)).rounded()))
        var result: [UIImage] = []
        var y = 0
        while y < srcH {
            if Task.isCancelled { return [] }
            let h = min(srcSliceHeight, srcH - y)
            let outH = max(1, Int((CGFloat(h) * scale).rounded()))
            let tile: UIImage? = autoreleasepool {
                guard let cropped = cg.cropping(to: CGRect(x: 0, y: y, width: srcW, height: h)) else {
                    return nil
                }
                if scale >= 0.99 {
                    return UIImage(cgImage: cropped, scale: 1, orientation: .up)
                }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                format.preferredRange = .standard
                return UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format).image { _ in
                    UIImage(cgImage: cropped, scale: 1, orientation: .up)
                        .draw(in: CGRect(x: 0, y: 0, width: outW, height: outH))
                }
            }
            if let tile {
                result.append(tile)
            }
            y += h
        }
        return result.isEmpty ? [source] : result
    }
}

/// 轻量 Equatable 单行卡片视图：避免 200 行滚动或更新某家发送状态时重复 diff 未变动的行。
private struct PassPlanRowCardBody: View, Equatable {
    struct Model: Equatable {
        let isOriginalImage: Bool
        let station: String
        let timeText: String
        let satText: String
        let metaText: String
        let isUrgent: Bool
        let isExcluded: Bool
        let flagged: Bool
        let problemsText: String
        let reviewedText: String
        let stripCacheKey: String
        let stripByteCount: Int
        let stripAspectRatio: CGFloat?
    }

    let model: Model
    let stripData: Data?

    nonisolated static func == (lhs: PassPlanRowCardBody, rhs: PassPlanRowCardBody) -> Bool {
        lhs.model == rhs.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                if model.isOriginalImage {
                    Text(model.station.isEmpty ? "未识别站名" : model.station)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(model.timeText.isEmpty ? "时间待补充" : model.timeText)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(model.timeText.isEmpty ? DS.Palette.warning : .primary)
                }

                if model.isUrgent {
                    Text("应急")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DS.Palette.danger, in: Capsule())
                }
                if model.isExcluded {
                    Text("test")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DS.Palette.hairline, in: Capsule())
                }

                Spacer(minLength: 4)

                if !model.isOriginalImage, !model.satText.isEmpty {
                    Text(model.satText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 3) {
                    Image(systemName: "pencil")
                        .font(.caption2.weight(.bold))
                    Text("修改")
                        .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(model.flagged ? DS.Palette.warning.opacity(0.22) : DS.Palette.accentSoft, in: Capsule())
                .foregroundStyle(model.flagged ? DS.Palette.warning : DS.Palette.accent)
            }

            if model.isOriginalImage {
                if let data = stripData {
                    WuMindAsyncThumbnailView(
                        source: .data(cacheKey: model.stripCacheKey, data: data),
                        maxPixelSize: 900,
                        contentMode: .fit
                    ) {
                        if let aspect = model.stripAspectRatio, aspect > 0.2 {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.secondary.opacity(0.08))
                                .aspectRatio(aspect, contentMode: .fit)
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.secondary.opacity(0.08))
                                .frame(height: 52)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityLabel("这条计划的原图，点开可放大核对与修改")
                } else {
                    Label("缺少这一行的原图切片，点开核对或切换重绘表格", systemImage: "photo.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(DS.Palette.warning)
                }
            } else if !model.metaText.isEmpty {
                Text(model.metaText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            if model.flagged {
                Label(model.problemsText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.warning)
                    .multilineTextAlignment(.leading)
            }

            if !model.reviewedText.isEmpty {
                Text("已人工核对：\(model.reviewedText)")
                    .font(.caption2)
                    .foregroundStyle(DS.Palette.success)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            model.flagged ? DS.Palette.warning.opacity(0.11) : DS.Palette.surfaceSunken,
            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .strokeBorder(model.flagged ? DS.Palette.warning.opacity(0.35) : DS.Palette.hairline, lineWidth: 1)
        )
    }
}

/// 离屏高性能 CoreGraphics 表格图渲染器（线程安全、零主线程阻塞、8-bit sRGB + 微信扩展安全像素上限）。
enum PassPlanSheetRenderer {
    /// 像素面积上限（~12MP = 48MB RGBA），确保 50~100 行超长表交给微信 Share Extension 时零 OOM 且清晰锐利。
    private static let maxTotalPixels: CGFloat = 12_000_000

    static func render(name: String, rows: [PassPlanRow], layout: PassPlan.Layout?, caption: String) -> UIImage? {
        let table = PassPlan.table(rows, layout: layout)
        guard !table.headers.isEmpty, !table.cells.isEmpty else { return nil }
        let title = PassPlan.title(name: name, rows: rows)
        let urgentColumn = table.headers.firstIndex { $0.contains("应急") }

        let outerPad: CGFloat = 24
        let colPadX: CGFloat = 14
        let rowPadY: CGFloat = 10
        let titleFont = UIFont.systemFont(ofSize: 21, weight: .bold)
        let headerFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
        let cellFont = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        let urgentFont = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        let captionFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

        let colCount = table.headers.count
        var colWidths = Array(repeating: CGFloat(56), count: colCount)
        for c in 0..<colCount {
            let w = (table.headers[c] as NSString).size(withAttributes: [.font: headerFont]).width
            colWidths[c] = max(colWidths[c], ceil(w) + colPadX * 2)
        }
        for rowCells in table.cells {
            for c in 0..<min(colCount, rowCells.count) {
                let text = rowCells[c]
                guard !text.isEmpty else { continue }
                let w = (text as NSString).size(withAttributes: [.font: cellFont]).width
                colWidths[c] = max(colWidths[c], ceil(w) + colPadX * 2)
            }
        }

        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
        let tableWidth = colWidths.reduce(0, +)
        let contentWidth = max(tableWidth, titleWidth)
        let totalWidth = ceil(contentWidth + outerPad * 2)

        let titleHeight = ceil(titleFont.lineHeight)
        let headerRowHeight = ceil(headerFont.lineHeight) + rowPadY * 2
        let dataRowHeight = ceil(cellFont.lineHeight) + rowPadY * 2

        let captionHeight: CGFloat
        if caption.isEmpty {
            captionHeight = 0
        } else {
            let box = (caption as NSString).boundingRect(
                with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: captionFont],
                context: nil
            )
            captionHeight = ceil(box.height) + 14
        }

        let tableHeight = headerRowHeight + CGFloat(table.cells.count) * dataRowHeight
        let totalHeight = ceil(outerPad + titleHeight + 14 + tableHeight + captionHeight + outerPad)
        guard totalWidth > 0, totalHeight > 0 else { return nil }

        let area = totalWidth * totalHeight
        let safeScale = min(CGFloat(2.0), max(CGFloat(1.0), sqrt(maxTotalPixels / max(1, area))))

        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = true
        format.preferredRange = .standard

        let centerParagraph = NSMutableParagraphStyle()
        centerParagraph.alignment = .center
        centerParagraph.lineBreakMode = .byTruncatingTail

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: headerFont,
            .foregroundColor: UIColor(white: 0.12, alpha: 1),
            .paragraphStyle: centerParagraph
        ]
        let cellAttrs: [NSAttributedString.Key: Any] = [
            .font: cellFont,
            .foregroundColor: UIColor.black,
            .paragraphStyle: centerParagraph
        ]
        let urgentAttrs: [NSAttributedString.Key: Any] = [
            .font: urgentFont,
            .foregroundColor: UIColor(red: 0.85, green: 0.12, blue: 0.12, alpha: 1),
            .paragraphStyle: centerParagraph
        ]
        let headerBg = UIColor(red: 0.945, green: 0.96, blue: 0.98, alpha: 1)
        let zebraBg = UIColor(red: 0.98, green: 0.986, blue: 0.994, alpha: 1)
        let dividerColor = UIColor(white: 0.85, alpha: 1)

        return UIGraphicsImageRenderer(size: CGSize(width: totalWidth, height: totalHeight), format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

            // Title
            (title as NSString).draw(
                at: CGPoint(x: outerPad, y: outerPad),
                withAttributes: [.font: titleFont, .foregroundColor: UIColor.black]
            )

            var y = outerPad + titleHeight + 14

            // Header row background & text
            headerBg.setFill()
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: headerRowHeight))

            var x = outerPad
            for c in 0..<colCount {
                let colW = colWidths[c]
                let textY = y + (headerRowHeight - headerFont.lineHeight) / 2
                let rect = CGRect(x: x + 4, y: textY, width: max(1, colW - 8), height: ceil(headerFont.lineHeight) + 2)
                (table.headers[c] as NSString).draw(in: rect, withAttributes: headerAttrs)
                x += colW
            }

            dividerColor.setFill()
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))
            y += headerRowHeight
            cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))

            // Data rows
            for (rowIdx, cells) in table.cells.enumerated() {
                if rowIdx % 2 == 1 {
                    zebraBg.setFill()
                    cg.fill(CGRect(x: outerPad, y: y + 1, width: tableWidth, height: max(0, dataRowHeight - 1)))
                }
                var cx = outerPad
                for c in 0..<min(colCount, cells.count) {
                    let colW = colWidths[c]
                    let cell = cells[c]
                    if !cell.isEmpty {
                        let compact = cell.filter { !$0.isWhitespace }
                        let isUrgent = (c == urgentColumn) && (compact == "是" || compact == "应急")
                        let font = isUrgent ? urgentFont : cellFont
                        let textY = y + (dataRowHeight - font.lineHeight) / 2
                        let rect = CGRect(x: cx + 4, y: textY, width: max(1, colW - 8), height: ceil(font.lineHeight) + 2)
                        (cell as NSString).draw(in: rect, withAttributes: isUrgent ? urgentAttrs : cellAttrs)
                    }
                    cx += colW
                }
                y += dataRowHeight
                dividerColor.setFill()
                cg.fill(CGRect(x: outerPad, y: y, width: tableWidth, height: 1))
            }

            // Footer caption
            if !caption.isEmpty {
                let captionRect = CGRect(x: outerPad, y: y + 14, width: contentWidth, height: captionHeight)
                (caption as NSString).draw(
                    with: captionRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: captionFont, .foregroundColor: UIColor.black],
                    context: nil
                )
            }
        }
    }
}

/// 发到群里的那张图：白底表格，深色模式下也是白底（群里大家看着一样）
struct PassPlanSheet: View {
    let name: String
    let rows: [PassPlanRow]
    var layout: PassPlan.Layout?
    var caption = ""

    var body: some View {
        let table = PassPlan.table(rows, layout: layout)
        let urgentColumn = table.headers.firstIndex { $0.contains("应急") }
        VStack(alignment: .leading, spacing: 12) {
            Text(PassPlan.title(name: name, rows: rows)).font(.system(size: 20, weight: .bold))
            Grid(alignment: .center, horizontalSpacing: 18, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { _, header in
                        Text(header).font(.system(size: 14, weight: .semibold)).padding(.vertical, 10)
                    }
                }
                ForEach(Array(table.cells.enumerated()), id: \.offset) { _, cells in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(Array(cells.enumerated()), id: \.offset) { c, cell in
                            let value = cell.filter { !$0.isWhitespace }
                            let urgent = c == urgentColumn && (value == "是" || value == "应急")
                            Text(cell).font(.system(size: 14, weight: urgent ? .bold : .regular)).monospacedDigit()
                                .foregroundStyle(urgent ? Color.red : Color.black)
                                .padding(.vertical, 10)
                        }
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
            }
            if !caption.isEmpty {
                Text(caption).font(.system(size: 18, weight: .semibold)).padding(.top, 4)
            }
        }
        .foregroundStyle(Color.black)
        .padding(20)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

/// 改一条（自动定位本条原图并逐项裁剪对照，支持一键「已核对」或修改后「保存修改」）
struct PassPlanRowEditor: View {
    private struct ZoomedFieldCrop: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }

    @State private var row: PassPlanRow
    @State private var emergencyConfirmed = false
    @State private var loadedSourcePage: UIImage?
    @State private var visualEvidence: PassPlanRowVisualEvidence?
    @State private var locatingEvidence = false
    @State private var showingFullPagePreview = false
    @State private var zoomedCrop: ZoomedFieldCrop?
    private let sourceID: UUID
    private let layout: PassPlan.Layout?
    private let rules: [PassPlan.OperatorRule]
    private let sourceImage: UIImage?
    private let sourceHeader: UIImage?
    private let sourcePageData: Data?
    private let sourcePages: [Data]
    private let sourcePageCacheKey: String
    private let sendsOriginal: Bool
    private let sortedRuleNames: [String]
    private let canBatchRoute: Bool
    private let onBatchRoute: ((String) -> Void)?
    private let originalRow: PassPlanRow
    private let originalStatus: String
    private let originalTestStatusDetected: Bool?
    let isNew: Bool
    var onDone: (PassPlanRow?) -> Void
    @Environment(\.dismiss) private var dismiss

    init(sourceID: UUID = UUID(), row: PassPlanRow, layout: PassPlan.Layout?, rules: [PassPlan.OperatorRule] = [], isNew: Bool,
         sourceImage: UIImage? = nil, sourceHeader: UIImage? = nil,
         sourcePageData: Data? = nil, sourcePages: [Data] = [], sourcePageCacheKey: String = "",
         sendsOriginal: Bool = false,
         sortedRuleNames: [String] = [],
         canBatchRoute: Bool = false,
         onBatchRoute: ((String) -> Void)? = nil,
         onDone: @escaping (PassPlanRow?) -> Void) {
        var r = row
        if let layout, r.cells.count < layout.slots.count {
            r.cells += Array(repeating: "", count: layout.slots.count - r.cells.count)
        }
        _row = State(initialValue: r)
        self.sourceID = sourceID
        self.layout = layout
        self.rules = rules
        self.sourceImage = sourceImage
        self.sourceHeader = sourceHeader
        self.sourcePageData = sourcePageData
        self.sourcePages = !sourcePages.isEmpty ? sourcePages : (sourcePageData.map { [$0] } ?? [])
        self.sourcePageCacheKey = sourcePageCacheKey
        self.sendsOriginal = sendsOriginal
        self.sortedRuleNames = sortedRuleNames
        self.canBatchRoute = canBatchRoute
        self.onBatchRoute = onBatchRoute
        self.originalRow = r
        self.originalStatus = row.status
        self.originalTestStatusDetected = row.testStatusDetected
        self.isNew = isNew
        self.onDone = onDone
    }

    private var otherColumns: [Int] {
        guard let layout else { return [] }
        return layout.slots.indices.filter { layout.slots[$0].column == nil && $0 != layout.emergencyIndex }
    }

    private var statusBinding: Binding<String> {
        Binding(get: { row.status }, set: { value in
            row.status = value
            let same = value.filter { !$0.isWhitespace }.lowercased() == originalStatus.filter { !$0.isWhitespace }.lowercased()
            row.testStatusDetected = same ? originalTestStatusDetected : nil
        })
    }

    private var emergencySelection: Binding<Int> {
        Binding(get: {
            if emergencyNeedsChoice { return -1 }
            if let value = PassPlan.emergency(row, layout: layout) { return value ? 1 : 0 }
            return layout?.emergencyIndex == nil ? 0 : -1
        }, set: { choice in
            emergencyConfirmed = choice >= 0
            row.emergencyBadge = choice < 0 ? nil : choice == 1
            if let index = layout?.emergencyIndex, row.cells.indices.contains(index) {
                row.cells[index] = choice < 0 ? "" : (choice == 1 ? "是" : "不是")
            }
        })
    }

    private var emergencyNeedsChoice: Bool {
        if emergencyConfirmed { return false }
        return (layout?.emergencyIndex != nil && PassPlan.emergency(row, layout: layout) == nil)
            || row.recognitionIssues?.contains(where: { $0.contains("应急") }) == true
    }

    private var editedTextManually: Bool {
        row.orbit != originalRow.orbit || row.satelliteID != originalRow.satelliteID || row.satellite != originalRow.satellite
            || row.start != originalRow.start || row.end != originalRow.end || row.info != originalRow.info
            || row.station != originalRow.station || row.cells != originalRow.cells
    }

    private var canConfirmRow: Bool {
        !row.station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(row.satellite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 && row.satelliteID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !emergencyNeedsChoice
    }

    private var deliveryFormat: PassPlan.DeliveryFormat {
        (sendsOriginal && !editedTextManually) ? .originalImage : .recognizedContent
    }

    private var evidenceTaskKey: String {
        "\(sourceID.uuidString)-\(originalRow.start)-\(originalRow.station)-\(originalRow.orbit)-\(sourcePages.count)"
    }

    private var activePageIndex: Int {
        if let located = visualEvidence?.pageIndex, sourcePages.indices.contains(located) {
            return located
        }
        if let regionPage = row.region?.page, sourcePages.indices.contains(regionPage) {
            return regionPage
        }
        return 0
    }

    private var activePageData: Data? {
        sourcePages.indices.contains(activePageIndex) ? sourcePages[activePageIndex] : sourcePageData
    }

    private var activePageCacheKey: String {
        guard let data = activePageData else { return sourcePageCacheKey }
        return "passplan-page-\(sourceID.uuidString)-\(activePageIndex)-\(data.count)"
    }

    private func crop(for key: PassPlanFieldLocator.FieldKey) -> UIImage? {
        visualEvidence?.fieldCrops[key]
    }

    private func fieldHasIssue(_ keywords: [String], in issues: [String]) -> Bool {
        issues.contains { issue in
            keywords.contains { issue.contains($0) }
        }
    }

    private func commitConfirmedRow() {
        row.start = PassPlan.normalizedTime(row.start)
        row.end = PassPlan.normalizedTime(row.end)
        row = PassPlan.confirmedDeliveryReview(row, format: .recognizedContent)
        onDone(row)
        dismiss()
    }

    @ViewBuilder
    private func fieldCropBar(title: String, crop: UIImage, highlighted: Bool) -> some View {
        Button {
            Haptics.tap()
            zoomedCrop = ZoomedFieldCrop(title: title, image: crop)
        } label: {
            HStack(spacing: 6) {
                Text("原图")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(highlighted ? DS.Palette.warning : DS.Palette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (highlighted ? DS.Palette.warning : DS.Palette.accent).opacity(0.14),
                        in: Capsule()
                    )
                Image(uiImage: crop)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 40, alignment: .leading)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2)
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(highlighted ? DS.Palette.warning : Color.black.opacity(0.12),
                                  lineWidth: highlighted ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)对应的原图切片，点按放大查看")
    }

    private func labeledField(_ title: String, placeholder: String, text: Binding<String>,
                              keyboard: UIKeyboardType = .default,
                              crop: UIImage? = nil,
                              highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let crop {
                fieldCropBar(title: title, crop: crop, highlighted: highlighted)
            }
            HStack(spacing: DS.Space.s) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(highlighted ? DS.Palette.warning : .secondary)
                    .frame(width: 72, alignment: .leading)
                TextField(placeholder, text: text)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.vertical, crop == nil ? 0 : 2)
    }

    private func applyStationPrefix(for rule: PassPlan.OperatorRule) {
        let prefix = rule.prefixes.first ?? rule.name
        guard !prefix.isEmpty else { return }
        if let dash = row.station.firstIndex(of: "-") {
            let suffix = row.station[dash...]
            row.station = prefix + suffix
        } else if row.station.isEmpty {
            row.station = "\(prefix)-"
        } else {
            row.station = "\(prefix)-\(row.station)"
        }
    }

    private func sendingRulesSection(issues: [String]) -> some View {
        Section {
            if let emCrop = crop(for: .emergency) {
                fieldCropBar(title: "计划类型/应急", crop: emCrop, highlighted: emergencyNeedsChoice || fieldHasIssue(["应急"], in: issues))
            }
            Picker("计划类型", selection: emergencySelection) {
                if emergencyNeedsChoice { Text("待核对").tag(-1) }
                Text("普通计划").tag(0)
                Text("应急计划").tag(1)
            }
            .pickerStyle(.segmented)

            if emergencyNeedsChoice {
                Text("请对照原图选择「普通计划」或「应急计划」。")
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.warning)
            }
            if PassPlan.isExcludedFromSending(row) {
                Label("当前状态为 test：自动排除，不发送给任何一家", systemImage: "nosign")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if row.testStatusDetected == true, row.status.filter({ !$0.isWhitespace }).lowercased() != "test" {
                    Button("已核对原图，状态不是 test") { row.testStatusDetected = nil }
                }
            }
        } header: {
            Text("计划类型与发送规则")
        }
    }

    var body: some View {
        let issues = PassPlan.deliveryProblems(row, format: deliveryFormat, rules: rules, layout: layout)
        let rowStrip = visualEvidence?.rowStrip ?? sourceImage
        Form {
            if let rowStrip {
                Section {
                    let width = max(900, rowStrip.size.width)
                    let headerHeight = sourceHeader.map { width * $0.size.height / max($0.size.width, 1) } ?? 0
                    let rowHeight = width * rowStrip.size.height / max(rowStrip.size.width, 1)
                    ScrollView([.horizontal, .vertical]) {
                        VStack(spacing: 2) {
                            if let sourceHeader {
                                Image(uiImage: sourceHeader).resizable().scaledToFit().frame(width: width)
                            }
                            Image(uiImage: rowStrip).resizable().scaledToFit().frame(width: width)
                        }
                    }
                    .frame(height: min(220, max(64, headerHeight + rowHeight + 4)))
                    .accessibilityLabel("这一条计划的原照片，左右滑动查看各列")

                    if !sourcePages.isEmpty {
                        Button {
                            withAnimation(DS.Motion.snappy) { showingFullPagePreview.toggle() }
                        } label: {
                            HStack {
                                Label(showingFullPagePreview ? "收起完整原页" : "查看完整原页",
                                      systemImage: showingFullPagePreview ? "chevron.up.circle" : "doc.text.image")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DS.Palette.accent)
                                Spacer()
                                if sourcePages.count > 1 {
                                    Text("第 \(activePageIndex + 1)/\(sourcePages.count) 张")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        if showingFullPagePreview {
                            if let page = loadedSourcePage {
                                ScrollView([.horizontal, .vertical]) {
                                    Image(uiImage: page).resizable().scaledToFit()
                                        .frame(width: min(1400, max(900, page.size.width)))
                                }
                                .frame(height: 240)
                            } else {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("正在后台载入完整原页…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 80)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("本条原图对照（左右拖动查看）")
                        Spacer()
                        if sourcePages.count > 1 {
                            Text("第 \(activePageIndex + 1) 张原图")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if locatingEvidence {
                Section("本条原图对照") {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在从原图定位本条计划并逐项裁剪…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                }
            } else if !sourcePages.isEmpty {
                Section("对照整页输入图（拖动查看）") {
                    if let page = loadedSourcePage {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: page).resizable().scaledToFit()
                                .frame(width: min(1400, max(900, page.size.width)))
                        }
                        .frame(height: 240)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在后台载入原图预览…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 96)
                    }
                }
            }

            if !issues.isEmpty {
                Section("识别存疑提醒") {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(DS.Palette.warning)
                    }
                    Text("请核对下方每项上方对应的原图切片；无误可直接点「已核对」，有误改完点「保存修改」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isNew {
                        Button {
                            Haptics.success()
                            commitConfirmedRow()
                        } label: {
                            Label("核对无误 · 标为已核对", systemImage: "checkmark.seal.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(canConfirmRow ? DS.Palette.success : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.confirmReviewedTop")
                    }
                }
            }

            Section("卫星与地面站") {
                labeledField("卫星名称", placeholder: "例如：试验一号", text: $row.satellite,
                             crop: crop(for: .satellite),
                             highlighted: fieldHasIssue(["卫星名称", "卫星代号"], in: issues))
                labeledField("卫星 ID", placeholder: "例如：SAT-A1", text: $row.satelliteID,
                             crop: crop(for: .satelliteID),
                             highlighted: fieldHasIssue(["卫星编号", "卫星ID", "卫星 ID", "编号"], in: issues))
                labeledField("圈号", placeholder: "例如：1201", text: $row.orbit, keyboard: .asciiCapable,
                             crop: crop(for: .orbit),
                             highlighted: fieldHasIssue(["圈号", "圈次"], in: issues))
                labeledField("地面站", placeholder: "运营商-站名", text: $row.station,
                             crop: crop(for: .station),
                             highlighted: fieldHasIssue(["地面站", "站名", "运营商"], in: issues))

                if !rules.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("快捷改站前缀:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(rules, id: \.name) { rule in
                                Button(rule.name) { applyStationPrefix(for: rule) }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(DS.Palette.accentSoft, in: Capsule())
                                    .foregroundStyle(DS.Palette.accent)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if !isNew, canBatchRoute, !sortedRuleNames.isEmpty, let onBatchRoute {
                    Menu {
                        ForEach(sortedRuleNames, id: \.self) { name in
                            Button(name) {
                                onBatchRoute(name)
                                dismiss()
                            }
                        }
                    } label: {
                        Label("仅本批改归属（不改对照表）", systemImage: "arrow.turn.down.right")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
            }

            Section {
                labeledField("开始时间", placeholder: "2026-10-27 22:57:51", text: $row.start,
                             crop: crop(for: .start),
                             highlighted: fieldHasIssue(["开始时间", "开始"], in: issues))
                labeledField("结束时间", placeholder: "2026-10-27 23:05:12", text: $row.end,
                             crop: crop(for: .end),
                             highlighted: fieldHasIssue(["结束时间", "结束比开始"], in: issues))
                labeledField("数传信息", placeholder: "通道1：900M", text: $row.info,
                             crop: crop(for: .info),
                             highlighted: fieldHasIssue(["数传信息", "通道"], in: issues))
                labeledField("状态", placeholder: "等待数传", text: statusBinding,
                             crop: crop(for: .status),
                             highlighted: fieldHasIssue(["状态", "test"], in: issues))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["等待数传", "待执行", "已完成", "test"], id: \.self) { preset in
                            Button(preset) { statusBinding.wrappedValue = preset }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(row.status == preset ? DS.Palette.accentSoft : DS.Palette.surfaceSunken, in: Capsule())
                                .foregroundStyle(row.status == preset ? DS.Palette.accent : .primary)
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("时间、通道与状态")
            } footer: {
                Text("时间格式支持 2026-10-27 22:57:51，保存时自动规范格式。")
            }

            sendingRulesSection(issues: issues)

            if let layout, !otherColumns.isEmpty {
                Section("原表其他列") {
                    ForEach(otherColumns, id: \.self) { i in
                        labeledField(layout.slots[i].label, placeholder: "填写内容", text: $row.cells[i],
                                     crop: crop(for: .otherCell(i)),
                                     highlighted: fieldHasIssue([layout.slots[i].label], in: issues))
                    }
                }
            }

            if !isNew {
                Section {
                    if !editedTextManually {
                        Button {
                            Haptics.success()
                            commitConfirmedRow()
                        } label: {
                            Label("已核对，无误", systemImage: "checkmark.seal.fill")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(canConfirmRow ? DS.Palette.success : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.confirmReviewed")
                    } else {
                        Button {
                            Haptics.success()
                            commitConfirmedRow()
                        } label: {
                            Label("保存修改并标为已核对", systemImage: "checkmark.circle.fill")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(canConfirmRow ? DS.Palette.accentFill : Color.gray.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConfirmRow)
                        .accessibilityIdentifier("passplan.editor.saveAndConfirm")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onDone(nil)
                        dismiss()
                    } label: {
                        Label("删除这一条计划", systemImage: "trash")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: evidenceTaskKey) {
            guard !isNew else { return }
            let hasStrip = sourceImage != nil
            let hasPages = !sourcePages.isEmpty
            guard hasStrip || hasPages else { return }
            locatingEvidence = true
            defer { locatingEvidence = false }
            let found = await PassPlanPhotoLocator.extractEvidence(
                sourceID: sourceID,
                row: originalRow,
                layout: layout,
                sourceImage: sourceImage,
                sourcePages: sourcePages
            )
            if !Task.isCancelled {
                visualEvidence = found
            }
        }
        .task(id: "\(activePageCacheKey)-\(showingFullPagePreview)-\(visualEvidence?.rowStrip != nil)") {
            let needFullPage = showingFullPagePreview || (visualEvidence?.rowStrip == nil && sourceImage == nil && !locatingEvidence)
            guard needFullPage, let data = activePageData, !activePageCacheKey.isEmpty else { return }
            if let img = await WuMindThumbnailCache.shared.load(cacheKey: activePageCacheKey, data: data, maxPixelSize: 1800),
               !Task.isCancelled {
                loadedSourcePage = img
            }
        }
        .sheet(item: $zoomedCrop) { item in
            NavigationStack {
                ZStack {
                    Color.white.ignoresSafeArea()
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: item.image)
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: 320, maxWidth: 1200)
                            .padding(16)
                    }
                }
                .navigationTitle("\(item.title) · 原图")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { zoomedCrop = nil }
                    }
                }
            }
            .presentationDetents([.height(260), .medium, .large])
            .presentationDragIndicator(.visible)
        }
        .navigationTitle(isNew ? "手动补一条" : "核对与修改计划")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "添加" : (editedTextManually ? "保存修改" : "已核对")) {
                    commitConfirmedRow()
                }
                .fontWeight(.semibold)
                .disabled(!canConfirmRow)
                .accessibilityIdentifier("passplan.editor.primaryAction")
            }
        }
    }
}

extension PassPlanView {
    /// 截图、演示用（虚构）
    static var demoRows: [PassPlanRow] {
        let day = DayKey.today.description
        return [
            PassPlanRow(orbit: "1201", satelliteID: "SAT-A1", satellite: "试验一号", station: "甲站-北区01",
                        start: "\(day) 08:12:30", end: "\(day) 08:20:05", info: "通道1：900M", status: "等待数传"),
            PassPlanRow(orbit: "1202", satelliteID: "SAT-A1", satellite: "试验一号", station: "乙站-东区02",
                        start: "\(day) 09:48:10", end: "\(day) 09:55:42", info: "通道1：900M，通道2：900M", status: "等待数传"),
            PassPlanRow(orbit: "873", satelliteID: "SAT-B2", satellite: "试验二号", station: "甲站-北区05",
                        start: "\(day) 13:05:51", end: "\(day) 13:13:03", info: "通道2：900M", status: "等待数传"),
            PassPlanRow(orbit: "874", satelliteID: "SAT-B2", satellite: "试验二号", station: "丙站-西区01",
                        start: "\(day) 20:31:27", end: "\(day) 20:39:03", info: "通道1：900M", status: "等待数传"),
            PassPlanRow(orbit: "875", satelliteID: "SAT-B2", satellite: "试验二号", station: "丁光北区02",
                        start: "\(day) 22:04:27", end: "\(day) 22:11:21", info: "通道1：900M", status: "等待数传"),
        ]
    }
}

/// 发原图：把从照片上裁下来的几条（表头、这一家的每一行）上下拼成一张，上面标题、下面那句话（线程安全，可后台执行）
enum PassPlanOriginal {
    /// 所有原图出口共用过滤：test 行连原照片切片也不能带入任何一家的图片。
    static func image(name: String, rows: [PassPlanRow], header: PassPlan.Region?,
                      strips: [PassPlan.Region: Data], caption: String) -> UIImage? {
        let included = PassPlan.sendableRows(rows)
        guard !included.isEmpty, let header, let top = strips[header].flatMap(UIImage.init(data:)) else { return nil }
        var pieces = [top]
        for row in included {
            guard let region = row.region, let strip = strips[region].flatMap(UIImage.init(data:)) else { return nil }
            pieces.append(strip)
        }
        return compose(title: PassPlan.originalImageTitle(name: name, rows: included), caption: caption, strips: pieces)
    }

    private static let maxTotalPixels: CGFloat = 12_000_000

    static func compose(title: String, caption: String, strips: [UIImage]) -> UIImage? {
        let width = strips.map(\.size.width).max() ?? 0
        guard width > 0 else { return nil }
        let pad = (width / 50).rounded()
        let titleFont = UIFont.boldSystemFont(ofSize: max(28, width / 36))
        let captionFont = UIFont.systemFont(ofSize: max(26, width / 40), weight: .semibold)
        let heights = strips.map { ($0.size.height * width / max($0.size.width, 1)).rounded() }
        let titleHeight = ceil(titleFont.lineHeight)
        let captionBox = (caption as NSString).boundingRect(with: CGSize(width: width - pad * 2, height: .greatestFiniteMagnitude),
                                                            options: .usesLineFragmentOrigin,
                                                            attributes: [.font: captionFont], context: nil)
        let captionHeight = caption.isEmpty ? 0 : ceil(captionBox.height) + pad
        let total = pad + titleHeight + pad + heights.reduce(0, +) + captionHeight + pad
        guard total > 0 else { return nil }
        let area = width * total
        let safeScale = area > maxTotalPixels ? max(0.35, sqrt(maxTotalPixels / area)) : 1.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: total), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: total))
            (title as NSString).draw(at: CGPoint(x: pad, y: pad), withAttributes: [.font: titleFont, .foregroundColor: UIColor.black])
            var y = pad + titleHeight + pad
            for (strip, height) in zip(strips, heights) {
                strip.draw(in: CGRect(x: 0, y: y, width: width, height: height))
                y += height
            }
            if !caption.isEmpty {
                (caption as NSString).draw(with: CGRect(x: pad, y: y + pad, width: width - pad * 2, height: ceil(captionBox.height) + 2),
                                           options: .usesLineFragmentOrigin,
                                           attributes: [.font: captionFont, .foregroundColor: UIColor.black], context: nil)
            }
        }
    }
}
