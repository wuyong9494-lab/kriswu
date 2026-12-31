import AVKit
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Flagship WUMIND Short-Drama Studio (短剧工坊) benchmarked against Kling (可灵) & Jimeng (即梦):
/// - Global & per-shot multi-model switching (Kling 3.0 Omni / Seedance 2.5 / 2.0 / Wan 3.0 / HappyWan / MiniMax H3 / Gemini Omni / Veo 3.1 / Sora 2)
/// - 3-Layer face lock: canonical studio portrait + 9:16 first-frame anchor + optional last-frame transition + subject reference
/// - Tappable visual storyboard cards with real rendered video thumbnails & fullscreen director studio sheet
/// - Full-duration zero-drop 9:16 MP4 export with A/B track transitions, exact aligned subtitles, audio mixing & album save
private func dramaModelMenuLabel(_ model: WuMindCatalogModel, activeRes: String) -> String {
    let reference = model.supportedParams?.supportsInputReference ?? model.supportsReferenceImage ?? false
    let hint = reference ? " · 参考图" : ""
    return "\(model.displayName) · \(model.pricingSummary(forResolution: activeRes))\(hint)"
}

@MainActor
private func ownDramaModelTitle(_ store: WuMindShortDramaStore, _ engine: WuMindDramaVideoEngine) -> String {
    let selected = store.ownVideoModelID(for: engine)
    let options = store.ownVideoModelOptions(for: engine)
    return options.first { $0.id == selected }?.title ?? (engine.shortBadge + " · 请选模型")
}

@MainActor
struct WuMindShortDramaView: View {
    private enum DirectorStep: Int, CaseIterable, Identifiable {
        case script, cast, shoot, edit, master

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .script: return "剧本"
            case .cast: return "角色场景"
            case .shoot: return "分镜"
            case .edit: return "剪辑"
            case .master: return "成片"
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared
    @ObservedObject private var chatStore = WuMindStore.shared
    @ObservedObject private var vaultStore = WuMindCharacterVaultStore.shared

    @Binding var showingAPIConfig: Bool

    private enum StoryboardLayoutMode: String, CaseIterable, Identifiable {
        case list = "列表"
        case wall = "分镜墙"
        var id: String { rawValue }
    }

    @State private var currentStep: DirectorStep = .script
    @State private var storyboardLayoutMode: StoryboardLayoutMode = .list
    @State private var premiseInput = ""
    @State private var selectedGenre: WuMindDramaGenre = .suspense
    @State private var targetDuration = 60
    @State private var showFullScriptPreview = true
    @State private var inspectingShotID: UUID?
    @State private var editingCharacter: WuMindDramaCharacter?
    @State private var lightboxCharacter: WuMindDramaCharacter?
    @State private var motionBrushShot: WuMindDramaShot?
    @State private var cameraControlShot: WuMindDramaShot?
    @State private var extendShotTarget: WuMindDramaShot?
    @State private var lipSyncShotTarget: WuMindDramaShot?
    @State private var showingImportScriptSheet = false
    @State private var showingNextEpisodeSheet = false
    @State private var showingDramaSettingsSheet = false
    @State private var showing1080pUpgradeConfirm = false
    @State private var pending1080pEstimate: (yuan: Double, upstreamUSD: Double, shotCount: Int) = (0, 0, 0)
    @State private var showingMultiPlatformPublish = false
    @State private var roughCutPlayer: AVPlayer?
    @State private var isSavingToAlbum = false
    @State private var showingHighCostBatchConfirm = false
    @State private var confirmingCacheDeletion = false
    @State private var showingProductionConfirm = false
    @State private var confirmingRetry = false
    @State private var missingKling: WuMindOwnKlingReceipt?
    @State private var inputTaskID = ""
    @State private var showingDeleteEpisodeConfirm = false
    @State private var showingDeleteSeriesConfirm = false
    @State private var showingSeriesManager = false
    @State private var showingVirtualStudioSheet = false
    @State private var showingSmartDirectorSheet = false
    @State private var showingNLDirectorConsoleSheet = false
    @State private var showingWaveBToolkitSheet = false
    @State private var modelPickerShotID: UUID?
    @State private var choosingProjectModel = false
    @State private var polishMode: WuMindScriptPolishMode = .faithfulDetail
    @State private var showingScriptModelPicker = false
    @FocusState private var premiseFocused: Bool

    private var cardBg: Color { WuMindStudioTheme.cinemaSurface }
    private var cardBorder: Color { WuMindStudioTheme.cinemaBorder }

    private var totalExportDuration: Double {
        WuMindShortDramaEngine.totalExportDuration(for: dramaStore.project, renderedOnly: false)
    }

    private var renderedExportDuration: Double {
        WuMindShortDramaEngine.totalExportDuration(for: dramaStore.project, renderedOnly: true)
    }

