import CryptoKit
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Flagship WUMIND Imagine Studio — supports Text-to-Image & Reference-Image Editing (`添加参考图`),
/// BOTH WUMIND Managed Gateway and Own API/AIHubMix, explicit 「快速草稿 / 高清成品」 tiers (never silently swaps model),
/// 4-stage real latency profiling (准备上传 → 网关提交 → 上游出图 → 手机显示), and automatic 「我的作品 / 历史」 persistence.
@MainActor
struct AIImageToolView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var wmStore = WuMindStore.shared
    @ObservedObject private var sessionStore = AIImageStudioSessionStore.shared

    @State private var model: AIImageTool.Model = AIImageTool.models[0]
    @State private var managedSelectedImageID: String = ""
    @State private var quality: AIImageTool.Quality = .fast
    @State private var aspectRatio: AIImageTool.AspectRatio = .portrait
    @State private var batchCount: Int = 1
    @State private var selectedStyle: StudioStylePreset = .none

    // Reference image picker presentation flags (selected reference persists in sessionStore)
    @State private var showingRefPhotoPicker = false
    @State private var showingRefFileImporter = false
    @State private var pickedRefPhotoItem: PhotosPickerItem? = nil

    @State private var hasKey = false
    @State private var customHost: String? = nil
    @State private var settingKey = false
    @State private var settingAIHubMix = false
    @State private var showingHistory = false
    @State private var showingDiagnostics = false
    @State private var showingAdvancedSheet = false
    @State private var isSyncingManagedCatalog = false
    @State private var credentialRevision = 0
    @State private var ownConnectionPreference = AIProviderEndpoints.imageStudioOwnConnectionPreference
    @State private var cachedCredentialSnapshot: AIImageCredentialSnapshot? = nil

    @State private var negativePrompt: String = ""
    @State private var seedLockEnabled: Bool = false
    @State private var seedValueText: String = ""
    @State private var isEnhancingPrompt: Bool = false

    @State private var toastMessage: String? = nil
    @State private var lightboxItem: LightboxItem? = nil

    @FocusState private var promptFocused: Bool

    private typealias StudioSlot = AIImageStudioSessionStore.StudioSlot
    private typealias StudioSession = AIImageStudioSessionStore.StudioSession

    private var prompt: String {
        get { sessionStore.prompt }
        nonmutating set { sessionStore.prompt = newValue }
    }
    private var referenceImage: AIImageTool.ReferenceImage? {
        get { sessionStore.referenceImage }
        nonmutating set { sessionStore.referenceImage = newValue }
    }
    private var referenceThumbnail: UIImage? {
        get { sessionStore.referenceThumbnail }
        nonmutating set { sessionStore.referenceThumbnail = newValue }
    }
    private var referencePrepNote: String? {
        get { sessionStore.referencePrepNote }
        nonmutating set { sessionStore.referencePrepNote = newValue }
    }
    private var referencePrepMs: Int {
        get { sessionStore.referencePrepMs }
        nonmutating set { sessionStore.referencePrepMs = newValue }
    }
    private var sessions: [StudioSession] {
        get { sessionStore.sessions }
        nonmutating set { sessionStore.sessions = newValue }
    }
    private var activeRunID: UUID? {
        get { sessionStore.activeRunID }
        nonmutating set { sessionStore.activeRunID = newValue }
    }
    private var activeTask: Task<Void, Never>? {
        get { sessionStore.activeTask }
        nonmutating set { sessionStore.activeTask = newValue }
    }
    private var liveStageLabel: String? {
        get { sessionStore.liveStageLabel }
        nonmutating set { sessionStore.liveStageLabel = newValue }
    }
    private var failureMessage: String? {
        get { sessionStore.failureMessage }
        nonmutating set { sessionStore.failureMessage = newValue }
    }
    private var lastClassifiedError: AIImageClassifiedError? {
        get { sessionStore.lastClassifiedError }
        nonmutating set { sessionStore.lastClassifiedError = newValue }
    }
    private var diagnostics: [AIImageRequestDiagnostic] {
        get { sessionStore.diagnostics }
        nonmutating set { sessionStore.diagnostics = newValue }
    }
    private var pendingRetrySignature: String? {
        get { sessionStore.pendingRetrySignature }
        nonmutating set { sessionStore.pendingRetrySignature = newValue }
    }
    private var pendingRetryIdempotencyKey: String? {
        get { sessionStore.pendingRetryIdempotencyKey }
        nonmutating set { sessionStore.pendingRetryIdempotencyKey = newValue }
    }

    private enum PrefKey {
        static let modelID = "wumind.imageStudio.modelID"
        static let quality = "wumind.imageStudio.quality"
        static let aspect = "wumind.imageStudio.aspect"
        static let batchCount = "wumind.imageStudio.batchCount"
        static let style = "wumind.imageStudio.style"
    }

    private struct LightboxItem: Identifiable {
        let id = UUID()
        let session: StudioSession
        let initialIndex: Int
    }

    private enum StudioStylePreset: String, CaseIterable, Identifiable {
        case none
        case cinematic
        case editorialPortrait
        case cyberpunk
        case anime
        case inkWash
        case productStudio

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "自动画风"
            case .cinematic: return "电影质感"
            case .editorialPortrait: return "胶片人像"
            case .cyberpunk: return "赛博霓虹"
            case .anime: return "日系插画"
            case .inkWash: return "新中式水墨"
            case .productStudio: return "商业微距"
            }
        }

        var icon: String {
            switch self {
            case .none: return "wand.and.stars"
            case .cinematic: return "film"
            case .editorialPortrait: return "camera.aperture"
            case .cyberpunk: return "sparkles"
            case .anime: return "paintpalette"
            case .inkWash: return "mountain.2"
            case .productStudio: return "cube.transparent"
            }
        }

        var promptSuffix: String? {
            switch self {
            case .none: return nil
            case .cinematic: return "，电影级光影构图，柔和景深，胶片细腻质感"
            case .editorialPortrait: return "，时尚杂志人像摄影，自然肤质与柔光眼神，85mm 镜头"
            case .cyberpunk: return "，赛博朋克雨夜霓虹反射，高对比电影色调，细节丰富"
            case .anime: return "，精致日系动画原画风格，通透光影与细腻线条"
            case .inkWash: return "，新中式水墨青绿山水意境，留白构图，宣纸墨韵与柔光"
            case .productStudio: return "，徕卡级商业静物微距摄影，干净棚拍布光，高级材质反射"
            }
        }
    }

    private struct InspirationCard: Identifiable {
        let id: String
        let title: String
        let tag: String
        let prompt: String
        let icon: String
        let aspect: AIImageTool.AspectRatio
    }

    private static let inspirations: [InspirationCard] = [
        InspirationCard(
            id: "portrait",
            title: "电影感人像",
            tag: "人像 · 黄金时刻",
            prompt: "黄金时刻窗边柔和逆光人像特写，自然细腻肤质，35mm 胶片电影质感与浅景深",
            icon: "camera.aperture",
            aspect: .portrait
        ),
        InspirationCard(
            id: "wildlife",
            title: "荒野大象纪实",
            tag: "自然 · 国家地理",
            prompt: "非洲草原晨雾中迎面走来的非洲象特写，自然阳光与细腻纹理，长焦纪实摄影",
            icon: "leaf.fill",
            aspect: .portrait
        ),
        InspirationCard(
            id: "cyber",
            title: "雨夜赛博都市",
            tag: "科幻 · 电影宽画",
            prompt: "未来东方雨夜街头，湿润路面反射霓虹灯牌与悬浮车流，高质感电影宽幅构图",
            icon: "building.2.crop.circle",
            aspect: .landscape
        ),
        InspirationCard(
            id: "ink",
            title: "云海青绿水墨",
            tag: "国风 · 意境留白",
            prompt: "清晨云海孤峰与双鹤掠影，宋代青绿山水与现代柔光层次融合，高级留白构图",
            icon: "mountain.2.fill",
            aspect: .square
        ),
    ]

    private var cleanedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isPromptValid: Bool {
        !cleanedPrompt.isEmpty && cleanedPrompt.utf8.count <= AIImageTool.maxPromptBytes
    }

    private var isGenerating: Bool {
        activeRunID != nil
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var providerAccent: Color {
        switch model.provider {
        case .openAI: return Color(red: 0.10, green: 0.72, blue: 0.54)
        case .gemini: return Color(red: 0.28, green: 0.54, blue: 0.98)
        case .grok: return Color(red: 0.64, green: 0.48, blue: 0.98)
        case .claude: return Color(red: 0.88, green: 0.50, blue: 0.30)
        }
    }

    private var useManagedGateway: Bool {
        wmStore.channel == .managed
    }

    private var credentialSnapshot: AIImageCredentialSnapshot {
        if let cached = cachedCredentialSnapshot {
            return cached
        }
        return AIImageCredentialSnapshot(
            useManagedGateway: useManagedGateway,
            isGatewayConfigured: wmStore.hasGatewayURL,
            isGatewayLoggedIn: wmStore.managedSessionToken != nil,
            isGatewayCatalogSyncing: isSyncingManagedCatalog,
            enabledManagedImageModels: wmStore.enabledManagedImageModels,
            ownPreference: ownConnectionPreference,
            aihubmixConnection: nil,
            directProviderKeys: [],
            directProviderBaseURLs: [:]
        )
    }

    private func refreshCredentialSnapshot() {
        let base = AIProviderEndpoints.currentImageCredentialSnapshot(
            store: wmStore,
            isCatalogSyncing: isSyncingManagedCatalog
        )
        cachedCredentialSnapshot = AIImageCredentialSnapshot(
            useManagedGateway: base.useManagedGateway,
            isGatewayConfigured: base.isGatewayConfigured,
            isGatewayLoggedIn: base.isGatewayLoggedIn,
            isGatewayCatalogSyncing: base.isGatewayCatalogSyncing,
            enabledManagedImageModels: base.enabledManagedImageModels,
            ownPreference: ownConnectionPreference,
            aihubmixConnection: base.aihubmixConnection,
            directProviderKeys: base.directProviderKeys,
            directProviderBaseURLs: base.directProviderBaseURLs
        )
    }

    private var managedSelectionResolution: AIImageManagedSelectionResolution {
        AIImageStudioAvailability.resolveManagedSelection(
            requestedModelID: managedSelectedImageID,
            fallbackModel: model,
            enabledManagedImageModels: wmStore.enabledManagedImageModels
        )
    }

    private var activeManagedImageModel: WuMindCatalogModel? {
        managedSelectionResolution.catalogModel
    }

    private var activeEvaluationModel: AIImageTool.Model {
        useManagedGateway ? managedSelectionResolution.displayModel : model
    }

    private var availabilityState: AIImageAvailabilityState {
        AIImageStudioAvailability.evaluate(
            model: activeEvaluationModel,
            hasReferenceImage: referenceImage != nil,
            snapshot: credentialSnapshot
        )
    }

    private var activeSupportsReferenceImage: Bool {
        if useManagedGateway, let m = activeManagedImageModel {
            return m.supportsImageEdit
        }
        return activeEvaluationModel.supportsReferenceImage
    }

    private var activeModelDisplayName: String {
        if useManagedGateway, let m = activeManagedImageModel { return m.displayName }
        return activeEvaluationModel.shortStudioName
    }

    private var isReadyToGenerate: Bool {
        availabilityState.isReady
    }

    private var latestUpgradeableSession: StudioSession? {
        guard !isGenerating else { return nil }
        guard let latest = sessions.first, !latest.completedSlots.isEmpty else { return nil }
        return latest.quality != .hd ? latest : nil
    }

    var body: some View {
        ZStack {
            WuMindStudioTheme.cinemaBG.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if !isReadyToGenerate {
                            AppSectionCard {
                                availabilityBanner
                            }
                        }

                        if let stage = liveStageLabel, isGenerating {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).tint(providerAccent)
                                Text(stage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(providerAccent.opacity(0.35), lineWidth: 1))
                            .accessibilityIdentifier("ai.image.liveStage")
                        }

                        if let failureMessage, sessions.isEmpty {
                            errorBanner(message: failureMessage, retryPrompt: cleanedPrompt.isEmpty ? nil : cleanedPrompt)
                        }

                        if sessions.isEmpty {
                            emptyStudioGallery
                        } else {
                            HStack {
                                Text("作品画廊")
                                    .font(DS.Font.headline)
                                    .accessibilityAddTraits(.isHeader)
                                Spacer()
                                if let latest = latestUpgradeableSession, let firstImg = latest.completedSlots.first?.image {
                                    Button {
                                        Haptics.tap()
                                        triggerImageToImageAction(image: firstImg, prompt: latest.rawPrompt, mode: .upscale)
                                    } label: {
                                        Label("超清放大", systemImage: "sparkles")
                                            .font(.footnote.weight(.semibold))
                                            .frame(minHeight: 44)
                                    }
                                    .accessibilityIdentifier("ai.image.upscale")
                                }
                            }
                            ForEach(sessions) { session in
                                sessionBlock(session)
                                    .id(session.id)
                            }
                        }
                    }
                    .padding(DS.Space.m)
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: sessions.first?.id) { firstID in
                    guard let firstID else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                }
            }

            if let toastMessage {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(toastMessage)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(isDark ? 0.16 : 0.35), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
                    .padding(.top, 12)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(5)
            }
        }
        .background(YongAmbientCanvas())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            generateBar
        }
        .studioEditorKeyboard()
        .navigationTitle("画室")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(WuMindStudioTheme.cinemaBG, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 8) {
                    Button {
                        dismissKeyboard()
                        Haptics.tap()
                        showingHistory = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .accessibilityLabel("生图历史")
                    .accessibilityIdentifier("ai.image.history")

                    if !sessions.isEmpty && !isGenerating {
                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.2)) {
                                sessions.removeAll()
                                failureMessage = nil
                                lastClassifiedError = nil
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 32, minHeight: 32)
                        }
                        .accessibilityLabel("清空本次画廊")
                        .accessibilityIdentifier("ai.image.clear")
                    }

                    if !useManagedGateway {
                        Button {
                            dismissKeyboard()
                            Haptics.tap()
                            if availabilityState.routeKind == .ownAIHubMix || ownConnectionPreference == .aihubmix {
                                settingAIHubMix = true
                            } else {
                                settingKey = true
                            }
                        } label: {
                            Image(systemName: isReadyToGenerate ? "key.fill" : "key.radiowaves.forward")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isReadyToGenerate ? providerAccent : Color.orange)
                                .frame(minWidth: 32, minHeight: 32)
                        }
                        .accessibilityLabel(availabilityState.routeKind == .ownAIHubMix ? "配置 AIHubMix 连接" : "配置 \(model.provider.displayName) API Key")
                        .accessibilityIdentifier("ai.image.keyConfig")
                    }
                }
            }
        }
        .background(
            Color.clear
                .photosPicker(isPresented: $showingRefPhotoPicker, selection: $pickedRefPhotoItem, matching: .images)
        )
        .fileImporter(
            isPresented: $showingRefFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            handleImportedReferenceFile(result)
        }
        .onChange(of: pickedRefPhotoItem) { item in
            guard let item else { return }
            handlePickedReferencePhoto(item)
        }
        .sheet(isPresented: $showingHistory) {
            WuMindWorksView(initialFilter: .image, onRetryWork: { failed in
                prompt = failed.prompt
            })
        }
        .sheet(isPresented: $showingAdvancedSheet) {
            advancedSettingsSheet
        }
        .sheet(isPresented: $showingDiagnostics) {
            ImageStudioDiagnosticsSheet(
                routeBadge: availabilityState.routeBadge,
                activeModelID: activeEvaluationModel.id,
                entries: diagnostics
            )
        }
        .sheet(isPresented: $settingAIHubMix) {
            AIHubMixConnectionSheet {
                ownConnectionPreference = AIProviderEndpoints.imageStudioOwnConnectionPreference
                credentialRevision += 1
                syncProviderState()
                refreshCredentialSnapshot()
                failureMessage = nil
                lastClassifiedError = nil
            }
        }
        .sheet(isPresented: $settingKey) {
            ProviderKeyView(provider: model.provider) { configured in
                hasKey = configured
                customHost = AIProviderEndpoints.displayHost(for: model.provider)
                credentialRevision += 1
                refreshCredentialSnapshot()
                failureMessage = nil
                lastClassifiedError = nil
            }
        }
        .fullScreenCover(item: $lightboxItem) { item in
            ImageStudioLightbox(
                session: item.session,
                initialIndex: item.initialIndex,
                onImageToImage: { img in
                    lightboxItem = nil
                    loadImageAsReference(img)
                    promptFocused = true
                },
                onVariation: { img in
                    lightboxItem = nil
                    triggerImageToImageAction(image: img, prompt: item.session.rawPrompt, mode: .variation)
                },
                onUpscale: { img in
                    lightboxItem = nil
                    triggerImageToImageAction(image: img, prompt: item.session.rawPrompt, mode: .upscale)
                },
                onReuseParams: {
                    lightboxItem = nil
                    prompt = item.session.rawPrompt
                    aspectRatio = item.session.aspectRatio
                    quality = item.session.quality
                    if let matchedStyle = StudioStylePreset.allCases.first(where: { $0.title == item.session.styleName }) {
                        selectedStyle = matchedStyle
                    }
                    showToast("已复用提示词与参数")
                },
                onCopied: {
                    showToast("已复制提示词")
                },
                onSaved: { success in
                    showToast(success ? "已保存到系统相册" : "保存失败，请在系统设置开启相册写入权限")
                }
            )
        }
        .onAppear(perform: hydratePreferences)
        .onChange(of: model) { _ in
            persistPreferences()
            syncProviderState()
            refreshCredentialSnapshot()
            invalidatePendingRetryKey()
        }
        .onChange(of: managedSelectedImageID) { newID in
            if !newID.isEmpty {
                UserDefaults.standard.set(newID, forKey: PrefKey.modelID)
            }
            invalidatePendingRetryKey()
        }
        .onChange(of: wmStore.channel) { _ in
            credentialRevision += 1
            failureMessage = nil
            lastClassifiedError = nil
            invalidatePendingRetryKey()
            if wmStore.channel == .managed {
                if let first = wmStore.enabledManagedImageModels.first,
                   !wmStore.enabledManagedImageModels.contains(where: { $0.id.lowercased() == managedSelectedImageID.lowercased() }) {
                    managedSelectedImageID = first.id
                }
                refreshManagedCatalogIfNeeded(force: false)
            }
            refreshCredentialSnapshot()
        }
        .onChange(of: quality) { _ in
            persistPreferences()
            invalidatePendingRetryKey()
        }
        .onChange(of: aspectRatio) { _ in
            persistPreferences()
            invalidatePendingRetryKey()
        }
        .onChange(of: batchCount) { _ in
            persistPreferences()
            invalidatePendingRetryKey()
        }
        .onChange(of: selectedStyle) { _ in
            persistPreferences()
            invalidatePendingRetryKey()
        }
        // NOTE: Intentionally NO `.onDisappear(perform: stopGeneration)` — returning to Launcher Home
        // or switching tabs MUST keep running image generation, drafts, and results alive.
        // Only explicit user tap on 「停止 / 取消」 calls `stopGeneration()`.
    }

    private var routeStatusBar: some View {
        HStack(spacing: DS.Space.xs) {
            Menu {
                Section("生图通道") {
                    Button {
                        Haptics.select()
                        managedSelectedImageID = activeEvaluationModel.id
                        wmStore.setChannel(.managed)
                        refreshManagedCatalogIfNeeded(force: true)
                    } label: {
                        Label(
                            "Yong 内置（走网关与 Yong 余额）",
                            systemImage: useManagedGateway ? "checkmark.circle.fill" : "bolt.shield"
                        )
                    }

                    Button {
                        Haptics.select()
                        wmStore.setChannel(.ownAPI)
                        ownConnectionPreference = .aihubmix
                        AIProviderEndpoints.imageStudioOwnConnectionPreference = .aihubmix
                        credentialRevision += 1
                    } label: {
                        let active = !useManagedGateway && availabilityState.routeKind == .ownAIHubMix
                        Label(
                            "自有 API · AIHubMix",
                            systemImage: active ? "checkmark.circle.fill" : "network"
                        )
                    }

                    Button {
                        Haptics.select()
                        wmStore.setChannel(.ownAPI)
                        ownConnectionPreference = .directVendor
                        AIProviderEndpoints.imageStudioOwnConnectionPreference = .directVendor
                        credentialRevision += 1
                    } label: {
                        let active = !useManagedGateway && availabilityState.routeKind == .ownDirectVendor
                        Label(
                            "自有 API · 厂商官方直连",
                            systemImage: active ? "checkmark.circle.fill" : "key"
                        )
                    }
                }
                if !useManagedGateway {
                    Section("自有连接管理") {
                        Button {
                            dismissKeyboard()
                            settingAIHubMix = true
                        } label: {
                            Label("管理 AIHubMix 连接", systemImage: "network.badge.shield.half.filled")
                        }
                        Button {
                            dismissKeyboard()
                            settingKey = true
                        } label: {
                            Label("管理 \(model.provider.displayName) 直连 Key", systemImage: "key.fill")
                        }
                    }
                }
            } label: {
                parameterRow("通道", value: availabilityState.routeBadge)
            }
            .buttonStyle(.plain)
            .disabled(isGenerating)
            .accessibilityIdentifier("ai.image.routeBadge")
            if useManagedGateway {
                Button {
                    Haptics.tap()
                    refreshManagedCatalogIfNeeded(force: true)
                } label: {
                    Group {
                        if isSyncingManagedCatalog { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: 44, height: 44)
                }
                .disabled(isSyncingManagedCatalog || isGenerating)
                .accessibilityLabel("刷新内置生图目录")
            } else {
                Button("连接") {
                    dismissKeyboard()
                    Haptics.tap()
                    if availabilityState.routeKind == .ownAIHubMix || ownConnectionPreference == .aihubmix {
                        settingAIHubMix = true
                    } else {
                        settingKey = true
                    }
                }
                .frame(minHeight: 44)
                .disabled(isGenerating)
            }
        }
    }

    // MARK: - Model selection

    private var modelPicker: some View {
        Menu {
            if useManagedGateway {
                Section("Yong 内置已开通生图（网关实测）") {
                    if wmStore.enabledManagedImageModels.isEmpty {
                        Text("当前网关尚未启用内置生图模型")
                    } else {
                        ForEach(wmStore.enabledManagedImageModels) { m in
                            Button {
                                Haptics.select()
                                managedSelectedImageID = m.id
                                if let matched = AIImageTool.models.first(where: { $0.id.lowercased() == m.id.lowercased() }) {
                                    model = matched
                                }
                            } label: {
                                let tag = m.supportsImageEdit ? "支持参考图" : "仅纯文生图"
                                Label(
                                    "\(m.displayName) · \(tag) · \(m.pricingSummary)",
                                    systemImage: m.id.lowercased() == activeEvaluationModel.id.lowercased() ? "checkmark" : "photo"
                                )
                            }
                        }
                    }
                }
                let enabledLower = Set(wmStore.enabledManagedImageModels.map { $0.id.lowercased() })
                let disabledDefaults = AIImageTool.models.filter { !enabledLower.contains($0.id.lowercased()) }
                if !disabledDefaults.isEmpty {
                    Section("内置暂未开通（不会要求填厂商 Key）") {
                        ForEach(disabledDefaults) { item in
                            Button {
                                Haptics.select()
                                managedSelectedImageID = item.id
                                model = item
                            } label: {
                                Label("\(item.displayName) · 内置暂未开通", systemImage: "lock.fill")
                            }
                        }
                    }
                }
            } else {
                let snap = credentialSnapshot
                Section("选择出图模型（\(availabilityState.routeBadge)）") {
                    ForEach(AIImageTool.models) { item in
                        let eval = AIImageStudioAvailability.evaluate(model: item, hasReferenceImage: false, snapshot: snap)
                        let capTag = item.supportsReferenceImage ? "支持参考图" : "仅文生图"
                        Button {
                            Haptics.select()
                            model = item
                        } label: {
                            HStack {
                                Text("\(item.displayName) · \(capTag)")
                                if item == model {
                                    Image(systemName: "checkmark")
                                } else if eval.isReady {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                        }
                    }
                }
                Section("连接管理") {
                    Button {
                        dismissKeyboard()
                        settingAIHubMix = true
                    } label: {
                        Label(
                            snap.aihubmixConnection != nil ? "管理 AIHubMix 统一连接" : "配置 AIHubMix（一套 Key 调全模型）",
                            systemImage: "network.badge.shield.half.filled"
                        )
                    }
                    Button {
                        dismissKeyboard()
                        settingKey = true
                    } label: {
                        Label(
                            hasKey ? "管理 \(model.provider.displayName) 直连 Key" : "配置 \(model.provider.displayName) 直连 Key",
                            systemImage: "key.fill"
                        )
                    }
                }
            }
        } label: {
            parameterRow("模型", value: activeModelDisplayName)
        }
        .buttonStyle(.plain)
        .disabled(isGenerating)
        .accessibilityIdentifier("ai.image.model")
    }

    // MARK: - Unified Availability Banner (Zero Cross-Route Contamination!)

    private var availabilityBanner: some View {
        let state = availabilityState
        let iconName: String = {
            switch state {
            case .managedCatalogSyncing: return "arrow.triangle.2.circlepath"
            case .managedGatewayConfigInvalid: return "network.slash"
            case .managedModelNotEnabled: return "lock.shield.fill"
            case .managedLoginRequired: return "person.crop.circle.badge.exclamationmark"
            case .missingConnection: return "network.badge.shield.half.filled"
            case .referenceImageUnsupported: return "photo.badge.exclamationmark"
            case .ready: return "checkmark.circle.fill"
            }
        }()
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(state.bannerTitle ?? "暂不可生成", systemImage: iconName)
                .font(.subheadline.weight(.semibold))
            if let detail = state.bannerDetail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch state {
            case .managedModelNotEnabled(_, _, let hasOther):
                if hasOther, let first = wmStore.enabledManagedImageModels.first {
                    Button("切至 \(first.displayName)") { managedSelectedImageID = first.id }
                        .frame(minHeight: 44)
                }
                Button(isSyncingManagedCatalog ? "同步中…" : "刷新内置目录") {
                    refreshManagedCatalogIfNeeded(force: true)
                }
                .frame(minHeight: 44)
                .disabled(isSyncingManagedCatalog)
            case .missingConnection(_, _, _, let action):
                Button("配置 AIHubMix") {
                    dismissKeyboard()
                    settingAIHubMix = true
                }
                    .frame(minHeight: 44)
                if case .configureDirectVendor = action {
                    Button("配置 \(model.provider.displayName) Key") {
                        dismissKeyboard()
                        settingKey = true
                    }
                        .frame(minHeight: 44)
                }
            case .referenceImageUnsupported:
                Button("切换支持参考图的模型") { switchToReferenceCapableModel() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("ai.image.refUnsupportedBanner")
            case .managedGatewayConfigInvalid, .managedLoginRequired, .managedCatalogSyncing, .ready:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("ai.image.availabilityBanner")
    }

    // MARK: - Empty Inspiration Studio Gallery (2x2 Zero-Overflow Grid)

    private var emptyStudioGallery: some View {
        VStack(alignment: .leading, spacing: 16) {
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))) {
                Text("灵感模板")
                    .font(DS.Font.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let customHost {
                    Label("中转 \(customHost)", systemImage: "network")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
            }
            .padding(.horizontal, 2)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 285 : 140), spacing: DS.Space.s)],
                spacing: 10
            ) {
                ForEach(Self.inspirations) { card in
                    Button {
                        Haptics.tap()
                        prompt = card.prompt
                        aspectRatio = card.aspect
                        dismissKeyboard()
                    } label: {
                        inspirationTile(card)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ai.image.inspiration.\(card.id)")
                }
            }
        }
    }

    private func inspirationTile(_ card: InspirationCard) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Image(systemName: card.icon)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Spacer()
                Text(card.aspect.displayLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(card.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(card.tag)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .padding(DS.Space.s)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: DS.Radius.m))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).strokeBorder(WuMindStudioTheme.cinemaBorder))
    }

    // MARK: - Gallery Session Block (Grok Imagine Visual Feed)

    private func sessionBlock(_ session: StudioSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Prompt pill + metadata header (mirrors Grok's "大象" pill above the gallery)
            HStack(alignment: .center, spacing: 8) {
                Button {
                    Haptics.tap()
                    prompt = session.rawPrompt
                    showToast("已填入该提示词")
                } label: {
                    HStack(spacing: 5) {
                        Text(session.rawPrompt)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let styleName = session.styleName {
                            Text(styleName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(providerAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(providerAccent.opacity(0.14), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(isDark ? 0.12 : 0.06), lineWidth: 0.7)
                    )
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                sessionStatusBadge(session)
            }

            if let errorMessage = session.errorMessage, session.completedSlots.isEmpty {
                errorBanner(message: errorMessage, retryPrompt: session.rawPrompt)
            } else {
                let columns: [GridItem] = session.slots.count == 1
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]

                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(session.slots) { slot in
                        galleryCard(slot: slot, session: session, isHeroSingle: session.slots.count == 1)
                    }
                }

                if let errorMessage = session.errorMessage, !session.completedSlots.isEmpty {
                    Text("部分图片生成失败：\(errorMessage)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func sessionStatusBadge(_ session: StudioSession) -> some View {
        if session.isGenerating {
            TimelineView(.periodic(from: session.startedAt, by: 0.2)) { context in
                let sec = max(0.0, context.date.timeIntervalSince(session.startedAt))
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(String(format: "%.1fs", sec))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
            }
        } else {
            HStack(spacing: 4) {
                Text(session.quality.shortLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(session.quality == .hd ? Color.amberStudio : providerAccent)
                if let fastest = session.fastestSeconds {
                    Text("· \(String(format: "%.1fs", fastest))")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(isDark ? 0.07 : 0.05), in: Capsule())
        }
    }

    private func galleryCard(slot: StudioSlot, session: StudioSession, isHeroSingle: Bool) -> some View {
        let ratio = CGFloat(session.aspectRatio.widthToHeight)
        let cornerRadius: CGFloat = isHeroSingle ? 20 : 14
        let isWide = session.aspectRatio.widthToHeight > 1.1

        return ZStack {
            if let uiImage = slot.image {
                Button {
                    dismissKeyboard()
                    Haptics.tap()
                    lightboxItem = LightboxItem(session: session, initialIndex: slot.index)
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Color.clear
                            .aspectRatio(ratio, contentMode: .fit)
                            .overlay(
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFill()
                            )
                            .clipped()

                        HStack(spacing: 4) {
                            if session.quality == .hd {
                                Text("HD")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.56), in: Capsule())
                            }
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.48), in: Circle())
                        }
                        .padding(8)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("生成的图片")
                .contextMenu {
                    Button {
                        lightboxItem = LightboxItem(session: session, initialIndex: slot.index)
                    } label: {
                        Label("全屏查看", systemImage: "viewfinder")
                    }
                    Button {
                        loadImageAsReference(uiImage)
                        promptFocused = true
                    } label: {
                        Label("以图改图", systemImage: "photo.badge.plus")
                    }
                    Button {
                        triggerImageToImageAction(image: uiImage, prompt: session.rawPrompt, mode: .variation)
                    } label: {
                        Label("生成变体", systemImage: "square.on.square")
                    }
                    Button {
                        triggerImageToImageAction(image: uiImage, prompt: session.rawPrompt, mode: .upscale)
                    } label: {
                        Label("超清放大", systemImage: "sparkles")
                    }
                    Button {
                        saveImageToAlbum(uiImage)
                    } label: {
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        let title = String(session.rawPrompt.prefix(12)).trimmingCharacters(in: .whitespacesAndNewlines)
                        _ = WuMindCharacterVaultStore.shared.saveImageAsAsset(
                            name: title.isEmpty ? "新角色" : title,
                            image: uiImage,
                            appearancePrompt: session.rawPrompt
                        )
                        Haptics.success()
                        showToast("已存入「资产 › 角色资产库」，可跨剧锁脸复用")
                    } label: {
                        Label("存为角色资产", systemImage: "person.crop.rectangle.stack.fill")
                    }
                    Button {
                        UIPasteboard.general.string = session.rawPrompt
                        showToast("已复制提示词")
                    } label: {
                        Label("复制提示词", systemImage: "doc.on.doc")
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if slot.failed {
                Color.clear
                    .aspectRatio(ratio, contentMode: .fit)
                    .background(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
                    .overlay(
                        VStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("该张未生成")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    )
            } else {
                StudioShimmerCard(
                    aspectRatio: ratio,
                    accent: providerAccent,
                    startedAt: session.startedAt,
                    slotLabel: session.slots.count > 1 ? "#\(slot.index + 1)" : session.quality.shortLabel,
                    isDark: isDark
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.45), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(isDark ? 0.35 : 0.08), radius: 10, y: 4)
        .frame(maxWidth: isHeroSingle ? (isWide ? 560 : 420) : .infinity)
    }

    private func errorBanner(message: String, retryPrompt: String?) -> some View {
        let classified = lastClassifiedError
        let categoryTitle = classified?.title ?? "生成未完成"
        let categoryTag = classified?.category.label ?? "接口错误"
        let safeRetryLabel = (classified?.isRetryableWithSameIdempotencyKey == true) ? "安全重试（同幂等键）" : "重试"
        let route = availabilityState.routeKind
        let targetDisplay: String = {
            switch route {
            case .managedGateway:
                let host = (try? WuMindGatewayClient.normalizedGatewayURL(wmStore.gatewayBaseURL).host) ?? "未配置网关"
                return "路由：Yong 内置 · \(host)"
            case .ownAIHubMix:
                let host = credentialSnapshot.aihubmixConnection?.resolvedHost ?? "aihubmix.com"
                return "路由：自有 API · AIHubMix（\(host)）"
            case .ownDirectVendor:
                let host = model.provider.resolvedHost(baseURL: AIProviderEndpoints.baseURL(for: model.provider))
                return "路由：自有 API · \(host)"
            }
        }()

        return AppSectionCard {
            Label(categoryTitle, systemImage: "exclamationmark.circle")
                .font(DS.Font.headline)
            Text(message).font(.subheadline)
            Text("\(categoryTag) · \(targetDisplay)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let retryPrompt, !retryPrompt.isEmpty {
                Button {
                    Haptics.tap()
                    startGeneration(rawPrompt: retryPrompt, overrideQuality: nil)
                } label: {
                    Label(safeRetryLabel, systemImage: "arrow.clockwise")
                        .frame(minHeight: 44)
                }
            }
            if useManagedGateway {
                Button("刷新内置目录") { refreshManagedCatalogIfNeeded(force: true) }
                    .frame(minHeight: 44)
            } else {
                Button(route == .ownAIHubMix ? "检查 AIHubMix 连接" : "检查 Key / 接口") {
                    dismissKeyboard()
                    if route == .ownAIHubMix || ownConnectionPreference == .aihubmix {
                        settingAIHubMix = true
                    } else {
                        settingKey = true
                    }
                }
                .frame(minHeight: 44)
            }
            if !diagnostics.isEmpty {
                Button("诊断") {
                    dismissKeyboard()
                    showingDiagnostics = true
                }
                .frame(minHeight: 44)
            }
        }
    }

    // MARK: - Compact Bottom Composer Dock

    private var generateBar: some View {
        let estText: String? = {
            guard useManagedGateway, let m = activeManagedImageModel, m.unitPriceYuan > 0 else { return nil }
            let count = referenceImage != nil ? 1 : batchCount
            return String(format: "¥%.2f", m.unitPriceYuan * Double(count))
        }()
        return YongFloatingComposerSurface(cornerRadius: 22, padding: 12) {
            HStack(spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    Menu {
                        Button {
                            dismissKeyboard()
                            showingRefPhotoPicker = true
                        } label: { Label("从相册选择参考图", systemImage: "photo.on.rectangle") }
                        Button {
                            dismissKeyboard()
                            showingRefFileImporter = true
                        } label: { Label("从文件导入参考图", systemImage: "folder") }
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(WuMindStudioTheme.klingTileFill)
                            if let referenceThumbnail {
                                Image(uiImage: referenceThumbnail)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 60, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            } else {
                                VStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                    Text("参考图")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                }
                            }
                        }
                        .frame(width: 60, height: 60)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(referenceImage != nil ? WuMindStudioTheme.accent.opacity(0.65) : WuMindStudioTheme.klingRimBorder, lineWidth: 0.75)
                        )
                    }
                    .disabled(isGenerating)
                    .accessibilityIdentifier("ai.image.addReference")

                    if referenceImage != nil {
                        Button {
                            referenceImage = nil
                            self.referenceThumbnail = nil
                            referencePrepNote = nil
                            referencePrepMs = 0
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 18, height: 18)
                                .background(Color.black.opacity(0.78), in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .accessibilityLabel("移除参考图")
                        .disabled(isGenerating)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    TextField(
                        referenceImage == nil ? "描述主体、构图、光线与氛围…" : "描述如何修改参考图…",
                        text: $sessionStore.prompt,
                        axis: .vertical
                    )
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    .lineLimit(2...5)
                    .focused($promptFocused)
                    .disabled(isGenerating)
                    .submitLabel(.send)
                    .onSubmit { handleGenerateTap() }
                    .accessibilityLabel("画面描述")
                    .accessibilityIdentifier("ai.image.prompt")

                    if let referencePrepNote {
                        Text(referencePrepNote)
                            .font(.footnote)
                            .foregroundStyle(WuMindStudioTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(spacing: 6) {
                    Button {
                        enhancePromptWithAI()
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
                    .disabled(isGenerating || isEnhancingPrompt || cleanedPrompt.isEmpty)
                    .accessibilityLabel("AI 润色提示词")

                    if promptFocused {
                        Button { dismissKeyboard() } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: 12))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                .frame(width: 30, height: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("收起键盘")
                        .accessibilityIdentifier("ai.image.dismissKeyboard")
                    }
                }
            }

            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        compactModelChip
                        compactAspectChip
                        compactCountChip
                        compactStyleChip

                        Button {
                            dismissKeyboard()
                            Haptics.tap()
                            showingAdvancedSheet = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle((!negativePrompt.isEmpty || seedLockEnabled) ? WuMindStudioTheme.accent : WuMindStudioTheme.cinemaTextPrimary)
                                .frame(width: 34, height: 34)
                                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .disabled(isGenerating)
                        .accessibilityLabel("高级出图参数")
                        .accessibilityIdentifier("ai.image.settings")
                    }
                }

                Button {
                    if isGenerating { stopGeneration() } else { handleGenerateTap() }
                } label: {
                    HStack(spacing: 5) {
                        if isGenerating {
                            Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                        }
                        Text(isGenerating ? "停止" : (estText.map { "生成 \($0)" } ?? "生成"))
                    }
                    .frame(minHeight: 16)
                }
                .buttonStyle(YongPrimaryButtonStyle())
                .disabled(!isGenerating && !isPromptValid)
                .accessibilityIdentifier("ai.image.generate")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
    }

    private func composerPill(icon: String, text: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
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

    private var compactModelChip: some View {
        Menu {
            if useManagedGateway {
                Section("Yong 内置已开通生图") {
                    if wmStore.enabledManagedImageModels.isEmpty {
                        Text("当前网关尚未启用内置生图模型")
                    } else {
                        ForEach(wmStore.enabledManagedImageModels) { m in
                            Button {
                                Haptics.select()
                                managedSelectedImageID = m.id
                                if let matched = AIImageTool.models.first(where: { $0.id.lowercased() == m.id.lowercased() }) {
                                    model = matched
                                }
                            } label: {
                                let tag = m.supportsImageEdit ? "图生图" : "文生图"
                                Label(
                                    "\(m.displayName) · \(tag) · \(m.pricingSummary)",
                                    systemImage: m.id.lowercased() == activeEvaluationModel.id.lowercased() ? "checkmark" : "photo"
                                )
                            }
                        }
                    }
                }
            } else {
                let snap = credentialSnapshot
                Section("选择出图模型（\(availabilityState.routeBadge)）") {
                    ForEach(AIImageTool.models) { item in
                        let eval = AIImageStudioAvailability.evaluate(model: item, hasReferenceImage: false, snapshot: snap)
                        Button {
                            Haptics.select()
                            model = item
                        } label: {
                            HStack {
                                Text("\(item.displayName) · \(item.supportsReferenceImage ? "支持参考图" : "仅文生图")")
                                if item == model {
                                    Image(systemName: "checkmark")
                                } else if eval.isReady {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            composerPill(icon: "cube", text: activeModelDisplayName)
        }
        .disabled(isGenerating)
        .accessibilityIdentifier("ai.image.model")
    }

    private var compactAspectChip: some View {
        Menu {
            ForEach(AIImageTool.AspectRatio.allCases) { ratio in
                Button {
                    Haptics.select()
                    aspectRatio = ratio
                } label: {
                    Label(aspectMenuLabel(ratio), systemImage: aspectRatio == ratio ? "checkmark" : aspectIcon(ratio))
                }
            }
        } label: {
            HStack(spacing: 5) {
                aspectFrameShape(aspectRatio)
                Text(aspectRatio.displayLabel)
                    .font(.caption.weight(.medium).monospacedDigit())
            }
            .foregroundStyle(DS.Palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .background(DS.Palette.surfaceSunken, in: Capsule())
            .overlay(Capsule().strokeBorder(WuMindStudioTheme.cinemaBorder, lineWidth: 0.7))
        }
        .disabled(isGenerating)
        .accessibilityIdentifier("ai.image.aspect")
    }

    private func aspectFrameShape(_ ratio: AIImageTool.AspectRatio) -> some View {
        let r = ratio.widthToHeight
        let maxDim: CGFloat = 13
        let w: CGFloat = r >= 1 ? maxDim : max(5, maxDim * r)
        let h: CGFloat = r >= 1 ? max(5, maxDim / r) : maxDim
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .stroke(DS.Palette.accent, lineWidth: 1.3)
            .frame(width: w, height: h)
    }

    private var compactCountChip: some View {
        Menu {
            ForEach([1, 2, 4], id: \.self) { count in
                Button {
                    Haptics.select()
                    batchCount = count
                } label: {
                    Label("\(count) 张", systemImage: batchCount == count ? "checkmark" : "square.grid.2x2")
                }
            }
        } label: {
            composerPill(icon: "square.grid.2x2", text: "\(referenceImage != nil ? 1 : batchCount)张")
        }
        .disabled(isGenerating || referenceImage != nil)
        .accessibilityIdentifier("ai.image.count")
    }

    private var compactStyleChip: some View {
        Menu {
            ForEach(StudioStylePreset.allCases) { preset in
                Button {
                    Haptics.select()
                    selectedStyle = preset
                } label: {
                    Label(preset.title, systemImage: selectedStyle == preset ? "checkmark" : preset.icon)
                }
            }
        } label: {
            composerPill(
                icon: selectedStyle.icon,
                text: selectedStyle == .none ? "风格" : selectedStyle.title,
                highlighted: selectedStyle != .none
            )
        }
        .disabled(isGenerating)
        .accessibilityIdentifier("ai.image.styleMenu")
    }

    // MARK: - Advanced Settings Sheet (Channel, Quality, 10 Visual Ratios, Negative Prompt, Seed, Diagnostics)

    private var advancedSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("出图通道与画质") {
                    routeStatusBar
                    qualityPicker
                }

                Section("全部 10 种画幅比例") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                        ForEach(AIImageTool.AspectRatio.allCases) { ratio in
                            let selected = aspectRatio == ratio
                            Button {
                                Haptics.select()
                                aspectRatio = ratio
                            } label: {
                                VStack(spacing: 5) {
                                    aspectFrameShape(ratio)
                                    Text(ratio.displayLabel)
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                }
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(
                                    selected ? DS.Palette.accent.opacity(0.16) : DS.Palette.surfaceSunken,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? DS.Palette.accent : Color.clear, lineWidth: 1.4)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("反向提示词（避免元素）") {
                    TextField("例如：模糊、畸形手指、水印、文字乱码", text: $negativePrompt, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("随机种子（实验性锁定）") {
                    Toggle("锁定 Seed", isOn: $seedLockEnabled)
                    if seedLockEnabled {
                        TextField("输入数字 Seed（如 42）", text: $seedValueText)
                            .keyboardType(.numberPad)
                            .accessibilityLabel("随机种子数值")
                    }
                }

                Section("诊断与日志") {
                    Button {
                        showingAdvancedSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            showingDiagnostics = true
                        }
                    } label: {
                        LabeledContent("脱敏诊断日志", value: "\(diagnostics.count) 条")
                    }
                    .accessibilityIdentifier("ai.image.diagnostics")
                }
            }
            .studioEditorKeyboard()
            .navigationTitle("高级出图设置")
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
        } label: { Text(title) }
        .font(.subheadline)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var qualityPicker: some View {
        Menu {
            ForEach(AIImageTool.Quality.allCases) { tier in
                Button {
                    Haptics.select()
                    quality = tier
                } label: {
                    Label(tier.detailLabel, systemImage: quality == tier ? "checkmark" : "camera.aperture")
                }
            }
        } label: {
            parameterRow("画质档位", value: quality.detailLabel)
        }
        .accessibilityIdentifier("ai.image.speed")
    }

    // MARK: - Reference Image Preparation (Smart Downscale <= 1536px before upload!)

    private func handlePickedReferencePhoto(_ item: PhotosPickerItem) {
        Task { @MainActor in
            let prepStart = Date()
            defer { pickedRefPhotoItem = nil }
            guard let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty else {
                showToast("未能读取所选参考图，请重试")
                return
            }
            await applyPreparedReferenceImage(rawData: raw, filename: "reference.jpg", startedAt: prepStart)
        }
    }

    private func handleImportedReferenceFile(_ result: Result<[URL], Error>) {
        let prepStart = Date()
        guard case .success(let urls) = result, let url = urls.first else { return }
        Task { @MainActor in
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            guard let raw = try? Data(contentsOf: url), !raw.isEmpty else {
                showToast("未能读取导入的图片文件")
                return
            }
            await applyPreparedReferenceImage(rawData: raw, filename: url.lastPathComponent, startedAt: prepStart)
        }
    }

    private func applyPreparedReferenceImage(rawData: Data, filename: String, startedAt: Date) async {
        let prepared = await Task.detached(priority: .userInitiated) { () -> (Data, UIImage, CGSize, Int, Int)? in
            guard let original = UIImage(data: rawData) else { return nil }
            let maxSide: CGFloat = 1536
            let origW = original.size.width * original.scale
            let origH = original.size.height * original.scale
            let scale = min(1.0, maxSide / max(1, max(origW, origH)))
            let targetSize = CGSize(width: max(1, (origW * scale).rounded()), height: max(1, (origH * scale).rounded()))

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                original.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            guard let jpegData = resized.jpegData(compressionQuality: 0.85) else { return nil }
            return (jpegData, resized, targetSize, max(1, rawData.count / 1024), max(1, jpegData.count / 1024))
        }.value

        guard let (jpegData, resized, targetSize, origKB, scaledKB) = prepared else {
            showToast("图片格式不支持或压缩失败，请选择 JPG / PNG 图片")
            return
        }
        let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
        referenceImage = AIImageTool.ReferenceImage(data: jpegData, mimeType: "image/jpeg", filename: "reference.jpg")
        referenceThumbnail = resized
        referencePrepMs = elapsedMs
        referencePrepNote = "\(Int(targetSize.width))×\(Int(targetSize.height)) · \(origKB)KB→\(scaledKB)KB · 预处理 \(elapsedMs)ms"
        showToast("参考图已优化缩放（\(scaledKB)KB）")
    }

    private func loadImageAsReference(_ image: UIImage) {
        let prepStart = Date()
        Task { @MainActor in
            let prepared = await Self.encodeUIImageAsReferenceOffMain(image)
            guard let (jpegData, resized, targetSize) = prepared else {
                showToast("载入参考图失败")
                return
            }
            let elapsedMs = max(1, Int(Date().timeIntervalSince(prepStart) * 1000))
            referenceImage = AIImageTool.ReferenceImage(data: jpegData, mimeType: "image/jpeg", filename: "reference.jpg")
            referenceThumbnail = resized
            referencePrepMs = elapsedMs
            let kb = max(1, jpegData.count / 1024)
            referencePrepNote = "\(Int(targetSize.width))×\(Int(targetSize.height)) · \(kb)KB"
            showToast("已载入为参考图，输入修改指令即可生图")
        }
    }

    nonisolated private static func encodeUIImageAsReferenceOffMain(_ image: UIImage) async -> (Data, UIImage, CGSize)? {
        await Task.detached(priority: .userInitiated) {
            let maxSide: CGFloat = 1536
            let origW = image.size.width * image.scale
            let origH = image.size.height * image.scale
            let scale = min(1.0, maxSide / max(1, max(origW, origH)))
            let targetSize = CGSize(width: max(1, (origW * scale).rounded()), height: max(1, (origH * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            guard let jpegData = resized.jpegData(compressionQuality: 0.85) else { return nil }
            return (jpegData, resized, targetSize)
        }.value
    }

    private enum ImageEditAction {
        case variation
        case upscale
    }

    private func triggerImageToImageAction(image: UIImage, prompt rawPrompt: String, mode: ImageEditAction) {
        guard !isGenerating else { return }
        dismissKeyboard()
        if !activeSupportsReferenceImage {
            if useManagedGateway, let editModel = wmStore.enabledManagedImageEditModels.first {
                managedSelectedImageID = editModel.id
            } else if !useManagedGateway, let refModel = AIImageTool.models.first(where: \.supportsReferenceImage) {
                model = refModel
            }
        }
        Task { @MainActor in
            let prepared = await Self.encodeUIImageAsReferenceOffMain(image)
            guard let (jpegData, resized, targetSize) = prepared else {
                showToast("处理参考图失败")
                return
            }
            let refObj = AIImageTool.ReferenceImage(data: jpegData, mimeType: "image/jpeg", filename: "reference.jpg")
            referenceImage = refObj
            referenceThumbnail = resized
            referencePrepNote = "\(Int(targetSize.width))×\(Int(targetSize.height)) · \(max(1, jpegData.count / 1024))KB"
            referencePrepMs = 20

            let finalPrompt: String
            let overrideQuality: AIImageTool.Quality?
            switch mode {
            case .variation:
                finalPrompt = "\(rawPrompt)，保持构图与主体风格，生成更具创意的新变体"
                overrideQuality = nil
            case .upscale:
                finalPrompt = "\(rawPrompt)，保持原图构图与主体完全一致，提升至超清 2K 细节、锐度与纹理质感"
                overrideQuality = .hd
            }
            startGeneration(rawPrompt: finalPrompt, overrideQuality: overrideQuality, overrideCount: 1, overrideReference: refObj)
        }
    }

    private func enhancePromptWithAI() {
        let base = cleanedPrompt
        guard !base.isEmpty, !isEnhancingPrompt else { return }
        isEnhancingPrompt = true
        Task { @MainActor in
            defer { isEnhancingPrompt = false }
            do {
                let res = try await wmStore.runStatelessChat(
                    messages: [AIProviderMessage(role: .user, text: base)],
                    systemPrompt: "你是顶级 AI 绘画提示词艺术总监。请把用户的简短画面描述润色为细节丰富、画面感强、可直接用于生图的单一中文提示词（包含主体、光影、镜头、材质与氛围）。只输出润色后的提示词本身，不要解释或加引号。",
                    deepThinking: false
                )
                let improved = res.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !improved.isEmpty {
                    prompt = improved
                    showToast("提示词已润色")
                    Haptics.success()
                }
            } catch {
                showToast("润色未完成，请稍后重试")
                Haptics.warning()
            }
        }
    }

    private func switchToReferenceCapableModel() {
        if useManagedGateway {
            if let editModel = wmStore.enabledManagedImageEditModels.first {
                managedSelectedImageID = editModel.id
                showToast("已切换至 \(editModel.displayName)")
            } else {
                showToast("内置目录暂无已开通的参考图模型，请联系管理员。")
            }
        } else if let refModel = AIImageTool.models.first(where: \.supportsReferenceImage) {
            model = refModel
            showToast("已切换至 \(refModel.displayName)")
        }
    }

    // MARK: - Actions & Concurrency

    private func dismissKeyboard() {
        promptFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func hydratePreferences() {
        ownConnectionPreference = AIProviderEndpoints.imageStudioOwnConnectionPreference
        let configuredProviders = Set(AIProvider.allCases.filter { Keychain.providerChatAPIKey($0) != nil })
        let savedModelID = UserDefaults.standard.string(forKey: PrefKey.modelID)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let savedModelID, !savedModelID.isEmpty {
            managedSelectedImageID = savedModelID
            if let exact = AIImageTool.models.first(where: { $0.id.lowercased() == savedModelID.lowercased() }) {
                model = exact
            } else {
                model = AIImageTool.preferredModel(configuredProviders: configuredProviders, lastSelectedID: savedModelID)
            }
        } else {
            model = AIImageTool.preferredModel(configuredProviders: configuredProviders, lastSelectedID: nil)
            if let firstManaged = wmStore.enabledManagedImageModels.first {
                managedSelectedImageID = firstManaged.id
            } else {
                managedSelectedImageID = model.id
            }
        }

        if useManagedGateway,
           let first = wmStore.enabledManagedImageModels.first,
           !wmStore.enabledManagedImageModels.contains(where: { $0.id.lowercased() == managedSelectedImageID.lowercased() }) {
            managedSelectedImageID = first.id
        }

        if let rawQ = UserDefaults.standard.string(forKey: PrefKey.quality),
           let savedQ = AIImageTool.Quality(rawValue: rawQ) {
            quality = savedQ
        }
        if let rawA = UserDefaults.standard.string(forKey: PrefKey.aspect),
           let savedA = AIImageTool.AspectRatio(rawValue: rawA) {
            aspectRatio = savedA
        }
        if let rawS = UserDefaults.standard.string(forKey: PrefKey.style),
           let savedS = StudioStylePreset(rawValue: rawS) {
            selectedStyle = savedS
        }
        let savedCount = UserDefaults.standard.integer(forKey: PrefKey.batchCount)
        if [1, 2, 4].contains(savedCount) {
            batchCount = savedCount
        }
        syncProviderState()
        refreshCredentialSnapshot()
        credentialRevision += 1
        if useManagedGateway {
            refreshManagedCatalogIfNeeded(force: wmStore.enabledManagedImageModels.isEmpty)
        }
    }

    private func refreshManagedCatalogIfNeeded(force: Bool) {
        guard useManagedGateway, wmStore.hasGatewayURL, !isSyncingManagedCatalog else { return }
        if !force && !wmStore.enabledManagedImageModels.isEmpty { return }
        isSyncingManagedCatalog = true
        Task { @MainActor in
            defer {
                isSyncingManagedCatalog = false
                refreshCredentialSnapshot()
                credentialRevision += 1
            }
            try? await wmStore.syncManagedGatewayConfig()
            if let first = wmStore.enabledManagedImageModels.first,
               managedSelectedImageID.isEmpty || !wmStore.enabledManagedImageModels.contains(where: { $0.id.lowercased() == managedSelectedImageID.lowercased() }) {
                managedSelectedImageID = first.id
            }
        }
    }

    private func invalidatePendingRetryKey() {
        pendingRetrySignature = nil
        pendingRetryIdempotencyKey = nil
    }

    private func recordDiagnostic(_ entry: AIImageRequestDiagnostic) {
        diagnostics.insert(entry, at: 0)
        if diagnostics.count > 20 {
            diagnostics.removeLast(diagnostics.count - 20)
        }
    }

    private func persistPreferences() {
        UserDefaults.standard.set(model.id, forKey: PrefKey.modelID)
        UserDefaults.standard.set(quality.rawValue, forKey: PrefKey.quality)
        UserDefaults.standard.set(aspectRatio.rawValue, forKey: PrefKey.aspect)
        UserDefaults.standard.set(batchCount, forKey: PrefKey.batchCount)
        UserDefaults.standard.set(selectedStyle.rawValue, forKey: PrefKey.style)
    }

    private func syncProviderState() {
        hasKey = Keychain.providerChatAPIKey(model.provider) != nil
        customHost = AIProviderEndpoints.displayHost(for: model.provider)
    }

    private func handleGenerateTap() {
        guard !isGenerating, isPromptValid else { return }
        dismissKeyboard()

        switch availabilityState {
        case .ready:
            break
        case .referenceImageUnsupported(_, let name):
            Haptics.warning()
            let msg = "当前模型（\(name)）仅支持纯文生图，不支持参考图编辑；请先切换支持参考图的模型后再生成。"
            failureMessage = msg
            lastClassifiedError = AIImageClassifiedError(category: .apiError, title: "模型不支持参考图", message: msg)
            return
        case .managedModelNotEnabled(_, let name, _):
            Haptics.warning()
            let msg = "\(name) 在 Yong 内置通道暂未开通，不会要求填写厂商 Key 或自动切换自有 API。"
            failureMessage = msg
            lastClassifiedError = AIImageClassifiedError(category: .modelNotEnabled, title: "模型未开通", message: msg, httpStatus: 403)
            return
        case .managedCatalogSyncing:
            Haptics.warning()
            showToast("正在同步 Yong 内置目录，请稍候…")
            return
        case .managedGatewayConfigInvalid(let detail):
            Haptics.warning()
            failureMessage = detail
            lastClassifiedError = AIImageClassifiedError(category: .missingConnection, title: "网关配置无效", message: detail)
            return
        case .managedLoginRequired(let detail):
            Haptics.warning()
            failureMessage = detail
            lastClassifiedError = AIImageClassifiedError(category: .missingConnection, title: "需登录 Yong 账号", message: detail)
            return
        case .missingConnection(_, let title, let detail, let action):
            Haptics.warning()
            failureMessage = detail
            lastClassifiedError = AIImageClassifiedError(category: .missingConnection, title: title, message: detail)
            switch action {
            case .configureAIHubMix:
                settingAIHubMix = true
            case .configureDirectVendor:
                settingKey = true
            case .openGatewayAccount:
                break
            }
            return
        }

        Haptics.tap()
        let text = cleanedPrompt
        startGeneration(rawPrompt: text, overrideQuality: nil)
    }

    private func startGeneration(
        rawPrompt: String,
        overrideQuality: AIImageTool.Quality?,
        overrideCount: Int? = nil,
        overrideReference: AIImageTool.ReferenceImage? = nil
    ) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetRef = overrideReference ?? referenceImage
        let prepMs = targetRef != nil ? referencePrepMs : 0
        if targetRef != nil && !activeSupportsReferenceImage {
            failureMessage = "当前模型不支持参考图编辑，请切换到支持参考图的模型（绝不悄悄降级）。"
            return
        }

        let snap = credentialSnapshot
        let currentRoute = availabilityState.routeKind
        let targetModel = activeEvaluationModel
        let targetQuality = overrideQuality ?? quality
        let targetAspect = aspectRatio
        let targetCount = targetRef != nil ? 1 : (overrideCount ?? batchCount)
        var effectivePrompt = selectedStyle.promptSuffix.map { trimmed + $0 } ?? trimmed
        let cleanNeg = negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanNeg.isEmpty {
            effectivePrompt += "，避免元素：\(cleanNeg)"
        }
        let cleanSeed = seedValueText.trimmingCharacters(in: .whitespacesAndNewlines)
        if seedLockEnabled && !cleanSeed.isEmpty {
            effectivePrompt += " [seed:\(cleanSeed)]"
        }
        let workModelID = useManagedGateway ? (activeManagedImageModel?.id ?? targetModel.id) : targetModel.id

        // Deterministic idempotency key: retry after timeout/network interruption reuses the EXACT same key!
        let accountSession = wmStore.managedSessionID
        let owner = WuMindWorksStore.shared.currentOwnerID
        let referenceDigest = targetRef.map { Data(SHA256.hash(data: $0.data)).base64EncodedString() } ?? ""
        let signatureParts: [String] = [owner, accountSession.uuidString, currentRoute.rawValue, workModelID,
                                       effectivePrompt, targetQuality.rawValue, targetAspect.rawValue,
                                       String(targetCount), referenceDigest]
        let requestSignature = Data(SHA256.hash(data: Data(signatureParts.map {
            "\($0.utf8.count):\($0)"
        }.joined().utf8))).base64EncodedString()
        let idemKey: String
        if let savedSig = pendingRetrySignature, savedSig == requestSignature, let savedKey = pendingRetryIdempotencyKey {
            idemKey = savedKey
        } else {
            idemKey = "img-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))"
        }
        let clientReqID = "CLI-\(UUID().uuidString.prefix(8))"

        let runID = UUID()
        let sessionID = UUID()
        let startedAt = Date()
        let initialSlots = (0..<targetCount).map { StudioSlot(id: UUID(), index: $0) }
        let displayOverride = useManagedGateway ? activeManagedImageModel?.displayName : nil
        let newSession = StudioSession(
            id: sessionID,
            rawPrompt: trimmed,
            effectivePrompt: effectivePrompt,
            styleName: selectedStyle == .none ? nil : selectedStyle.title,
            model: targetModel,
            modelDisplayOverride: displayOverride,
            usedReferenceImage: targetRef != nil,
            quality: targetQuality,
            aspectRatio: targetAspect,
            startedAt: startedAt,
            slots: initialSlots,
            finishedAt: nil,
            errorMessage: nil,
            stageTiming: nil
        )

        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
            sessions.insert(newSession, at: 0)
            if sessions.count > 12 {
                sessions.removeLast(sessions.count - 12)
            }
        }
        failureMessage = nil
        lastClassifiedError = nil
        activeRunID = runID

        let modeString = targetRef != nil ? "image_edit" : "text_to_image"
        let work = WuMindWorksStore.shared.recordSubmittedTask(
            workType: .image,
            title: String(trimmed.prefix(40)),
            prompt: trimmed,
            modelID: workModelID,
            params: [
                "tier": targetQuality.shortLabel,
                "aspect": targetAspect.apiRatio,
                "mode": modeString,
                "route": currentRoute.rawValue,
            ],
            status: "in_progress",
            progress: 15,
            idempotencyKey: idemKey
        )

        // PATH 1: WuMind 内置 (Managed Billing Gateway) — NEVER reads local vendor keys, NEVER falls back to Own API!
        if useManagedGateway {
            guard let managedModel = activeManagedImageModel else {
                let msg = "\(targetModel.shortStudioName) 在 Yong 内置通道暂未开通（不会要求填写厂商 Key，也不会静默切至自有 API）。"
                failureMessage = msg
                lastClassifiedError = AIImageClassifiedError(category: .modelNotEnabled, title: "模型未开通", message: msg, httpStatus: 403)
                recordDiagnostic(
                    .sanitized(
                        requestID: clientReqID,
                        route: .managedGateway,
                        modelID: targetModel.id,
                        mode: modeString,
                        endpointDisplay: "wumind-gateway/local-guard",
                        httpStatus: 403,
                        errorCategory: .modelNotEnabled,
                        billingResult: "not_charged",
                        idempotencyKey: idemKey,
                        succeeded: false
                    )
                )
                finalizeSession(sessionID: sessionID, errorMessage: msg)
                WuMindWorksStore.shared.failWork(id: work.id, errorMessage: msg)
                activeRunID = nil
                return
            }

            let sizeStr = targetAspect.openAISize
            let qStr: String = {
                switch targetQuality {
                case .fast: return "low"
                case .balanced: return "medium"
                case .hd: return "high"
                }
            }()

            activeTask = Task { @MainActor in
                defer {
                    if activeRunID == runID {
                        activeRunID = nil
                        activeTask = nil
                        liveStageLabel = nil
                    }
                }
                do {
                    liveStageLabel = targetRef != nil ? "正在上传参考图并提交…" : "正在提交生图任务…"
                    let request = try await wmStore.managedRequest()
                    guard request.sessionID == accountSession, wmStore.channel == .managed,
                          owner == WuMindWorksStore.shared.currentOwnerID, activeRunID == runID else {
                        throw CancellationError()
                    }
                    let reqStart = Date()
                    liveStageLabel = "正在用「\(managedModel.displayName)」绘制…"
                    WuMindWorksStore.shared.updateProgress(id: work.id, status: "in_progress", progress: 55)
                    let res = try await WuMindGatewayClient().generateManagedImages(
                        gatewayURL: request.gateway,
                        userToken: request.token,
                        modelID: managedModel.id,
                        prompt: effectivePrompt,
                        size: sizeStr,
                        aspectRatio: targetAspect.apiRatio,
                        quality: qStr,
                        n: targetCount,
                        outputFormat: "jpeg",
                        referenceImage: targetRef,
                        idempotencyKey: idemKey
                    )
                    try wmStore.validateManagedRequest(request)
                    WuMindWorksStore.shared.recordAmounts(work, estimate: managedModel.unitPriceYuan * Double(targetCount), final: res.billing)
                    guard res.model == managedModel.id else {
                        wmStore.observeManaged(.init(key: idemKey, model: managedModel.id, capability: .image, outcome: .mismatch), session: accountSession)
                        let hint = "返回型号与所选不一致，请核对原任务与账单。未自动重发。"
                        failureMessage = hint
                        finalizeSession(sessionID: sessionID, errorMessage: hint)
                        WuMindWorksStore.shared.markStatusUnconfirmed(id: work.id, upstreamJobID: nil, message: hint)
                        return
                    }
                    guard activeRunID == runID, !Task.isCancelled else {
                        WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
                        return
                    }
                    let netMs = Int(Date().timeIntervalSince(reqStart) * 1000)
                    let gwMs = res.timing?.gatewaySubmitMs ?? max(1, netMs / 8)
                    let upMs = res.timing?.upstreamGenerateMs ?? max(1, netMs - gwMs)

                    liveStageLabel = "正在解码并显示…"
                    WuMindWorksStore.shared.updateProgress(id: work.id, status: "in_progress", progress: 85)
                    let renderStart = Date()
                    var decodedItems: [(idx: Int, data: Data, mime: String, ext: String)] = []
                    for (idx, item) in res.data.enumerated() {
                        if let raw = Data(base64Encoded: item.b64_json),
                           let decoded = await Self.decodeImageOffMain(raw) {
                            guard activeRunID == runID, owner == WuMindWorksStore.shared.currentOwnerID,
                                  accountSession == wmStore.managedSessionID, !Task.isCancelled else { throw CancellationError() }
                            let detected = Self.detectImageMimeAndExt(raw)
                            decodedItems.append((idx, raw, detected.mime, detected.ext))
                            updateSlot(
                                sessionID: sessionID,
                                slotIndex: idx,
                                image: UIImage(cgImage: decoded.0),
                                pixelSize: decoded.1,
                                elapsed: Date().timeIntervalSince(startedAt)
                            )
                        } else {
                            markSlotFailed(sessionID: sessionID, slotIndex: idx)
                        }
                    }
                    let displayMs = max(1, Int(Date().timeIntervalSince(renderStart) * 1000))
                    let totalMs = Int(Date().timeIntervalSince(startedAt) * 1000) + prepMs
                    let timing = WuMindCloudWorkTiming(
                        uploadPrepareMs: prepMs,
                        gatewaySubmitMs: gwMs,
                        upstreamGenerateMs: upMs,
                        displayRenderMs: displayMs,
                        totalMs: totalMs
                    )
                    if let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) {
                        sessions[sIdx].stageTiming = timing
                    }
                    let decodedAny = !decodedItems.isEmpty
                    wmStore.observeManaged(.init(key: idemKey, model: managedModel.id, capability: .image,
                                                 outcome: decodedAny ? .delivered : .interrupted), session: accountSession)
                    let decodeFailureMsg = res.data.isEmpty
                        ? "网关未返回可用图片。"
                        : "网关返回的图片数据无法解码显示。"
                    if let first = decodedItems.first {
                        _ = WuMindWorksStore.shared.completeWork(
                            id: work.id,
                            assetData: first.data,
                            assetMime: first.mime,
                            assetExtension: first.ext,
                            timing: timing,
                            remoteWorkID: res.workID
                        )
                        // Persist all additional batch slots (idx > 0) so none are lost
                        for extra in decodedItems.dropFirst() {
                            let extraWork = WuMindWorksStore.shared.recordSubmittedTask(
                                workType: .image,
                                title: "\(String(trimmed.prefix(34))) (#\(extra.idx + 1))",
                                prompt: trimmed,
                                modelID: managedModel.id,
                                params: [
                                    "tier": targetQuality.shortLabel,
                                    "aspect": targetAspect.apiRatio,
                                    "mode": modeString,
                                    "route": currentRoute.rawValue,
                                    "batchIndex": "\(extra.idx + 1)",
                                ],
                                status: "in_progress",
                                progress: 95,
                                idempotencyKey: "\(idemKey)-s\(extra.idx)"
                            )
                            _ = WuMindWorksStore.shared.completeWork(
                                id: extraWork.id,
                                assetData: extra.data,
                                assetMime: extra.mime,
                                assetExtension: extra.ext,
                                timing: timing
                            )
                        }
                    } else {
                        WuMindWorksStore.shared.failWork(id: work.id, errorMessage: decodeFailureMsg)
                    }
                    let billingDesc: String = {
                        if res.idempotentReplay == true {
                            return "幂等回放（0 重复扣费）"
                        }
                        if let b = res.billing {
                            return String(format: "Yong 实扣 ¥%.3f · 余额 ¥%.2f", b.costYuan, b.balanceYuan)
                        }
                        return res.billingResult ?? "Yong 已结算"
                    }()
                    recordDiagnostic(
                        .sanitized(
                            requestID: res.requestID ?? clientReqID,
                            route: .managedGateway,
                            modelID: managedModel.id,
                            mode: modeString,
                            endpointDisplay: res.endpoint ?? "/v1/images",
                            httpStatus: 200,
                            errorCategory: decodedAny ? nil : .apiError,
                            billingResult: billingDesc,
                            idempotencyKey: idemKey,
                            succeeded: decodedAny
                        )
                    )
                    invalidatePendingRetryKey()
                    finalizeSession(sessionID: sessionID, errorMessage: decodedAny ? nil : decodeFailureMsg)
                    if let b = res.billing { wmStore.managedBalanceYuan = b.balanceYuan }
                    try? await wmStore.refreshManagedAccount()
                    if decodedAny {
                        Haptics.success()
                    } else {
                        failureMessage = decodeFailureMsg
                        lastClassifiedError = AIImageClassifiedError(category: .apiError, title: "图片解码失败", message: decodeFailureMsg, httpStatus: 200)
                        Haptics.warning()
                    }
                } catch is CancellationError {
                    finalizeSession(sessionID: sessionID, errorMessage: "已停止等待。")
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
                } catch {
                    guard activeRunID == runID, !Task.isCancelled else {
                        WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
                        return
                    }
                    guard accountSession == wmStore.managedSessionID, owner == WuMindWorksStore.shared.currentOwnerID else { return }
                    if let outcome = YongModelHealth.Outcome.gateway(error) {
                        wmStore.observeManaged(.init(key: idemKey, model: managedModel.id, capability: .image, outcome: outcome), session: accountSession)
                    }
                    let classified = AIImageErrorClassifier.classify(error: error, route: .managedGateway)
                    if classified.isRetryableWithSameIdempotencyKey {
                        pendingRetrySignature = requestSignature
                        pendingRetryIdempotencyKey = idemKey
                    } else {
                        invalidatePendingRetryKey()
                    }
                    lastClassifiedError = classified
                    failureMessage = classified.message
                    recordDiagnostic(
                        .sanitized(
                            requestID: clientReqID,
                            route: .managedGateway,
                            modelID: managedModel.id,
                            mode: modeString,
                            endpointDisplay: "wumind-gateway/\(modeString)",
                            httpStatus: classified.httpStatus,
                            errorCategory: classified.category,
                            billingResult: "未扣费（预留已释放）",
                            idempotencyKey: idemKey,
                            succeeded: false
                        )
                    )
                    finalizeSession(sessionID: sessionID, errorMessage: classified.message)
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: classified.message)
                    Haptics.warning()
                }
            }
            return
        }

        // PATH 2: 自有 API (AIHubMix Decoupled Connection OR Direct Vendor Key — 0 WuMind balance deduction!)
        guard let ownTarget = AIImageStudioAvailability.resolveOwnExecutionTarget(
            model: targetModel,
            snapshot: snap,
            directAPIKeyProvider: { Keychain.providerChatAPIKey($0, baseURL: snap.directProviderBaseURLs[$0]) }
        ) else {
            let msg = ownConnectionPreference == .aihubmix
                ? "尚未配置 AIHubMix 连接，请保存 AIHubMix API Key 后重试。"
                : "尚未配置可用连接，请配置 AIHubMix 统一连接或 \(targetModel.provider.displayName) 直连 API Key。"
            failureMessage = msg
            lastClassifiedError = AIImageClassifiedError(category: .missingConnection, title: "缺连接", message: msg)
            finalizeSession(sessionID: sessionID, errorMessage: msg)
            WuMindWorksStore.shared.failWork(id: work.id, errorMessage: msg)
            activeRunID = nil
            return
        }

        let options = AIImageTool.Options(
            quality: targetQuality,
            aspectRatio: targetAspect,
            outputFormat: .jpeg,
            customBaseURL: ownTarget.baseURL,
            requireAggregatorHost: ownTarget.requireAggregatorHost
        )

        activeTask = Task { @MainActor in
            defer {
                if activeRunID == runID {
                    activeRunID = nil
                    activeTask = nil
                    liveStageLabel = nil
                }
            }

            do {
                liveStageLabel = targetRef != nil
                    ? "正在用「\(targetModel.shortStudioName)」编辑参考图…"
                    : "正在用「\(targetModel.shortStudioName)」绘制…"
                WuMindWorksStore.shared.updateProgress(id: work.id, status: "in_progress", progress: 55)
                let reqStart = Date()
                @MainActor final class FirstSlotBox {
                    var items: [(idx: Int, data: Data, mime: String, ext: String)] = []
                    var displayMs: Int = 0
                    var endpointDisplay: String = ""
                    var httpStatus: Int = 200
                }
                let firstSlot = FirstSlotBox()

                let results = try await AIImageTool().generateBatch(
                    model: targetModel,
                    apiKey: ownTarget.apiKey,
                    prompt: effectivePrompt,
                    count: targetCount,
                    referenceImage: targetRef,
                    options: options
                ) { @MainActor slotResult in
                    liveStageLabel = "正在解码并显示…"
                    WuMindWorksStore.shared.updateProgress(id: work.id, status: "in_progress", progress: 85)
                    let decodeStart = Date()
                    let decoded = await Self.decodeImageOffMain(slotResult.data)
                    let dMs = max(1, Int(Date().timeIntervalSince(decodeStart) * 1000))
                    guard activeRunID == runID else { return }
                    if let decoded {
                        let detected = Self.detectImageMimeAndExt(slotResult.data)
                        if firstSlot.items.isEmpty {
                            firstSlot.displayMs = dMs
                            firstSlot.endpointDisplay = slotResult.endpointDisplay ?? (ownTarget.baseURL ?? targetModel.provider.defaultBaseURLString)
                            firstSlot.httpStatus = slotResult.httpStatus ?? 200
                        }
                        firstSlot.items.append((slotResult.index, slotResult.data, detected.mime, detected.ext))
                        updateSlot(
                            sessionID: sessionID,
                            slotIndex: slotResult.index,
                            image: UIImage(cgImage: decoded.0),
                            pixelSize: decoded.1,
                            elapsed: slotResult.elapsedSeconds
                        )
                    } else {
                        markSlotFailed(sessionID: sessionID, slotIndex: slotResult.index)
                    }
                }

                guard activeRunID == runID, !Task.isCancelled else {
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
                    return
                }
                let upstreamMs = max(1, Int(Date().timeIntervalSince(reqStart) * 1000) - firstSlot.displayMs)
                let timing = WuMindCloudWorkTiming(
                    uploadPrepareMs: prepMs,
                    gatewaySubmitMs: 0,
                    upstreamGenerateMs: upstreamMs,
                    displayRenderMs: firstSlot.displayMs,
                    totalMs: Int(Date().timeIntervalSince(startedAt) * 1000) + prepMs
                )
                if let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) {
                    sessions[sIdx].stageTiming = timing
                }
                let decodedAny = !firstSlot.items.isEmpty && !results.isEmpty
                let decodeFailureMsg = results.isEmpty
                    ? "服务商未返回可用图片。"
                    : "服务商返回的图片数据无法解码显示。"
                if let first = firstSlot.items.first {
                    _ = WuMindWorksStore.shared.completeWork(
                        id: work.id,
                        assetData: first.data,
                        assetMime: first.mime,
                        assetExtension: first.ext,
                        timing: timing
                    )
                    for extra in firstSlot.items.dropFirst() {
                        let extraWork = WuMindWorksStore.shared.recordSubmittedTask(
                            workType: .image,
                            title: "\(String(trimmed.prefix(34))) (#\(extra.idx + 1))",
                            prompt: trimmed,
                            modelID: targetModel.id,
                            params: [
                                "tier": targetQuality.shortLabel,
                                "aspect": targetAspect.apiRatio,
                                "mode": modeString,
                                "route": currentRoute.rawValue,
                                "batchIndex": "\(extra.idx + 1)",
                            ],
                            status: "in_progress",
                            progress: 95,
                            idempotencyKey: "\(idemKey)-s\(extra.idx)"
                        )
                        _ = WuMindWorksStore.shared.completeWork(
                            id: extraWork.id,
                            assetData: extra.data,
                            assetMime: extra.mime,
                            assetExtension: extra.ext,
                            timing: timing
                        )
                    }
                } else {
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: decodeFailureMsg)
                }
                recordDiagnostic(
                    .sanitized(
                        requestID: clientReqID,
                        route: ownTarget.route,
                        modelID: targetModel.id,
                        mode: modeString,
                        endpointDisplay: firstSlot.endpointDisplay,
                        httpStatus: firstSlot.httpStatus,
                        errorCategory: decodedAny ? nil : .apiError,
                        billingResult: ownTarget.route == .ownAIHubMix ? "AIHubMix 计费（Yong ¥0）" : "厂商自有计费（Yong ¥0）",
                        idempotencyKey: idemKey,
                        succeeded: decodedAny
                    )
                )
                invalidatePendingRetryKey()
                finalizeSession(sessionID: sessionID, errorMessage: decodedAny ? nil : decodeFailureMsg)
                if decodedAny {
                    Haptics.success()
                } else {
                    failureMessage = decodeFailureMsg
                    lastClassifiedError = AIImageClassifiedError(category: .apiError, title: "图片解码失败", message: decodeFailureMsg, httpStatus: firstSlot.httpStatus)
                    Haptics.warning()
                }
            } catch is CancellationError {
                finalizeSession(sessionID: sessionID, errorMessage: "已停止等待。")
                WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
            } catch {
                guard activeRunID == runID, !Task.isCancelled else {
                    WuMindWorksStore.shared.failWork(id: work.id, errorMessage: "已手动停止等待。")
                    return
                }
                let classified = AIImageErrorClassifier.classify(error: error, route: ownTarget.route)
                if classified.isRetryableWithSameIdempotencyKey {
                    pendingRetrySignature = requestSignature
                    pendingRetryIdempotencyKey = idemKey
                } else {
                    invalidatePendingRetryKey()
                }
                lastClassifiedError = classified
                failureMessage = classified.message
                recordDiagnostic(
                    .sanitized(
                        requestID: clientReqID,
                        route: ownTarget.route,
                        modelID: targetModel.id,
                        mode: modeString,
                        endpointDisplay: targetModel.provider.resolvedHost(baseURL: ownTarget.baseURL),
                        httpStatus: classified.httpStatus,
                        errorCategory: classified.category,
                        billingResult: "未扣 Yong 余额",
                        idempotencyKey: idemKey,
                        succeeded: false
                    )
                )
                finalizeSession(sessionID: sessionID, errorMessage: classified.message)
                WuMindWorksStore.shared.failWork(id: work.id, errorMessage: classified.message)
                Haptics.warning()
            }
        }
    }

    nonisolated private static func detectImageMimeAndExt(_ data: Data) -> (mime: String, ext: String) {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 4, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return ("image/png", "png")
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return ("image/webp", "webp")
        }
        return ("image/jpeg", "jpg")
    }

    private func updateSlot(sessionID: UUID, slotIndex: Int, image: UIImage, pixelSize: CGSize, elapsed: Double) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[sIdx].slots.indices.contains(slotIndex) else { return }
        withAnimation(.easeOut(duration: 0.28)) {
            sessions[sIdx].slots[slotIndex].image = image
            sessions[sIdx].slots[slotIndex].pixelSize = pixelSize
            sessions[sIdx].slots[slotIndex].elapsedSeconds = elapsed
        }
    }

    private func markSlotFailed(sessionID: UUID, slotIndex: Int) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[sIdx].slots.indices.contains(slotIndex) else { return }
        sessions[sIdx].slots[slotIndex].failed = true
    }

    private func finalizeSession(sessionID: UUID, errorMessage: String?) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        for idx in sessions[sIdx].slots.indices where sessions[sIdx].slots[idx].image == nil {
            sessions[sIdx].slots[idx].failed = true
        }
        sessions[sIdx].finishedAt = Date()
        sessions[sIdx].errorMessage = errorMessage
    }

    private func stopGeneration() {
        if activeRunID != nil {
            activeRunID = nil
            if let first = sessions.first, first.isGenerating {
                finalizeSession(sessionID: first.id, errorMessage: "已停止等待（已发出的请求可能仍产生 API 用量）。")
            }
        }
        activeTask?.cancel()
        activeTask = nil
    }

    private func saveImageToAlbum(_ image: UIImage) {
        PhotoAlbumSaver.save(image) { success in
            showToast(success ? "已保存到系统相册" : "保存失败，请在系统设置开启相册写入权限")
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            toastMessage = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.22)) {
                    toastMessage = nil
                }
            }
        }
    }

    private func aspectMenuLabel(_ ratio: AIImageTool.AspectRatio) -> String {
        switch ratio {
        case .square: return "1:1 · 经典方图"
        case .portrait: return "2:3 · 竖图人像"
        case .landscape: return "3:2 · 经典横画"
        case .portrait3x4: return "3:4 · 小红书竖图"
        case .landscape4x3: return "4:3 · 标准横图"
        case .portrait4x5: return "4:5 · 杂志人像"
        case .landscape5x4: return "5:4 · 画幅横图"
        case .tall: return "9:16 · 手机壁纸"
        case .wide16x9: return "16:9 · 宽屏影视"
        case .cinema21x9: return "21:9 · 电影宽幕"
        }
    }

    private func aspectIcon(_ ratio: AIImageTool.AspectRatio) -> String {
        switch ratio {
        case .square: return "square"
        case .portrait, .portrait3x4, .portrait4x5, .tall: return "rectangle.portrait"
        case .landscape, .landscape4x3, .landscape5x4, .wide16x9, .cinema21x9: return "rectangle"
        }
    }

    /// Off-main-thread raster decoding with immediate pixel decompression so gallery scrolling stays 120fps.
    nonisolated private static func decodeImageOffMain(_ data: Data) async -> (CGImage, CGSize)? {
        await Task.detached(priority: .userInitiated) {
            let options = [
                kCGImageSourceShouldCache: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, options),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  height > 0, width > 0, height <= 4_096, width <= 4_096,
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options) else { return nil }
            return (cgImage, CGSize(width: width, height: height))
        }.value
    }
}

// MARK: - Animated Shimmer Skeleton Card

private struct StudioShimmerCard: View {
    let aspectRatio: CGFloat
    let accent: Color
    let startedAt: Date
    let slotLabel: String
    let isDark: Bool

    @State private var shimmerPhase: CGFloat = -1.0

    var body: some View {
        ZStack {
            Color.clear
                .aspectRatio(aspectRatio, contentMode: .fit)
                .background(
                    LinearGradient(
                        colors: isDark
                            ? [Color.white.opacity(0.06), accent.opacity(0.14), Color.white.opacity(0.05)]
                            : [Color.black.opacity(0.04), accent.opacity(0.10), Color.black.opacity(0.03)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            GeometryReader { geo in
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.white.opacity(isDark ? 0.14 : 0.40),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: geo.size.width * 0.75)
                .offset(x: shimmerPhase * geo.size.width * 1.4)
            }
            .clipped()

            TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
                let sec = max(0.0, context.date.timeIntervalSince(startedAt))
                VStack(spacing: 7) {
                    ProgressView()
                        .tint(isDark ? .white : accent)
                    Text("绘图中 \(String(format: "%.1fs", sec))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isDark ? .white.opacity(0.86) : .primary)
                    Text(slotLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
        }
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            withAnimation(.linear(duration: 1.45).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.2
            }
        }
    }
}

// MARK: - Full-Screen Pinch-Zoom Lightbox

private struct ImageStudioLightbox: View {
    let session: AIImageStudioSessionStore.StudioSession
    let initialIndex: Int
    let onImageToImage: (UIImage) -> Void
    let onVariation: (UIImage) -> Void
    let onUpscale: (UIImage) -> Void
    let onReuseParams: () -> Void
    let onCopied: () -> Void
    let onSaved: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int = 0
    @State private var scale: CGFloat = 1.0
    @State private var steadyScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var completedSlots: [AIImageStudioSessionStore.StudioSlot] {
        session.completedSlots
    }

    private var activeSlot: AIImageStudioSessionStore.StudioSlot? {
        guard !completedSlots.isEmpty else { return nil }
        let clamped = min(max(0, currentIndex), completedSlots.count - 1)
        return completedSlots[clamped]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(completedSlots.enumerated()), id: \.element.id) { idx, slot in
                    if let uiImage = slot.image {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(currentIndex == idx ? scale : 1.0)
                            .offset(currentIndex == idx ? offset : .zero)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        scale = min(4.0, max(1.0, steadyScale * value))
                                    }
                                    .onEnded { _ in
                                        steadyScale = scale
                                        if scale <= 1.02 {
                                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                                scale = 1.0
                                                steadyScale = 1.0
                                                offset = .zero
                                                lastOffset = .zero
                                            }
                                        }
                                    }
                            )
                            .simultaneousGesture(
                                DragGesture()
                                    .onChanged { value in
                                        guard scale > 1.05 else { return }
                                        offset = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                    }
                                    .onEnded { _ in
                                        lastOffset = offset
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    if scale > 1.2 {
                                        scale = 1.0
                                        steadyScale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    } else {
                                        scale = 2.2
                                        steadyScale = 2.2
                                    }
                                }
                            }
                            .accessibilityLabel("生成图片第 \(idx + 1) 张")
                            .tag(idx)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: completedSlots.count > 1 ? .automatic : .never))
            .onChange(of: currentIndex) { _ in
                scale = 1.0
                steadyScale = 1.0
                offset = .zero
                lastOffset = .zero
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: DS.Space.s) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("关闭预览")
                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        let pageTag = completedSlots.count > 1 ? " · \(min(currentIndex + 1, completedSlots.count))/\(completedSlots.count)" : ""
                        Text("\(session.model.displayName) · \(session.quality.shortLabel)\(pageTag)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        if let pixelSize = activeSlot?.pixelSize {
                            let timePart = activeSlot?.elapsedSeconds.map { String(format: " · %.1fs", $0) } ?? ""
                            Text("\(Int(pixelSize.width))×\(Int(pixelSize.height))\(timePart)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                }
                .padding(.horizontal, DS.Space.m)
                .background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let activeImage = activeSlot?.image {
                    VStack(spacing: DS.Space.xs) {
                        Text(session.rawPrompt)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .onTapGesture {
                                UIPasteboard.general.string = session.rawPrompt
                                onCopied()
                            }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                lightboxButton(title: "以图改图", icon: "photo.badge.plus") {
                                    Haptics.tap()
                                    onImageToImage(activeImage)
                                }
                                lightboxButton(title: "变体", icon: "square.on.square") {
                                    Haptics.tap()
                                    onVariation(activeImage)
                                }
                                lightboxButton(title: "超清放大", icon: "sparkles") {
                                    Haptics.tap()
                                    onUpscale(activeImage)
                                }
                                lightboxButton(title: "复用参数", icon: "arrow.counterclockwise") {
                                    Haptics.tap()
                                    onReuseParams()
                                }
                                lightboxButton(title: "存相册", icon: "square.and.arrow.down") {
                                    Haptics.tap()
                                    PhotoAlbumSaver.save(activeImage, completion: onSaved)
                                }
                                let shareImg = Image(uiImage: activeImage)
                                ShareLink(item: shareImg, preview: SharePreview(session.rawPrompt, image: shareImg)) {
                                    VStack(spacing: 4) {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                        Text("分享")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(minWidth: 66, minHeight: 50)
                                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                    .background(.bar)
                }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            if let pos = completedSlots.firstIndex(where: { $0.index == initialIndex }) {
                currentIndex = pos
            } else {
                currentIndex = 0
            }
        }
    }

    private func lightboxButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(minWidth: 66, minHeight: 50)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Safe One-Tap Photo Album Writer

@MainActor
private final class PhotoAlbumSaver: NSObject {
    private let completion: (Bool) -> Void

    private init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        let helper = PhotoAlbumSaver(completion: completion)
        let retained = Unmanaged.passRetained(helper).toOpaque()
        UIImageWriteToSavedPhotosAlbum(
            image,
            helper,
            #selector(handleSave(_:didFinishSavingWithError:contextInfo:)),
            retained
        )
    }

    @objc nonisolated private func handleSave(
        _ image: UIImage,
        didFinishSavingWithError error: Error?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        let succeeded = (error == nil)
        let pointerBits = contextInfo.map { UInt(bitPattern: $0) }
        Task { @MainActor in
            guard let bits = pointerBits, let ptr = UnsafeMutableRawPointer(bitPattern: bits) else { return }
            let saver = Unmanaged<PhotoAlbumSaver>.fromOpaque(ptr).takeRetainedValue()
            saver.completion(succeeded)
        }
    }
}

private extension Color {
    static let amberStudio = Color(red: 0.96, green: 0.68, blue: 0.22)
}

// MARK: - Sanitized Image Studio Diagnostics Sheet (Zero Keys / Prompts / Reference Images!)

@MainActor
private struct ImageStudioDiagnosticsSheet: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let routeBadge: String
    let activeModelID: String
    let entries: [AIImageRequestDiagnostic]
    @Environment(\.dismiss) private var dismiss

    @State private var failuresOnly = false

    var body: some View {
        NavigationStack {
            List {
                Section("当前画室路由") {
                    LabeledContent("当前路由", value: routeBadge)
                    LabeledContent("当前模型", value: activeModelID)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("脱敏诊断仅保留 requestID、模型、路由、HTTP 状态码与计费结果，绝不记录 API Key、提示词或参考图。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("最近请求记录（\(entries.count) 条）") {
                    if entries.isEmpty {
                        Text("本次画室会话尚无生图请求记录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle("只看失败请求", isOn: $failuresOnly)
                        let visible = failuresOnly ? entries.filter { !$0.succeeded } : entries
                        if visible.isEmpty {
                            Text("本次会话没有失败请求。").foregroundStyle(.secondary)
                        }
                        ForEach(visible) { entry in
                            VStack(alignment: .leading, spacing: 5) {
                                let header = textSize.isAccessibilitySize
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                    : AnyLayout(HStackLayout(spacing: 8))
                                header {
                                    Text(entry.requestID)
                                        .privacySensitive()
                                        .font(.footnote.monospaced().weight(.semibold))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !textSize.isAccessibilitySize { Spacer() }
                                    Text(entry.succeeded ? "成功" : (entry.errorCategory?.label ?? "失败"))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(entry.succeeded ? Color.green : DS.Palette.danger)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(
                                            (entry.succeeded ? Color.green : DS.Palette.danger).opacity(0.12),
                                            in: Capsule()
                                        )
                                }
                                Text("\(entry.routeBadge) · \(entry.modelID) · \(entry.mode)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.primary)
                                Text("端点：\(entry.endpointDisplay) · HTTP \(entry.httpStatus.map(String.init) ?? "-")")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text("计费：\(entry.billingResult)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if let idem = entry.idempotencyKeyPrefix {
                                    Text("幂等键前缀：\(idem)…")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .appList()
            .navigationTitle("画室脱敏诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
