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
    private typealias UnconfirmedManagedVideoJob = AIVideoStudioSessionStore.UnconfirmedManagedVideoJob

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
    @State private var studioMode: StudioMode = .singleClip
    @State private var showingDramaAPIConfig = false
    @State private var showingHistory = false
    @State private var showingAdvancedSheet = false
    @State private var showingGenerationStage = false
    @State private var stagePrompt = ""
    @State private var stagePreviousClipID: UUID?
    @State private var stageOwner: String?
    @State private var model: AIVideoTool.Model
    @State private var isSyncingModels = false
    @State private var syncStatusNote: String? = nil
    @State private var aspect: AIVideoTool.AspectRatio = .landscape16x9
    @State private var durationSeconds = 5
    @State private var resolution: AIVideoTool.Resolution = .sd480
    @State private var configuringProvider: AIProvider?
    @State private var showingHighCostConfirm = false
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
    private var unconfirmedJob: UnconfirmedManagedVideoJob? {
        get { sessionStore.unconfirmedJob }
        nonmutating set { sessionStore.unconfirmedJob = newValue }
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
        let configured = Set(AIProvider.allCases.filter { Keychain.providerChatAPIKey($0) != nil })
        let openAIUsesRelay = AIProviderToolHTTP.isOpenAICompatibleRelay(AIProviderEndpoints.baseURL(for: .openAI))
        let savedID = UserDefaults.standard.string(forKey: Self.lastModelKey)
        let chosen = AIVideoTool.preferredModel(
            configuredProviders: configured,
            lastSelectedID: savedID,
            openAIUsesRelay: openAIUsesRelay
        )
        _model = State(initialValue: chosen)
        _durationSeconds = State(initialValue: chosen.defaultDuration)
    }

    private var canvasBg: Color { WuMindStudioTheme.cinemaBG }
    private var cardBg: Color { WuMindStudioTheme.cinemaSurface }

    private var useManagedGateway: Bool {
        wmStore.channel == .managed
    }

    private var openAIUsesRelay: Bool {
        AIProviderToolHTTP.isOpenAICompatibleRelay(AIProviderEndpoints.baseURL(for: .openAI))
    }

    private var ownAPIModels: [AIVideoTool.Model] {
        let builtIn = AIVideoTool.availableBuiltInModels(openAIUsesRelay: openAIUsesRelay)
        guard !discoveredModels.isEmpty else { return builtIn }
        var seen = Set(builtIn.map(\.id))
        var merged = builtIn
        for extra in discoveredModels where seen.insert(extra.id).inserted {
            merged.append(extra)
        }
        return merged
    }

    private var activeManagedVideoModel: WuMindCatalogModel? {
        let list = wmStore.enabledManagedVideoModels
        if let hit = list.first(where: { $0.id == managedSelectedVideoID }) { return hit }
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
        return model.id
    }

    private var activeModelDisplayName: String {
        if useManagedGateway { return activeManagedVideoModel?.displayName ?? "内置视频模型暂不可用" }
        return model.displayName
    }

    /// Valid durations strictly matched to the selected model (e.g. Sora 2 -> [4, 8, 12], Wan 2.6 -> [5, 8, 10]).
    private var validDurations: [Int] {
        if useManagedGateway, let secs = activeManagedVideoModel?.supportedParams?.seconds, !secs.isEmpty {
            return secs
        }
        return model.supportedDurations
    }

    private var validResolutions: [AIVideoTool.Resolution] {
        if useManagedGateway, let supported = activeManagedVideoModel?.supportedParams?.supportedResolutions, !supported.isEmpty {
            let mapped = supported.compactMap { AIVideoTool.Resolution(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
            if !mapped.isEmpty { return mapped }
        }
        return AIVideoTool.Resolution.allCases
    }

    private var validAspects: [AIVideoTool.AspectRatio] {
        if useManagedGateway, let sizes = activeManagedVideoModel?.supportedParams?.sizes, !sizes.isEmpty {
            var out: [AIVideoTool.AspectRatio] = []
            if sizes.contains(where: { $0 == "854x480" || $0 == "1280x720" || $0 == "1920x1080" || $0 == "1792x1024" }) {
                out.append(.landscape16x9)
            }
            if sizes.contains(where: { $0 == "480x854" || $0 == "720x1280" || $0 == "1080x1920" || $0 == "1024x1792" }) {
                out.append(.portrait9x16)
            }
            if !out.isEmpty { return out }
        }
        if activeModelID.lowercased().contains("sora") {
            return [.landscape16x9, .portrait9x16]
        }
        return model.supportedAspectRatios
    }

    private var hasKey: Bool {
        useManagedGateway ? (wmStore.hasGatewayURL && activeManagedVideoModel != nil) : (Keychain.providerChatAPIKey(model.provider) != nil)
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

                            if let errorMessage {
                                errorBanner(errorMessage)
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
                                                    .font(.caption2.weight(.medium))
                                                    .lineLimit(1)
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
                .background(canvasBg.ignoresSafeArea())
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
        .navigationTitle("视频")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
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
                                configuringProvider = model.provider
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
                sourceJobID: nil,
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
                sourceJobID: nil,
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
                notice: errorMessage,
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
        .onChange(of: scenePhase) { phase in
            if phase == .active { resumePendingManagedJob() }
        }
        .onDisappear {
            // Pause local video playback preview when leaving view, but NEVER cancel an active
            // video submission or polling task — returning to Launcher Home preserves all running tasks.
            sessionStore.activePlayer?.pause()
        }
        .confirmationDialog(
            "高价视频生成确认",
            isPresented: $showingHighCostConfirm,
            titleVisibility: .visible
        ) {
            Button("改用最省钱模型（480p）") {
                if let cheapest = wmStore.enabledManagedVideoModels.first {
                    managedSelectedVideoID = cheapest.id
                }
                resolution = .sd480
                clampParametersForActiveModel()
                Haptics.select()
            }
            Button("确认按当前配置生成", role: .destructive) {
                startGeneration(bypassCostWarning: true)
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
        if !validAspects.contains(aspect), let first = validAspects.first {
            aspect = first
        }
        if !validResolutions.contains(resolution), let first = validResolutions.first {
            resolution = first
        }
    }

    private func syncOwnAPIVideoModels() {
        guard !isSyncingModels else { return }
        isSyncingModels = true
        syncStatusNote = "正在同步账号可用视频模型…"
        Task {
            var found: [AIVideoTool.Model] = []
            let tool = AIVideoTool()
            if let openAIKey = Keychain.providerChatAPIKey(.openAI), !openAIKey.isEmpty {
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
            discoveredModels = found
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
                        .background(selected ? Color.white : Color.clear, in: Capsule(style: .continuous))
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
                    Picker("分辨率", selection: $resolution) {
                        ForEach(AIVideoTool.Resolution.allCases) { res in
                            Text(res.displayLabel).tag(res)
                        }
                    }

                    let channel = useManagedGateway
                        ? (wmStore.isBillingExempt ? "Yong 内置 · 免扣费" : "Yong 内置通道")
                        : (AIProviderEndpoints.displayHost(for: model.provider) ?? "官方直连")
                    LabeledContent("当前通道", value: channel)

                    Button(useManagedGateway ? "切换至自有 Key" : "改用 Yong 内置通道") {
                        Haptics.select()
                        wmStore.setChannel(useManagedGateway ? .ownAPI : .managed)
                        errorMessage = nil
                    }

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
                    Toggle("生成原生音效 / 环境音", isOn: $nativeAudioEnabled)
                    TextField("尾帧画面引导（可选，如：最终定格在夕阳海面全景）", text: $tailFrameHint, axis: .vertical)
                        .lineLimit(2...3)
                }

                Section("反向提示词（避免元素）") {
                    TextField("例如：抖动闪烁、畸形人物、水印字幕", text: $negativePrompt, axis: .vertical)
                        .lineLimit(2...3)
                }
            }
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

    private var missingKeyCard: some View {
        AppSectionCard {
            Label(useManagedGateway ? "内置视频通道暂不可用" : "尚未配置 \(model.provider.displayName) API Key",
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
                .frame(minHeight: 44)
            } else {
                Button("配置服务商 Key") { configuringProvider = model.provider }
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
                    .lineLimit(1)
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
                        Label("导入短剧", systemImage: "clapperboard")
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
                        Text("暂时无法确认 · 任务号 \(pending.jobID)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                    }
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !isGenerating {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if unconfirmedJob == nil && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("重新发起（新任务）") {
                            startGeneration()
                        }
                        .buttonStyle(YongSecondaryButtonStyle(compact: true, destructive: true))
                    }
                    if unconfirmedJob == nil && !useManagedGateway && openAIUsesRelay && model.id.lowercased().hasPrefix("sora-") {
                        if let wan = AIVideoTool.models.first(where: { $0.id == "wan2.6-t2v" }) {
                            Button("改用通义万相 Wan 2.6") {
                                model = wan
                                UserDefaults.standard.set(wan.id, forKey: Self.lastModelKey)
                                clampParametersForActiveModel()
                                errorMessage = nil
                            }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                        }
                        if let veo = AIVideoTool.models.first(where: { $0.id == "veo-3.1-fast-generate-preview" }) {
                            Button("改用 Veo 3.1 Fast") {
                                model = veo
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
        VStack(spacing: 8) {
            // Optional slim I2V reference image strip
            if let refThumbnail {
                HStack(spacing: 10) {
                    Image(uiImage: refThumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityLabel("首帧参考图预览")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("图生视频首帧已就绪")
                            .font(.caption.weight(.semibold))
                        if !tailFrameHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("尾帧引导：\(tailFrameHint)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        self.refImageDataURI = nil
                        self.refThumbnail = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("移除首帧参考图")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Horizontal control pill bar: Model / Aspect / Duration / I2V / Camera / Audio / Advanced
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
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
                            ForEach(ownAPIModels) { item in
                                Button {
                                    model = item
                                    UserDefaults.standard.set(item.id, forKey: Self.lastModelKey)
                                    clampParametersForActiveModel()
                                } label: {
                                    let configured = Keychain.providerChatAPIKey(item.provider) != nil
                                    Label(
                                        "\(item.displayName)\(configured ? "" : "（待配 Key）")",
                                        systemImage: item.id == model.id ? "checkmark" : "film"
                                    )
                                }
                            }
                        }
                    } label: {
                        videoPill(icon: "film", text: activeModelDisplayName)
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("ai.video.model")

                    Menu {
                        ForEach(validResolutions) { res in
                            Button {
                                resolution = res
                                Haptics.select()
                            } label: {
                                if useManagedGateway, let m = activeManagedVideoModel, m.pricingMode == "per_second" {
                                    let rate = m.perSecondYuan(forResolution: res.rawValue)
                                    Label(
                                        String(format: "%@（¥%.2f/秒）", res.displayLabel, rate),
                                        systemImage: resolution == res ? "checkmark" : "sparkles.rectangle.stack"
                                    )
                                } else {
                                    Label(res.displayLabel, systemImage: resolution == res ? "checkmark" : "sparkles.rectangle.stack")
                                }
                            }
                        }
                    } label: {
                        videoPill(
                            icon: "sparkles.rectangle.stack",
                            text: resolution.rawValue,
                            highlighted: resolution != .sd480
                        )
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("ai.video.resolution")

                    Menu {
                        ForEach(validAspects) { ratio in
                            Button(ratio.displayLabel) { aspect = ratio }
                        }
                    } label: {
                        videoPill(icon: aspect == .portrait9x16 ? "rectangle.portrait" : "rectangle", text: aspect.displayLabel)
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("ai.video.aspect")

                    Menu {
                        ForEach(validDurations, id: \.self) { sec in
                            Button("\(sec) 秒") { durationSeconds = sec }
                        }
                    } label: {
                        videoPill(icon: "timer", text: "\(durationSeconds)s")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("ai.video.duration")

                    Button {
                        promptFocused = false
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showingCameraCapture = true
                        } else {
                            showingRefPhotoPicker = true
                        }
                    } label: {
                        videoPill(
                            icon: "camera.fill",
                            text: "随手实拍",
                            highlighted: false
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("随手实拍照片设为首帧")

                    Button {
                        promptFocused = false
                        showingRefPhotoPicker = true
                    } label: {
                        videoPill(
                            icon: refImageDataURI == nil ? "photo.badge.plus" : "photo.fill",
                            text: refImageDataURI == nil ? "首帧图" : "已选首帧",
                            highlighted: refImageDataURI != nil
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择图生视频首帧参考图")

                    Button {
                        promptFocused = false
                        showingLastFramePicker = true
                    } label: {
                        videoPill(
                            icon: lastFrameDataURI == nil ? "photo.on.rectangle" : "checkmark.rectangle.fill",
                            text: lastFrameDataURI == nil ? "尾帧图" : "已选尾帧",
                            highlighted: lastFrameDataURI != nil
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择尾帧过渡参考图")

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
                                    showToast("已绑定角色「\(asset.name)」（\(asset.turnaroundCount) 视角锁脸）")
                                    Haptics.select()
                                } label: {
                                    Label("\(asset.name)（\(asset.turnaroundCount)/3 视角）", systemImage: selectedCharacterAssetID == asset.id ? "checkmark" : "person.crop.circle")
                                }
                            }
                        }
                    } label: {
                        videoPill(
                            icon: "person.crop.rectangle.stack",
                            text: selectedCharacterAsset?.name ?? "角色库",
                            highlighted: selectedCharacterAsset != nil
                        )
                    }
                    .tint(.primary)

                    Button {
                        promptFocused = false
                        showingMotionBrushSheet = true
                    } label: {
                        videoPill(
                            icon: "scribble.variable",
                            text: motionBrushPayload.isEmpty ? "运动笔刷" : "轨迹(\(motionBrushPayload.strokeCount))",
                            highlighted: !motionBrushPayload.isEmpty
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        promptFocused = false
                        showingCameraControlSheet = true
                    } label: {
                        videoPill(
                            icon: "camera.aperture",
                            text: cameraControl6Axis.isNeutral ? "6轴运镜" : "6轴已调",
                            highlighted: !cameraControl6Axis.isNeutral
                        )
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(CameraMotionPreset.allCases) { preset in
                            Button {
                                Haptics.select()
                                cameraMotion = preset
                            } label: {
                                Label(preset == .none ? "不指定运镜" : preset.title, systemImage: cameraMotion == preset ? "checkmark" : "video")
                            }
                        }
                    } label: {
                        videoPill(icon: "video", text: cameraMotion.title, highlighted: cameraMotion != .none)
                    }
                    .tint(.primary)

                    Button {
                        Haptics.select()
                        nativeAudioEnabled.toggle()
                    } label: {
                        videoPill(
                            icon: nativeAudioEnabled ? "speaker.wave.2.fill" : "speaker.slash",
                            text: nativeAudioEnabled ? "音效开" : "静音",
                            highlighted: nativeAudioEnabled
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(nativeAudioEnabled ? "关闭原生音效" : "开启原生音效")

                    Button {
                        promptFocused = false
                        showingAdvancedSheet = true
                    } label: {
                        videoPill(
                            icon: "slider.horizontal.3",
                            text: "高级",
                            highlighted: !negativePrompt.isEmpty || !tailFrameHint.isEmpty
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("高级视频设置")
                }
            }

            // Compact prompt field + AI enhancer + keyboard dismiss
            HStack(alignment: .bottom, spacing: 8) {
                TextField("描述画面、镜头运动、光影与音效…", text: $sessionStore.prompt, axis: .vertical)
                    .lineLimit(1...4)
                    .font(DS.Font.body)
                    .focused($promptFocused)
                    .accessibilityLabel("镜头描述")
                    .accessibilityIdentifier("ai.video.prompt")

                Button {
                    enhanceVideoPromptWithAI()
                } label: {
                    Group {
                        if isEnhancingPrompt {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(DS.Palette.accent.opacity(0.14), in: Circle())
                    .foregroundStyle(DS.Palette.accent)
                }
                .buttonStyle(.plain)
                .disabled(isGenerating || isEnhancingPrompt || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("AI 润色视频提示词")

                if promptFocused {
                    Button { promptFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("收起键盘")
                    .accessibilityIdentifier("ai.video.dismissKeyboard")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // Real-time cost estimate pill + balance
            if useManagedGateway, let m = activeManagedVideoModel, m.unitPriceYuan > 0 {
                let est = m.estimatedVideoCostYuan(seconds: durationSeconds, resolution: resolution.rawValue)
                let estUSD = m.estimatedVideoUpstreamUSD(seconds: durationSeconds, resolution: resolution.rawValue)
                    ?? (est / ((m.fxUsdToCny ?? 7.25) * (m.markupMultiplier ?? 1.5)))
                HStack(spacing: 6) {
                    WuMindChannelStatusBadge(
                        modelID: m.id,
                        capabilities: wmStore.officialCapabilities
                    )
                    Text(String(format: "预估 ¥%.2f（$%.2f · %ds · %@）", est, estUSD, durationSeconds, resolution.rawValue))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(est >= 5.0 ? .orange : DS.Palette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if wmStore.isBillingExempt {
                        Text("免扣费").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    } else if let bal = wmStore.managedBalanceYuan {
                        Text(String(format: "余额 ¥%.2f", bal))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(bal < est ? DS.Palette.danger : .secondary)
                    }
                }
            }

            let pending = unconfirmedJob
            AppPrimaryCTA(
                title: isGenerating ? "正在生成" : (pending == nil ? "生成视频" : "恢复查询进度（原任务）"),
                icon: pending == nil ? "play.fill" : "arrow.clockwise",
                isLoading: isGenerating,
                isDisabled: pending == nil && !canSubmit
            ) {
                if let pending {
                    resumeUnconfirmedJob(pending)
                } else {
                    startGeneration()
                }
            }
            .accessibilityIdentifier("ai.video.generate")
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, 8)
        .padding(.bottom, DS.Space.xs)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
        .background(WuMindStudioTheme.cinemaSurface)
        .overlay(alignment: .top) { Divider() }
    }

    private func videoPill(icon: String, text: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2.weight(.semibold))
            Text(text).font(.caption.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(highlighted ? DS.Palette.accent : DS.Palette.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minHeight: 34)
        .background(
            highlighted ? DS.Palette.accent.opacity(0.14) : DS.Palette.surfaceSunken,
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(highlighted ? DS.Palette.accent.opacity(0.45) : WuMindStudioTheme.cinemaBorder, lineWidth: 0.7)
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

    private func startGeneration(bypassCostWarning: Bool = false) {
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
        let submittedSound = nativeAudioEnabled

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
            let est = managedModel.estimatedVideoCostYuan(seconds: selectedDuration, resolution: selectedResolution.rawValue)
            let estUSD = managedModel.estimatedVideoUpstreamUSD(seconds: selectedDuration, resolution: selectedResolution.rawValue)
            if !bypassCostWarning && (est >= 5.0 || (estUSD ?? 0) >= 0.50) {
                let usdPart = estUSD.map { String(format: "（上游约 $%.2f）", $0) } ?? ""
                pendingHighCostMessage = "当前选择「\(managedModel.displayName)」\(selectedResolution.rawValue) · \(selectedDuration)s，预估费用约 ¥\(String(format: "%.2f", est))\(usdPart)。\n建议先切到「极速省钱」档 + 480p 试拍，确认效果后再升档导出。"
                showingHighCostConfirm = true
                return
            }
            let preferredSize: String = {
                let candidate: String
                switch selectedResolution {
                case .sd480:
                    switch selectedAspect {
                    case .portrait9x16: candidate = "480x854"
                    case .landscape16x9: candidate = "854x480"
                    case .square1x1: candidate = "480x480"
                    }
                case .fhd1080:
                    switch selectedAspect {
                    case .portrait9x16: candidate = "1080x1920"
                    case .landscape16x9: candidate = "1920x1080"
                    case .square1x1: candidate = "1440x1440"
                    }
                case .hd720:
                    switch selectedAspect {
                    case .portrait9x16: candidate = "720x1280"
                    case .landscape16x9: candidate = "1280x720"
                    case .square1x1: candidate = "720x720"
                    }
                }
                if let allowed = managedModel.supportedParams?.sizes, !allowed.isEmpty {
                    if allowed.contains(candidate) { return candidate }
                    let hdFallback: String
                    switch selectedAspect {
                    case .portrait9x16: hdFallback = "720x1280"
                    case .landscape16x9: hdFallback = "1280x720"
                    case .square1x1: hdFallback = "720x720"
                    }
                    if allowed.contains(hdFallback) { return hdFallback }
                    return allowed[0]
                }
                return candidate
            }()
            let gateway = wmStore.gatewayBaseURL
            let sizeStr = preferredSize
            let work = WuMindWorksStore.shared.recordSubmittedTask(
                workType: .video,
                title: String(baseTrimmed.prefix(40)),
                prompt: trimmed,
                modelID: managedModel.id,
                params: [
                    "seconds": "\(selectedDuration)",
                    "size": sizeStr,
                    "resolution": selectedResolution.rawValue,
                    "channel": "managed"
                ],
                status: "queued",
                progress: 5,
                idempotencyKey: idemKey
            )

            let badgeKey = work.id
            recentJobBadges.insert((id: badgeKey, model: managedModel.displayName, status: "生成中"), at: 0)
            if recentJobBadges.count > 6 { recentJobBadges.removeLast(recentJobBadges.count - 6) }

            errorMessage = nil
            unconfirmedJob = nil
            isGenerating = true
            activeJobID = nil
            progress = .init(stage: "正在通过 Yong 网关提交视频任务…", percent: 5, elapsedSeconds: 0)
            let started = Date()
            presentGenerationStage(prompt: trimmed)

            generateTask?.cancel()
            generateTask = Task {
                // Phase 1: Submission ONLY (if this fails, no remote job was created -> safe to mark failed)
                let token: String
                let accountID: String
                let submitted: WuMindManagedVideoJob
                do {
                    token = try await wmStore.ensureManagedAccount()
                    guard wmStore.gatewayBaseURL == gateway else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
                    accountID = wmStore.managedAccountID
                    submitted = try await WuMindGatewayClient().submitManagedVideo(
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
                } catch is CancellationError {
                    isGenerating = false
                    progress = nil
                    return
                } catch {
                    let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    errorMessage = "内置视频提交失败（\(managedModel.id)）：\(msg)"
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: msg)
                    if let idx = recentJobBadges.firstIndex(where: { $0.id == badgeKey }) {
                        recentJobBadges[idx].status = "失败"
                    }
                    Haptics.warning()
                    isGenerating = false
                    progress = nil
                    return
                }

                // Server accepted the job! From this point onward, transient poll/download errors
                // MUST NEVER mark the work as failed — show "暂时无法确认" and resume with original jobID.
                activeJobID = submitted.id
                WuMindWorksStore.shared.updateProgress(
                    id: work.id,
                    status: submitted.status,
                    progress: max(10, submitted.progress ?? 10),
                    upstreamJobID: submitted.id,
                    videoJobOrigin: .init(gateway: gateway, accountID: accountID, jobID: submitted.id)
                )
                let jobCtx = UnconfirmedManagedVideoJob(
                    workID: work.id,
                    jobID: submitted.id,
                    remoteWorkID: submitted.workID,
                    gatewayURL: gateway,
                    accountID: accountID,
                    prompt: trimmed,
                    modelName: managedModel.displayName,
                    aspect: selectedAspect,
                    duration: selectedDuration,
                    started: started
                )
                await pollAndDownloadManagedVideo(jobCtx, initialJob: submitted, token: token)
                if let idx = recentJobBadges.firstIndex(where: { $0.id == badgeKey }) {
                    recentJobBadges[idx].status = (errorMessage == nil) ? "完成" : "待确认"
                }
            }
            return
        }

        // Own API / AIHubMix Direct Path
        guard let apiKey = Keychain.providerChatAPIKey(model.provider), !apiKey.isEmpty else {
            configuringProvider = model.provider
            return
        }

        let selectedModel = model
        let baseURL = AIProviderEndpoints.baseURL(for: selectedModel.provider)
        let work = WuMindWorksStore.shared.recordSubmittedTask(
            workType: .video,
            title: String(trimmed.prefix(40)),
            prompt: trimmed,
            modelID: selectedModel.id,
            params: ["seconds": "\(selectedDuration)", "aspect": selectedAspect.rawValue, "channel": "own_api"],
            status: "in_progress",
            progress: 10,
            idempotencyKey: idemKey
        )

        errorMessage = nil
        isGenerating = true
        activeJobID = nil
        progress = .init(stage: "正在提交视频生成任务…", percent: 5, elapsedSeconds: 0)
        let started = Date()
        presentGenerationStage(prompt: trimmed)

        generateTask?.cancel()
        generateTask = Task {
            do {
                let options = AIVideoTool.Options(
                    aspectRatio: selectedAspect,
                    durationSeconds: selectedDuration,
                    resolution: selectedResolution,
                    customBaseURL: baseURL
                )
                let mp4Data = try await AIVideoTool().generate(
                    model: selectedModel,
                    apiKey: apiKey,
                    prompt: trimmed,
                    options: options
                ) { update in
                    await MainActor.run {
                        self.progress = update
                        if let jobID = update.jobID { self.activeJobID = jobID }
                        if let pct = update.percent {
                            WuMindWorksStore.shared.updateProgress(id: work.id, status: "in_progress", progress: pct, upstreamJobID: update.jobID)
                        }
                    }
                }
                try Task.checkCancellation()
                let saved = WuMindWorksStore.shared.completeWork(
                    id: work.id,
                    assetData: mp4Data,
                    assetMime: "video/mp4",
                    assetExtension: "mp4"
                )
                let fileURL: URL
                if let saved, let local = WuMindWorksStore.shared.localAssetURL(for: saved) {
                    fileURL = local
                } else {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wumind_video_\(UUID().uuidString.prefix(8)).mp4")
                    try mp4Data.write(to: tmp, options: .atomic)
                    fileURL = tmp
                }
                let clip = GeneratedClip(
                    prompt: trimmed,
                    modelName: selectedModel.displayName,
                    aspect: selectedAspect,
                    duration: selectedDuration,
                    fileURL: fileURL,
                    elapsedSeconds: Date().timeIntervalSince(started)
                )
                clips.insert(clip, at: 0)
                if !showingGenerationStage { play(clip) }
                Haptics.success()
            } catch is CancellationError {
                // Cancelled cleanly
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let phase = activeJobID == nil ? "提交" : (progress?.downloading == true ? "下载" : "查询")
                let detail = "自有 Key 视频" + phase + "失败（" + selectedModel.id + "）：" + msg
                errorMessage = detail
                WuMindWorksStore.shared.failWork(id: work.id, errorMessage: detail)
                Haptics.warning()
            }
            isGenerating = false
            progress = nil
        }
    }

    private func resumePendingManagedJob() {
        if let job = unconfirmedJob, !isGenerating { resumeUnconfirmedJob(job) }
    }

    private func resumeUnconfirmedJob(_ job: UnconfirmedManagedVideoJob) {
        guard !isGenerating else { return }
        guard wmStore.gatewayBaseURL == job.gatewayURL, wmStore.managedAccountID == job.accountID else {
            errorMessage = "请切回提交此视频时使用的网关和账号，再查询原任务。"
            return
        }
        errorMessage = nil
        isGenerating = true
        activeJobID = job.jobID
        progress = .init(
            stage: "正在用原任务号恢复查询进度（不重复提交）…",
            percent: 25,
            elapsedSeconds: Date().timeIntervalSince(job.started)
        )
        presentGenerationStage(prompt: job.prompt)
        generateTask?.cancel()
        generateTask = Task {
            let token: String
            do {
                token = try await wmStore.ensureManagedAccount()
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                errorMessage = "暂时无法确认云端状态（\(msg)），服务器可能仍在生成，请稍后重试恢复查询。"
                isGenerating = false
                progress = nil
                return
            }
            await pollAndDownloadManagedVideo(job, initialJob: nil, token: token)
        }
    }

    /// Phase 2: Read-only status polling & MP4 download for an already-accepted job ID.
    /// NEVER marks the work `"failed"` on network/timeout errors — transitions to `"status_unknown"` ("暂时无法确认")
    /// and preserves `unconfirmedJob` so the user can resume polling with the EXACT SAME job ID!
    private func pollAndDownloadManagedVideo(
        _ job: UnconfirmedManagedVideoJob,
        initialJob: WuMindManagedVideoJob?,
        token: String
    ) async {
        defer {
            isGenerating = false
            progress = nil
        }

        var downloading = false
        var upstreamConfirmedFailed = false
        do {
            var current: WuMindManagedVideoJob
            if let initialJob {
                current = initialJob
            } else {
                current = try await WuMindGatewayClient().fetchManagedVideoStatus(
                    gatewayURL: job.gatewayURL,
                    userToken: token,
                    jobID: job.jobID
                )
            }
            while !current.isCompleted && !current.isFailed {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 4_000_000_000)
                current = try await WuMindGatewayClient().fetchManagedVideoStatus(
                    gatewayURL: job.gatewayURL,
                    userToken: token,
                    jobID: job.jobID
                )
                let pct = current.progress ?? 35
                progress = .init(
                    stage: current.status == "queued" ? "云端排队渲染中…" : "视频渲染中（\(pct)%）…",
                    percent: pct,
                    elapsedSeconds: Date().timeIntervalSince(job.started)
                )
                WuMindWorksStore.shared.updateProgress(
                    id: job.workID,
                    status: current.status,
                    progress: pct,
                    upstreamJobID: job.jobID
                )
            }

            if current.isFailed {
                upstreamConfirmedFailed = true
                let msg = current.error ?? "上游确认视频生成失败，预留额度已全额退还。"
                WuMindWorksStore.shared.failWork(id: job.workID, errorMessage: msg)
                unconfirmedJob = nil
                errorMessage = msg
                Haptics.warning()
                return
            }

            downloading = true
            progress = .init(stage: "正在下载 MP4 成片…", percent: 95, elapsedSeconds: Date().timeIntervalSince(job.started))
            let mp4Data = try await WuMindGatewayClient().downloadManagedVideoContent(
                gatewayURL: job.gatewayURL,
                userToken: token,
                jobID: job.jobID
            )
            let saved = WuMindWorksStore.shared.completeWork(
                id: job.workID,
                assetData: mp4Data,
                assetMime: "video/mp4",
                assetExtension: "mp4",
                remoteWorkID: job.remoteWorkID
            )
            let fileURL: URL
            if let saved, let local = WuMindWorksStore.shared.localAssetURL(for: saved) {
                fileURL = local
            } else {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wumind_video_\(UUID().uuidString.prefix(8)).mp4")
                try mp4Data.write(to: tmp, options: .atomic)
                fileURL = tmp
            }
            let clip = GeneratedClip(
                prompt: job.prompt,
                modelName: job.modelName,
                aspect: job.aspect,
                duration: job.duration,
                fileURL: fileURL,
                elapsedSeconds: Date().timeIntervalSince(job.started)
            )
            unconfirmedJob = nil
            errorMessage = nil
            clips.insert(clip, at: 0)
            if !showingGenerationStage { play(clip) }
            try? await wmStore.refreshManagedAccount()
            Haptics.success()
        } catch is CancellationError {
            // Task remains safely persisted in My Works for later read-only status refresh
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let classification = WuMindVideoJobFailureClassifier.classify(
                upstreamJobID: job.jobID,
                upstreamConfirmedFailed: upstreamConfirmedFailed
            )
            if classification == .pollStatusUnconfirmed {
                let phase = downloading ? "成片下载" : "原任务状态查询"
                let notice = "\(phase)受阻，暂时无法确认云端进度（\(msg)）。服务器可能仍在生成，请点下方「恢复查询进度（原任务）」，不会重复生成或扣费。"
                unconfirmedJob = job
                errorMessage = notice
                WuMindWorksStore.shared.markStatusUnconfirmed(
                    id: job.workID,
                    upstreamJobID: job.jobID,
                    message: notice
                )
            } else {
                unconfirmedJob = nil
                errorMessage = msg
                WuMindWorksStore.shared.failWork(id: job.workID, errorMessage: msg)
            }
            Haptics.warning()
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
        guard wmStore.hasGatewayURL else {
            return "内置视频通道暂不可用，请先检查网关配置。"
        }
        let gateway = wmStore.gatewayBaseURL
        let modelID = activeManagedVideoModel?.id ?? managedSelectedVideoID
        let modelDisplay = activeManagedVideoModel?.displayName ?? modelID
        let effectivePrompt = extendPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "自然延续上一镜头动作、光影与构图：\(source.prompt)"
            : extendPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let started = Date()
        do {
            let token = try await wmStore.ensureManagedAccount()
            guard wmStore.gatewayBaseURL == gateway else {
                throw WuMindGatewayClient.GatewayError.invalidGatewayURL
            }
            let client = WuMindGatewayClient()
            var job = try await client.submitManagedVideoExtend(
                gatewayURL: gateway,
                userToken: token,
                sourceJobID: nil,
                modelID: modelID,
                prompt: effectivePrompt,
                seconds: max(3, min(10, extendSeconds)),
                resolution: resolution.rawValue,
                aspectRatio: source.aspect.rawValue,
                lastFrameImage: lastFrameURI,
                idempotencyKey: "ext-\(UUID().uuidString.prefix(12))"
            )
            while !job.isCompleted && !job.isFailed {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 4_000_000_000)
                job = try await client.fetchManagedVideoStatus(
                    gatewayURL: gateway,
                    userToken: token,
                    jobID: job.id
                )
            }
            if job.isFailed {
                return job.error ?? "视频续写失败，预留额度已退还。"
            }
            let mp4 = try await client.downloadManagedVideoContent(
                gatewayURL: gateway,
                userToken: token,
                jobID: job.id
            )
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("yong_extend_\(UUID().uuidString.prefix(8)).mp4")
            try mp4.write(to: outURL, options: .atomic)
            let clip = GeneratedClip(
                prompt: "续写：\(effectivePrompt)",
                modelName: modelDisplay,
                aspect: source.aspect,
                duration: extendSeconds,
                fileURL: outURL,
                elapsedSeconds: Date().timeIntervalSince(started)
            )
            clips.insert(clip, at: 0)
            play(clip)
            try? await wmStore.refreshManagedAccount()
            showToast("已完成 +\(extendSeconds)s 镜头续写")
            Haptics.success()
            return nil
        } catch is CancellationError {
            return "已取消续写"
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func runClipLipSync(
        source: GeneratedClip,
        text: String,
        voiceID: String,
        speed: Double
    ) async -> String? {
        guard wmStore.hasGatewayURL else {
            return "内置视频通道暂不可用，请先检查网关配置。"
        }
        let gateway = wmStore.gatewayBaseURL
        let started = Date()
        do {
            let token = try await wmStore.ensureManagedAccount()
            guard wmStore.gatewayBaseURL == gateway else {
                throw WuMindGatewayClient.GatewayError.invalidGatewayURL
            }
            let client = WuMindGatewayClient()
            var job = try await client.submitManagedVideoLipSync(
                gatewayURL: gateway,
                userToken: token,
                sourceJobID: nil,
                videoURL: nil,
                text: text,
                voiceID: voiceID,
                voiceSpeed: speed,
                audioURL: nil,
                idempotencyKey: "lip-\(UUID().uuidString.prefix(12))"
            )
            while !job.isCompleted && !job.isFailed {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 4_000_000_000)
                job = try await client.fetchManagedVideoStatus(
                    gatewayURL: gateway,
                    userToken: token,
                    jobID: job.id
                )
            }
            if job.isFailed {
                return job.error ?? "对口型生成失败。"
            }
            let mp4 = try await client.downloadManagedVideoContent(
                gatewayURL: gateway,
                userToken: token,
                jobID: job.id
            )
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("yong_lipsync_\(UUID().uuidString.prefix(8)).mp4")
            try mp4.write(to: outURL, options: .atomic)
            let clip = GeneratedClip(
                prompt: "对口型：\(text)",
                modelName: source.modelName,
                aspect: source.aspect,
                duration: source.duration,
                fileURL: outURL,
                elapsedSeconds: Date().timeIntervalSince(started)
            )
            clips.insert(clip, at: 0)
            play(clip)
            try? await wmStore.refreshManagedAccount()
            showToast("已完成对口型重生成")
            Haptics.success()
            return nil
        } catch is CancellationError {
            return "已取消对口型"
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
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
                        .lineLimit(1)
                        .truncationMode(.middle)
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
        .preferredColorScheme(.dark)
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
