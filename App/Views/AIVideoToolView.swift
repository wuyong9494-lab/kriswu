import AVKit
import PhotosUI
import SwiftUI
import UIKit

/// Flagship WUMIND AI Video Studio (OpenAI Sora 2 · Google Veo 3 · Grok Imagine Video).
/// Supports BOTH WUMIND Managed Gateway (`/v1/videos`) and Own API / AIHubMix relay,
/// enforces per-model valid durations (e.g. Sora 2: 4 / 8 / 12s) & aspect ratios,
/// auto-archives every task to 「我的作品」 / 「历史」 with zero double-charge recovery.
@MainActor
struct AIVideoToolView: View {
    private static let lastModelKey = "wumind.video.lastModelID"

    private typealias GeneratedClip = AIVideoStudioSessionStore.GeneratedClip

    private struct InspirationCard: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let prompt: String
        let icon: String
    }

    private static let inspirations: [InspirationCard] = [
        .init(
            title: "赛博雨夜穿梭",
            subtitle: "霓虹镜头 · 低空航拍",
            prompt: "电影级低空航拍镜头穿过午夜赛博朋克都市霓虹街道，细雨反光，体积光穿过云雾，4K 电影质感运镜平滑",
            icon: "sparkles.tv.fill"
        ),
        .init(
            title: "轨道空间站日出",
            subtitle: "科幻写实 · 黄金光晕",
            prompt: "近地轨道空间站舷窗视角，太阳从蔚蓝地球边缘缓缓升起，金色阳光洒在太阳能帆板上，极度写实 NASA 胶片质感",
            icon: "globe.asia.australia.fill"
        ),
        .init(
            title: "东方水墨鹤影",
            subtitle: "国风流动 · 慢动作",
            prompt: "中国传统青绿山水云雾缭绕，一只仙鹤振翅掠过松林与瀑布，水墨粒子随气流缓缓散开，诗意慢动作镜头",
            icon: "wind"
        ),
        .init(
            title: "旗舰产品发布会",
            subtitle: "棚拍微距 · 商业广告",
            prompt: "极简黑色镜面舞台上，一块钛金属智能设备在柔和轮廓光中缓慢旋转，金属拉丝与玻璃折射精致细腻，苹果发布会商业广告镜头",
            icon: "cube.transparent.fill"
        ),
    ]

    private enum StudioMode: String, CaseIterable, Identifiable {
        case shortDrama
        case singleClip

        var id: String { rawValue }
        var title: String {
            switch self {
            case .shortDrama: return "短剧"
            case .singleClip: return "单镜头直出"
            }
        }
        var icon: String {
            switch self {
            case .shortDrama: return "clapperboard.fill"
            case .singleClip: return "film.stack.fill"
            }
        }
    }

    private enum CameraMotionPreset: String, CaseIterable, Identifiable {
        case none
        case zoomIn
        case zoomOut
        case orbit
        case aerial
        case follow
        case handheld
        case staticCam

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "运镜"
            case .zoomIn: return "推近"
            case .zoomOut: return "拉远"
            case .orbit: return "环绕"
            case .aerial: return "航拍"
            case .follow: return "跟随"
            case .handheld: return "手持电影感"
            case .staticCam: return "固定机位"
            }
        }

        var directive: String? {
            switch self {
            case .none: return nil
            case .zoomIn: return "，镜头缓慢推进特写"
            case .zoomOut: return "，镜头平稳拉远展现环境"
            case .orbit: return "，镜头围绕主体平滑环绕拍摄"
            case .aerial: return "，低空无人机航拍俯瞰运镜"
            case .follow: return "，稳定器跟随主体移动跟拍"
            case .handheld: return "，微晃手持电影感纪实运镜"
            case .staticCam: return "，三脚架固定机位静态构图"
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var wmStore = WuMindStore.shared
    @ObservedObject private var sessionStore = AIVideoStudioSessionStore.shared
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @State private var studioMode: StudioMode = .singleClip
    @State private var showingDramaAPIConfig = false
    @State private var showingHistory = false
    @State private var showingAdvancedSheet = false
    @State private var showingGenerationStage = false
    @State private var stagePrompt = ""
    @State private var stagePreviousClipID: UUID?
    @State private var stageOwner: String?
    @State private var fallbackModel: AIVideoTool.Model
    @State private var showingOfficialKling = false
    @State private var showingRelay = false
    @State private var priceApproval: String?
    @ObservedObject private var drama = WuMindShortDramaStore.shared
    private var model: AIVideoTool.Model { sessionStore.selectedOwnModel ?? fallbackModel }
    private var klingID: String? { useManagedGateway ? nil : sessionStore.officialKlingModelID }
    private var ownRoute: YongOwnVideoRoute? {
        guard !useManagedGateway else { return nil }
        return YongOwnVideoRoute.resolve(model: model, klingID: klingID)
    }
    private var qualityLabel: String { klingID == nil ? resolution.rawValue : drama.klingMode }
    private func configureOwnRoute() {
        if klingID != nil { showingOfficialKling = true }
        else if model.requiresOpenAIRelay { showingRelay = true }
        else { configuringProvider = model.provider }
    }
    @State private var isSyncingModels = false
    @State private var syncStatusNote: String? = nil
    @State private var aspect: AIVideoTool.AspectRatio = .landscape16x9
    @State private var durationSeconds = 5
    @State private var resolution: AIVideoTool.Resolution = .sd480
    @State private var configuringProvider: AIProvider?
    @State private var showingHighCostConfirm = false
    @State private var showingNewTaskConfirm = false
    @State private var confirmedPendingWorkID: String?
    @State private var pendingHighCostMessage = ""

    // Flagship I2V, camera, audio, enhancer & multi-job controls
    @ObservedObject private var vaultStore = WuMindCharacterVaultStore.shared
    @State private var showingRefPhotoPicker = false
    @State private var pickedRefPhotoItem: PhotosPickerItem? = nil
    @State private var refImageDataURI: String? = nil
    @State private var refThumbnail: UIImage? = nil
    @State private var showingLastFramePicker = false
    @State private var pickedLastFrameItem: PhotosPickerItem? = nil
    @State private var lastFrameDataURI: String? = nil
    @State private var lastFrameThumbnail: UIImage? = nil
    @State private var showingCameraCapture = false
    @State private var selectedCharacterAssetID: UUID? = nil
    @State private var cameraControl6Axis: WuMindCameraControl6Axis = .neutral
    @State private var showingCameraControlSheet = false
    @State private var motionBrushPayload: WuMindMotionBrushPayload = .init()
    @State private var showingMotionBrushSheet = false
    @State private var extendTargetClip: GeneratedClip? = nil
    @State private var lipSyncTargetClip: GeneratedClip? = nil
    @State private var tailFrameHint: String = ""
    @State private var cameraMotion: CameraMotionPreset = .none
    @State private var nativeAudioEnabled: Bool = true
    @State private var negativePrompt: String = ""
    @State private var isEnhancingPrompt: Bool = false
    @State private var toastMessage: String? = nil
    @State private var recentJobBadges: [(id: String, model: String, status: String)] = []
    @State private var showVideoInspirations: Bool = false

    private var selectedCharacterAsset: WuMindCharacterAsset? {
        guard let id = selectedCharacterAssetID else { return nil }
        return vaultStore.assets.first(where: { $0.id == id })
    }

    @FocusState private var promptFocused: Bool

    private var discoveredModels: [AIVideoTool.Model] {
        get { sessionStore.discoveredModels }
        nonmutating set { sessionStore.discoveredModels = newValue }
    }
    private var managedSelectedVideoID: String {
        get { sessionStore.managedSelectedVideoID }
        nonmutating set { sessionStore.managedSelectedVideoID = newValue }
    }
    private var prompt: String {
        get { sessionStore.prompt }
        nonmutating set { sessionStore.prompt = newValue }
    }
    private var isGenerating: Bool {
        get { sessionStore.isGenerating }
        nonmutating set { sessionStore.isGenerating = newValue }
    }
    private var activeJobID: String? {
        get { sessionStore.activeJobID }
        nonmutating set { sessionStore.activeJobID = newValue }
    }
    // Rebuild from the durable receipt even after process termination. Never bind a
    // different login's key, a short drama shot or a direct-provider job to this studio.
    private var unconfirmedJob: WuMindLocalWork? {
        if !useManagedGateway {
            return pendingOwnClips.first
        }
        return worksStore.works.first {
            $0.params["studio"] == "single_clip" && $0.isInProgress && $0.canQueryVideo &&
            $0.ownerID == worksStore.currentOwnerID && $0.videoSubmission?.matches(
                gateway: wmStore.gatewayBaseURL, accountID: wmStore.managedAccountID, idempotencyKey: $0.idempotencyKey
            ) == true
        }
    }
    private var pendingOwnClips: [WuMindLocalWork] {
        guard !useManagedGateway else { return [] }
        let owner = worksStore.currentOwnerID
        return worksStore.works.filter {
            $0.ownerID == owner && $0.ownClipReceipt?.owner == owner && $0.isInProgress &&
            $0.params["channel"] == "own_api" && $0.params["studio"] == "single_clip"
        }
    }
    private var generationNotice: String? {
        if let errorMessage { return errorMessage }
        guard !isGenerating, let work = unconfirmedJob else { return nil }
        if let message = work.errorMessage { return message }
        return work.upstreamJobID == nil ? "请先核实原任务是否被受理。" : "已记录原任务，恢复进度不会重复提交。"
    }
    private var progress: AIVideoTool.ProgressUpdate? {
        get { sessionStore.progress }
        nonmutating set { sessionStore.progress = newValue }
    }
    private var clips: [GeneratedClip] {
        get { sessionStore.clips }
        nonmutating set { sessionStore.clips = newValue }
    }
    private var activePlayer: AVPlayer? {
        get { sessionStore.activePlayer }
        nonmutating set { sessionStore.activePlayer = newValue }
    }
    private var activeClipID: UUID? {
        get { sessionStore.activeClipID }
        nonmutating set { sessionStore.activeClipID = newValue }
    }
    private var errorMessage: String? {
        get { sessionStore.errorMessage }
        nonmutating set { sessionStore.errorMessage = newValue }
    }
    private var generateTask: Task<Void, Never>? {
        get { sessionStore.generateTask }
        nonmutating set { sessionStore.generateTask = newValue }
    }

    init() {
        var configured = Set(AIProvider.allCases.filter { Keychain.providerChatAPIKey($0) != nil })
        let openAIUsesRelay = AIProviderEndpoints.resolvedAIHubMixConnection()?.isSafeAggregatorHost == true
        if openAIUsesRelay { configured.insert(.openAI) }
        let savedID = UserDefaults.standard.string(forKey: Self.lastModelKey)
        let chosen = AIVideoTool.preferredModel(
            configuredProviders: configured,
            lastSelectedID: savedID,
            openAIUsesRelay: openAIUsesRelay
        )
        _fallbackModel = State(initialValue: chosen)
        _durationSeconds = State(initialValue: chosen.defaultDuration)
    }

    private var canvasBg: Color { WuMindStudioTheme.cinemaBG }
    private var cardBg: Color { WuMindStudioTheme.cinemaSurface }

    private var useManagedGateway: Bool {
        wmStore.channel == .managed
    }

    private var openAIUsesRelay: Bool {
        AIProviderEndpoints.resolvedAIHubMixConnection()?.isSafeAggregatorHost == true
    }

    private var ownAPIModels: [AIVideoTool.Model] {
        AIVideoTool.videoChoices(discovered: discoveredModels)
    }

    private var activeManagedVideoModel: WuMindCatalogModel? {
        let list = wmStore.enabledManagedVideoModels
        if !managedSelectedVideoID.isEmpty {
            return list.first(where: { $0.id == managedSelectedVideoID })
        }
        let healthy = list.filter {
            let lower = $0.id.lowercased()
            let probe = $0.probeStatus.lowercased()
            return probe != "failed" && probe != "auth_failed" && probe != "unavailable"
                && !lower.contains("seedance-1-0-pro-fast")
        }
        let pool = healthy.isEmpty ? list : healthy
        return pool.first(where: { $0.id.lowercased().contains("seedance-1-5-pro") })
            ?? pool.first(where: { $0.id.lowercased().contains("seedance-2-0-mini") })
            ?? pool.first(where: { $0.id.lowercased().contains("wan3.0-video") })
            ?? pool.first(where: { $0.id.lowercased().contains("kling-v3-omni") })
            ?? pool.first
    }

    private var activeModelID: String {
        if useManagedGateway { return activeManagedVideoModel?.id ?? "" }
        return klingID ?? model.id
    }

    private var activeModelDisplayName: String {
        if useManagedGateway { return activeManagedVideoModel?.displayName ?? "内置视频模型暂不可用" }
        if let klingID { return "可灵官方 · " + klingID }
        return model.displayName
    }

    /// Valid durations strictly matched to the selected model (e.g. Sora 2 -> [4, 8, 12], Wan 2.6 -> [5, 8, 10]).
    private var validDurations: [Int] {
        if useManagedGateway, let secs = activeManagedVideoModel?.supportedParams?.seconds, !secs.isEmpty {
            return secs
        }
        if klingID != nil { return WuMindDramaVideoEngine.kling.supportedDurations }
        return model.supportedDurations
    }

    private var validResolutions: [AIVideoTool.Resolution] {
        if useManagedGateway, let supported = activeManagedVideoModel?.supportedParams?.supportedResolutions, !supported.isEmpty {
            let mapped = supported.compactMap { AIVideoTool.Resolution(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
            if !mapped.isEmpty { return mapped }
        }
        return AIVideoTool.Resolution.allCases
    }

    private var supportsNativeSound: Bool {
        useManagedGateway && activeManagedVideoModel?.supportedParams?.supportsNativeAudio == true
    }

    private var validAspects: [AIVideoTool.AspectRatio] {
        if useManagedGateway, let sizes = activeManagedVideoModel?.supportedParams?.sizes, !sizes.isEmpty {
            return AIVideoTool.AspectRatio.allCases.filter { ratio in
                YongVideoPolicy.size(aspect: ratio, resolution: resolution, advertised: sizes) != nil
            }
        }
        if activeModelID.lowercased().contains("sora") {
            return [.landscape16x9, .portrait9x16]
        }
        if klingID != nil { return WuMindDramaVideoEngine.kling.supportedAspectRatios }
        return model.supportedAspectRatios
    }

    private var hasKey: Bool {
        useManagedGateway ? (wmStore.hasGatewayURL && activeManagedVideoModel != nil) : ownRoute != nil
    }
    private var hasAnyDramaKey: Bool {
        WuMindDramaVideoEngine.allCases.contains { WuMindShortDramaStore.shared.isEngineConfigured($0) }
    }
    private var canSubmit: Bool {
        !isGenerating && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        studioModeSwitcher

                        if studioMode == .shortDrama {
                            WuMindShortDramaView(showingAPIConfig: $showingDramaAPIConfig)
                        } else {
                            if !hasKey {
                                missingKeyCard
                            }

                            if let notice = generationNotice {
                                errorBanner(notice)
                            }

                            if isGenerating {
                                generatingHUD
                                    .id("video.progress")
                            }

                            if !recentJobBadges.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(recentJobBadges.prefix(6), id: \.id) { badge in
                                            HStack(spacing: 5) {
                                                Circle()
                                                    .fill(badge.status == "完成" ? Color.green : (badge.status == "失败" ? Color.red : DS.Palette.accent))
                                                    .frame(width: 7, height: 7)
                                                Text("\(badge.model) · \(badge.status)")
                                                    .font(.footnote.weight(.medium))
                                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                                            .overlay(Capsule().strokeBorder(WuMindStudioTheme.cinemaBorder, lineWidth: 0.7))
                                        }
                                    }
                                }
                            }

                            if clips.isEmpty && !isGenerating {
                                emptyStage
                            } else if !clips.isEmpty {
                                Text("作品画廊")
                                    .font(DS.Font.headline)
                                    .accessibilityAddTraits(.isHeader)
                                LazyVStack(spacing: DS.Space.m) {
                                    ForEach(clips) { clip in
                                        clipCard(clip)
                                    }
                                }
                            }
                        }
                    }
                    .padding(DS.Space.m)
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(YongAmbientCanvas())
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if studioMode == .singleClip {
                        generateBar
                    }
                }
                .onChange(of: isGenerating) { active in
                    if active {
                        withAnimation { proxy.scrollTo("video.progress", anchor: .top) }
                    }
                }
            }

            if let toastMessage {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(toastMessage).font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                    .padding(.top, 10)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(5)
            }
        }
        .studioEditorKeyboard()
        .navigationTitle("视频")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(WuMindStudioTheme.cinemaBG, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        showingHistory = true
                    } label: {
                        Label("历史", systemImage: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityIdentifier("ai.video.history")

                    if !useManagedGateway {
                        Button {
                            if studioMode == .shortDrama {
                                showingDramaAPIConfig = true
                            } else {
                                configureOwnRoute()
                            }
                        } label: {
                            let configured = (studioMode == .shortDrama) ? hasAnyDramaKey : hasKey
                            Image(systemName: configured ? "key.fill" : "key.slash.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(configured ? .green : .orange)
                        }
                        .accessibilityLabel(studioMode == .shortDrama ? "短剧接口配置" : "配置服务商 Key")
                        .accessibilityIdentifier("ai.video.keyConfig")
                    }
                }
            }
        }
        .background(
            Color.clear
                .photosPicker(isPresented: $showingRefPhotoPicker, selection: $pickedRefPhotoItem, matching: .images)
                .photosPicker(isPresented: $showingLastFramePicker, selection: $pickedLastFrameItem, matching: .images)
        )
        .onChange(of: pickedRefPhotoItem) { item in
            guard let item else { return }
            handlePickedReferencePhoto(item)
        }
        .onChange(of: pickedLastFrameItem) { item in
            guard let item else { return }
            handlePickedLastFramePhoto(item)
        }
        .sheet(isPresented: $showingCameraCapture) {
            WuMindFirstFrameCameraPicker { image in
                if let uri = WuMindCharacterVaultStore.jpegDataURI(from: image) {
                    refImageDataURI = uri
                    refThumbnail = image
                    showToast("随手实拍已设为首帧，可直接画运动轨迹！")
                    Haptics.success()
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showingMotionBrushSheet) {
            WuMindMotionBrushSheet(
                backgroundImage: refThumbnail,
                modelID: activeManagedVideoModel?.id ?? model.id,
                officialCapabilities: wmStore.officialCapabilities,
                payload: $motionBrushPayload
            )
        }
        .sheet(isPresented: $showingCameraControlSheet) {
            WuMindCameraControlSheet(
                modelID: activeManagedVideoModel?.id ?? model.id,
                officialCapabilities: wmStore.officialCapabilities,
                control: $cameraControl6Axis
            )
        }
        .sheet(item: $extendTargetClip) { clip in
            WuMindLipSyncExtendSheet(
                mode: .extend,
                sourceTitle: String(clip.prompt.prefix(24)),
                localVideoURL: clip.fileURL,
                sourceJobID: clip.videoJobOrigin?.jobID,
                defaultDialogue: "",
                defaultModelID: activeManagedVideoModel?.id ?? model.id,
                defaultResolution: resolution.rawValue,
                defaultAspectRatio: clip.aspect.rawValue,
                onSubmitExtend: { extPrompt, extSeconds, lastFrameURI in
                    await runClipExtend(source: clip, prompt: extPrompt, seconds: extSeconds, lastFrameURI: lastFrameURI)
                },
                onSubmitLipSync: { text, voiceID, speed in
                    await runClipLipSync(source: clip, text: text, voiceID: voiceID, speed: speed)
                }
            )
        }
        .sheet(item: $lipSyncTargetClip) { clip in
            WuMindLipSyncExtendSheet(
                mode: .lipSync,
                sourceTitle: String(clip.prompt.prefix(24)),
                localVideoURL: clip.fileURL,
                sourceJobID: clip.videoJobOrigin?.jobID,
                defaultDialogue: "",
                defaultModelID: activeManagedVideoModel?.id ?? model.id,
                defaultResolution: resolution.rawValue,
                defaultAspectRatio: clip.aspect.rawValue,
                onSubmitExtend: { extPrompt, extSeconds, lastFrameURI in
                    await runClipExtend(source: clip, prompt: extPrompt, seconds: extSeconds, lastFrameURI: lastFrameURI)
                },
                onSubmitLipSync: { text, voiceID, speed in
                    await runClipLipSync(source: clip, text: text, voiceID: voiceID, speed: speed)
                }
            )
        }
        .sheet(isPresented: $showingAdvancedSheet) {
            videoAdvancedSheet
        }
        .fullScreenCover(isPresented: $showingGenerationStage, onDismiss: {
            if stageOwner == WuMindWorksStore.shared.currentOwnerID, !isGenerating,
               let clip = clips.first, clip.id != stagePreviousClipID {
                play(clip)
            }
        }) {
            let clip = clips.first.flatMap { $0.id == stagePreviousClipID ? nil : $0 }
            WuMindVideoGenerationStage(
                prompt: stagePrompt,
                isRunning: isGenerating,
                progress: progress?.percent,
                jobID: activeJobID,
                asset: clip?.fileURL,
                notice: generationNotice,
                onStop: { sessionStore.cancelGeneration() }
            )
            .onChange(of: WuMindWorksStore.shared.currentOwnerID) { owner in
                if owner != stageOwner { showingGenerationStage = false }
            }
        }
        .sheet(isPresented: $showingHistory) {
            WuMindWorksView(initialFilter: .video, onRetryWork: { failed in
                studioMode = .singleClip
                prompt = failed.prompt
            })
        }
        .sheet(isPresented: $showingOfficialKling, onDismiss: { clampParametersForActiveModel() }) {
            WuMindShortDramaAPISheet(focusedEngine: .kling, singleClip: true)
        }
        .sheet(isPresented: $showingRelay) {
            AIHubMixConnectionSheet { errorMessage = nil }
        }
        .sheet(isPresented: $showingDramaAPIConfig) {
            WuMindShortDramaAPISheet()
        }
        .sheet(item: $configuringProvider) { provider in
            ProviderKeyView(provider: provider) { _ in }
        }
        .task(id: useManagedGateway) {
            if useManagedGateway && wmStore.hasGatewayURL {
                try? await wmStore.syncManagedGatewayConfig()
                await wmStore.refreshOfficialCapabilities()
            }
            clampParametersForActiveModel()
        }
        .onAppear {
            clampParametersForActiveModel()
            resumePendingManagedJob()
        }
        .onChange(of: activeModelID) { _ in clampParametersForActiveModel() }
        .onChange(of: resolution) { _ in clampParametersForActiveModel() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { resumePendingManagedJob() }
        }
        .onDisappear {
            // Pause local video playback preview when leaving view, but NEVER cancel an active
            // video submission or polling task — returning to Launcher Home preserves all running tasks.
            sessionStore.activePlayer?.pause()
        }
        .alert("仍有视频任务待确认", isPresented: $showingNewTaskConfirm) {
            Button("另建任务，接受可能再次扣费", role: .destructive) {
                startGeneration(confirmedPendingID: confirmedPendingWorkID)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原任务可能仍在生成。另建任务将单独计费。请先核对服务商记录和账单。")
        }
        .confirmationDialog(
            "确认视频生成费用",
            isPresented: $showingHighCostConfirm,
            titleVisibility: .visible
        ) {
            Button("确认按当前配置生成", role: .destructive) {
                startGeneration(bypassCostWarning: true, confirmedPendingID: confirmedPendingWorkID)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(pendingHighCostMessage)
        }
    }

    private func clampParametersForActiveModel() {
        if !validDurations.contains(durationSeconds), let first = validDurations.first {
            durationSeconds = first
        }
        if !validResolutions.contains(resolution), let first = validResolutions.first {
            resolution = first
        }
        if !validAspects.contains(aspect), let first = validAspects.first {
            aspect = first
        }
    }

    private func syncOwnAPIVideoModels() {
        guard !isSyncingModels else { return }
        isSyncingModels = true
        syncStatusNote = "正在同步账号可用视频模型…"
        Task {
            let owner = worksStore.currentOwnerID
            let session = wmStore.managedSessionID
            var found: [AIVideoTool.Model] = []
            let tool = AIVideoTool()
            if let relay = AIProviderEndpoints.resolvedAIHubMixConnection(), relay.isSafeAggregatorHost {
                if let list = try? await tool.discoverVideoModels(provider: .openAI, apiKey: relay.apiKey, baseURL: relay.baseURL) {
                    found.append(contentsOf: list)
                }
            } else if let openAIKey = Keychain.providerChatAPIKey(.openAI), !openAIKey.isEmpty {
                if let list = try? await tool.discoverVideoModels(
                    provider: .openAI,
                    apiKey: openAIKey,
                    baseURL: AIProviderEndpoints.baseURL(for: .openAI)
                ) {
                    found.append(contentsOf: list)
                }
            }
            if let geminiKey = Keychain.providerChatAPIKey(.gemini), !geminiKey.isEmpty {
                if let list = try? await tool.discoverVideoModels(
                    provider: .gemini,
                    apiKey: geminiKey,
                    baseURL: AIProviderEndpoints.baseURL(for: .gemini)
                ) {
                    found.append(contentsOf: list)
                }
            }
            guard owner == worksStore.currentOwnerID, session == wmStore.managedSessionID, !useManagedGateway else {
                isSyncingModels = false
                return
            }
            if !found.isEmpty { discoveredModels = found }
            if found.isEmpty {
                syncStatusNote = "未拉取到额外视频模型，请检查中转/官方 Key 与网络"
            } else {
                syncStatusNote = "已同步 \(found.count) 个当前账号可用视频模型"
                Haptics.success()
            }
            isSyncingModels = false
        }
    }

    private var studioModeSwitcher: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(StudioMode.allCases) { mode in
                let selected = studioMode == mode
                Button {
                    promptFocused = false
                    studioMode = mode
                    Haptics.select()
                } label: {
                    Label(mode.title, systemImage: mode.icon)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(selected ? Color.black : WuMindStudioTheme.cinemaTextSecondary)
                        .background(selected ? WuMindStudioTheme.klingLimeStart : Color.clear, in: Capsule(style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("ai.video.mode.\(mode.rawValue)")
            }
        }
        .padding(3)
        .background(WuMindStudioTheme.cinemaTrack, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
    }

    private var videoAdvancedSheet: some View {
        NavigationStack {
            Form {
                Section("视频通道与分辨率") {
                    qualityOptions

                    let channel = useManagedGateway
                        ? (wmStore.isBillingExempt ? "Yong 内置 · 免扣费" : "Yong 内置通道")
                        : (ownRoute?.label ?? "请配置个人凭据")
                    LabeledContent("当前通道", value: channel)

                    Button(useManagedGateway ? "切换至自有 Key" : "改用 Yong 内置通道") {
                        Haptics.select()
                        wmStore.setChannel(useManagedGateway ? .ownAPI : .managed)
                        errorMessage = nil
                    }
                    .disabled(isGenerating)

                    if !useManagedGateway {
                        Button {
                            syncOwnAPIVideoModels()
                        } label: {
                            HStack {
                                Text(isSyncingModels ? "正在同步可用视频模型…" : "同步账号可用视频模型")
                                if isSyncingModels {
                                    Spacer()
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    }
                    if let syncStatusNote, !useManagedGateway {
                        Text(syncStatusNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("首尾帧与音效") {
                    if supportsNativeSound { Toggle("生成原生音效 / 环境音", isOn: $nativeAudioEnabled) }
                    else if useManagedGateway { Text("此型号未声明原生音效支持。").foregroundStyle(.secondary) }
                    else { Text("原生音效以服务商模型默认能力为准。").foregroundStyle(.secondary) }
                    TextField("尾帧画面引导（可选）", text: $tailFrameHint, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityHint("描述最后一个画面，例如定格在夕阳下的海面。")
                }

                Section("反向提示词（避免元素）") {
                    TextField("例如：抖动闪烁、畸形人物、水印字幕", text: $negativePrompt, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityLabel("画面中需要避免的元素")
                }
            }
            .studioEditorKeyboard()
            .navigationTitle("高级视频设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingAdvancedSheet = false }
                }
            }
        }
    }

    private func parameterRow(_ title: String, value: String) -> some View {
        LabeledContent {
            HStack(spacing: DS.Space.xs) {
                Text(value)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
        } label: {
            Text(title)
        }
        .font(.subheadline)
        .padding(.vertical, DS.Space.xxs)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var ownSetupHint: String {
        if let klingID { return drama.klingIssue(model: klingID) ?? "请核对可灵配置" }
        if model.requiresOpenAIRelay { return "请配置 AIHubMix 中转专用 Key" }
        return "请配置 \(model.provider.displayName) API Key"
    }

    @ViewBuilder private var qualityOptions: some View {
        if klingID != nil {
            Picker("可灵档位", selection: $drama.klingMode) {
                Text("标准 std").tag("std")
                Text("高品质 pro").tag("pro")
            }
            .disabled(isGenerating || drama.isBatchShooting || drama.activeShotGenerationID != nil)
        } else {
            Picker("分辨率", selection: $resolution) {
                ForEach(validResolutions) { res in Text(res.displayLabel).tag(res) }
            }
        }
    }

    @ViewBuilder private var ownModelChoices: some View {
        Menu("可灵官方 · 直连") {
            Button("设置官方凭据和区域") { showingOfficialKling = true }
            let extra = drama.klingModelName
            let ids = KlingOfficialVideoClient.modelIDs
            let all = ids.contains(extra) || !KlingOfficialVideoClient.validModelID(extra) ? ids : [extra] + ids
            ForEach(all, id: \.self) { id in
                Button {
                    sessionStore.selectOfficialKling(id)
                    clampParametersForActiveModel()
                    if drama.klingIssue(model: id) != nil { showingOfficialKling = true }
                } label: {
                    Label(id, systemImage: id == klingID ? "checkmark" : "film")
                }
            }
        }
        ForEach([false, true], id: \.self) { relay in
            Section(relay ? "AIHubMix 中转" : "服务商直连") {
                ForEach(ownAPIModels.filter { $0.requiresOpenAIRelay == relay }, id: \.videoChoiceID) { item in
                    Button {
                        sessionStore.selectOwnModel(item)
                        UserDefaults.standard.set(item.id, forKey: Self.lastModelKey)
                        clampParametersForActiveModel()
                    } label: {
                        let ready = relay ? openAIUsesRelay : Keychain.providerChatAPIKey(item.provider) != nil
                        Label(item.displayName + (ready ? "" : "（待配 Key）"),
                              systemImage: item == model && klingID == nil ? "checkmark" : "film")
                    }
                }
            }
        }
    }

    private var missingKeyCard: some View {
        AppSectionCard {
            Label(useManagedGateway ? "内置视频通道暂不可用" : ownSetupHint,
                  systemImage: useManagedGateway ? "exclamationmark.circle" : "key")
                .font(DS.Font.headline)
            if useManagedGateway {
                Text("请联系管理员检查内置网关及可用视频模型。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("切换至自有通道") {
                    Haptics.tap()
                    wmStore.setChannel(.ownAPI)
                    clampParametersForActiveModel()
                }
                .disabled(isGenerating)
                .frame(minHeight: 44)
            } else {
                Button("配置服务商 Key") { configureOwnRoute() }
                    .frame(minHeight: 44)
            }
        }
    }

    private var emptyStage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVideoInspirations.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showVideoInspirations ? "chevron.down" : "sparkles")
                        .font(.caption.weight(.semibold))
                    Text(showVideoInspirations ? "收起镜头灵感示例" : "查看镜头灵感示例")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, DS.Space.s)
                .frame(minHeight: 40)
                .background(cardBg, in: RoundedRectangle(cornerRadius: DS.Radius.m))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).strokeBorder(WuMindStudioTheme.cinemaBorder))
            }
            .buttonStyle(.plain)

            if showVideoInspirations {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 290 : 146), spacing: DS.Space.xs)], spacing: DS.Space.xs) {
                    ForEach(Self.inspirations) { card in
                        Button {
                            Haptics.tap()
                            prompt = card.prompt
                            promptFocused = true
                        } label: {
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                Label(card.title, systemImage: card.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(card.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(DS.Space.s)
                            .background(cardBg, in: RoundedRectangle(cornerRadius: DS.Radius.m))
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).strokeBorder(WuMindStudioTheme.cinemaBorder))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var generatingHUD: some View {
        Button {
            if stageOwner == WuMindWorksStore.shared.currentOwnerID {
                showingGenerationStage = true
            } else {
                presentGenerationStage(prompt: unconfirmedJob?.prompt ?? prompt)
            }
        } label: {
            HStack(spacing: 12) {
                ProgressView().tint(.primary)
                Text("视频生成中").font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "arrow.up.right")
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(cardBg, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ai.video.openGeneration")
    }

    private func presentGenerationStage(prompt: String) {
        stagePrompt = prompt
        stagePreviousClipID = clips.first?.id
        stageOwner = WuMindWorksStore.shared.currentOwnerID
        activePlayer?.pause()
        showingGenerationStage = true
    }

    private func clipCard(_ clip: GeneratedClip) -> some View {
        let ratio: CGFloat = {
            switch clip.aspect {
            case .portrait9x16: return 9.0 / 16.0
            case .landscape16x9: return 16.0 / 9.0
            case .square1x1: return 1
            }
        }()
        return AppSectionCard {
            if activeClipID == clip.id, let player = activePlayer {
                VideoPlayer(player: player)
                    .aspectRatio(ratio, contentMode: .fit)
                    .frame(maxHeight: 380)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Button {
                    play(clip)
                } label: {
                    VideoClipPoster(url: clip.fileURL)
                        .aspectRatio(ratio, contentMode: .fit)
                        .frame(maxHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.m))
                        .accessibilityLabel("播放成片")
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }

            Text(clip.prompt)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(3)

            HStack(spacing: 8) {
                Text("\(clip.modelName) · \(clip.aspect.displayLabel) · \(clip.duration)s · \(String(format: "%.1fs", clip.elapsedSeconds))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        saveVideoToAlbum(clip.fileURL)
                    } label: {
                        Label("存相册", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    ShareLink(item: clip.fileURL) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    Button {
                        prompt = clip.prompt
                        promptFocused = true
                        showToast("已填入提示词，可修改后二创")
                    } label: {
                        Label("二创", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    Button {
                        extendTargetClip = clip
                        Haptics.tap()
                    } label: {
                        Label("续写+5s", systemImage: "plus.rectangle.on.rectangle")
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    Button {
                        lipSyncTargetClip = clip
                        Haptics.tap()
                    } label: {
                        Label("对口型", systemImage: "mouth")
                    }
                    .buttonStyle(YongSecondaryButtonStyle(compact: true))

                    Button {
                        WuMindShortDramaStore.shared.importClipAsShot(
                            videoURL: clip.fileURL,
                            prompt: clip.prompt,
                            modelID: clip.modelName,
                            durationSeconds: Double(clip.duration)
                        )
                        showToast("已导入短剧分镜")
                        Haptics.success()
                    } label: {
                        Label("导入短剧", systemImage: "film")
                    }
                    .buttonStyle(YongPrimaryButtonStyle(compact: true))
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: unconfirmedJob != nil ? "wifi.exclamationmark" : "exclamationmark.triangle.fill")
                    .foregroundStyle(WuMindStudioTheme.dangerRed)
                VStack(alignment: .leading, spacing: 3) {
                    if let pending = unconfirmedJob {
                        Text(pending.upstreamJobID.map { "暂时无法确认 · 任务号 \($0)" } ?? "视频提交结果待确认")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                    }
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !isGenerating {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(unconfirmedJob == nil ? "重新发起（新任务）" : "另建任务（可能再次扣费）") {
                            if let pending = unconfirmedJob {
                                confirmedPendingWorkID = pending.id
                                showingNewTaskConfirm = true
                            } else {
                                startGeneration()
                            }
                        }
                        .buttonStyle(YongSecondaryButtonStyle(compact: true, destructive: true))
                    }
                    if pendingOwnClips.count > 1 {
                        Menu("查询其他原任务") {
                            ForEach(pendingOwnClips) { work in
                                Button(work.modelID + " · " + String(work.title.prefix(15))) { resumeOwnClip(work) }
                            }
                        }
                    }
                    if unconfirmedJob == nil && !useManagedGateway && klingID == nil && openAIUsesRelay && model.id.lowercased().hasPrefix("sora-") {
                        if let wan = AIVideoTool.models.first(where: { $0.id == "wan2.6-t2v" }) {
                            Button("改用通义万相 Wan 2.6") {
                                sessionStore.selectOwnModel(wan)
                                UserDefaults.standard.set(wan.id, forKey: Self.lastModelKey)
                                clampParametersForActiveModel()
                                errorMessage = nil
                            }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        }
                        if let veo = AIVideoTool.models.first(where: { $0.id == "veo-3.1-fast-generate-preview" }) {
                            Button("改用 Veo 3.1 Fast") {
                                sessionStore.selectOwnModel(veo)
                                UserDefaults.standard.set(veo.id, forKey: Self.lastModelKey)
                                clampParametersForActiveModel()
                                errorMessage = nil
                            }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WuMindStudioTheme.dangerSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(WuMindStudioTheme.dangerBorder, lineWidth: 0.5)
        )
    }

    private var generateBar: some View {
        let pending = unconfirmedJob
        let activeEstText: String? = {
            guard useManagedGateway, let m = activeManagedVideoModel, m.unitPriceYuan > 0 else { return nil }
            let est = m.estimatedVideoCostYuan(seconds: durationSeconds, resolution: resolution.rawValue)
            return String(format: "¥%.2f", est)
        }()
        return YongFloatingComposerSurface(cornerRadius: 22, padding: 12) {
            // Top Row (IMG_4636 exact): [ + 首帧 ] ⇄ [ + 尾帧 ] + @资产 + 拍摄
            YongKeyframePairBar(
                firstImage: refThumbnail,
                lastImage: lastFrameThumbnail,
                firstLabel: "首帧",
                lastLabel: "尾帧",
                onTapFirst: {
                    promptFocused = false
                    showingRefPhotoPicker = true
                },
                onTapLast: {
                    promptFocused = false
                    showingLastFramePicker = true
                },
                onClearFirst: {
                    refImageDataURI = nil
                    refThumbnail = nil
                },
                onClearLast: {
                    lastFrameDataURI = nil
                    lastFrameThumbnail = nil
                },
                onSwap: {
                    swap(&refImageDataURI, &lastFrameDataURI)
                    swap(&refThumbnail, &lastFrameThumbnail)
                }
            ) {
                HStack(spacing: 6) {
                    Menu {
                        if vaultStore.assets.isEmpty {
                            Text("角色资产库暂无角色（可先在「资产」创建）")
                        } else {
                            Button("不使用角色资产") { selectedCharacterAssetID = nil }
                            ForEach(vaultStore.assets) { asset in
                                Button {
                                    selectedCharacterAssetID = asset.id
                                    if refImageDataURI == nil, let img = WuMindCharacterVaultStore.decodeUIImage(from: asset.primaryPortraitBase64) {
                                        refImageDataURI = asset.primaryPortraitBase64
                                        refThumbnail = img
                                    }
                                    showToast("已引用「\(asset.name)」（\(asset.turnaroundCount) 视角锁脸）")
                                    Haptics.select()
                                } label: {
                                    Label("\(asset.name)（\(asset.turnaroundCount)/3 视角）", systemImage: selectedCharacterAssetID == asset.id ? "checkmark" : "person.crop.circle")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("@")
                                .font(.system(size: 13, weight: .bold))
                            Text(selectedCharacterAsset?.name ?? "资产")
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selectedCharacterAsset != nil ? WuMindStudioTheme.accent : WuMindStudioTheme.cinemaTextPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(WuMindStudioTheme.klingTileFill, in: Capsule(style: .continuous))
                        .overlay(Capsule().stroke(selectedCharacterAsset != nil ? WuMindStudioTheme.accent.opacity(0.5) : WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                    }
                    .tint(WuMindStudioTheme.cinemaTextPrimary)

                    Button {
                        promptFocused = false
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showingCameraCapture = true
                        } else {
                            showingRefPhotoPicker = true
                        }
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .frame(width: 32, height: 32)
                            .background(WuMindStudioTheme.klingTileFill, in: Circle())
                            .overlay(Circle().stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("随手实拍照片设为首帧")
                }
            }

            // Middle: clean multi-line prompt field + inline AI enhancer
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    "描述你想生成的画面… 可点 @ 快速引用角色资产",
                    text: $sessionStore.prompt,
                    axis: .vertical
                )
                .lineLimit(2...5)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .focused($promptFocused)
                .accessibilityLabel("镜头描述")
                .accessibilityIdentifier("ai.video.prompt")

                VStack(spacing: 6) {
                    Button {
                        enhanceVideoPromptWithAI()
                    } label: {
                        Group {
                            if isEnhancingPrompt {
                                ProgressView().controlSize(.mini).tint(WuMindStudioTheme.accent)
                            } else {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .frame(width: 30, height: 30)
                        .background(WuMindStudioTheme.klingTileFill, in: Circle())
                        .overlay(Circle().stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.65))
                        .foregroundStyle(WuMindStudioTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(isGenerating || isEnhancingPrompt || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("AI 润色视频提示词")

                    if promptFocused {
                        Button { promptFocused = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: 12))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                .frame(width: 30, height: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("收起键盘")
                        .accessibilityIdentifier("ai.video.dismissKeyboard")
                    }
                }
            }
            .padding(.top, 2)

            // Bottom Toolbar (IMG_4636 exact): hairline pills + sliders + Electric-Lime Generate CTA
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Menu {
                            if useManagedGateway {
                                ForEach(wmStore.groupedManagedVideoModelSections) { section in
                                    Section(section.title) {
                                        ForEach(section.models) { m in
                                            Button {
                                                managedSelectedVideoID = m.id
                                                clampParametersForActiveModel()
                                            } label: {
                                                let iconName = section.id == "economy" ? "bolt.fill" : (section.id == "flagship" ? "sparkles" : "film")
                                                Label("\(m.displayName)（\(m.pricingSummary(forResolution: resolution.rawValue))）",
                                                      systemImage: m.id == activeModelID ? "checkmark" : iconName)
                                            }
                                        }
                                    }
                                }
                            } else {
                                ownModelChoices
                            }
                        } label: {
                            videoPill(icon: "cube.transparent", text: activeModelDisplayName)
                        }
                        .tint(WuMindStudioTheme.cinemaTextPrimary)
                        .disabled(isGenerating)
                        .accessibilityIdentifier("ai.video.model")

                        Menu {
                            qualityOptions
                            Section("画幅比例") {
                                ForEach(validAspects) { ratio in
                                    Button {
                                        aspect = ratio
                                        Haptics.select()
                                    } label: {
                                        Label(ratio.displayLabel, systemImage: aspect == ratio ? "checkmark" : "aspectratio")
                                    }
                                }
                            }
                            Section("时长") {
                                ForEach(validDurations, id: \.self) { sec in
                                    Button {
                                        durationSeconds = sec
                                        Haptics.select()
                                    } label: {
                                        Label("\(sec) 秒", systemImage: durationSeconds == sec ? "checkmark" : "timer")
                                    }
                                }
                            }
                        } label: {
                            videoPill(
                                icon: "slider.vertical.3",
                                text: "\(qualityLabel)·\(aspect.rawValue)·\(durationSeconds)s",
                                highlighted: resolution != .sd480
                            )
                        }
                        .tint(WuMindStudioTheme.cinemaTextPrimary)
                        .accessibilityIdentifier("ai.video.resolution")

                        Menu {
                            Button {
                                promptFocused = false
                                showingMotionBrushSheet = true
                            } label: {
                                Label(motionBrushPayload.isEmpty ? "运动笔刷" : "运动笔刷（\(motionBrushPayload.strokeCount)轨）", systemImage: "scribble.variable")
                            }
                            Button {
                                promptFocused = false
                                showingCameraControlSheet = true
                            } label: {
                                Label(cameraControl6Axis.isNeutral ? "6 轴运镜" : "6 轴运镜（已调）", systemImage: "camera.aperture")
                            }
                            Button {
                                Haptics.select()
                                nativeAudioEnabled.toggle()
                            } label: {
                                Label(supportsNativeSound && nativeAudioEnabled ? "原生音效：开" : "原生音效：关", systemImage: supportsNativeSound && nativeAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                            }
                            .disabled(!supportsNativeSound)
                            Button {
                                promptFocused = false
                                showingAdvancedSheet = true
                            } label: {
                                Label("负向提示词 / 高级参数", systemImage: "gearshape")
                            }
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle((!motionBrushPayload.isEmpty || !cameraControl6Axis.isNeutral) ? WuMindStudioTheme.accent : WuMindStudioTheme.cinemaTextPrimary)
                                .frame(width: 34, height: 34)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                        }
                        .tint(WuMindStudioTheme.cinemaTextPrimary)
                        .accessibilityLabel("高级视频与运镜设置")
                    }
                }

                Button {
                    if let pending {
                        resumeUnconfirmedJob(pending)
                    } else {
                        startGeneration()
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isGenerating {
                            ProgressView().controlSize(.mini).tint(Color.black)
                        }
                        Text(isGenerating ? "生成中" : (pending == nil ? (activeEstText.map { "生成 \($0)" } ?? "生成") : "恢复进度"))
                    }
                    .frame(minHeight: 16)
                }
                .buttonStyle(YongPrimaryButtonStyle())
                .disabled(isGenerating || (pending == nil && !canSubmit))
                .accessibilityIdentifier("ai.video.generate")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
    }

    private func videoPill(icon: String, text: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(highlighted ? WuMindStudioTheme.accent : WuMindStudioTheme.cinemaTextPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 34)
        .background(
            highlighted ? WuMindStudioTheme.accent.opacity(0.14) : WuMindStudioTheme.klingTileFill,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(highlighted ? WuMindStudioTheme.accent.opacity(0.45) : WuMindStudioTheme.klingRimBorder, lineWidth: 0.7)
        )
    }

    private func handlePickedReferencePhoto(_ item: PhotosPickerItem) {
        Task { @MainActor in
            defer { pickedRefPhotoItem = nil }
            guard let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty else {
                showToast("读取首帧参考图失败")
                return
            }
            let prepared = await Task.detached(priority: .userInitiated) { () -> (String, UIImage)? in
                guard let image = UIImage(data: raw) else { return nil }
                let maxSide: CGFloat = 1024
                let origW = image.size.width * image.scale
                let origH = image.size.height * image.scale
                let scale = min(1.0, maxSide / max(1, max(origW, origH)))
                let target = CGSize(width: max(1, (origW * scale).rounded()), height: max(1, (origH * scale).rounded()))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: target))
                }
                guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
                return ("data:image/jpeg;base64,\(jpeg.base64EncodedString())", resized)
            }.value
            guard let (uri, thumb) = prepared else {
                showToast("参考图格式不支持")
                return
            }
            self.refImageDataURI = uri
            self.refThumbnail = thumb
            showToast("已载入图生视频首帧参考图")
        }
    }

    private func enhanceVideoPromptWithAI() {
        let base = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !isEnhancingPrompt else { return }
        isEnhancingPrompt = true
        Task { @MainActor in
            defer { isEnhancingPrompt = false }
            do {
                let res = try await wmStore.runStatelessChat(
                    messages: [AIProviderMessage(role: .user, text: base)],
                    systemPrompt: "你是电影级 AI 视频分镜提示词总监。请将用户的简短想法润色为可直接用于 Sora/Veo/可灵/Seedance 的中文视频提示词（包含主体动作、运镜方式、光影色调与氛围）。只输出提示词本身，不要解释或加引号。",
                    deepThinking: false
                )
                let improved = res.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !improved.isEmpty {
                    prompt = improved
                    showToast("视频提示词已润色")
                    Haptics.success()
                }
            } catch {
                showToast("润色未完成，请稍后重试")
                Haptics.warning()
            }
        }
    }

    private func saveVideoToAlbum(_ url: URL) {
        guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path) else {
            showToast("该视频格式暂不支持直接存入相册")
            return
        }
        VideoAlbumSaver.save(path: url.path) { ok in
            showToast(ok ? "视频已保存到系统相册" : "保存失败，请在设置开启相册权限")
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }

    private func startGeneration(bypassCostWarning: Bool = false, confirmedPendingID: String? = nil) {
        if let pending = unconfirmedJob, pending.id != confirmedPendingID {
            resumeUnconfirmedJob(pending)
            return
        }
        let baseTrimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isGenerating, !baseTrimmed.isEmpty else { return }
        var effectivePrompt = baseTrimmed
        if let motionDirective = cameraMotion.directive {
            effectivePrompt += motionDirective
        }
        let cleanTail = tailFrameHint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTail.isEmpty {
            effectivePrompt += "，结尾镜头过渡到：\(cleanTail)"
        }
        let cleanNeg = negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanNeg.isEmpty {
            effectivePrompt += "，避免：\(cleanNeg)"
        }
        let trimmed = effectivePrompt
        let submittedRef = refImageDataURI
        let submittedLastFrame = lastFrameDataURI
        let submittedCharacterRefs = selectedCharacterAsset?.allReferenceImagesBase64 ?? []
        let submittedCameraControl: WuMindCameraControl6Axis? = cameraControl6Axis.isNeutral ? nil : cameraControl6Axis
        let submittedMotionBrush: WuMindMotionBrushPayload? = motionBrushPayload.isEmpty ? nil : motionBrushPayload
        let submittedSound = supportsNativeSound && nativeAudioEnabled

        promptFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        clampParametersForActiveModel()
        let selectedAspect = aspect
        let selectedDuration = durationSeconds
        let selectedResolution = resolution
        let idemKey = "vid-\(UUID().uuidString.prefix(12))"

        if useManagedGateway {
            guard wmStore.hasGatewayURL, let managedModel = activeManagedVideoModel else {
                errorMessage = "内置视频通道暂不可用，请联系管理员检查网关及视频模型。"
                return
            }
            if let issue = YongVideoPolicy.issue(model: managedModel, first: submittedRef != nil, last: submittedLastFrame != nil,
                                                 references: submittedCharacterRefs.count) {
                errorMessage = issue
                return
            }
            guard let sizeStr = YongVideoPolicy.size(aspect: selectedAspect, resolution: selectedResolution,
                                                     advertised: managedModel.supportedParams?.sizes) else {
                errorMessage = "该型号没有匹配当前画幅的尺寸，请调整分辨率或更换型号。"
                return
            }
            let est = managedModel.estimatedVideoCostYuan(seconds: selectedDuration, resolution: selectedResolution.rawValue)
            let estUSD = managedModel.estimatedVideoUpstreamUSD(seconds: selectedDuration, resolution: selectedResolution.rawValue)
            let priceKey = "managed|\(wmStore.managedSessionID)|\(managedModel.id)|\(selectedResolution.rawValue)|\(selectedDuration)|\(est)|\(selectedAspect.rawValue)|\(sizeStr)|\(submittedSound)|\(wmStore.isBillingExempt)"
            if !bypassCostWarning || priceApproval != priceKey {
                let usdPart = estUSD.map { String(format: "（上游约 $%.2f）", $0) } ?? ""
                let estimate = wmStore.isBillingExempt ? "管理员免扣费" :
                    (est > 0 ? String(format: "预计 ¥%.2f", est) + usdPart : "当前无法估价，可能产生费用")
                pendingHighCostMessage = "Yong 内置 · \(managedModel.displayName) · \(selectedResolution.rawValue) · \(sizeStr) · \(selectedDuration) 秒 · \(submittedSound ? "原生音效" : "不请求音效")。\(estimate)。"
                priceApproval = priceKey
                confirmedPendingWorkID = confirmedPendingID
                showingHighCostConfirm = true
                return
            }
            priceApproval = nil
            let gateway = wmStore.gatewayBaseURL
            startManagedRun(gateway: gateway, title: baseTrimmed, prompt: trimmed, modelID: managedModel.id,
                            modelName: managedModel.displayName, seconds: selectedDuration, aspect: selectedAspect,
                            resolution: selectedResolution, size: sizeStr, key: idemKey, estimate: est) { token in
                try await WuMindGatewayClient().submitManagedVideo(
                    gatewayURL: gateway,
                    userToken: token,
                    modelID: managedModel.id,
                    prompt: trimmed,
                    seconds: selectedDuration,
                    size: sizeStr,
                    idempotencyKey: idemKey,
                    inputReference: submittedRef,
                    lastFrame: submittedLastFrame,
                    referenceImages: submittedCharacterRefs,
                    soundEnabled: submittedSound,
                    resolution: selectedResolution.rawValue,
                    aspectRatio: selectedAspect.rawValue,
                    cameraControl: submittedCameraControl,
                    motionBrush: submittedMotionBrush,
                    returnLastFrame: true
                )
            }
            return
        }

        guard let route = ownRoute else {
            errorMessage = ownSetupHint
            configureOwnRoute()
            return
        }
        guard submittedLastFrame == nil, submittedCharacterRefs.isEmpty, submittedCameraControl == nil,
              submittedMotionBrush == nil, submittedRef == nil || klingID != nil else {
            errorMessage = "所选自有接口不支持当前素材或运镜。可灵官方支持单张首帧，其他自有接口支持文字。请调整后再生成。"
            return
        }
        let priceKey = route.binding("\(worksStore.currentOwnerID)|\(selectedDuration)|\(selectedAspect.rawValue)|\(qualityLabel)|\(submittedRef != nil)")
        guard bypassCostWarning, priceApproval == priceKey else {
            let destination = URL(string: route.endpoint)?.host ?? route.label
            pendingHighCostMessage = "\(route.label) · \(route.modelID) · \(qualityLabel) · \(selectedDuration) 秒。\n\(destination) 将接收\(submittedRef == nil ? "文字" : "首帧和文字")。本机无法核实单价，由服务商按实际用量扣费。"
            priceApproval = priceKey
            confirmedPendingWorkID = confirmedPendingID
            showingHighCostConfirm = true
            return
        }
        priceApproval = nil
        sessionStore.startOwnClip(route: route, prompt: trimmed, aspect: selectedAspect, duration: selectedDuration,
                                  resolution: selectedResolution, firstFrame: submittedRef, key: idemKey)
        if isGenerating { presentGenerationStage(prompt: trimmed) }
    }

    private func resumeOwnClip(_ work: WuMindLocalWork) {
        guard pendingOwnClips.contains(where: { $0.id == work.id }), !isGenerating else { return }
        sessionStore.resumeOwnClip(work)
        if isGenerating { presentGenerationStage(prompt: work.prompt) }
    }

    /// Generation, continuation and lip-sync must all persist the same recovery
    /// record before the first POST. Only this path is allowed to call submit.
    @discardableResult
    private func startManagedRun(
        gateway: String, title: String, prompt: String, modelID: String, modelName: String,
        seconds: Int, aspect: AIVideoTool.AspectRatio, resolution: AIVideoTool.Resolution,
        size: String? = nil, key: String, showStage: Bool = true, estimate: Double? = nil,
        submit: @escaping @MainActor (String) async throws -> WuMindManagedVideoJob
    ) -> Task<Void, Never> {
        let initialSession = wmStore.managedSessionID
        var params = [
            "seconds": String(seconds), "resolution": resolution.rawValue, "aspect": aspect.rawValue,
            "modelName": modelName, "channel": "managed", "studio": "single_clip"
        ]
        params["size"] = size
        let badgeKey = "WRK-\(UUID().uuidString.prefix(12).uppercased())"
        recentJobBadges.insert((id: badgeKey, model: modelName, status: "生成中"), at: 0)
        if recentJobBadges.count > 6 { recentJobBadges.removeLast(recentJobBadges.count - 6) }

        errorMessage = nil
        isGenerating = true
        activeJobID = nil
        progress = .init(stage: "正在通过 Yong 网关提交视频任务…", percent: 5, elapsedSeconds: 0)
        if showStage { presentGenerationStage(prompt: prompt) }

        generateTask?.cancel()
        let task = Task {
            defer { finishManagedRun(workID: badgeKey) }
            let token: String
            do {
                token = try await wmStore.ensureManagedAccount()
                guard !Task.isCancelled, useManagedGateway, wmStore.gatewayBaseURL == gateway,
                      wmStore.managedSessionToken == token, wmStore.managedSessionID == initialSession else {
                    throw WuMindGatewayClient.GatewayError.unauthorized
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                return
            }
            // Resolve the account first: initial registration can change the owner of the works index.
            let accountID = wmStore.managedAccountID
            let session = wmStore.managedSessionID
            let work = worksStore.recordSubmittedTask(
                id: badgeKey, workType: .video, title: String(title.prefix(40)),
                prompt: prompt, modelID: modelID,
                params: params,
                status: "queued", progress: 5, idempotencyKey: key, syncToCloud: false
            )
            guard worksStore.prepareManagedVideoSubmission(
                id: work.id, gateway: gateway, accountID: accountID, idempotencyKey: key
            ) else {
                let message = "无法保存视频任务记录，尚未提交。请检查本机存储空间和账号。"
                worksStore.failWork(id: work.id, errorMessage: message, syncToCloud: false)
                errorMessage = message
                return
            }
            worksStore.recordAmounts(work, estimate: estimate)
            sessionStore.activeWorkID = work.id
            let submitted: WuMindManagedVideoJob
            do {
                submitted = try await submit(token)
                guard submitted.id.hasPrefix("VID-"), submitted.id.count > 4 else {
                    throw WuMindGatewayClient.GatewayError.invalidResponse
                }
            } catch {
                guard !Task.isCancelled, sessionStore.activeWorkID == work.id, work.ownerID == worksStore.currentOwnerID,
                      wmStore.managedSessionID == session, wmStore.managedSessionToken == token else { return }
                if let outcome = YongModelHealth.Outcome.gateway(error) {
                    wmStore.observeManaged(.init(key: work.id, model: modelID, capability: .video, outcome: outcome), session: session)
                }
                if WuMindManagedVideoSubmission.isDefinitiveRejection(error) {
                    let message = error.localizedDescription
                    worksStore.failWork(id: work.id, errorMessage: message, syncToCloud: false)
                    errorMessage = message
                } else {
                    let message = "未收到完整的提交结果。任务可能已受理，请恢复查询，不会重复提交。"
                    worksStore.markStatusUnconfirmed(id: work.id, upstreamJobID: nil, message: message)
                }
                Haptics.warning()
                return
            }
            guard !Task.isCancelled, sessionStore.activeWorkID == work.id, work.ownerID == worksStore.currentOwnerID,
                  wmStore.gatewayBaseURL == gateway, wmStore.managedAccountID == accountID,
                  wmStore.managedSessionID == session, wmStore.managedSessionToken == token else { return }
            activeJobID = submitted.id
            worksStore.updateProgress(
                id: work.id, status: "in_progress", progress: max(10, submitted.progress ?? 10),
                upstreamJobID: submitted.id,
                videoJobOrigin: .init(gateway: gateway, accountID: accountID, jobID: submitted.id)
            )
            guard submitted.model == modelID else {
                let hint = "网关返回了不同的型号，请在作品详情核对原任务。未重复提交。"
                worksStore.markStatusUnconfirmed(id: work.id, upstreamJobID: submitted.id, message: hint)
                wmStore.observeManaged(.init(key: work.id, model: modelID, capability: .video, outcome: .mismatch), session: session)
                errorMessage = hint
                return
            }
            worksStore.recordAmounts(work, reserved: submitted.reservedYuan, final: submitted.billing)
            if submitted.isFailed {
                let message = submitted.error ?? "云端已确认视频生成失败。"
                worksStore.failWork(id: work.id, errorMessage: message, syncToCloud: false)
                errorMessage = message
                return
            }
            await pollAndDownloadManagedVideo(work)
        }
        generateTask = task
        return task
    }

    private func resumePendingManagedJob() {
        if useManagedGateway, let job = unconfirmedJob, !isGenerating { resumeUnconfirmedJob(job) }
    }

    private func resumeUnconfirmedJob(_ work: WuMindLocalWork) {
        guard !isGenerating, work.id == unconfirmedJob?.id else { return }
        if !useManagedGateway { resumeOwnClip(work); return }
        errorMessage = nil
        isGenerating = true
        activeJobID = work.upstreamJobID
        sessionStore.activeWorkID = work.id
        progress = .init(stage: "正在恢复查询原任务…", percent: work.progress, elapsedSeconds: Date().timeIntervalSince(work.createdAt))
        presentGenerationStage(prompt: work.prompt)
        generateTask?.cancel()
        generateTask = Task {
            defer { finishManagedRun(workID: work.id) }
            await pollAndDownloadManagedVideo(work)
        }
    }

    private func finishManagedRun(workID: String) {
        guard !Task.isCancelled else { return }
        sessionStore.activeWorkID = nil
        isGenerating = false
        progress = nil
        if let idx = recentJobBadges.firstIndex(where: { $0.id == workID }) {
            let pending = worksStore.works.contains { $0.id == workID && $0.isInProgress }
            recentJobBadges[idx].status = pending ? "待确认" : (errorMessage == nil ? "完成" : "失败")
        }
    }

    /// Both an unacknowledged POST and a known job resume through the same GET-only path.
    private func pollAndDownloadManagedVideo(_ work: WuMindLocalWork) async {
        let selectionSession = wmStore.managedSessionID
        while !Task.isCancelled && sessionStore.activeWorkID == work.id {
            let result = await worksStore.refreshInProgressVideoWork(work, fromStudio: true)
            guard !Task.isCancelled, sessionStore.activeWorkID == work.id,
                  work.ownerID == worksStore.currentOwnerID, selectionSession == wmStore.managedSessionID else { return }
            guard let result else {
                errorMessage = "暂时无法确认云端进度，请在原账号和网关恢复查询。"
                return
            }
            activeJobID = result.upstreamJobID
            if result.isFailed {
                wmStore.observeManaged(.init(key: work.id, model: work.modelID, capability: .video, outcome: .interrupted),
                                       session: selectionSession)
            }
            if result.isStatusUnknown || result.isFailed {
                errorMessage = result.isFailed ? result.errorMessage : nil
                Haptics.warning()
                return
            }
            let elapsed = Date().timeIntervalSince(work.createdAt)
            if result.isCompleted, let fileURL = worksStore.localAssetURL(for: result) {
                wmStore.observeManaged(.init(key: work.id, model: work.modelID, capability: .video,
                                             outcome: result.modelID == work.modelID ? .delivered : .mismatch),
                                       session: selectionSession)
                let clip = GeneratedClip(
                    prompt: work.prompt,
                    modelName: work.params["modelName"] ?? work.modelID,
                    aspect: AIVideoTool.AspectRatio(rawValue: work.params["aspect"] ?? "") ?? .landscape16x9,
                    duration: Int(work.params["seconds"] ?? "") ?? 5,
                    fileURL: fileURL, elapsedSeconds: elapsed, videoJobOrigin: result.videoJobOrigin
                )
                errorMessage = nil
                clips.insert(clip, at: 0)
                if !showingGenerationStage { play(clip) }
                sessionStore.activeWorkID = nil
                Haptics.success()
                try? await wmStore.refreshManagedAccount()
                return
            }
            guard result.isInProgress else { return }
            progress = .init(stage: "视频渲染中（\(result.progress)%）…", percent: result.progress, elapsedSeconds: elapsed)
            do { try await Task.sleep(nanoseconds: 4_000_000_000) }
            catch { return }
        }
    }

    private func play(_ clip: GeneratedClip) {
        activePlayer?.pause()
        let player = AVPlayer(url: clip.fileURL)
        activePlayer = player
        activeClipID = clip.id
        player.play()
    }

    private func handlePickedLastFramePhoto(_ item: PhotosPickerItem) {
        Task { @MainActor in
            defer { pickedLastFrameItem = nil }
            guard let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty else {
                showToast("读取尾帧参考图失败")
                return
            }
            let prepared = await Task.detached(priority: .userInitiated) { () -> (String, UIImage)? in
                guard let image = UIImage(data: raw) else { return nil }
                let maxSide: CGFloat = 1024
                let origW = image.size.width * image.scale
                let origH = image.size.height * image.scale
                let scale = min(1.0, maxSide / max(1, max(origW, origH)))
                let target = CGSize(width: max(1, (origW * scale).rounded()), height: max(1, (origH * scale).rounded()))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: target))
                }
                guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
                return ("data:image/jpeg;base64,\(jpeg.base64EncodedString())", resized)
            }.value
            guard let (uri, thumb) = prepared else {
                showToast("尾帧图格式不支持")
                return
            }
            self.lastFrameDataURI = uri
            self.lastFrameThumbnail = thumb
            showToast("已载入图生视频尾帧参考图")
        }
    }

    private func runClipExtend(
        source: GeneratedClip,
        prompt extendPrompt: String,
        seconds extendSeconds: Int,
        lastFrameURI: String?
    ) async -> String? {
        let clean = extendPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = clean.isEmpty ? "自然延续上一镜头动作、光影与构图：\(source.prompt)" : clean
        return await runClipEdit(source: source, text: prompt, seconds: max(4, min(10, extendSeconds)),
                                 lastFrame: lastFrameURI, lipSync: nil)
    }

    private func runClipLipSync(
        source: GeneratedClip,
        text: String,
        voiceID: String,
        speed: Double
    ) async -> String? {
        guard source.videoJobOrigin != nil else { return "请先选择内置网关生成的视频，再执行对口型。" }
        let dialogue = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dialogue.isEmpty else { return "请输入对口型台词。" }
        return await runClipEdit(source: source, text: dialogue, seconds: source.duration,
                                 lastFrame: nil, lipSync: (voiceID, speed))
    }

    private func runClipEdit(
        source: GeneratedClip, text: String, seconds: Int, lastFrame: String?,
        lipSync: (voice: String, speed: Double)?
    ) async -> String? {
        guard useManagedGateway, wmStore.hasGatewayURL else { return "请先启用内置视频网关。" }
        guard !isGenerating, unconfirmedJob == nil else {
            return "已有视频任务正在处理或待确认，请返回视频页查询原任务，避免重复扣费。"
        }
        let gateway = wmStore.gatewayBaseURL
        if let origin = source.videoJobOrigin,
           !origin.matches(gateway: gateway, accountID: wmStore.managedAccountID, jobID: origin.jobID) {
            return "请切回生成该视频时的账号和网关。"
        }
        let sourceID = source.videoJobOrigin?.jobID
        let modelID = lipSync == nil ? activeManagedVideoModel?.id ?? managedSelectedVideoID : "kling-lip-sync"
        let displayName = lipSync == nil ? activeManagedVideoModel?.displayName ?? modelID : "可灵对口型"
        let key = (lipSync == nil ? "ext-" : "lip-") + UUID().uuidString
        let operation = lipSync == nil ? "续写" : "对口型"
        let selectedResolution = resolution
        let previous = clips.first?.id
        let task = startManagedRun(
            gateway: gateway, title: "\(operation) · \(text)", prompt: text, modelID: modelID,
            modelName: displayName, seconds: seconds, aspect: source.aspect, resolution: selectedResolution,
            key: key, showStage: false
        ) { token in
            let client = WuMindGatewayClient()
            if let lipSync {
                return try await client.submitManagedVideoLipSync(
                    gatewayURL: gateway, userToken: token, sourceJobID: sourceID, videoURL: nil,
                    text: text, voiceID: lipSync.voice, voiceSpeed: lipSync.speed, audioURL: nil, idempotencyKey: key
                )
            }
            return try await client.submitManagedVideoExtend(
                gatewayURL: gateway, userToken: token, sourceJobID: sourceID, modelID: modelID,
                prompt: text, seconds: seconds, resolution: selectedResolution.rawValue,
                aspectRatio: source.aspect.rawValue, lastFrameImage: lastFrame, idempotencyKey: key
            )
        }
        await task.value
        guard !task.isCancelled else { return "已停止等待。请在原账号的作品库核对任务。" }
        guard let clip = clips.first, clip.id != previous else {
            return generationNotice ?? "请在作品库查询原任务。"
        }
        showToast("已完成\(operation)")
        return nil
    }
}

private struct VideoClipPoster: View {
    let url: URL
    @State private var still: CGImage?

    var body: some View {
        Rectangle()
            .fill(Color.black)
            .overlay {
                if let still {
                    Image(decorative: still, scale: 1)
                        .resizable()
                        .scaledToFit()
                }
            }
            .overlay {
                Image(systemName: "play.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(.black.opacity(0.65), in: Circle())
            }
            .task(id: url) {
                still = nil
                guard url.isFileURL else { return }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 720, height: 720)
                let frame = try? await generator.image(at: .zero)
                if !Task.isCancelled { still = frame?.image }
            }
    }
}

/// Quiet, full-screen progress canvas shared by a chat video and the single-shot studio.
/// A missing progress value stays indeterminate. The video controls never control remote work.
@MainActor
struct WuMindVideoGenerationStage: View {
    let prompt: String
    let isRunning: Bool
    let progress: Int?
    var jobID: String? = nil
    let asset: URL?
    let notice: String?
    let onStop: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var muted = true
    @State private var confirmingStop = false

    private var estimate: Int? {
        guard isRunning, asset == nil, let progress, (1..<100).contains(progress) else { return nil }
        return progress
    }

    private var stageBackground: some View {
        ZStack {
            Color(white: 0.045)
            Canvas { context, size in
                var dots = Path()
                let step: CGFloat = 17
                for y in stride(from: CGFloat(5), to: size.height, by: step) {
                    for x in stride(from: CGFloat(5), to: size.width, by: step) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
                    }
                }
                context.fill(dots, with: .color(.white.opacity(0.22)))
            }
            LinearGradient(colors: [.black.opacity(0.1), .clear, .black.opacity(0.4)],
                           startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            stageBackground
                .ignoresSafeArea()

            VStack(spacing: 14) {
                HStack {
                    Label("Yong", systemImage: "sparkles")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRunning ? "收起，继续生成" : "关闭视频")
                    .accessibilityIdentifier("wumind.video.stage.close")
                }

                Group {
                    if let player {
                        WuMindStagePlayerSurface(player: player)
                            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)) { _ in
                                isPlaying = false
                                player.seek(to: .zero)
                            }
                    } else if let notice, !isRunning {
                        Text(notice)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(6)
                            .accessibilityIdentifier("wumind.video.stage.notice")
                    } else if !isRunning {
                        Text("未取得可播放成片").foregroundStyle(.secondary)
                    } else {
                        Color.clear.accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Button {
                            guard let player else { return }
                            if isPlaying { player.pause() } else { player.play() }
                            isPlaying.toggle()
                        } label: {
                            Image(systemName: isPlaying || player == nil ? "pause.fill" : "play.fill")
                                .frame(width: 46, height: 44)
                        }
                        .accessibilityLabel(isPlaying ? "暂停播放" : "播放成片")
                        Button {
                            muted.toggle()
                            player?.isMuted = muted
                        } label: {
                            Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
                                .frame(width: 46, height: 44)
                        }
                        .accessibilityLabel(muted ? "打开声音" : "静音")
                    }
                    .buttonStyle(.plain)
                    .opacity(player == nil ? 0.35 : 1)
                    .disabled(player == nil)
                    .background(.white.opacity(0.12), in: Capsule())

                    Spacer(minLength: 4)
                    if asset == nil, isRunning {
                        Text(estimate.map { "≈\($0)%" } ?? "生成中")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(.white.opacity(0.12), in: Capsule())
                            .accessibilityIdentifier("wumind.video.stage.status")
                        if onStop != nil {
                            Button("取消") { confirmingStop = true }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(.white.opacity(0.12), in: Capsule())
                                .accessibilityIdentifier("wumind.video.stage.stop")
                        }
                    } else if let asset {
                        ShareLink(item: asset) {
                            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                        }
                        .background(.white.opacity(0.12), in: Capsule())
                        .accessibilityLabel("分享视频")
                    }
                }
                if let jobID, !jobID.isEmpty {
                    Text("任务号 " + jobID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("wumind.video.stage.jobID")
                }
                if let estimate {
                    ProgressView(value: Double(estimate), total: 100)
                        .tint(.white)
                        .accessibilityLabel("预计生成进度")
                } else if asset == nil, isRunning {
                    ProgressView().progressViewStyle(.linear).tint(.white)
                        .accessibilityLabel("正在生成，暂无准确进度")
                }

                HStack(spacing: 10) {
                    Text(prompt)
                        .multilineTextAlignment(.leading)
                        .font(.subheadline)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("wumind.video.stage.prompt")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.white.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 760)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .task(id: asset) {
            player?.pause()
            player = asset.map { AVPlayer(url: $0) }
            player?.isMuted = muted
            player?.play()
            isPlaying = player != nil
        }
        .onDisappear { player?.pause() }
        .alert("停止等待视频？", isPresented: $confirmingStop) {
            Button("停止等待", role: .destructive) { onStop?(); dismiss() }
            Button("继续生成", role: .cancel) {}
        } message: {
            Text("已提交的云端任务可能继续运行，停止等待不会再次提交任务。")
        }
    }
}

@MainActor
struct WuMindChatVideoStage: View {
    let workID: String
    @ObservedObject private var works = WuMindWorksStore.shared
    @ObservedObject private var chat = WuMindStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let work = works.works.first(where: { $0.id == workID && $0.workType == .video }) {
            let running = chat.activeTurnID != nil &&
                chat.activeConversation?.turns.contains { $0.id == chat.activeTurnID && $0.chatBuildWorkID == workID } == true
            WuMindVideoGenerationStage(
                prompt: work.prompt,
                isRunning: running,
                progress: nil,
                jobID: work.upstreamJobID,
                asset: works.localAssetURL(for: work),
                notice: work.errorMessage,
                onStop: running ? { chat.stopGeneration() } : nil
            )
        } else {
            Color.black.ignoresSafeArea().task { dismiss() }
        }
    }
}

private struct WuMindStagePlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        guard let layer = view.layer as? AVPlayerLayer else { return }
        layer.videoGravity = .resizeAspect
        layer.player = player
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}

@MainActor
private final class VideoAlbumSaver: NSObject {
    private let completion: (Bool) -> Void

    private init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    static func save(path: String, completion: @escaping (Bool) -> Void) {
        let helper = VideoAlbumSaver(completion: completion)
        let retained = Unmanaged.passRetained(helper).toOpaque()
        UISaveVideoAtPathToSavedPhotosAlbum(
            path,
            helper,
            #selector(handleVideoSave(_:didFinishSavingWithError:contextInfo:)),
            retained
        )
    }

    @objc nonisolated private func handleVideoSave(
        _ videoPath: String,
        didFinishSavingWithError error: Error?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        let succeeded = (error == nil)
        let pointerBits = contextInfo.map { UInt(bitPattern: $0) }
        Task { @MainActor in
            guard let bits = pointerBits, let ptr = UnsafeMutableRawPointer(bitPattern: bits) else { return }
            let saver = Unmanaged<VideoAlbumSaver>.fromOpaque(ptr).takeRetainedValue()
            saver.completion(succeeded)
        }
    }
}

private struct WuMindFirstFrameCameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: WuMindFirstFrameCameraPicker
        init(_ parent: WuMindFirstFrameCameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage) {
                parent.onCapture(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
