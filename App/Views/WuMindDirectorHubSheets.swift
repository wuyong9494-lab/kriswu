import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 1. 智能导演 & 每秒合格成片成本排行榜

struct WuMindSmartDirectorSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var textSize
    private var infoLayout: AnyLayout {
        textSize > .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
    }
    @State private var hasPlanned = false
    @State private var routingDecisions: [WuMindShotRoutingDecision] = []

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerActionCard
                        if chatStore.channel == .managed { leaderboardSection }
                        if !routingDecisions.isEmpty {
                            decisionsSection
                        } else if hasPlanned {
                            Label("暂无排程建议，请检查分镜和可用模型。", systemImage: "info.circle")
                                .font(.callout)
                        }
                    }
                    .frame(maxWidth: DS.readableWidth)
                    .padding(14)
                }
            }
            .navigationTitle("智能导演 · 合格成本路由")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(WuMindStudioTheme.accent)
                }
            }
            .task {
                if chatStore.channel == .managed && !chatStore.enabledManagedVideoModels.isEmpty {
                    await dramaStore.syncModelLeaderboard(using: chatStore)
                }
            }
        }
    }

    private var headerActionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("按合格成片成本选择内置模型")
                .font(.headline).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            Text("按单价和合格率估算。将调整未锁定镜头的模型与分辨率，保留原方案快照，本次不提交拍摄。")
                .font(.footnote).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            Button {
                routingDecisions = dramaStore.autoOptimizeAllShotsWithSmartDirector(using: chatStore)
                hasPlanned = true
            } label: {
                Label("一键全集最优排程（含回滚快照）", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(dramaStore.project.shots.isEmpty || chatStore.channel != .managed || chatStore.enabledManagedVideoModels.isEmpty)
            if chatStore.channel != .managed {
                Text("当前使用自有通道。智能排程只比较内置报价。请在分镜页点「自有视频」选模型，或明确切换到内置通道。")
                    .font(.callout)
            } else if chatStore.enabledManagedVideoModels.isEmpty {
                Text("暂无内置视频模型，请返回分镜页点「内置视频」刷新目录。").font(.callout)
            } else if dramaStore.project.shots.isEmpty {
                Text("请先在剧本页添加分镜。").font(.callout)
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.8))
    }

    private var leaderboardSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实测模型质量排行榜").font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.officialCyan)
            if dramaStore.modelLeaderboard.isEmpty {
                Text("暂无实测样本。可在时间轴运行「全片质检」积累合格率数据。")
                    .font(.footnote).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            } else {
                ForEach(dramaStore.modelLeaderboard.sorted { $0.effectiveQualifiedYuanPerSecond < $1.effectiveQualifiedYuanPerSecond }) { rec in
                    infoLayout {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rec.modelID).font(.caption.weight(.semibold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            Text("\(rec.sceneCategory.rawValue) · \(rec.passedCount)/\(rec.attempts) 合格 · 有效合格率 \(Int((rec.effectivePassRate * 100).rounded()))%")
                                .font(.footnote).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(String(format: "¥%.2f/秒", rec.effectiveQualifiedYuanPerSecond))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(WuMindStudioTheme.accent)
                            Text(String(format: "账面 ¥%.2f", rec.rawYuanPerSecond))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                        }
                    }
                    .padding(10)
                    .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var decisionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最新排程结果（\(routingDecisions.count) 镜）")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.accent)
            ForEach(routingDecisions) { d in
                infoLayout {
                    if let index = dramaStore.project.shots.firstIndex(where: { $0.id == d.shotID }) {
                        Text("第 \(index + 1) 镜" + (dramaStore.project.shots[index].isLocked ? " · 已锁定，未修改" : ""))
                            .font(.footnote.weight(.semibold))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.recommendedModelID).font(.caption.weight(.semibold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        Text(d.rationale).font(.footnote).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(d.recommendedResolution.shortLabel) · \(d.recommendedDurationSeconds) 秒")
                            .foregroundStyle(WuMindStudioTheme.officialCyan)
                        Text(String(format: "单次预估 ¥%.2f", d.rawEstimatedYuan))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    }
                    .font(.footnote.monospacedDigit())
                }
                .padding(8)
                .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - 2. 自然语言导演台 & 非破坏性快照

struct WuMindNLDirectorConsoleSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @Environment(\.dismiss) private var dismiss

    @State private var commandText = ""
    @State private var pendingPlan: WuMindNLDirectorCommandPlan?
    @State private var isParsing = false
    @State private var askRemote = false
    @State private var parsingError: String?
    @State private var pendingRevision: Date?
    @State private var pendingProjectID: UUID?
    @State private var parsingTask: Task<Void, Never>?

    private func preview(_ text: String) {
        guard !isParsing, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let project = dramaStore.project
        pendingProjectID = project.id
        pendingRevision = project.updatedAt
        let plan = WuMindProductionIntelligence.parseNLDirectorCommand(text, project: project)
        parsingError = nil
        pendingPlan = plan.actions.isEmpty ? nil : plan
        askRemote = plan.actions.isEmpty
    }

    private var projectMatches: Bool {
        dramaStore.project.id == pendingProjectID && dramaStore.project.updatedAt == pendingRevision
    }

    private func parseRemotely() {
        guard !isParsing, projectMatches else { return }
        let command = commandText
        isParsing = true
        parsingTask = Task { @MainActor in
            defer { isParsing = false }
            let plan = await dramaStore.previewNLDirectorEdit(command, using: chatStore)
            guard !Task.isCancelled, command == commandText, projectMatches else { return }
            if plan.actions.isEmpty {
                parsingError = "没有得到可应用的改动。请检查通道，或改写指令并重新预览。"
            } else {
                pendingPlan = plan
            }
        }
    }

    private let quickCommands = [
        "第1镜多留1.5秒",
        "切悬疑慢燃版剪辑",
        "切换冷峻暗黑调色",
        "把第1镜和第2镜调换顺序"
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        inputCard
                        quickChips
                        if let parsingError { Text(parsingError).font(.callout).foregroundStyle(DS.Palette.warning) }
                        if let plan = pendingPlan {
                            diffPreviewCard(plan)
                        }
                        snapshotsCard
                    }
                    .padding(14)
                }
            }
            .studioEditorKeyboard()
            .confirmationDialog("允许联网解析这条指令？", isPresented: $askRemote, titleVisibility: .visible) {
                Button("发送并解析") { parseRemotely() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机无法识别。将通过\(chatStore.activeDataDestinationLabel)发送指令、镜头标题、时长和台词，可能产生文本费用。解析后仍需你确认改动。")
            }
            .onChange(of: dramaStore.project.updatedAt) { _ in
                if !projectMatches && (isParsing || pendingPlan != nil || askRemote) {
                    pendingPlan = nil
                    askRemote = false
                    parsingTask?.cancel()
                    parsingError = "项目已更改，请重新预览。"
                }
            }
            .onChange(of: chatStore.activeDataDestinationLabel) { _ in
                askRemote = false
                parsingTask?.cancel()
                pendingPlan = nil
            }
            .onChange(of: chatStore.currentStorageOwnerID) { _ in dismiss() }
            .onDisappear { parsingTask?.cancel() }
            .navigationTitle("自然语言导演台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(WuMindStudioTheme.accent)
                }
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("想改哪一镜？")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            TextField("例：第3镜太子的特写再保留2秒，或把第2镜台词改为「查！」", text: $commandText, axis: .vertical)
                .font(.body)
                .lineLimit(2...6)
                .padding(10)
                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
                .disabled(isParsing)
                .onChange(of: commandText) { text in
                    if pendingPlan?.originalInstruction != text.trimmingCharacters(in: .whitespacesAndNewlines) { pendingPlan = nil }
                    parsingError = nil
                }
            Button {
                preview(commandText)
            } label: {
                Text(isParsing ? "解析中…" : "预览修改方案与费用")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isParsing)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var quickChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(quickCommands, id: \.self) { cmd in
                    Button(cmd) {
                        commandText = cmd
                        preview(cmd)
                    }
                    .disabled(isParsing)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.officialCyan)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func diffPreviewCard(_ plan: WuMindNLDirectorCommandPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("修复级别：\(plan.repairLevel.rawValue)")
                    .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.accent)
                Spacer()
                Text(String(format: "预计费用 ¥%.2f", plan.estimatedCostYuan))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(plan.estimatedCostYuan == 0 ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
            }
            Text(plan.summary).font(.caption).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            if !plan.actions.isEmpty {
                Button {
                    guard projectMatches else {
                        pendingPlan = nil
                        parsingError = "当前分镜已更改，请重新预览。"
                        return
                    }
                    dramaStore.commitNLDirectorPlan(plan)
                    pendingPlan = nil
                    commandText = ""
                } label: {
                    Text("保存快照并应用")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(WuMindStudioTheme.klingLimeStart.opacity(0.45), lineWidth: 1))
    }

    private var snapshotsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("非破坏性版本快照（\(dramaStore.project.snapshots.count)）")
                    .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                Spacer()
                Button("立即存档") {
                    dramaStore.saveProjectSnapshot(label: "手动备份")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.officialCyan)
            }
            if dramaStore.project.snapshots.isEmpty {
                Text("每次智能优化或导演口令修改前都会自动生成可回滚快照。")
                    .font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            } else {
                ForEach(dramaStore.project.snapshots) { snap in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(snap.label).font(.caption.weight(.semibold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            Text(snap.createdAt.formatted(date: .omitted, time: .shortened))
                                .font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                        }
                        Spacer()
                        Button("回滚") {
                            dramaStore.restoreProjectSnapshot(id: snap.id)
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.accent)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                    }
                }
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - 3. 跨集素材语义检索

struct WuMindAssetSearchSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var hits: [WuMindAssetSearchHit] = []
    @State private var feedback: String?
    @State private var didSearch = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private func search() {
        feedback = nil
        didSearch = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        hits = dramaStore.searchAllEpisodesAssets(query: query)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                VStack(spacing: 12) {
                    HStack {
                        TextField("搜索历史镜头（如：太子冷笑、金殿对峙）", text: $query)
                            .font(.caption)
                            .padding(10)
                            .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
                            .submitLabel(.search)
                            .onSubmit { search() }
                            .onChange(of: query) { _ in
                                didSearch = false
                                feedback = nil
                                hits = []
                            }
                        Button("检索", action: search)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(.horizontal, 14)

                    ScrollView {
                        LazyVStack(spacing: 8) {
                            if dramaStore.mediaTransferID != nil {
                                ProgressView("正在复制素材")
                            } else if let feedback {
                                Text(feedback)
                                    .font(.callout)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            }
                            if hits.isEmpty {
                                Text(didSearch ? "未找到匹配镜头" : "输入角色、台词或场景查找镜头")
                                    .font(.caption)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    .padding(24)
                            } else {
                                ForEach(hits) { hit in
                                    let row = typeSize.isAccessibilitySize
                                        ? AnyLayout(VStackLayout(alignment: .leading))
                                        : AnyLayout(HStackLayout())
                                    row {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("第\(hit.episodeNumber)集 · #\(hit.shotIndex + 1) \(hit.shotTitle)")
                                                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                            if !hit.dialogue.isEmpty {
                                                Text("“\(hit.dialogue)”").font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary).lineLimit(2)
                                            }
                                            Text("\(hit.matchedReasons.joined(separator: "·")) · \(String(format: "%.1fs", hit.durationSeconds))")
                                                .font(.system(size: 10)).foregroundStyle(WuMindStudioTheme.officialCyan)
                                        }
                                        if !typeSize.isAccessibilitySize { Spacer() }
                                        Button("剪入本集") {
                                            Task {
                                                if await dramaStore.appendSearchedAssetToCurrentTimeline(hit) {
                                                    dismiss()
                                                } else {
                                                    feedback = dramaStore.lastError ?? "素材未加入，请重新检索。"
                                                }
                                            }
                                        }
                                        .disabled(dramaStore.mediaTransferID != nil)
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9).padding(.vertical, 6)
                                        .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                                    }
                                    .padding(10)
                                    .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
                .padding(.top, 8)
            }
            .interactiveDismissDisabled(dramaStore.mediaTransferID != nil)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: dramaStore.project.id) { _ in dismiss() }
            .studioEditorKeyboard()
            .navigationTitle("素材检索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .disabled(dramaStore.mediaTransferID != nil)
                        .foregroundStyle(WuMindStudioTheme.accent)
                }
            }
        }
    }
}

// MARK: - 4. Wave B 制片工具箱

struct WuMindWaveBToolkitSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @Environment(\.dismiss) private var dismiss

    @State private var showVideoPicker = false
    @State private var pickerMode: PickerMode = .referenceBreakdown
    @State private var v2vTargetShotID: UUID?
    @State private var selectedLanguage: WuMindDistributionLanguage = .enUS
    @State private var referenceBreakdown: WuMindReferenceBreakdown?
    @State private var showSharePromo = false

    enum PickerMode {
        case referenceBreakdown
        case liveActionV2V
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        sceneMergeCard
                        liveActionCard
                        referenceBreakdownCard
                        multilingualCard
                        promoKitCard
                    }
                    .padding(14)
                }
            }
            .navigationTitle("进阶制片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(WuMindStudioTheme.accent)
                }
            }
            .fileImporter(isPresented: $showVideoPicker, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]) { result in
                guard case .success(let url) = result else { return }
                if pickerMode == .liveActionV2V, let sid = v2vTargetShotID ?? dramaStore.project.shots.first?.id {
                    dramaStore.attachLiveActionVideo(shotID: sid, sourceURL: url, mode: .costumeAndSetSwap)
                } else {
                    Task {
                        referenceBreakdown = await dramaStore.deconstructReferenceVideo(url: url, originalPremise: dramaStore.project.premise, using: chatStore)
                    }
                }
            }
            .sheet(isPresented: $showSharePromo) {
                WuMindDramaShareSheet(url: dramaStore.lastPromoExportURL)
            }
            .onChange(of: dramaStore.lastPromoExportURL) { url in
                if url == nil { showSharePromo = false }
            }
        }
    }

    private var sceneMergeCard: some View {
        let candidates = dramaStore.sceneMergeCandidates()
        return VStack(alignment: .leading, spacing: 8) {
            Label("场次级长镜头合并（10–30s 省漂移）", systemImage: "rectangle.compress.vertical")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            if candidates.isEmpty {
                Text("暂无同场连续 ≥10s 可合并段落。").font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            } else {
                ForEach(candidates) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("「\(c.sceneGroup)」连续 \(c.shotIDs.count) 镜 · \(Int(c.totalDurationSeconds.rounded()))s")
                                .font(.caption.weight(.semibold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            Spacer()
                            Button("标记合并组") {
                                dramaStore.applyLongTakePlaceholderNote(for: c)
                            }
                            .font(.caption2.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                        }
                        Text(c.advisoryReason)
                            .font(.caption2)
                            .foregroundStyle(c.isRecommended ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                    }
                    .padding(8)
                    .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var liveActionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("实拍与生成融合（V2V 表演驱动）", systemImage: "person.and.background.dotted")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            Text("导入实拍视频作为表演参考。能否替换场景或服装取决于所选模型的视频编辑能力。")
                .font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            Button("为当前首镜导入实拍视频") {
                v2vTargetShotID = dramaStore.project.shots.first?.id
                pickerMode = .liveActionV2V
                showVideoPicker = true
            }
            .font(.caption.weight(.bold)).foregroundStyle(.black)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var referenceBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("参考视频智能拆片", systemImage: "film.stack")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            Button(dramaStore.isRunningIntelligenceTask ? "拆片分析中…" : "导入参考视频提取原创节奏") {
                pickerMode = .referenceBreakdown
                showVideoPicker = true
            }
            .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(WuMindStudioTheme.klingTileFill, in: Capsule())
            if let bd = referenceBreakdown {
                Text("已识别 \(bd.beats.count) 拍 · \(bd.pacingStyle) · 均镜 \(String(format: "%.1f", bd.avgShotLength))s")
                    .font(.caption2).foregroundStyle(WuMindStudioTheme.accent)
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var multilingualCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("多语言短剧出海发行", systemImage: "globe")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            HStack {
                Picker("目标语言", selection: $selectedLanguage) {
                    ForEach(WuMindDistributionLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.menu)
                .tint(WuMindStudioTheme.officialCyan)
                Spacer()
                Button("一键译制配音") {
                    Task { _ = await dramaStore.generateMultilingualDubbing(language: selectedLanguage, using: chatStore) }
                }
                .font(.caption.weight(.bold)).foregroundStyle(.black)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                .disabled(dramaStore.isRunningIntelligenceTask)
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private var promoKitCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("自动宣发制作包（预告 + 竖版海报）", systemImage: "megaphone.fill")
                .font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            HStack(spacing: 8) {
                ForEach([WuMindPromoCutKind.trailer15s, .highlight30s], id: \.self) { kind in
                    Button(kind.rawValue) {
                        Task { _ = await dramaStore.exportPromoKit(cutKind: kind) }
                    }
                    .font(.caption2.weight(.bold)).foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                    .disabled(dramaStore.isRunningIntelligenceTask)
                }
                if dramaStore.lastPromoExportURL != nil {
                    Button("分享成片") { showSharePromo = true }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                }
            }
            if let poster = dramaStore.lastPromoPosterImage {
                Image(uiImage: poster)
                    .resizable().scaledToFit()
                    .frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - 5. 视频内精确局部框选编辑

struct WuMindRegionEditSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    let shot: WuMindDramaShot
    @Environment(\.dismiss) private var dismiss

    @State private var targetLabel = "人物面部/表情"
    @State private var editInstruction = ""
    @State private var boxX = 0.25
    @State private var boxY = 0.15
    @State private var boxW = 0.50
    @State private var boxH = 0.35
    @State private var statusMessage: String?

    private var capabilityCheck: WuMindCapabilityValidationResult {
        let modelID = dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? ""
        let klingDirect = chatStore.channel == .managed && chatStore.officialCapabilities?.officialChannels.klingDirect == true
        return WuMindWaveBProduction.validateRegionEditSupport(modelID: modelID, klingOfficialDirect: klingDirect)
    }

    private func saveRegion() {
        let spec = WuMindVideoRegionEditSpec(
            targetLabel: targetLabel,
            normX: boxX, normY: boxY, normWidth: boxW, normHeight: boxH,
            startSeconds: 0, endSeconds: shot.durationSeconds,
            editInstruction: editInstruction,
            preserveBackground: true
        )
        let res = dramaStore.saveRegionEditSpec(shotID: shot.id, spec: spec, using: chatStore)
        if chatStore.channel == .ownAPI {
            statusMessage = "已保存框选设置。自有通道的原生掩码能力未确认。"
        } else {
            statusMessage = res.supported ? "已保存局部框选掩码配置。" : (res.reason ?? "已保存，但当前模型暂不支持原生掩码提交。")
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        capabilityBanner
                        regionCanvas
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("目标对象，例如衣服颜色", text: $targetLabel)
                                .font(.caption).padding(10)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
                            TextField("修改说明，例如只改变表情，保持背景不变", text: $editInstruction, axis: .vertical)
                                .font(.caption).lineLimit(2...4).padding(10)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
                        }
                        if let statusMessage {
                            Text(statusMessage).font(.caption2).foregroundStyle(WuMindStudioTheme.accent)
                        }
                        Button("保存局部框选", action: saveRegion)
                        .font(.caption.weight(.bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(14)
                }
            }
            .studioEditorKeyboard()
            .navigationTitle("视频局部编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: saveRegion) }
            }
            .onAppear {
                if let spec = shot.regionEditSpec {
                    targetLabel = spec.targetLabel
                    editInstruction = spec.editInstruction
                    boxX = spec.normX; boxY = spec.normY; boxW = spec.normWidth; boxH = spec.normHeight
                }
            }
        }
    }

    private var capabilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: capabilityCheck.supported ? "checkmark.seal.fill" : "info.circle.fill")
                .foregroundStyle(capabilityCheck.supported ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
            Text(capabilityCheck.supported ? "当前通道支持原生掩码局部控制" : (capabilityCheck.reason ?? "未开通原生掩码"))
                .font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 10))
    }

    private var regionCanvas: some View {
        GeometryReader { geo in
            ZStack {
                if let kf = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64) {
                    Image(uiImage: kf).resizable().scaledToFill()
                } else {
                    WuMindStudioTheme.klingTileFill
                }
                RoundedRectangle(cornerRadius: 6)
                    .stroke(WuMindStudioTheme.klingLimeStart, lineWidth: 2)
                    .background(WuMindStudioTheme.klingLimeStart.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .frame(width: geo.size.width * boxW, height: geo.size.height * boxH)
                    .position(x: geo.size.width * (boxX + boxW / 2), y: geo.size.height * (boxY + boxH / 2))
                    .gesture(
                        DragGesture().onChanged { val in
                            boxX = max(0, min(1 - boxW, Double(val.location.x / max(1, geo.size.width)) - boxW / 2))
                            boxY = max(0, min(1 - boxH, Double(val.location.y / max(1, geo.size.height)) - boxH / 2))
                        }
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .frame(height: 220)
    }
}

struct WuMindDramaShareSheet: View {
    let url: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let url, url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) {
            WuMindDramaShareActivity(items: [url])
                .id(url)
                .privacySensitive()
        } else {
            NavigationStack {
                ScrollView {
                    AppEmptyStateCard(icon: "doc", title: "分享文件不可用", message: "请返回当前剧集重新导出。")
                        .frame(maxWidth: DS.readableWidth)
                        .padding()
                    Button("返回剧集") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .navigationTitle("分享")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
            }
        }
    }
}

private struct WuMindDramaShareActivity: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, error in
            // Cancellation is normal. Avoid displaying file paths or app-specific error details.
            guard let error else { return }
            let cause = error as NSError
            if cause.domain == NSCocoaErrorDomain && cause.code == NSUserCancelledError { return }
            Task { @MainActor in
                ToastCenter.shared.show("分享没有完成。请检查接收应用，或重新导出后再试。", style: .error)
            }
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