    private var renderedCount: Int {
        WuMindShortDramaEngine.renderedShotCount(for: dramaStore.project)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            seriesHeaderBar
            if currentStep == .script {
                projectModelButton
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 142 : 80), spacing: 6)], spacing: 6) {
                ForEach(DirectorStep.allCases) { step in
                    let active = currentStep == step
                    Button {
                        Haptics.select()
                        currentStep = step
                    } label: {
                        Text(step.title)
                            .font(.subheadline.weight(active ? .bold : .medium))
                            .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(active ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.cinemaTrack,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.drama.step.\(step.id)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            if let notice = dramaStore.lastNotice {
                statusBanner(text: notice, isError: false)
            }
            if let error = dramaStore.lastError {
                statusBanner(text: error, isError: true)
            }
            WuMindDramaLiveProgressSection(
                isGeneratingStoryboard: dramaStore.isGeneratingStoryboard,
                isPolishingScript: dramaStore.isPolishingScript,
                isBatchShooting: dramaStore.isBatchShooting,
                isRunningFullPipeline: dramaStore.isRunningFullPipeline,
                maxParallelShots: dramaStore.maxParallelShots,
                resolutionLabel: dramaStore.project.resolution.shortLabel,
                aspectRatioLabel: dramaStore.project.aspectRatio.shortLabel,
                shotIDs: dramaStore.project.shots.map(\.id)
            )

            switch currentStep {
            case .script:
                scriptStepView
            case .cast:
                castStepView
            case .shoot:
                shootStepView
            case .edit:
                editStepView
            case .master:
                masterStepView
            }

            if currentStep == .script {
                compactUtilityFooter
            }
        }
        .sheet(isPresented: Binding(
            get: { inspectingShotID != nil },
            set: { if !$0 { inspectingShotID = nil } }
        )) {
            if let sid = inspectingShotID {
                WuMindShotReshootSheet(
                    shotID: sid,
                    showingAPIConfig: $showingAPIConfig
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { modelPickerShotID != nil },
            set: { if !$0 { modelPickerShotID = nil } }
        )) {
            if let sid = modelPickerShotID,
               let targetShot = dramaStore.project.shots.first(where: { $0.id == sid }) {
                let activeRes = (targetShot.preferredResolution ?? dramaStore.project.resolution).rawValue
                WuMindShotModelPickerSheet(
                    shotTitle: "当前分镜", activeResolution: activeRes,
                    selectedModelID: dramaStore.resolvedManagedVideoModel(for: targetShot)?.id,
                    initialEngine: targetShot.preferredEngine, projectScope: false,
                    onManaged: { id in dramaStore.updateShotDetails(shotID: sid, preferredManagedModelID: id) },
                    onOwn: { engine in dramaStore.updateShotDetails(shotID: sid, preferredEngine: engine) }
                )
            }
        }
        .sheet(isPresented: $choosingProjectModel) {
            WuMindShotModelPickerSheet(
                shotTitle: "未拍镜头", activeResolution: dramaStore.project.resolution.rawValue,
                selectedModelID: dramaStore.project.defaultManagedModelID,
                initialEngine: dramaStore.preferredConfiguredEngine(), projectScope: true,
                onManaged: { id in dramaStore.applyDefaultManagedModelToAllShots(id, includeRendered: false) },
                onOwn: { engine in _ = dramaStore.applyOwnEngineToUnrenderedShots(engine) }
            )
        }
        .sheet(item: $editingCharacter) { char in
            WuMindCharacterEditorSheet(character: char)
        }
        .sheet(isPresented: $showingVirtualStudioSheet) {
            WuMindVirtualStudioSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .sheet(isPresented: $showingSmartDirectorSheet) {
            WuMindSmartDirectorSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .sheet(isPresented: $showingNLDirectorConsoleSheet) {
            WuMindNLDirectorConsoleSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .sheet(isPresented: $showingWaveBToolkitSheet) {
            WuMindWaveBToolkitSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .sheet(item: $lightboxCharacter) { char in
            WuMindCharacterLightboxSheet(
                characterID: char.id,
                onEdit: { target in
                    lightboxCharacter = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        editingCharacter = target
                    }
                }
            )
        }
        .sheet(item: $motionBrushShot) { shot in
            let bgImage = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64)
                ?? WuMindCharacterVaultStore.decodeUIImage(from: dramaStore.project.character(for: shot)?.referenceImageBase64)
            let binding = Binding<WuMindMotionBrushPayload>(
                get: { dramaStore.shotMotionBrushByID[shot.id] ?? .init() },
                set: { dramaStore.shotMotionBrushByID[shot.id] = $0 }
            )
            WuMindMotionBrushSheet(
                backgroundImage: bgImage,
                modelID: dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? shot.preferredManagedModelID ?? "",
                officialCapabilities: chatStore.officialCapabilities,
                payload: binding
            )
        }
        .sheet(item: $cameraControlShot) { shot in
            let binding = Binding<WuMindCameraControl6Axis>(
                get: { dramaStore.shotCameraControlByID[shot.id] ?? .neutral },
                set: { dramaStore.shotCameraControlByID[shot.id] = $0 }
            )
            WuMindCameraControlSheet(
                modelID: dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? shot.preferredManagedModelID ?? "",
                officialCapabilities: chatStore.officialCapabilities,
                control: binding
            )
        }
        .sheet(item: $extendShotTarget) { shot in
            WuMindLipSyncExtendSheet(
                mode: .extend,
                sourceTitle: shot.title,
                localVideoURL: shot.activeTake.flatMap { dramaStore.mediaURL(for: $0) },
                sourceJobID: shot.activeTake?.gatewayJobID,
                defaultDialogue: shot.dialogue,
                defaultModelID: dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? shot.preferredManagedModelID ?? "",
                defaultResolution: (shot.preferredResolution ?? dramaStore.project.resolution).rawValue,
                defaultAspectRatio: dramaStore.project.aspectRatio.rawValue,
                sourceBilledSeconds: shot.activeTake?.billedSeconds,
                extensionPricePerSecond: dramaStore.extensionRate(for: shot),
                onSubmitExtend: { prompt, seconds, lastFrameURI in
                    await dramaStore.extendShot(
                        shotID: shot.id,
                        prompt: prompt,
                        extraSeconds: seconds,
                        lastFrameDataURI: lastFrameURI
                    )
                },
                onSubmitLipSync: { text, voiceID, speed in
                    await dramaStore.applyLipSync(
                        shotID: shot.id,
                        dialogue: text,
                        voiceID: voiceID,
                        voiceSpeed: speed
                    )
                }
            )
        }
        .sheet(item: $lipSyncShotTarget) { shot in
            WuMindLipSyncExtendSheet(
                mode: .lipSync,
                sourceTitle: shot.title,
                localVideoURL: shot.activeTake.flatMap { dramaStore.mediaURL(for: $0) },
                sourceJobID: shot.activeTake?.gatewayJobID,
                defaultDialogue: shot.dialogue,
                defaultModelID: dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? shot.preferredManagedModelID ?? "",
                defaultResolution: (shot.preferredResolution ?? dramaStore.project.resolution).rawValue,
                defaultAspectRatio: dramaStore.project.aspectRatio.rawValue,
                sourceBilledSeconds: shot.activeTake?.billedSeconds,
                extensionPricePerSecond: dramaStore.extensionRate(for: shot),
                onSubmitExtend: { prompt, seconds, lastFrameURI in
                    await dramaStore.extendShot(
                        shotID: shot.id,
                        prompt: prompt,
                        extraSeconds: seconds,
                        lastFrameDataURI: lastFrameURI
                    )
                },
                onSubmitLipSync: { text, voiceID, speed in
                    await dramaStore.applyLipSync(
                        shotID: shot.id,
                        dialogue: text,
                        voiceID: voiceID,
                        voiceSpeed: speed
                    )
                }
            )
        }
        .sheet(isPresented: $showingMultiPlatformPublish) {
            WuMindMultiPlatformPublishSheet()
        }
        .sheet(isPresented: $showingImportScriptSheet) {
            WuMindImportScriptSheet(
                dramaStore: dramaStore,
                chatStore: chatStore,
                defaultGenre: selectedGenre,
                defaultDurationSeconds: targetDuration
            )
        }
        .sheet(isPresented: $showingNextEpisodeSheet) {
            WuMindNextEpisodeSheet(
                dramaStore: dramaStore,
                chatStore: chatStore,
                onDidCreateEpisode: {
                    withAnimation(.easeInOut(duration: 0.2)) { currentStep = .shoot }
                },
                onDidCreateBlankEpisode: {
                    withAnimation(.easeInOut(duration: 0.2)) { currentStep = .script }
                }
            )
        }
        .sheet(isPresented: $showingDramaSettingsSheet) {
            WuMindDramaSettingsSheet(
                dramaStore: dramaStore,
                chatStore: chatStore,
                showingAPIConfig: $showingAPIConfig
            )
        }
        .alert(
            "确认删除当前第 \(dramaStore.project.episodeNumber) 集？",
            isPresented: $showingDeleteEpisodeConfirm
        ) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                dramaStore.deleteEpisode(episodeID: dramaStore.project.id)
            }
        } message: {
            Text("删除后本集分镜与已生成的视频文件将从本机移除，无法恢复。")
        }
        .alert(
            "确认删除整部剧《\(WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.seriesTitle))》？",
            isPresented: $showingDeleteSeriesConfirm
        ) {
            Button("取消", role: .cancel) {}
            Button("删除整部剧", role: .destructive) {
                dramaStore.deleteSeries(seriesID: dramaStore.project.seriesID)
            }
        } message: {
            Text("删除后该剧全部 \(dramaStore.currentSeriesEpisodes.count) 集分镜与本机视频文件都将从本机移除，无法恢复。")
        }
        .sheet(isPresented: $showingSeriesManager) {
            WuMindDramaSeriesManagerSheet(dramaStore: dramaStore)
        }
        .sheet(isPresented: $showingScriptModelPicker) {
            WuMindScriptModelPickerSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .confirmationDialog(
            "升档至 1080P 精修？",
            isPresented: $showing1080pUpgradeConfirm,
            titleVisibility: .visible
        ) {
            Button(String(format: "确认升档 %d 镜（预估 ¥%.2f / $%.2f）", pending1080pEstimate.shotCount, pending1080pEstimate.yuan, pending1080pEstimate.upstreamUSD)) {
                dramaStore.upgradeDraftShotsTo1080p()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将沿用已锁定的角色定妆照与首帧锚点，把已出片的草稿镜头重新渲染为 1080P 精修画质。")
        }
        .onAppear {
            WuMindShortDramaAudioSession.activatePlayback()
            targetDuration = dramaStore.project.targetDurationSeconds
            if roughCutPlayer == nil, let url = dramaStore.exportedMP4URL {
                roughCutPlayer = AVPlayer(url: url)
            }
        }
        .onChange(of: dramaStore.project.id) { _ in
            targetDuration = dramaStore.project.targetDurationSeconds
        }
        .onChange(of: dramaStore.exportedMP4URL) { newURL in
            roughCutPlayer?.pause()
            if let newURL {
                WuMindShortDramaAudioSession.activatePlayback()
                roughCutPlayer = AVPlayer(url: newURL)
            } else {
                roughCutPlayer = nil
            }
        }
        .onDisappear {
            roughCutPlayer?.pause()
        }
        .sheet(isPresented: $showingHighCostBatchConfirm) {
            YongDramaBatchSheet { currentStep = .shoot }
        }
        .alert("核对可灵原任务", isPresented: Binding(
            get: { missingKling != nil }, set: { if !$0 { missingKling = nil } }
        )) {
            let receipt = missingKling
            TextField("原任务号", text: $inputTaskID)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("查询原任务") {
                if let receipt { dramaStore.reconcileMissingKlingID(receipt, taskID: inputTaskID) }
            }.disabled(inputTaskID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("已在可灵确认未受理，解除锁定", role: .destructive) {
                if let receipt { dramaStore.reconcileMissingKlingID(receipt, taskID: nil) }
            }.disabled(!inputTaskID.isEmpty)
            Button("取消", role: .cancel) {}
        } message: {
            Text("尚未收到任务号。请先到可灵核对提交和扣费记录。输入任务号仅查询原视频。确认未受理后可解除锁定，不会自动重拍。")
        }
        .confirmationDialog("重拍失败镜头？", isPresented: $confirmingRetry, titleVisibility: .visible) {
            Button("确认重新计费拍摄") { dramaStore.retryFailedShots() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(channelName + "通道 · 仅重拍已失败的镜头，待确认任务会保留。")
        }
        .confirmationDialog("确认从剧本到出片", isPresented: $showingProductionConfirm, titleVisibility: .visible) {
            Button("仅生成剧本，先看分镜报价") {
                dramaStore.generateStoryboard(premise: premiseInput, genre: selectedGenre,
                    targetDurationSeconds: targetDuration, using: chatStore)
            }
            Button("设为 ¥45 预算并出片") {
                dramaStore.setBudgetThenProduce(45) { startProduction() }
            }
            if let cap = dramaStore.project.budgetCapYuan {
                Button(String(format: "按现有 ¥%.2f 预算出片", cap), role: .destructive) { startProduction() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(channelName + "通道 · " + projectModelTitle + "。将生成剧本、准备图片并拍摄视频。镜头数量和价格要等剧本生成后才能确定。内置通道预算含剧本与质检。自有通道仅按本机媒体预估价提示，以服务商账单为准。")
        }
    }

    private func startProduction() {
        dramaStore.runOneTapFullProduction(
            premise: premiseInput, genre: selectedGenre, targetDurationSeconds: targetDuration,
            resolution: dramaStore.project.resolution, aspectRatio: dramaStore.project.aspectRatio, using: chatStore
        )
        currentStep = .shoot
    }

    private func confirmBatch() {
        let quote = dramaStore.estimatedRemainingBatchCost(using: chatStore)
        guard quote.shotCount > 0 else {
            dramaStore.lastNotice = "没有可提交的镜头，请先核对已锁定及待确认任务。"
            return
        }
        showingHighCostBatchConfirm = true
    }

    // MARK: - Series Header & Compact Utility Bar

    private var seriesHeaderBar: some View {
        let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.seriesTitle)
        let epList = dramaStore.currentSeriesEpisodes
        return HStack(spacing: 8) {
            Menu {
                Section("《\(seriesName)》分集（共 \(epList.count) 集）") {
                    ForEach(epList) { ep in
                        Button {
                            dramaStore.switchEpisode(to: ep.id)
                        } label: {
                            let epRendered = WuMindShortDramaEngine.renderedShotCount(for: ep)
                            HStack {
                                Text("第 \(ep.episodeNumber) 集 · \(epRendered)/\(ep.shots.count) 镜")
                                if ep.id == dramaStore.project.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                let otherSeries = dramaStore.allSeriesSummaries.filter { $0.seriesID != dramaStore.project.seriesID }
                if !otherSeries.isEmpty {
                    Section("切换其他剧集") {
                        ForEach(otherSeries, id: \.seriesID) { item in
                            if let firstEp = item.episodes.last {
                                Button {
                                    dramaStore.switchEpisode(to: firstEp.id)
                                } label: {
                                    Text("《\(item.title)》 · 共 \(item.episodes.count) 集")
                                }
                            }
                        }
                    }
                }
                Section {
                    Button {
                        showingNextEpisodeSheet = true
                    } label: {
                        Label("续写第 \((epList.last ?? dramaStore.project).episodeNumber + 1) 集", systemImage: "plus.circle")
                    }
                    Button {
                        dramaStore.startNewSeries()
                        premiseInput = ""
                        currentStep = .script
                    } label: {
                        Label("新建一部剧", systemImage: "folder.badge.plus")
                    }
                    Button {
                        showingSeriesManager = true
                    } label: {
                        Label("管理全部剧集（共 \(dramaStore.allSeriesSummaries.count) 部）", systemImage: "list.bullet.rectangle")
                    }
                }
                Section {
                    Button(role: .destructive) {
                        showingDeleteEpisodeConfirm = true
                    } label: {
                        Label("删除当前第 \(dramaStore.project.episodeNumber) 集", systemImage: "trash")
                    }
                    Button(role: .destructive) {
                        showingDeleteSeriesConfirm = true
                    } label: {
                        Label("删除整部剧《\(seriesName)》", systemImage: "trash.slash")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(seriesName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .lineLimit(1)
                    HStack(spacing: 3) {
                        Text("第 \(dramaStore.project.episodeNumber) 集")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                    .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                }
            }
            .tint(WuMindStudioTheme.accent)

            Spacer(minLength: 4)

            Button {
                showingNextEpisodeSheet = true
                Haptics.tap()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text("下一集")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(Color.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                showingDramaSettingsSheet = true
                Haptics.tap()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    .frame(width: 30, height: 30)
                    .background(WuMindStudioTheme.cinemaElevated, in: Circle())
                    .overlay(Circle().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("短剧全局设置")
        }
    }

    private var channelName: String { chatStore.channel == .managed ? "内置" : "自有" }

    private var projectModelTitle: String {
        if chatStore.channel == .ownAPI {
            let engine = dramaStore.preferredConfiguredEngine()
            let title = ownDramaModelTitle(dramaStore, engine)
            return dramaStore.ownUnavailableReason(for: engine) == nil ? title : title + " · 待配置"
        }
        let models = chatStore.enabledManagedVideoModels
        guard !models.isEmpty else { return "暂无可用视频模型" }
        if let id = dramaStore.project.defaultManagedModelID, !id.isEmpty {
            return models.first { $0.id == id }?.displayName ?? "原模型不可用 · 重新选择"
        }
        return "按镜头选择 · 共 \(models.count) 个模型"
    }

    private var projectModelButton: some View {
        Button { choosingProjectModel = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "film.stack")
                Text(channelName + "视频").font(.subheadline.weight(.semibold))
                Text(projectModelTitle)
                    .font(.subheadline).multilineTextAlignment(.leading)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 48)
            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ai.drama.videoModel")
        .accessibilityHint("切换计费通道，选择未拍镜头的视频模型")
    }

    private var compactUtilityFooter: some View {
        VStack(spacing: 8) {
            Button {
                showingAPIConfig = true
                Haptics.tap()
            } label: {
                Label("自有视频 · 官方凭据", systemImage: "key")
                    .font(.subheadline)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                    .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.drama.apiConfig")

        }
        .padding(.top, 4)
    }

    // MARK: - Step 1: Script

    private var dramaQuickActionsBar: some View {
        HStack(spacing: 10) {
            Button {
                premiseFocused = false
                dramaStore.createBlankProject()
                premiseInput = ""
                Haptics.tap()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    premiseFocused = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text("新建剧本")
                        .font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(WuMindStudioTheme.klingLimeGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: WuMindStudioTheme.klingLimeStart.opacity(0.24), radius: 10, x: 0, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.drama.newBlank")

            Button {
                premiseFocused = false
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                showingImportScriptSheet = true
                Haptics.tap()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                    Text("导入脚本")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(WuMindStudioTheme.cinemaTextPrimary.opacity(0.22), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.drama.importScript")

            Menu {
                Section("按需载入示例剧本（不会自动弹出）") {
                    ForEach(WuMindShortDramaStore.SampleDramaTemplate.allCases) { tpl in
                        Button {
                            premiseFocused = false
                            dramaStore.loadSampleTemplate(tpl)
                            Haptics.tap()
                        } label: {
                            Label(tpl.title, systemImage: "film")
                        }
                        .accessibilityIdentifier("ai.drama.sample.\(tpl.id)")
                    }
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 14, weight: .medium))
                    Text("示例")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                .frame(width: 52, height: 48)
                .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6)
                )
            }
            .tint(WuMindStudioTheme.accent)
            .accessibilityIdentifier("ai.drama.loadSample")
        }
    }

    private var scriptStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            dramaQuickActionsBar

            premiseComposerCard

            if dramaStore.project.shots.isEmpty {
                AppSectionCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("空白创作台已就绪")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        Text("在上方输入故事创意生成分镜，或点击「导入脚本」直接粘贴 / 选择 .txt / .md 剧本文件。示例剧本仅在你点击右上「示例」时才会载入。")
                            .font(WuMindStudioTheme.Typo.meta)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }
                }
            } else {
                let overCount = dramaStore.project.shots.filter {
                    WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: $0.dialogue, shotSeconds: $0.durationSeconds).isOverBudget
                }.count
                let underCount = dramaStore.project.shots.filter {
                    WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: $0.dialogue, shotSeconds: $0.durationSeconds).isUnderBudget
                }.count
                AppSectionCard(title: "第 \(dramaStore.project.episodeNumber) 集剧本 · 《\(WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.title))》") {
                    Text("共 \(dramaStore.project.shots.count) 镜 · 已出片 \(renderedCount) 镜 · 预计 \(String(format: "%.1f", totalExportDuration)) 秒 · \(dramaStore.project.resolution.shortLabel) \(dramaStore.project.aspectRatio.shortLabel)")
                        .font(WuMindStudioTheme.Typo.meta)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                    if !dramaStore.project.previousEpisodeSummary.isEmpty {
                        Text("上集前情：\(dramaStore.project.previousEpisodeSummary)")
                            .font(.caption2)
                            .foregroundStyle(WuMindStudioTheme.officialCyan.opacity(0.9))
                            .lineLimit(2)
                    }

                    if !dramaStore.project.episodeSynopsis.isEmpty {
                        Text("分集大纲：\(dramaStore.project.episodeSynopsis)")
                            .font(.caption)
                            .foregroundStyle(.primary.opacity(0.9))
                    }

                    if !dramaStore.project.visualStyleAnchor.isEmpty {
                        Text("画风锚点：\(dramaStore.project.visualStyleAnchor)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    let effectiveCounts: (under: Int, over: Int) = dramaStore.project.shots.reduce(into: (0, 0)) { acc, s in
                        guard !s.isRendered, !s.isLocked else { return }
                        let opts = WuMindShortDramaEngine.pacingFixOptions(for: s, allowedDurations: dramaStore.allowedDurations(for: s))
                        if opts.isUnderBudget { acc.0 += 1 }
                        else if opts.isOverBudget { acc.1 += 1 }
                    }
                    if overCount > 0 || underCount > 0 || effectiveCounts.under > 0 || effectiveCounts.over > 0 {
                        WuMindBatchPacingFixBanner(
                            underCount: max(underCount, effectiveCounts.under),
                            overCount: max(overCount, effectiveCounts.over),
                            isBusy: dramaStore.isBatchFixingPacing,
                            onFixLocally: { dramaStore.oneTapFixAllPacingLocally() },
                            onAIRepairAll: { dramaStore.oneTapAIRepairAllFlaggedDialogues(using: chatStore) }
                        )
                    }

                    // Expandable full director script preview
                    DisclosureGroup(isExpanded: $showFullScriptPreview) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(dramaStore.project.shots.enumerated()), id: \.element.id) { idx, shot in
                                let charName = dramaStore.project.character(for: shot)?.name ?? "旁白"
                                let audit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: shot.dialogue, shotSeconds: shot.durationSeconds)
                                Button {
                                    inspectingShotID = shot.id
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 5) {
                                            Text(String(format: "%02d", idx + 1))
                                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(Color.black)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.white, in: Capsule())
                                            if !shot.storyBeatTag.isEmpty {
                                                YongDotBadge(text: shot.storyBeatTag, dotColor: WuMindStudioTheme.officialCyan)
                                            }
                                            Text(WuMindShortDramaEngine.strippedShotTitle(shot.title).isEmpty ? "分镜" : WuMindShortDramaEngine.strippedShotTitle(shot.title))
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(Int(shot.durationSeconds))s")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle((audit.isOverBudget || audit.isUnderBudget) ? .orange : .secondary)
                                        }
                                        if !shot.sceneSetting.isEmpty {
                                            Text("景：\(shot.sceneSetting)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                        if !shot.actionBeat.isEmpty {
                                            Text("演：\(shot.actionBeat)")
                                                .font(.caption2)
                                                .foregroundStyle(.primary.opacity(0.85))
                                                .lineLimit(2)
                                        }
                                        if !shot.dialogue.isEmpty {
                                            HStack(alignment: .top, spacing: 4) {
                                                Text("\(charName)：“\(shot.dialogue)”")
                                                    .font(.caption2.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                                Spacer()
                                                let badgeText = audit.isOverBudget
                                                    ? "偏长·防漏词"
                                                    : (audit.isUnderBudget ? "偏短·易拖慢" : "✓ \(audit.charCount)字")
                                                let badgeColor: Color = (audit.isOverBudget || audit.isUnderBudget) ? .orange : .green
                                                Text(badgeText)
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(badgeColor)
                                            }
                                        }
                                        if !shot.sfxCue.isEmpty {
                                            Text("音：\(shot.sfxCue)")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.blue.opacity(0.85))
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("查看全部 \(dramaStore.project.shots.count) 镜详细脚本（点任意镜精修）")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.9))
                    }

                    HStack(spacing: 8) {
                        Button {
                            showingScriptModelPicker = true
                            Haptics.tap()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("扩写模型：\(dramaStore.effectiveScriptModelDisplayName(using: chatStore))")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.92))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ai.drama.scriptModelPicker")

                        Menu {
                            ForEach(WuMindScriptPolishMode.allCases) { mode in
                                Button {
                                    polishMode = mode
                                    Haptics.select()
                                } label: {
                                    VStack(alignment: .leading) {
                                        HStack {
                                            Text(mode.displayName)
                                            if polishMode == mode { Image(systemName: "checkmark") }
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(polishMode.shortLabel)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(polishMode == .faithfulDetail ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.officialCyan)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                        }
                        .tint(WuMindStudioTheme.accent)
                    }

                    Text(polishMode.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                    HStack(spacing: 8) {
                        Button {
                            dramaStore.polishCurrentScript(
                                targetDurationSeconds: targetDuration,
                                mode: polishMode,
                                using: chatStore
                            )
                        } label: {
                            HStack(spacing: 4) {
                                if dramaStore.isPolishingScript { ProgressView().controlSize(.mini) }
                                Label(
                                    polishMode == .faithfulDetail ? "保真精修" : "同场扩写",
                                    systemImage: "wand.and.stars"
                                )
                            }
                            .frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        .disabled(dramaStore.isPolishingScript || dramaStore.isGeneratingStoryboard)

                        Button {
                            let md = WuMindShortDramaEngine.exportScriptMarkdown(for: dramaStore.project)
                            UIPasteboard.general.string = md
                            dramaStore.lastError = nil
                            dramaStore.lastNotice = "已复制《\(WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.title))》详细分镜脚本 (Markdown)。"
                            Haptics.success()
                        } label: {
                            Label("复制脚本", systemImage: "doc.on.doc")
                                .frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        .accessibilityIdentifier("ai.drama.copyScript")
                    }

                    if dramaStore.lastPrePolishSnapshotID != nil {
                        Button {
                            dramaStore.undoLastScriptPolish()
                        } label: {
                            Label("撤销本次扩写（一键恢复原剧本）", systemImage: "arrow.uturn.backward.circle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ai.drama.undoPolish")
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { currentStep = .cast }
                        Haptics.tap()
                    } label: {
                        Label("选择角色和场景", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .buttonStyle(YongPrimaryButtonStyle())
                }

                directorDiagnosticsCard
            }
        }
    }

    private var intelligenceQuickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Button {
                    showingVirtualStudioSheet = true
                } label: {
                    WuMindCinemaPill("虚拟棚·表演·账本", icon: "cube.transparent", isActive: true)
                }
                .buttonStyle(.plain)

                Button {
                    showingSmartDirectorSheet = true
                } label: {
                    WuMindCinemaPill("智能选模排行榜", icon: "gauge.with.dots.needle.67percent", tint: WuMindStudioTheme.officialCyan)
                }
                .buttonStyle(.plain)

                Button {
                    showingWaveBToolkitSheet = true
                } label: {
                    WuMindCinemaPill("长镜·V2V·出海·宣发", icon: "sparkles.tv", tint: WuMindStudioTheme.klingLimeStart)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var directorDiagnosticsCard: some View {
        let optPlan = dramaStore.currentDurationOptimizationPlan()
        let continuityIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: dramaStore.project)
        if optPlan.savedSeconds > 0 || !optPlan.splitSuggestions.isEmpty || !continuityIssues.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .foregroundStyle(continuityIssues.isEmpty ? WuMindStudioTheme.klingLimeStart : Color.orange)
                    Text("导演降本与连戏诊断")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()
                    if optPlan.savedSeconds > 0 {
                        Button {
                            dramaStore.applyDurationOptimizationForCurrentModel()
                        } label: {
                            Text("一键对齐省 \(Int(optPlan.savedPercent.rounded()))%")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !continuityIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                            Text("检测到 \(continuityIssues.count) 处相邻镜重叠/时序风险")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.orange)
                            Spacer()
                            Button {
                                dramaStore.oneTapRepairContinuityAndOverlap(using: chatStore)
                            } label: {
                                HStack(spacing: 4) {
                                    if dramaStore.isRepairingContinuity {
                                        ProgressView().controlSize(.mini).tint(.black)
                                    }
                                    Text("一键 修复重镜/时序")
                                }
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.orange, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(dramaStore.isRepairingContinuity)
                        }
                        ForEach(continuityIssues) { issue in
                            Text("· \(issue.summary)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.orange.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.32), lineWidth: 0.5))
                }

                if optPlan.savedSeconds > 0 || !optPlan.splitSuggestions.isEmpty {
                    Text(optPlan.summary)
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }

                ForEach(dramaStore.project.shots.filter { optPlan.splitSuggestions[$0.id] != nil }) { s in
                    if let hint = optPlan.splitSuggestions[s.id] {
                        HStack(spacing: 8) {
                            Text("「\(s.title)」：\(hint)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.orange)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button("自动拆镜") {
                                dramaStore.splitOverBudgetDialogueShot(shotID: s.id)
                            }
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.orange, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .yongObsidianCard(cornerRadius: 16, padding: 11)
        }
    }

    @ViewBuilder
    private var actorAndSceneLibraryCard: some View {
        let chars = dramaStore.project.characters
        let scenes = dramaStore.project.sceneLibrary
        let onScreenChars = chars.filter { !WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter($0) }
        let missingFrontCount = onScreenChars.filter { ($0.referenceImageBase64 ?? "").isEmpty }.count
        if !chars.isEmpty || !scenes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.crop.square.stack.fill")
                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                    Text("演员库（\(chars.count)）与场景库（\(scenes.count)）")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()
                    if chatStore.channel == .managed, missingFrontCount > 0 {
                        Button {
                            dramaStore.generateAllMissingCharacterPortraits()
                        } label: {
                            HStack(spacing: 4) {
                                if dramaStore.isGeneratingAllPortraits {
                                    ProgressView().controlSize(.mini).tint(.black)
                                }
                                Text("一键锁全员正面(\(missingFrontCount))")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(WuMindStudioTheme.klingLimeStart, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(dramaStore.isGeneratingAllPortraits)
                        .accessibilityIdentifier("ai.drama.step1LockAllFront")
                    }
                }
                if !chars.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(chars) { c in
                                let isOffScreen = WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(c)
                                let hasFront = c.referenceImageBase64?.isEmpty == false
                                let hasSide = c.sideProfileImageBase64?.isEmpty == false
                                let isGenFront = dramaStore.generatingCharacterIDs.contains(c.id)
                                let isGenSide = dramaStore.generatingSideProfileCharIDs.contains(c.id)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        if hasFront {
                                            Button {
                                                lightboxCharacter = c
                                            } label: {
                                                WuMindAsyncBase64ThumbnailView(base64: c.referenceImageBase64, maxPixelSize: 160) {
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .fill(WuMindStudioTheme.cinemaElevated)
                                                }
                                                .frame(width: 34, height: 34)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                            }
                                            .buttonStyle(.plain)
                                        } else if isOffScreen {
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(WuMindStudioTheme.cinemaElevated)
                                                .frame(width: 34, height: 34)
                                                .overlay(
                                                    Image(systemName: "waveform.circle.fill")
                                                        .font(.system(size: 17))
                                                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                                                )
                                        } else {
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(WuMindStudioTheme.cinemaElevated)
                                                .frame(width: 34, height: 34)
                                                .overlay {
                                                    if isGenFront {
                                                        ProgressView().controlSize(.mini).tint(.white)
                                                    } else {
                                                        Image(systemName: "person.fill").font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                }
                                        }
                                        if hasSide {
                                            WuMindAsyncBase64ThumbnailView(base64: c.sideProfileImageBase64, maxPixelSize: 160) {
                                                RoundedRectangle(cornerRadius: 8)
                                                    .fill(WuMindStudioTheme.cinemaElevated)
                                            }
                                            .frame(width: 34, height: 34)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(c.name)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                                .lineLimit(1)
                                            Text(c.voicePreset.displayName)
                                                .font(.system(size: 9))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                    }
                                    if !c.wardrobeTag.isEmpty {
                                        Text(c.wardrobeTag)
                                            .font(.system(size: 9))
                                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                            .lineLimit(1)
                                    }
                                    if isOffScreen {
                                        Text("仅声音不出镜 · 无需定妆")
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    } else if !hasFront {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Button {
                                                dramaStore.generateCharacterPortrait(characterID: c.id)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if isGenFront {
                                                        ProgressView().controlSize(.mini).tint(.black)
                                                    }
                                                    Text("先生成正面定妆")
                                                        .font(.system(size: 9.5, weight: .bold))
                                                }
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(WuMindStudioTheme.klingLimeStart, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isGenFront || isGenSide)
                                            Text("锁正面后可生成侧面")
                                                .font(.system(size: 8.5))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                    } else {
                                        HStack(spacing: 8) {
                                            Button {
                                                dramaStore.generateCharacterPortrait(characterID: c.id)
                                            } label: {
                                                HStack(spacing: 3) {
                                                    if isGenFront {
                                                        ProgressView().controlSize(.mini)
                                                    }
                                                    Text("重绘正面")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                }
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isGenFront || isGenSide)

                                            Button {
                                                dramaStore.generateCharacterSideProfile(characterID: c.id)
                                            } label: {
                                                HStack(spacing: 3) {
                                                    if isGenSide {
                                                        ProgressView().controlSize(.mini)
                                                    }
                                                    Text(hasSide ? "重绘侧面" : "锁定侧面定妆")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                }
                                                .foregroundStyle(WuMindStudioTheme.accent)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isGenFront || isGenSide)
                                        }
                                    }
                                }
                                .padding(8)
                                .frame(width: 176, alignment: .leading)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.6))
                            }
                        }
                    }
                }
                if !scenes.isEmpty {
                    ForEach(scenes) { sc in
                        HStack(alignment: .top, spacing: 8) {
                            if sc.anchorImageBase64?.isEmpty == false {
                                WuMindAsyncBase64ThumbnailView(base64: sc.anchorImageBase64, maxPixelSize: 160) {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(WuMindStudioTheme.cinemaElevated)
                                }
                                .frame(width: 44, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            } else {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(WuMindStudioTheme.cinemaElevated)
                                    .frame(width: 44, height: 58)
                                    .overlay(Image(systemName: "building.columns").font(.caption).foregroundStyle(.secondary))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("场景：\(sc.name)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                    Spacer()
                                    Button {
                                        dramaStore.generateSceneAnchor(sceneAssetID: sc.id)
                                    } label: {
                                        HStack(spacing: 3) {
                                            if dramaStore.generatingSceneAssetID == sc.id {
                                                ProgressView().controlSize(.mini)
                                            }
                                            Text(sc.anchorImageBase64 == nil ? "生成场景基准图" : "重绘基准")
                                                .font(.system(size: 9.5, weight: .bold))
                                        }
                                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(dramaStore.generatingSceneAssetID == sc.id)
                                }
                                if !sc.stagingMap.isEmpty {
                                    Text("站位：\(sc.stagingMap)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(WuMindStudioTheme.klingLimeStart.opacity(0.9))
                                        .lineLimit(2)
                                }
                                if !sc.keyProps.isEmpty {
                                    Text("道具：\(sc.keyProps)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(8)
                        .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.6))
                    }
                }
            }
            .yongObsidianCard(cornerRadius: 16, padding: 11)
        }
    }

    // MARK: - Step 2: Storyboard & Shoot (Unified)

    private var castStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            fullPipelineBudgetStrip
            actorAndSceneLibraryCard
            if !dramaStore.project.characters.isEmpty || !vaultStore.assets.isEmpty {
                compactCastStrip
            }

            Button { currentStep = .shoot } label: {
                Label("进入分镜", systemImage: "arrow.right")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(YongPrimaryButtonStyle())
        }
    }

    private var pendingJobs: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("原任务 · \(dramaStore.pendingCloudJobCount)", systemImage: "icloud.and.arrow.down")
                    .font(.headline)
                Spacer()
                if dramaStore.isResumingPendingJobs { ProgressView() }
                Button("恢复原任务") { dramaStore.resumeAllPendingCloudJobs() }
                    .buttonStyle(.bordered)
            }
            DisclosureGroup("按镜头查询 · 不重新提交") {
                ForEach(dramaStore.project.shots.filter(\.hasPendingVideo)) { shot in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(shot.title).font(.subheadline.weight(.medium)).lineLimit(2)
                            Text(shot.pendingVideoDescription).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let receipt = shot.pendingOwnKling, receipt.awaitingTaskID {
                            Button("核对任务号") { inputTaskID = ""; missingKling = receipt }
                                .buttonStyle(.bordered)
                        } else {
                            Button("查询") { dramaStore.resumeAllPendingCloudJobs(only: shot.id) }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .font(.subheadline)
        }
        .disabled(dramaStore.isResumingPendingJobs || dramaStore.isBatchShooting ||
                  dramaStore.isRunningFullPipeline || dramaStore.activeShotGenerationID != nil)
        .yongObsidianCard(cornerRadius: 14, padding: 12)
    }

    private var shootStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if dramaStore.pendingCloudJobCount > 0 {
                pendingJobs
            }

            if !dramaStore.project.shots.isEmpty {
                fullPipelineBudgetStrip
                compactShootActionBar
                intelligenceQuickBar
            }

            timelineSection
        }
    }

    private var fullPipelineBudgetStrip: some View {
        let est = dramaStore.episodeBudgetEstimate(using: chatStore)
        let header = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 10) {
            header {
                Text(String(format: "本集已用 ¥%.2f · 预留 ¥%.2f", dramaStore.shownSpentYuan, dramaStore.outstandingBudgetYuan))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(est.exceedsBudgetCap ? Color.red : WuMindStudioTheme.cinemaTextPrimary)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                Menu {
                    if chatStore.channel == .managed {
                        Button("同步本集账单") {
                            Task { await dramaStore.refreshProjectBudget(showError: true) }
                        }
                    }
                    Button("不限预算") { dramaStore.setBudgetCapYuan(nil) }
                    Button("预算 ¥45") { dramaStore.setBudgetCapYuan(45) }
                    Button("预算 ¥85") { dramaStore.setBudgetCapYuan(85) }
                    Button("预算 ¥150") { dramaStore.setBudgetCapYuan(150) }
                } label: {
                    let capLabel = est.budgetCapYuan.map { String(format: "预算 ¥%.0f", $0) } ?? "设预算"
                    Text(capLabel)
                        .font(.subheadline.bold())
                        .foregroundStyle(est.exceedsBudgetCap ? .red : WuMindStudioTheme.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                        .overlay(Capsule().stroke(est.exceedsBudgetCap ? Color.red.opacity(0.6) : WuMindStudioTheme.klingRimBorder, lineWidth: 0.6))
                }
                .disabled(dramaStore.isUpdatingBudget)
                .accessibilityIdentifier("ai.drama.budget.menu")
            }
            DisclosureGroup {
                Group {
                    LabeledContent("视频", value: String(format: "¥%.2f", est.videoCostYuan))
                    LabeledContent("图片", value: String(format: "¥%.2f", est.imageCostYuan))
                    LabeledContent("音频与质检", value: String(format: "¥%.2f", est.ttsAndQACostYuan))
                    LabeledContent("重拍预留", value: String(format: "¥%.2f", est.reshootReserveYuan))
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            } label: {
                Text(String(format: "媒体费用预估 ¥%.2f", est.totalEstimatedYuan))
                    .font(.subheadline.monospacedDigit())
            }
            .tint(WuMindStudioTheme.accent)
            if chatStore.channel == .managed {
                Toggle("本集使用云端音频", isOn: $dramaStore.cloudAudioEnabled)
                    .font(.body)
                    .accessibilityIdentifier("ai.drama.cloudAudio")
                Text("内置预算含剧本、质检。开启云端后，试听与配音每段 ¥0.02 起，台词核验每次 ¥0.06 起。")
                    .font(.footnote)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                Button("清除本账号语音缓存", role: .destructive) { confirmingCacheDeletion = true }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .disabled(dramaStore.isClearingAudioCache)
                    .accessibilityIdentifier("ai.drama.audioCache.clear")
                    .confirmationDialog("清除本账号所有项目的语音缓存？", isPresented: $confirmingCacheDeletion, titleVisibility: .visible) {
                        Button("清除缓存", role: .destructive) {
                            Task { await dramaStore.clearCloudAudioCache() }
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("云端配音和转写结果最多可复用 1 小时。清除后保留结算凭据和已保存的作品，重新生成可能收费。")
                    }
            } else {
                Text("仅预估本机媒体费用，实际金额以服务商账单为准。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if est.wastedSeconds > 0 {
                Text("按模型时长档位预计多计 \(est.wastedSeconds) 秒")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(WuMindStudioTheme.klingTileFill.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .task(id: dramaStore.project.id) { await dramaStore.refreshProjectBudget() }
    }

    private var compactCastStrip: some View {
        let chars = dramaStore.project.characters
        let missingCount = chars.filter {
            !WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter($0) && ($0.referenceImageBase64 ?? "").isEmpty
        }.count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(chars) { char in
                    let isOffScreen = WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(char)
                    let isLocked = !(char.referenceImageBase64 ?? "").isEmpty
                    let isGenerating = dramaStore.generatingCharacterIDs.contains(char.id)
                    Button {
                        lightboxCharacter = char
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                if char.referenceImageBase64?.isEmpty == false {
                                    WuMindAsyncBase64ThumbnailView(base64: char.referenceImageBase64, maxPixelSize: 160) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(WuMindStudioTheme.cinemaElevated)
                                    }
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(WuMindStudioTheme.cinemaElevated)
                                        .frame(width: 48, height: 48)
                                        .overlay {
                                            if isGenerating {
                                                ProgressView().controlSize(.mini).tint(WuMindStudioTheme.accent)
                                            } else if isOffScreen {
                                                Image(systemName: "waveform")
                                                    .font(.system(size: 16, weight: .semibold))
                                                    .foregroundStyle(WuMindStudioTheme.officialCyan)
                                            } else {
                                                Image(systemName: "person.crop.rectangle")
                                                    .font(.system(size: 16))
                                                    .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                                            }
                                        }
                                }
                                Circle()
                                    .fill(isLocked ? WuMindStudioTheme.economyGreen : (isOffScreen ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.flagshipAmber))
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(Color.black, lineWidth: 1))
                                    .offset(x: 2, y: -2)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                            )

                            Text(char.name)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.88))
                                .lineLimit(1)
                                .frame(maxWidth: 54)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if !vaultStore.assets.isEmpty {
                    Menu {
                        ForEach(vaultStore.assets) { asset in
                            Button {
                                dramaStore.importCharacterFromVault(asset)
                            } label: {
                                Label("\(asset.name)（\(asset.turnaroundCount)/3 视角）", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(WuMindStudioTheme.cinemaElevated)
                                .frame(width: 48, height: 48)
                                .overlay(
                                    Image(systemName: "plus")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                                )
                            Text("资产库")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        }
                    }
                    .tint(WuMindStudioTheme.accent)
                }

                if chatStore.channel == .managed, !chars.isEmpty {
                    Button {
                        dramaStore.generateAllMissingCharacterPortraits()
                    } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(missingCount > 0 ? Color.white : WuMindStudioTheme.cinemaElevated)
                                .frame(width: 48, height: 48)
                                .overlay {
                                    if dramaStore.isGeneratingAllPortraits {
                                        ProgressView().controlSize(.mini).tint(missingCount > 0 ? Color.black : WuMindStudioTheme.cinemaTextPrimary)
                                    } else {
                                        Image(systemName: missingCount > 0 ? "lock.open.fill" : "lock.fill")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(missingCount > 0 ? Color.black : WuMindStudioTheme.economyGreen)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                                )
                            Text(missingCount > 0 ? "全员锁脸" : "已锁齐")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(missingCount > 0 ? WuMindStudioTheme.cinemaTextPrimary : WuMindStudioTheme.economyGreen)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(dramaStore.isGeneratingAllPortraits || missingCount == 0)
                    .accessibilityIdentifier("ai.drama.lockAllCharacters")
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
        .frame(minHeight: 72)
    }

    private var compactShootActionBar: some View {
        let shots = dramaStore.project.shots
        let unrenderedCount = shots.filter { !$0.isRendered && !$0.isLocked && !$0.hasPendingVideo }.count
        let failedCount = dramaStore.shotErrorByID.keys.filter { fid in shots.contains(where: { $0.id == fid && !$0.hasPendingVideo && !$0.isLocked }) }.count
        let batchEst = dramaStore.estimatedRemainingBatchCost(using: chatStore)
        return VStack(alignment: .leading, spacing: 6) {
            projectModelButton
            HStack(spacing: 6) {
                Menu {
                    ForEach(WuMindDramaResolution.allCases) { res in
                        Button {
                            dramaStore.setResolution(res)
                        } label: {
                            HStack {
                                Text(res.label)
                                if dramaStore.project.resolution == res { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Text(dramaStore.project.resolution.shortLabel)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.92))
                        .padding(.horizontal, 9)
                        .frame(height: 36)
                        .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                }
                .tint(WuMindStudioTheme.accent)

                Button {
                    showingDramaSettingsSheet = true
                    Haptics.tap()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.9))
                        .frame(width: 36, height: 36)
                        .background(WuMindStudioTheme.cinemaElevated, in: Circle())
                        .overlay(Circle().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 2)

                if dramaStore.isBatchShooting {
                    Button {
                        dramaStore.cancelActiveTask()
                    } label: {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini).tint(WuMindStudioTheme.accent)
                            Text("停止")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(WuMindStudioTheme.dangerRed, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.drama.batchShoot")
                } else {
                    Button {
                        if unrenderedCount > 0 {
                            confirmBatch()
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) { currentStep = .edit }
                        }
                    } label: {
                        Text(unrenderedCount > 0
                             ? String(format: "选镜头 (¥%.2f)", batchEst.yuan)
                             : "进入剪辑")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.black)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(shots.isEmpty)
                    .accessibilityIdentifier("ai.drama.batchShoot")
                }
            }

            if failedCount > 0 && !dramaStore.isBatchShooting {
                Button {
                    confirmingRetry = true
                } label: {
                    Label("重试失败 (\(failedCount))", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.dangerRed)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.dangerSurface, in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.dangerBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 3: Timeline Editing, Export & Series Continuation

    private var editStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !dramaStore.project.shots.isEmpty {
                smartEditingWorkbenchCard

                WuMindDramaTimelineView(
                    dramaStore: dramaStore,
                    onInspectShot: { sid in inspectingShotID = sid },
                    onOpenMotionBrush: { shot in motionBrushShot = shot },
                    onOpenCameraControl: { shot in cameraControlShot = shot },
                    onOpenExtend: { shot in extendShotTarget = shot },
                    onOpenLipSync: { shot in lipSyncShotTarget = shot },
                    onUpgrade1080p: {
                        pending1080pEstimate = dramaStore.estimated1080pUpgradeCost(using: chatStore)
                        if pending1080pEstimate.shotCount > 0 {
                            showing1080pUpgradeConfirm = true
                        }
                    }
                )
            }

            if dramaStore.project.shots.isEmpty {
                Button("先创建剧本") { currentStep = .script }
                    .buttonStyle(YongSecondaryButtonStyle())
            } else {
                Button { currentStep = .master } label: {
                    Label("查看成片与导出选项", systemImage: "arrow.right")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(YongPrimaryButtonStyle())
            }
        }
    }

    private var masterStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let mp4URL = dramaStore.exportedMP4URL {
                exportedMP4Card(url: mp4URL)
            }

            WuMindMasterFilmstripView(
                dramaStore: dramaStore,
                onTapShot: { sid in inspectingShotID = sid },
                onShootRemaining: { confirmBatch() }
            )

            if renderedCount < dramaStore.project.shots.count {
                Text("已完成 \(renderedCount)/\(dramaStore.project.shots.count) 镜。粗剪只包含已完成镜头。")
                    .font(.callout)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
            multiTrackExportCard

            // Prominent Next Episode CTA card
            AppSectionCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("连续剧续写")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Text("沿用当前《\(WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.seriesTitle))》已锁角色定妆、音色与画风锚点，无缝承接第 \(dramaStore.project.episodeNumber) 集尾钩。")
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    Button {
                        showingNextEpisodeSheet = true
                        Haptics.tap()
                    } label: {
                        Label("本集拍完了 → 续写第 \(dramaStore.project.episodeNumber + 1) 集", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .buttonStyle(YongPrimaryButtonStyle())
                }
            }
        }
    }

    private var smartEditingWorkbenchCard: some View {
        AppSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.accent)
                    Text("智能剪辑台")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()
                    Button {
                        showingNLDirectorConsoleSheet = true
                        Haptics.tap()
                    } label: {
                        WuMindCinemaPill("一句话导演台", icon: "text.bubble", tint: WuMindStudioTheme.officialCyan)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.drama.openNLDirector")
                }

                Text("基于人声波形自动裁除首尾空白废尾、对齐同/跨场景转场并开启配乐避让；一键切换剪辑风格与后期调色。")
                    .font(.system(size: 12))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                Button {
                    dramaStore.runSmartAutoCut()
                } label: {
                    HStack(spacing: 8) {
                        if dramaStore.isRunningSmartAutoCut {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.black)
                            Text("正在分析音轨波形并智能精剪…")
                        } else {
                            Image(systemName: "scissors.badge.ellipsis")
                            Text("一键智能精剪（自动裁除空白废尾 · 对齐节奏）")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 26)
                }
                .buttonStyle(YongPrimaryButtonStyle())
                .disabled(dramaStore.isRunningSmartAutoCut)
                .accessibilityIdentifier("ai.drama.smartAutoCut")

                if dramaStore.lastPreSmartCutSnapshotID != nil {
                    Button {
                        dramaStore.undoLastSmartAutoCut()
                    } label: {
                        Label("撤销本次精剪（恢复原片时长）", systemImage: "arrow.uturn.backward.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.orange)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.drama.undoSmartAutoCut")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("剪辑风格（无损切换 · ¥0 重拍费）")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(WuMindDirectorCutStyle.allCases) { style in
                                Button {
                                    dramaStore.applyDirectorCut(style)
                                } label: {
                                    WuMindCinemaPill(
                                        style.rawValue,
                                        icon: dramaStore.project.activeDirectorCutStyle == style ? "checkmark.circle.fill" : "scissors",
                                        isActive: dramaStore.project.activeDirectorCutStyle == style
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("后期调色与响度统一")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(WuMindPostGradePreset.allCases) { preset in
                                Button {
                                    dramaStore.setPostGradePreset(preset)
                                } label: {
                                    WuMindCinemaPill(
                                        preset.rawValue,
                                        icon: dramaStore.project.postGradePreset == preset ? "checkmark.circle.fill" : "camera.filters",
                                        tint: dramaStore.project.postGradePreset == preset ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.cinemaTextPrimary,
                                        isActive: dramaStore.project.postGradePreset == preset
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Storyboard premise

    private var premiseComposerCard: some View {
        AppSectionCard {
            HStack {
                Text("故事梗概")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if premiseFocused {
                    Button("收起键盘") { premiseFocused = false }
                        .font(.footnote)
                        .frame(minHeight: 44)
                }
            }

            TextField(
                "写下主角、冲突或反转结局…",
                text: $premiseInput,
                axis: .vertical
            )
            .lineLimit(2...6)
            .font(.body)
            .focused($premiseFocused)
            .padding(10)
            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("故事梗概")
            .accessibilityIdentifier("ai.video.prompt")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        showingScriptModelPicker = true
                        Haptics.tap()
                    } label: {
                        compactBadge(icon: "cpu", text: "编剧：\(dramaStore.effectiveScriptModelDisplayName(using: chatStore))")
                    }
                    .buttonStyle(.plain)
                    .tint(.primary)
                    .accessibilityIdentifier("ai.drama.premiseScriptModelPicker")

                    Menu {
                        ForEach(WuMindDramaGenre.allCases) { genre in
                            Button(genre.rawValue) { selectedGenre = genre }
                        }
                    } label: {
                        compactBadge(icon: "theatermasks", text: selectedGenre.rawValue)
                    }
                    .tint(.primary)

                    Menu {
                        Button("60 秒（标准完整集 · 推荐）") { targetDuration = 60; dramaStore.setTargetDurationSeconds(60) }
                        Button("75 秒（强剧情中集）") { targetDuration = 75; dramaStore.setTargetDurationSeconds(75) }
                        Button("90 秒（高密度反转集）") { targetDuration = 90; dramaStore.setTargetDurationSeconds(90) }
                        Button("120 秒（完整双分钟集）") { targetDuration = 120; dramaStore.setTargetDurationSeconds(120) }
                        Divider()
                        Button("36 秒（短测草稿）") { targetDuration = 36; dramaStore.setTargetDurationSeconds(36) }
                    } label: {
                        compactBadge(icon: "timer", text: targetDuration >= 60 ? "\(targetDuration)秒整集" : "\(targetDuration)秒")
                    }
                    .tint(.primary)

                    Menu {
                        ForEach(WuMindDramaResolution.allCases) { res in
                            Button {
                                dramaStore.setResolution(res)
                            } label: {
                                HStack {
                                    Text(res.label)
                                    if dramaStore.project.resolution == res { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        compactBadge(icon: "sparkles.rectangle.stack", text: dramaStore.project.resolution.shortLabel)
                    }
                    .tint(.primary)

                    Menu {
                        ForEach(WuMindDramaAspectRatio.allCases) { ratio in
                            Button {
                                dramaStore.setAspectRatio(ratio)
                            } label: {
                                HStack {
                                    Text(ratio.label)
                                    if dramaStore.project.aspectRatio == ratio { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        compactBadge(icon: "aspectratio", text: dramaStore.project.aspectRatio.shortLabel)
                    }
                    .tint(.primary)
                }
            }

            HStack(spacing: 8) {
                Button {
                    premiseFocused = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    let seed = premiseInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !seed.isEmpty else {
                        dramaStore.lastError = "请先在上方输入新的故事创意（若要优化当前剧本，请点下方「保真精修」）。"
                        Haptics.warning()
                        return
                    }
                    dramaStore.generateStoryboard(
                        premise: seed,
                        genre: selectedGenre,
                        targetDurationSeconds: targetDuration,
                        using: chatStore
                    )
                } label: {
                    HStack(spacing: 6) {
                        if dramaStore.isGeneratingStoryboard {
                            ProgressView().controlSize(.small).tint(Color.black)
                        }
                        Text("生成详细分镜脚本")
                    }
                    .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(YongPrimaryButtonStyle())
                .disabled(dramaStore.isGeneratingStoryboard || dramaStore.isRunningFullPipeline)
                .accessibilityIdentifier("ai.video.generate")

                Button {
                    premiseFocused = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    let seed = premiseInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !seed.isEmpty else {
                        dramaStore.lastError = "请先在上方输入新的故事创意再点击「一键出片」。"
                        Haptics.warning()
                        return
                    }
                    showingProductionConfirm = true
                } label: {
                    Label("一键出片", systemImage: "bolt.fill")
                        .frame(minHeight: 24)
                }
                .buttonStyle(YongSecondaryButtonStyle())
                .disabled(dramaStore.isGeneratingStoryboard || dramaStore.isBatchShooting || dramaStore.isRunningFullPipeline)
            }

            Text("单集默认 ≥60 秒四幕剧结构（含场景光影、动作节拍、口型控字与音效）；点「生成详细分镜脚本」仅写脚本不扣视频额度。")
                .font(WuMindStudioTheme.Typo.meta)
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
        }
    }

    // MARK: - Storyboard / Shoot List

    private var timelineSection: some View {
        let shots = dramaStore.project.shots
        return VStack(alignment: .leading, spacing: 10) {
            if shots.isEmpty {
                AppSectionCard {
                    Text("还没有分镜镜头，请先在「1 剧本」输入创意或导入脚本。")
                        .font(WuMindStudioTheme.Typo.body)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
            } else {
                YongDramaEditRail(beats: dramaStore.project.editBeats) { inspectingShotID = $0 }
                HStack(spacing: 8) {
                    Text("《\(WuMindShortDramaEngine.sanitizedProjectTitle(dramaStore.project.title))》· \(shots.count) 镜")
                        .font(WuMindStudioTheme.Typo.section)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(StoryboardLayoutMode.allCases) { mode in
                            let active = storyboardLayoutMode == mode
                            Button {
                                Haptics.select()
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    storyboardLayoutMode = mode
                                }
                            } label: {
                                Text(mode.rawValue)
                                    .font(.system(size: 11, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        active ? AnyShapeStyle(WuMindStudioTheme.klingLimeGradient) : AnyShapeStyle(Color.clear),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                    .overlay(Capsule().stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.6))
                }

                // Compact Pacing Heatmap Strip (green = balanced, amber = sparse/slow, red = crowded)
                HStack(spacing: 3) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { idx, shot in
                        let audit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: shot.dialogue, shotSeconds: shot.durationSeconds)
                        let barColor: Color = audit.isOverBudget ? WuMindStudioTheme.dangerRed : (audit.isUnderBudget ? WuMindStudioTheme.flagshipAmber : WuMindStudioTheme.klingLimeStart)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(barColor.opacity(shot.isRendered ? 0.92 : 0.45))
                            .frame(height: 5)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("第\(idx + 1)镜节奏\(audit.isOverBudget ? "偏长" : (audit.isUnderBudget ? "偏短" : "正常"))")
                    }
                }
                .padding(.vertical, 2)

                let pacingCounts: (under: Int, over: Int) = shots.reduce(into: (0, 0)) { acc, s in
                    guard !s.isRendered, !s.isLocked else { return }
                    let opts = WuMindShortDramaEngine.pacingFixOptions(for: s, allowedDurations: dramaStore.allowedDurations(for: s))
                    if opts.isUnderBudget { acc.0 += 1 }
                    else if opts.isOverBudget { acc.1 += 1 }
                }
                WuMindBatchPacingFixBanner(
                    underCount: pacingCounts.under,
                    overCount: pacingCounts.over,
                    isBusy: dramaStore.isBatchFixingPacing,
                    onFixLocally: { dramaStore.oneTapFixAllPacingLocally() },
                    onAIRepairAll: { dramaStore.oneTapAIRepairAllFlaggedDialogues(using: chatStore) }
                )

                // 3-step guided continuity workflow strip
                let onScreenCast = dramaStore.project.characters.filter { !WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter($0) }
                let lockedPortraits = onScreenCast.filter { ($0.referenceImageBase64?.isEmpty == false) }.count
                let totalCast = onScreenCast.count
                let lockedKeyframes = shots.filter { ($0.keyframeImageBase64?.isEmpty == false) }.count
                let isSeq = dramaStore.project.sequentialContinuityMode
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            if chatStore.channel == .managed, totalCast > 0 {
                                Button {
                                    Haptics.tap()
                                    dramaStore.generateAllMissingCharacterPortraits()
                                } label: {
                                    HStack(spacing: 4) {
                                        if dramaStore.isGeneratingAllPortraits {
                                            ProgressView().controlSize(.mini).tint(lockedPortraits == totalCast ? WuMindStudioTheme.klingLimeStart : Color.black)
                                        } else {
                                            Image(systemName: lockedPortraits == totalCast ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                        Text("① 锁全员脸 \(lockedPortraits)/\(totalCast)")
                                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    }
                                    .foregroundStyle(lockedPortraits == totalCast ? WuMindStudioTheme.klingLimeStart : Color.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        lockedPortraits == totalCast ? WuMindStudioTheme.klingTileFill : WuMindStudioTheme.klingLimeStart,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().stroke(
                                            lockedPortraits == totalCast ? WuMindStudioTheme.klingLimeStart.opacity(0.55) : Color.clear,
                                            lineWidth: 0.7
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(dramaStore.isGeneratingAllPortraits)

                                Menu {
                                    Button {
                                        dramaStore.generateAllShotKeyframesSequentially(forceRegenerateAll: false)
                                    } label: {
                                        Label("补齐未锁首帧（推荐）", systemImage: "photo.stack")
                                    }
                                    Button {
                                        dramaStore.generateAllShotKeyframesSequentially(forceRegenerateAll: true)
                                    } label: {
                                        Label("全部重绘连贯首帧", systemImage: "arrow.triangle.2.circlepath")
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if dramaStore.isGeneratingAllKeyframes {
                                            ProgressView().controlSize(.mini).tint(Color.black)
                                        } else {
                                            Image(systemName: lockedKeyframes == shots.count ? "checkmark.rectangle.stack.fill" : "photo.stack.fill")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                        Text("② 连贯锁首帧 \(lockedKeyframes)/\(shots.count) ▾")
                                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    }
                                    .foregroundStyle((lockedKeyframes < shots.count && lockedPortraits == totalCast) ? Color.black : WuMindStudioTheme.cinemaTextPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        (lockedKeyframes < shots.count && lockedPortraits == totalCast) ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.klingTileFill,
                                        in: Capsule()
                                    )
                                    .overlay(Capsule().stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                                }
                                .buttonStyle(.plain)
                                .disabled(dramaStore.isGeneratingAllKeyframes)
                            }

                            Button {
                                Haptics.select()
                                dramaStore.setSequentialContinuityMode(!isSeq)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isSeq ? "link" : "bolt.fill")
                                        .font(.system(size: 10.5, weight: .bold))
                                    Text(isSeq ? "连贯接力拍" : "并发极速拍")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(isSeq ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.flagshipAmber)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                                .overlay(
                                    Capsule().stroke(
                                        (isSeq ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.flagshipAmber).opacity(0.45),
                                        lineWidth: 0.7
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    WuMindKeyframeBatchProgressRow(isGeneratingAllKeyframes: dramaStore.isGeneratingAllKeyframes)
                }

                if storyboardLayoutMode == .list {
                    let isManaged = chatStore.channel == .managed
                    LazyVStack(spacing: 6) {
                        ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                            let resolvedModel = isManaged ? dramaStore.resolvedManagedVideoModel(for: shot) : nil
                            let shotAllowed = dramaStore.allowedDurations(for: shot)
                            let shotBadge: String = {
                                if isManaged, let resolvedModel {
                                    return resolvedModel.displayName
                                }
                                return isManaged ? "请重新选择模型" : ownDramaModelTitle(dramaStore, shot.preferredEngine)
                            }()
                            WuMindStoryboardShotCard(
                                shot: shot,
                                index: index,
                                total: shots.count,
                                isManagedChannel: isManaged,
                                modelBadge: shotBadge,
                                allowedDurations: shotAllowed,
                                isFixingPacing: dramaStore.fixingPacingShotIDs.contains(shot.id) || dramaStore.isBatchFixingPacing,
                                dramaStore: dramaStore,
                                onOpenDetail: { inspectingShotID = shot.id },
                                onOpenLipSync: { lipSyncShotTarget = shot },
                                onPickModel: { modelPickerShotID = shot.id },
                                onAIRepairDialogue: { targetSeconds, mode in
                                    dramaStore.oneTapAIRepairShotDialogue(
                                        shotID: shot.id,
                                        targetSeconds: targetSeconds,
                                        mode: mode,
                                        using: chatStore
                                    )
                                }
                            )
                            if index < shots.count - 1 {
                                let nextShot = shots[index + 1]
                                let sameScene = WuMindShortDramaEngine.isSameScene(shot, nextShot)
                                let isFlash = WuMindShortDramaEngine.isFlashbackShot(shot) != WuMindShortDramaEngine.isFlashbackShot(nextShot)
                                let resolved = WuMindShortDramaEngine.resolvedTransition(
                                    from: shot,
                                    to: nextShot,
                                    projectDefault: dramaStore.project.transitionStyle
                                )
                                let relationLabel = isFlash ? "回忆切换" : (sameScene ? "同场" : "跨场")
                                let badgeColor: Color = isFlash ? WuMindStudioTheme.flagshipAmber : (sameScene ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.officialCyan)
                                HStack(spacing: 8) {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.08))
                                        .frame(height: 0.6)
                                    Menu {
                                        Button {
                                            dramaStore.setShotTransition(shotID: shot.id, transition: nil)
                                        } label: {
                                            HStack {
                                                Text("智能场次（自动：\(WuMindShortDramaEngine.resolvedTransition(from: shot, to: nextShot, projectDefault: .smartAuto).shortBadge)）")
                                                if shot.transitionToNext == nil || shot.transitionToNext == .smartAuto {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                        Divider()
                                        ForEach(WuMindDramaTransitionStyle.allCases.filter { $0 != .smartAuto }) { style in
                                            Button {
                                                dramaStore.setShotTransition(shotID: shot.id, transition: style)
                                            } label: {
                                                HStack {
                                                    Text(style.displayName)
                                                    if shot.transitionToNext == style { Image(systemName: "checkmark") }
                                                }
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Circle()
                                                .fill(badgeColor)
                                                .frame(width: 4.5, height: 4.5)
                                            Text("\(relationLabel) · \(resolved.shortBadge) ▾")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(WuMindStudioTheme.klingComposerFill, in: Capsule())
                                        .overlay(Capsule().stroke(badgeColor.opacity(0.32), lineWidth: 0.6))
                                    }
                                    .buttonStyle(.plain)
                                    Rectangle()
                                        .fill(Color.white.opacity(0.08))
                                        .frame(height: 0.6)
                                }
                                .padding(.vertical, 1)
                            }
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                            storyboardWallTile(index: index, shot: shot, total: shots.count)
                        }
                    }
                }

                Button {
                    let newID = dramaStore.addNewShot()
                    inspectingShotID = newID
                } label: {
                    Label("添加新分镜镜头", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .foregroundStyle(WuMindStudioTheme.accent)
            }
        }
    }

    private func storyboardWallTile(index: Int, shot: WuMindDramaShot, total: Int) -> some View {
        let starredCount = shot.takes.filter(\.isStarred).count
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                inspectingShotID = shot.id
            } label: {
                ZStack(alignment: .topLeading) {
                    WuMindClipThumbnail(store: dramaStore, take: shot.activeTake) { thumb in
                        if let thumb {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 120)
                                .frame(maxWidth: .infinity)
                                .clipped()
                        } else if shot.keyframeImageBase64 != nil {
                            WuMindAsyncBase64ThumbnailView(base64: shot.keyframeImageBase64, maxPixelSize: 360) {
                                WuMindStudioTheme.klingTileFill
                                    .overlay(ProgressView().controlSize(.mini).tint(WuMindStudioTheme.cinemaTextTertiary))
                            }
                            .frame(height: 120)
                            .frame(maxWidth: .infinity)
                            .clipped()
                        } else {
                            WuMindStudioTheme.klingTileFill
                                .frame(height: 120)
                                .overlay(
                                    Image(systemName: "film")
                                        .font(.title3)
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                                )
                        }
                    }
                    HStack(spacing: 4) {
                        Text(String(format: "%02d", index + 1))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(WuMindStudioTheme.klingLimeStart, in: Capsule())
                        if starredCount > 0 {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.yellow)
                                .padding(4)
                                .background(Color.black.opacity(0.65), in: Circle())
                        }
                        Spacer()
                        if shot.takes.count > 1 {
                            Text("\(shot.takes.count)版")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }
                    }
                    .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Text(WuMindShortDramaEngine.strippedShotTitle(shot.title))
                .font(.caption.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .lineLimit(1)

            HStack(spacing: 6) {
                Text(shot.isRendered ? "已出片 · \(Int(shot.durationSeconds))s" : "待拍 · \(Int(shot.durationSeconds))s")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(shot.isRendered ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.cinemaTextSecondary)
                Spacer()
                Button {
                    if index > 0 { dramaStore.moveShot(fromIndex: index, toIndex: index - 1) }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                }
                .disabled(index == 0)
                Button {
                    if index < total - 1 { dramaStore.moveShot(fromIndex: index, toIndex: index + 1) }
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .disabled(index >= total - 1)
            }
            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            .buttonStyle(.plain)
        }
        .yongObsidianCard(cornerRadius: 14, padding: 8)
    }

    // MARK: - Finishing & Export

    private var multiTrackExportCard: some View {
        let count = dramaStore.project.shots.count
        let exportKind = WuMindShortDramaEngine.exportKind(for: dramaStore.project)
        let canExportMP4 = renderedCount > 0 && !dramaStore.isExportingMP4
        return AppSectionCard(title: "成片精修与导出") {
            HStack(spacing: 10) {
                Menu {
                    ForEach(WuMindDramaResolution.allCases) { res in
                        Button {
                            dramaStore.setResolution(res)
                        } label: {
                            HStack {
                                Text(res.label)
                                if dramaStore.project.resolution == res { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    compactBadge(icon: "sparkles.rectangle.stack", text: "导出 \(dramaStore.project.resolution.shortLabel)")
                }
                .tint(.primary)

                Menu {
                    ForEach(WuMindDramaAspectRatio.allCases) { ratio in
                        Button {
                            dramaStore.setAspectRatio(ratio)
                        } label: {
                            HStack {
                                Text(ratio.label)
                                if dramaStore.project.aspectRatio == ratio { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    compactBadge(icon: "aspectratio", text: dramaStore.project.aspectRatio.label)
                }
                .tint(.primary)

                Menu {
                    ForEach(WuMindDramaExportPreset.allCases) { preset in
                        Button {
                            dramaStore.setExportPreset(preset)
                        } label: {
                            HStack {
                                Text(preset.displayName)
                                if dramaStore.project.exportPreset == preset { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    compactBadge(icon: "film", text: dramaStore.project.exportPreset.shortLabel)
                }
                .tint(.primary)

                Spacer()
            }

            Toggle("微推镜电影感（Ken Burns）", isOn: Binding(
                get: { dramaStore.project.kenBurnsEnabled },
                set: { dramaStore.setKenBurnsEnabled($0) }
            ))
            .font(.caption.weight(.medium))

            if dramaStore.project.bgmTrackPreset != .none {
                HStack(spacing: 8) {
                    Text("BGM 音量")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { dramaStore.project.bgmVolume },
                        set: { dramaStore.setBGMVolume($0) }
                    ), in: 0.05...0.85)
                    .tint(WuMindStudioTheme.klingLimeStart)
                    Text("\(Int((dramaStore.project.bgmVolume * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                Toggle("对白开口自动闪避 BGM", isOn: Binding(
                    get: { dramaStore.project.bgmAutoDucking },
                    set: { dramaStore.setBGMAutoDucking($0) }
                ))
                .font(.caption.weight(.medium))
            }

            Picker("转场效果", selection: Binding(
                get: { dramaStore.project.transitionStyle },
                set: { dramaStore.setTransitionStyle($0) }
            )) {
                ForEach(WuMindDramaTransitionStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.menu)
            .tint(DS.Palette.accent)

            Toggle("烧录独立字幕轨", isOn: Binding(
                get: { dramaStore.project.globalSubtitlesEnabled },
                set: { dramaStore.setGlobalSubtitles($0) }
            ))

            if dramaStore.project.globalSubtitlesEnabled {
                Picker("字幕样式", selection: Binding(
                    get: { dramaStore.project.subtitleStyle },
                    set: { dramaStore.setSubtitleStyle($0) }
                )) {
                    ForEach(WuMindDramaSubtitleStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.menu)
                .tint(DS.Palette.accent)
            }

            VStack(alignment: .leading, spacing: 4) {
                Picker("声音方案", selection: Binding(
                    get: { dramaStore.project.audioMode },
                    set: { dramaStore.setAudioMode($0) }
                )) {
                    ForEach(WuMindDramaAudioMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .tint(DS.Palette.accent)

                Text(dramaStore.project.audioMode.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            if count == 0 || renderedCount == 0 {
                Text("需至少出片 1 个镜头才能合成 MP4。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Text("预计 \(String(format: "%.1f", renderedExportDuration)) 秒。导出复用已有声音，缺失或已修改的配音在本机生成。如需云端声音，请先到镜头详情配音。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                dramaStore.exportRoughCutMP4()
            } label: {
                WuMindExportProgressButtonLabel(
                    isExportingMP4: dramaStore.isExportingMP4,
                    idleTitle: exportKind.buttonTitle
                )
            }
            .buttonStyle(YongPrimaryButtonStyle())
            .disabled(!canExportMP4)
            .accessibilityIdentifier("ai.drama.exportMP4")

            Button {
                dramaStore.refreshMultiPlatformVariants(forceReset: false)
                showingMultiPlatformPublish = true
                Haptics.tap()
            } label: {
                HStack {
                    Label("分平台发布包装（抖音/小红书/B站/视频号）", systemImage: "paperplane")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.drama.multiPublish")
        }
        .tint(WuMindStudioTheme.accent)
    }

    private func exportedMP4Card(url: URL) -> some View {
        AppSectionCard(title: "已导出 \(dramaStore.project.aspectRatio.rawValue) MP4") {
            if let summary = dramaStore.lastExportSummary {
                let allIncluded = summary.includedShotCount == summary.totalShotCount
                let durationOK = WuMindShortDramaEngine.isStrictMasterDurationCompliant(
                    actualSeconds: summary.verifiedDurationSeconds,
                    targetSeconds: dramaStore.project.targetDurationSeconds
                )
                let qaSummary = WuMindShortDramaEngine.buildEpisodeQASummary(for: dramaStore.project)
                let isStrictMaster = allIncluded && durationOK && qaSummary.failedShots == 0
                let badgeText: String = {
                    if isStrictMaster {
                        return "完整成片 · \(summary.includedShotCount)/\(summary.totalShotCount) 镜"
                    }
                    if allIncluded && !durationOK {
                        return String(format: "全镜·时长偏差(%.1f/%ds)", summary.verifiedDurationSeconds, dramaStore.project.targetDurationSeconds)
                    }
                    if allIncluded && qaSummary.failedShots > 0 {
                        return "全镜·\(qaSummary.failedShots)镜质检未过"
                    }
                    return "粗剪 · \(summary.includedShotCount)/\(summary.totalShotCount) 镜"
                }()
                HStack(spacing: 8) {
                    capabilityPill(
                        icon: isStrictMaster ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        text: badgeText,
                        color: isStrictMaster ? .green : .orange
                    )
                    capabilityPill(
                        icon: "clock.fill",
                        text: String(format: "实测 %.1f 秒", summary.verifiedDurationSeconds),
                        color: .blue
                    )
                    capabilityPill(
                        icon: "sparkles.rectangle.stack",
                        text: summary.resolutionLabel,
                        color: .purple
                    )
                }
            }
            if let roughCutPlayer {
                let px = dramaStore.project.resolution.pixelSize(for: dramaStore.project.aspectRatio)
                let ratio = CGFloat(max(1, px.width)) / CGFloat(max(1, px.height))
                VideoPlayer(player: roughCutPlayer)
                    .aspectRatio(ratio, contentMode: .fit)
                    .frame(maxWidth: ratio > 1 ? 340 : 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Button {
                    saveVideoToAlbum(url: url)
                } label: {
                    HStack(spacing: 5) {
                        if isSavingToAlbum { ProgressView().controlSize(.mini).tint(Color.black) }
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                    .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(YongPrimaryButtonStyle())
                .disabled(isSavingToAlbum)

                ShareLink(item: url) {
                    Label("分享 MP4", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(YongSecondaryButtonStyle())
            }
        }
    }

    private func saveVideoToAlbum(url: URL) {
        isSavingToAlbum = true
        let ratioLabel = dramaStore.project.aspectRatio.rawValue
        Task { @MainActor in
            defer { isSavingToAlbum = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                dramaStore.lastError = "未获得相册写入权限，请在系统设置中允许访问相册。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                dramaStore.lastError = nil
                dramaStore.lastNotice = "已将 \(ratioLabel) 短剧 MP4 保存到系统相册。"
                Haptics.success()
            } catch {
                dramaStore.lastError = "保存相册失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - Helpers

    private func compactBadge(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.medium))
            .frame(minHeight: 44)
    }

    private func capabilityPill(icon: String, text: String, color: Color) -> some View {
        YongDotBadge(text: text, dotColor: color)
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .orange : .green)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(11)
        .background((isError ? Color.orange : Color.green).opacity(0.13), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func progressCard(title: String, subtitle: String, percent: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().tint(WuMindStudioTheme.officialCyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Text(subtitle).font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
                Spacer()
                Button("停止") {
                    dramaStore.cancelActiveTask()
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(.red)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.red.opacity(0.14), in: Capsule())
            }
            if let percent {
                ProgressView(value: Double(max(0, min(100, percent))), total: 100)
                    .tint(WuMindStudioTheme.officialCyan)
            }
        }
        .padding(12)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(WuMindStudioTheme.officialCyan.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Global Multi-Model Control Bar (Visible in Step 2 & Step 3)

@MainActor
private struct WuMindGlobalModelBar: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore

    private var activeModel: WuMindCatalogModel? {
        let pool = chatStore.enabledManagedVideoModels
        if let defID = dramaStore.project.defaultManagedModelID,
           let match = pool.first(where: { $0.id == defID }) {
            return match
        }
        let healthy = pool.filter {
            let lower = $0.id.lowercased()
            let probe = $0.probeStatus.lowercased()
            return probe != "failed" && probe != "auth_failed" && probe != "unavailable"
                && !lower.contains("seedance-1-0-pro-fast")
        }
        let preferred = healthy.isEmpty ? pool : healthy
        return preferred.first(where: { $0.id.lowercased().contains("seedance-1-5-pro") })
            ?? preferred.first(where: { $0.id.lowercased().contains("seedance-2-0-mini") })
            ?? preferred.first(where: { $0.id.lowercased().contains("wan3.0-video") })
            ?? preferred.first(where: { $0.id.lowercased().contains("kling-v3-omni") })
            ?? preferred.first
    }

    var body: some View {
        let models = chatStore.enabledManagedVideoModels
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("全剧视频引擎")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                Spacer()
                Text("共 \(models.count) 个已启用")
                    .font(WuMindStudioTheme.Typo.meta)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }

            if let current = activeModel {
                let activeRes = dramaStore.project.resolution.rawValue
                let economy = models.filter { $0.videoCostTier == "economy" }
                let balanced = models.filter { $0.videoCostTier == "balanced" }
                let flagship = models.filter { $0.videoCostTier == "flagship" }
                Menu {
                    if !economy.isEmpty {
                        Section("极速省钱（推荐日常）") {
                            ForEach(economy) { model in
                                Button {
                                    dramaStore.applyDefaultManagedModelToAllShots(model.id, includeRendered: false)
                                } label: {
                                    HStack {
                                        Text(dramaModelMenuLabel(model, activeRes: activeRes))
                                        if model.id == current.id { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                    if !balanced.isEmpty {
                        Section("均衡声画") {
                            ForEach(balanced) { model in
                                Button {
                                    dramaStore.applyDefaultManagedModelToAllShots(model.id, includeRendered: false)
                                } label: {
                                    HStack {
                                        Text(dramaModelMenuLabel(model, activeRes: activeRes))
                                        if model.id == current.id { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                    if !flagship.isEmpty {
                        Section("电影旗舰（高价慎选）") {
                            ForEach(flagship) { model in
                                Button {
                                    dramaStore.applyDefaultManagedModelToAllShots(model.id, includeRendered: false)
                                } label: {
                                    HStack {
                                        Text(dramaModelMenuLabel(model, activeRes: activeRes))
                                        if model.id == current.id { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(current.displayName)
                                    .font(WuMindStudioTheme.Typo.cardTitle)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                    .lineLimit(1)
                                Text(current.pricingSummary(forResolution: activeRes))
                                    .font(WuMindStudioTheme.Typo.meta)
                                    .foregroundStyle(current.videoCostTier == "flagship" ? WuMindStudioTheme.flagshipAmber : WuMindStudioTheme.cinemaTextSecondary)
                            }
                            HStack(spacing: 5) {
                                if current.supportedParams?.supportsInputReference == true {
                                    YongDotBadge(text: "锁脸图生", dotColor: WuMindStudioTheme.economyGreen)
                                }
                                if current.supportedParams?.supportsFirstLastFrame == true {
                                    YongDotBadge(text: "首尾帧", dotColor: WuMindStudioTheme.officialCyan)
                                }
                                if current.supportedParams?.supportsSubjectReference == true {
                                    YongDotBadge(text: "主体参考", dotColor: Color.white.opacity(0.7))
                                }
                                if current.supportedParams?.supportsNativeAudio == true {
                                    YongDotBadge(text: "原生音", dotColor: WuMindStudioTheme.flagshipAmber)
                                }
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }
                    .padding(11)
                    .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                }
                .tint(WuMindStudioTheme.accent)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Menu {
                            ForEach(WuMindDramaResolution.allCases) { res in
                                Button {
                                    dramaStore.setResolution(res)
                                } label: {
                                    HStack {
                                        Text(res.label)
                                        if dramaStore.project.resolution == res { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            miniCapBadge("分辨率 \(dramaStore.project.resolution.shortLabel) ▾", color: WuMindStudioTheme.cinemaTextPrimary)
                        }

                        Menu {
                            ForEach(WuMindDramaAspectRatio.allCases) { ratio in
                                Button {
                                    dramaStore.setAspectRatio(ratio)
                                } label: {
                                    HStack {
                                        Text(ratio.label)
                                        if dramaStore.project.aspectRatio == ratio { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            miniCapBadge("画幅 \(dramaStore.project.aspectRatio.shortLabel) ▾", color: WuMindStudioTheme.cinemaTextPrimary)
                        }

                        Menu {
                            ForEach([1, 2, 3, 4], id: \.self) { n in
                                Button {
                                    dramaStore.setMaxParallelShots(n)
                                } label: {
                                    HStack {
                                        Text(n == 3 ? "3 路并发（推荐极速）" : "\(n) 路并发")
                                        if dramaStore.maxParallelShots == n { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            miniCapBadge("\(dramaStore.maxParallelShots)路并发 ▾", color: WuMindStudioTheme.cinemaTextPrimary)
                        }

                        Button {
                            dramaStore.applyFastModePreset()
                        } label: {
                            YongDotBadge(text: "省钱试拍 720P", dotColor: WuMindStudioTheme.economyGreen)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Button("应用到未拍镜头") {
                        dramaStore.applyDefaultManagedModelToAllShots(current.id, includeRendered: false)
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    Button("强制应用到全剧") {
                        dramaStore.applyDefaultManagedModelToAllShots(current.id, includeRendered: true)
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                }
            }
        }
        .padding(14)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
        )
    }

    private func miniCapBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Color(red: 0.90, green: 0.90, blue: 0.92))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
            .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
    }
}

// MARK: - Tappable Visual Storyboard Shot Card

@MainActor
private struct WuMindStoryboardShotCard: View {
    let shot: WuMindDramaShot
    let index: Int
    let total: Int
    let isManagedChannel: Bool
    let modelBadge: String
    let allowedDurations: [Int]
    let isFixingPacing: Bool
    @ObservedObject var dramaStore: WuMindShortDramaStore
    let onOpenDetail: () -> Void
    let onOpenLipSync: () -> Void
    let onPickModel: () -> Void
    let onAIRepairDialogue: (_ targetSeconds: Int, _ mode: WuMindDialoguePacingRepairMode) -> Void

    private enum Retry: String, Identifiable {
        case current = "按原模型重试", suggested = "换推荐模型重试", noReference = "去掉参考图重试"
        var id: String { rawValue }
    }
    @State private var retry: Retry?

    private func executeRetry(_ action: Retry) {
        guard !shot.hasPendingVideo, dramaStore.activeShotGenerationID != shot.id else { return }
        switch action {
        case .suggested:
            dramaStore.switchShotToRecommendedModelAndRetry(shotID: shot.id)
        case .noReference:
            dramaStore.retryShotWithoutReferenceImages(shotID: shot.id)
        case .current:
            dramaStore.shootOrReshootSingleShot(
                shotID: shot.id, engine: shot.preferredEngine,
                preferredManagedModelID: shot.preferredManagedModelID,
                reshootInstruction: "", keepDialogueAndVoice: true, updatedDialogue: nil
            )
        }
    }

    var body: some View {
        let character = dramaStore.project.character(for: shot)
        let isRenderingThisShot = dramaStore.activeShotGenerationID == shot.id
        let shotError = dramaStore.shotErrorByID[shot.id]
        let effectiveRes = shot.preferredResolution ?? dramaStore.project.resolution
        let isKeyframing = dramaStore.generatingKeyframeShotID == shot.id
        let fixOpts = WuMindShortDramaEngine.pacingFixOptions(for: shot, allowedDurations: allowedDurations)
        let effectiveModelSeconds = fixOpts.effectiveSeconds
        let speechAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: shot.dialogue, shotSeconds: Double(effectiveModelSeconds))
        let appearingCast = WuMindShortDramaEngine.appearingCharacters(in: shot, project: dramaStore.project)
        let sceneGroupLabel = WuMindShortDramaEngine.normalizedSceneGroup(for: shot)
        let activeTake = shot.activeTake

        VStack(alignment: .leading, spacing: 10) {
            // Main tappable area -> opens fullscreen Shot Detail & Player Studio immediately!
            Button(action: onOpenDetail) {
                HStack(alignment: .top, spacing: 12) {
                    // Left 9:16 Visual Preview Thumbnail (82x146)
                    ZStack(alignment: .bottom) {
                        WuMindClipThumbnail(store: dramaStore, take: shot.activeTake) { thumbImage in
                            if let thumbImage {
                                Image(uiImage: thumbImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 82, height: 146)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(.white.opacity(0.92))
                                            .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
                                    }
                            } else if shot.keyframeImageBase64 != nil {
                                WuMindAsyncBase64ThumbnailView(base64: shot.keyframeImageBase64, maxPixelSize: 280) {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(WuMindStudioTheme.cinemaElevated)
                                        .overlay {
                                            ProgressView().controlSize(.mini).tint(WuMindStudioTheme.cinemaTextTertiary)
                                        }
                                }
                                .frame(width: 82, height: 146)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(WuMindStudioTheme.cinemaElevated)
                                    .frame(width: 82, height: 146)
                                    .overlay {
                                        VStack(spacing: 4) {
                                            Image(systemName: "film")
                                                .font(.title3)
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                                            Text(String(format: "%02d", index + 1))
                                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                    }
                            }
                        }

                        // Duration / Lock badge overlay
                        HStack(spacing: 3) {
                            if shot.isRendered {
                                Text(String(format: "%.1fs", shot.effectiveExportDuration))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                            } else if shot.keyframeImageBase64 != nil {
                                Text("首帧已锁")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            } else {
                                Text("待拍摄")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.cinemaTextPrimary.opacity(0.14), lineWidth: 0.5))
                        .padding(.bottom, 6)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                    )

                    // Right Shot Info
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(WuMindShortDramaEngine.formattedShotHeader(title: shot.title, index: index))
                                .font(WuMindStudioTheme.Typo.cardTitle.monospacedDigit())
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                        }

                        // Single-line compact badges (no nested horizontal ScrollView -> smoother vertical scroll & no clipped right edge)
                        HStack(spacing: 5) {
                            if let take = activeTake {
                                let audioText = take.hasDubbedAudio ? "已配音" : (take.hasNativeAudio == true ? "原生有声" : (take.hasNativeAudio == false ? "无声" : "已成片"))
                                let audioColor: Color = take.hasDubbedAudio ? WuMindStudioTheme.officialCyan : (take.hasNativeAudio == true ? WuMindStudioTheme.economyGreen : (take.hasNativeAudio == false ? WuMindStudioTheme.flagshipAmber : WuMindStudioTheme.economyGreen))
                                pillTag(audioText, color: audioColor)
                                if take.usedKeyframeAnchor && take.usedSubjectReference {
                                    pillTag("双锁", color: WuMindStudioTheme.officialCyan)
                                } else if take.usedKeyframeAnchor {
                                    pillTag("已锁首帧", color: WuMindStudioTheme.economyGreen)
                                } else if take.usedReferenceImage {
                                    pillTag("已锁脸", color: WuMindStudioTheme.economyGreen)
                                }
                                if take.usedLastFrame {
                                    pillTag("首尾帧", color: WuMindStudioTheme.officialCyan)
                                }
                            } else {
                                pillTag(sceneGroupLabel, color: WuMindStudioTheme.officialCyan)
                                if !appearingCast.isEmpty {
                                    let lockedCount = appearingCast.filter { ($0.referenceImageBase64?.isEmpty == false) }.count
                                    let allLocked = (lockedCount == appearingCast.count)
                                    let label = appearingCast.count > 1
                                        ? "\(appearingCast.count)人·\(allLocked ? "全员锁脸" : "锁脸\(lockedCount)/\(appearingCast.count)")"
                                        : "\(appearingCast[0].name)·\(allLocked ? "已锁脸" : "未定妆")"
                                    pillTag(label, color: allLocked ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                                } else if let char = character {
                                    pillTag(char.referenceImageBase64 != nil ? "\(char.name)·已锁脸" : "\(char.name)·未定妆", color: char.referenceImageBase64 != nil ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                                }
                                if shot.endKeyframeImageBase64 != nil {
                                    pillTag("尾帧", color: WuMindStudioTheme.officialCyan)
                                }
                            }
                            if let customAudio = shot.preferredAudioMode {
                                pillTag(customAudio.displayName, color: WuMindStudioTheme.officialCyan)
                            }
                            Spacer(minLength: 0)
                        }
                        .lineLimit(1)

                        Text("\(effectiveRes.shortLabel) · \(effectiveModelSeconds)s · \(shot.cameraFraming.label) · \(modelBadge)")
                            .font(WuMindStudioTheme.Typo.meta)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            .lineLimit(1)

                        Text(shot.visualPrompt)
                            .font(.system(size: 12.5))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary.opacity(0.86))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("“\(shot.dialogue)”")
                                .font(.system(size: 12))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }

                        if shot.userDidCustomTrim {
                            Text("已手动裁剪 \(String(format: "%.1f", shot.trimStartSeconds))s~\(String(format: "%.1f", shot.trimEndSeconds))s")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .accessibilityIdentifier("ai.drama.shot.\(index + 1).card")

            // Actionable yellow pacing warning & one-tap fix pills placed OUTSIDE outer Button so taps never clash with card open!
            if !shot.isRendered && (speechAudit.isOverBudget || speechAudit.isUnderBudget) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                        if speechAudit.isOverBudget {
                            Text("台词偏长（\(speechAudit.charCount)字约\(String(format: "%.1f", speechAudit.estimatedSpeechSeconds))s/\(effectiveModelSeconds)s），建议延长、拆镜或精简")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                                .lineLimit(1)
                        } else {
                            Text("台词偏短（\(speechAudit.charCount)字/\(effectiveModelSeconds)s），语速易拖慢，建议缩时长或补台词")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                                .lineLimit(1)
                        }
                    }
                    if !shot.isLocked {
                        HStack(spacing: 6) {
                            if speechAudit.isUnderBudget {
                                if let directSec = fixOpts.directDurationTarget {
                                    pacingFixPill("缩至 \(directSec)s", icon: "timer", prominent: false, disabled: isFixingPacing) {
                                        dramaStore.oneTapApplyShotDuration(shotID: shot.id, seconds: directSec)
                                    }
                                    pacingFixPill("补台词", icon: "wand.and.stars", prominent: true, isLoading: isFixingPacing, disabled: isFixingPacing) {
                                        onAIRepairDialogue(effectiveModelSeconds, .expandToFit)
                                    }
                                } else {
                                    pacingFixPill("补足台词", icon: "wand.and.stars", prominent: true, isLoading: isFixingPacing, disabled: isFixingPacing) {
                                        onAIRepairDialogue(effectiveModelSeconds, .expandToFit)
                                    }
                                    if let tightenSec = fixOpts.tightenToDurationTarget {
                                        pacingFixPill("精简至 \(tightenSec)s", icon: "scissors", prominent: false, disabled: isFixingPacing) {
                                            onAIRepairDialogue(tightenSec, .tightenToFit)
                                        }
                                    }
                                }
                            } else if speechAudit.isOverBudget {
                                if let directSec = fixOpts.directDurationTarget {
                                    pacingFixPill("延至 \(directSec)s", icon: "timer", prominent: false, disabled: isFixingPacing) {
                                        dramaStore.oneTapApplyShotDuration(shotID: shot.id, seconds: directSec)
                                    }
                                }
                                if fixOpts.canSplitShot {
                                    pacingFixPill("一键拆两镜", icon: "square.split.2x1", prominent: false, disabled: isFixingPacing) {
                                        dramaStore.splitOverBudgetDialogueShot(shotID: shot.id)
                                    }
                                }
                                pacingFixPill("精简台词", icon: "wand.and.stars", prominent: true, isLoading: isFixingPacing, disabled: isFixingPacing) {
                                    onAIRepairDialogue(effectiveModelSeconds, .tightenToFit)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(WuMindStudioTheme.flagshipAmber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.flagshipAmber.opacity(0.26), lineWidth: 0.5))
            }

            WuMindShotLiveProgressRow(shotID: shot.id) {
                dramaStore.cancelShotGeneration(shotID: shot.id)
            }

            if let shotError, !isRenderingThisShot {
                let isRealPersonError = shotError.contains("真人认证")
                    || shotError.contains("真人照片")
                    || shotError.localizedCaseInsensitiveContains("real_person")
                let isClosedError = shotError.contains("关闭")
                    || shotError.localizedCaseInsensitiveContains("closed")
                    || shotError.localizedCaseInsensitiveContains("unavailable")
                    || shotError.contains("维护")
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                        Text(shotError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.70))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        if shot.hasPendingVideo {
                            Button("查询原任务") { dramaStore.resumeAllPendingCloudJobs(only: shot.id) }
                                .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                .disabled(dramaStore.isResumingPendingJobs)
                        } else if isRealPersonError && isManagedChannel {
                            Button("改用锁脸模型重试") {
                                retry = .suggested
                            }
                            .buttonStyle(YongPrimaryButtonStyle(compact: true))
                            Button("去人脸图直出") {
                                retry = .noReference
                            }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        } else {
                            if isClosedError && isManagedChannel {
                                Button("换模型重试") {
                                    retry = .suggested
                                }
                                .buttonStyle(YongPrimaryButtonStyle(compact: true))
                            }
                            Button("重试") { retry = .current }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true, destructive: true))
                        }
                        Spacer()
                    }
                }
                .padding(10)
                .background(WuMindStudioTheme.dangerSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(WuMindStudioTheme.dangerBorder, lineWidth: 0.5))
            }

            Divider().overlay(WuMindStudioTheme.cinemaHairline)

            // Quick actions bar (lightweight Button opens shared model picker sheet instead of embedding 20+ Menu items per card!)
            HStack(spacing: 6) {
                if !shot.hasPendingVideo && !isRenderingThisShot {
                    Button(action: onPickModel) {
                        Label("换模型", systemImage: "film.stack")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                            .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }

                if shot.isRendered {
                    Button(action: onOpenLipSync) {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform.and.mic")
                            Text("对口型")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.90, green: 0.90, blue: 0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                } else if isManagedChannel {
                    Button {
                        dramaStore.regenerateShotKeyframe(shotID: shot.id)
                    } label: {
                        HStack(spacing: 4) {
                            if isKeyframing { ProgressView().controlSize(.mini).tint(WuMindStudioTheme.accent) }
                            Image(systemName: shot.keyframeImageBase64 != nil ? "photo" : "photo.badge.plus")
                            Text(shot.keyframeImageBase64 != nil ? "重绘首帧" : "锁首帧")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.90, green: 0.90, blue: 0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(isKeyframing)
                }

                Spacer(minLength: 0)

                HStack(spacing: 2) {
                    Button {
                        dramaStore.moveShot(fromIndex: index, toIndex: index - 1)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .disabled(index == 0)
                    Button {
                        dramaStore.moveShot(fromIndex: index, toIndex: index + 1)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .disabled(index == total - 1)
                }
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                Button(action: onOpenDetail) {
                    HStack(spacing: 4) {
                        if isRenderingThisShot { ProgressView().controlSize(.mini).tint(Color.black) }
                        Text(shot.isRendered ? "查看重拍" : "生成本镜")
                    }
                }
                .buttonStyle(YongPrimaryButtonStyle(compact: true))
                .accessibilityIdentifier("ai.drama.shot.\(index + 1).reshoot")
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isRenderingThisShot ? Color.white.opacity(0.45) : WuMindStudioTheme.cinemaBorder, lineWidth: isRenderingThisShot ? 1.0 : 0.5)
        )
        .alert(item: $retry) { action in
            let channel = isManagedChannel ? "内置通道" : "自有通道"
            let model = action == .suggested ? "系统推荐模型，价格可能变化" : modelBadge
            return Alert(title: Text(action.rawValue + "？"),
                         message: Text(channel + " · " + model + "。将提交新的拍摄请求，可能再次产生费用。"),
                         primaryButton: .default(Text("确认重新拍摄")) { executeRetry(action) },
                         secondaryButton: .cancel(Text("取消")))
        }
    }

    private func pillTag(_ text: String, color: Color) -> some View {
        YongDotBadge(text: text, dotColor: color)
    }

    private func pacingFixPill(
        _ title: String,
        icon: String,
        prominent: Bool,
        isLoading: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                if isLoading {
                    ProgressView().controlSize(.mini).tint(prominent ? Color.black : WuMindStudioTheme.flagshipAmber)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 9.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 10.5, weight: prominent ? .bold : .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(prominent ? Color.black : WuMindStudioTheme.flagshipAmber)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                prominent ? WuMindStudioTheme.flagshipAmber : WuMindStudioTheme.cinemaElevated,
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    prominent ? Color.clear : WuMindStudioTheme.flagshipAmber.opacity(0.42),
                    lineWidth: 0.6
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

// MARK: - Step 4 Visual NLE Filmstrip & Completeness Manifest

@MainActor
private struct WuMindMasterFilmstripView: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    let onTapShot: (UUID) -> Void
    let onShootRemaining: () -> Void

    var body: some View {
        let shots = dramaStore.project.shots
        let unrendered = shots.filter { !$0.isRendered }
        let renderedSum = WuMindShortDramaEngine.totalExportDuration(for: dramaStore.project, renderedOnly: true)
        return AppSectionCard(title: "时间线成片核对（点按任意镜预览/重剪）") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已纳入 \(shots.count - unrendered.count)/\(shots.count) 镜")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(unrendered.isEmpty ? .green : .orange)
                    Text(String(format: "总时长 %.1f 秒 · 预计已花 ¥%.2f", renderedSum, dramaStore.project.estimatedTotalCostYuan))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !unrendered.isEmpty {
                    Button("补拍剩余 \(unrendered.count) 镜") {
                        onShootRemaining()
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { idx, shot in
                        filmstripTile(idx: idx, shot: shot)
                    }
                }
            }
        }
    }

    private func filmstripTile(idx: Int, shot: WuMindDramaShot) -> some View {
        let badgeText = shot.isRendered ? String(format: "%.1fs", shot.effectiveExportDuration) : "未拍"
        let badgeColor: Color = shot.isRendered ? .black : .orange
        let borderColor: Color = shot.isRendered ? Color.green.opacity(0.5) : Color.orange.opacity(0.65)
        return Button {
            onTapShot(shot.id)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    WuMindClipThumbnail(store: dramaStore, take: shot.activeTake) { thumb in
                        if let img = thumb {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 68, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .opacity(shot.isRendered ? 1.0 : 0.45)
                        } else if shot.keyframeImageBase64 != nil {
                            WuMindAsyncBase64ThumbnailView(base64: shot.keyframeImageBase64, maxPixelSize: 300) { WuMindStudioTheme.klingTileFill }
                                .frame(width: 68, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .opacity(shot.isRendered ? 1.0 : 0.45)
                        } else {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DS.Palette.surfaceSunken)
                                .frame(width: 68, height: 112)
                                .overlay {
                                    Image(systemName: shot.isRendered ? "film" : "exclamationmark.triangle")
                                        .foregroundStyle(shot.isRendered ? Color.secondary : Color.orange)
                                }
                        }
                    }
                    Text(badgeText)
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.72), in: Capsule())
                        .padding(.bottom, 5)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1.2)
                )
                Text("第\(idx + 1)镜")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Character Fullscreen Lightbox Sheet

@MainActor
private struct WuMindCharacterLightboxSheet: View {
    let characterID: UUID
    let onEdit: (WuMindDramaCharacter) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared
    @ObservedObject private var chatStore = WuMindStore.shared
    @Environment(\.dynamicTypeSize) private var portraitTextSize
    @State private var failedImport = false
    @State private var requestedPortrait = false
    private var portraitLayout: AnyLayout {
        portraitTextSize > .large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
    }
    @State private var pickedItem: PhotosPickerItem?

    private var character: WuMindDramaCharacter? {
        dramaStore.project.characters.first(where: { $0.id == characterID })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let char = character {
                    VStack(spacing: 16) {
                        if let uiImg = WuMindCharacterVaultStore.decodeUIImage(from: char.referenceImageBase64) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 420)
                                .accessibilityLabel("\(char.name)的定妆照")
                                .privacySensitive()
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        } else {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(DS.Palette.surfaceSunken)
                                .frame(height: 280)
                                .overlay {
                                    VStack(spacing: 8) {
                                        Image(systemName: "person.crop.rectangle")
                                            .font(.largeTitle)
                                            .foregroundStyle(.secondary)
                                        Text("尚未锁定定妆照")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            portraitLayout {
                                Text(char.name).font(.title3.weight(.bold))
                                Text(char.roleSummary).font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Label(char.voicePreset.displayName, systemImage: "waveform")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.blue)
                            }
                            Text(char.appearanceTag)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))

                        Label("仅使用已获授权的照片。启用锁脸时，定妆照可能发送给视频服务商。", systemImage: "hand.raised")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        portraitLayout {
                            if chatStore.channel == .managed {
                                let generating = dramaStore.generatingCharacterIDs.contains(char.id)
                                Button {
                                    failedImport = false
                                    requestedPortrait = true
                                    dramaStore.generateCharacterPortrait(characterID: char.id)
                                } label: {
                                    HStack(spacing: 5) {
                                        if generating { ProgressView().controlSize(.mini).tint(Color.black) }
                                        Label("重绘定妆照", systemImage: "sparkles")
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 24)
                                }
                                .buttonStyle(YongPrimaryButtonStyle())
                                .disabled(generating)
                                .accessibilityHint("调用内置生图模型，可能产生费用。")
                            }

                            PhotosPicker(selection: $pickedItem, matching: .images) {
                                Label("相册替换照片", systemImage: "photo.on.rectangle")
                                    .frame(maxWidth: .infinity, minHeight: 24)
                            }
                            .buttonStyle(YongSecondaryButtonStyle())
                            .disabled(pickedItem != nil)
                        }
                        if pickedItem != nil {
                            ProgressView("正在导入照片…")
                        } else if failedImport {
                            Label("未能读取照片。请确认照片已下载，再从相册重选。", systemImage: "exclamationmark.circle")
                                .foregroundStyle(DS.Palette.danger)
                        }
                        if chatStore.channel == .managed {
                            if requestedPortrait, dramaStore.lastError != nil {
                                Text("如未生成新照片，请核对内置生图模型或从相册替换。再次重绘可能产生费用。")
                                    .font(.callout).foregroundStyle(DS.Palette.danger)
                            } else {
                                Text("重绘会调用内置生图模型，可能产生费用。").font(.footnote).foregroundStyle(.secondary)
                            }
                        }

                        Button {
                            onEdit(char)
                        } label: {
                            Label("编辑外貌描述与音色", systemImage: "pencil")
                                .frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(YongSecondaryButtonStyle())
                    }
                    .frame(maxWidth: DS.readableWidth)
                    .padding(16)
                } else {
                    AppEmptyStateCard(icon: "person.crop.circle.badge.questionmark", title: "角色不可用", message: "请关闭预览，从当前剧集重新选择角色。")
                        .padding()
                }
            }
            .background(WuMindStudioTheme.cinemaBG)
            .navigationTitle("角色定妆锁脸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickedItem) { newItem in
                guard let newItem else { return }
                failedImport = false
                requestedPortrait = false
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let b64 = Self.normalizePortrait(from: data) {
                        dramaStore.updateCharacterReferenceImage(characterID: characterID, jpegBase64: b64)
                        Haptics.success()
                    } else {
                        failedImport = true
                    }
                    pickedItem = nil
                }
            }
        }
    }

    private static func normalizePortrait(from rawData: Data) -> String? {
        guard let image = UIImage(data: rawData) else { return nil }
        let maxSide: CGFloat = 768
        let longest = max(image.size.width, image.size.height)
        let scaled: UIImage
        if longest > maxSide, longest > 0 {
            let ratio = maxSide / longest
            let sz = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
            scaled = UIGraphicsImageRenderer(size: sz).image { _ in image.draw(in: CGRect(origin: .zero, size: sz)) }
        } else {
            scaled = image
        }
        return scaled.jpegData(compressionQuality: 0.78)?.base64EncodedString()
    }
}

// MARK: - Fullscreen Shot Inspector & Kling/Jimeng Director Studio Sheet

@MainActor
struct WuMindShotReshootSheet: View {
    let shotID: UUID
    @Binding var showingAPIConfig: Bool

    var body: some View {
        WuMindShotDetailStudioSheet(initialShotID: shotID, showingAPIConfig: $showingAPIConfig)
            .presentationDragIndicator(.visible)
            .privacySensitive()
    }
}

@MainActor
struct WuMindShotDetailStudioSheet: View {
    let initialShotID: UUID
    @Binding var showingAPIConfig: Bool

    private enum StageTab: String, CaseIterable, Identifiable {
        case video = "成片播放"
        case firstFrame = "首帧锚点"
        case lastFrame = "尾帧"
        case faceCompare = "锁脸对比"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared
    @ObservedObject private var progressStore = WuMindDramaProgressStore.shared
    @ObservedObject private var chatStore = WuMindStore.shared

    @State private var currentShotID: UUID
    @State private var stageTab: StageTab = .video
    @State private var previewingTakeID: UUID?
    @State private var takePlayer: AVPlayer?
    @State private var reshootInstruction = ""
    @State private var draftVisualPrompt = ""
    @State private var draftDialogue = ""
    @State private var draftBeats: [WuMindDialogueBeat] = []
    @State private var draftCaption = ""
    @State private var showCaption = true
    @State private var captionFollowsDialogue = true
    @State private var loadedModelID = ""
    @State private var draftSceneGroup = ""
    @State private var draftBlockingNote = ""
    @State private var isRunningSingleShotQA = false
    @State private var showingRegionEditSheet = false
    @State private var draftSceneSetting = ""
    @State private var draftActionBeat = ""
    @State private var draftEmotionTone = ""
    @State private var pendingVersions = 0
    @State private var confirmingAudio = false
    @State private var draftSFXCue = ""
    @State private var showingDeleteConfirm = false
    @State private var keepDialogueAndVoice = true
    @State private var selectedEngine: WuMindDramaVideoEngine = .seedance
    @State private var selectedManagedModelID = ""
    @State private var showingDurationConfirm = false
    @State private var choosingVideoModel = false
    @State private var pickedFirstFrame: PhotosPickerItem?
    @State private var pickedLastFrame: PhotosPickerItem?
    @State private var pickedExtraRef: PhotosPickerItem?
    @State private var choosingSceneReference = false

    private static let quickPresets = [
        "换成近景，台词和声音不变",
        "推进人物眼神特写，情绪更紧绷",
        "改为冷蓝夜雨光影，运镜放慢",
        "切换低角度仰拍，增强压迫感",
    ]

    private let initialJobID: String?

    init(initialShotID: UUID, showingAPIConfig: Binding<Bool>, initialJobID: String? = nil) {
        self.initialJobID = initialJobID
        self.initialShotID = initialShotID
        self._showingAPIConfig = showingAPIConfig
        self._currentShotID = State(initialValue: initialShotID)
    }

    private var shotIndex: Int? {
        dramaStore.project.shots.firstIndex(where: { $0.id == currentShotID })
    }

    private var shot: WuMindDramaShot? {
        guard let idx = shotIndex else { return nil }
        return dramaStore.project.shots[idx]
    }

    private var selectedManagedModel: WuMindCatalogModel? {
        guard chatStore.channel == .managed else { return nil }
        if !selectedManagedModelID.isEmpty {
            return chatStore.enabledManagedVideoModels.first { $0.id == selectedManagedModelID }
        }
        guard let shot else { return nil }
        return dramaStore.resolvedManagedVideoModel(for: shot)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let shot, let idx = shotIndex {
                    let character = dramaStore.project.character(for: shot)
                    let activeManaged = selectedManagedModel
                    let liveShot: WuMindDramaShot = {
                        var copy = shot
                        copy.dialogue = draftDialogue
                        return copy
                    }()
                    let genPlan = buildPlan(for: liveShot, character: character, activeManaged: activeManaged)
                    let estCost = computeCost(for: genPlan, activeManaged: activeManaged)
                    let isWorking = dramaStore.activeShotGenerationID == shot.id || progressStore.activeShotProgressByID[shot.id] != nil
                    let isKeyframing = dramaStore.generatingKeyframeShotID == shot.id

                    Form {
                        if shot.hasPendingVideo {
                            Section("第 \(dramaStore.project.episodeNumber) 集 · 第 \(idx + 1) 镜") {
                                Button(dramaStore.isResumingPendingJobs ? "查询中…" : "只查询本镜原任务") {
                                    dramaStore.resumeAllPendingCloudJobs(only: shot.id)
                                }
                                .disabled(isWorking || dramaStore.isResumingPendingJobs)
                                .accessibilityIdentifier("wumind.drama.querySourceShot")
                                .accessibilityHint("仅查询已有任务，不会重新提交拍摄。")
                                Text(dramaStore.shotErrorByID[shot.id] ?? dramaStore.lastError ?? "不重新生成。原版保留，新版可在历史中预览。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        // 1. Hero 9:16 Stage
                        Section {
                            Picker("预览模式", selection: $stageTab) {
                                ForEach(StageTab.allCases) { tab in
                                    Text(tab.rawValue).tag(tab)
                                }
                            }
                            .studioChoiceStyle()

                            stagePreviewView(shot: shot, character: character)
                        }

                        // 2. Take Filmstrip (A/B compare)
                        if !shot.takes.isEmpty {
                            takeHistorySection(shot: shot, estimate: estCost)
                        }

                        // 3. Video Engine & Capability Check
                        Section("视频模型与参考能力") {
                            modelControl(selected: activeManaged, shot: shot)
                            Text(genPlan.durationSummary)
                                .font(.caption)
                                .foregroundStyle(genPlan.requiresUserConfirmation ? .orange : .secondary)

                            // Per-shot Duration Selector (prevents truncated dialogue & 6s limitation!)
                            let allowedDurs = chatStore.channel == .ownAPI ? dramaStore.ownSupportedDurations(for: selectedEngine) : (activeManaged?.supportedParams?.seconds ?? selectedEngine.supportedDurations)
                            let recDur = WuMindShortDramaEngine.recommendedGenerationDuration(
                                for: liveShot,
                                allowedDurations: allowedDurs,
                                autoExtendForDialogue: true
                            )
                            VStack(alignment: .leading, spacing: 5) {
                                Text("本镜目标时长（建议 \(recDur)s 防漏词）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach([5, 6, 8, 10, 12, 15], id: \.self) { sec in
                                            let active = Int(shot.durationSeconds.rounded()) == sec
                                            Button {
                                                dramaStore.updateShotDuration(shotID: shot.id, seconds: Double(sec))
                                            } label: {
                                                Text(sec == recDur ? "\(sec)s 推荐" : "\(sec)s")
                                                    .font(.caption2.weight(.bold).monospacedDigit())
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(active ? Color.white : WuMindStudioTheme.cinemaElevated, in: Capsule())
                                                    .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextPrimary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            Picker("本镜分辨率", selection: Binding<String>(
                                get: { shot.preferredResolution?.rawValue ?? "project" },
                                set: { raw in
                                    dramaStore.updateShotResolution(
                                        shotID: shot.id,
                                        resolution: raw == "project" ? nil : WuMindDramaResolution(rawValue: raw)
                                    )
                                }
                            )) {
                                Text("跟随全剧（\(dramaStore.project.resolution.shortLabel)）").tag("project")
                                ForEach(WuMindDramaResolution.allCases) { r in
                                    Text(r.label).tag(r.rawValue)
                                }
                            }

                            if let refWarn = genPlan.referenceImageWarning {
                                Text(refWarn).font(.caption2).foregroundStyle(.orange)
                            }
                        }

                        // 4. First / Last Frame Slots (Kling / Jimeng control!)
                        Section("首帧与尾帧控制") {
                            HStack(spacing: 10) {
                                if chatStore.channel == .managed {
                                    Button {
                                        dramaStore.regenerateShotKeyframe(shotID: shot.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            if isKeyframing { ProgressView().controlSize(.mini).tint(WuMindStudioTheme.accent) }
                                            Image(systemName: "sparkles")
                                            Text(shot.keyframeImageBase64 != nil ? "重绘首帧" : "生成首帧")
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 22)
                                    }
                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                    .disabled(isKeyframing)
                                }

                                PhotosPicker(selection: $pickedFirstFrame, matching: .images) {
                                    Label("上传首帧", systemImage: "photo")
                                        .frame(maxWidth: .infinity, minHeight: 22)
                                }
                                .buttonStyle(YongSecondaryButtonStyle(compact: true))
                            }

                            HStack(spacing: 10) {
                                if idx > 0 {
                                    Button {
                                        dramaStore.inheritPreviousShotLastFrameAsFirstFrame(shotID: shot.id)
                                    } label: {
                                        Label("继承上镜尾帧", systemImage: "arrow.right.to.line")
                                            .frame(maxWidth: .infinity, minHeight: 22)
                                    }
                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                }

                                PhotosPicker(selection: $pickedLastFrame, matching: .images) {
                                    Label(shot.endKeyframeImageBase64 != nil ? "更换尾帧" : "上传尾帧", systemImage: "photo.stack")
                                        .frame(maxWidth: .infinity, minHeight: 22)
                                }
                                .buttonStyle(YongSecondaryButtonStyle(compact: true))

                                if shot.endKeyframeImageBase64 != nil {
                                    Button("清除", role: .destructive) {
                                        dramaStore.updateShotEndKeyframeImage(shotID: shot.id, jpegBase64: nil)
                                    }
                                    .font(.caption)
                                }
                            }
                        }

                        // 5. Character, Framing & Camera Motion Presets
                        Section("角色绑定与运镜大师") {
                            if !dramaStore.project.characters.isEmpty {
                                Picker("出镜角色", selection: Binding(
                                    get: { shot.characterID },
                                    set: { dramaStore.updateShotCharacter(shotID: shot.id, characterID: $0) }
                                )) {
                                    Text("无固定角色 / 旁白").tag(UUID?.none)
                                    ForEach(dramaStore.project.characters) { c in
                                        Text("\(c.name)（\(c.referenceImageBase64 != nil ? "已锁脸" : "未定妆")）").tag(Optional(c.id))
                                    }
                                }
                            }

                            Picker("镜头景别", selection: Binding(
                                get: { shot.cameraFraming },
                                set: { dramaStore.updateShotFraming(shotID: shot.id, framing: $0) }
                            )) {
                                ForEach(WuMindDramaCameraFraming.allCases) { f in
                                    Text(f.label).tag(f)
                                }
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(WuMindCameraMotionPreset.allCases) { preset in
                                        let active = shot.cameraPreset == preset
                                        Button {
                                            dramaStore.updateShotCameraPreset(shotID: shot.id, preset: active ? nil : preset)
                                            Haptics.tap()
                                        } label: {
                                            Label(preset.label, systemImage: preset.iconName)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 6)
                                                .background(active ? Color.white : WuMindStudioTheme.cinemaElevated, in: Capsule())
                                                .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextPrimary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // 6. Detailed Script, Dialogue Lip-Sync Audit, Audition & Reshoot
                        Section("分镜脚本、口型台词与配音试听") {
                            let liveAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: draftDialogue, shotSeconds: shot.durationSeconds)
                            let castInShot = WuMindShortDramaEngine.appearingCharacters(in: shot, project: dramaStore.project)
                            if !castInShot.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("本镜识别出镜角色（自动全员锁脸）")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(castInShot) { c in
                                                let locked = (c.referenceImageBase64?.isEmpty == false)
                                                Text("\(c.name) · \(locked ? "已锁脸" : "待定妆")")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(locked ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.flagshipAmber)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 3.5)
                                                    .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                                                    .overlay(Capsule().stroke((locked ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.flagshipAmber).opacity(0.4), lineWidth: 0.6))
                                            }
                                        }
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("所属场次（同场镜头填一致名称，如「咖啡馆」）")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("留空将自动识别场次：\(WuMindShortDramaEngine.normalizedSceneGroup(for: shot))", text: $draftSceneGroup)
                                    .font(.caption)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("机位站位与视线调度（防切镜乱位）")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("如：皇帝居中坐龙椅俯视，太子立左前看向右侧丞相", text: $draftBlockingNote, axis: .vertical)
                                    .lineLimit(1...3)
                                    .font(.caption)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    dramaStore.toggleShotLock(shotID: shot.id)
                                } label: {
                                    Label(shot.isLocked ? "已锁定防重拍" : "锁定此镜", systemImage: shot.isLocked ? "lock.fill" : "lock.open")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(shot.isLocked ? .black : WuMindStudioTheme.cinemaTextPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(shot.isLocked ? AnyShapeStyle(WuMindStudioTheme.klingLimeGradient) : AnyShapeStyle(WuMindStudioTheme.klingTileFill), in: Capsule())
                                }
                                .buttonStyle(.plain)

                                if shot.isRendered {
                                    Button {
                                        guard !isRunningSingleShotQA else { return }
                                        isRunningSingleShotQA = true
                                        Task { @MainActor in
                                            _ = await dramaStore.runAutomatedShotQA(shotID: shot.id, includeVisionAudit: true, using: chatStore)
                                            isRunningSingleShotQA = false
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if isRunningSingleShotQA { ProgressView().controlSize(.mini) }
                                            else { Image(systemName: "waveform.and.magnifyingglass") }
                                            Text(isRunningSingleShotQA ? "质检中…" : "质检（ASR+画面）")
                                        }
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                                        .overlay(Capsule().stroke(WuMindStudioTheme.officialCyan.opacity(0.45), lineWidth: 0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isRunningSingleShotQA)
                                }

                                Button {
                                    showingRegionEditSheet = true
                                } label: {
                                    Label("框选局部改", systemImage: "viewfinder.rectangular")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(WuMindStudioTheme.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                                        .overlay(Capsule().stroke(WuMindStudioTheme.klingLimeStart.opacity(0.4), lineWidth: 0.7))
                                }
                                .buttonStyle(.plain)
                                .sheet(isPresented: $showingRegionEditSheet) {
                                    WuMindRegionEditSheet(dramaStore: dramaStore, chatStore: chatStore, shot: shot)
                                }
                                Spacer()
                            }

                            if let qa = shot.qaReport {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(qa.status == .passed ? WuMindStudioTheme.economyGreen : (qa.status == .failed ? Color.red : Color.orange))
                                            .frame(width: 7, height: 7)
                                        Text("\(qa.status.displayName) · \(qa.score) 分")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                        if let ratio = qa.dialogueMatchRatio {
                                            Text("台词匹配 \(Int((ratio * 100).rounded()))%")
                                                .font(.system(size: 10))
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                    }
                                    if let transcript = qa.transcribedDialogue, !transcript.isEmpty {
                                        Text("实说识别：\(transcript)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    }
                                    ForEach(qa.issues, id: \.self) { issue in
                                        Text("• \(issue)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.orange)
                                    }
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(WuMindStudioTheme.klingTileFill.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                            }

                            Picker("衔接下一镜转场", selection: Binding<WuMindDramaTransitionStyle>(
                                get: { shot.transitionToNext ?? .smartAuto },
                                set: { nextVal in
                                    dramaStore.setShotTransition(shotID: shot.id, transition: nextVal == .smartAuto ? nil : nextVal)
                                }
                            )) {
                                ForEach(WuMindDramaTransitionStyle.allCases) { style in
                                    Text(style.displayName).tag(style)
                                }
                            }
                            .font(.caption)
                            .pickerStyle(.menu)
                            .tint(WuMindStudioTheme.klingLimeStart)

                            VStack(alignment: .leading, spacing: 3) {
                                Text("场景与光影")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("地点 / 时间 / 天气 / 主辅光源与色温", text: $draftSceneSetting, axis: .vertical)
                                    .lineLimit(1...3)
                                    .font(.caption)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("动作与表演节拍")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("眼神 / 肢体 / 正对镜头开口", text: $draftActionBeat, axis: .vertical)
                                    .lineLimit(1...3)
                                    .font(.caption)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("电影画面提示词")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("描述镜头主体、动作和光线（建议 60～120 字）", text: $draftVisualPrompt, axis: .vertical)
                                    .lineLimit(3...8)
                                    .font(.body)
                                    .accessibilityLabel("电影画面提示词")
                                    .privacySensitive()
                                if draftVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !shot.visualPrompt.isEmpty {
                                    Text("留空时保留原画面描述。").font(.footnote).foregroundStyle(.secondary)
                                }
                            }

                            dialogueAndCaptionFields

                            if !draftDialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                let detailAllowedDurations = dramaStore.allowedDurations(for: shot)
                                let detailFixOpts = WuMindShortDramaEngine.pacingFixOptions(for: liveShot, allowedDurations: detailAllowedDurations)
                                let isFixingDetail = dramaStore.fixingPacingShotIDs.contains(shot.id)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        let auditMsg: String = {
                                            if liveAudit.isOverBudget {
                                                return "⚠ \(liveAudit.charCount)字约\(String(format: "%.1f", liveAudit.estimatedSpeechSeconds))s（超长，将自动延长/加速防漏词）"
                                            }
                                            if liveAudit.isUnderBudget {
                                                return "⚠ \(liveAudit.charCount)字/\(Int(shot.durationSeconds))s（偏短，语速易拖慢，建议缩时长或加台词）"
                                            }
                                            return "✓ \(liveAudit.charCount)字约\(String(format: "%.1f", liveAudit.estimatedSpeechSeconds))s（口型节奏刚好）"
                                        }()
                                        let auditColor: Color = (liveAudit.isOverBudget || liveAudit.isUnderBudget) ? .orange : .green
                                        Text(auditMsg)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(auditColor)
                                        Spacer()
                                        if chatStore.channel == .managed {
                                            Button {
                                                dramaStore.auditionDialogue(
                                                    text: draftDialogue,
                                                    preset: character?.voicePreset ?? .narrator,
                                                    emotionTone: draftEmotionTone,
                                                    targetID: shot.id
                                                )
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if dramaStore.auditioningTargetID == shot.id {
                                                        ProgressView().controlSize(.mini)
                                                    } else {
                                                        Image(systemName: "speaker.wave.2.fill")
                                                    }
                                                    Text(dramaStore.auditioningTargetID == shot.id ? "播放中" : "云端试听 · ¥0.02 起")
                                                }
                                                .font(.caption2.weight(.bold))
                                            }
                                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                        }
                                    }

                                    if (liveAudit.isUnderBudget || liveAudit.isOverBudget) && !shot.isLocked {
                                        HStack(spacing: 6) {
                                            if liveAudit.isUnderBudget {
                                                if let directSec = detailFixOpts.directDurationTarget {
                                                    Button("缩至 \(directSec)s") {
                                                        dramaStore.oneTapApplyShotDuration(shotID: shot.id, seconds: directSec)
                                                    }
                                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                                    .disabled(isFixingDetail)
                                                }
                                                Button {
                                                    dramaStore.oneTapAIRepairShotDialogue(
                                                        shotID: shot.id,
                                                        targetSeconds: detailFixOpts.effectiveSeconds,
                                                        mode: .expandToFit,
                                                        using: chatStore
                                                    )
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        if isFixingDetail { ProgressView().controlSize(.mini) }
                                                        Text(detailFixOpts.directDurationTarget == nil ? "补足台词" : "补台词")
                                                    }
                                                }
                                                .buttonStyle(YongPrimaryButtonStyle(compact: true))
                                                .disabled(isFixingDetail)
                                                if detailFixOpts.directDurationTarget == nil, let tightenSec = detailFixOpts.tightenToDurationTarget {
                                                    Button("精简至 \(tightenSec)s") {
                                                        dramaStore.oneTapAIRepairShotDialogue(
                                                            shotID: shot.id,
                                                            targetSeconds: tightenSec,
                                                            mode: .tightenToFit,
                                                            using: chatStore
                                                        )
                                                    }
                                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                                    .disabled(isFixingDetail)
                                                }
                                            } else if liveAudit.isOverBudget {
                                                if let directSec = detailFixOpts.directDurationTarget {
                                                    Button("延至 \(directSec)s") {
                                                        dramaStore.oneTapApplyShotDuration(shotID: shot.id, seconds: directSec)
                                                    }
                                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                                    .disabled(isFixingDetail)
                                                }
                                                if detailFixOpts.canSplitShot {
                                                    Button("一键拆两镜") {
                                                        dramaStore.splitOverBudgetDialogueShot(shotID: shot.id)
                                                    }
                                                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                                    .disabled(isFixingDetail)
                                                }
                                                Button {
                                                    dramaStore.oneTapAIRepairShotDialogue(
                                                        shotID: shot.id,
                                                        targetSeconds: detailFixOpts.effectiveSeconds,
                                                        mode: .tightenToFit,
                                                        using: chatStore
                                                    )
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        if isFixingDetail { ProgressView().controlSize(.mini) }
                                                        Text("精简台词")
                                                    }
                                                }
                                                .buttonStyle(YongPrimaryButtonStyle(compact: true))
                                                .disabled(isFixingDetail)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                    }
                                }
                                .onChange(of: shot.dialogueBeats) { updated in
                                    if updated != draftBeats { draftBeats = updated }
                                }
                                .onChange(of: shot.dialogue) { updatedLine in
                                    if draftDialogue != updatedLine {
                                        draftDialogue = updatedLine
                                    }
                                }
                            }

                            let effectiveShotAudioMode = shot.preferredAudioMode ?? dramaStore.project.audioMode
                            VStack(alignment: .leading, spacing: 4) {
                                Picker("本镜声音方案", selection: Binding<String>(
                                    get: { shot.preferredAudioMode?.rawValue ?? "project" },
                                    set: { raw in
                                        dramaStore.updateShotAudioMode(
                                            shotID: shot.id,
                                            audioMode: raw == "project" ? nil : WuMindDramaAudioMode(rawValue: raw)
                                        )
                                    }
                                )) {
                                    Text("跟随全剧（\(dramaStore.project.audioMode.displayName)）").tag("project")
                                    ForEach(WuMindDramaAudioMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode.rawValue)
                                    }
                                }
                                .font(.caption)

                                Text(effectiveShotAudioMode.summary)
                                    .font(.caption2)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            }

                            if let char = character {
                                Picker("角色音色（\(char.name)）", selection: Binding<WuMindDramaVoicePreset>(
                                    get: { char.voicePreset },
                                    set: { newVoice in
                                        dramaStore.updateCharacterVoice(characterID: char.id, voice: newVoice)
                                        Haptics.tap()
                                    }
                                )) {
                                    ForEach(WuMindDramaVoicePreset.allCases) { preset in
                                        Text(preset.displayName).tag(preset)
                                    }
                                }
                                .font(.caption)
                            } else {
                                Text("当前为旁白/无角色镜头（默认使用悬疑旁白音色，可在上方「出镜角色」指定角色切换专属音色）")
                                    .font(.caption2)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            }

                            if shot.isRendered {
                                Button {
                                    confirmingAudio = true
                                } label: {
                                    Label("更新本镜声音", systemImage: "waveform.badge.mic")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(YongSecondaryButtonStyle())
                                .disabled(isWorking)
                                .confirmationDialog("选择声音处理方式", isPresented: $confirmingAudio, titleVisibility: .visible) {
                                    if shot.activeTake?.previousSound != nil {
                                        Button("恢复上一版声音") {
                                            persistDraftEdits(for: shot.id)
                                            dramaStore.restoreShotSound(shotID: shot.id, original: false)
                                        }
                                    }
                                    if let active = shot.activeTake, let raw = active.originalVideoFilename,
                                       raw != active.videoFilename {
                                        Button("恢复视频原声") {
                                            persistDraftEdits(for: shot.id)
                                            dramaStore.restoreShotSound(shotID: shot.id, original: true)
                                        }
                                    }
                                    Button("本机配音 · 不扣费") {
                                        persistDraftEdits(for: shot.id)
                                        dramaStore.redubShotAudioOnly(shotID: shot.id)
                                    }
                                    if dramaStore.cloudAudioEnabled && chatStore.channel == .managed {
                                        Button("云端配音 · 每段 ¥0.02 起") {
                                            persistDraftEdits(for: shot.id)
                                            dramaStore.redubShotAudioOnly(shotID: shot.id, cloud: true)
                                        }
                                    }
                                    Button("取消", role: .cancel) {}
                                } message: {
                                    Text("只替换声音，保留原画面和上一版声音。恢复已有版本不扣费。")
                                }
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("情绪与语气")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("如：压抑震惊、语尾微颤", text: $draftEmotionTone)
                                    .font(.caption)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("环境音与音效")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                TextField("如：暴雨拍窗 + 心跳低音", text: $draftSFXCue)
                                    .font(.caption)
                            }

                            YongDramaContinuityPanel(shot: shot, busy: isWorking || isKeyframing) {
                                persistDraftEdits(for: shot.id)
                            }

                            Button("保存全部脚本修改（不重新出片）") {
                                persistDraftEdits(for: shot.id)
                                Haptics.success()
                            }
                            .font(.caption.weight(.bold))

                            Divider()

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Self.quickPresets, id: \.self) { preset in
                                        Button(preset) {
                                            reshootInstruction = preset
                                            if preset.contains("台词和声音不变") { keepDialogueAndVoice = true }
                                        }
                                        .buttonStyle(YongSecondaryButtonStyle(compact: true))
                                    }
                                }
                            }

                            TextField("单镜修改指令（如：换成近景，眼神更凌厉）", text: $reshootInstruction, axis: .vertical)
                                .lineLimit(2...4)

                            Toggle("保持台词和声音不变", isOn: $keepDialogueAndVoice)
                                .tint(.green)
                        }

                        // 7. Full-range Trim Control
                        Section("精确裁剪（默认完整保留全长）") {
                            let maxDur = max(1.0, shot.effectiveClipDuration)
                            HStack {
                                Text(shot.userDidCustomTrim
                                    ? String(format: "已手动裁剪：%.1fs ~ %.1fs（导出 %.1fs）", shot.trimStartSeconds, min(shot.trimEndSeconds, maxDur), shot.effectiveExportDuration)
                                    : String(format: "当前完整保留：%.1fs（未截断）", maxDur))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(shot.userDidCustomTrim ? .orange : .green)
                                Spacer()
                                if shot.userDidCustomTrim {
                                    Button("恢复完整") {
                                        dramaStore.resetShotTrimToFull(shotID: shot.id)
                                    }
                                    .font(.caption2.weight(.bold))
                                }
                            }

                            if maxDur > 1.2 {
                                HStack {
                                    Text("入点 \(String(format: "%.1fs", shot.trimStartSeconds))").font(.caption2.monospacedDigit()).frame(width: 62, alignment: .leading)
                                    Slider(
                                        value: Binding(
                                            get: { min(shot.trimStartSeconds, max(0, maxDur - 1.0)) },
                                            set: { dramaStore.updateTrim(shotID: shot.id, trimStart: $0, trimEnd: max(shot.trimEndSeconds, $0 + 1.0)) }
                                        ),
                                        in: 0...max(0.5, maxDur - 1.0),
                                        step: 0.2
                                    )
                                }
                                HStack {
                                    Text("出点 \(String(format: "%.1fs", min(shot.trimEndSeconds, maxDur)))").font(.caption2.monospacedDigit()).frame(width: 62, alignment: .leading)
                                    Slider(
                                        value: Binding(
                                            get: { shot.userDidCustomTrim ? min(shot.trimEndSeconds, maxDur) : maxDur },
                                            set: { dramaStore.updateTrim(shotID: shot.id, trimStart: shot.trimStartSeconds, trimEnd: $0) }
                                        ),
                                        in: min(maxDur, shot.trimStartSeconds + 1.0)...maxDur,
                                        step: 0.2
                                    )
                                }
                            }
                        }

                        // 8. Submit Button
                        Section {
                            let effRes = shot.preferredResolution ?? dramaStore.project.resolution
                            let effAudio = shot.preferredAudioMode ?? dramaStore.project.audioMode
                            if shot.hasPendingVideo {
                                Label("已有拍摄任务，请在顶部查询原任务。", systemImage: "clock")
                                    .foregroundStyle(.secondary)
                            } else if dramaStore.shotErrorByID[shot.id] != nil, !isWorking {
                                Text("上一轮拍摄遇到问题，请先核对任务状态和账单。再次生成会提交新任务。")
                                    .font(.callout).foregroundStyle(DS.Palette.danger)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Button {
                                persistDraftEdits(for: shot.id)
                                showingDurationConfirm = true
                            } label: {
                                HStack {
                                    Spacer()
                                    if isWorking {
                                        ProgressView().tint(WuMindStudioTheme.accent)
                                    } else {
                                        VStack(spacing: 2) {
                                            Text(shot.isRendered ? "重拍第 \(idx + 1) 镜" : "生成第 \(idx + 1) 镜")
                                                .font(.subheadline.weight(.bold))
                                            let badgeName = selectedVideoName(activeManaged)
                                            Text("\(effRes.shortLabel) · \(genPlan.generationDurationSeconds) 秒 · \(effAudio.displayName) · 预计 ¥\(String(format: "%.2f", estCost)) · \(badgeName)")
                                                .font(.caption2)
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .multilineTextAlignment(.center)
                                        }
                                    }
                                    Spacer()
                                }
                                .frame(minHeight: 44)
                            }
                            .tint(WuMindStudioTheme.accent)
                            .disabled(isWorking || videoBlocker(activeManaged) != nil)
                            .accessibilityIdentifier("ai.drama.reshoot.submit")
                            .disabled(shot.hasPendingVideo || shot.isLocked || shot.continuityIssue(in: dramaStore.project) != nil)

                            if dramaStore.project.shots.count > 1 {
                                Button("删除本镜", role: .destructive) {
                                    showingDeleteConfirm = true
                                }
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .background(WuMindStudioTheme.cinemaBG)
                    .alert("确认删除第 \(idx + 1) 镜？", isPresented: $showingDeleteConfirm) {
                        Button("取消", role: .cancel) {}
                        Button("删除", role: .destructive) {
                            dramaStore.deleteShot(shotID: shot.id)
                            dismiss()
                        }
                    } message: {
                        Text("删除后本镜及其历史版本将从时间线移除。")
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .navigationTitle(WuMindShortDramaEngine.formattedShotHeader(title: shot.title, index: idx))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .navigationBarLeading) {
                            Button {
                                navigateShot(delta: -1)
                            } label: {
                                Image(systemName: "chevron.left")
                            }
                            .disabled(idx == 0)
                            .accessibilityLabel("上一镜")

                            Button {
                                navigateShot(delta: 1)
                            } label: {
                                Image(systemName: "chevron.right")
                            }
                            .disabled(idx >= dramaStore.project.shots.count - 1)
                            .accessibilityLabel("下一镜")
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("保存") {
                                persistDraftEdits(for: shot.id)
                                dismiss()
                            }
                            .accessibilityIdentifier("ai.drama.shot.save")
                        }
                        ToolbarItemGroup(placement: .keyboard) {
                            Text("第 \(idx + 1) 镜 · 台词 \(draftDialogue.count) 字")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("完成") {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            }
                            .fontWeight(.semibold)
                        }
                    }
                    .alert(genPlan.confirmationTitle ?? "确认付费拍摄", isPresented: $showingDurationConfirm) {
                        Button("取消", role: .cancel) {}
                        Button("确认按 \(genPlan.generationDurationSeconds) 秒生成（¥\(String(format: "%.2f", estCost))）") {
                            submitCurrentShot(shot: shot)
                        }
                    } message: {
                        Text(selectedVideoName(activeManaged) + "。 " + (genPlan.confirmationMessage ?? genPlan.durationSummary) + "。费用以实际账单为准。")
                    }
                } else {
                    AppEmptyStateCard(icon: "film", title: "此镜头已不可用", message: "请返回当前剧集重新选择镜头。")
                        .padding()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                        }
                }
            }
            .onAppear {
                loadShotState()
            }
            .onChange(of: currentShotID) { _ in
                loadShotState()
            }
            .onChange(of: stageTab) { newTab in
                if newTab != .video {
                    takePlayer?.pause()
                }
            }
            .onChange(of: draftDialogue) { newVal in
                if let s = shot,
                   newVal.trimmingCharacters(in: .whitespacesAndNewlines) != s.dialogue.trimmingCharacters(in: .whitespacesAndNewlines) {
                    keepDialogueAndVoice = false
                }
            }
            .onChange(of: shot?.hasPendingVideo) { pending in
                guard pending == false, let take = shot?.takes.last, take.revisionNote == "恢复原任务" else { return }
                stageTab = .video
                previewingTakeID = take.id
                loadTakePreview(take)
            }
            .onChange(of: shot?.activeTake?.videoFilename) { _ in
                if let active = shot?.activeTake, previewingTakeID == nil || previewingTakeID == active.id {
                    loadTakePreview(active)
                }
            }
            .onChange(of: pickedFirstFrame) { newItem in
                handleImagePick(newItem) { b64 in
                    dramaStore.updateShotKeyframeImage(shotID: currentShotID, jpegBase64: b64)
                    pickedFirstFrame = nil
                }
            }
            .onChange(of: pickedLastFrame) { newItem in
                handleImagePick(newItem) { b64 in
                    dramaStore.updateShotEndKeyframeImage(shotID: currentShotID, jpegBase64: b64)
                    pickedLastFrame = nil
                }
            }
            .sheet(isPresented: $choosingSceneReference) {
                WuMindSceneReferencePicker { data, _ in
                    dramaStore.addExtraReferenceImage(base64: data.base64EncodedString(), for: currentShotID)
                }
            }
            .onChange(of: pickedExtraRef) { newItem in
                handleImagePick(newItem) { b64 in
                    dramaStore.addExtraReferenceImage(base64: b64, for: currentShotID)
                    pickedExtraRef = nil
                }
            }
            .onDisappear {
                takePlayer?.pause()
            }
        }
    }

    @ViewBuilder
    private func stagePreviewView(shot: WuMindDramaShot, character: WuMindDramaCharacter?) -> some View {
        switch stageTab {
        case .video:
            if let takePlayer {
                let px = dramaStore.project.resolution.pixelSize(for: dramaStore.project.aspectRatio)
                let ratio = CGFloat(max(1, px.width)) / CGFloat(max(1, px.height))
                VideoPlayer(player: takePlayer)
                    .aspectRatio(ratio, contentMode: .fit)
                    .frame(maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(maxWidth: .infinity)
            } else if let img = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64) {
                VStack(spacing: 6) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("本镜尚未生成视频，当前显示已锁定的首帧锚点图")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("本镜尚未生成视频或首帧图，点击下方按钮立即拍摄。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
            }

        case .firstFrame:
            imageSlotView(base64: shot.keyframeImageBase64, emptyText: "尚未生成或上传首帧图")

        case .lastFrame:
            imageSlotView(base64: shot.endKeyframeImageBase64, emptyText: "未设置尾帧（可选，用于精确首尾帧过渡）")

        case .faceCompare:
            HStack(spacing: 12) {
                VStack(spacing: 4) {
                    Text("锁定定妆照").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    imageSlotView(base64: character?.referenceImageBase64, emptyText: "无定妆照", maxHeight: 220)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 4) {
                    Text("成片抽帧画面").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    WuMindClipThumbnail(store: dramaStore, take: shot.activeTake) { thumb in
                        if let thumb {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            imageSlotView(base64: shot.keyframeImageBase64, emptyText: "尚未出片", maxHeight: 220)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func imageSlotView(base64: String?, emptyText: String, maxHeight: CGFloat = 280) -> some View {
        if let img = WuMindCharacterVaultStore.decodeUIImage(from: base64) {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: .infinity)
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DS.Palette.surfaceSunken)
                .frame(height: min(maxHeight, 160))
                .overlay {
                    Text(emptyText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(10)
                }
        }
    }

    private func takeHistorySection(shot: WuMindDramaShot, estimate: Double) -> some View {
        Group {
            Section("首尾帧衔接与多主体要素（最多 4 张）") {
                Button { choosingSceneReference = true } label: {
                    Label("从 3D 视角添加参考图", systemImage: "cube")
                }
                .disabled(shot.extraReferenceImagesBase64.count >= 4)
                .accessibilityIdentifier("wumind.shot.reference3d")
                HStack(spacing: 8) {
                    Button {
                        dramaStore.swapFirstAndLastFrame(for: shot.id)
                    } label: {
                        Label("互换首尾帧", systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                    .disabled(shot.keyframeImageBase64 == nil && shot.endKeyframeImageBase64 == nil)

                    Button {
                        dramaStore.inheritPreviousShotLastFrame(for: shot.id)
                    } label: {
                        Label("继承上镜尾帧", systemImage: "arrow.uturn.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                    .disabled((shotIndex ?? 0) == 0)

                    Spacer()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(shot.extraReferenceImagesBase64.enumerated()), id: \.offset) { idx, raw in
                            ZStack(alignment: .topTrailing) {
                                if let img = WuMindCharacterVaultStore.decodeUIImage(from: raw) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 54, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(WuMindStudioTheme.klingTileFill)
                                        .frame(width: 54, height: 54)
                                }
                                Button {
                                    dramaStore.removeExtraReferenceImage(at: idx, for: shot.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 17, height: 17)
                                        .background(Color.black.opacity(0.8), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -4)
                            }
                        }

                        if shot.extraReferenceImagesBase64.count < 4 {
                            PhotosPicker(selection: $pickedExtraRef, matching: .images) {
                                VStack(spacing: 2) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("要素\(shot.extraReferenceImagesBase64.count)/4")
                                        .font(.system(size: 9.5, weight: .medium))
                                }
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                .frame(width: 54, height: 54)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section {
                HStack(spacing: 8) {
                    Menu {
                        Button("生成 2 版") {
                            pendingVersions = 2
                        }
                        Button("生成 4 版") {
                            pendingVersions = 4
                        }
                    } label: {
                        Label("多版本", systemImage: "square.stack.3d.up.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                    }
                    .tint(WuMindStudioTheme.accent)
                    .disabled(shot.hasPendingVideo || dramaStore.activeShotProgressByID[shot.id] != nil || videoBlocker(selectedManagedModel) != nil)
                    .confirmationDialog("依次生成 \(pendingVersions) 版", isPresented: Binding(
                        get: { pendingVersions > 0 }, set: { if !$0 { pendingVersions = 0 } }
                    ), titleVisibility: .visible) {
                        let count = pendingVersions
                        Button("确认生成 \(count) 版") {
                            guard videoBlocker(selectedManagedModel) == nil else { return }
                            persistDraftEdits(for: shot.id)
                            dramaStore.shootBatchTakes(shotID: shot.id, count: count)
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text(selectedVideoName(selectedManagedModel) + " · " + String(format: "仅视频预计 ¥%.2f，准备图片和云端音频另计。失败或待确认时暂停后续版本。", estimate * Double(pendingVersions)))
                    }


                    Button("清理未标星") {
                        dramaStore.pruneUnstarredTakes(shotID: shot.id)
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                    .disabled(shot.takes.count <= 1)

                    Spacer()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shot.takes) { take in
                            let isActive = shot.activeTake?.id == take.id
                            let isPreviewing = (previewingTakeID ?? shot.activeTake?.id) == take.id
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text("V\(take.takeNumber)").font(.subheadline.weight(.bold))
                                    if isActive { tagPill("采用中", color: .green) }
                                    Spacer(minLength: 2)
                                    Button {
                                        dramaStore.toggleStarTake(shotID: shot.id, takeID: take.id)
                                    } label: {
                                        Image(systemName: take.isStarred ? "star.fill" : "star")
                                            .font(.caption)
                                            .foregroundStyle(take.isStarred ? Color.yellow : WuMindStudioTheme.cinemaTextTertiary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text("\(take.modelID)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(String(format: "%.1fs · %@", take.durationSeconds, take.hasDubbedAudio ? "已配音" : (take.hasNativeAudio == true ? "原生有声" : (take.hasNativeAudio == false ? "无声" : "已成片"))))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(WuMindStudioTheme.officialCyan)
                            }
                            .padding(9)
                            .frame(width: 164, alignment: .leading)
                            .background(isPreviewing ? WuMindStudioTheme.klingLimeStart.opacity(0.14) : WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(isPreviewing ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.klingRimBorder, lineWidth: isPreviewing ? 1.5 : 0.7)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                previewingTakeID = take.id
                                stageTab = .video
                                loadTakePreview(take)
                            }
                        }
                    }
                }

                if let chosenID = previewingTakeID, chosenID != shot.activeTake?.id,
                   let chosen = shot.takes.first(where: { $0.id == chosenID }) {
                    Button("时间线改用版本 V\(chosen.takeNumber)") {
                        dramaStore.switchActiveTake(shotID: shot.id, takeID: chosen.id)
                    }
                    .font(.caption.weight(.bold))
                    .tint(WuMindStudioTheme.klingLimeStart)
                }
            } header: {
                Text("历史版本与抽卡对比（点 ★ 标星留存）")
            }
        }
    }

    @ViewBuilder
    private var dialogueAndCaptionFields: some View {
        if draftBeats.count > 1 {
            ForEach($draftBeats) { $beat in
                TextField(beat.speakerName.isEmpty ? "分句台词" : beat.speakerName, text: $beat.text, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.body)
            }
            .onChange(of: draftBeats) { beats in
                let current = shot?.dialogueBeats ?? []
                guard beats != current else { return }
                draftDialogue = beats.map(\.text).joined(separator: "\n")
            }
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("角色口型台词").font(.subheadline.weight(.medium))
                TextField("角色台词（可留空）", text: $draftDialogue, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.body)
                    .accessibilityIdentifier("ai.drama.dialogue.text")
            }
        }
        // Keep the switches in separate Form rows. Tapping one must not toggle its neighbour.
        Toggle("本镜显示字幕", isOn: $showCaption)
            .accessibilityIdentifier("ai.drama.caption.visible")
        Toggle("字幕跟随台词", isOn: $captionFollowsDialogue)
            .accessibilityIdentifier("ai.drama.caption.follow")
        if !captionFollowsDialogue {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("独立字幕").font(.subheadline.weight(.medium))
                TextField("输入字幕", text: $draftCaption, axis: .vertical)
                    .lineLimit(1...6)
                    .font(.body)
                    .accessibilityLabel("独立字幕")
                    .accessibilityIdentifier("ai.drama.caption.text")
            }
        }
    }

    private func persistDraftEdits(for shotID: UUID) {
        guard var edited = dramaStore.project.shots.first(where: { $0.id == shotID }) else { return }
        let prompt = draftVisualPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty { edited.visualPrompt = prompt }
        if draftBeats.count > 1 && edited.dialogueBeats.map(\.id) == draftBeats.map(\.id) {
            edited.dialogueBeats = draftBeats
        }
        edited.subtitleEnabled = showCaption
        edited.editText(dialogue: draftDialogue, caption: draftCaption, followsDialogue: captionFollowsDialogue)
        edited.preferredEngine = selectedEngine
        if chatStore.channel == .managed && selectedManagedModelID != loadedModelID {
            edited.preferredManagedModelID = selectedManagedModelID.isEmpty ? nil : selectedManagedModelID
            loadedModelID = selectedManagedModelID
        }
        edited.sceneSetting = draftSceneSetting.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.actionBeat = draftActionBeat.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.emotionTone = draftEmotionTone.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.sfxCue = draftSFXCue.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.sceneGroup = draftSceneGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.cameraBlockingNote = draftBlockingNote.trimmingCharacters(in: .whitespacesAndNewlines)
        dramaStore.applyDraft(edited)
    }

    private func navigateShot(delta: Int) {
        let shots = dramaStore.project.shots
        guard let idx = shotIndex else { return }
        let next = idx + delta
        guard shots.indices.contains(next) else { return }
        persistDraftEdits(for: currentShotID)
        takePlayer?.pause()
        currentShotID = shots[next].id
    }

    private func loadShotState() {
        guard let shot else { return }
        selectedEngine = shot.preferredEngine
        let saved = [shot.preferredManagedModelID, dramaStore.project.defaultManagedModelID]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        selectedManagedModelID = saved ?? dramaStore.resolvedManagedVideoModel(for: shot)?.id ?? ""
        loadedModelID = selectedManagedModelID
        draftVisualPrompt = shot.visualPrompt
        draftDialogue = shot.dialogue
        draftBeats = shot.dialogueBeats
        draftCaption = shot.subtitleText
        showCaption = shot.subtitleEnabled
        captionFollowsDialogue = shot.followsDialogue
        draftSceneGroup = shot.sceneGroup
        draftBlockingNote = shot.cameraBlockingNote
        draftSceneSetting = shot.sceneSetting
        draftActionBeat = shot.actionBeat
        draftEmotionTone = shot.emotionTone
        draftSFXCue = shot.sfxCue
        reshootInstruction = ""
        keepDialogueAndVoice = true
        let original = currentShotID == initialShotID ? initialJobID.flatMap { job in
            shot.takes.first { !$0.videoFilename.isEmpty && $0.gatewayJobID == job }
        } : nil
        if let active = original ?? shot.activeTake {
            previewingTakeID = active.id
            stageTab = .video
            loadTakePreview(active)
        } else {
            previewingTakeID = nil
            takePlayer = nil
            stageTab = shot.keyframeImageBase64 != nil ? .firstFrame : .video
        }
    }

    private func loadTakePreview(_ take: WuMindShotTake) {
        takePlayer?.pause()
        if let url = dramaStore.mediaURL(for: take) {
            WuMindShortDramaAudioSession.activatePlayback()
            takePlayer = AVPlayer(url: url)
        } else {
            takePlayer = nil
        }
    }

    private func buildPlan(for shot: WuMindDramaShot, character: WuMindDramaCharacter?, activeManaged: WuMindCatalogModel?) -> WuMindDramaShotGenerationPlan {
        if let activeManaged {
            let hasRef = (character?.referenceImageBase64?.isEmpty == false) || (shot.keyframeImageBase64?.isEmpty == false)
            let customPerSec = (activeManaged.pricingMode == "per_second" && activeManaged.unitPriceYuan > 0) ? activeManaged.unitPriceYuan : nil
            let customSupportsRef = activeManaged.supportedParams?.supportsInputReference ?? activeManaged.supportsReferenceImage
            let allowed = activeManaged.supportedParams?.seconds ?? selectedEngine.supportedDurations
            let targetSec = WuMindShortDramaEngine.recommendedGenerationDuration(
                for: shot,
                allowedDurations: allowed,
                autoExtendForDialogue: !shot.userDidCustomTrim
            )
            return selectedEngine.generationPlan(
                timelineSeconds: Double(targetSec),
                aspectRatio: dramaStore.project.aspectRatio.aiVideoAspectRatio,
                hasReferenceImage: hasRef,
                customSupportedDurations: activeManaged.supportedParams?.seconds,
                customUnitPricePerSecondYuan: customPerSec,
                customSupportsReferenceImage: customSupportsRef
            )
        }
        return dramaStore.generationPlan(for: shot, engine: selectedEngine)
    }

    private func computeCost(for plan: WuMindDramaShotGenerationPlan, activeManaged: WuMindCatalogModel?) -> Double {
        if let activeManaged {
            let effRes = shot?.preferredResolution ?? dramaStore.project.resolution
            let tiered = activeManaged.estimatedVideoCostYuan(
                seconds: plan.generationDurationSeconds,
                resolution: effRes.rawValue
            )
            if tiered > 0 { return tiered }
        }
        return plan.estimatedCostYuan
    }

    private func selectedVideoName(_ managed: WuMindCatalogModel?) -> String {
        if chatStore.channel == .managed { return "内置 · " + (managed?.displayName ?? "请选择模型") }
        return "自有 · " + ownDramaModelTitle(dramaStore, selectedEngine)
    }

    private func videoBlocker(_ managed: WuMindCatalogModel?) -> String? {
        if chatStore.channel == .managed {
            return managed == nil ? "内置模型不可用，请重新选择或刷新目录。" : nil
        }
        return dramaStore.ownUnavailableReason(for: selectedEngine)
    }

    @ViewBuilder
    private func modelControl(selected: WuMindCatalogModel?, shot: WuMindDramaShot) -> some View {
        Button { choosingVideoModel = true } label: {
            HStack(spacing: 8) {
                Text(selectedVideoName(selected)).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
            }.frame(minHeight: 44)
        }
        .disabled(shot.hasPendingVideo || dramaStore.activeShotGenerationID == shot.id)
        .accessibilityIdentifier("ai.drama.reshoot.enginePicker")
        .sheet(isPresented: $choosingVideoModel) {
            WuMindShotModelPickerSheet(
                shotTitle: "当前分镜", activeResolution: (shot.preferredResolution ?? dramaStore.project.resolution).rawValue,
                selectedModelID: selectedManagedModelID, initialEngine: selectedEngine, projectScope: false,
                onManaged: { selectedManagedModelID = $0 }, onOwn: { selectedEngine = $0 }
            )
        }
        if let reason = videoBlocker(selected) {
            Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.orange).font(.footnote)
        } else if let model = selected {
            let params = model.supportedParams
            let features: [String] = [
                (params?.supportsInputReference ?? model.supportsReferenceImage ?? false) ? "参考图" : nil,
                params?.supportsFirstLastFrame == true ? "首尾帧" : nil,
                params?.supportsSubjectReference == true ? "主体参考" : nil,
                params?.supportsNativeAudio == true ? "原生音" : nil
            ].compactMap { $0 }
            if !features.isEmpty { Text(features.joined(separator: " · ")).font(.footnote) }
        } else {
            Text(dramaStore.ownSupportsReference(for: selectedEngine) ? "支持参考图" : "当前自有模型不支持参考图")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func submitCurrentShot(shot: WuMindDramaShot) {
        if let reason = videoBlocker(selectedManagedModel) {
            dramaStore.lastError = reason
            return
        }
        let modelOverride = (chatStore.channel == .managed && !selectedManagedModelID.isEmpty) ? selectedManagedModelID : nil
        persistDraftEdits(for: shot.id)
        guard let current = dramaStore.project.shots.first(where: { $0.id == shot.id }),
              !current.isLocked, !current.hasPendingVideo, current.continuityIssue(in: dramaStore.project) == nil else {
            dramaStore.lastError = "请先检查本镜的锁定、定妆和任务状态。"
            return
        }
        dramaStore.shootOrReshootSingleShot(
            shotID: shot.id,
            engine: selectedEngine,
            preferredManagedModelID: modelOverride,
            reshootInstruction: reshootInstruction,
            keepDialogueAndVoice: keepDialogueAndVoice,
            updatedDialogue: keepDialogueAndVoice ? nil : draftDialogue
        )
        dismiss()
    }

    private func handleImagePick(_ item: PhotosPickerItem?, onDone: @escaping (String) -> Void) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                let maxSide: CGFloat = 768
                let longest = max(image.size.width, image.size.height)
                let scaled: UIImage
                if longest > maxSide, longest > 0 {
                    let ratio = maxSide / longest
                    let sz = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
                    scaled = UIGraphicsImageRenderer(size: sz).image { _ in image.draw(in: CGRect(origin: .zero, size: sz)) }
                } else {
                    scaled = image
                }
                if let b64 = scaled.jpegData(compressionQuality: 0.78)?.base64EncodedString() {
                    onDone(b64)
                    Haptics.success()
                }
            }
        }
    }

    private func tagPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - Official Short-Drama Video API Credentials Sheet (Seedance / Kling / Grok / Sora / Veo)

@MainActor
struct WuMindShortDramaAPISheet: View {
    private let focusedEngine: WuMindDramaVideoEngine?
    private let singleClip: Bool

    init(focusedEngine: WuMindDramaVideoEngine? = nil, singleClip: Bool = false) {
        self.focusedEngine = focusedEngine
        self.singleClip = singleClip
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared

    @ObservedObject private var chat = WuMindStore.shared
    @State private var arkKeyInput = ""
    @State private var klingAPIKeyInput = ""
    @State private var klingAKInput = ""
    @State private var klingSKInput = ""
    @State private var editingPair = false
    @State private var showingRelay = false
    @State private var confirmOfficial = false
    @State private var confirmCustom = false
    @State private var removeCredential: Credential?
    private enum Credential: String, Identifiable {
        case ark = "方舟 Key", single = "可灵 API Key", pair = "可灵 AK 和 SK"
        var id: String { rawValue }
    }

    @State private var configuringProvider: AIProvider?
    @State private var savedBanner: String?
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "shield.lefthalf.filled")
                            .foregroundStyle(.orange)
                        Text(chat.channel == .managed
                             ? "当前为内置通道。保存自有凭据后，请在视频模型中切换通道。"
                             : "当前为自有通道。更换凭据将影响此设备后续请求，费用由服务商结算。")
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let savedBanner {
                    Section {
                        Label(savedBanner, systemImage: saveFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(saveFailed ? Color.red : Color.green)
                    }
                }

                if focusedEngine == nil || focusedEngine == .seedance {
                    Section("火山方舟 · 即梦 Seedance") {
                        SecureField("Ark API Key（火山方舟控制台获取）", text: $arkKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        DisclosureGroup("高级设置") {
                            TextField("模型或接入点 ID（如 doubao-seedance-1-0-pro-250528 / ep-...）", text: $dramaStore.arkModelID)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            TextField("自定义 HTTPS 地址（留空默认 ark.cn-beijing.volces.com）", text: $dramaStore.arkBaseURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }

                        HStack {
                            Button("保存方舟凭据") {
                                let value = trimmed(arkKeyInput)
                                guard !value.isEmpty else { return }
                                saveFailed = !Keychain.setVolcengineArkAPIKey(value)
                                guard !saveFailed else {
                                    savedBanner = "方舟凭据未保存，请解锁设备后重试。"
                                    return
                                }
                                arkKeyInput = ""
                                savedBanner = "方舟 Key 已保存，未切换通道。"
                                dramaStore.objectWillChange.send()
                                Haptics.success()
                            }
                            .disabled(trimmed(arkKeyInput).isEmpty)
                            .buttonStyle(.borderless)
                            Spacer()
                            if Keychain.volcengineArkAPIKey != nil {
                                Button("移除方舟 Key", role: .destructive) { removeCredential = .ark }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if focusedEngine == nil || focusedEngine == .kling {
                    Section {
                        Text(klingStatus).font(.callout)
                            .onAppear { editingPair = dramaStore.usesKlingPair }
                        if hasSingle && hasPair {
                            Button(dramaStore.usesKlingPair ? "切换至已保存的单 Key" : "切换至已保存的 AK + SK") {
                                editingPair = !dramaStore.usesKlingPair
                                dramaStore.chooseKlingCredentials(pair: editingPair)
                                savedBanner = nil
                            }
                            .disabled(routingBusy || hasKlingDraft)
                        }
                        if let savedBanner, saveFailed {
                            Label(savedBanner, systemImage: "exclamationmark.circle")
                                .font(.footnote).foregroundStyle(.red)
                        }
                        Picker("官方凭据类型", selection: $editingPair) {
                            Text("单 API Key").tag(false)
                            Text("AK + SK").tag(true)
                        }.adaptiveChoiceStyle()
                        if editingPair {
                            SecureField("AccessKey (AK)", text: $klingAKInput)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            SecureField("SecretKey (SK)", text: $klingSKInput)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        } else {
                            SecureField("可灵官方 API Key", text: $klingAPIKeyInput)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        Button(editingPair ? "保存可灵 AK + SK" : "保存可灵 API Key") { saveKling() }
                            .disabled(!canSaveKling)
                            .accessibilityIdentifier("ai.drama.kling.save")
                        if Keychain.hasKlingOfficialCredentials {
                            Button("使用已保存的可灵官方凭据") { confirmOfficial = true }
                                .disabled(hasKlingDraft || routingBusy)
                                .accessibilityIdentifier("ai.drama.kling.activate")
                            if hasKlingDraft {
                                Text("请先保存输入内容，或清空输入框以使用原凭据。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if !routingBusy && editingPair && hasPair {
                            Button("移除已存 AK + SK", role: .destructive) { removeCredential = .pair }
                        } else if !routingBusy && !editingPair && hasSingle {
                            Button("移除已存单 Key", role: .destructive) { removeCredential = .single }
                        }
                    } header: {
                        Text("可灵官方 · 凭据")
                    } footer: {
                        Text("两套凭据分开保存。新保存的一套用于后续可灵官方请求。不会自动切换计费通道。")
                    }

                    Section("可灵官方 · 后续拍摄参数") {
                        Picker("可灵模型", selection: $dramaStore.klingModelName) {
                            ForEach(KlingOfficialVideoClient.modelIDs, id: \.self) { id in
                                Text(id).tag(id)
                            }
                            if !KlingOfficialVideoClient.modelIDs.contains(dramaStore.klingModelName) {
                                Text("自定义 · " + dramaStore.klingModelName).tag(dramaStore.klingModelName)
                            }
                        }

                        Picker("画质档位", selection: $dramaStore.klingMode) {
                            Text("标准 std（成本更低）").tag("std")
                            Text("高品质 pro").tag("pro")
                        }

                        DisclosureGroup("高级设置（模型与区域）") {
                            TextField("自定义模型名（支持任意新模型 ID）", text: $dramaStore.klingModelName)
                                .font(.footnote.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            AppActionRow {
                                klingRegionButton("国内北京区", url: "https://api-beijing.klingai.com")
                                klingRegionButton("国际新加坡", url: "https://api-singapore.klingai.com")
                                klingRegionButton("通用默认", url: "https://api.klingai.com")
                            }
                            TextField("自定义 HTTPS 地址（留空默认 api-beijing.klingai.com）", text: $dramaStore.klingBaseURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            if !KlingOfficialVideoClient.isOfficialEndpoint(dramaStore.klingBaseURL),
                               WuMindOwnKlingReceipt.endpoint(dramaStore.klingBaseURL) != nil,
                               !AIProviderToolHTTP.isOpenAICompatibleRelay(dramaStore.klingBaseURL) {
                                Button("确认自定义地址", role: .destructive) { confirmCustom = true }
                                    .disabled(routingBusy || hasKlingDraft || !Keychain.hasKlingOfficialCredentials)
                            }
                            Text("请使用官方区域地址。AIHubMix 中转请单独配置。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                    }
                }
                if focusedEngine == nil {
                    Section {
                        Button("配置 AIHubMix 中转 Key") { showingRelay = true }
                    } header: {
                        Text("第三方中转")
                    } footer: {
                        Text("中转 Key 不填入官方凭据。返回「视频模型」，选择自有通道和标有 AIHubMix 的模型。")
                    }

                    Section("其他服务商") {
                        providerRow(title: "Grok Imagine Video (xAI)", provider: .grok)
                        providerRow(title: "OpenAI 兼容服务配置", provider: .openAI)
                        providerRow(title: "Google Veo 3 (Gemini)", provider: .gemini)
                    }
                }
            }
            .appList()
            .studioEditorKeyboard()
            .navigationTitle(focusedEngine.map { $0.shortBadge + " · 官方接口" } ?? "短剧官方视频接口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showingRelay) {
                AIHubMixConnectionSheet { dramaStore.objectWillChange.send() }
            }
            .alert("信任这个自定义地址？", isPresented: $confirmCustom) {
                Button("取消", role: .cancel) {}
                Button("确认授权", role: .destructive) { dramaStore.approveCustomKlingEndpoint() }
            } message: {
                Text("后续可灵官方请求会向此地址发送身份凭据。仅在确认由你管理或信任时继续。\n" + dramaStore.klingBaseURL)
            }
            .alert("使用可灵官方拍摄？", isPresented: $confirmOfficial) {
                Button("取消", role: .cancel) {}
                Button(singleClip ? "用于单镜头" : "切到自有并应用到未拍镜头") { useOfficial() }
            } message: {
                if singleClip {
                    Text("单镜头使用 " + dramaStore.klingModelName + "。费用由可灵结算，不会立即拍摄。")
                } else {
                    Text("WuMind 的对话和编剧也将切到自有通道。当前账号的可灵后续拍摄将使用官方 " + dramaStore.klingModelName + "，由服务商计费。不会立即拍摄。")
                }
            }
            .alert(item: $removeCredential) { entry in
                Alert(title: Text("移除" + entry.rawValue + "？"),
                      message: Text("此操作会删除本机该组凭据。待查询任务可能需要恢复原凭据。"),
                      primaryButton: .destructive(Text("确认移除")) { remove(entry) },
                      secondaryButton: .cancel(Text("取消")))
            }
            .sheet(item: $configuringProvider) { provider in
                ProviderKeyView(provider: provider) { _ in }
            }
        }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasSingle: Bool { Keychain.klingAPIKey != nil }
    private var hasPair: Bool { Keychain.klingAccessKey != nil && Keychain.klingSecretKey != nil }
    private var routingBusy: Bool {
        dramaStore.isBatchShooting || dramaStore.isRunningFullPipeline || dramaStore.activeShotGenerationID != nil || AIVideoStudioSessionStore.shared.isGenerating
    }
    private var klingStatus: String {
        if hasSingle && hasPair { return dramaStore.usesKlingPair ? "当前使用 AK + SK" : "当前使用单 Key" }
        if hasSingle { return "已保存官方单 Key" }
        if hasPair { return "已保存官方 AK + SK" }
        return "未配置可灵官方凭据"
    }
    private var hasKlingDraft: Bool {
        !trimmed(klingAPIKeyInput).isEmpty || !trimmed(klingAKInput).isEmpty || !trimmed(klingSKInput).isEmpty
    }
    private var canSaveKling: Bool {
        guard !routingBusy else { return false }
        if editingPair { return !trimmed(klingAKInput).isEmpty && !trimmed(klingSKInput).isEmpty }
        return !trimmed(klingAPIKeyInput).isEmpty
    }

    private func saveKling() {
        guard canSaveKling else { return }
        if editingPair {
            saveFailed = !Keychain.saveKlingPairOnly(access: klingAKInput, secret: klingSKInput)
        } else {
            saveFailed = !Keychain.setKlingAPIKey(trimmed(klingAPIKeyInput))
        }
        guard !saveFailed else { savedBanner = "未能保存可灵凭据，请解锁设备后重试。"; return }
        dramaStore.chooseKlingCredentials(pair: editingPair)
        if editingPair { klingAKInput = ""; klingSKInput = "" } else { klingAPIKeyInput = "" }
        savedBanner = klingStatus + "。通道未切换。"
        dramaStore.objectWillChange.send()
        Haptics.success()
    }

    private func useOfficial() {
        guard !routingBusy, !hasKlingDraft, Keychain.hasKlingOfficialCredentials else { return }
        guard WuMindOwnKlingReceipt.endpoint(dramaStore.klingBaseURL) != nil,
              !AIProviderToolHTTP.isOpenAICompatibleRelay(dramaStore.klingBaseURL) else {
            saveFailed = true
            savedBanner = "请先在高级设置选择可灵官方区域地址。"
            return
        }
        if singleClip {
            if let issue = dramaStore.klingIssue(model: dramaStore.klingModelName) {
                savedBanner = issue
                saveFailed = true
                return
            }
            guard chat.channel == .ownAPI else { return }
            AIVideoStudioSessionStore.shared.selectOfficialKling(dramaStore.klingModelName)
            dismiss()
            return
        }
        dramaStore.selectKlingOfficialRoute()
        guard dramaStore.ownVideoModelID(for: .kling) == "official" else {
            saveFailed = true
            savedBanner = "当前拍摄尚未结束，请稍后再切换。"
            return
        }
        if let reason = dramaStore.ownUnavailableReason(for: .kling) {
            saveFailed = true
            savedBanner = reason
            return
        }
        chat.setChannel(.ownAPI)
        _ = dramaStore.applyOwnEngineToUnrenderedShots(.kling)
        dismiss()
    }

    private func remove(_ entry: Credential) {
        guard !routingBusy else { return }
        switch entry {
        case .single: saveFailed = !Keychain.setKlingAPIKey("")
        case .ark: saveFailed = !Keychain.setVolcengineArkAPIKey("")
        case .pair: saveFailed = !Keychain.removeKlingPairOnly()
        }
        if !saveFailed, entry != .ark {
            if hasPair { dramaStore.chooseKlingCredentials(pair: true) }
            else if hasSingle { dramaStore.chooseKlingCredentials(pair: false) }
        }
        savedBanner = saveFailed ? "未能移除，请解锁设备后重试。" : "已移除" + entry.rawValue
        dramaStore.objectWillChange.send()
    }

    private func klingRegionButton(_ title: String, url: String) -> some View {
        let selected = dramaStore.klingBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) == url
            || (url == "https://api-beijing.klingai.com" && dramaStore.klingBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        return Button(title) {
            dramaStore.klingBaseURL = url
            Haptics.tap()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(selected ? Color.black : Color.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(selected ? WuMindStudioTheme.klingLimeStart : Color.white.opacity(0.10), in: Capsule())
        .buttonStyle(.plain)
    }

    private func providerRow(title: String, provider: AIProvider) -> some View {
        let configured = Keychain.providerChatAPIKey(provider) != nil
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(configured ? "已保存本机 Key，模型权限请向服务商核对" : "未配置")
                    .font(.caption2)
                    .foregroundStyle(configured ? .green : .secondary)
            }
            Spacer()
            Button(configured ? "修改" : "去配置") {
                configuringProvider = provider
            }
            .font(.caption.weight(.bold))
        }
    }
}

// MARK: - Character Appearance & Lock Editor Sheet

@MainActor
struct WuMindCharacterEditorSheet: View {
    let character: WuMindDramaCharacter

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared
    @ObservedObject private var chatStore = WuMindStore.shared

    @State private var name = ""
    @State private var roleSummary = ""
    @State private var appearanceTag = ""
    @State private var voicePreset: WuMindDramaVoicePreset = .steadyMale

    var body: some View {
        NavigationStack {
            Form {
                Section("角色基本信息") {
                    TextField("角色名称", text: $name)
                    TextField("角色定位（如 主控值班长）", text: $roleSummary)
                    Picker("角色固定音色", selection: $voicePreset) {
                        ForEach(WuMindDramaVoicePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                }

                Section {
                    TextField(
                        "精确描述年龄、脸型五官、发型发色、固定衣服颜色与款式、配饰…",
                        text: $appearanceTag,
                        axis: .vertical
                    )
                    .lineLimit(3...6)
                } header: {
                    Text("固定外貌锚点（全片禁止换脸换装）")
                } footer: {
                    Text("外貌描述越具体（例如：鹅蛋脸、高马尾、深蓝防雨外套内搭炭灰高领），定妆照和各分镜的跨镜一致性就越高。")
                }

                if chatStore.channel == .managed {
                    Section {
                        Button {
                            saveChanges()
                            dramaStore.generateCharacterPortrait(characterID: character.id)
                            dismiss()
                        } label: {
                            Label("保存并重新生成 锁定定妆照", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .tint(DS.Palette.accent)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WuMindStudioTheme.cinemaBG)
            .studioEditorKeyboard()
            .navigationTitle("编辑角色：\(character.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        saveChanges()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                name = character.name
                roleSummary = character.roleSummary
                appearanceTag = character.appearanceTag
                voicePreset = character.voicePreset
            }
        }
    }

    private func saveChanges() {
        dramaStore.updateCharacterDetails(
            characterID: character.id,
            name: name,
            roleSummary: roleSummary,
            appearanceTag: appearanceTag
        )
        dramaStore.updateCharacterVoice(characterID: character.id, voice: voicePreset)
        Haptics.success()
    }
}

// MARK: - Next Episode Continuation Sheet

@MainActor
private struct WuMindNextEpisodeSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    let onDidCreateEpisode: () -> Void
    var onDidCreateBlankEpisode: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var directionHint = ""
    @State private var targetDuration = 60

    var body: some View {
        let prev = dramaStore.currentSeriesEpisodes.last ?? dramaStore.project
        let nextEpNum = prev.episodeNumber + 1
        let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(prev.seriesTitle)
        let totalChars = prev.characters.count
        let lockedChars = prev.characters.filter { !($0.referenceImageBase64 ?? "").isEmpty }.count

        NavigationStack {
            Form {
                Section("续集衔接信息") {
                    LabeledContent("剧集名称", value: "《\(seriesName)》")
                    LabeledContent("上一集", value: "第 \(prev.episodeNumber) 集（\(prev.shots.count) 镜）")
                    LabeledContent("即将生成", value: "第 \(nextEpNum) 集")
                    LabeledContent("沿用锁脸角色", value: "\(lockedChars)/\(totalChars) 位已锁脸")
                    if !prev.visualStyleAnchor.isEmpty {
                        Text("统一画风锚点：\(prev.visualStyleAnchor)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("本集剧情走向（可留空，由 承接上集尾钩自由续写）", text: $directionHint, axis: .vertical)
                        .lineLimit(2...5)
                    Picker("目标时长", selection: $targetDuration) {
                        Text("30 秒（快节奏卡点）").tag(30)
                        Text("36 秒（轻快 6 镜）").tag(36)
                        Text("60 秒（标准完整集 · 推荐）").tag(60)
                        Text("75 秒（中长 12 镜）").tag(75)
                        Text("90 秒（高密度反转集）").tag(90)
                        Text("120 秒（完整双分钟集）").tag(120)
                    }
                } header: {
                    Text("第 \(nextEpNum) 集创意与时长")
                } footer: {
                    Text("续写将自动继承上集锁定角色定妆照、专属音色与统一画风，不会重置或丢失已出片剧集。")
                }

                Section {
                    Button {
                        dramaStore.generateNextEpisode(
                            directionHint: directionHint,
                            targetDurationSeconds: targetDuration,
                            using: chatStore
                        )
                        dismiss()
                        onDidCreateEpisode()
                    } label: {
                        Label("续写第 \(nextEpNum) 集", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(YongPrimaryButtonStyle())

                    Button {
                        dramaStore.createBlankNextEpisode()
                        dismiss()
                        if let onDidCreateBlankEpisode {
                            onDidCreateBlankEpisode()
                        } else {
                            onDidCreateEpisode()
                        }
                    } label: {
                        Label("创建空白续集", systemImage: "plus.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))
                }
            }
            .scrollContentBackground(.hidden)
            .background(WuMindStudioTheme.cinemaBG)
            .studioEditorKeyboard()
            .navigationTitle("续写第 \(nextEpNum) 集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                let allowed = [30, 36, 60, 75, 90, 120]
                targetDuration = allowed.min(by: { abs($0 - prev.targetDurationSeconds) < abs($1 - prev.targetDurationSeconds) }) ?? 60
            }
        }
    }
}

// MARK: - Short Drama Global Settings Sheet

@MainActor
private struct WuMindDramaSettingsSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @Binding var showingAPIConfig: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showingScriptPicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section("编剧与扩写模型") {
                    Button {
                        showingScriptPicker = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("当前编剧 / 扩写模型")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text(dramaStore.effectiveScriptModelDisplayName(using: chatStore))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text(dramaStore.scriptLLMModelID.isEmpty
                         ? "当前跟随对话页模型；若想固定使用特定模型扩写或避免自动回退，可点此单独指定。"
                         : "已单独指定编剧模型，生成/导入/精修/扩写与台词润色都将严格优先使用该模型。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("画质与画幅") {
                    Picker("默认分辨率", selection: Binding(
                        get: { dramaStore.project.resolution },
                        set: { dramaStore.setResolution($0) }
                    )) {
                        ForEach(WuMindDramaResolution.allCases) { res in
                            Text(res.label).tag(res)
                        }
                    }

                    Picker("默认画幅", selection: Binding(
                        get: { dramaStore.project.aspectRatio },
                        set: { dramaStore.setAspectRatio($0) }
                    )) {
                        ForEach(WuMindDramaAspectRatio.allCases) { ratio in
                            Text(ratio.label).tag(ratio)
                        }
                    }

                    Button {
                        dramaStore.applyFastModePreset()
                        Haptics.success()
                    } label: {
                        Label("省钱试拍 720P（稳脸高性价比 + 3 路并发）", systemImage: "bolt.shield")
                    }
                }

                Section("并发与锁脸") {
                    Picker("最大并发拍摄路数", selection: Binding(
                        get: { dramaStore.maxParallelShots },
                        set: { dramaStore.setMaxParallelShots($0) }
                    )) {
                        ForEach(1...4, id: \.self) { count in
                            Text("\(count) 路并行").tag(count)
                        }
                    }

                    Text("多路并行会同时提交多个镜头，每个任务单独计费。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle(isOn: Binding(
                        get: { dramaStore.project.autoLockCharacterPortraits },
                        set: { dramaStore.setAutoLockCharacterPortraits($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动锁脸出片")
                            Text("向支持图生/多图参考的模型提交首帧与角色定妆照。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { !dramaStore.project.allowSilentRefFallback },
                        set: { dramaStore.setAllowSilentRefFallback(!$0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("参考图被拒时停止拍摄")
                            Text("开启后不自动改用纯文字生成。已提交任务的费用请以账单为准。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("声音与字幕") {
                    Picker("声音方案", selection: Binding(
                        get: { dramaStore.project.audioMode },
                        set: { dramaStore.setAudioMode($0) }
                    )) {
                        ForEach(WuMindDramaAudioMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    Text(dramaStore.project.audioMode.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Picker("转场效果", selection: Binding(
                        get: { dramaStore.project.transitionStyle },
                        set: { dramaStore.setTransitionStyle($0) }
                    )) {
                        ForEach(WuMindDramaTransitionStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Toggle("烧录独立字幕轨", isOn: Binding(
                        get: { dramaStore.project.globalSubtitlesEnabled },
                        set: { dramaStore.setGlobalSubtitles($0) }
                    ))

                    if dramaStore.project.globalSubtitlesEnabled {
                        Picker("字幕样式", selection: Binding(
                            get: { dramaStore.project.subtitleStyle },
                            set: { dramaStore.setSubtitleStyle($0) }
                        )) {
                            ForEach(WuMindDramaSubtitleStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                    }
                }

                Section("接口与高级") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            showingAPIConfig = true
                        }
                    } label: {
                        Label("官方 API 密钥配置", systemImage: "key.fill")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WuMindStudioTheme.cinemaBG)
            .navigationTitle("短剧全局设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showingScriptPicker) {
                WuMindScriptModelPickerSheet(dramaStore: dramaStore, chatStore: chatStore)
            }
        }
    }
}

@MainActor
private struct WuMindImportScriptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore

    @State private var titleHint: String = ""
    @State private var rawScript: String = ""
    @State private var selectedGenre: WuMindDramaGenre
    @State private var targetDurationSeconds: Int
    @State private var importMode: WuMindScriptImportMode = .strictOriginal
    @State private var showingScriptModelPicker = false
    @State private var showingFileImporter = false
    @State private var importErrorMessage: String?

    init(
        dramaStore: WuMindShortDramaStore,
        chatStore: WuMindStore,
        defaultGenre: WuMindDramaGenre,
        defaultDurationSeconds: Int
    ) {
        self.dramaStore = dramaStore
        self.chatStore = chatStore
        _selectedGenre = State(initialValue: defaultGenre)
        _targetDurationSeconds = State(initialValue: defaultDurationSeconds)
    }

    private var allowedTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md") {
            types.append(md)
        }
        return types
    }

    private func decodeScriptFile(from url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gbEncoding) {
            return gb
        }
        throw NSError(
            domain: "WuMindImportScript",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "无法识别文件编码，请另存为 UTF-8 格式的 .txt 或 .md 文件。"]
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("剧名（选填，留空自动从脚本提取）", text: $titleHint)
                        .font(.subheadline)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .padding(12)
                        .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))

                    HStack(spacing: 8) {
                        Button {
                            importErrorMessage = nil
                            showingFileImporter = true
                            Haptics.tap()
                        } label: {
                            Label("从文件导入 (.txt/.md)", systemImage: "doc.badge.plus")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaTextPrimary.opacity(0.18), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)

                        Button {
                            importErrorMessage = nil
                            if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                                rawScript = pasted
                                Haptics.success()
                            } else {
                                importErrorMessage = "剪贴板中没有可粘贴的文本。"
                                Haptics.warning()
                            }
                        } label: {
                            Label("粘贴", systemImage: "doc.on.clipboard")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)

                        Button {
                            rawScript = ""
                            importErrorMessage = nil
                            Haptics.tap()
                        } label: {
                            Text("清空")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .disabled(rawScript.isEmpty)
                    }

                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $rawScript)
                            .scrollContentBackground(.hidden)
                            .font(.subheadline)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .frame(minHeight: 220)
                            .padding(10)
                            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))

                        if rawScript.isEmpty {
                            Text("在此粘贴现有脚本、小说节选或人物对话，例如：\n第一场 雨夜码头\n周野：别动，箱子里的航图被调包了。\n沈微：不可能，钥匙一直在我手里。")
                                .font(.subheadline)
                                .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                                .padding(16)
                                .allowsHitTesting(false)
                        }
                    }

                    HStack {
                        Text("忠实保留原角色名、剧情节拍与台词，仅补齐景别/光影/运镜/音效。")
                            .font(.caption2)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        Spacer()
                        Text("已输入 \(rawScript.count) 字")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }

                    if let importErrorMessage {
                        Text(importErrorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }

                    HStack(spacing: 8) {
                        Button {
                            showingScriptModelPicker = true
                            Haptics.tap()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("拆解模型：\(dramaStore.effectiveScriptModelDisplayName(using: chatStore))")
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .padding(.horizontal, 11)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)

                        Menu {
                            ForEach(WuMindScriptImportMode.allCases) { mode in
                                Button {
                                    importMode = mode
                                    Haptics.select()
                                } label: {
                                    HStack {
                                        Text(mode.displayName)
                                        if importMode == mode { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(importMode.shortLabel)
                                    .font(.caption.weight(.semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(importMode == .strictOriginal ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.officialCyan)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 36)
                            .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                        }
                        .tint(WuMindStudioTheme.accent)
                    }

                    Text(importMode.detail)
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                    HStack(spacing: 10) {
                        Menu {
                            ForEach(WuMindDramaGenre.allCases) { genre in
                                Button(genre.rawValue) { selectedGenre = genre }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "theatermasks")
                                Text(selectedGenre.rawValue)
                                Image(systemName: "chevron.down").font(.system(size: 10))
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                            .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                        }
                        .tint(WuMindStudioTheme.accent)

                        if importMode == .expandToDuration {
                            Menu {
                                Button("60 秒（标准完整集）") { targetDurationSeconds = 60 }
                                Button("75 秒（强剧情中集）") { targetDurationSeconds = 75 }
                                Button("90 秒（高密度反转集）") { targetDurationSeconds = 90 }
                                Button("120 秒（完整双分钟集）") { targetDurationSeconds = 120 }
                                Divider()
                                Button("36 秒（短测草稿）") { targetDurationSeconds = 36 }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "timer")
                                    Text("目标约 \(targetDurationSeconds) 秒")
                                    Image(systemName: "chevron.down").font(.system(size: 10))
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                                .overlay(Capsule().stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6))
                            }
                            .tint(WuMindStudioTheme.accent)
                        } else {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark.shield")
                                Text("按原剧本自然时长")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WuMindStudioTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                            .overlay(Capsule().stroke(WuMindStudioTheme.klingLimeStart.opacity(0.35), lineWidth: 0.6))
                        }

                        Spacer()
                    }

                    Button {
                        let cleaned = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else {
                            importErrorMessage = "请先粘贴脚本或选择 .txt / .md 文件。"
                            Haptics.warning()
                            return
                        }
                        dramaStore.importScript(
                            rawText: cleaned,
                            titleHint: titleHint,
                            genre: selectedGenre,
                            targetDurationSeconds: targetDurationSeconds,
                            mode: importMode,
                            using: chatStore
                        )
                        dismiss()
                    } label: {
                        Label(
                            importMode == .strictOriginal ? "严格按原脚本拆解为分镜" : "按目标时长拆解并扩充",
                            systemImage: "wand.and.stars"
                        )
                        .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(YongPrimaryButtonStyle())
                    .disabled(rawScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || dramaStore.isGeneratingStoryboard)
                    .padding(.top, 4)
                }
                .padding(16)
            }
            .background(WuMindStudioTheme.cinemaBG)
            .studioEditorKeyboard()
            .navigationTitle("导入脚本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                }
            }
            .sheet(isPresented: $showingScriptModelPicker) {
                WuMindScriptModelPickerSheet(dramaStore: dramaStore, chatStore: chatStore)
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let first = urls.first else { return }
                    do {
                        let content = try decodeScriptFile(from: first)
                        rawScript = content
                        if titleHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let base = first.deletingPathExtension().lastPathComponent
                            if !base.isEmpty { titleHint = base }
                        }
                        importErrorMessage = nil
                        Haptics.success()
                    } catch {
                        importErrorMessage = error.localizedDescription
                        Haptics.warning()
                    }
                case .failure(let error):
                    importErrorMessage = "读取文件失败：\(error.localizedDescription)"
                    Haptics.warning()
                }
            }
        }
    }
}

// MARK: - Lightweight Scroll-Performance & One-Tap Pacing Repair Views

@MainActor
struct WuMindAsyncBase64ThumbnailView<Placeholder: View>: View {
    let base64: String?
    let maxPixelSize: Int
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String?

    var body: some View {
        let key = WuMindCharacterVaultStore.fastCacheKey(for: base64)
        let displayImage: UIImage? = {
            if let key, let cached = WuMindCharacterVaultStore.cachedThumbnail(from: base64, maxPixelSize: maxPixelSize) {
                return cached
            }
            if loadedKey == key {
                return loadedImage
            }
            return nil
        }()

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: "\(key ?? "nil")@\(maxPixelSize)") {
            guard let key, let raw = base64 else {
                loadedKey = nil
                loadedImage = nil
                return
            }
            if let cached = WuMindCharacterVaultStore.cachedThumbnail(from: raw, maxPixelSize: maxPixelSize) {
                loadedKey = key
                loadedImage = cached
                return
            }
            let decoded = await WuMindCharacterVaultStore.decodeThumbnailOffMain(from: raw, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                loadedKey = key
                loadedImage = decoded
            }
        }
    }
}

@MainActor
private struct WuMindDramaLiveProgressSection: View {
    @ObservedObject var progressStore = WuMindDramaProgressStore.shared
    let isGeneratingStoryboard: Bool
    let isPolishingScript: Bool
    let isBatchShooting: Bool
    let isRunningFullPipeline: Bool
    let maxParallelShots: Int
    let resolutionLabel: String
    let aspectRatioLabel: String
    let shotIDs: [UUID]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isGeneratingStoryboard || isPolishingScript {
                progressCard(
                    title: progressStore.storyboardStatus.isEmpty ? "正在撰写详细分镜剧本…" : progressStore.storyboardStatus,
                    subtitle: "正在生成四幕结构、场景光影、动作节拍、情绪与音效"
                )
            }
            if isBatchShooting || isRunningFullPipeline {
                progressCard(
                    title: progressStore.batchProgressText.isEmpty ? "正在并发拍摄未出片镜头…" : progressStore.batchProgressText,
                    subtitle: "\(maxParallelShots) 路并发渲染 · \(resolutionLabel) · \(aspectRatioLabel)"
                )
            }
            if !progressStore.activeShotProgressByID.isEmpty, !isBatchShooting {
                if let idx = shotIDs.firstIndex(where: { progressStore.activeShotProgressByID[$0] != nil }),
                   let prog = progressStore.activeShotProgressByID[shotIDs[idx]] {
                    progressCard(
                        title: String(format: "%02d · %@", idx + 1, prog.stage),
                        subtitle: "已用 \(Int(prog.elapsedSeconds)) 秒",
                        percent: prog.percent
                    )
                }
            }
        }
    }

    private func progressCard(title: String, subtitle: String, percent: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).tint(WuMindStudioTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let percent {
                    Text("\(percent)%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                }
            }
            if let percent {
                ProgressView(value: Double(percent), total: 100)
                    .tint(WuMindStudioTheme.accent)
            }
        }
        .padding(12)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
    }
}

@MainActor
private struct WuMindKeyframeBatchProgressRow: View {
    @ObservedObject var progressStore = WuMindDramaProgressStore.shared
    let isGeneratingAllKeyframes: Bool

    var body: some View {
        if isGeneratingAllKeyframes && !progressStore.keyframeBatchProgressText.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).tint(WuMindStudioTheme.klingLimeStart)
                Text(progressStore.keyframeBatchProgressText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WuMindStudioTheme.accent)
            }
            .padding(.horizontal, 2)
        }
    }
}

@MainActor
private struct WuMindExportProgressButtonLabel: View {
    @ObservedObject var progressStore = WuMindDramaProgressStore.shared
    let isExportingMP4: Bool
    let idleTitle: String

    var body: some View {
        HStack(spacing: 6) {
            if isExportingMP4 { ProgressView().controlSize(.small).tint(Color.black) }
            Label(isExportingMP4 ? progressStore.exportStatus : idleTitle, systemImage: "film.stack")
        }
        .frame(maxWidth: .infinity, minHeight: 24)
    }
}

@MainActor
private struct WuMindShotLiveProgressRow: View {
    @ObservedObject var progressStore = WuMindDramaProgressStore.shared
    let shotID: UUID
    let onCancel: () -> Void

    var body: some View {
        if let shotProgress = progressStore.activeShotProgressByID[shotID] {
            let pct = shotProgress.percent ?? 0
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ProgressView(value: Double(pct), total: 100)
                        .tint(WuMindStudioTheme.accent)
                    Text("\(pct)%")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Button("取消", action: onCancel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WuMindStudioTheme.dangerRed)
                }
                Text(shotProgress.stage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    .lineLimit(1)
            }
        }
    }
}

@MainActor
private struct WuMindBatchPacingFixBanner: View {
    let underCount: Int
    let overCount: Int
    let isBusy: Bool
    let onFixLocally: () -> Void
    let onAIRepairAll: () -> Void

    var body: some View {
        let total = underCount + overCount
        if total > 0 {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.badge.exclamationmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                    let parts = [
                        underCount > 0 ? "偏短 \(underCount)" : nil,
                        overCount > 0 ? "偏长 \(overCount)" : nil
                    ].compactMap { $0 }.joined(separator: " · ")
                    Text("检测到 \(total) 镜台词节奏偏差（\(parts)）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button(action: onFixLocally) {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("一键调时长（免费）")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.cinemaElevated, in: Capsule())
                        .overlay(Capsule().stroke(WuMindStudioTheme.flagshipAmber.opacity(0.45), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)

                    Button(action: onAIRepairAll) {
                        HStack(spacing: 4) {
                            if isBusy {
                                ProgressView().controlSize(.mini).tint(Color.black)
                            } else {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            Text(isBusy ? "润色中…" : "一键润色全部")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.flagshipAmber, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    Spacer(minLength: 0)
                }
            }
            .padding(10)
            .background(WuMindStudioTheme.flagshipAmber.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(WuMindStudioTheme.flagshipAmber.opacity(0.28), lineWidth: 0.6))
        }
    }
}

@MainActor
private struct WuMindShotModelPickerSheet: View {
    let shotTitle: String
    let activeResolution: String
    let selectedModelID: String?
    let initialEngine: WuMindDramaVideoEngine
    let projectScope: Bool
    let onManaged: (String) -> Void
    let onOwn: (WuMindDramaVideoEngine) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var drama = WuMindShortDramaStore.shared
    @ObservedObject private var chat = WuMindStore.shared
    @State private var search = ""
    @State private var pickedEngine: WuMindDramaVideoEngine?
    @State private var showingOfficial = false
    @State private var showingRelay = false
    @State private var confirmingChannel = false
    @State private var refreshID = 0
    @State private var loading = false
    @State private var refreshFailed = false
    @State private var optionID = ""
    @State private var optionTitle = ""
    @State private var confirmingOption = false

    init(shotTitle: String, activeResolution: String, selectedModelID: String?,
         initialEngine: WuMindDramaVideoEngine, projectScope: Bool,
         onManaged: @escaping (String) -> Void, onOwn: @escaping (WuMindDramaVideoEngine) -> Void) {
        self.shotTitle = shotTitle
        self.activeResolution = activeResolution
        self.selectedModelID = selectedModelID
        self.initialEngine = initialEngine
        self.projectScope = projectScope
        self.onManaged = onManaged
        self.onOwn = onOwn
    }

    private var managed: Bool { chat.channel == .managed }
    private var engine: WuMindDramaVideoEngine { pickedEngine ?? initialEngine }
    private var busy: Bool {
        drama.isBatchShooting || drama.isRunningFullPipeline || drama.activeShotGenerationID != nil
    }
    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ title: String) -> Bool {
        term.isEmpty || title.localizedStandardContains(term)
    }
    private func engineName(_ choice: WuMindDramaVideoEngine) -> String {
        choice == .sora2 ? "兼容中转（万相等）" : choice.shortBadge
    }

    var body: some View {
        NavigationStack {
            List {
                routeSection
                if managed { managedModels } else { ownModels.id(refreshID) }
            }
            .appList()
            .searchable(text: $search, prompt: managed ? "模型名称或 ID" : "搜索当前服务商的模型")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle("视频模型 · " + shotTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .sheet(isPresented: $showingOfficial, onDismiss: { refreshID += 1 }) {
                switch engine {
                case .grok: ProviderKeyView(provider: .grok) { _ in }
                case .veo3: ProviderKeyView(provider: .gemini) { _ in }
                default: WuMindShortDramaAPISheet(focusedEngine: engine)
                }
            }
            .sheet(isPresented: $showingRelay, onDismiss: { refreshID += 1 }) {
                AIHubMixConnectionSheet { refreshID += 1 }
            }
            .alert("切换 WuMind 计费通道？", isPresented: $confirmingChannel) {
                Button("取消", role: .cancel) {}
                Button(managed ? "切到自有通道" : "切到内置通道") {
                    guard !busy else { return }
                    chat.setChannel(managed ? .ownAPI : .managed)
                    pickedEngine = projectScope ? drama.preferredConfiguredEngine() : initialEngine
                    search = ""
                }
            } message: {
                Text("同时影响对话、编剧和后续拍摄。内置使用 WuMind 余额，自有由所选服务商计费。切换不会提交任务。")
            }
            .alert("更改该引擎的模型？", isPresented: $confirmingOption) {
                Button("取消", role: .cancel) {}
                Button("确认更改") {
                    guard !managed, !busy, drama.ownVideoModelOptions(for: engine).contains(where: { $0.id == optionID }) else { return }
                    drama.selectOwnVideoModel(optionID, for: engine)
                    refreshID += 1
                }
            } message: {
                Text(optionTitle + "。当前账号所有短剧中使用该引擎的后续拍摄都会采用此模型，费用以服务商账单为准。本次不会拍摄。")
            }
        }
    }

    private var routeSection: some View {
        Section {
            LabeledContent("当前通道", value: managed ? "内置 · WuMind 余额" : "自有 · 服务商计费")
            Button(managed ? "切换到自有通道" : "切换到内置通道") { confirmingChannel = true }
                .disabled(busy)
                .accessibilityIdentifier("ai.drama.video.channel")
            if busy {
                Text("正在拍摄，完成后再切换通道或模型。").foregroundStyle(.secondary)
            }
        } footer: {
            if managed {
                Text("已有可灵官方凭据或 AIHubMix Key？切换到自有通道选择可灵。")
            } else {
                Text("视频服务与编剧模型分别选择。这里只设置后续拍摄，不提交任务。")
            }
        }
    }

    @ViewBuilder private var managedModels: some View {
        let models = chat.enabledManagedVideoModels
        let filtered = models.filter { matches($0.displayName) || matches($0.id) }
        Section {
            Button(loading ? "刷新中…" : "刷新内置视频目录") { refreshCatalog() }
                .disabled(loading || !chat.hasGatewayURL)
            if !chat.hasGatewayURL {
                Text("内置网关未配置，请联系管理员。")
            } else if refreshFailed {
                Text("刷新失败，请检查网络和登录状态后重试。").foregroundStyle(.orange)
            } else if models.isEmpty {
                Text("暂无可用视频模型，请登录并刷新目录。仍为空时请联系管理员。")
            } else if filtered.isEmpty {
                Text("没有匹配的模型，请更换关键词。")
            }
        }
        Section {
            ForEach(filtered) { model in
                Button {
                    guard managed, !busy, chat.hasGatewayURL else { return }
                    onManaged(model.id)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.displayName).font(.headline)
                            Text(model.id).font(.caption).foregroundStyle(.secondary)
                            Text(model.pricingSummary(forResolution: activeResolution)).font(.footnote)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer()
                        if selectedModelID == model.id { Image(systemName: "checkmark") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityValue(selectedModelID == model.id ? "已选" : "未选")
                .disabled(busy || !chat.hasGatewayURL)
            }
        } header: {
            Text("\(filtered.count) 个内置模型 · \(activeResolution) 参考价")
        } footer: {
            Text(projectScope ? "点选即应用到未拍镜头，不提交拍摄。" : "点选只调整当前分镜，不提交拍摄。")
        }
    }

    private func refreshCatalog() {
        guard !loading, managed, chat.hasGatewayURL else { return }
        loading = true
        refreshFailed = false
        Task { @MainActor in
            defer { loading = false }
            do { try await chat.syncManagedGatewayConfig() }
            catch { refreshFailed = true }
        }
    }

    @ViewBuilder private var ownModels: some View {
        let options = drama.ownVideoModelOptions(for: engine)
        let filtered = options.filter { matches($0.title) }
        let selected = drama.ownVideoModelID(for: engine)
        let reason = drama.ownUnavailableReason(for: engine)
        Section {
            Picker("视频服务", selection: Binding(get: { engine }, set: { pickedEngine = $0; search = "" })) {
                ForEach(WuMindDramaVideoEngine.allCases) { choice in
                    Text(engineName(choice)).tag(choice)
                }
            }
            .accessibilityIdentifier("ai.drama.video.engine")
            if let route = drama.selectedOwnRoute(engine) {
                let lengths = drama.ownSupportedDurations(for: engine).map { String($0) }.joined(separator: " / ")
                LabeledContent("当前模型", value: route.title)
                if !lengths.isEmpty { LabeledContent("时长", value: lengths + " 秒") }
                LabeledContent("生成方式", value: drama.ownSupportsReference(for: engine) ? "文生视频 · 图生视频" : "文生视频")
            }
            if let reason {
                Label(reason, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
            } else {
                Text("本机配置已就绪 · 实际权限以服务商为准").font(.footnote).foregroundStyle(.secondary)
            }
            if engine != .sora2 {
                Button(engine == .kling ? "可灵官方 · 单 Key 或 AK + SK" : "配置官方凭据") { showingOfficial = true }
                    .disabled(busy)
                    .accessibilityIdentifier("ai.drama.video.official")
            }
            if engine != .grok || options.contains(where: { $0.title.contains("AIHubMix") }) {
                Button("AIHubMix 中转 · 独立 Key") { showingRelay = true }
                    .disabled(busy)
                    .accessibilityIdentifier("ai.drama.video.relay")
            }
        }
        Section {
            if filtered.isEmpty {
                Text(term.isEmpty ? "该服务暂无可选模型，请核对凭据与服务商目录。" : "当前服务没有匹配的模型。")
            }
            ForEach(filtered, id: \.id) { option in
                Button {
                    guard !busy, option.id != selected else { return }
                    optionID = option.id
                    optionTitle = option.title
                    confirmingOption = true
                } label: {
                    HStack {
                        Text(option.title).multilineTextAlignment(.leading)
                        Spacer()
                        if selected == option.id { Image(systemName: "checkmark") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityValue(selected == option.id ? "已选" : "未选")
            }
        } header: {
            Text("模型 · 当前账号的同一引擎共用")
        }
        Section {
            Button(projectScope ? "设为默认并用于未拍镜头" : "本镜使用此服务") {
                guard !busy, !managed, drama.ownUnavailableReason(for: engine) == nil else { return }
                onOwn(engine)
                dismiss()
            }
            .disabled(reason != nil || !options.contains { $0.id == selected } || busy)
            .accessibilityIdentifier("ai.drama.video.apply")
        } footer: {
            let durations = drama.ownSupportedDurations(for: engine).map { String($0) }.joined(separator: " / ")
            Text(ownDramaModelTitle(drama, engine))
            if reason == nil {
                Text(durations + " 秒 · " + (drama.ownSupportsReference(for: engine) ? "支持参考图" : "不支持参考图"))
            }
        }
    }
}

@MainActor
private struct WuMindScriptModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @State private var query = ""
    @State private var customInput = ""

    private var filteredModels: [WuMindPricingItem] {
        let all = chatStore.enabledManagedModels
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return all }
        return all.filter {
            $0.displayName.lowercased().contains(clean)
                || $0.id.lowercased().contains(clean)
                || $0.provider.lowercased().contains(clean)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("时长不足时允许再续写一次", isOn: $dramaStore.allowScriptContinuation)
                } footer: {
                    Text("续写会追加一次文本请求，使用相同模型，按当前通道计费。")
                }
                Section("默认策略") {
                    Button {
                        dramaStore.scriptLLMModelID = ""
                        Haptics.tap()
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("跟随对话当前模型（\(chatStore.activeModelDisplayName)）")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                Text("使用当前模型，失败时由你决定是否重试")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if dramaStore.scriptLLMModelID.isEmpty {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(WuMindStudioTheme.accent)
                            }
                        }
                    }
                }

                if chatStore.channel == .managed {
                    Section("指定专属编剧模型（共 \(filteredModels.count) 个）") {
                        if filteredModels.isEmpty {
                            Text(query.isEmpty ? "正在加载可用模型，或请先检查网关连接…" : "未找到匹配的模型")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(filteredModels) { item in
                                Button {
                                    dramaStore.scriptLLMModelID = item.id
                                    Haptics.tap()
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.displayName)
                                                .font(.subheadline)
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                            Text("\(item.id) · \(item.provider)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if dramaStore.scriptLLMModelID == item.id {
                                            Image(systemName: "checkmark")
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(WuMindStudioTheme.accent)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("自定义编剧模型 ID（当前渠道：\(chatStore.selectedProvider.displayName)）") {
                        TextField("输入模型 ID，例如 deepseek-chat / gpt-4o", text: $customInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline)
                        Button {
                            let trimmed = customInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            dramaStore.scriptLLMModelID = trimmed
                            Haptics.tap()
                            dismiss()
                        } label: {
                            Label("应用指定模型", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(customInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if !dramaStore.scriptLLMModelID.isEmpty {
                            Text("当前已指定：\(dramaStore.scriptLLMModelID)")
                                .font(.caption2)
                                .foregroundStyle(WuMindStudioTheme.accent)
                        }
                    }
                }
            }
            .modifier(WuMindScriptModelSearchableModifier(isManaged: chatStore.channel == .managed, query: $query))
            .studioEditorKeyboard()
            .navigationTitle("选择编剧 / 扩写模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                customInput = dramaStore.scriptLLMModelID
            }
            .task {
                if chatStore.channel == .managed && chatStore.enabledManagedModels.isEmpty {
                    try? await chatStore.syncManagedGatewayConfig()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct WuMindScriptModelSearchableModifier: ViewModifier {
    let isManaged: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if isManaged {
            content.searchable(text: $query, prompt: "搜索全部编剧 / 扩写模型（GPT / Claude / Gemini / DeepSeek…）")
        } else {
            content
        }
    }
}

@MainActor
private struct WuMindDramaSeriesManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @Environment(\.dynamicTypeSize) private var seriesTypeSize
    @State private var pendingDeleteEpisode: WuMindShortDramaProject?
    @State private var pendingDeleteSeries: (id: UUID, title: String, count: Int)?

    var body: some View {
        let summaries = dramaStore.allSeriesSummaries
        NavigationStack {
            List {
                if summaries.isEmpty {
                    AppEmptyStateCard(icon: "film.stack", title: "暂无历史剧集", message: "创建剧集后，可在这里查看每集的拍摄进度。")
                } else {
                    ForEach(summaries, id: \.seriesID) { item in
                        Section {
                            ForEach(item.episodes) { ep in
                                let isCurrent = ep.id == dramaStore.project.id
                                let rendered = WuMindShortDramaEngine.renderedShotCount(for: ep)
                                HStack(spacing: 10) {
                                    Button {
                                        dramaStore.switchEpisode(to: ep.id)
                                        dismiss()
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text("第 \(ep.episodeNumber) 集")
                                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                                if isCurrent {
                                                    Text("当前")
                                                        .font(.caption.weight(.bold))
                                                        .foregroundStyle(Color.black)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(WuMindStudioTheme.klingLimeStart, in: Capsule())
                                                }
                                            }
                                            if !ep.shots.isEmpty {
                                                ProgressView(value: Double(rendered), total: Double(ep.shots.count))
                                                    .accessibilityHidden(true)
                                            }
                                            Text("\(rendered)/\(ep.shots.count) 镜 · \(ep.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.caption)
                                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button(role: .destructive) {
                                        pendingDeleteEpisode = ep
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.subheadline)
                                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除第 \(ep.episodeNumber) 集")
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDeleteEpisode = ep
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            let layout = seriesTypeSize > .large
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                : AnyLayout(HStackLayout(spacing: 8))
                            layout {
                                Text("《\(item.title)》· 共 \(item.episodes.count) 集")
                                    .font(.subheadline.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    .privacySensitive()
                                Spacer()
                                Button(role: .destructive) {
                                    pendingDeleteSeries = (id: item.seriesID, title: item.title, count: item.episodes.count)
                                } label: {
                                    Label("删除整部剧", systemImage: "trash")
                                        .frame(minHeight: 44)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(WuMindStudioTheme.dangerRed)
                                }
                                .buttonStyle(.plain)
                            }
                            .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("管理全部剧集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .alert(
                "确认删除第 \(pendingDeleteEpisode?.episodeNumber ?? 0) 集？",
                isPresented: Binding(
                    get: { pendingDeleteEpisode != nil },
                    set: { if !$0 { pendingDeleteEpisode = nil } }
                )
            ) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    if let ep = pendingDeleteEpisode {
                        dramaStore.deleteEpisode(episodeID: ep.id)
                    }
                    pendingDeleteEpisode = nil
                }
            } message: {
                Text("删除后本集分镜与已生成的视频文件将从本机移除，无法恢复。")
            }
            .alert(
                "确认删除整部剧《\(pendingDeleteSeries?.title ?? "")》？",
                isPresented: Binding(
                    get: { pendingDeleteSeries != nil },
                    set: { if !$0 { pendingDeleteSeries = nil } }
                )
            ) {
                Button("取消", role: .cancel) {}
                Button("删除整部剧（\(pendingDeleteSeries?.count ?? 0) 集）", role: .destructive) {
                    if let target = pendingDeleteSeries {
                        dramaStore.deleteSeries(seriesID: target.id)
                    }
                    pendingDeleteSeries = nil
                }
            } message: {
                Text("删除后该剧全部 \(pendingDeleteSeries?.count ?? 0) 集分镜与本机视频文件都会被永久移除，无法恢复。")
            }
        }
        .presentationDetents([.medium, .large])
    }
}


/// Decode one visible clip at a time. Suspended rows check cancellation before doing I/O.
/// Cache entries follow the account/project session and the file, including audio revisions.
private actor WuMindClipFrameCache {
    static let shared = WuMindClipFrameCache()
    private let frames: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 24
        return cache
    }()

    func frame(url: URL, session: UUID) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let key = (session.uuidString + "/" + url.path) as NSString
        if let cached = frames.object(forKey: key) { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 420, height: 420)
        guard let frame = try? generator.copyCGImage(at: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                     actualTime: nil), !Task.isCancelled else { return nil }
        let result = UIImage(cgImage: frame)
        frames.setObject(result, forKey: key, cost: frame.bytesPerRow * frame.height)
        return result
    }
}

struct WuMindClipThumbnail<Content: View>: View {
    let store: WuMindShortDramaStore
    let take: WuMindShotTake?
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var renderedKey: String?
    @State private var image: UIImage?

    var body: some View {
        let session = store.thumbnailSession
        let key = session.uuidString + "/" + (take?.videoFilename ?? "")
        content(renderedKey == key ? image : nil)
            .task(id: key, priority: .utility) {
                guard let take, let url = store.mediaURL(for: take) else { image = nil; return }
                let frame = await WuMindClipFrameCache.shared.frame(url: url, session: session)
                guard !Task.isCancelled, store.thumbnailSession == session else { return }
                renderedKey = key
                image = frame
            }
            .onDisappear { image = nil }
    }
}
