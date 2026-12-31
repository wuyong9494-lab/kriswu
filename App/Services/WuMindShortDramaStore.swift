import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import CryptoKit
import Foundation
import QuartzCore
import UIKit

enum WuMindShortDramaAudioSession {
    @MainActor
    static func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}

/// Persistent @MainActor workflow store for WUMIND Short-Drama Studio v1 (短剧工坊).
/// Handles storyboard generation, selective single-shot generation/reshoot via official APIs
/// (Volcengine Ark Seedance · Kling Open Platform · Grok · Sora 2 · Veo 3),
/// per-character reference portraits & voices, multi-track timeline edits, and real 9:16 MP4 export.
struct WuMindShortDramaExportSummary: Equatable, Sendable {
    let url: URL
    let includedShotCount: Int
    let totalShotCount: Int
    let verifiedDurationSeconds: Double
    let resolutionLabel: String
}

@MainActor
final class WuMindShortDramaStore: ObservableObject {
    static let shared = WuMindShortDramaStore()

    private enum DefaultsKey {
        static let arkModelID = "wumind.drama.ark.modelID"
        static let arkBaseURL = "wumind.drama.ark.baseURL"
        static let klingModelName = "wumind.drama.kling.modelName"
        static let klingMode = "wumind.drama.kling.mode"
        static let klingBaseURL = "wumind.drama.kling.baseURL"
        static let douyinAccountName = "wumind.drama.douyin.accountName"
        static let scriptLLMModelID = "wumind.drama.scriptLLMModelID"
        static let maxParallelShots = "wumind.drama.maxParallelShots"
        static let cleanedDefaultSample = "wumind.drama.cleanedDefaultSample.v1"
    }

    enum SampleDramaTemplate: String, CaseIterable, Identifiable {
        case rainStationSuspense
        case boardroomTwist
        case timeLoopDuty

        var id: String { rawValue }

        var title: String {
            switch self {
            case .rainStationSuspense: return "深夜值班室的秘密（悬疑反转）"
            case .boardroomTwist: return "顶层会议室的匿名录音（都市爽剧）"
            case .timeLoopDuty: return "第 7 次日落校准（轻科幻）"
            }
        }
    }

    @Published var project: WuMindShortDramaProject {
        didSet {
            if project.id != oldValue.id {
                resetMediaTransfers()
                budgetRefreshTask?.cancel()
                budgetRead = UUID()
                isUpdatingBudget = false
                remoteBudget = nil
                cloudAudioEnabled = false
                resetThumbnailQueue()
            }
            if exportedMP4URL != nil || lastExportSummary != nil || isExportingMP4
                || lastPromoExportURL != nil || lastPromoPosterImage != nil || exportedNLEPackageURL != nil {
                if WuMindDramaRenderInputs(project) != WuMindDramaRenderInputs(oldValue) {
                    clearEditingPackage()
                    lastPromoExportURL = nil
                    lastPromoPosterImage = nil
                    exportedMP4URL = nil
                    lastExportSummary = nil
                    if isExportingMP4 {
                        exportTask?.cancel()
                        lastNotice = "剪辑内容有更新，已停止旧版本导出。"
                    }
                }
            }
        }
    }
    @Published var episodes: [WuMindShortDramaProject] = []
    @Published var publishVariants: [WuMindPlatformPublishVariant]
    @Published var isGeneratingStoryboard = false
    var storyboardStatus: String {
        get { WuMindDramaProgressStore.shared.storyboardStatus }
        set { WuMindDramaProgressStore.shared.storyboardStatus = newValue }
    }
    @Published var activeShotGenerationID: UUID?
    var activeShotProgress: AIVideoTool.ProgressUpdate? {
        get { WuMindDramaProgressStore.shared.activeShotProgress }
        set { WuMindDramaProgressStore.shared.activeShotProgress = newValue }
    }
    @Published var isExportingMP4 = false
    var exportStatus: String {
        get { WuMindDramaProgressStore.shared.exportStatus }
        set { WuMindDramaProgressStore.shared.exportStatus = newValue }
    }
    @Published var exportedMP4URL: URL?
    @Published var isPolishingPlatformCopy = false
    @Published var isRunningPublishBatch = false
    @Published var publishBatchStatus = ""
    @Published var publishError: String?
    @Published var publishNotice: String?
    @Published var lastError: String?
    @Published var lastNotice: String?
    @Published var generatingCharacterIDs: Set<UUID> = []
    @Published var isGeneratingAllPortraits = false
    @Published var generatingKeyframeShotID: UUID?
    @Published var isGeneratingAllKeyframes = false
    var keyframeBatchProgressText: String {
        get { WuMindDramaProgressStore.shared.keyframeBatchProgressText }
        set { WuMindDramaProgressStore.shared.keyframeBatchProgressText = newValue }
    }
    private var keyframeBatchTask: Task<Void, Never>?
    private(set) var thumbnailSession = UUID()
    @Published var lastExportSummary: WuMindShortDramaExportSummary?
    var activeShotProgressByID: [UUID: AIVideoTool.ProgressUpdate] {
        get { WuMindDramaProgressStore.shared.activeShotProgressByID }
        set { WuMindDramaProgressStore.shared.activeShotProgressByID = newValue }
    }
    @Published var shotErrorByID: [UUID: String] = [:]
    @Published var shotCameraControlByID: [UUID: WuMindCameraControl6Axis] = [:]
    @Published var shotMotionBrushByID: [UUID: WuMindMotionBrushPayload] = [:]
    @Published var maxParallelShots: Int = 3 {
        didSet {
            let clamped = max(1, min(4, maxParallelShots))
            if maxParallelShots != clamped {
                maxParallelShots = clamped
                return
            }
            persistSetting(String(clamped), prefix: DefaultsKey.maxParallelShots)
        }
    }
    @Published var isRunningFullPipeline = false
    @Published var isPolishingScript = false
    @Published var fixingPacingShotIDs: Set<UUID> = []
    @Published var isBatchFixingPacing = false
    @Published var isRepairingContinuity = false
    @Published var auditioningTargetID: UUID?
    @Published var isRunningQA = false
    @Published var qaProgressText = ""
    @Published var isResumingPendingJobs = false
    @Published var cloudAudioEnabled = false
    @Published var allowScriptContinuation = false
    private var audioInFlight = Set<String>()
    let speechCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()
    @Published var generatingSceneAssetID: UUID?
    @Published var generatingSideProfileCharIDs: Set<UUID> = []
    @Published var modelLeaderboard: [WuMindModelQualityRecord] = []
    @Published var isRunningIntelligenceTask = false
    @Published var intelligenceStatusText = ""
    @Published var mediaTransferID: UUID?
    @Published var promoExportID: UUID?
    @Published var exportedNLEPackageURL: URL?
    @Published var lastPromoExportURL: URL?
    @Published var lastPromoPosterImage: UIImage?

    @Published var arkModelID: String {
        didSet { persistSetting(arkModelID, prefix: DefaultsKey.arkModelID) }
    }
    @Published var arkBaseURL: String {
        didSet { persistSetting(arkBaseURL, prefix: DefaultsKey.arkBaseURL) }
    }
    @Published var klingModelName: String {
        didSet { persistSetting(klingModelName, prefix: DefaultsKey.klingModelName) }
    }
    @Published var klingMode: String {
        didSet { persistSetting(klingMode, prefix: DefaultsKey.klingMode) }
    }
    @Published var klingBaseURL: String {
        didSet { persistSetting(klingBaseURL, prefix: DefaultsKey.klingBaseURL) }
    }
    @Published var douyinAccountName: String {
        didSet { persistSetting(douyinAccountName, prefix: DefaultsKey.douyinAccountName) }
    }
    @Published var scriptLLMModelID: String {
        didSet { persistSetting(scriptLLMModelID, prefix: DefaultsKey.scriptLLMModelID) }
    }
    @Published var lastPrePolishSnapshotID: UUID?
    @Published var lastPreSmartCutSnapshotID: UUID? = nil
    @Published var isRunningSmartAutoCut = false
    @Published var lastScriptLLMModelUsed: String = ""
    private var reportedLocalQATakeIDs = Set<UUID>()

    var isDouyinAuthorized: Bool {
        Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
    }

    @Published var isBatchShooting = false
    var batchProgressText: String {
        get { WuMindDramaProgressStore.shared.batchProgressText }
        set { WuMindDramaProgressStore.shared.batchProgressText = newValue }
    }
    private var storyboardStatusLastUpdateAt: TimeInterval = 0

    private var storyboardTask: Task<Void, Never>?
    private var polishTask: Task<Void, Never>?
    private var auditionTask: Task<Void, Never>?
    private var shotTask: Task<Void, Never>?
    private var shotTasksByID: [UUID: Task<Void, Never>] = [:]
    @Published private var budget = WuMindDramaBudget()
    @Published var isUpdatingBudget = false
    private var audioCacheGeneration = UUID()
    @Published var isClearingAudioCache = false {
        didSet { if isClearingAudioCache { audioCacheGeneration = UUID() } }
    }
    @Published var remoteBudget: WuMindProjectBudgetStatus?
    var budgetGateway = ""
    var budgetAccount = ""
    var budgetSession: UUID?
    var budgetRead = UUID()
    private var budgetRefreshTask: Task<Void, Never>?
    private var qaTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    private var takeBatches: [UUID: Task<Void, Never>] = [:]
    private var shotRunTokens: [UUID: UUID] = [:]
    private var batchShootTask: Task<Void, Never>?
    private var fullPipelineTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var exportRunToken = UUID()
    private var publishTask: Task<Void, Never>?
    private var platformCopyTask: Task<Void, Never>?
    private var publishRun = UUID()
    private var auditionPlayer: AVAudioPlayer?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundProtectionCount = 0
    private var lastStoryboardSucceeded = false
    private var activeOwnerID: String = WuMindAccountScopeRegistry.shared.activeOwnerID
    private var suppressDefaultsPersistence = false

    private func persistSetting(_ value: String, prefix: String) {
        guard !suppressDefaultsPersistence else { return }
        let key = WuMindAccountStorageScope.scopedDefaultsKey(prefix: prefix, ownerID: activeOwnerID)
        UserDefaults.standard.set(value, forKey: key)
    }

    private static func readSetting(prefix: String, ownerID: String) -> String? {
        let scopedKey = WuMindAccountStorageScope.scopedDefaultsKey(prefix: prefix, ownerID: ownerID)
        if let val = UserDefaults.standard.string(forKey: scopedKey) {
            return val
        }
        return ownerID == "local" ? UserDefaults.standard.string(forKey: prefix) : nil
    }

    private init() {
        let owner = WuMindAccountScopeRegistry.shared.activeOwnerID
        self.activeOwnerID = owner
        self.suppressDefaultsPersistence = true

        let savedArkModel = Self.readSetting(prefix: DefaultsKey.arkModelID, ownerID: owner)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.arkModelID = (savedArkModel?.isEmpty == false) ? savedArkModel! : VolcengineArkSeedanceClient.defaultModelID
        self.arkBaseURL = Self.readSetting(prefix: DefaultsKey.arkBaseURL, ownerID: owner) ?? ""

        let savedKlingModel = Self.readSetting(prefix: DefaultsKey.klingModelName, ownerID: owner)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.klingModelName = (savedKlingModel?.isEmpty == false) ? savedKlingModel! : KlingOfficialVideoClient.defaultModelName
        let savedMode = Self.readSetting(prefix: DefaultsKey.klingMode, ownerID: owner)
        self.klingMode = (savedMode == "pro") ? "pro" : "std"
        self.klingBaseURL = Self.readSetting(prefix: DefaultsKey.klingBaseURL, ownerID: owner) ?? ""
        let savedDouyinName = Self.readSetting(prefix: DefaultsKey.douyinAccountName, ownerID: owner) ?? ""
        self.douyinAccountName = savedDouyinName
        self.scriptLLMModelID = Self.readSetting(prefix: DefaultsKey.scriptLLMModelID, ownerID: owner)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let rawPar = Self.readSetting(prefix: DefaultsKey.maxParallelShots, ownerID: owner),
           let parsedPar = Int(rawPar) {
            self.maxParallelShots = max(1, min(4, parsedPar))
        }

        let initialResult = Self.resolveInitialProject(ownerID: owner)
        self.project = initialResult.project
        var loadedEpisodes = Self.loadSavedEpisodes(ownerID: owner, fallback: initialResult.project)
        if let cleanedID = initialResult.removedUntouchedSampleID {
            loadedEpisodes.removeAll { $0.id == cleanedID }
        }
        self.episodes = loadedEpisodes

        let authorized = Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
        if let savedVariants = Self.loadSavedPublishVariants(projectID: initialResult.project.id),
           savedVariants.count == WuMindPublishPlatform.allCases.count {
            self.publishVariants = savedVariants
        } else {
            self.publishVariants = WuMindMultiPlatformPublishEngine.buildVariants(
                from: initialResult.project,
                douyinAccountName: savedDouyinName,
                douyinAuthorized: authorized
            )
        }
        self.suppressDefaultsPersistence = false

        WuMindAccountScopeRegistry.shared.registerAccountSwitchHandler { [weak self] newOwner in
            self?.reloadForAccountSwitch(ownerID: newOwner)
        }
    }

    func reloadForAccountSwitch(ownerID: String) {
        let normalized = WuMindAccountStorageScope.sanitize(ownerID)
        cancelActiveTask()
        suppressDefaultsPersistence = true
        defer { suppressDefaultsPersistence = false }

        cloudAudioEnabled = false
        allowScriptContinuation = false
        speechCache.removeAllObjects()
        budgetRefreshTask?.cancel()
        budgetRead = UUID()
        isUpdatingBudget = false
        remoteBudget = nil
        resetMediaTransfers()
        activeOwnerID = normalized
        exportedMP4URL = nil
        lastExportSummary = nil
        resetThumbnailQueue()
        activeShotProgressByID.removeAll()
        shotErrorByID.removeAll()
        storyboardStatus = ""
        exportStatus = ""
        isPolishingPlatformCopy = false
        isRunningPublishBatch = false
        publishBatchStatus = ""
        publishError = nil
        publishNotice = nil
        lastError = nil
        lastNotice = nil

        let savedArkModel = Self.readSetting(prefix: DefaultsKey.arkModelID, ownerID: normalized)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        arkModelID = (savedArkModel?.isEmpty == false) ? savedArkModel! : VolcengineArkSeedanceClient.defaultModelID
        arkBaseURL = Self.readSetting(prefix: DefaultsKey.arkBaseURL, ownerID: normalized) ?? ""
        let savedKlingModel = Self.readSetting(prefix: DefaultsKey.klingModelName, ownerID: normalized)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        klingModelName = (savedKlingModel?.isEmpty == false) ? savedKlingModel! : KlingOfficialVideoClient.defaultModelName
        let savedMode = Self.readSetting(prefix: DefaultsKey.klingMode, ownerID: normalized)
        klingMode = (savedMode == "pro") ? "pro" : "std"
        klingBaseURL = Self.readSetting(prefix: DefaultsKey.klingBaseURL, ownerID: normalized) ?? ""
        let savedDouyinName = Self.readSetting(prefix: DefaultsKey.douyinAccountName, ownerID: normalized) ?? ""
        douyinAccountName = savedDouyinName
        scriptLLMModelID = Self.readSetting(prefix: DefaultsKey.scriptLLMModelID, ownerID: normalized)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lastPrePolishSnapshotID = nil
        lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
        lastScriptLLMModelUsed = ""

        let nextResult = Self.resolveInitialProject(ownerID: normalized)
        project = nextResult.project
        var nextEpisodes = Self.loadSavedEpisodes(ownerID: normalized, fallback: nextResult.project)
        if let cleanedID = nextResult.removedUntouchedSampleID {
            nextEpisodes.removeAll { $0.id == cleanedID }
        }
        episodes = nextEpisodes
        let authorized = Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
        if let savedVariants = Self.loadSavedPublishVariants(projectID: nextResult.project.id),
           savedVariants.count == WuMindPublishPlatform.allCases.count {
            publishVariants = savedVariants
        } else {
            publishVariants = WuMindMultiPlatformPublishEngine.buildVariants(
                from: nextResult.project,
                douyinAccountName: savedDouyinName,
                douyinAuthorized: authorized
            )
        }
    }

    static func makeBlankProject(title: String = "未命名短剧") -> WuMindShortDramaProject {
        WuMindShortDramaProject(
            title: title,
            premise: "",
            genre: .suspense,
            targetDurationSeconds: 60,
            sequentialContinuityMode: true,
            transitionStyle: .smartAuto,
            characters: [],
            shots: [],
            globalSubtitlesEnabled: true,
            globalVoiceoverEnabled: false
        )
    }

    private static func isUntouchedLegacySample(_ project: WuMindShortDramaProject) -> Bool {
        project.title == "深夜值班室的秘密" && project.actualSpentYuan == 0 && project.shots.allSatisfy { !$0.isRendered && !$0.hasPendingVideo }
    }

    private static func resolveInitialProject(ownerID: String) -> (project: WuMindShortDramaProject, removedUntouchedSampleID: UUID?) {
        let cleanedKey = WuMindAccountStorageScope.scopedDefaultsKey(prefix: DefaultsKey.cleanedDefaultSample, ownerID: ownerID)
        let alreadyCleaned = UserDefaults.standard.string(forKey: cleanedKey) == "1"
        if let restored = loadSavedProject(ownerID: ownerID) {
            if !alreadyCleaned {
                UserDefaults.standard.set("1", forKey: cleanedKey)
                if isUntouchedLegacySample(restored) {
                    return (makeBlankProject(), restored.id)
                }
            }
            return (restored, nil)
        }
        if !alreadyCleaned {
            UserDefaults.standard.set("1", forKey: cleanedKey)
        }
        return (makeBlankProject(), nil)
    }

    private static func initialPreferredEngine() -> WuMindDramaVideoEngine {
        if Keychain.volcengineArkAPIKey != nil { return .seedance }
        if Keychain.hasKlingOfficialCredentials { return .kling }
        if Keychain.providerChatAPIKey(.grok) != nil { return .grok }
        if Keychain.providerChatAPIKey(.openAI) != nil { return .sora2 }
        if Keychain.providerChatAPIKey(.gemini) != nil { return .veo3 }
        return .seedance
    }

    private func ownRoutes(_ engine: WuMindDramaVideoEngine) -> [WuMindDramaRoute] {
        WuMindDramaRoute.options(engine: engine, ark: arkModelID, kling: klingModelName,
                                 discovered: AIVideoStudioSessionStore.shared.discoveredModels)
    }

    func ownVideoModelID(for engine: WuMindDramaVideoEngine) -> String {
        if let saved = Self.readSetting(prefix: "wumind.drama.route." + engine.rawValue, ownerID: activeOwnerID) {
            return saved
        }
        switch engine {
        case .seedance, .kling: return "official"
        case .grok, .veo3: return "vendor:" + engine.defaultModelID
        case .sora2: return "unselected"
        }
    }

    func ownVideoModelOptions(for engine: WuMindDramaVideoEngine) -> [(id: String, title: String)] {
        var options = ownRoutes(engine).map { (id: $0.id, title: $0.title) }
        if engine == .kling {
            let currentModel = options.first(where: { $0.id == "official" })?.title
            for model in KlingOfficialVideoClient.modelIDs where currentModel != "官方直连 · " + model {
                options.append(("official:" + model, "官方直连 · " + model))
            }
        }
        let current = ownVideoModelID(for: engine)
        if !options.contains(where: { $0.id == current }) {
            options.insert((current, current == "unselected" ? "请明确选择中转模型" : "原模型不可用，请重新选择"), at: 0)
        }
        return options
    }

    func selectedOwnRoute(_ engine: WuMindDramaVideoEngine) -> WuMindDramaRoute? {
        let selected = ownVideoModelID(for: engine)
        return ownRoutes(engine).first(where: { $0.id == selected })
    }

    func selectOwnVideoModel(_ id: String, for engine: WuMindDramaVideoEngine) {
        guard !isBatchShooting, !isRunningFullPipeline, takeBatches.isEmpty, shotRunTokens.isEmpty else {
            lastError = "请等当前拍摄结束再切换模型。"
            return
        }
        if engine == .kling, id.hasPrefix("official:") {
            let name = String(id.dropFirst("official:".count))
            guard KlingOfficialVideoClient.modelIDs.contains(name) else { return }
            klingModelName = name
            persistSetting("official", prefix: "wumind.drama.route." + engine.rawValue)
            return
        }
        guard ownRoutes(engine).contains(where: { $0.id == id }) else { return }
        objectWillChange.send()
        persistSetting(id, prefix: "wumind.drama.route." + engine.rawValue)
    }

    func selectKlingOfficialRoute() {
        selectOwnVideoModel("official", for: .kling)
    }

    func ownSupportedDurations(for engine: WuMindDramaVideoEngine) -> [Int] {
        selectedOwnRoute(engine)?.model?.supportedDurations ?? engine.supportedDurations
    }

    func ownSupportsReference(for engine: WuMindDramaVideoEngine) -> Bool {
        selectedOwnRoute(engine)?.id == "official" && engine.supportsReferenceImage
    }

    func ownUnavailableReason(for engine: WuMindDramaVideoEngine) -> String? {
        guard let route = selectedOwnRoute(engine) else {
            return "请选择可用的视频模型。旧模型不在目录中时，请先同步视频模型。"
        }
        if route.relay {
            guard AIProviderEndpoints.resolvedAIHubMixConnection()?.isSafeAggregatorHost == true else {
                return "请先配置 AIHubMix 中转地址和专用 Key。官方密钥不会用于中转。"
            }
        } else if let model = route.model {
            guard Keychain.providerChatAPIKey(model.provider) != nil else {
                return "请先配置 \(model.displayName) 对应的个人 Key。"
            }
            if let endpoint = AIProviderEndpoints.baseURL(for: model.provider),
               (try? AIProvider.normalizedBaseURL(endpoint)) == nil {
                return "请核对服务商 HTTPS 地址。"
            }
        } else if engine == .kling {
            return klingIssue(model: route.modelID)
        } else {
            guard Keychain.volcengineArkAPIKey != nil else { return "请先保存火山方舟 API Key。" }
            if !arkBaseURL.isEmpty && (try? AIProvider.normalizedBaseURL(arkBaseURL)) == nil {
                return "请核对火山方舟 HTTPS 地址。"
            }
        }
        return nil
    }

    func hasOwnKey(for engine: WuMindDramaVideoEngine) -> Bool {
        ownUnavailableReason(for: engine) == nil
    }

    private func canChangeRoute(_ shot: WuMindDramaShot) -> Bool {
        !shot.isLocked && !shot.hasPendingVideo && shotRunTokens[shot.id] == nil &&
            shotTasksByID[shot.id] == nil && takeBatches[shot.id] == nil &&
            activeShotProgressByID[shot.id] == nil && generatingKeyframeShotID != shot.id
    }

    @discardableResult
    func applyOwnEngineToUnrenderedShots(_ engine: WuMindDramaVideoEngine) -> Int {
        guard !isBatchShooting, !isRunningFullPipeline else {
            lastError = "请等当前拍摄结束再切换引擎。"
            return 0
        }
        persistSetting(engine.rawValue, prefix: "wumind.drama.ownEngine")
        var count = 0
        for i in project.shots.indices where !project.shots[i].isRendered && canChangeRoute(project.shots[i]) {
            project.shots[i].preferredEngine = engine
            count += 1
        }
        if count > 0 { project.updatedAt = Date(); persistProject() }
        lastNotice = "已选择\(engine.shortBadge)，更新 \(count) 个未拍镜头。"
        return count
    }

    private func isAvoidedDefaultVideoModel(_ model: WuMindCatalogModel) -> Bool {
        let lower = model.id.lowercased()
        let probe = model.probeStatus.lowercased()
        return probe == "failed"
            || probe == "auth_failed"
            || probe == "unavailable"
            || lower.contains("seedance-1-0-pro-fast")
    }

    func managedCatalogModel(for engine: WuMindDramaVideoEngine) -> WuMindCatalogModel? {
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else { return nil }
        let videoModels = store.enabledManagedVideoModels
        if engine == .seedance {
            let seedanceModels = videoModels.filter { $0.id.lowercased().contains("seedance") }
            let healthy = seedanceModels.filter { !isAvoidedDefaultVideoModel($0) }
            let pool = healthy.isEmpty ? seedanceModels : healthy
            return pool.first(where: { $0.id.lowercased().contains("seedance-1-5-pro") })
                ?? pool.first(where: { $0.id.lowercased().contains("seedance-2-0-mini") })
                ?? pool.first(where: { $0.id.lowercased().contains("seedance-2-0-fast") })
                ?? pool.first
        }
        return videoModels.first { model in
            let lower = model.id.lowercased()
            switch engine {
            case .seedance:
                return lower.contains("seedance")
            case .kling:
                return lower.contains("kling")
            case .grok:
                return lower.contains("grok") && lower.contains("video")
            case .sora2:
                return lower == "sora-2" || lower.hasPrefix("sora-2-")
            case .veo3:
                return lower.contains("veo") || lower.contains("gemini-omni")
            }
        }
    }

    func isEngineConfigured(_ engine: WuMindDramaVideoEngine) -> Bool {
        WuMindStore.shared.channel == .managed ? managedCatalogModel(for: engine) != nil : hasOwnKey(for: engine)
    }

    func channelLabel(for engine: WuMindDramaVideoEngine) -> String {
        if WuMindStore.shared.channel == .ownAPI {
            return ownUnavailableReason(for: engine) ?? selectedOwnRoute(engine)?.title ?? "待配置个人凭据"
        }
        if let managed = managedCatalogModel(for: engine) {
            return "Yong 内置（\(managed.id)）"
        }
        return "未配置"
    }

    func generationPlan(for shot: WuMindDramaShot, engine: WuMindDramaVideoEngine) -> WuMindDramaShotGenerationPlan {
        let character = project.character(for: shot)
        let hasRef = character?.referenceImageBase64?.isEmpty == false
        let managed = resolvedManagedVideoModel(for: shot)
        let own = WuMindStore.shared.channel == .ownAPI
        let customDurations = own ? ownSupportedDurations(for: engine) : managed?.supportedParams?.seconds
        let customPerSec = (managed?.pricingMode == "per_second" && (managed?.unitPriceYuan ?? 0) > 0)
            ? managed?.unitPriceYuan
            : nil
        return engine.generationPlan(
            timelineSeconds: shot.durationSeconds,
            aspectRatio: project.aspectRatio.aiVideoAspectRatio,
            hasReferenceImage: hasRef,
            customSupportedDurations: customDurations,
            customUnitPricePerSecondYuan: customPerSec,
            customSupportsReferenceImage: own ? ownSupportsReference(for: engine) : nil
        )
    }

    func preferredConfiguredEngine() -> WuMindDramaVideoEngine {
        if WuMindStore.shared.channel == .ownAPI,
           let saved = Self.readSetting(prefix: "wumind.drama.ownEngine", ownerID: activeOwnerID),
           let engine = WuMindDramaVideoEngine(rawValue: saved) { return engine }
        for engine in WuMindDramaVideoEngine.allCases where isEngineConfigured(engine) {
            return engine
        }
        return .seedance
    }

    func mediaURL(for take: WuMindShotTake) -> URL? {
        let url = Self.projectMediaDir(projectID: project.id, create: false)
            .appendingPathComponent(take.videoFilename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func resolvedManagedVideoModel(for shot: WuMindDramaShot) -> WuMindCatalogModel? {
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else { return nil }
        let videoModels = store.enabledManagedVideoModels
        for candidate in [shot.preferredManagedModelID, project.defaultManagedModelID] {
            guard let id = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { continue }
            return videoModels.first(where: { $0.id == id })
        }
        return managedCatalogModel(for: shot.preferredEngine)
    }

    private var canReplaceCurrentEpisode: Bool {
        !isRunningFullPipeline && !isBatchShooting && !isExportingMP4 && !isRunningPublishBatch &&
              shotRunTokens.isEmpty && takeBatches.isEmpty && !isResumingPendingJobs && !isRunningQA &&
              !isGeneratingStoryboard && !isRunningSmartAutoCut && !isPolishingScript && !isBatchFixingPacing &&
              !isGeneratingAllPortraits && !isGeneratingAllKeyframes && !isRunningIntelligenceTask &&
              generatingCharacterIDs.isEmpty && generatingSideProfileCharIDs.isEmpty && fixingPacingShotIDs.isEmpty &&
              generatingSceneAssetID == nil && generatingKeyframeShotID == nil && !isUpdatingBudget && audioInFlight.isEmpty
    }

    func installSafeSnapshot(_ snapshot: WuMindShortDramaProject) -> Bool {
        guard canReplaceCurrentEpisode,
              let restored = project.restoringContent(from: snapshot) else {
            lastError = "请先完成或查询当前项目的任务，再恢复本集快照。"
            return false
        }
        let folder = Self.projectMediaDir(projectID: project.id, create: false)
        guard restored.shots.compactMap(\.activeTake).allSatisfy({
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.videoFilename).path)
        }) else {
            lastError = "快照使用的原片已不在本机，当前剪辑已保留。"
            return false
        }
        let prior = project.snapshots.first?.id
        saveProjectSnapshot(label: "恢复前的剪辑")
        guard project.snapshots.first?.id != prior else {
            lastError = "当前版本无法备份，未恢复旧快照。"
            return false
        }
        var result = restored
        result.snapshots = project.snapshots
        project = result
        return true
    }

    func applyDraft(_ draft: WuMindDramaShot) {
        guard let index = project.shots.firstIndex(where: { $0.id == draft.id }),
              draft != project.shots[index] else { return }
        let previous = project.shots[index]
        guard previous.pendingIdempotencyKey == draft.pendingIdempotencyKey,
              previous.activeTake?.id == draft.activeTake?.id else { return }
        var edited = draft
        if previous.dialogueBeats != draft.dialogueBeats || previous.dialogue != draft.dialogue ||
            previous.emotionTone != draft.emotionTone {
            edited.qaReport = nil
            if let active = previous.activeTake, active.hasDubbedAudio, active.soundInputs == nil,
               let i = edited.takes.firstIndex(where: { $0.id == active.id }) {
                edited.takes[i].soundInputs = WuMindDramaSoundInputs(project: project, shot: previous, cloud: true)
            }
        }
        project.shots[index] = edited
        project.updatedAt = Date()
        persistProject()
    }

    func updateShotDetails(
        shotID: UUID,
        visualPrompt: String? = nil,
        dialogue: String? = nil,
        preferredEngine: WuMindDramaVideoEngine? = nil,
        preferredManagedModelID: String? = nil,
        voiceoverEnabled: Bool? = nil
    ) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        if let visualPrompt {
            let trimmed = visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { project.shots[idx].visualPrompt = trimmed }
        }
        if let dialogue {
            let trimmed = dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let old = project.shots[idx]
            project.shots[idx].editText(dialogue: trimmed, caption: old.subtitleText, followsDialogue: old.followsDialogue)
        }
        if let preferredEngine {
            project.shots[idx].preferredEngine = preferredEngine
        }
        if let preferredManagedModelID {
            let trimmed = preferredManagedModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            project.shots[idx].preferredManagedModelID = trimmed.isEmpty ? nil : trimmed
        }
        if let voiceoverEnabled {
            project.shots[idx].voiceoverEnabled = voiceoverEnabled
        }
        project.updatedAt = Date()
        persistProject()
    }

    func updateCharacterDetails(
        characterID: UUID,
        name: String? = nil,
        roleSummary: String? = nil,
        appearanceTag: String? = nil
    ) {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }) else { return }
        if let name {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { project.characters[idx].name = clean }
        }
        if let roleSummary {
            let clean = roleSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { project.characters[idx].roleSummary = clean }
        }
        if let appearanceTag {
            let clean = appearanceTag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { project.characters[idx].appearanceTag = clean }
        }
        project.updatedAt = Date()
        persistProject()
    }

    func updateShotCharacter(shotID: UUID, characterID: UUID?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        if project.shots[idx].characterID != characterID {
            project.shots[idx].characterID = characterID
            project.shots[idx].keyframeImageBase64 = nil
            project.updatedAt = Date()
            persistProject()
        }
    }

    func updateShotKeyframeImage(shotID: UUID, jpegBase64: String?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].keyframeImageBase64 = jpegBase64
        project.updatedAt = Date()
        persistProject()
    }

    func updateProjectVisualStyleAnchor(_ anchor: String) {
        project.visualStyleAnchor = anchor.trimmingCharacters(in: .whitespacesAndNewlines)
        project.updatedAt = Date()
        persistProject()
    }

    func setAutoLockCharacterPortraits(_ enabled: Bool) {
        project.autoLockCharacterPortraits = enabled
        project.updatedAt = Date()
        persistProject()
    }

    func setAudioMode(_ mode: WuMindDramaAudioMode) {
        project.audioMode = mode
        project.globalVoiceoverEnabled = (mode == .unifiedNeuralDubbing)
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
    }

    func setTransitionStyle(_ style: WuMindDramaTransitionStyle) {
        project.transitionStyle = style
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
    }

    func setSequentialContinuityMode(_ enabled: Bool) {
        project.sequentialContinuityMode = enabled
        project.updatedAt = Date()
        persistProject()
    }

    func setShotTransition(shotID: UUID, transition: WuMindDramaTransitionStyle?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].transitionToNext = transition
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
    }

    func setShotSceneGroup(shotID: UUID, sceneGroup: String) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].sceneGroup = sceneGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        project.updatedAt = Date()
        persistProject()
    }

    func setTargetDurationSeconds(_ seconds: Int) {
        let clamped = max(30, min(180, seconds))
        guard project.targetDurationSeconds != clamped else { return }
        project.targetDurationSeconds = clamped
        project.updatedAt = Date()
        persistProject()
    }

    func setSubtitleStyle(_ style: WuMindDramaSubtitleStyle) {
        project.subtitleStyle = style
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
    }

    func setResolution(_ resolution: WuMindDramaResolution) {
        project.resolution = resolution
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func setAspectRatio(_ aspectRatio: WuMindDramaAspectRatio) {
        project.aspectRatio = aspectRatio
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func setMaxParallelShots(_ count: Int) {
        maxParallelShots = max(1, min(4, count))
        Haptics.tap()
    }

    func applyFastModePreset() {
        let models = WuMindStore.shared.enabledManagedVideoModels
        let healthy = models.filter { !isAvoidedDefaultVideoModel($0) }
        let pool = healthy.isEmpty ? models : healthy
        let pickOrder: [String] = project.autoLockCharacterPortraits
            ? [
                "kling-v3-omni",
                "wan3.0-video",
                "minimax-h3",
                "happywan",
                "seedance-1-5-pro",
                "seedance-2-0-mini",
            ]
            : [
                "seedance-1-5-pro",
                "kling-v3-omni",
                "wan3.0-video",
                "minimax-h3",
                "happywan",
            ]
        let matched = pickOrder.compactMap { needle in
            pool.first(where: { $0.id.lowercased().contains(needle) })
        }.first
        let chosen = matched
            ?? pool.first(where: { $0.videoCostTier == "economy" })
            ?? pool.first
        if let cheapHit = chosen {
            applyDefaultManagedModelToAllShots(cheapHit.id, includeRendered: false)
        }
        for i in project.shots.indices where !project.shots[i].isRendered {
            project.shots[i].preferredResolution = nil
        }
        project.resolution = .hd720
        maxParallelShots = 3
        project.updatedAt = Date()
        persistProject()
        lastError = nil
        if let cheapHit = chosen {
            lastNotice = "已开启「省钱试拍 720P」：未拍镜头切至「\(cheapHit.displayName)」+ 720P 高清防崩脸 + 3 路并发，满意后可升档 1080P。"
        } else {
            lastNotice = "已将未拍镜头分辨率切至 720P 并开启 3 路并发（避免 480P 糊脸/畸变，可手动选择模型）。"
        }
        Haptics.success()
    }

    func estimatedRemainingBatchCost(using chatStore: WuMindStore, only selected: Set<UUID>? = nil) -> (yuan: Double, upstreamUSD: Double, shotCount: Int) {
        let pending = project.shots.filter { $0.activeTake == nil && !$0.isLocked && !$0.hasPendingVideo && (selected?.contains($0.id) ?? true) }
        var totalYuan = 0.0
        var totalUSD = 0.0
        for shot in pending {
            let effRes = shot.preferredResolution ?? project.resolution
            if chatStore.channel == .managed, let model = resolvedManagedVideoModel(for: shot) {
                let allowed = model.supportedParams?.seconds ?? shot.preferredEngine.supportedDurations
                let sec = WuMindShortDramaEngine.recommendedGenerationDuration(
                    for: shot,
                    allowedDurations: allowed,
                    autoExtendForDialogue: !shot.userDidCustomTrim
                )
                let yuan = model.estimatedVideoCostYuan(seconds: sec, resolution: effRes.rawValue)
                totalYuan += yuan
                if let usd = model.estimatedVideoUpstreamUSD(seconds: sec, resolution: effRes.rawValue) {
                    totalUSD += usd
                } else {
                    totalUSD += yuan / ((model.fxUsdToCny ?? 7.25) * (model.markupMultiplier ?? 1.5))
                }
            } else {
                let plan = generationPlan(for: shot, engine: shot.preferredEngine)
                totalYuan += plan.estimatedCostYuan
                totalUSD += plan.estimatedCostYuan / (7.25 * 1.5)
            }
        }
        return (yuan: totalYuan, upstreamUSD: totalUSD, shotCount: pending.count)
    }

    func updateShotDuration(shotID: UUID, seconds: Double) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let clamped = max(3.0, min(15.0, seconds))
        project.shots[idx].durationSeconds = clamped
        if !project.shots[idx].userDidCustomTrim {
            project.shots[idx].trimEndSeconds = max(clamped, project.shots[idx].activeTake?.durationSeconds ?? clamped)
        }
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func updateShotResolution(shotID: UUID, resolution: WuMindDramaResolution?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].preferredResolution = resolution
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func updateShotAudioMode(shotID: UUID, audioMode: WuMindDramaAudioMode?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].preferredAudioMode = audioMode
        project.updatedAt = Date()
        exportedMP4URL = nil
        lastExportSummary = nil
        persistProject()
        Haptics.tap()
    }

    func updateShotDirectorFields(
        shotID: UUID,
        sceneSetting: String? = nil,
        actionBeat: String? = nil,
        emotionTone: String? = nil,
        sfxCue: String? = nil,
        storyBeatTag: String? = nil
    ) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        if let sceneSetting { project.shots[idx].sceneSetting = sceneSetting.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let actionBeat { project.shots[idx].actionBeat = actionBeat.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let emotionTone { project.shots[idx].emotionTone = emotionTone.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let sfxCue { project.shots[idx].sfxCue = sfxCue.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let storyBeatTag { project.shots[idx].storyBeatTag = storyBeatTag.trimmingCharacters(in: .whitespacesAndNewlines) }
        project.updatedAt = Date()
        persistProject()
    }

    @discardableResult
    func addNewShot(after shotID: UUID? = nil) -> UUID {
        let defaultChar = project.characters.first?.id
        let newShot = WuMindDramaShot(
            title: "新增分镜",
            cameraFraming: .medium,
            cameraMovement: "缓慢推镜",
            sceneSetting: project.shots.last?.sceneSetting ?? "",
            actionBeat: "人物正对或微侧面对镜头自然表演，嘴唇清晰可见",
            emotionTone: "自然有张力",
            sfxCue: "环境氛围底噪",
            storyBeatTag: "剧情推进",
            visualPrompt: "\(project.aspectRatio.shortLabel) 电影级写实画面，延续上一镜光影与人物穿搭，构图清晰。",
            dialogue: "",
            characterID: defaultChar,
            cameraPreset: .slowPushIn,
            durationSeconds: 6.0,
            preferredEngine: preferredConfiguredEngine(),
            preferredManagedModelID: project.defaultManagedModelID
        )
        if let shotID, let idx = project.shots.firstIndex(where: { $0.id == shotID }) {
            project.shots.insert(newShot, at: idx + 1)
        } else {
            project.shots.append(newShot)
        }
        project.updatedAt = Date()
        exportedMP4URL = nil
        lastExportSummary = nil
        persistProject()
        Haptics.success()
        return newShot.id
    }

    /// Switches a failed shot to the best healthy alternative video model and immediately retries generation.
    func switchShotToRecommendedModelAndRetry(shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let shot = project.shots[idx]
        let currentID = resolvedManagedVideoModel(for: shot)?.id ?? shot.preferredManagedModelID ?? ""
        let errText = shotErrorByID[shotID] ?? ""
        let isRealPersonFailure = errText.contains("真人认证")
            || errText.contains("真人照片")
            || errText.localizedCaseInsensitiveContains("real_person")
        let avoidSeedance = isRealPersonFailure
            || currentID.lowercased().contains("seedance")
            || project.autoLockCharacterPortraits

        let pool = WuMindStore.shared.enabledManagedVideoModels.filter { model in
            model.id != currentID
                && !isAvoidedDefaultVideoModel(model)
                && (!avoidSeedance || !model.id.lowercased().contains("seedance"))
        }
        let priority = avoidSeedance
            ? [
                "kling-v3-omni",
                "wan3.0-video",
                "minimax-h3",
                "happywan",
                "wan2.5-i2v-preview",
            ]
            : [
                "kling-v3-omni",
                "wan3.0-video",
                "minimax-h3",
                "happywan",
                "seedance-1-5-pro",
                "seedance-2-0-mini",
            ]
        let replacement = priority.compactMap { needle in
            pool.first(where: { $0.id.lowercased().contains(needle) })
        }.first ?? pool.first(where: { $0.videoCostTier == "economy" }) ?? pool.first
        guard let replacement else {
            lastError = "暂无其他可用的备选视频模型，请先在模型广场检查启用状态。"
            return
        }
        project.shots[idx].preferredManagedModelID = replacement.id
        project.updatedAt = Date()
        persistProject()
        lastNotice = "已将本镜切换至「\(replacement.displayName)」并重新提交。"
        shootOrReshootSingleShot(
            shotID: shotID,
            engine: shot.preferredEngine,
            preferredManagedModelID: replacement.id,
            reshootInstruction: "",
            keepDialogueAndVoice: true,
            updatedDialogue: nil
        )
    }

    /// Retries a shot using the current model with pure text-to-video (bypassing character portrait & keyframe refs).
    func retryShotWithoutReferenceImages(shotID: UUID) {
        guard let shot = project.shots.first(where: { $0.id == shotID }) else { return }
        let modelName = resolvedManagedVideoModel(for: shot)?.displayName ?? shot.preferredEngine.shortBadge
        lastNotice = "已移除真人参考图，改用「\(modelName)」纯文字描述重拍本镜。"
        shootOrReshootSingleShot(
            shotID: shotID,
            engine: shot.preferredEngine,
            preferredManagedModelID: shot.preferredManagedModelID,
            reshootInstruction: "",
            keepDialogueAndVoice: true,
            updatedDialogue: nil,
            bypassReferenceImages: true
        )
    }

    private func canReplaceShot(_ shotID: UUID) -> Bool {
        guard shotRunTokens[shotID] == nil, takeBatches[shotID] == nil,
              !project.shots.contains(where: { $0.id == shotID && $0.hasPendingVideo }) else {
            lastError = "镜头仍在处理，请先完成或查询原任务。"
            return false
        }
        return true
    }

    func deleteShot(shotID: UUID) {
        guard canReplaceShot(shotID) else { return }
        guard project.shots.count > 1 else {
            lastError = "至少需要保留 1 个镜头。"
            return
        }
        cancelShotGeneration(shotID: shotID)
        project.shots.removeAll { $0.id == shotID }
        shotErrorByID.removeValue(forKey: shotID)
        project.updatedAt = Date()
        exportedMP4URL = nil
        lastExportSummary = nil
        persistProject()
        Haptics.tap()
    }

    func cancelShotGeneration(shotID: UUID) {
        takeBatches[shotID]?.cancel()
        takeBatches[shotID] = nil
        shotRunTokens[shotID] = nil
        shotTasksByID[shotID]?.cancel()
        shotTasksByID.removeValue(forKey: shotID)
        activeShotProgressByID.removeValue(forKey: shotID)
        if activeShotGenerationID == shotID {
            activeShotGenerationID = activeShotProgressByID.keys.first
            activeShotProgress = activeShotGenerationID.flatMap { activeShotProgressByID[$0] }
        }
    }

    private func audioKey(_ fields: [String], bytes: Data = Data()) throws -> String {
        var hash = SHA256()
        hash.update(data: try JSONEncoder().encode([activeOwnerID, project.id.uuidString, WuMindStore.shared.managedAccountID] + fields))
        hash.update(data: bytes)
        return "drama-" + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func checkAudioContext(gateway: String, token: String) throws {
        try Task.checkCancellation()
        let store = WuMindStore.shared
        guard !isClearingAudioCache, cloudAudioEnabled, store.channel == .managed, store.gatewayBaseURL == gateway,
              !token.isEmpty, store.managedSessionToken == token else {
            throw AIVideoToolError.generationFailed("请在本集预算处开启云端音频，并检查登录状态。")
        }
    }

    func speech(gatewayURL: String, userToken: String, text: String, voice: String,
                            format: String, speed: Double, instructions: String) async throws -> Data {
        try checkAudioContext(gateway: gatewayURL, token: userToken)
        let model = "gpt-4o-mini-tts"
        let key = try audioKey([gatewayURL, model, voice, format, String(speed), instructions, text])
        if let cached = speechCache.object(forKey: key as NSString) { return cached as Data }
        guard audioInFlight.insert(key).inserted else { throw AIVideoToolError.generationFailed("正在合成这段台词。") }
        defer { audioInFlight.remove(key) }
        let pid = project.id, owner = activeOwnerID
        let generation = audioCacheGeneration
        let price = WuMindDramaAudioPricing.speech(text)
        let hold = try reserveCost(price)
        defer { budget.release(hold) }
        let result = try await WuMindGatewayClient().synthesizeManagedSpeech(
            gatewayURL: gatewayURL, userToken: userToken, projectBudget: self.projectBudget(), text: text, voice: voice, model: model,
            format: format, speed: speed, instructions: instructions, idempotencyKey: key
        )
        guard project.id == pid, activeOwnerID == owner else { throw CancellationError() }
        if result.adminExempt != true && result.idempotentReplay != true {
            recordActualSpendYuan(result.costYuan ?? price)
        }
        guard !result.audioData.isEmpty else { throw AIVideoToolError.generationFailed("未收到有效配音。") }
        try checkAudioContext(gateway: gatewayURL, token: userToken)
        guard generation == audioCacheGeneration else { throw CancellationError() }
        speechCache.setObject(result.audioData as NSData, forKey: key as NSString, cost: result.audioData.count)
        return result.audioData
    }

    private func transcribe(gateway: String, token: String, audio: Data) async throws -> WuMindManagedTranscriptionResult {
        try checkAudioContext(gateway: gateway, token: token)
        let key = try audioKey([gateway, "whisper-1", "zh"], bytes: audio)
        guard audioInFlight.insert(key).inserted else { throw AIVideoToolError.generationFailed("台词正在核验。") }
        defer { audioInFlight.remove(key) }
        let pid = project.id, owner = activeOwnerID
        let price = WuMindDramaAudioPricing.transcription(byteCount: audio.count)
        let hold = try reserveCost(price)
        defer { budget.release(hold) }
        let result = try await WuMindGatewayClient().transcribeManagedAudio(
            gatewayURL: gateway, userToken: token, projectBudget: self.projectBudget(), audioData: audio, filename: "dialogue.m4a",
            mimeType: "audio/mp4", model: "whisper-1", language: "zh", idempotencyKey: key
        )
        guard project.id == pid, activeOwnerID == owner else { throw CancellationError() }
        if result.billing?.adminExempt != true && result.idempotentReplay != true {
            recordActualSpendYuan(result.billing?.costYuan ?? price)
        }
        try checkAudioContext(gateway: gateway, token: token)
        return result
    }

    /// Plays a quick Cloud Neural TTS audition for a shot's dialogue or character voice preset.
    func auditionDialogue(
        text: String,
        preset: WuMindDramaVoicePreset,
        emotionTone: String = "",
        targetID: UUID
    ) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            lastError = "请先填写台词后再试听。"
            return
        }
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else {
            lastError = "试听云端神经音色需要开启 Yong 内置通道。"
            return
        }
        if auditioningTargetID == targetID {
            auditionTask?.cancel()
            auditionTask = nil
            auditionPlayer?.stop()
            auditioningTargetID = nil
            return
        }
        auditionTask?.cancel()
        auditionPlayer?.stop()
        auditioningTargetID = targetID
        lastError = nil
        let gatewayBaseURL = store.gatewayBaseURL
        let direction = emotionTone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? preset.voiceDirectionHint
            : "\(preset.voiceDirectionHint) 本句情绪：\(emotionTone)。"
        let myAuditionID = targetID
        auditionTask = Task { @MainActor [weak self] in
            do {
                let token = try await store.ensureManagedAccount()
                try Task.checkCancellation()
                guard let self, self.auditioningTargetID == myAuditionID else { return }
                let data = try await self.speech(gatewayURL: gatewayBaseURL, userToken: token, text: clean,
                    voice: WuMindShortDramaComposer.neuralVoiceNamePublic(for: preset), format: "mp3",
                    speed: 1.0, instructions: direction)
                guard self.auditioningTargetID == myAuditionID else { return }
                WuMindShortDramaAudioSession.activatePlayback()
                let player = try AVAudioPlayer(data: data)
                player.prepareToPlay()
                player.play()
                self.auditionPlayer = player
                let dur = max(0.5, player.duration)
                try? await Task.sleep(nanoseconds: UInt64(dur * 1_000_000_000) + 200_000_000)
                if !Task.isCancelled && self.auditioningTargetID == myAuditionID {
                    self.auditioningTargetID = nil
                }
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self, self.auditioningTargetID == myAuditionID else { return }
                self.auditioningTargetID = nil
                self.lastError = "台词试听失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
        }
    }

    private func completeDurationIfUnderTarget(
        _ parsed: WuMindShortDramaProject,
        targetDurationSeconds: Int,
        premise: String,
        genre: WuMindDramaGenre,
        defaultEngine: WuMindDramaVideoEngine,
        overrideModelID: String?,
        draft: WuMindDraftBudget?,
        using chatStore: WuMindStore
    ) async -> WuMindShortDramaProject {
        var result = parsed
        result.targetDurationSeconds = max(30, min(180, targetDurationSeconds))
        let actualTotal = result.shots.reduce(0.0) { $0 + $1.durationSeconds }
        guard targetDurationSeconds >= 75,
              actualTotal < Double(targetDurationSeconds) * 0.82 else {
            return result
        }
        let remainingSec = max(16, targetDurationSeconds - Int(actualTotal.rounded()))
        let neededShots = max(3, min(14, Int((Double(remainingSec) / 7.5).rounded())))
        updateStoryboardStatusThrottled("已生成 \(Int(actualTotal.rounded())) 秒（\(result.shots.count) 镜），正在自动续补剩余 \(remainingSec) 秒至 \(targetDurationSeconds) 秒…", force: true)
        let contPrompt = WuMindShortDramaEngine.continuationShotsSystemPrompt(
            existingProject: result,
            remainingSeconds: remainingSec,
            neededShots: neededShots
        )
        do {
            let contRes = try await runDramaChat(chatStore, draft: draft,
                messages: [AIProviderMessage(role: .user, text: contPrompt)],
                systemPrompt: "你是资深微短剧续写执行导演，严格只输出追加分镜的合法 JSON，禁止重复已有镜头。",
                deepThinking: false,
                overrideModelID: overrideModelID,
                includeWarningsInAnswer: false,
                onAnswerDelta: { [weak self] partial in
                    self?.updateStoryboardStatusThrottled("正在自动续补至 \(targetDurationSeconds) 秒（已输出 \(partial.count) 字）…")
                }
            )
            if let contParsed = WuMindShortDramaEngine.parseStoryboardStrict(
                from: contRes.answer,
                premise: premise,
                genre: genre,
                targetDurationSeconds: remainingSec,
                defaultEngine: defaultEngine
            ), !contParsed.shots.isEmpty {
                result = WuMindShortDramaEngine.mergeContinuationShots(into: result, continuation: contParsed)
                result.targetDurationSeconds = max(30, min(180, targetDurationSeconds))
            }
        } catch {
            // Non-fatal: keep the valid initial script rather than discarding user output
        }
        return result
    }

    private func updateStoryboardStatusThrottled(_ text: String, force: Bool = false) {
        let now = CACurrentMediaTime()
        if !force && now - storyboardStatusLastUpdateAt < 0.35 {
            return
        }
        storyboardStatusLastUpdateAt = now
        storyboardStatus = text
    }

    func resolvedScriptModelID(using chatStore: WuMindStore) -> String? {
        let clean = scriptLLMModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return clean
    }

    func scriptModelDisplayName(using chatStore: WuMindStore) -> String {
        if let custom = resolvedScriptModelID(using: chatStore) {
            if chatStore.channel == .managed,
               let item = chatStore.enabledManagedModels.first(where: { $0.id == custom }) {
                return item.displayName
            }
            return custom
        }
        return "跟随对话（\(chatStore.activeModelDisplayName)）"
    }

    func effectiveScriptModelDisplayName(using chatStore: WuMindStore) -> String {
        if let custom = resolvedScriptModelID(using: chatStore) {
            if chatStore.channel == .managed,
               let item = chatStore.enabledManagedModels.first(where: { $0.id == custom }) {
                return item.displayName
            }
            return custom
        }
        return chatStore.activeModelDisplayName
    }

    private func runStructuredScriptChat(
        messages: [AIProviderMessage],
        systemPrompt: String,
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        defaultEngine: WuMindDramaVideoEngine,
        allowContinuationExpansion: Bool = true,
        draft: WuMindDraftBudget? = nil,
        using chatStore: WuMindStore
    ) async throws -> WuMindShortDramaProject {
        let explicitModelID = resolvedScriptModelID(using: chatStore)
        let primaryModelID: String = {
            if let explicitModelID { return explicitModelID }
            return chatStore.channel == .managed
                ? (chatStore.activeManagedModel?.id ?? chatStore.managedSelectedModelID)
                : chatStore.selectedModelID
        }()
        let primaryLabel = effectiveScriptModelDisplayName(using: chatStore)
        lastScriptLLMModelUsed = primaryModelID
        let session = chatStore.managedSessionID, channel = chatStore.channel, gateway = chatStore.gatewayBaseURL
        let res = try await runDramaChat(chatStore, draft: draft,
            messages: messages,
            systemPrompt: systemPrompt,
            deepThinking: false,
            overrideModelID: primaryModelID.isEmpty ? nil : primaryModelID,
            includeWarningsInAnswer: false,
            onAnswerDelta: { [weak self] partial in
                self?.updateStoryboardStatusThrottled("正在用 \(primaryLabel) 生成分镜与台词（已输出 \(partial.count) 字）…")
            }
        )
        try Task.checkCancellation()
        if var parsed = WuMindShortDramaEngine.parseStoryboardStrict(
            from: res.answer,
            premise: premise,
            genre: genre,
            targetDurationSeconds: targetDurationSeconds,
            defaultEngine: defaultEngine
        ) {
            draft?.apply(to: &parsed)
            guard allowContinuationExpansion, allowScriptContinuation, session == chatStore.managedSessionID,
                  channel == chatStore.channel, gateway == chatStore.gatewayBaseURL else { return parsed }
            var result = await completeDurationIfUnderTarget(
                parsed,
                targetDurationSeconds: targetDurationSeconds,
                premise: premise,
                genre: genre,
                defaultEngine: defaultEngine,
                overrideModelID: primaryModelID.isEmpty ? nil : primaryModelID,
                draft: draft,
                using: chatStore
            )
            draft?.apply(to: &result)
            return result
        }
        throw AIVideoToolError.generationFailed("\(primaryLabel) 未返回有效分镜。已保留原稿，请检查模型或精简输入后手动重试。")
    }

    func polishCurrentScript(
        targetDurationSeconds: Int? = nil,
        mode: WuMindScriptPolishMode = .faithfulDetail,
        using chatStore: WuMindStore
    ) {
        guard !isPolishingScript, !project.shots.isEmpty else { return }
        polishTask?.cancel()
        let desiredDuration = max(30, min(180, targetDurationSeconds ?? project.targetDurationSeconds))
        if mode == .expandDurationSameScene {
            project.targetDurationSeconds = desiredDuration
        }
        saveProjectSnapshot(label: "扩写前备份")
        let backupSnapshotID = project.snapshots.first?.id
        let modelLabel = effectiveScriptModelDisplayName(using: chatStore)
        isPolishingScript = true
        lastError = nil
        lastNotice = nil
        storyboardStatus = mode == .faithfulDetail
            ? "正在用 \(modelLabel) 保真精修全剧分镜（锁定原剧情、角色与台词）…"
            : "正在用 \(modelLabel) 同场扩充至 \(desiredDuration) 秒（保留原剧情与台词）…"
        let snapshot = project
        let defaultEng = preferredConfiguredEngine()
        beginBackgroundProtection(name: "WuMindShortDramaPolish")
        polishTask = Task { @MainActor [weak self] in
            defer {
                self?.isPolishingScript = false
                self?.storyboardStatus = ""
                self?.endBackgroundProtection()
            }
            do {
                let prompt = WuMindShortDramaEngine.scriptPolishSystemPrompt(
                    for: snapshot,
                    targetDurationOverride: desiredDuration,
                    allowedVideoDurations: self?.activeModelAllowedDurations() ?? [5, 6, 8, 10],
                    mode: mode
                )
                let sysPrompt = mode == .faithfulDetail
                    ? "你是影视级分镜摄影指导，严格遵守保真精修铁律，绝不改写原剧情、角色名与原台词，严格只输出合法 JSON。"
                    : "你是资深微短剧总导演，保留原剧情与原台词并在同场景扩充过渡/反应镜，严格只输出合法 JSON。"
                let polished = try await self?.runStructuredScriptChat(
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: sysPrompt,
                    premise: snapshot.premise,
                    genre: snapshot.genre,
                    targetDurationSeconds: desiredDuration,
                    defaultEngine: defaultEng,
                    allowContinuationExpansion: mode == .expandDurationSameScene,
                    using: chatStore
                )
                try Task.checkCancellation()
                guard let self, self.project.id == snapshot.id else { return }
                guard let polished else {
                    self.lastError = "AI \(mode.shortLabel)返回格式异常，已完整保留原剧本，请重试。"
                    Haptics.warning()
                    return
                }
                let merged = WuMindShortDramaEngine.mergePolishedProjectPreservingOriginal(
                    original: snapshot,
                    polished: polished,
                    mode: mode
                )
                var updated = merged.project
                updated.actualSpentYuan = self.project.actualSpentYuan
                updated.budgetCapYuan = self.project.budgetCapYuan
                self.project = updated
                self.lastPrePolishSnapshotID = backupSnapshotID
                self.persistProject()
                let usedID = self.lastScriptLLMModelUsed
                let usedLabel = chatStore.channel == .managed
                    ? (chatStore.enabledManagedModels.first(where: { $0.id == usedID })?.displayName ?? (usedID.isEmpty ? modelLabel : usedID))
                    : modelLabel
                var notes: [String] = []
                if merged.dialogueFidelityRestoredCount > 0 {
                    notes.append("已拦截并保留原台词 \(merged.dialogueFidelityRestoredCount) 处")
                }
                if merged.preservedLockedShots > 0 {
                    notes.append("已保护锁定镜 \(merged.preservedLockedShots) 个")
                }
                notes.append("已备份，不满意可点「撤销扩写」")
                let noteSuffix = notes.joined(separator: "，")
                self.lastNotice = "已用 \(usedLabel) 完成\(mode.shortLabel)（共 \(merged.project.shots.count) 镜；\(noteSuffix)）。"
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self, self.project.id == snapshot.id else { return }
                let errText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.lastError = "AI \(mode.shortLabel)未成功（\(errText)），已完整保留原剧本，请重试。"
                Haptics.warning()
            }
        }
    }

    func undoLastScriptPolish() {
        guard let id = lastPrePolishSnapshotID else { return }
        lastError = nil
        restoreProjectSnapshot(id: id)
        guard lastError == nil else { return }
        lastPrePolishSnapshotID = nil
        lastNotice = "已一键恢复至 扩写前的原剧本。"
    }

    // MARK: - Smart Auto-Cut (Waveform Dead-Air Trimming & Scene-Aware Pacing)

    @MainActor
    func runSmartAutoCut() {
        guard !isRunningSmartAutoCut else { return }
        let renderedTargets = project.shots.filter { !$0.isLocked && $0.activeTake != nil }
        guard !renderedTargets.isEmpty else {
            lastError = "当前没有可精剪的已出片未锁定分镜，请先完成出片。"
            Haptics.warning()
            return
        }

        saveProjectSnapshot(label: "智能精剪前备份")
        let backupID = project.snapshots.first?.id
        let snapshotProject = project
        let mediaDir = Self.projectMediaDir(projectID: snapshotProject.id, create: false)
        isRunningSmartAutoCut = true
        lastError = nil
        lastNotice = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isRunningSmartAutoCut = false }

            var trimmedCount = 0
            var totalSavedSeconds = 0.0
            var updatedShots = snapshotProject.shots

            for idx in updatedShots.indices {
                try? Task.checkCancellation()
                if Task.isCancelled { return }
                let shot = updatedShots[idx]
                guard !shot.isLocked, let take = shot.activeTake else { continue }
                let clipURL = mediaDir.appendingPathComponent(take.videoFilename)
                guard FileManager.default.fileExists(atPath: clipURL.path) else { continue }

                let asset = AVURLAsset(url: clipURL)
                let loadedDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? take.durationSeconds
                let clipDur = max(0.5, loadedDur.isFinite ? loadedDur : take.durationSeconds)
                let binSec = 0.05
                let envelope = await Self.extractAudioRMSEnvelope(url: clipURL, binDurationSeconds: binSec)

                let combinedDialogue: String = {
                    if !shot.dialogueBeats.isEmpty {
                        return shot.dialogueBeats.map(\.text).joined(separator: " ")
                    }
                    return shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                }()
                let hasDialogue = !combinedDialogue.isEmpty
                let speechAudit = WuMindShortDramaEngine.dialogueSpeechAudit(
                    dialogue: combinedDialogue,
                    shotSeconds: clipDur
                )

                if let window = WuMindShortDramaEngine.computeSmartTrimWindow(
                    envelopeBins: envelope,
                    binDurationSeconds: binSec,
                    clipDurationSeconds: clipDur,
                    hasDialogue: hasDialogue,
                    estimatedSpeechSeconds: speechAudit.estimatedSpeechSeconds,
                    targetShotSeconds: shot.durationSeconds
                ) {
                    let prevDur = shot.userDidCustomTrim
                        ? max(0.5, min(clipDur, shot.trimEndSeconds) - max(0.0, shot.trimStartSeconds))
                        : clipDur
                    let newDur = max(0.5, window.endSeconds - window.startSeconds)
                    if newDur < prevDur - 0.3 {
                        updatedShots[idx].trimStartSeconds = window.startSeconds
                        updatedShots[idx].trimEndSeconds = window.endSeconds
                        updatedShots[idx].userDidCustomTrim = true
                        trimmedCount += 1
                        totalSavedSeconds += max(0.0, clipDur - newDur)
                    }
                }
            }

            guard self.project.id == snapshotProject.id else { return }

            // Align scene-aware transitions and enable BGM ducking automatically
            for idx in updatedShots.indices {
                if idx + 1 < updatedShots.count {
                    let smartTrans = WuMindShortDramaEngine.resolvedTransition(
                        from: updatedShots[idx],
                        to: updatedShots[idx + 1],
                        projectDefault: .smartAuto
                    )
                    updatedShots[idx].transitionToNext = smartTrans
                }
            }

            self.project.shots = updatedShots
            self.project.transitionStyle = .smartAuto
            self.project.bgmAutoDucking = true
            self.project.updatedAt = Date()
            self.lastPreSmartCutSnapshotID = backupID
            self.persistProject()

            if trimmedCount > 0 {
                let savedStr = String(format: "%.1f", totalSavedSeconds)
                self.lastNotice = "已完成智能精剪：裁除 \(trimmedCount) 镜首尾废白共省下 \(savedStr) 秒，已对齐场景转场并开启配乐自动避让。不满意可点「撤销本次精剪」。"
            } else {
                self.lastNotice = "已完成智能检查：当前镜头首尾已足够紧凑，已自动对齐场景转场并开启配乐避让。"
            }
            Haptics.success()
        }
    }

    func undoLastSmartAutoCut() {
        guard let id = lastPreSmartCutSnapshotID else { return }
        lastError = nil
        restoreProjectSnapshot(id: id)
        guard lastError == nil else { return }
        lastPreSmartCutSnapshotID = nil
        lastNotice = "已一键撤销本次智能精剪，恢复原片时长与转场。"
    }

    nonisolated static func extractAudioRMSEnvelope(
        url: URL,
        binDurationSeconds: Double = 0.05
    ) async -> [Float] {
        guard binDurationSeconds > 0 else { return [] }
        return await Task.detached(priority: .userInitiated) { () -> [Float] in
            let asset = AVURLAsset(url: url)
            guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else {
                return []
            }
            guard let reader = try? AVAssetReader(asset: asset) else {
                return []
            }
            let sampleRate: Double = 16_000
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }
            defer {
                if reader.status == .reading {
                    reader.cancelReading()
                }
            }

            let samplesPerBin = max(1, Int((sampleRate * binDurationSeconds).rounded()))
            var bins: [Float] = []
            var sumSq: Double = 0
            var countInBin = 0

            while let sampleBuffer = output.copyNextSampleBuffer() {
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                let byteCount = CMBlockBufferGetDataLength(blockBuffer)
                guard byteCount >= 2 else { continue }
                var data = Data(count: byteCount)
                let status = data.withUnsafeMutableBytes { rawBuf -> OSStatus in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: byteCount, destination: base)
                }
                guard status == kCMBlockBufferNoErr else { continue }

                let sampleCount = byteCount / 2
                data.withUnsafeBytes { rawBuf in
                    let samples = rawBuf.bindMemory(to: Int16.self)
                    for i in 0..<sampleCount {
                        let norm = Double(samples[i]) / 32768.0
                        sumSq += norm * norm
                        countInBin += 1
                        if countInBin >= samplesPerBin {
                            bins.append(Float((sumSq / Double(countInBin)).squareRoot()))
                            sumSq = 0
                            countInBin = 0
                        }
                    }
                }
            }
            if countInBin > 0 {
                bins.append(Float((sumSq / Double(countInBin)).squareRoot()))
            }

            guard let maxVal = bins.max(), maxVal > 1e-4 else {
                return []
            }
            return bins.map { min(1.0, max(0.0, $0 / maxVal)) }
        }.value
    }

    func applyDefaultManagedModelToAllShots(_ modelID: String, includeRendered: Bool = false) {
        let cleanID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !isBatchShooting, WuMindStore.shared.enabledManagedVideoModels.contains(where: { $0.id == cleanID }) else { return }
        project.defaultManagedModelID = cleanID
        let mappedEngine: WuMindDramaVideoEngine = {
            let lower = cleanID.lowercased()
            if lower.contains("kling") { return .kling }
            if lower.contains("grok") { return .grok }
            if lower.contains("sora") { return .sora2 }
            if lower.contains("veo") || lower.contains("gemini") { return .veo3 }
            return .seedance
        }()
        var updatedCount = 0
        for i in project.shots.indices {
            if canChangeRoute(project.shots[i]) && (includeRendered || !project.shots[i].isRendered) {
                project.shots[i].preferredManagedModelID = cleanID
                project.shots[i].preferredEngine = mappedEngine
                updatedCount += 1
            }
        }
        project.updatedAt = Date()
        persistProject()
        let display = WuMindStore.shared.enabledManagedVideoModels.first(where: { $0.id == cleanID })?.displayName ?? cleanID
        lastError = nil
        lastNotice = "已将「\(display)」应用到 \(updatedCount) 个镜头（跳过锁定及处理中镜头）。"
        Haptics.success()
    }

    func updateShotEndKeyframeImage(shotID: UUID, jpegBase64: String?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].endKeyframeImageBase64 = jpegBase64
        project.updatedAt = Date()
        persistProject()
    }

    func updateShotCameraPreset(shotID: UUID, preset: WuMindCameraMotionPreset?) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].cameraPreset = preset
        if let preset {
            project.shots[idx].cameraMovement = preset.label
        }
        project.updatedAt = Date()
        persistProject()
    }

    func updateShotFraming(shotID: UUID, framing: WuMindDramaCameraFraming) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].cameraFraming = framing
        project.updatedAt = Date()
        persistProject()
    }

    func resetShotTrimToFull(shotID: UUID) {
        project = WuMindShortDramaEngine.resetTrimToFullClip(project: project, shotID: shotID)
        exportedMP4URL = nil
        lastExportSummary = nil
        persistProject()
        Haptics.tap()
    }

    /// Extracts the final frame of the previous rendered shot as this shot's first-frame anchor for seamless scene continuity.
    func inheritPreviousShotLastFrameAsFirstFrame(shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }), idx > 0 else {
            lastError = "当前是第 1 镜，没有上一镜可继承。"
            return
        }
        let prevShot = project.shots[idx - 1]
        guard let prevTake = prevShot.activeTake,
              let videoURL = mediaURL(for: prevTake) else {
            lastError = "上一镜尚未出片，请先拍摄第 \(idx) 镜后再继承尾帧。"
            return
        }
        Task { @MainActor [weak self] in
            let b64 = await Self.extractVideoFrameBase64(url: videoURL, atFraction: 0.96, maxSide: 768)
            guard let self else { return }
            if let b64, !b64.isEmpty {
                self.updateShotKeyframeImage(shotID: shotID, jpegBase64: b64)
                self.lastError = nil
                self.lastNotice = "已将第 \(idx) 镜尾帧设为本镜首帧锚点，可实现无缝连续转场。"
                Haptics.success()
            } else {
                self.lastError = "提取上一镜尾帧失败，请稍后重试或手动上传首帧。"
            }
        }
    }

    private func resetThumbnailQueue() {
        thumbnailSession = UUID()
    }

    nonisolated static func extractVideoFrameBase64(url: URL, atFraction: Double, maxSide: CGFloat) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            let asset = AVURLAsset(url: url)
            let rawDur = (try? await asset.load(.duration)) ?? CMTime(seconds: 1.0, preferredTimescale: 600)
            let durSec = max(0.2, CMTimeGetSeconds(rawDur))
            let targetSec = max(0.0, min(durSec - 0.12, durSec * atFraction))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSide, height: maxSide)
            let target = CMTime(seconds: targetSec, preferredTimescale: 600)
            guard let cgImage = try? generator.copyCGImage(at: target, actualTime: nil) else {
                return nil
            }
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.82)?.base64EncodedString()
        }.value
    }

    nonisolated private static func measureActualVideoDurationSeconds(url: URL) async -> Double? {
        await Task.detached(priority: .userInitiated) { () -> Double? in
            let asset = AVURLAsset(url: url)
            if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
               let range = try? await videoTrack.load(.timeRange) {
                let s = CMTimeGetSeconds(range.duration)
                if s.isFinite && s > 0.2 { return (s * 100).rounded() / 100 }
            }
            if let dur = try? await asset.load(.duration) {
                let s = CMTimeGetSeconds(dur)
                if s.isFinite && s > 0.2 { return (s * 100).rounded() / 100 }
            }
            return nil
        }.value
    }

    func preferredManagedImageModel(requireEdit: Bool) -> WuMindCatalogModel? {
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else { return nil }
        let pool = requireEdit
            ? store.enabledManagedImageEditModels
            : store.enabledManagedImageModels.filter(\.supportsTextToImage)
        guard !pool.isEmpty else { return nil }
        let preferredOrder: [String] = requireEdit
            ? ["gemini-3.1-flash-image", "gemini-2.5-flash-image", "gpt-image-1"]
            : ["gemini-3.1-flash-image", "gemini-2.5-flash-image", "gpt-image-1", "flux"]
        for needle in preferredOrder {
            if let hit = pool.first(where: { $0.id.lowercased().contains(needle) }) {
                return hit
            }
        }
        return pool.first
    }

    func generateCharacterPortrait(characterID: UUID) {
        guard !generatingCharacterIDs.contains(characterID) else { return }
        lastError = nil
        lastNotice = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let name = self.project.characters.first(where: { $0.id == characterID })?.name ?? "角色"
            if let b64 = await self.ensureCharacterPortraitLocked(characterID: characterID, forceRegenerate: true), !b64.isEmpty {
                self.lastNotice = "已生成「\(name)」锁定定妆照，后续分镜将自动延续同一张脸与服装。"
                Haptics.success()
            } else if self.lastError == nil {
                self.lastError = "生成「\(name)」定妆照未成功，请确认内置通道已启用生图模型或手动从相册上传。"
                Haptics.warning()
            }
        }
    }

    func generateAllMissingCharacterPortraits() {
        guard !isGeneratingAllPortraits else { return }
        let missingIDs = project.characters.filter {
            !WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter($0) && ($0.referenceImageBase64 ?? "").isEmpty
        }.map(\.id)
        guard !missingIDs.isEmpty else {
            lastNotice = "所有出镜角色均已锁定正面定妆照。"
            return
        }
        isGeneratingAllPortraits = true
        lastError = nil
        lastNotice = nil
        Task { @MainActor [weak self] in
            defer { self?.isGeneratingAllPortraits = false }
            guard let self else { return }
            let okCount = await self.lockPortraitsInParallel(characterIDs: missingIDs)
            if okCount == missingIDs.count {
                self.lastNotice = "已并发锁定全部 \(okCount) 位角色定妆照，开始出片时将自动按此锁脸。"
                Haptics.success()
            } else {
                self.lastNotice = "已并发锁定 \(okCount)/\(missingIDs.count) 位角色定妆照，未成功的角色可单独重试或从相册上传。"
                Haptics.warning()
            }
        }
    }

    private nonisolated static func runBoundedPool<Item: Sendable>(
        items: [Item],
        maxConcurrency: Int,
        onStart: (@Sendable (Int, Int, Int) async -> Void)? = nil,
        onStep: (@Sendable (Int, Int, Int) async -> Void)? = nil,
        worker: @escaping @Sendable (Item) async -> Bool
    ) async -> (done: Int, failed: Int) {
        guard !items.isEmpty else { return (0, 0) }
        var doneCount = 0
        var failedCount = 0
        var nextIdx = 0
        var activeWorkers = 0
        await withTaskGroup(of: Bool.self) { group in
            let initial = min(max(1, maxConcurrency), items.count)
            for _ in 0..<initial {
                let item = items[nextIdx]
                nextIdx += 1
                activeWorkers += 1
                group.addTask {
                    await worker(item)
                }
            }
            if let onStart {
                await onStart(activeWorkers, doneCount, failedCount)
            }
            for await ok in group {
                activeWorkers = max(0, activeWorkers - 1)
                if ok {
                    doneCount += 1
                } else {
                    failedCount += 1
                }
                if nextIdx < items.count, !Task.isCancelled {
                    let item = items[nextIdx]
                    nextIdx += 1
                    activeWorkers += 1
                    group.addTask {
                        await worker(item)
                    }
                }
                if let onStep {
                    await onStep(activeWorkers, doneCount, failedCount)
                }
            }
        }
        return (doneCount, failedCount)
    }

    private func lockPortraitsInParallel(characterIDs: [UUID]) async -> Int {
        guard !characterIDs.isEmpty else { return 0 }
        let unique = Array(Set(characterIDs))
        let result = await Self.runBoundedPool(
            items: unique,
            maxConcurrency: 3
        ) { [weak self] cid in
            guard let self else { return false }
            return await self.lockSinglePortraitForPool(characterID: cid)
        }
        return result.done
    }

    private func lockSinglePortraitForPool(characterID cid: UUID) async -> Bool {
        if let b64 = await self.ensureCharacterPortraitLocked(characterID: cid, forceRegenerate: false), !b64.isEmpty {
            return true
        }
        return false
    }

    private func executeSingleShotForPool(shotID sid: UUID, channel: WuMindChannel,
                                          gateway: String, session: UUID) async -> Bool {
        let store = WuMindStore.shared
        guard !Task.isCancelled, store.channel == channel, store.gatewayBaseURL == gateway, store.managedSessionID == session else { return false }
        guard let shot = self.project.shots.first(where: { $0.id == sid }) else {
            return false
        }
        return await self.executeSingleShot(
            shotID: sid,
            engine: shot.preferredEngine,
            preferredManagedModelID: shot.preferredManagedModelID,
            reshootInstruction: "",
            keepDialogueAndVoice: true,
            updatedDialogue: nil,
            suppressGlobalError: true
        )
    }

    func regenerateShotKeyframe(shotID: UUID) {
        guard generatingKeyframeShotID != shotID else { return }
        lastError = nil
        lastNotice = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let b64 = await self.generateShotKeyframeAnchor(shotID: shotID, forceRegenerate: true), !b64.isEmpty {
                self.lastNotice = "已生成本镜 9:16 锁脸首帧锚点，出片将直接以此图驱动动作。"
                Haptics.success()
            } else if self.lastError == nil {
                self.lastError = "未能生成本镜首帧锚点，请确认内置通道已启用支持图生图（image_edit）的模型。"
                Haptics.warning()
            }
        }
    }

    func ensureCharacterPortraitLocked(characterID: UUID, forceRegenerate: Bool = false) async -> String? {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }) else { return nil }
        let targetCharacter = project.characters[idx]
        if !forceRegenerate && WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(targetCharacter) {
            return nil
        }
        let existing = targetCharacter.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !forceRegenerate && !existing.isEmpty {
            return existing
        }
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL,
              let imageModel = preferredManagedImageModel(requireEdit: false) else {
            return existing.isEmpty ? nil : existing
        }
        let snapshotProject = project
        let character = snapshotProject.characters[idx]
        let gatewayBaseURL = store.gatewayBaseURL
        let prompt = WuMindShortDramaEngine.characterPortraitPrompt(for: character, project: snapshotProject)

        generatingCharacterIDs.insert(characterID)
        defer { generatingCharacterIDs.remove(characterID) }

        do {
            let costEstimate = imageModel.unitPriceYuan > 0 ? imageModel.unitPriceYuan : 0
            let imageOwner = self.activeOwnerID, imageGateway = store.gatewayBaseURL, imageAccount = store.managedAccountID
            @MainActor func imageContextValid() -> Bool {
                !Task.isCancelled && self.activeOwnerID == imageOwner && self.project.id == snapshotProject.id &&
                    store.channel == .managed && store.gatewayBaseURL == imageGateway && store.managedAccountID == imageAccount
            }
            guard imageContextValid() else { return nil }
            let imageHold = try self.reserveCost(costEstimate)
            defer { self.budget.release(imageHold) }
            let token = try await store.ensureManagedAccount()
            guard imageContextValid(), store.managedSessionToken == token else { return nil }
            let res = try await WuMindGatewayClient().generateManagedImages(
                gatewayURL: gatewayBaseURL,
                userToken: token, projectBudget: self.projectBudget(),
                modelID: imageModel.id,
                prompt: prompt,
                size: "1024x1536",
                aspectRatio: "3:4",
                quality: "medium",
                n: 1,
                outputFormat: "jpeg",
                referenceImage: nil,
                idempotencyKey: "drama-portrait-\(snapshotProject.id.uuidString.prefix(8))-\(characterID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
            )
            guard self.activeOwnerID == imageOwner, self.project.id == snapshotProject.id else { return nil }
            if res.billing?.adminExempt != true { self.recordActualSpendYuan(res.billing?.costYuan ?? costEstimate) }
            guard imageContextValid() else { return nil }
            guard let first = res.data.first,
                  let rawData = Data(base64Encoded: first.b64_json),
                  let compressedB64 = await Self.compressReferenceImageBase64(from: rawData) else {
                lastError = "「\(character.name)」定妆照解码失败。"
                return nil
            }
            guard imageContextValid() else { return nil }
            updateCharacterReferenceImage(
                characterID: characterID,
                jpegBase64: compressedB64,
                triggerCrossShotInvalidation: forceRegenerate
            )
            return compressedB64
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastError = "生成「\(character.name)」定妆照失败：\(msg)"
            return existing.isEmpty ? nil : existing
        }
    }

    func generateShotKeyframeAnchor(
        shotID: UUID,
        forceRegenerate: Bool = false,
        reshootInstruction: String = ""
    ) async -> String? {
        guard let sIdx = project.shots.firstIndex(where: { $0.id == shotID }) else { return nil }
        let existing = project.shots[sIdx].keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !forceRegenerate && reshootInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !existing.isEmpty {
            return existing
        }
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL,
              let editModel = preferredManagedImageModel(requireEdit: true) else {
            return existing.isEmpty ? nil : existing
        }

        // Lock portraits for ALL characters appearing in this shot (speaker + co-stars).
        let initialShot = project.shots[sIdx]
        let appearingList = WuMindShortDramaEngine.appearingCharacters(in: initialShot, project: project)
        var lockedPortraitsByCharID: [UUID: Data] = [:]
        for c in appearingList {
            if let b64 = await ensureCharacterPortraitLocked(characterID: c.id, forceRegenerate: false),
               !b64.isEmpty,
               let data = Data(base64Encoded: b64) {
                lockedPortraitsByCharID[c.id] = data
            }
        }
        let snapshotProject = project
        guard let currentIdx = snapshotProject.shots.firstIndex(where: { $0.id == shotID }) else {
            return existing.isEmpty ? nil : existing
        }
        let currentShot = snapshotProject.shots[currentIdx]
        let refreshedCast = WuMindShortDramaEngine.appearingCharacters(in: currentShot, project: snapshotProject)
        let character = snapshotProject.character(for: currentShot)
        let sceneLabel = WuMindShortDramaEngine.normalizedSceneGroup(for: currentShot)

        // Build up to 5 labeled reference images: up to 4 appearing character portraits first, then nearest earlier same-scene anchor.
        var labeledRefs: [WuMindGatewayClient.WuMindLabeledReferenceImage] = []
        var refLabels: [String] = []
        for c in refreshedCast where labeledRefs.count < 4 {
            guard let imgData = lockedPortraitsByCharID[c.id] ?? c.referenceImageBase64.flatMap({ Data(base64Encoded: $0) }) else { continue }
            let label = "角色「\(c.name)」唯一指定定妆照（必须严格锁脸锁装）"
            labeledRefs.append(.init(
                data: imgData,
                mimeType: "image/jpeg",
                filename: "char_\(c.id.uuidString.prefix(8)).jpg",
                label: label
            ))
            refLabels.append(label)
        }
        var hasSceneReference = false
        var isSameFramingContinuation = false
        if currentIdx > 0, labeledRefs.count < 5 {
            for j in stride(from: currentIdx - 1, through: 0, by: -1) {
                let candidate = snapshotProject.shots[j]
                if WuMindShortDramaEngine.isSameScene(candidate, currentShot),
                   let kfB64 = candidate.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !kfB64.isEmpty,
                   let kfData = Data(base64Encoded: kfB64) {
                    isSameFramingContinuation = WuMindShortDramaEngine.shouldInheritTailFrameAsKeyframe(from: candidate, to: currentShot)
                    let label = isSameFramingContinuation
                        ? "同场次「\(sceneLabel)」固定场景与光影基准图（必须保持同一室内装修/陈设/色温）"
                        : "同场次「\(sceneLabel)」空间与光影参考（仅保留同一房间装修与色温，必须按本镜新景别「\(currentShot.cameraFraming.label)」重新构图，严禁照搬原构图）"
                    labeledRefs.append(.init(
                        data: kfData,
                        mimeType: "image/jpeg",
                        filename: "scene_\(candidate.id.uuidString.prefix(8)).jpg",
                        label: label
                    ))
                    refLabels.append(label)
                    hasSceneReference = true
                    break
                }
            }
        }
        if !hasSceneReference,
           labeledRefs.count < 5,
           let sceneAsset = snapshotProject.sceneAsset(for: currentShot),
           let anchorB64 = sceneAsset.anchorImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
           !anchorB64.isEmpty,
           let anchorData = Data(base64Encoded: anchorB64) {
            let label = "场景库「\(sceneAsset.name)」固定空间与光影基准图（必须保持相同布局/陈设/色温）"
            labeledRefs.append(.init(
                data: anchorData,
                mimeType: "image/jpeg",
                filename: "scene_asset_\(sceneAsset.id.uuidString.prefix(8)).jpg",
                label: label
            ))
            refLabels.append(label)
            hasSceneReference = true
        }
        // Cross-scene & cross-episode vehicle visual anchor (locks exact car model/color/interior without leaking room walls).
        if !hasSceneReference,
           labeledRefs.count < 5,
           WuMindShortDramaEngine.shotInvolvesVehicle(currentShot) {
            var vehicleRefData: Data?
            var vehicleRefTag = "prev_vehicle"
            if currentIdx > 0 {
                for j in stride(from: currentIdx - 1, through: 0, by: -1) {
                    let candidate = snapshotProject.shots[j]
                    if WuMindShortDramaEngine.shotInvolvesVehicle(candidate),
                       let kfB64 = candidate.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !kfB64.isEmpty,
                       let kfData = Data(base64Encoded: kfB64) {
                        vehicleRefData = kfData
                        vehicleRefTag = "vehicle_\(candidate.id.uuidString.prefix(8))"
                        break
                    }
                }
            }
            if vehicleRefData == nil {
                let earlierEpisodes = self.currentSeriesEpisodes
                    .filter { $0.id != snapshotProject.id && $0.episodeNumber < snapshotProject.episodeNumber }
                    .reversed()
                for ep in earlierEpisodes where vehicleRefData == nil {
                    for candidate in ep.shots.reversed() {
                        if WuMindShortDramaEngine.shotInvolvesVehicle(candidate),
                           let kfB64 = candidate.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !kfB64.isEmpty,
                           let kfData = Data(base64Encoded: kfB64) {
                            vehicleRefData = kfData
                            vehicleRefTag = "ep\(ep.episodeNumber)_vehicle_\(candidate.id.uuidString.prefix(8))"
                            break
                        }
                    }
                }
            }
            if let vehicleRefData {
                let label = "同款座驾与外观/内饰视觉锚点（必须严格保持完全相同的车型、车身颜色与内饰风格，严禁换车）"
                labeledRefs.append(.init(
                    data: vehicleRefData,
                    mimeType: "image/jpeg",
                    filename: "\(vehicleRefTag).jpg",
                    label: label
                ))
                refLabels.append(label)
            }
        }
        // Attach locked side-profile turnaround references when slots remain (up to 5 total labeled refs)
        if labeledRefs.count < 5 {
            for c in refreshedCast where labeledRefs.count < 5 {
                guard let sideB64 = c.sideProfileImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !sideB64.isEmpty,
                      let sideData = Data(base64Encoded: sideB64) else { continue }
                let label = "角色「\(c.name)」侧面定妆照（45°~90°侧颜骨相与发型一致参考）"
                labeledRefs.append(.init(
                    data: sideData,
                    mimeType: "image/jpeg",
                    filename: "char_side_\(c.id.uuidString.prefix(8)).jpg",
                    label: label
                ))
                refLabels.append(label)
            }
        }
        guard !labeledRefs.isEmpty else {
            return existing.isEmpty ? nil : existing
        }

        let prompt = WuMindShortDramaEngine.shotKeyframePrompt(
            for: currentShot,
            character: character,
            project: snapshotProject,
            reshootInstruction: reshootInstruction,
            appearingCharacters: refreshedCast,
            referenceLabels: refLabels,
            hasSceneReference: hasSceneReference,
            isSameFramingContinuation: isSameFramingContinuation
        )
        let gatewayBaseURL = store.gatewayBaseURL

        generatingKeyframeShotID = shotID
        defer {
            if generatingKeyframeShotID == shotID { generatingKeyframeShotID = nil }
        }

        do {
            let costEstimate = editModel.unitPriceYuan > 0 ? editModel.unitPriceYuan : 0
            let imageOwner = self.activeOwnerID, imageGateway = store.gatewayBaseURL, imageAccount = store.managedAccountID
            @MainActor func imageContextValid() -> Bool {
                !Task.isCancelled && self.activeOwnerID == imageOwner && self.project.id == snapshotProject.id &&
                    store.channel == .managed && store.gatewayBaseURL == imageGateway && store.managedAccountID == imageAccount
            }
            guard imageContextValid() else { return nil }
            let imageHold = try self.reserveCost(costEstimate)
            defer { self.budget.release(imageHold) }
            let token = try await store.ensureManagedAccount()
            guard imageContextValid(), store.managedSessionToken == token else { return nil }
            let res = try await WuMindGatewayClient().generateManagedImages(
                gatewayURL: gatewayBaseURL,
                userToken: token, projectBudget: self.projectBudget(),
                modelID: editModel.id,
                prompt: prompt,
                size: snapshotProject.aspectRatio.imageAnchorSize,
                aspectRatio: snapshotProject.aspectRatio.rawValue,
                quality: "medium",
                n: 1,
                outputFormat: "jpeg",
                referenceImages: labeledRefs,
                idempotencyKey: "drama-kf-\(snapshotProject.id.uuidString.prefix(8))-\(shotID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
            )
            guard self.activeOwnerID == imageOwner, self.project.id == snapshotProject.id else { return nil }
            if res.billing?.adminExempt != true { self.recordActualSpendYuan(res.billing?.costYuan ?? costEstimate) }
            guard imageContextValid() else { return nil }
            guard let first = res.data.first,
                  let rawData = Data(base64Encoded: first.b64_json),
                  let compressedB64 = await Self.compressReferenceImageBase64(from: rawData) else {
                return existing.isEmpty ? nil : existing
            }
            guard imageContextValid() else { return nil }
            updateShotKeyframeImage(shotID: shotID, jpegBase64: compressedB64)
            if let liveIdx = project.shots.firstIndex(where: { $0.id == shotID }) {
                var revMap: [UUID: Int] = [:]
                for c in refreshedCast {
                    revMap[c.id] = c.portraitRevision
                }
                project.shots[liveIdx].keyframePortraitRevisions = revMap
                project.shots[liveIdx].needsVisualReview = false
                persistProject()
            }
            return compressedB64
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastNotice = "本镜首帧锚点生成未成功（\(msg)），将改用角色定妆照直接锁脸出片。"
            return existing.isEmpty ? nil : existing
        }
    }

    /// Sequentially anchors every shot's first frame in strict order so all same-scene shots chain off
    /// the preceding same-scene visual anchor AND every appearing character's locked portrait.
    func generateAllShotKeyframesSequentially(forceRegenerateAll: Bool = false) {
        guard !isGeneratingAllKeyframes else { return }
        guard !project.shots.isEmpty else {
            lastNotice = "当前剧集还没有分镜，请先生成或导入脚本。"
            return
        }
        guard WuMindStore.shared.channel == .managed else {
            lastError = "连贯锁首帧功能需使用内置通道生图模型。"
            return
        }
        keyframeBatchTask?.cancel()
        isGeneratingAllKeyframes = true
        lastError = nil
        lastNotice = nil
        keyframeBatchProgressText = "正在锁定全员定妆照…"
        keyframeBatchTask = Task { @MainActor [weak self] in
            defer {
                self?.isGeneratingAllKeyframes = false
                self?.keyframeBatchProgressText = ""
                self?.keyframeBatchTask = nil
            }
            guard let self else { return }

            // Phase 1: lock missing character portraits in parallel once
            let missingCharIDs = self.project.characters
                .filter { ($0.referenceImageBase64 ?? "").isEmpty }
                .map(\.id)
            if !missingCharIDs.isEmpty {
                self.keyframeBatchProgressText = "① 正在并发锁定 \(missingCharIDs.count) 位角色定妆照…"
                _ = await self.lockPortraitsInParallel(characterIDs: missingCharIDs)
            }
            if Task.isCancelled { return }

            // Phase 2: chain keyframes in strict shot order so same-scene shots share consistent set & lighting
            let shotIDs = self.project.shots.map(\.id)
            let total = shotIDs.count
            var generated = 0
            for (idx, sid) in shotIDs.enumerated() {
                if Task.isCancelled { return }
                guard let shot = self.project.shots.first(where: { $0.id == sid }) else { continue }
                let hasExisting = !(shot.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
                if !forceRegenerateAll && hasExisting {
                    continue
                }
                let sceneLabel = WuMindShortDramaEngine.normalizedSceneGroup(for: shot)
                self.keyframeBatchProgressText = "② 正在连贯锚定首帧 \(idx + 1)/\(total)（\(sceneLabel)）…"
                if let b64 = await self.generateShotKeyframeAnchor(shotID: sid, forceRegenerate: forceRegenerateAll),
                   !b64.isEmpty {
                    generated += 1
                }
            }
            if !Task.isCancelled {
                self.lastNotice = generated > 0
                    ? "已完成 \(generated) 个分镜的同场连贯锁脸首帧，现在开拍可保持人物与场景高度一致。"
                    : "所有分镜首帧均已锁定，如需重绘请选择「全部重绘连贯首帧」。"
                Haptics.success()
            }
        }
    }

    private func extractFrameBase64FromPreviousSameCharacterTake(for shot: WuMindDramaShot) async -> String? {
        guard let cid = shot.characterID else { return nil }
        let mediaDir = Self.projectMediaDir(projectID: project.id, create: false)
        guard let donorTake = project.shots.first(where: {
            $0.id != shot.id && $0.characterID == cid && $0.activeTake != nil
        })?.activeTake else {
            return nil
        }
        let videoURL = mediaDir.appendingPathComponent(donorTake.videoFilename)
        guard FileManager.default.fileExists(atPath: videoURL.path) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> String? in
            let asset = AVURLAsset(url: videoURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 768, height: 768)
            let target = CMTime(seconds: 1.0, preferredTimescale: 600)
            guard let cgImage = try? generator.copyCGImage(at: target, actualTime: nil) else {
                return nil
            }
            let image = UIImage(cgImage: cgImage)
            return image.jpegData(compressionQuality: 0.78)?.base64EncodedString()
        }.value
    }

    nonisolated private static func compressReferenceImageBase64(from rawData: Data, maxSide: CGFloat = 768) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: rawData) else { return nil }
            let longest = max(image.size.width, image.size.height)
            let scaled: UIImage
            if longest > maxSide, longest > 0 {
                let ratio = maxSide / longest
                let newSize = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
                scaled = renderer.image { _ in
                    image.draw(in: CGRect(origin: .zero, size: newSize))
                }
            } else {
                scaled = image
            }
            return scaled.jpegData(compressionQuality: 0.78)?.base64EncodedString()
        }.value
    }

    func createBlankProject(title: String = "未命名短剧") {
        cancelActiveTask()
        exportedMP4URL = nil
        lastPrePolishSnapshotID = nil
        lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
        lastError = nil
        project = WuMindShortDramaProject(
            title: title,
            premise: "",
            genre: .suspense,
            targetDurationSeconds: 60,
            sequentialContinuityMode: true,
            transitionStyle: .smartAuto,
            characters: [],
            shots: [],
            globalSubtitlesEnabled: true,
            globalVoiceoverEnabled: false
        )
        lastNotice = "已创建空白短剧草稿。输入创意后点击「生成详细分镜脚本」即可编排。"
        persistProject()
    }

    func importClipAsShot(
        videoURL: URL,
        prompt: String,
        modelID: String,
        durationSeconds: Double
    ) {
        let shotID = UUID()
        let filename = "shot_\(shotID.uuidString.prefix(8))_take1.mp4"
        let dir = Self.projectMediaDir(projectID: project.id, create: true)
        let destURL = dir.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: destURL)
        do {
            try FileManager.default.copyItem(at: videoURL, to: destURL)
        } catch {
            lastError = "导入短剧分镜失败：无法复制视频文件（\(error.localizedDescription)）。"
            return
        }
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanPrompt.isEmpty ? "导入镜头 \(project.shots.count + 1)" : String(cleanPrompt.prefix(16))
        let mappedEngine: WuMindDramaVideoEngine = {
            let lower = modelID.lowercased()
            if lower.contains("kling") { return .kling }
            if lower.contains("grok") { return .grok }
            if lower.contains("sora") { return .sora2 }
            if lower.contains("veo") || lower.contains("gemini") { return .veo3 }
            return .seedance
        }()
        let dur = max(2.0, durationSeconds)
        let take = WuMindShotTake(
            takeNumber: 1,
            engine: mappedEngine,
            modelID: modelID,
            promptUsed: cleanPrompt,
            revisionNote: "从单镜头直出导入",
            videoFilename: filename,
            durationSeconds: dur,
            estimatedCostYuan: 0,
            usedReferenceImage: false
        )
        let shot = WuMindDramaShot(
            id: shotID,
            title: title,
            cameraFraming: .medium,
            cameraMovement: "导入素材",
            visualPrompt: cleanPrompt,
            dialogue: "",
            durationSeconds: dur,
            preferredEngine: mappedEngine,
            preferredManagedModelID: modelID.isEmpty ? nil : modelID,
            takes: [take],
            activeTakeID: take.id,
            voiceoverEnabled: false
        )
        project.shots.append(shot)
        project.updatedAt = Date()
        exportedMP4URL = nil
        lastError = nil
        lastNotice = "已将视频导入短剧第 \(project.shots.count) 镜「\(title)」，可在「短剧」模式继续编排与导出。"
        persistProject()
    }

    func retryFailedShots() {
        let failedIDs = Array(shotErrorByID.keys).filter { fid in
            project.shots.contains(where: { $0.id == fid && !$0.hasPendingVideo })
        }
        guard !failedIDs.isEmpty else { lastNotice = "请先查询原任务。"; return }
        shootBatchShots(targetIDs: failedIDs, label: "失败重拍")
    }

    // MARK: - Phase 3: Lock, Budget Cap, Duration Optimizer, Scene/Side-Profile Assets, Cloud Recovery & Auto QA

    var pendingCloudJobCount: Int {
        project.shots.filter(\.hasPendingVideo).count
    }

    var outstandingBudgetYuan: Double { max(budget.outstanding(for: project), remoteReservedYuan) }

    private func reserveCost(_ amount: Double) throws -> UUID {
        guard !isUpdatingBudget else { throw AIVideoToolError.generationFailed("正在修改预算，请稍候。") }
        if let cap = project.budgetCapYuan, shownSpentYuan + outstandingBudgetYuan + amount > cap + 0.0000001 {
            throw AIVideoToolError.generationFailed("本集预算不足，请同步预算并核对待确认任务。")
        }
        guard let hold = budget.reserve(amount, for: project) else {
            throw AIVideoToolError.generationFailed("本集剩余预算不足或无法确认价格，已暂停。请先核对待确认任务和预算。")
        }
        return hold
    }

    func activeModelAllowedDurations() -> [Int] {
        if WuMindStore.shared.channel == .ownAPI {
            return ownSupportedDurations(for: project.shots.first(where: { !$0.isRendered })?.preferredEngine ?? preferredConfiguredEngine())
        }
        if let firstPending = project.shots.first(where: { !$0.isRendered }),
           let model = resolvedManagedVideoModel(for: firstPending),
           let secs = model.supportedParams?.seconds,
           !secs.isEmpty {
            return secs.sorted()
        }
        if let defID = project.defaultManagedModelID,
           let model = WuMindStore.shared.enabledManagedVideoModels.first(where: { $0.id == defID }),
           let secs = model.supportedParams?.seconds,
           !secs.isEmpty {
            return secs.sorted()
        }
        return preferredConfiguredEngine().supportedDurations.sorted()
    }

    func setContinuity(_ enabled: Bool, for id: UUID) {
        guard let i = project.shots.firstIndex(where: { $0.id == id }),
              !project.shots[i].hasPendingVideo, shotRunTokens[id] == nil else { return }
        let check = enabled ? WuMindDramaContinuity(shot: project.shots[i], project: project) : nil
        project.shots[i].continuity = check
        project.updatedAt = Date()
        persistProject()
    }

    func toggleShotLock(shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].isLocked.toggle()
        let locked = project.shots[idx].isLocked
        project.updatedAt = Date()
        persistProject()
        lastNotice = locked ? "已锁定第 \(idx + 1) 镜，批量拍摄与时长优化将跳过此镜防重复付费。" : "已解锁第 \(idx + 1) 镜。"
        Haptics.tap()
    }

    /// Estimates per-image prep cost (portrait, side profile, scene anchor, or keyframe) from the active managed image model.
    private func estimatedPrepImageCostYuan() -> Double {
        if let price = preferredManagedImageModel(requireEdit: false)?.unitPriceYuan, price > 0 {
            return price
        }
        return 0.25
    }

    /// Accumulates real settled (or fallback-estimated) spend into `project.actualSpentYuan` and persists immediately.
    func recordActualSpendYuan(_ amount: Double) {
        if remoteReservedYuan > 0 && WuMindStore.shared.channel == .managed {
            budgetRefreshTask?.cancel()
            budgetRefreshTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
                await self?.refreshProjectBudget()
            }
        }
        guard amount.isFinite, amount > 0 else { return }
        project.actualSpentYuan = ((project.actualSpentYuan + amount) * 1_000_000).rounded() / 1_000_000
        project.updatedAt = Date()
        persistProject()
    }

    func setAllowSilentRefFallback(_ allow: Bool) {
        project.allowSilentRefFallback = allow
        project.updatedAt = Date()
        persistProject()
        lastNotice = allow
            ? "已允许参考图审核失败时降级为纯文字生成。"
            : "已开启严格锁脸保护：审核失败时立即报错退费，绝不悄悄丢弃参考图。"
        Haptics.tap()
    }

    func updateShotBlockingNote(shotID: UUID, note: String) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        project.shots[idx].cameraBlockingNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        project.updatedAt = Date()
        persistProject()
    }

    func currentDurationOptimizationPlan() -> WuMindDurationOptimizationPlan {
        WuMindShortDramaEngine.optimizeShotDurationsForModelLadder(
            project: project,
            allowedDurations: activeModelAllowedDurations()
        )
    }

    func applyDurationOptimizationForCurrentModel() {
        let plan = currentDurationOptimizationPlan()
        project = WuMindShortDramaEngine.applyDurationOptimization(plan, to: project)
        persistProject()
        lastNotice = plan.summary
        Haptics.success()
    }

    func splitOverBudgetDialogueShot(shotID: UUID) {
        guard canReplaceShot(shotID) else { return }
        let before = project.shots.count
        project = WuMindShortDramaEngine.splitOverBudgetDialogueShot(
            project: project,
            shotID: shotID,
            allowedDurations: activeModelAllowedDurations()
        )
        if project.shots.count > before {
            exportedMP4URL = nil
            lastExportSummary = nil
            persistProject()
            lastNotice = "已将超时台词自动拆分为两镜正反打，并重新对齐模型计费档位。"
            Haptics.success()
        } else {
            lastError = "当前镜头已锁定或台词过短，无需拆分。"
            Haptics.warning()
        }
    }

    func allowedDurations(for shot: WuMindDramaShot) -> [Int] {
        let modelSeconds = WuMindStore.shared.channel == .ownAPI ? ownSupportedDurations(for: shot.preferredEngine) : resolvedManagedVideoModel(for: shot)?.supportedParams?.seconds
        let raw = (modelSeconds?.isEmpty == false ? modelSeconds! : shot.preferredEngine.supportedDurations)
            .filter { $0 > 0 }
        let sorted = Array(Set(raw)).sorted()
        return sorted.isEmpty ? [5, 10] : sorted
    }

    /// Instant, zero-cost local fix that aligns a shot's target duration to a model-supported ladder step.
    func oneTapApplyShotDuration(shotID: UUID, seconds: Int) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        guard !project.shots[idx].isLocked else {
            lastError = "该镜头已锁定，请先解锁后再调整时长。"
            Haptics.warning()
            return
        }
        let clamped = Double(max(2, min(30, seconds)))
        project.shots[idx].durationSeconds = clamped
        project.shots[idx].trimStartSeconds = 0
        project.shots[idx].trimEndSeconds = clamped
        project.shots[idx].userDidCustomTrim = false
        project.updatedAt = Date()
        persistProject()
        lastError = nil
        lastNotice = "已将第 \(idx + 1) 镜时长调整为 \(Int(clamped))s（未动首帧与台词）。"
        Haptics.success()
    }

    /// One-tap AI rewrite for a single shot's dialogue to fit `targetSeconds` naturally (expand or tighten).
    func oneTapAIRepairShotDialogue(
        shotID: UUID,
        targetSeconds: Int,
        mode: WuMindDialoguePacingRepairMode,
        using chatStore: WuMindStore
    ) {
        guard !fixingPacingShotIDs.contains(shotID),
              let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let snapshotShot = project.shots[idx]
        guard !snapshotShot.isLocked else {
            lastError = "该镜头已锁定，请先解锁后再润色台词。"
            Haptics.warning()
            return
        }
        let snapshotProject = project
        let charName = snapshotProject.character(for: snapshotShot)?.name ?? "角色"
        let clampedTarget = max(3, min(30, targetSeconds))
        let prompt = WuMindShortDramaEngine.singleShotDialoguePacingRepairPrompt(
            shot: snapshotShot,
            characterName: charName,
            projectTitle: snapshotProject.title,
            targetSeconds: clampedTarget,
            mode: mode
        )
        fixingPacingShotIDs.insert(shotID)
        let overrideModel = resolvedScriptModelID(using: chatStore)
        lastError = nil
        Task { @MainActor [weak self] in
            defer { self?.fixingPacingShotIDs.remove(shotID) }
            guard let self else { return }
            do {
                let res = try await self.runDramaChat(chatStore,
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: "你是微短剧台词精修编剧，严格只返回合法 JSON 对象 {\"dialogue\":\"...\"}，不要 markdown 或解释。",
                    deepThinking: false,
                    overrideModelID: overrideModel,
                    includeWarningsInAnswer: false
                )
                let map = WuMindShortDramaEngine.parseDialoguePacingRepairMap(from: res.answer)
                guard let newDialogue = map["dialogue"] ?? map[shotID.uuidString] ?? map.values.first,
                      !newDialogue.isEmpty else {
                    self.lastError = "润色返回格式异常，已保留原台词，请重试。"
                    Haptics.warning()
                    return
                }
                guard let curIdx = self.project.shots.firstIndex(where: { $0.id == shotID }) else { return }
                self.project.shots[curIdx].updateSpokenLine(newDialogue)
                if Int(self.project.shots[curIdx].durationSeconds.rounded()) != clampedTarget {
                    self.project.shots[curIdx].durationSeconds = Double(clampedTarget)
                    self.project.shots[curIdx].trimStartSeconds = 0
                    self.project.shots[curIdx].trimEndSeconds = Double(clampedTarget)
                    self.project.shots[curIdx].userDidCustomTrim = false
                }
                self.project.updatedAt = Date()
                self.persistProject()
                let actionLabel = mode == .expandToFit ? "已补足台词" : "已精简台词并缩至 \(clampedTarget)s"
                self.lastNotice = "第 \(curIdx + 1) 镜\(actionLabel)，已保留锁脸与首帧图。"
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                self.lastError = "台词润色失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    /// One-tap zero-cost batch fix across all unlocked unrendered shots: aligns direct ladder steps and splits extreme over-budget lines.
    func oneTapFixAllPacingLocally() {
        var adjustedCount = 0
        var splitCount = 0
        var remainingNeedAI = 0
        var updated = project
        let shotIDs = updated.shots.map(\.id)

        for sid in shotIDs {
            guard let idx = updated.shots.firstIndex(where: { $0.id == sid }) else { continue }
            let shot = updated.shots[idx]
            guard !shot.isLocked, !shot.isRendered else { continue }
            let ladder = allowedDurations(for: shot)
            let opts = WuMindShortDramaEngine.pacingFixOptions(for: shot, allowedDurations: ladder)
            guard opts.isUnderBudget || opts.isOverBudget else { continue }

            if let direct = opts.directDurationTarget {
                updated.shots[idx].durationSeconds = Double(direct)
                updated.shots[idx].trimStartSeconds = 0
                updated.shots[idx].trimEndSeconds = Double(direct)
                updated.shots[idx].userDidCustomTrim = false
                adjustedCount += 1
            } else if opts.canSplitShot {
                let before = updated.shots.count
                updated = WuMindShortDramaEngine.splitOverBudgetDialogueShot(
                    project: updated,
                    shotID: sid,
                    allowedDurations: ladder
                )
                if updated.shots.count > before {
                    splitCount += 1
                } else {
                    remainingNeedAI += 1
                }
            } else {
                remainingNeedAI += 1
            }
        }

        if adjustedCount > 0 || splitCount > 0 {
            updated.updatedAt = Date()
            project = updated
            if splitCount > 0 {
                exportedMP4URL = nil
                lastExportSummary = nil
            }
            persistProject()
            lastError = nil
            var parts: [String] = []
            if adjustedCount > 0 { parts.append("调整时长 \(adjustedCount) 镜") }
            if splitCount > 0 { parts.append("拆分超长台词 \(splitCount) 镜") }
            let tail = remainingNeedAI > 0 ? "；另有 \(remainingNeedAI) 镜因模型档位跨度较大，建议点「一键润色全部」。" : "。"
            lastNotice = "已完成免费调优：\(parts.joined(separator: "、"))\(tail)"
            Haptics.success()
        } else if remainingNeedAI > 0 {
            lastNotice = "有 \(remainingNeedAI) 镜无法仅靠改档位消除黄字（例如 [5,10]s 粗档位），请点「一键润色全部」一次搞定。"
            Haptics.tap()
        } else {
            lastNotice = "全部未出片镜头台词节奏已均衡。"
            Haptics.success()
        }
    }

    /// Runs free local duration alignment first, then batches ALL remaining flagged dialogues into a single LLM request.
    func oneTapAIRepairAllFlaggedDialogues(using chatStore: WuMindStore) {
        guard !isBatchFixingPacing else { return }
        // Step 1: apply zero-cost local duration adjustments first (without splitting so shot IDs stay predictable).
        var updated = project
        var localAdjusted = 0
        for i in updated.shots.indices {
            let shot = updated.shots[i]
            guard !shot.isLocked, !shot.isRendered else { continue }
            let ladder = allowedDurations(for: shot)
            let opts = WuMindShortDramaEngine.pacingFixOptions(for: shot, allowedDurations: ladder)
            if let direct = opts.directDurationTarget {
                updated.shots[i].durationSeconds = Double(direct)
                updated.shots[i].trimStartSeconds = 0
                updated.shots[i].trimEndSeconds = Double(direct)
                updated.shots[i].userDidCustomTrim = false
                localAdjusted += 1
            }
        }
        if localAdjusted > 0 {
            updated.updatedAt = Date()
            project = updated
            persistProject()
        }

        // Step 2: gather remaining flagged unlocked unrendered shots.
        var batchEntries: [(index: Int, shot: WuMindDramaShot, characterName: String, targetSeconds: Int, mode: WuMindDialoguePacingRepairMode)] = []
        for (idx, shot) in project.shots.enumerated() {
            guard !shot.isLocked, !shot.isRendered else { continue }
            let ladder = allowedDurations(for: shot)
            let opts = WuMindShortDramaEngine.pacingFixOptions(for: shot, allowedDurations: ladder)
            guard opts.isUnderBudget || opts.isOverBudget else { continue }
            let mode: WuMindDialoguePacingRepairMode = opts.isUnderBudget ? .expandToFit : .tightenToFit
            let charName = project.character(for: shot)?.name ?? "角色"
            batchEntries.append((index: idx, shot: shot, characterName: charName, targetSeconds: opts.effectiveSeconds, mode: mode))
        }

        if batchEntries.isEmpty {
            lastError = nil
            lastNotice = localAdjusted > 0
                ? "已通过本地调整时长修复全部 \(localAdjusted) 镜，未消耗 额度。"
                : "全部未出片镜头台词节奏已均衡，无需 润色。"
            Haptics.success()
            return
        }

        let snapshotProjectID = project.id
        let targetMap = Dictionary(uniqueKeysWithValues: batchEntries.map { ($0.shot.id, $0.targetSeconds) })
        let prompt = WuMindShortDramaEngine.batchDialoguePacingRepairPrompt(shots: batchEntries, projectTitle: project.title)

        isBatchFixingPacing = true
        let overrideModel = resolvedScriptModelID(using: chatStore)
        lastError = nil
        lastNotice = "正在批量润色 \(batchEntries.count) 镜台词节奏（不改动首帧与角色资产）…"
        Task { @MainActor [weak self] in
            defer { self?.isBatchFixingPacing = false }
            guard let self else { return }
            do {
                let res = try await self.runDramaChat(chatStore,
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: "你是微短剧台词精修编剧，严格只返回合法 JSON {\"repairs\":[{\"id\":\"...\",\"dialogue\":\"...\"}]}，禁止 markdown 或解释。",
                    deepThinking: false,
                    overrideModelID: overrideModel,
                    includeWarningsInAnswer: false
                )
                guard self.project.id == snapshotProjectID else { return }
                let map = WuMindShortDramaEngine.parseDialoguePacingRepairMap(from: res.answer)
                var aiFixed = 0
                for (rawID, newLine) in map {
                    guard let uid = UUID(uuidString: rawID),
                          let curIdx = self.project.shots.firstIndex(where: { $0.id == uid }),
                          !self.project.shots[curIdx].isLocked else { continue }
                    self.project.shots[curIdx].updateSpokenLine(newLine)
                    if let targetSec = targetMap[uid] {
                        self.project.shots[curIdx].durationSeconds = Double(targetSec)
                        self.project.shots[curIdx].trimStartSeconds = 0
                        self.project.shots[curIdx].trimEndSeconds = Double(targetSec)
                        self.project.shots[curIdx].userDidCustomTrim = false
                    }
                    aiFixed += 1
                }
                if aiFixed > 0 {
                    self.project.updatedAt = Date()
                    self.persistProject()
                    let localPart = localAdjusted > 0 ? "本地调时 \(localAdjusted) 镜 + " : ""
                    self.lastNotice = "已完成\(localPart)润色 \(aiFixed) 镜，已完整保留首帧与角色定妆照。"
                    Haptics.success()
                } else {
                    self.lastError = "批量润色返回格式异常，已保留原台词，可重试或单镜修复。"
                    Haptics.warning()
                }
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                self.lastError = "批量润色失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    func episodeBudgetEstimate(using chatStore: WuMindStore) -> WuMindEpisodeBudgetEstimate {
        let ladder = activeModelAllowedDurations()
        let sampleShot = project.shots.first(where: { !$0.isRendered && !$0.isLocked }) ?? project.shots.first
        let effRes = sampleShot?.preferredResolution ?? project.resolution
        let perSecYuan: Double
        let perSecUSD: Double
        let supportsRef: Bool
        if chatStore.channel == .managed, let shot = sampleShot, let model = resolvedManagedVideoModel(for: shot) {
            perSecYuan = max(0.0, model.perSecondYuan(forResolution: effRes.rawValue))
            perSecUSD = model.perSecondOfficialUSD(forResolution: effRes.rawValue)
                ?? (perSecYuan / ((model.fxUsdToCny ?? 7.25) * (model.markupMultiplier ?? 1.5)))
            let isSeedanceManaged = model.id.lowercased().contains("doubao-seedance")
            supportsRef = !isSeedanceManaged && ((model.supportedParams?.supportsInputReference == true) || (model.supportsReferenceImage == true))
        } else {
            let eng = sampleShot?.preferredEngine ?? preferredConfiguredEngine()
            perSecYuan = eng.estimatedCostPer5SecYuan / 5.0
            perSecUSD = perSecYuan / (7.25 * 1.5)
            supportsRef = eng.supportsReferenceImage
        }
        var estimate = project
        estimate.actualSpentYuan = shownSpentYuan + outstandingBudgetYuan
        return WuMindShortDramaEngine.estimateEpisodeBudget(
            project: estimate,
            perSecondYuan: perSecYuan,
            perSecondUSD: perSecUSD,
            allowedDurations: ladder,
            modelSupportsReferenceImages: supportsRef
        )
    }

    func generateCharacterSideProfile(characterID: UUID) {
        guard !generatingSideProfileCharIDs.contains(characterID) else { return }
        lastError = nil
        lastNotice = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let idx = self.project.characters.firstIndex(where: { $0.id == characterID }) else { return }
            let initialChar = self.project.characters[idx]
            if WuMindShortDramaEngine.isOffScreenVoiceOnlyCharacter(initialChar) {
                self.lastNotice = "「\(initialChar.name)」为仅声音不出镜角色，无需生成定妆照。"
                return
            }
            if initialChar.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                _ = await self.ensureCharacterPortraitLocked(characterID: characterID, forceRegenerate: false)
            }
            guard let refreshedIdx = self.project.characters.firstIndex(where: { $0.id == characterID }) else { return }
            let charSnap = self.project.characters[refreshedIdx]
            guard let frontB64 = charSnap.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !frontB64.isEmpty,
                  let frontData = Data(base64Encoded: frontB64) else {
                self.lastError = "请先为「\(charSnap.name)」生成正面定妆照，再锁定侧面定妆。"
                Haptics.warning()
                return
            }
            let store = WuMindStore.shared
            guard store.channel == .managed, store.hasGatewayURL,
                  let imageModel = self.preferredManagedImageModel(requireEdit: true) else {
                self.lastError = "请先在内置通道启用支持图生图（image_edit）的模型。"
                return
            }
            let projectSnap = self.project
            let prompt = WuMindShortDramaEngine.characterSideProfilePrompt(for: charSnap, project: projectSnap)
            let frontRef = WuMindGatewayClient.WuMindLabeledReferenceImage(
                data: frontData,
                mimeType: "image/jpeg",
                filename: "front_\(charSnap.id.uuidString.prefix(8)).jpg",
                label: "角色「\(charSnap.name)」正面定妆照"
            )

            self.generatingSideProfileCharIDs.insert(characterID)
            defer { self.generatingSideProfileCharIDs.remove(characterID) }
            do {
                let costEstimate = imageModel.unitPriceYuan > 0 ? imageModel.unitPriceYuan : 0
                let imageOwner = self.activeOwnerID, imageGateway = store.gatewayBaseURL, imageAccount = store.managedAccountID
                @MainActor func imageContextValid() -> Bool {
                    !Task.isCancelled && self.activeOwnerID == imageOwner && self.project.id == projectSnap.id &&
                        store.channel == .managed && store.gatewayBaseURL == imageGateway && store.managedAccountID == imageAccount
                }
                guard imageContextValid() else { return }
                let imageHold = try self.reserveCost(costEstimate)
                defer { self.budget.release(imageHold) }
                let token = try await store.ensureManagedAccount()
                guard imageContextValid(), store.managedSessionToken == token else { return }
                let res = try await WuMindGatewayClient().generateManagedImages(
                    gatewayURL: store.gatewayBaseURL,
                    userToken: token, projectBudget: self.projectBudget(),
                    modelID: imageModel.id,
                    prompt: prompt,
                    size: "1024x1536",
                    aspectRatio: "3:4",
                    quality: "medium",
                    n: 1,
                    outputFormat: "jpeg",
                    referenceImages: [frontRef],
                    idempotencyKey: "drama-side-\(projectSnap.id.uuidString.prefix(8))-\(characterID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
                )
                guard self.activeOwnerID == imageOwner, self.project.id == projectSnap.id else { return }
                if res.billing?.adminExempt != true { self.recordActualSpendYuan(res.billing?.costYuan ?? costEstimate) }
                guard imageContextValid() else { return }
                guard let first = res.data.first,
                      let rawData = Data(base64Encoded: first.b64_json),
                      let compressed = await Self.compressReferenceImageBase64(from: rawData),
                      let liveIdx = self.project.characters.firstIndex(where: { $0.id == characterID }) else {
                    self.lastError = "「\(charSnap.name)」侧面定妆照解码失败。"
                    return
                }
                guard imageContextValid() else { return }
                self.project.characters[liveIdx].sideProfileImageBase64 = compressed
                self.project.updatedAt = Date()
                self.persistProject()
                self.lastNotice = "已生成「\(charSnap.name)」侧面定妆照，已存入演员库。"
                Haptics.success()
            } catch {
                self.lastError = "生成「\(charSnap.name)」侧面定妆照失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    func generateSceneAnchor(sceneAssetID: UUID) {
        guard generatingSceneAssetID != sceneAssetID else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.generateSceneAnchorImage(sceneAssetID: sceneAssetID)
        }
    }

    func generateSceneAnchorImage(sceneAssetID: UUID) async -> String? {
        guard let idx = project.sceneLibrary.firstIndex(where: { $0.id == sceneAssetID }) else { return nil }
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL,
              let imageModel = preferredManagedImageModel(requireEdit: false) else {
            lastError = "请先在内置通道启用生图模型后再生成场景基准图。"
            return nil
        }
        let assetSnap = project.sceneLibrary[idx]
        let projectSnap = project
        let prompt = WuMindShortDramaEngine.sceneAnchorPrompt(for: assetSnap, project: projectSnap)

        generatingSceneAssetID = sceneAssetID
        defer { if generatingSceneAssetID == sceneAssetID { generatingSceneAssetID = nil } }
        do {
            let costEstimate = imageModel.unitPriceYuan > 0 ? imageModel.unitPriceYuan : 0
            let imageOwner = self.activeOwnerID, imageGateway = store.gatewayBaseURL, imageAccount = store.managedAccountID
            @MainActor func imageContextValid() -> Bool {
                !Task.isCancelled && self.activeOwnerID == imageOwner && self.project.id == projectSnap.id &&
                    store.channel == .managed && store.gatewayBaseURL == imageGateway && store.managedAccountID == imageAccount
            }
            guard imageContextValid() else { return nil }
            let imageHold = try self.reserveCost(costEstimate)
            defer { self.budget.release(imageHold) }
            let token = try await store.ensureManagedAccount()
            guard imageContextValid(), store.managedSessionToken == token else { return nil }
            let res = try await WuMindGatewayClient().generateManagedImages(
                gatewayURL: store.gatewayBaseURL,
                userToken: token, projectBudget: self.projectBudget(),
                modelID: imageModel.id,
                prompt: prompt,
                size: projectSnap.aspectRatio.imageAnchorSize,
                aspectRatio: projectSnap.aspectRatio.rawValue,
                quality: "medium",
                n: 1,
                outputFormat: "jpeg",
                referenceImage: nil,
                idempotencyKey: "drama-scene-\(projectSnap.id.uuidString.prefix(8))-\(sceneAssetID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
            )
            guard self.activeOwnerID == imageOwner, self.project.id == projectSnap.id else { return nil }
            if res.billing?.adminExempt != true { self.recordActualSpendYuan(res.billing?.costYuan ?? costEstimate) }
            guard imageContextValid() else { return nil }
            guard let first = res.data.first,
                  let rawData = Data(base64Encoded: first.b64_json),
                  let compressed = await Self.compressReferenceImageBase64(from: rawData),
                  let liveIdx = project.sceneLibrary.firstIndex(where: { $0.id == sceneAssetID }) else {
                lastError = "场景「\(assetSnap.name)」基准图解码失败。"
                return nil
            }
            guard imageContextValid() else { return nil }
            project.sceneLibrary[liveIdx].anchorImageBase64 = compressed
            project.updatedAt = Date()
            persistProject()
            lastNotice = "已生成场景「\(assetSnap.name)」固定空间基准图，后续同场分镜将自动对齐布局与光影。"
            Haptics.success()
            return compressed
        } catch {
            lastError = "生成场景「\(assetSnap.name)」基准图失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            Haptics.warning()
            return nil
        }
    }

    /// Called only on the user's explicit request from an account-scoped asset.
    /// Opening the original shot must never start generation or interrupt an active project.
    func openSourceShot(for work: WuMindLocalWork) throws -> UUID {
        let library = WuMindWorksStore.shared
        guard work.workType == .video, work.ownerID == activeOwnerID,
              library.currentOwnerID == activeOwnerID, library.activeOwnerID == activeOwnerID,
              let live = library.works.first(where: { $0.id == work.id && $0.ownerID == work.ownerID }),
              live.params["shotID"] == work.params["shotID"],
              live.params["dramaProjectID"] == work.params["dramaProjectID"],
              let projectID = work.params["dramaProjectID"].flatMap(UUID.init(uuidString:)),
              let id = work.params["shotID"].flatMap(UUID.init(uuidString:)),
              let target = projectID == project.id ? project : episodes.first(where: { $0.id == projectID }),
              let shot = target.shots.first(where: { $0.id == id }) else {
            throw AIVideoToolError.generationFailed("当前账号在本机找不到原分镜。请核对账号与项目，原视频仍可单独查看。")
        }
        if shot.hasPendingVideo, !WuMindShotSourceMatch.pending(
            workID: work.id, workKey: work.idempotencyKey, workJob: work.upstreamJobID,
            receiptID: shot.pendingOwnKling?.workID ?? shot.pendingSubmission?.workID,
            shotKey: shot.pendingOwnKling == nil ? shot.pendingIdempotencyKey : nil,
            shotJob: shot.pendingOwnKling?.taskID ?? shot.pendingGatewayJobID
        ) {
            throw AIVideoToolError.generationFailed("本镜有其他待确认的版本，请从短剧页核对。未查询或覆盖任何版本。")
        }
        if projectID != project.id {
            guard canReplaceCurrentEpisode else {
                throw AIVideoToolError.generationFailed("当前项目仍在处理任务。请完成后再打开另一集。")
            }
            switchEpisode(to: projectID)
        }
        return id
    }

    var usesKlingPair: Bool {
        let preference = Self.readSetting(prefix: "wumind.drama.kling.auth", ownerID: activeOwnerID)
        if preference == "pair" { return true }
        if preference == "single" { return false }
        return Keychain.klingAPIKey == nil && Keychain.klingAccessKey != nil
    }

    func chooseKlingCredentials(pair: Bool) {
        persistSetting(pair ? "pair" : "single", prefix: "wumind.drama.kling.auth")
        objectWillChange.send()
    }

    private var selectedKlingCredentials: KlingOfficialVideoClient.Config? {
        KlingOfficialVideoClient.selectedCredentials(single: Keychain.klingAPIKey, access: Keychain.klingAccessKey,
            secret: Keychain.klingSecretKey,
            preference: Self.readSetting(prefix: "wumind.drama.kling.auth", ownerID: activeOwnerID))
    }

    func klingConfig(model: String, endpoint: String) -> KlingOfficialVideoClient.Config {
        var configuration = selectedKlingCredentials ?? .init()
        configuration.modelName = model
        configuration.mode = klingMode
        configuration.baseURL = endpoint
        return configuration
    }

    private var customKlingApproval: String? {
        guard let endpoint = WuMindOwnKlingReceipt.endpoint(klingBaseURL),
              !AIProviderToolHTTP.isOpenAICompatibleRelay(endpoint),
              let config = selectedKlingCredentials else { return nil }
        return klingBinding(config, work: "kling-endpoint:" + endpoint)
    }

    func approveCustomKlingEndpoint() {
        guard let approval = customKlingApproval else { return }
        persistSetting(approval, prefix: "wumind.drama.kling.customApproval")
        objectWillChange.send()
    }

    func klingIssue(model: String) -> String? {
        guard KlingOfficialVideoClient.validModelID(model) else { return "请在可灵设置中选择有效的模型名。" }
        guard selectedKlingCredentials != nil else { return "请配置可灵凭据，或切换至已保存的单 Key 或 AK + SK。" }
        guard let approval = customKlingApproval else { return "请核对可灵官方区域地址。中转请单独选择 AIHubMix。" }
        if !KlingOfficialVideoClient.isOfficialEndpoint(klingBaseURL),
           Self.readSetting(prefix: "wumind.drama.kling.customApproval", ownerID: activeOwnerID) != approval {
            return "请先在可灵高级设置中确认将所选凭据用于此自定义地址。"
        }
        return nil
    }

    /// Per-work binding, not a bearer token. The existing pending key is cleared together with the receipt.
    func klingBinding(_ config: KlingOfficialVideoClient.Config, work: String) -> String {
        let values = config.apiKey.isEmpty ? [config.accessKey, config.secretKey] : [config.apiKey]
        let input = ([work] + values).joined(separator: "\u{0}")
        return "own-kling-" + Data(SHA256.hash(data: Data(input.utf8))).base64EncodedString()
    }

    /// Persist a locked shot before POST. A lost acknowledgement cannot make it eligible
    /// for another batch. The stage does not contain the prompt, keys or any signed URL.
    private func prepareKling(_ receipt: WuMindOwnKlingReceipt, run: UUID, seconds: Int, hold: UUID, binding: String) async throws {
        guard !Task.isCancelled, activeOwnerID == receipt.ownerID, project.id == receipt.projectID,
              shotRunTokens[receipt.shotID] == run, WuMindStore.shared.channel == .ownAPI,
              let index = project.shots.firstIndex(where: { $0.id == receipt.shotID && !$0.hasPendingVideo }),
              Self.projectJSONURL(ownerID: activeOwnerID, create: true) != nil,
              Self.seriesJSONURL(ownerID: activeOwnerID, create: true) != nil
        else { throw AIVideoToolError.generationFailed("原镜头状态已变更，未提交。") }
        let failures = Self.diskWriter.failedWrites
        project.shots[index].pendingOwnKling = receipt
        project.shots[index].pendingIdempotencyKey = binding
        project.shots[index].pendingModelID = receipt.modelID
        project.shots[index].pendingRequestedSeconds = seconds
        project.shots[index].pendingSubmittedAt = Date()
        budget.release(hold)
        persistProject()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Self.diskWriter.perform { done.resume() }
        }
        guard !Task.isCancelled, activeOwnerID == receipt.ownerID, project.id == receipt.projectID,
              shotRunTokens[receipt.shotID] == run, WuMindStore.shared.channel == .ownAPI,
              Self.diskWriter.failedWrites == failures, project.shots.contains(where: { $0.pendingOwnKling == receipt }),
              WuMindOwnKlingReceipt.endpoint(klingBaseURL) == receipt.endpoint,
              klingBinding(klingConfig(model: receipt.modelID, endpoint: receipt.endpoint), work: receipt.workID) == binding
        else {
            if let index = project.shots.firstIndex(where: { $0.pendingOwnKling == receipt }) {
                project.shots[index].clearPendingVideo()
                persistProject()
            }
            throw AIVideoToolError.generationFailed("无法确认提交记录或通道已更改，未发送请求。")
        }
    }

    private func rememberKling(_ receipt: WuMindOwnKlingReceipt, taskID: String) async {
        guard activeOwnerID == receipt.ownerID, project.id == receipt.projectID,
              let index = project.shots.firstIndex(where: { $0.pendingOwnKling == receipt }),
              let bound = try? receipt.bindingTask(taskID) else { return }
        project.shots[index].pendingOwnKling = bound
        persistProject()
        WuMindWorksStore.shared.updateProgress(id: receipt.workID, status: "in_progress", progress: 8,
                                                upstreamJobID: bound.taskID)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Self.diskWriter.perform { done.resume() }
        }
    }

    func reconcileMissingKlingID(_ receipt: WuMindOwnKlingReceipt, taskID: String?) {
        guard receipt.awaitingTaskID, activeOwnerID == receipt.ownerID, project.id == receipt.projectID,
              shotRunTokens[receipt.shotID] == nil, !isBatchShooting, !isRunningFullPipeline, !isResumingPendingJobs,
              let index = project.shots.firstIndex(where: { $0.pendingOwnKling == receipt }) else { return }
        if let taskID {
            guard let bound = try? receipt.bindingTask(taskID) else { lastError = "请核对可灵原任务号。"; return }
            project.shots[index].pendingOwnKling = bound
            persistProject()
            WuMindWorksStore.shared.updateProgress(id: receipt.workID, status: "in_progress", progress: 8,
                                                    upstreamJobID: bound.taskID)
            resumeAllPendingCloudJobs(only: receipt.shotID)
        } else {
            project.shots[index].clearPendingVideo()
            persistProject()
            WuMindWorksStore.shared.failWork(id: receipt.workID, errorMessage: "已手动核实未受理。", syncToCloud: false)
            lastNotice = "已解除本镜待确认状态，没有重新拍摄。"
        }
    }

    /// Never submit, regenerate assets, or synthesize audio on a read-only lookup.
    private func recoverOwnKling(_ receipt: WuMindOwnKlingReceipt, for id: UUID) async -> Bool {
        guard shotRunTokens[id] == nil, !Task.isCancelled else { return false }
        guard !receipt.awaitingTaskID else {
            shotErrorByID[id] = "未收到可灵任务号，请先展开「按镜头查询」，核对服务商提交记录。"
            return false
        }
        guard activeOwnerID == receipt.ownerID, project.id == receipt.projectID, id == receipt.shotID,
              WuMindStore.shared.channel == .ownAPI, selectedOwnRoute(.kling)?.id == "official",
              ownUnavailableReason(for: .kling) == nil,
              WuMindOwnKlingReceipt.endpoint(klingBaseURL) == receipt.endpoint else {
            shotErrorByID[id] = "请切回原账号的自有可灵官方通道，检查凭据和提交时的区域地址，再查询原任务。"
            return false
        }
        let configuration = klingConfig(model: receipt.modelID, endpoint: receipt.endpoint)
        let expectedBinding = klingBinding(configuration, work: receipt.workID)
        guard project.shots.first(where: { $0.id == id })?.pendingIdempotencyKey == expectedBinding else {
            shotErrorByID[id] = "可灵凭据已变更，请恢复原任务使用的凭据后再查。"
            return false
        }
        let run = UUID()
        shotRunTokens[id] = run
        defer { if shotRunTokens[id] == run { shotRunTokens[id] = nil } }
        @MainActor func liveIndex() -> Int? {
            guard !Task.isCancelled, activeOwnerID == receipt.ownerID, project.id == receipt.projectID,
                  shotRunTokens[id] == run, WuMindStore.shared.channel == .ownAPI,
                  WuMindOwnKlingReceipt.endpoint(klingBaseURL) == receipt.endpoint,
                  klingBinding(klingConfig(model: receipt.modelID, endpoint: receipt.endpoint), work: receipt.workID) == expectedBinding else { return nil }
            return project.shots.firstIndex { $0.id == id && $0.pendingOwnKling == receipt }
        }
        shotErrorByID[id] = nil
        do {
            let data = try await KlingOfficialVideoClient().resume(taskID: receipt.taskID, imageToVideo: receipt.imageToVideo,
                config: configuration)
            guard liveIndex() != nil else { return false }
            let filename = "shot_\(id.uuidString)_\(UUID().uuidString).mp4"
            let url = Self.projectMediaDir(projectID: receipt.projectID, create: true).appendingPathComponent(filename)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var installed = false
            defer { if !installed { try? FileManager.default.removeItem(at: url) } }
            let audio = await WuMindShortDramaComposer.clipHasAudibleAudioTrack(url: url)
            guard let duration = await Self.measureActualVideoDurationSeconds(url: url), duration > 0,
                  let index = liveIndex() else { throw AIVideoToolError.invalidVideoData }
            let shot = project.shots[index]
            let number = (shot.takes.map(\.takeNumber).max() ?? 0) + 1
            let take = WuMindShotTake(takeNumber: number, engine: .kling, modelID: receipt.modelID,
                promptUsed: shot.visualPrompt, revisionNote: "恢复可灵原任务", videoFilename: filename,
                originalVideoFilename: nil, durationSeconds: duration, estimatedCostYuan: receipt.estimatedYuan,
                usedReferenceImage: receipt.imageToVideo, hasNativeAudio: audio, hasDubbedAudio: false,
                usedKeyframeAnchor: receipt.imageToVideo && shot.keyframeImageBase64?.isEmpty == false,
                upstreamRoute: "own_kling", billedSeconds: shot.pendingRequestedSeconds)
            if shot.activeTake != nil {
                project.shots[index].takes.append(take)
                project.updatedAt = Date()
            } else {
                project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: id, take: take,
                    updatedFraming: shot.cameraFraming, updatedVisualPrompt: shot.visualPrompt,
                    updatedDialogue: nil, keepDialogueAndVoice: true)
            }
            project.shots[index].clearPendingVideo()
            installed = true
            recordActualSpendYuan(receipt.estimatedYuan)
            persistProject()
            WuMindWorksStore.shared.completeWork(id: receipt.workID, title: "\(project.title) · \(shot.title) (Take \(number))",
                assetData: data, assetMime: "video/mp4", assetExtension: "mp4", remoteWorkID: nil)
            return true
        } catch {
            guard let index = liveIndex() else { return false }
            if error is KlingOfficialVideoClient.TaskFailure {
                project.shots[index].clearPendingVideo()
                persistProject()
                WuMindWorksStore.shared.failWork(id: receipt.workID, errorMessage: error.localizedDescription)
                shotErrorByID[id] = error.localizedDescription
            } else {
                shotErrorByID[id] = "尚未取回可灵成片，原任务已保留。请核对网络、账号和模型权限，再查原任务。"
            }
            return false
        }
    }

    func resumeAllPendingCloudJobs(only shotID: UUID? = nil) {
        guard !isResumingPendingJobs else { return }
        let ids = project.shots.filter { $0.hasPendingVideo && (shotID == nil || $0.id == shotID) }.map(\.id)
        guard !ids.isEmpty else { lastNotice = "没有待查询的任务。"; return }
        isResumingPendingJobs = true
        lastError = nil
        lastNotice = "正在查询 \(ids.count) 个原任务…"
        resumeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.isResumingPendingJobs = false
                    self.resumeTask = nil
                }
            }
            var count = 0
            for id in ids {
                guard !Task.isCancelled else { return }
                if await self.recoverShot(id) { count += 1 }
            }
            guard !Task.isCancelled else { return }
            self.lastNotice = count > 0 ? "取回 \(count) 个镜头。已剪辑的镜头保留原版，请在镜头历史中选用新版。" : "仍有 \(self.pendingCloudJobCount) 个待确认。"
            if let reason = ids.compactMap({ self.shotErrorByID[$0] }).first { self.lastError = reason }
        }
    }

    /// Read-only upstream, even for reshoots, key-only receipts and disabled models.
    /// This path never goes through generation, preparation, ASR or automatic dubbing.
    private func recoverShot(_ id: UUID) async -> Bool {
        let store = WuMindStore.shared
        guard let shot = project.shots.first(where: { $0.id == id }), shot.hasPendingVideo,
              shotRunTokens[id] == nil, !Task.isCancelled else { return false }
        if let own = shot.pendingOwnKling { return await recoverOwnKling(own, for: id) }
        guard store.channel == .managed, let token = store.managedSessionToken, !token.isEmpty else {
            shotErrorByID[id] = "请切回内置通道，登录提交时使用的账号后再查询。"
            return false
        }
        let owner = activeOwnerID, pid = project.id, gateway = store.gatewayBaseURL, account = store.managedAccountID
        let workStore = WuMindWorksStore.shared
        let receipt = shot.pendingSubmission
        let key = shot.pendingIdempotencyKey
        let jobID = shot.pendingGatewayJobID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let work = workStore.works.first {
            $0.params["shotID"] == id.uuidString && $0.params["dramaProjectID"] == pid.uuidString &&
            (($0.id == receipt?.workID) || (key != nil && $0.idempotencyKey == key) ||
             (!jobID.isEmpty && $0.upstreamJobID == jobID))
        }
        let origin = receipt?.origin ?? work?.videoSubmission
        let verified = origin?.matches(gateway: gateway, accountID: account, idempotencyKey: key)
            ?? work?.videoJobOrigin?.matches(gateway: gateway, accountID: account, jobID: jobID)
        guard verified == true else {
            shotErrorByID[id] = "无法核对原任务归属。请检查原账号、网关及作品记录，旧记录缺少凭据时请联系管理员核对。"
            return false
        }
        let run = UUID()
        shotRunTokens[id] = run
        defer { if shotRunTokens[id] == run { shotRunTokens[id] = nil } }
        @MainActor func liveIndex() -> Int? {
            guard !Task.isCancelled, activeOwnerID == owner, project.id == pid, shotRunTokens[id] == run,
                  store.channel == .managed, store.managedAccountID == account, store.managedSessionToken == token,
                  store.gatewayBaseURL == gateway else { return nil }
            return project.shots.firstIndex { $0.id == id && $0.hasPendingVideo && $0.pendingIdempotencyKey == key }
        }
        let workID = receipt?.workID ?? work?.id
        shotErrorByID[id] = nil
        do {
            let client = WuMindGatewayClient()
            let job: WuMindManagedVideoJob
            if !jobID.isEmpty {
                job = try await client.fetchManagedVideoStatus(gatewayURL: gateway, userToken: token, jobID: jobID)
            } else if let found = try await origin?.recover(gateway: gateway, accountID: account, idempotencyKey: key,
                                                            token: token, client: client) {
                job = found
            } else {
                throw AIVideoToolError.generationFailed("原提交仍待确认，请稍后再查。")
            }
            guard let index = liveIndex(), !job.id.isEmpty, jobID.isEmpty || jobID == job.id else { return false }
            if job.isFailed {
                project.shots[index].clearPendingVideo()
                persistProject()
                let reason = job.error ?? "云端已确认原任务失败，可手动重拍。"
                if let workID { workStore.failWork(id: workID, errorMessage: reason) }
                shotErrorByID[id] = reason
                return false
            }
            project.shots[index].pendingGatewayJobID = job.id
            persistProject()
            if let workID, !job.isCompleted {
                workStore.updateProgress(id: workID, status: job.status, progress: job.progress ?? 0, upstreamJobID: job.id,
                                         videoJobOrigin: .init(gateway: gateway, accountID: account, jobID: job.id))
            }
            guard job.isCompleted else { return false }
            if project.shots[index].takes.contains(where: { $0.gatewayJobID == job.id }) {
                project.shots[index].clearPendingVideo()
                persistProject()
                return true
            }
            let data = try await client.downloadManagedVideoContent(gatewayURL: gateway, userToken: token, jobID: job.id)
            guard liveIndex() != nil, !data.isEmpty else { return false }
            let filename = "shot_\(id.uuidString)_\(UUID().uuidString).mp4"
            let url = Self.projectMediaDir(projectID: pid, create: true).appendingPathComponent(filename)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var installed = false
            defer { if !installed { try? FileManager.default.removeItem(at: url) } }
            let audio = await WuMindShortDramaComposer.clipHasAudibleAudioTrack(url: url)
            guard let duration = await Self.measureActualVideoDurationSeconds(url: url), duration > 0,
                  let current = liveIndex() else { return false }
            let number = (project.shots[current].takes.map(\.takeNumber).max() ?? 0) + 1
            let estimate = job.reservedYuan ?? receipt?.estimatedYuan ?? 0
            let cost = job.billing?.costYuan ?? (job.adminExempt == true ? 0 : estimate)
            var take = WuMindShotTake(takeNumber: number, engine: receipt?.engine ?? shot.preferredEngine,
                modelID: job.model, promptUsed: receipt?.prompt ?? shot.visualPrompt, revisionNote: "恢复原任务",
                videoFilename: filename, originalVideoFilename: nil, durationSeconds: duration, estimatedCostYuan: estimate,
                usedReferenceImage: receipt?.usedReference ?? false, hasNativeAudio: audio,
                hasDubbedAudio: key?.hasPrefix("drama-lip-") == true,
                usedKeyframeAnchor: receipt?.usedKeyframe ?? false, gatewayJobID: job.id,
                upstreamRoute: job.upstreamRoute, billedSeconds: shot.pendingRequestedSeconds, actualCostYuan: job.billing?.costYuan ?? (job.adminExempt == true ? 0 : nil))
            take.hasVideoBillingReceipt = take.actualCostYuan != nil
            let live = project.shots[current]
            if live.activeTake != nil {
                // Recovered reshoots are candidates. Do not change an edit already on the timeline.
                project.shots[current].takes.append(take)
                project.updatedAt = Date()
            } else {
                project = WuMindShortDramaEngine.applySingleShotTake(project: project, shotID: id, take: take,
                    updatedFraming: live.cameraFraming, updatedVisualPrompt: live.visualPrompt,
                    updatedDialogue: nil, keepDialogueAndVoice: true)
                if key?.hasPrefix("drama-ext-") == true { project.shots[current].durationSeconds = duration }
            }
            project.shots[current].clearPendingVideo()
            installed = true
            recordActualSpendYuan(cost)
            persistProject()
            if let workID {
                workStore.completeWork(id: workID, title: "\(project.title) · \(shot.title) (Take \(number))",
                    assetData: data, assetMime: "video/mp4", assetExtension: "mp4", remoteWorkID: job.workID)
            }
            return true
        } catch {
            if liveIndex() != nil { shotErrorByID[id] = "原任务待确认，请稍后再查。\(error.localizedDescription)" }
            return false
        }
    }

    func runEpisodeAutoQA(includeVisionAudit: Bool = false, using chatStore: WuMindStore) {
        let renderedIDs = project.shots.filter(\.isRendered).map(\.id)
        guard !isRunningQA, !renderedIDs.isEmpty else {
            lastNotice = "当前暂无已出片镜头可供质检。"
            return
        }
        isRunningQA = true
        qaProgressText = "准备质检 \(renderedIDs.count) 个镜头…"
        let pid = project.id, owner = activeOwnerID, session = chatStore.managedSessionID
        let channel = chatStore.channel, gateway = chatStore.gatewayBaseURL
        qaTask = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.isRunningQA = false
                    self?.qaProgressText = ""
                    self?.qaTask = nil
                }
            }
            guard let self else { return }
            var passCount = 0
            var warnCount = 0
            var failCount = 0
            for (idx, sid) in renderedIDs.enumerated() {
                guard !Task.isCancelled, self.activeOwnerID == owner, self.project.id == pid, chatStore.managedSessionID == session,
                      chatStore.channel == channel, chatStore.gatewayBaseURL == gateway else { return }
                self.qaProgressText = "正在质检 \(idx + 1)/\(renderedIDs.count) 镜（时长/黑屏/台词ASR\(includeVisionAudit ? "/视觉" : "")）…"
                if let report = await self.runAutomatedShotQA(shotID: sid, includeVisionAudit: includeVisionAudit, using: chatStore) {
                    switch report.status {
                    case .passed: passCount += 1
                    case .warning: warnCount += 1
                    case .failed: failCount += 1
                    case .unchecked: break
                    }
                }
            }
            guard !Task.isCancelled, self.activeOwnerID == owner, self.project.id == pid, chatStore.managedSessionID == session,
                  chatStore.channel == channel, chatStore.gatewayBaseURL == gateway else { return }
            self.lastNotice = "自动质检完成：通过 \(passCount) · 待复核 \(warnCount) · 未通过 \(failCount)。"
            if failCount == 0 && warnCount == 0 { Haptics.success() } else { Haptics.warning() }
        }
    }

    @discardableResult
    func runAutomatedShotQA(
        shotID: UUID,
        includeVisionAudit: Bool = false,
        using chatStore: WuMindStore
    ) async -> WuMindShotQAReport? {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }),
              let take = project.shots[idx].activeTake,
              let videoURL = mediaURL(for: take) else {
            return nil
        }
        let shot = project.shots[idx]
        let pid = project.id, owner = activeOwnerID, session = chatStore.managedSessionID
        let channel = chatStore.channel, gateway = chatStore.gatewayBaseURL
        let optedIn = cloudAudioEnabled
        @MainActor func current() -> Bool {
            guard !Task.isCancelled, pid == project.id, owner == activeOwnerID,
                  session == chatStore.managedSessionID, channel == chatStore.channel,
                  gateway == chatStore.gatewayBaseURL,
                  let live = project.shots.first(where: { $0.id == shotID }) else { return false }
            return live.activeTake?.id == take.id && live.activeTake?.videoFilename == take.videoFilename &&
                shot.dialogue == live.dialogue && shot.dialogueBeats == live.dialogueBeats &&
                shot.characterID == live.characterID
        }
        var issues: [String] = []
        var score = 100
        var ratio: Double? = nil
        var transcriptText: String? = nil

        // 1. Real duration check
        if let actualDur = await Self.measureActualVideoDurationSeconds(url: videoURL) {
            if actualDur < shot.durationSeconds * 0.72 {
                issues.append("实测时长仅 \(String(format: "%.1f", actualDur))s，短于计划 \(String(format: "%.1f", shot.durationSeconds))s。")
                score -= 20
            }
        } else {
            issues.append("无法读取视频时长，文件可能损坏。")
            score -= 40
        }

        // 2. Local black/blank frame luminance check (0 API cost)
        let darkCount = await Self.countDarkFrames(url: videoURL)
        if darkCount >= 2 {
            issues.append("检测到疑似黑屏/暗场异常（采样帧亮度过低）。")
            score -= 35
        } else if darkCount == 1 {
            issues.append("部分帧偏暗，建议预览确认画面曝光。")
            score -= 10
        }

        // 3. ASR dialogue completeness, word-order & negation polarity audit (NEVER silently skip)
        let expectedLine: String = {
            if !shot.dialogueBeats.isEmpty {
                let joined = shot.dialogueBeats
                    .sorted { $0.startSeconds < $1.startSeconds }
                    .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if !joined.isEmpty { return joined }
            }
            return shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        guard current() else { return nil }
        if !expectedLine.isEmpty {
            if optedIn && cloudAudioEnabled && chatStore.channel == .managed && chatStore.hasGatewayURL {
                if let audioData = await Self.extractAudioM4AData(from: videoURL) {
                    do {
                        guard current(), cloudAudioEnabled else { return nil }
                        let token = try await chatStore.ensureManagedAccount()
                        guard current() else { return nil }
                        let asr = try await transcribe(gateway: chatStore.gatewayBaseURL, token: token, audio: audioData)
                        guard current() else { return nil }
                        transcriptText = asr.text
                        let eval = WuMindShortDramaEngine.evaluateDialogueTranscript(
                            expected: expectedLine,
                            actual: asr.text,
                            dialogueBeats: shot.dialogueBeats
                        )
                        ratio = eval.similarity
                        if eval.polarityReversed {
                            issues.append("严重：检测到台词否定词/语义反转，请立即重配或重拍！")
                            score -= 45
                        }
                        if !eval.outOfOrderSpeakers.isEmpty {
                            issues.append("多人对白语序错位或漏句（\(eval.outOfOrderSpeakers.joined(separator: "、"))）。")
                            score -= 25
                        }
                        if !eval.polarityReversed && eval.outOfOrderSpeakers.isEmpty {
                            if eval.similarity < 0.55 {
                                issues.append("台词匹配率偏低（\(Int((eval.similarity * 100).rounded()))%），可能存在漏词、错词或语序错乱。")
                                score -= 30
                            } else if eval.similarity < 0.72 {
                                issues.append("台词部分差异（\(Int((eval.similarity * 100).rounded()))%），请试听核对口型与尾字。")
                                score -= 12
                            }
                        }
                    } catch {
                        issues.append("台词语音识别未完成（未能核验是否漏词或说反），请人工试听复核。")
                        score -= 18
                    }
                } else {
                    issues.append("未能提取本镜音轨用于台词核验，请人工试听复核。")
                    score -= 18
                }
            } else {
                issues.append("未启用云端语音识别，台词未自动核验，请人工试听。")
                score -= 15
            }
        }

        // 4. Optional vision check for face identity / double-head / costume continuity
        guard current() else { return nil }
        if includeVisionAudit,
           chatStore.channel == .managed,
           chatStore.hasGatewayURL,
           let frameB64 = await Self.extractVideoFrameBase64(url: videoURL, atFraction: 0.45, maxSide: 512),
           !frameB64.isEmpty {
            guard current() else { return nil }
            var attachments: [AIProviderMessage.ImageAttachment] = [
                AIProviderMessage.ImageAttachment(mimeType: "image/jpeg", base64Data: frameB64)
            ]
            if let refB64 = project.character(for: shot)?.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
               !refB64.isEmpty {
                let cleanRef = refB64.components(separatedBy: ",").last ?? refB64
                attachments.append(AIProviderMessage.ImageAttachment(mimeType: "image/jpeg", base64Data: cleanRef))
            }
            do {
                let prompt = "请作为短剧质检员审核图1成片帧（如有图2则为角色定妆照）。只输出 JSON：{\"ok\":true,\"issues\":[\"问题简述\"]}。重点检查：1)是否双头/双面脸/肢体畸形 2)人脸与服装是否严重偏离定妆照 3)是否黑屏花屏。"
                let msg = AIProviderMessage(role: .user, text: prompt, images: attachments)
                let res = try await self.runDramaChat(chatStore,
                    messages: [msg],
                    systemPrompt: "你是严谨的影视短剧质检员，只输出合法 JSON。",
                    deepThinking: false,
                    overrideModelID: nil,
                    includeWarningsInAnswer: false
                )
                let cleaned = WuMindShortDramaEngine.extractJSONObject(from: res.answer)
                if let jsonData = cleaned.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                   let passed = obj["ok"] as? Bool, let foundIssues = obj["issues"] as? [String] {
                    let cleanIssues = foundIssues.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !cleanIssues.isEmpty {
                        issues.append(contentsOf: cleanIssues.prefix(3))
                        score -= 20
                    } else if !passed {
                        issues.append("画面检查未通过，请预览复核。")
                    }
                } else {
                    issues.append("画面检查结果无效，请人工复核。")
                }
            } catch {
                issues.append("画面检查未完成，请核对预算和网络后重试。")
            }
        } else if includeVisionAudit {
            issues.append("未能取得画面或连接内置通道，请人工复核。")
        }

        guard current() else { return nil }
        let clampedScore = max(0, min(100, score))
        let status: WuMindQAStatus = {
            if clampedScore >= 85 && issues.isEmpty { return .passed }
            if clampedScore < 60 { return .failed }
            return .warning
        }()
        let report = WuMindShotQAReport(
            status: status,
            score: clampedScore,
            dialogueMatchRatio: ratio,
            transcribedDialogue: transcriptText,
            issues: issues,
            checkedAt: Date(),
            takeID: take.id,
            videoFilename: take.videoFilename
        )
        if let liveIdx = project.shots.firstIndex(where: { $0.id == shotID }),
           project.shots[liveIdx].activeTakeID == take.id || project.shots[liveIdx].activeTake?.id == take.id {
            project.shots[liveIdx].qaReport = report
            project.updatedAt = Date()
            persistProject()
            let shotSnapshot = project.shots[liveIdx]
            let modelUsed = take.modelID.isEmpty ? (shotSnapshot.preferredManagedModelID ?? "unknown") : take.modelID
            let cat = WuMindProductionIntelligence.classifySceneCategory(for: shotSnapshot, project: project)
            let billedSec = Double(take.billedSeconds ?? Int(shotSnapshot.durationSeconds.rounded()))
            let costYuan = take.actualCostYuan ?? take.estimatedCostYuan
            // Gate 7: Deduplicate local leaderboard samples by takeID so repeated QA never inflates sample counts
            if reportedLocalQATakeIDs.insert(take.id).inserted {
                recordLocalLeaderboardSample(
                    modelID: modelUsed,
                    category: cat,
                    passed: status == .passed,
                    qaScore: Double(clampedScore) / 100.0,
                    rawYuanPerSecond: billedSec > 0 ? costYuan / billedSec : 0.85
                )
            }
            if chatStore.channel == .managed, chatStore.hasGatewayURL {
                let gwURL = chatStore.gatewayBaseURL
                let jobID = take.gatewayJobID
                let upstreamRoute = take.upstreamRoute
                let failureReason = status == .passed ? nil : issues.first
                Task { @MainActor in
                    guard let token = try? await chatStore.ensureManagedAccount(), !token.isEmpty else { return }
                    Task.detached(priority: .utility) {
                        try? await WuMindGatewayClient().reportDramaModelQuality(
                            gatewayURL: gwURL,
                            userToken: token,
                            modelID: modelUsed,
                            sceneCategory: cat,
                            passed: status == .passed,
                            qaScore: Double(clampedScore) / 100.0,
                            billedSeconds: billedSec,
                            costYuan: costYuan,
                            jobID: jobID,
                            upstreamRoute: upstreamRoute,
                            failureReason: failureReason
                        )
                    }
                }
            }
        }
        return report
    }

    nonisolated private static func countDarkFrames(url: URL) async -> Int {
        await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 64, height: 64)
            let duration = (try? await asset.load(.duration)) ?? CMTime(seconds: 4, preferredTimescale: 600)
            let totalSec = max(0.5, CMTimeGetSeconds(duration))
            var dark = 0
            for frac in [0.25, 0.75] {
                let time = CMTime(seconds: totalSec * frac, preferredTimescale: 600)
                guard let cg = try? gen.copyCGImage(at: time, actualTime: nil),
                      let data = cg.dataProvider?.data,
                      let ptr = CFDataGetBytePtr(data) else { continue }
                let length = CFDataGetLength(data)
                let step = max(4, cg.bitsPerPixel / 8)
                var sum = 0.0
                var count = 0.0
                var i = 0
                while i + 2 < length {
                    let luma = 0.299 * Double(ptr[i]) + 0.587 * Double(ptr[i + 1]) + 0.114 * Double(ptr[i + 2])
                    sum += luma
                    count += 1
                    i += step * 4
                }
                if count > 0 && (sum / count) < 8.0 {
                    dark += 1
                }
            }
            return dark
        }.value
    }

    nonisolated private static func extractAudioM4AData(from videoURL: URL) async -> Data? {
        let asset = AVURLAsset(url: videoURL)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else {
            return nil
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wumind_qa_\(UUID().uuidString.prefix(8)).m4a")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        exporter.outputURL = tempURL
        exporter.outputFileType = .m4a
        let exportBox = ExportCancelBox(exporter)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously {
                    cont.resume()
                }
            }
        } onCancel: {
            exportBox.cancel()
        }
        guard exporter.status == .completed else { return nil }
        return try? Data(contentsOf: tempURL)
    }

    func shootAllUnrenderedShots(only selected: Set<UUID>? = nil) {
        let unrenderedIDs = project.shots.filter {
            !$0.isRendered && !$0.isLocked && !$0.hasPendingVideo && (selected?.contains($0.id) ?? true)
        }.map(\.id)
        guard !unrenderedIDs.isEmpty else {
            lastNotice = "所有未锁定分镜均已出片，无需重复生成。"
            return
        }
        shootBatchShots(targetIDs: unrenderedIDs, label: "并发拍摄")
    }

    private func shootBatchShots(targetIDs: [UUID], label: String) {
        let filteredIDs = targetIDs.filter { tid in
            guard let s = project.shots.first(where: { $0.id == tid }), !s.isLocked, !s.hasPendingVideo,
                  shotRunTokens[tid] == nil, takeBatches[tid] == nil else { return false }
            return activeShotProgressByID[tid] == nil && shotTasksByID[tid] == nil
        }
        guard !isBatchShooting, !filteredIDs.isEmpty else {
            if !isBatchShooting && !targetIDs.isEmpty {
                lastNotice = "所选镜头已锁定或正在生成中，无需重复提交。"
            }
            return
        }
        guard permitsBatch(count: filteredIDs.count) else { return }
        if WuMindStore.shared.channel == .managed && project.shots.contains(where: {
            filteredIDs.contains($0.id) && resolvedManagedVideoModel(for: $0) == nil
        }) {
            lastError = "部分分镜所选模型不可用，已暂停。请重新选择模型。"
            return
        }
        if WuMindStore.shared.channel == .ownAPI {
            for shot in project.shots where filteredIDs.contains(shot.id) {
                if let reason = ownUnavailableReason(for: shot.preferredEngine) {
                    lastError = "\(shot.title) · \(reason)"
                    return
                }
            }
        }
        batchShootTask?.cancel()
        isBatchShooting = true
        lastError = nil
        lastNotice = nil
        for tid in filteredIDs {
            shotErrorByID.removeValue(forKey: tid)
        }
        let targetIDs = filteredIDs
        let total = targetIDs.count
        let concurrency = project.sequentialContinuityMode ? 1 : max(1, min(4, maxParallelShots))
        let useSequential = project.sequentialContinuityMode
        let channel = WuMindStore.shared.channel, gateway = WuMindStore.shared.gatewayBaseURL
        let session = WuMindStore.shared.managedSessionID
        beginBackgroundProtection(name: "WuMindShortDramaBatchParallel")

        batchShootTask = Task { @MainActor [weak self] in
            defer {
                self?.isBatchShooting = false
                self?.batchProgressText = ""
                self?.endBackgroundProtection()
            }
            guard let self else { return }

            // Smart Image Credit Guard: skip generating portraits/keyframes if target models cannot accept reference images
            let anyShotSupportsRef: Bool = self.project.shots
                .filter { targetIDs.contains($0.id) }
                .contains { s in
                    guard WuMindStore.shared.channel == .managed, let m = self.resolvedManagedVideoModel(for: s) else {
                        return self.ownSupportsReference(for: s.preferredEngine)
                    }
                    let isSeedance = m.id.lowercased().contains("doubao-seedance")
                    return !isSeedance && ((m.supportedParams?.supportsInputReference == true) || (m.supportsReferenceImage == true))
                }

            let prepUnit = self.estimatedPrepImageCostYuan()
            let estimateForShot: (UUID) -> Double = { [weak self] sid in
                guard let self, let shot = self.project.shots.first(where: { $0.id == sid }) else { return 0 }
                let effRes = shot.preferredResolution ?? self.project.resolution
                if WuMindStore.shared.channel == .managed, let m = self.resolvedManagedVideoModel(for: shot) {
                    let allowed = m.supportedParams?.seconds ?? shot.preferredEngine.supportedDurations
                    let sec = WuMindShortDramaEngine.recommendedGenerationDuration(
                        for: shot,
                        allowedDurations: allowed,
                        autoExtendForDialogue: !shot.userDidCustomTrim
                    )
                    return m.estimatedVideoCostYuan(seconds: sec, resolution: effRes.rawValue)
                }
                return self.generationPlan(for: shot, engine: shot.preferredEngine).estimatedCostYuan
            }

            // Phase 1: Lock missing character portraits ONCE across ALL appearing characters (speaker + co-stars)
            if WuMindStore.shared.channel == .managed, self.project.autoLockCharacterPortraits, anyShotSupportsRef {
                let referencedCharIDs = self.project.shots
                    .filter { targetIDs.contains($0.id) }
                    .flatMap { WuMindShortDramaEngine.appearingCharacters(in: $0, project: self.project).map(\.id) }
                let missingCharIDs = Array(Set(referencedCharIDs)).filter { cid in
                    (self.project.characters.first(where: { $0.id == cid })?.referenceImageBase64 ?? "").isEmpty
                }
                if !missingCharIDs.isEmpty {
                    let portraitPrepCost = Double(missingCharIDs.count) * prepUnit
                    if let cap = self.project.budgetCapYuan, cap > 0,
                       !WuMindShortDramaEngine.canAffordNextAction(
                           actualSpentYuan: self.shownSpentYuan,
                           prepCostYuan: portraitPrepCost,
                           videoCostYuan: 0,
                           budgetCapYuan: cap
                       ) {
                        self.lastNotice = String(
                            format: "已触达预算封顶 ¥%.2f（已花 ¥%.2f + 定妆素材 ¥%.2f），已在生成定妆照前暂停防止超支！",
                            cap, self.shownSpentYuan, portraitPrepCost
                        )
                        Haptics.warning()
                        return
                    }
                    self.batchProgressText = "① 正在锁定 \(missingCharIDs.count) 位角色定妆照…"
                    _ = await self.lockPortraitsInParallel(characterIDs: missingCharIDs)
                }
            }

            if Task.isCancelled { return }

            if useSequential {
                // Phase 2: Sequentially anchor missing keyframes so same-scene shots chain off earlier scene anchor
                let orderedTargetIDs = self.project.shots.map(\.id).filter { targetIDs.contains($0) }
                if anyShotSupportsRef && WuMindStore.shared.channel == .managed && self.project.autoLockCharacterPortraits {
                    for (i, sid) in orderedTargetIDs.enumerated() {
                        if Task.isCancelled { return }
                        guard let shot = self.project.shots.first(where: { $0.id == sid }) else { continue }
                        let hasKF = !(shot.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
                        if !hasKF {
                            if let cap = self.project.budgetCapYuan, cap > 0 {
                                let shotVidEst = estimateForShot(sid)
                                if !WuMindShortDramaEngine.canAffordNextAction(
                                    actualSpentYuan: self.shownSpentYuan,
                                    prepCostYuan: prepUnit,
                                    videoCostYuan: shotVidEst,
                                    budgetCapYuan: cap
                                ) {
                                    self.lastNotice = String(
                                        format: "已触达预算封顶 ¥%.2f（已花 ¥%.2f + 首帧 ¥%.2f + 视频 ¥%.2f），已在锁首帧前暂停防止超支！",
                                        cap, self.shownSpentYuan, prepUnit, shotVidEst
                                    )
                                    Haptics.warning()
                                    return
                                }
                            }
                            let sceneLabel = WuMindShortDramaEngine.normalizedSceneGroup(for: shot)
                            self.batchProgressText = "② 正在连贯锁首帧 \(i + 1)/\(orderedTargetIDs.count)（\(sceneLabel)）…"
                            _ = await self.generateShotKeyframeAnchor(shotID: sid, forceRegenerate: false)
                        }
                    }
                }
                if Task.isCancelled { return }

                // Phase 3: Shoot serially in shot order; enforce hard budget cap (incl. any remaining prep) before each shot
                var doneCount = 0
                var failedCount = 0
                for (i, sid) in orderedTargetIDs.enumerated() {
                    if Task.isCancelled { return }
                    if let cap = self.project.budgetCapYuan, cap > 0 {
                        let nextEst = estimateForShot(sid)
                        let needsKFPrep: Double = {
                            guard anyShotSupportsRef,
                                  WuMindStore.shared.channel == .managed,
                                  self.project.autoLockCharacterPortraits,
                                  let shot = self.project.shots.first(where: { $0.id == sid }),
                                  (shot.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false) else {
                                return 0
                            }
                            return prepUnit
                        }()
                        if !WuMindShortDramaEngine.canAffordNextAction(
                            actualSpentYuan: self.shownSpentYuan,
                            prepCostYuan: needsKFPrep,
                            videoCostYuan: nextEst,
                            budgetCapYuan: cap
                        ) {
                            self.lastNotice = String(
                                format: "已触达预算封顶 ¥%.2f（已花 ¥%.2f + 素材 ¥%.2f + 下一镜视频 ¥%.2f），自动暂停防止超支！已完成 %d/%d 镜。",
                                cap, self.shownSpentYuan, needsKFPrep, nextEst, doneCount, total
                            )
                            Haptics.warning()
                            return
                        }
                    }
                    if anyShotSupportsRef,
                       let sIdx = self.project.shots.firstIndex(where: { $0.id == sid }),
                       (self.project.shots[sIdx].keyframeImageBase64?.isEmpty != false),
                       sIdx > 0 {
                        let prevShot = self.project.shots[sIdx - 1]
                        let curShot = self.project.shots[sIdx]
                        if WuMindShortDramaEngine.shouldInheritTailFrameAsKeyframe(from: prevShot, to: curShot),
                           let prevTake = prevShot.activeTake,
                           let prevURL = self.mediaURL(for: prevTake),
                           let tailB64 = await Self.extractVideoFrameBase64(url: prevURL, atFraction: 0.96, maxSide: 768),
                           !tailB64.isEmpty {
                            self.updateShotKeyframeImage(shotID: sid, jpegBase64: tailB64)
                        }
                    }
                    self.batchProgressText = "③ 连贯接力拍摄第 \(i + 1)/\(orderedTargetIDs.count) 镜（已完成 \(doneCount) · 失败 \(failedCount)）"
                    let ok = await self.executeSingleShotForPool(shotID: sid, channel: channel, gateway: gateway, session: session)
                    if ok {
                        doneCount += 1
                    } else {
                        failedCount += 1
                        if self.project.shots.contains(where: { $0.id == sid && $0.hasPendingVideo }) {
                            self.lastNotice = "已暂停接力拍摄，请先查询原任务。"
                            return
                        }
                    }
                }
                if !Task.isCancelled {
                    if failedCount == 0 {
                        self.lastNotice = "连贯接力拍摄完成（\(doneCount)/\(total) 镜全部出片），可前往「成片」合成 \(self.project.resolution.shortLabel) MP4。"
                        Haptics.success()
                    } else {
                        self.lastNotice = "连贯接力拍摄结束：成功 \(doneCount)/\(total) 镜，失败 \(failedCount) 镜（可点「重试失败镜头」一键补拍）。"
                        Haptics.warning()
                    }
                }
                return
            }

            // Parallel mode: hard budget pre-flight guard (video + remaining keyframe prep) before dispatching worker pool
            if let cap = self.project.budgetCapYuan, cap > 0 {
                let totalEst = targetIDs.reduce(0.0) { $0 + estimateForShot($1) }
                let missingKFCount = (anyShotSupportsRef && WuMindStore.shared.channel == .managed && self.project.autoLockCharacterPortraits)
                    ? self.project.shots.filter { targetIDs.contains($0.id) && ($0.keyframeImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false) }.count
                    : 0
                let totalPrepEst = Double(missingKFCount) * prepUnit
                if !WuMindShortDramaEngine.canAffordNextAction(
                    actualSpentYuan: self.shownSpentYuan,
                    prepCostYuan: totalPrepEst,
                    videoCostYuan: totalEst,
                    budgetCapYuan: cap
                ) {
                    self.lastNotice = String(
                        format: "预计剩余费用 ¥%.2f（素材 ¥%.2f + 视频 ¥%.2f）将超过预算封顶 ¥%.2f（已花 ¥%.2f），已拦截避免超支。",
                        totalPrepEst + totalEst, totalPrepEst, totalEst, cap, self.project.actualSpentYuan
                    )
                    Haptics.warning()
                    return
                }
            }

            // Bounded worker pool (default 3× speed)
            let onUpdate: @Sendable (Int, Int, Int) async -> Void = { [weak self] active, done, failed in
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let failPart = failed > 0 ? " · 失败 \(failed)" : ""
                    self.batchProgressText = "\(label)中（并行 \(active) 路 · 已完成 \(done)/\(total)\(failPart)）"
                }
            }

            let poolResult = await Self.runBoundedPool(
                items: targetIDs,
                maxConcurrency: concurrency,
                onStart: onUpdate,
                onStep: onUpdate
            ) { [weak self] sid in
                guard let self else { return false }
                return await self.executeSingleShotForPool(shotID: sid, channel: channel, gateway: gateway, session: session)
            }
            let doneCount = poolResult.done
            let failedCount = poolResult.failed

            if !Task.isCancelled {
                if failedCount == 0 {
                    self.lastNotice = "并发拍摄完成（\(doneCount)/\(total) 镜全部出片），可前往「成片」合成 \(self.project.resolution.shortLabel) MP4。"
                    Haptics.success()
                } else {
                    self.lastNotice = "并发拍摄结束：成功 \(doneCount)/\(total) 镜，失败 \(failedCount) 镜（可点「重试失败镜头」一键补拍）。"
                    Haptics.warning()
                }
            }
        }
    }

    /// 1-tap flagship production flow: detailed >=60s script -> parallel portrait lock -> 3-way parallel shoot -> auto export MP4.
    func runOneTapFullProduction(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        resolution: WuMindDramaResolution,
        aspectRatio: WuMindDramaAspectRatio,
        using chatStore: WuMindStore
    ) {
        guard !isRunningFullPipeline, !isGeneratingStoryboard, !isBatchShooting, permitsBatch(count: 2) else { return }
        let cleanPremise = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        let seed = cleanPremise.isEmpty ? project.premise : cleanPremise
        guard !seed.isEmpty else {
            lastError = "请先输入一句话短剧创意。"
            return
        }
        fullPipelineTask?.cancel()
        isRunningFullPipeline = true
        lastError = nil
        lastNotice = nil
        project.resolution = resolution
        project.aspectRatio = aspectRatio

        let channel = chatStore.channel, session = chatStore.managedSessionID, gateway = chatStore.gatewayBaseURL
        fullPipelineTask = Task { @MainActor [weak self] in
            defer { self?.isRunningFullPipeline = false }
            guard let self else { return }
            self.lastStoryboardSucceeded = false
            self.generateStoryboard(
                premise: seed,
                genre: genre,
                targetDurationSeconds: targetDurationSeconds,
                using: chatStore
            )
            if let sbTask = self.storyboardTask {
                await sbTask.value
            }
            guard !Task.isCancelled, self.lastStoryboardSucceeded, !self.project.shots.isEmpty else { return }
            self.project.resolution = resolution
            self.project.aspectRatio = aspectRatio
            self.persistProject()

            guard channel == chatStore.channel, session == chatStore.managedSessionID, gateway == chatStore.gatewayBaseURL else {
                self.lastError = "通道或账号已变更，脚本已保留，请重新确认拍摄。"
                return
            }
            self.shootAllUnrenderedShots()
            if let bTask = self.batchShootTask {
                await bTask.value
            }
            guard !Task.isCancelled, WuMindShortDramaEngine.renderedShotCount(for: self.project) > 0 else { return }
            guard self.project.shots.allSatisfy({ $0.isRendered && !$0.hasPendingVideo }) else {
                self.lastNotice = "部分镜头未完成，已暂停自动导出。可在成片页手动导出粗剪。"
                return
            }
            self.exportRoughCutMP4()
            if let eTask = self.exportTask {
                await eTask.value
            }
        }
    }

    func loadSampleDrama() {
        loadSampleTemplate(.rainStationSuspense)
    }

    func loadSampleTemplate(_ template: SampleDramaTemplate) {
        cancelActiveTask()
        exportedMP4URL = nil
        lastError = nil
        let engine = preferredConfiguredEngine()
        switch template {
        case .rainStationSuspense:
            project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: engine)
        case .boardroomTwist:
            let su = WuMindDramaCharacter(
                name: "苏晚",
                roleSummary: "法务总监",
                appearanceTag: "29岁中国女性，冷白皮干练短发，身穿米白色修身西装套装内搭黑色丝质衬衫，戴细框金丝眼镜，气场沉静锐利",
                voicePreset: .brightFemale
            )
            let gu = WuMindDramaCharacter(
                name: "顾沉",
                roleSummary: "集团副总",
                appearanceTag: "35岁中国男性，深邃眉眼背头造型，身穿炭黑色双排扣定制西装与酒红领带，神情傲慢微沉",
                voicePreset: .deepMale
            )
            project = WuMindShortDramaProject(
                title: "顶层会议室的匿名录音",
                premise: "董事会上副总准备甩锅法务总监，她却当众放出三分钟前录下的加密通话。",
                genre: .urban,
                targetDurationSeconds: 36,
                visualStyleAnchor: WuMindShortDramaEngine.defaultVisualStyleAnchor(for: .urban),
                autoLockCharacterPortraits: true,
                audioMode: .smartAuto,
                characters: [su, gu],
                shots: [
                    WuMindDramaShot(
                        title: "第1镜·公开问责",
                        cameraFraming: .wide,
                        cameraMovement: "低机位缓推",
                        visualPrompt: "9:16 竖屏现代奢华顶层落地窗会议室，冷白顶光下炭黑西装男子拍桌指责，城市高楼背景虚化",
                        dialogue: "苏总监，这份亏空合同签的可是你的名字。",
                        characterID: gu.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第2镜·冷静迎击",
                        cameraFraming: .closeUp,
                        cameraMovement: "稳步推近",
                        visualPrompt: "9:16 竖屏电影级近景，米白西装女子淡定摘下眼镜放在会议桌上，嘴角微扬直视镜头",
                        dialogue: "顾总急什么，真正的签字人还没进门呢。",
                        characterID: su.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第3镜·投屏反转",
                        cameraFraming: .medium,
                        cameraMovement: "快切横移",
                        visualPrompt: "9:16 竖屏会议室大屏骤然亮起音频波形图，众人惊讶抬头，女子轻点平板播放键",
                        dialogue: "听听这段录音，是谁凌晨两点改了审批权限？",
                        characterID: su.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第4镜·局势逆转",
                        cameraFraming: .closeUp,
                        cameraMovement: "微晃手持",
                        visualPrompt: "9:16 竖屏特写，炭黑西装男子瞳孔骤缩冷汗微渗，背景玻璃窗映出刺眼日光",
                        dialogue: "你……你什么时候把我私人电话录音的？",
                        characterID: gu.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第5镜·绝杀底牌",
                        cameraFraming: .medium,
                        cameraMovement: "环绕慢推",
                        visualPrompt: "9:16 竖屏电影光影，女子起身合上文件夹环视全场，身后落地窗光线洒出轮廓光",
                        dialogue: "就在你让我背锅的前五分钟，审计已经到了楼下。",
                        characterID: su.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第6镜·电梯尾钩",
                        cameraFraming: .extremeCloseUp,
                        cameraMovement: "急推定格",
                        visualPrompt: "9:16 竖屏高对比特写，电梯门缓缓打开映出数名西装审计员身影，女子手机亮起『董事会密件』",
                        dialogue: "顾总，真正的好戏，现在才刚开始。",
                        characterID: su.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                ]
            )
        case .timeLoopDuty:
            let qiao = WuMindDramaCharacter(
                name: "乔夏",
                roleSummary: "光学校准师",
                appearanceTag: "26岁中国女性，短卷发琥珀色瞳孔，身穿浅灰工装冲锋衣配橙色反光胸牌，手腕戴复古银表",
                voicePreset: .warmFemale
            )
            let lu = WuMindDramaCharacter(
                name: "陆行",
                roleSummary: "观测站站长",
                appearanceTag: "34岁中国男性，瘦削清晰侧脸戴黑框眼镜，身穿深藏青科研棉服内搭白色圆领T恤，神色疲惫克制",
                voicePreset: .steadyMale
            )
            project = WuMindShortDramaProject(
                title: "第 7 次日落校准",
                premise: "高原观测站连续七天停在日落前十分钟，光学师发现只有自己的旧银表还在往前走。",
                genre: .scifi,
                targetDurationSeconds: 36,
                visualStyleAnchor: WuMindShortDramaEngine.defaultVisualStyleAnchor(for: .scifi),
                autoLockCharacterPortraits: true,
                audioMode: .smartAuto,
                characters: [qiao, lu],
                shots: [
                    WuMindDramaShot(
                        title: "第1镜·静止晚霞",
                        cameraFraming: .wide,
                        cameraMovement: "航拍慢推",
                        visualPrompt: "9:16 竖屏高原天文台宏大远景，漫天赤金云层像静止油画般凝固，女子抬头望天",
                        dialogue: "站长，天空已经第七次卡在六点五十分了。",
                        characterID: qiao.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第2镜·腕表异常",
                        cameraFraming: .extremeCloseUp,
                        cameraMovement: "推焦微距",
                        visualPrompt: "9:16 竖屏特写，女子手腕复古银表秒针逆着晚霞微光清晰走动，表盘反射金红云色",
                        dialogue: "所有电子钟都停了，只有这块表多走了七分钟。",
                        characterID: qiao.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第3镜·站长隐瞒",
                        cameraFraming: .closeUp,
                        cameraMovement: "缓慢推镜",
                        visualPrompt: "9:16 竖屏观测室内冷暖交错，深藏青棉服男子推了推眼镜，神色凝重低头看向终端屏",
                        dialogue: "别碰主镜校准键，上次有人按下去就再没回来。",
                        characterID: lu.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第4镜·残缺日志",
                        cameraFraming: .medium,
                        cameraMovement: "手持跟拍",
                        visualPrompt: "9:16 竖屏昏暗控制台前，女子翻出泛黄实验日志，屏幕上闪烁『LOOP-06 SUCCESS』",
                        dialogue: "可这行字写着，第六次成功离开的人是我自己。",
                        characterID: qiao.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第5镜·窗外异象",
                        cameraFraming: .medium,
                        cameraMovement: "快速摇镜",
                        visualPrompt: "9:16 竖屏落地观测窗外金红夕阳瞬间出现细微像素裂纹，一道蓝白光束从地平线升起",
                        dialogue: "来不及了，天幕边界要崩塌了，必须现在校准！",
                        characterID: lu.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                    WuMindDramaShot(
                        title: "第6镜·倒计时按下",
                        cameraFraming: .closeUp,
                        cameraMovement: "急推定格",
                        visualPrompt: "9:16 竖屏电影感尾镜，女子眼神决绝将银表贴上控制台光感区，暖白光瞬间吞没屏幕",
                        dialogue: "如果是第7次，这一次换我带大家天黑。",
                        characterID: qiao.id,
                        durationSeconds: 6.0,
                        preferredEngine: engine
                    ),
                ]
            )
        }
        lastNotice = "已载入示例模板《\(project.title)》（共 \(project.shots.count) 镜），可直接编辑、试剪或单镜重拍。"
        persistProject()
    }

    func importScript(
        rawText: String,
        titleHint: String = "",
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        mode: WuMindScriptImportMode = .strictOriginal,
        using chatStore: WuMindStore
    ) {
        let cleanRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRaw.isEmpty else {
            lastError = "请先粘贴脚本正文，或导入 .txt / .md 文件。"
            return
        }
        let cleanTitleHint = titleHint.trimmingCharacters(in: .whitespacesAndNewlines)

        storyboardTask?.cancel()
        lastStoryboardSucceeded = false
        lastError = nil
        lastNotice = nil
        lastPrePolishSnapshotID = nil
        lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
        exportedMP4URL = nil
        isGeneratingStoryboard = true
        let modelLabel = effectiveScriptModelDisplayName(using: chatStore)
        storyboardStatus = mode == .strictOriginal
            ? "正在用 \(modelLabel) 严格按原脚本拆解分镜（不改台词、不凑时长）…"
            : "正在用 \(modelLabel) 拆解并按 \(targetDurationSeconds) 秒同场扩充…"
        beginBackgroundProtection(name: "WuMindShortDramaImportScript")

        let preferredEngine = preferredConfiguredEngine()
        let prevProject = project
        let targetAspect = prevProject.aspectRatio
        let targetResolution = prevProject.resolution
        let targetDefaultModel = prevProject.defaultManagedModelID
        let targetAudioMode = prevProject.audioMode
        let draftBudget = WuMindDraftBudget(current: project, reuseBlank: true)
        storyboardTask = Task { @MainActor [weak self] in
            defer {
                self?.isGeneratingStoryboard = false
                self?.storyboardStatus = ""
                self?.endBackgroundProtection()
            }
            do {
                let sys = WuMindShortDramaEngine.scriptImportSystemPrompt(
                    rawScript: cleanRaw,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    aspectRatio: targetAspect,
                    allowedVideoDurations: self?.activeModelAllowedDurations() ?? [5, 6, 8, 10],
                    mode: mode
                )
                let userMsg = AIProviderMessage(
                    role: .user,
                    text: "请忠实拆解以下现有脚本（保留原角色名、原台词与动作先后顺序，严禁时间倒流或镜头重叠）\(cleanTitleHint.isEmpty ? "" : "\n剧名提示：\(cleanTitleHint)")：\n\(String(cleanRaw.prefix(10_000)))"
                )
                guard let parsed = try await self?.runStructuredScriptChat(
                    messages: [userMsg],
                    systemPrompt: sys,
                    premise: String(cleanRaw.prefix(300)),
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    defaultEngine: preferredEngine,
                    allowContinuationExpansion: mode == .expandToDuration,
                    draft: draftBudget,
                    using: chatStore
                ) else {
                    self?.lastError = "导入脚本拆解格式异常，已保留当前项目，请重试或精简脚本后导入。"
                    Haptics.warning()
                    return
                }
                try Task.checkCancellation()
                guard let self else { return }
                if !self.project.shots.isEmpty {
                    Self.upsertEpisode(self.project, into: &self.episodes)
                }
                var hydrated = parsed
                if !cleanTitleHint.isEmpty {
                    hydrated.title = cleanTitleHint
                    hydrated.seriesTitle = cleanTitleHint
                }
                hydrated.sourceScriptText = cleanRaw
                hydrated.resolution = targetResolution
                hydrated.aspectRatio = targetAspect
                hydrated.defaultManagedModelID = targetDefaultModel
                hydrated.audioMode = targetAudioMode
                hydrated.budgetCapYuan = prevProject.budgetCapYuan
                self.project = hydrated
                self.resetThumbnailQueue()
                self.shotErrorByID.removeAll()
                self.exportedMP4URL = nil
                self.lastExportSummary = nil
                self.lastStoryboardSucceeded = true
                self.persistProject()
                let title = WuMindShortDramaEngine.sanitizedProjectTitle(hydrated.title)
                let continuityIssues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: hydrated)
                let issueSuffix = continuityIssues.isEmpty
                    ? ""
                    : "；检测到 \(continuityIssues.count) 处相邻镜重叠/时序风险，可点「一键 修复重镜/时序」"
                self.lastNotice = "已用 \(modelLabel) 导入脚本《\(title)》（\(mode.shortLabel)），共拆解 \(hydrated.shots.count) 镜\(issueSuffix)。"
                Haptics.success()
            } catch is CancellationError {
                self?.lastStoryboardSucceeded = false
            } catch {
                guard let self else { return }
                self.lastStoryboardSucceeded = false
                let errText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.lastError = "导入脚本失败（\(errText)），已保留当前项目，请检查网络或切换模型后重试。"
                Haptics.warning()
            }
        }
    }

    func oneTapRepairContinuityAndOverlap(using chatStore: WuMindStore) {
        guard !isRepairingContinuity else { return }
        let issues = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: project)
        guard !issues.isEmpty else {
            lastNotice = "当前相邻分镜未检测到重叠或时序倒置问题。"
            Haptics.success()
            return
        }
        saveProjectSnapshot(label: "修复时序重叠前备份")
        let backupID = project.snapshots.first?.id
        let snapshot = project
        let overrideModel = resolvedScriptModelID(using: chatStore)
        let modelLabel = effectiveScriptModelDisplayName(using: chatStore)
        let prompt = WuMindShortDramaEngine.continuityOverlapRepairPrompt(for: snapshot, issues: issues)

        isRepairingContinuity = true
        lastError = nil
        lastNotice = "正在用 \(modelLabel) 修复 \(issues.count) 处相邻镜重叠/时序倒置…"
        Task { @MainActor [weak self] in
            defer { self?.isRepairingContinuity = false }
            guard let self else { return }
            do {
                let res = try await self.runDramaChat(chatStore,
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: "你是严谨的影视连戏监督，只修复存在时序倒置或重叠的问题分镜，严格只返回合法 JSON。",
                    deepThinking: false,
                    overrideModelID: overrideModel,
                    includeWarningsInAnswer: false
                )
                guard self.project.id == snapshot.id else { return }
                let repairs = WuMindShortDramaEngine.parseContinuityRepairList(from: res.answer)
                var fixedCount = 0
                for item in repairs {
                    guard let idx = self.project.shots.firstIndex(where: { $0.id == item.id }),
                          !self.project.shots[idx].isLocked else { continue }
                    if let action = item.actionBeat {
                        self.project.shots[idx].actionBeat = action
                    }
                    if let visual = item.visualPrompt {
                        self.project.shots[idx].visualPrompt = visual
                    }
                    if let dial = item.dialogue {
                        self.project.shots[idx].updateSpokenLine(dial)
                    }
                    fixedCount += 1
                }
                if fixedCount > 0 {
                    self.project.updatedAt = Date()
                    self.lastPrePolishSnapshotID = backupID
                    self.persistProject()
                    let remaining = WuMindShortDramaEngine.auditStoryboardContinuityAndOverlap(for: self.project).count
                    let remHint = remaining == 0 ? "已全部消除重叠与倒置" : "剩余 \(remaining) 处建议人工复核"
                    self.lastNotice = "已用 \(modelLabel) 修复 \(fixedCount) 镜（\(remHint)，可点「撤销扩写」一键还原）。"
                    Haptics.success()
                } else {
                    self.lastError = "时序修复返回格式异常，已保留原剧本，请重试或切换编剧模型。"
                    Haptics.warning()
                }
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                self.lastError = "修复重镜/时序失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    func generateStoryboard(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        using chatStore: WuMindStore
    ) {
        let cleanPremise = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPremise.isEmpty else {
            lastError = "请先在上方输入新的故事创意，例如：暴雨夜值班室收到明天的告警短信。"
            return
        }

        storyboardTask?.cancel()
        lastStoryboardSucceeded = false
        lastError = nil
        lastNotice = nil
        exportedMP4URL = nil
        isGeneratingStoryboard = true
        storyboardStatus = "正在用 Yong 编排 \(targetDurationSeconds) 秒 \(project.aspectRatio.shortLabel) 新剧分镜与角色表…"
        beginBackgroundProtection(name: "WuMindShortDramaStoryboard")

        let preferredEngine = preferredConfiguredEngine()
        let prevProject = project
        let targetAspect = prevProject.aspectRatio
        let targetResolution = prevProject.resolution
        let targetDefaultModel = prevProject.defaultManagedModelID
        let targetAudioMode = prevProject.audioMode
        let draftBudget = WuMindDraftBudget(current: project, reuseBlank: true)
        storyboardTask = Task { @MainActor [weak self] in
            defer {
                self?.isGeneratingStoryboard = false
                self?.storyboardStatus = ""
                self?.endBackgroundProtection()
            }
            do {
                let sys = WuMindShortDramaEngine.storyboardSystemPrompt(
                    premise: cleanPremise,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    aspectRatio: targetAspect,
                    allowedVideoDurations: self?.activeModelAllowedDurations() ?? [5, 6, 8, 10]
                )
                let userMsg = AIProviderMessage(
                    role: .user,
                    text: "短剧创意：\(cleanPremise)\n目标时长：\(targetDurationSeconds) 秒\n题材风格：\(genre.rawValue)"
                )
                guard let parsed = try await self?.runStructuredScriptChat(
                    messages: [userMsg],
                    systemPrompt: sys,
                    premise: cleanPremise,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    defaultEngine: preferredEngine,
                    draft: draftBudget,
                    using: chatStore
                ) else {
                    self?.lastError = "编剧返回格式异常，已保留当前剧集与创意输入，请重试。"
                    Haptics.warning()
                    return
                }
                try Task.checkCancellation()
                guard let self else { return }
                // Archive previous non-empty project so generating a new script NEVER destroys the old drama!
                if !self.project.shots.isEmpty {
                    Self.upsertEpisode(self.project, into: &self.episodes)
                }
                var hydrated = parsed
                hydrated.resolution = targetResolution
                hydrated.aspectRatio = targetAspect
                hydrated.defaultManagedModelID = targetDefaultModel
                hydrated.audioMode = targetAudioMode
                hydrated.budgetCapYuan = prevProject.budgetCapYuan
                self.project = hydrated
                self.resetThumbnailQueue()
                self.shotErrorByID.removeAll()
                self.exportedMP4URL = nil
                self.lastExportSummary = nil
                self.lastStoryboardSucceeded = true
                self.persistProject()
                let title = WuMindShortDramaEngine.sanitizedProjectTitle(hydrated.title)
                self.lastNotice = "已用 撰写新剧《\(title)》共 \(hydrated.shots.count) 镜详细脚本（上个剧集已保留在顶部剧集菜单）。"
                Haptics.success()
            } catch is CancellationError {
                self?.lastStoryboardSucceeded = false
            } catch {
                guard let self else { return }
                self.lastStoryboardSucceeded = false
                let errText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.lastError = "编剧调用失败（\(errText)），已保留当前剧集与创意输入，请检查网络或切换模型后重试。"
                Haptics.warning()
            }
        }
    }

    // MARK: - Multi-Episode Series Management

    /// All episodes belonging to the active series, sorted strictly by episodeNumber.
    var currentSeriesEpisodes: [WuMindShortDramaProject] {
        var bucket = episodes.filter { $0.seriesID == project.seriesID }
        if !bucket.contains(where: { $0.id == project.id }) {
            bucket.append(project)
        } else if let idx = bucket.firstIndex(where: { $0.id == project.id }) {
            bucket[idx] = project
        }
        return bucket.sorted { lhs, rhs in
            if lhs.episodeNumber != rhs.episodeNumber { return lhs.episodeNumber < rhs.episodeNumber }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// All saved series grouped by seriesID so the header menu can switch between both episodes and different dramas.
    var allSeriesSummaries: [(seriesID: UUID, title: String, episodes: [WuMindShortDramaProject])] {
        var all = episodes
        Self.upsertEpisode(project, into: &all)
        let grouped = Dictionary(grouping: all, by: { $0.seriesID })
        return grouped.map { sid, eps in
            let sorted = eps.sorted { lhs, rhs in
                if lhs.episodeNumber != rhs.episodeNumber { return lhs.episodeNumber < rhs.episodeNumber }
                return lhs.createdAt < rhs.createdAt
            }
            let rawTitle = sorted.first?.seriesTitle ?? sorted.first?.title ?? "未命名短剧"
            return (seriesID: sid, title: WuMindShortDramaEngine.sanitizedProjectTitle(rawTitle), episodes: sorted)
        }
        .sorted { lhs, rhs in
            let lDate = lhs.episodes.map(\.updatedAt).max() ?? .distantPast
            let rDate = rhs.episodes.map(\.updatedAt).max() ?? .distantPast
            return lDate > rDate
        }
    }

    func switchEpisode(to episodeID: UUID) {
        guard episodeID != project.id,
              let target = episodes.first(where: { $0.id == episodeID }) else {
            return
        }
        cancelActiveTask()
        // Save current state into episodes array before switching.
        Self.upsertEpisode(project, into: &episodes)
        project = target
        exportedMP4URL = nil
        lastExportSummary = nil
        lastPrePolishSnapshotID = nil
        lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
        resetThumbnailQueue()
        shotErrorByID.removeAll()
        lastError = nil
        let authorized = Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
        if let savedVariants = Self.loadSavedPublishVariants(projectID: target.id),
           savedVariants.count == WuMindPublishPlatform.allCases.count {
            publishVariants = savedVariants
        } else {
            publishVariants = WuMindMultiPlatformPublishEngine.buildVariants(
                from: target,
                douyinAccountName: douyinAccountName,
                douyinAuthorized: authorized
            )
        }
        persistProject()
        let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(target.seriesTitle)
        lastNotice = "已切换至《\(seriesName)》第 \(target.episodeNumber) 集"
        Haptics.select()
    }

    func generateNextEpisode(
        directionHint: String,
        targetDurationSeconds: Int,
        using chatStore: WuMindStore
    ) {
        let prev = currentSeriesEpisodes.last ?? project
        let nextEpNum = prev.episodeNumber + 1
        let cleanDirection = directionHint.trimmingCharacters(in: .whitespacesAndNewlines)

        storyboardTask?.cancel()
        lastError = nil
        lastNotice = nil
        exportedMP4URL = nil
        isGeneratingStoryboard = true
        storyboardStatus = "正在承接第 \(prev.episodeNumber) 集续写第 \(nextEpNum) 集分镜…"
        beginBackgroundProtection(name: "WuMindShortDramaNextEpisode")

        let preferredEngine = preferredConfiguredEngine()
        let prevSnapshot = prev
        let prevSummary = prev.episodeSynopsis.isEmpty ? prev.premise : prev.episodeSynopsis
        let fallbackPremise = cleanDirection.isEmpty
            ? "紧接《\(WuMindShortDramaEngine.sanitizedProjectTitle(prev.title))》结尾悬念，展开第 \(nextEpNum) 集冲突与反转"
            : cleanDirection

        let draftBudget = WuMindDraftBudget(current: project, reuseBlank: false)
        storyboardTask = Task { @MainActor [weak self] in
            defer {
                self?.isGeneratingStoryboard = false
                self?.storyboardStatus = ""
                self?.endBackgroundProtection()
            }
            do {
                let sys = WuMindShortDramaEngine.nextEpisodeSystemPrompt(
                    previousEpisode: prevSnapshot,
                    nextEpisodeNumber: nextEpNum,
                    directionHint: cleanDirection,
                    targetDurationSeconds: targetDurationSeconds,
                    aspectRatio: prevSnapshot.aspectRatio,
                    allowedVideoDurations: self?.activeModelAllowedDurations() ?? [5, 6, 8, 10]
                )
                let userPrompt = cleanDirection.isEmpty
                    ? "请严格承接第 \(prevSnapshot.episodeNumber) 集结尾悬念，续写第 \(nextEpNum) 集完整分镜（约 \(targetDurationSeconds) 秒）。"
                    : "本集指定走向：\(cleanDirection)\n目标时长：约 \(targetDurationSeconds) 秒，请承接上集结尾悬念续写第 \(nextEpNum) 集。"
                guard let parsed = try await self?.runStructuredScriptChat(
                    messages: [AIProviderMessage(role: .user, text: userPrompt)],
                    systemPrompt: sys,
                    premise: fallbackPremise,
                    genre: prevSnapshot.genre,
                    targetDurationSeconds: targetDurationSeconds,
                    defaultEngine: preferredEngine,
                    draft: draftBudget,
                    using: chatStore
                ) else {
                    self?.lastError = "第 \(nextEpNum) 集 续写返回格式异常，已保留当前剧集，请重试。"
                    Haptics.warning()
                    return
                }
                try Task.checkCancellation()
                guard let self else { return }
                let hydrated = Self.applySeriesContinuity(
                    to: parsed,
                    from: prevSnapshot,
                    nextEpisodeNumber: nextEpNum,
                    previousSummary: prevSummary
                )
                Self.upsertEpisode(self.project, into: &self.episodes)
                self.project = hydrated
                self.resetThumbnailQueue()
                self.shotErrorByID.removeAll()
                self.exportedMP4URL = nil
                self.lastExportSummary = nil
                self.persistProject()
                let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(hydrated.seriesTitle)
                self.lastNotice = "已续写《\(seriesName)》第 \(nextEpNum) 集（沿用已锁角色定妆与画风，共 \(hydrated.shots.count) 镜）。"
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self else { return }
                let errText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.lastError = "第 \(nextEpNum) 集 续写失败（\(errText)），已保留当前剧集，请检查网络或切换模型后重试。"
                Haptics.warning()
            }
        }
    }

    func createBlankNextEpisode() {
        cancelActiveTask()
        let prev = currentSeriesEpisodes.last ?? project
        let nextEpNum = prev.episodeNumber + 1
        let prevSummary = prev.episodeSynopsis.isEmpty ? prev.premise : prev.episodeSynopsis
        let carriedChars = prev.characters.map { c in
            WuMindDramaCharacter(
                name: c.name,
                roleSummary: c.roleSummary,
                appearanceTag: c.appearanceTag,
                voicePreset: c.voicePreset,
                referenceImageBase64: c.referenceImageBase64
            )
        }
        let next = WuMindShortDramaProject(
            seriesID: prev.seriesID,
            seriesTitle: prev.seriesTitle,
            episodeNumber: nextEpNum,
            previousEpisodeSummary: prevSummary,
            title: "第 \(nextEpNum) 集",
            premise: "",
            genre: prev.genre,
            targetDurationSeconds: prev.targetDurationSeconds,
            resolution: prev.resolution,
            aspectRatio: prev.aspectRatio,
            visualStyleAnchor: prev.visualStyleAnchor,
            autoLockCharacterPortraits: prev.autoLockCharacterPortraits,
            audioMode: prev.audioMode,
            defaultManagedModelID: prev.defaultManagedModelID,
            transitionStyle: prev.transitionStyle,
            subtitleStyle: prev.subtitleStyle,
            characters: carriedChars,
            shots: [],
            globalSubtitlesEnabled: prev.globalSubtitlesEnabled,
            globalVoiceoverEnabled: prev.globalVoiceoverEnabled
        )
        Self.upsertEpisode(project, into: &episodes)
        project = next
        exportedMP4URL = nil
        lastExportSummary = nil
        resetThumbnailQueue()
        shotErrorByID.removeAll()
        lastError = nil
        persistProject()
        let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(next.seriesTitle)
        lastNotice = "已创建《\(seriesName)》第 \(nextEpNum) 集空白续集（已继承 \(carriedChars.count) 位角色定妆与画风）。"
        Haptics.success()
    }

    func deleteEpisode(episodeID: UUID) {
        let seriesList = currentSeriesEpisodes
        let allList: [WuMindShortDramaProject] = {
            var bucket = episodes
            if !bucket.contains(where: { $0.id == project.id }) {
                bucket.append(project)
            }
            return bucket
        }()
        guard let target = allList.first(where: { $0.id == episodeID }) else {
            return
        }
        guard !target.shots.contains(where: \.hasPendingVideo) else {
            lastError = "本集仍有待确认任务，请先查询。"
            return
        }
        if project.id == episodeID {
            cancelActiveTask()
        }
        episodes.removeAll { $0.id == episodeID }
        let mediaDir = Self.projectMediaDir(projectID: target.id, create: false)
        try? FileManager.default.removeItem(at: mediaDir)
        if project.id == episodeID {
            let remainingInSeries = seriesList.filter { $0.id != episodeID }
            let remainingAll = allList.filter { $0.id != episodeID }
            if let fallback = remainingInSeries.last(where: { $0.episodeNumber < target.episodeNumber })
                ?? remainingInSeries.first
                ?? remainingAll.max(by: { $0.updatedAt < $1.updatedAt }) {
                project = fallback
            } else {
                let blank = WuMindShortDramaProject(
                    title: "未命名新剧",
                    premise: "",
                    genre: .suspense,
                    targetDurationSeconds: 60,
                    resolution: project.resolution,
                    aspectRatio: project.aspectRatio,
                    defaultManagedModelID: project.defaultManagedModelID,
                    characters: [],
                    shots: []
                )
                project = blank
                episodes = [blank]
            }
            exportedMP4URL = nil
            lastExportSummary = nil
            lastPrePolishSnapshotID = nil
            lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
            resetThumbnailQueue()
            shotErrorByID.removeAll()
        }
        persistProject()
        lastNotice = "已删除《\(WuMindShortDramaEngine.sanitizedProjectTitle(target.title))》（第 \(target.episodeNumber) 集）。"
        Haptics.tap()
    }

    func deleteSeries(seriesID: UUID) {
        var allList = episodes
        if !allList.contains(where: { $0.id == project.id }) {
            allList.append(project)
        }
        let targets = allList.filter { $0.seriesID == seriesID }
        guard !targets.isEmpty else { return }
        guard !targets.contains(where: { $0.shots.contains(where: \.hasPendingVideo) }) else {
            lastError = "本系列仍有待确认任务，请先查询。"
            return
        }
        let seriesName = WuMindShortDramaEngine.sanitizedProjectTitle(targets.first?.seriesTitle ?? targets.first?.title ?? "未命名短剧")
        if project.seriesID == seriesID {
            cancelActiveTask()
        }
        for ep in targets {
            let mediaDir = Self.projectMediaDir(projectID: ep.id, create: false)
            try? FileManager.default.removeItem(at: mediaDir)
        }
        episodes.removeAll { $0.seriesID == seriesID }
        if project.seriesID == seriesID {
            if let fallback = episodes.max(by: { $0.updatedAt < $1.updatedAt }) {
                project = fallback
            } else {
                let blank = WuMindShortDramaProject(
                    title: "未命名新剧",
                    premise: "",
                    genre: .suspense,
                    targetDurationSeconds: 60,
                    resolution: project.resolution,
                    aspectRatio: project.aspectRatio,
                    defaultManagedModelID: project.defaultManagedModelID,
                    characters: [],
                    shots: []
                )
                project = blank
                episodes = [blank]
            }
            exportedMP4URL = nil
            lastExportSummary = nil
            lastPrePolishSnapshotID = nil
            lastPreSmartCutSnapshotID = nil
        reportedLocalQATakeIDs.removeAll()
            resetThumbnailQueue()
            shotErrorByID.removeAll()
        }
        persistProject()
        lastNotice = "已删除整部剧《\(seriesName)》（共 \(targets.count) 集）。"
        Haptics.tap()
    }

    func startNewSeries(title: String = "未命名新剧") {
        createBlankProject(title: title)
    }

    private static func applySeriesContinuity(
        to draft: WuMindShortDramaProject,
        from prev: WuMindShortDramaProject,
        nextEpisodeNumber: Int,
        previousSummary: String
    ) -> WuMindShortDramaProject {
        var next = draft
        next.seriesID = prev.seriesID
        next.seriesTitle = prev.seriesTitle
        next.episodeNumber = nextEpisodeNumber
        next.previousEpisodeSummary = previousSummary
        if !prev.visualStyleAnchor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            next.visualStyleAnchor = prev.visualStyleAnchor
        }
        next.resolution = prev.resolution
        next.aspectRatio = prev.aspectRatio
        next.defaultManagedModelID = prev.defaultManagedModelID
        next.audioMode = prev.audioMode
        next.autoLockCharacterPortraits = prev.autoLockCharacterPortraits
        next.transitionStyle = prev.transitionStyle
        next.subtitleStyle = prev.subtitleStyle
        next.globalSubtitlesEnabled = prev.globalSubtitlesEnabled
        next.globalVoiceoverEnabled = prev.globalVoiceoverEnabled
        next.postGradePreset = prev.postGradePreset
        next.storyBible = prev.storyBible
        let trimmedPrevSum = previousSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrevSum.isEmpty && !next.storyBible.episodeSummaries.contains(trimmedPrevSum) {
            next.storyBible.episodeSummaries.append("第\(prev.episodeNumber)集：\(trimmedPrevSum)")
        }
        if !prev.sceneLibrary.isEmpty {
            for asset in prev.sceneLibrary {
                let key = asset.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let existingIdx = next.sceneLibrary.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }) {
                    if next.sceneLibrary[existingIdx].anchorImageBase64?.isEmpty != false {
                        next.sceneLibrary[existingIdx].anchorImageBase64 = asset.anchorImageBase64
                    }
                    if next.sceneLibrary[existingIdx].stageMap == nil {
                        next.sceneLibrary[existingIdx].stageMap = asset.stageMap
                    }
                    if next.sceneLibrary[existingIdx].keyProps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        next.sceneLibrary[existingIdx].keyProps = asset.keyProps
                    }
                } else {
                    next.sceneLibrary.append(asset)
                }
            }
        }

        let normalize: (String) -> String = { raw in
            raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        for idx in next.characters.indices {
            let targetName = normalize(next.characters[idx].name)
            guard !targetName.isEmpty,
                  let matchedPrev = prev.characters.first(where: { normalize($0.name) == targetName }) else {
                continue
            }
            if let locked = matchedPrev.referenceImageBase64, !locked.isEmpty {
                next.characters[idx].referenceImageBase64 = locked
            }
            if let side = matchedPrev.sideProfileImageBase64, !side.isEmpty {
                next.characters[idx].sideProfileImageBase64 = side
            }
            if let full = matchedPrev.fullBodyImageBase64, !full.isEmpty {
                next.characters[idx].fullBodyImageBase64 = full
            }
            if !matchedPrev.actorKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                next.characters[idx].actorKey = matchedPrev.actorKey
            }
            if matchedPrev.wardrobeTag.count > next.characters[idx].wardrobeTag.count {
                next.characters[idx].wardrobeTag = matchedPrev.wardrobeTag
            }
            if matchedPrev.expressionNotes.count > next.characters[idx].expressionNotes.count {
                next.characters[idx].expressionNotes = matchedPrev.expressionNotes
            }
            next.characters[idx].voicePreset = matchedPrev.voicePreset
            if matchedPrev.appearanceTag.count > next.characters[idx].appearanceTag.count {
                next.characters[idx].appearanceTag = matchedPrev.appearanceTag
            }
        }
        return next
    }

    private static func upsertEpisode(_ episode: WuMindShortDramaProject, into list: inout [WuMindShortDramaProject]) {
        if let idx = list.firstIndex(where: { $0.id == episode.id }) {
            list[idx] = episode
        } else {
            list.append(episode)
        }
        list.sort { lhs, rhs in
            if lhs.seriesID != rhs.seriesID { return lhs.seriesID.uuidString < rhs.seriesID.uuidString }
            if lhs.episodeNumber != rhs.episodeNumber { return lhs.episodeNumber < rhs.episodeNumber }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// Generates or selectively reshoots ONLY the specified shot while keeping all previous takes & the rest of the timeline untouched.
    /// Timeline duration (`shot.durationSeconds`) is strictly separated from upstream model generation duration (`genPlan.generationDurationSeconds`).
    func shootOrReshootSingleShot(
        shotID: UUID,
        engine: WuMindDramaVideoEngine,
        preferredManagedModelID: String? = nil,
        reshootInstruction: String,
        keepDialogueAndVoice: Bool,
        updatedDialogue: String?,
        bypassReferenceImages: Bool = false
    ) {
        guard shotRunTokens[shotID] == nil, shotTasksByID[shotID] == nil, takeBatches[shotID] == nil else { return }
        shotErrorByID.removeValue(forKey: shotID)
        let t = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.shotTasksByID[shotID] = nil } }
            _ = await self.executeSingleShot(
                shotID: shotID,
                engine: engine,
                preferredManagedModelID: preferredManagedModelID,
                reshootInstruction: reshootInstruction,
                keepDialogueAndVoice: keepDialogueAndVoice,
                updatedDialogue: updatedDialogue,
                suppressGlobalError: false,
                bypassReferenceImages: bypassReferenceImages
            )
        }
        shotTasksByID[shotID] = t
        shotTask = t
    }

    /// Updates ONLY the audio track of an already-rendered shot (free — never regenerates video or spends video credits).
    @MainActor
    func restoreShotSound(shotID: UUID, original: Bool) {
        guard canReplaceShot(shotID), let index = project.shots.firstIndex(where: { $0.id == shotID }),
              let active = project.shots[index].activeTake,
              let takeIndex = project.shots[index].takes.firstIndex(where: { $0.id == active.id }) else { return }
        let name = original ? active.originalVideoFilename : active.previousSound?.filename
        let folder = Self.projectMediaDir(projectID: project.id, create: false)
        guard let name, FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) else {
            lastError = "这版声音对应的文件已不在本机。"
            return
        }
        var shot = project.shots[index]
        if original {
            shot.takes[takeIndex].replaceSound(filename: name, inputs: nil)
        } else {
            shot.takes[takeIndex].swapPreviousSound()
            // A user-selected older mix is authoritative until the next dialogue/voice edit.
            if shot.requiresSoundUpdate(in: project) {
                shot.takes[takeIndex].soundInputs = nil
            }
        }
        shot.voiceoverEnabled = true
        shot.preferredAudioMode = shot.takes[takeIndex].hasDubbedAudio ? .unifiedNeuralDubbing : .nativeOnly
        shot.qaReport = nil
        project.shots[index] = shot
        project.updatedAt = Date()
        persistProject()
        lastNotice = "已切换声音，画面不变，未发起新请求。"
    }

    func redubShotAudioOnly(shotID: UUID, cloud: Bool = false) {
        guard !cloud || (cloudAudioEnabled && WuMindStore.shared.channel == .managed && WuMindStore.shared.hasGatewayURL) else {
            lastError = "请先开启云端音频。"
            return
        }
        guard let shotIdx = project.shots.firstIndex(where: { $0.id == shotID }),
              let take = project.shots[shotIdx].activeTake else {
            lastError = "本镜尚未出片，请先生成画面后再更新声音。"
            return
        }
        let shot = project.shots[shotIdx]
        let projectID = project.id
        let dir = Self.projectMediaDir(projectID: projectID, create: false)
        guard canReplaceShot(shotID) else { return }
        let owner = activeOwnerID
        let requested = WuMindDramaSoundInputs(project: project, shot: shot, cloud: cloud)
        let dialogue = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        let shotBeats = shot.dialogueBeats
        let shotCharacters = project.characters
        let hasMultiBeats = shotBeats.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let voicePreset = project.character(for: shot)?.voicePreset ?? .narrator
        let rawCandidateName = take.originalVideoFilename
        let rawCandidateExists = rawCandidateName.map { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) } ?? false
        let currentFilename = take.videoFilename
        let currentURL = dir.appendingPathComponent(currentFilename)
        let rawURL = (rawCandidateExists ? rawCandidateName.map { dir.appendingPathComponent($0) } : nil) ?? currentURL

        guard FileManager.default.fileExists(atPath: rawURL.path) else {
            lastError = "未找到本镜视频文件，请重新出片后再试。"
            return
        }

        if take.hasDubbedAudio, requested == take.soundInputs, FileManager.default.fileExists(atPath: currentURL.path) {
            if shot.preferredAudioMode != .unifiedNeuralDubbing || !shot.voiceoverEnabled {
                var selected = shot
                selected.preferredAudioMode = .unifiedNeuralDubbing
                selected.voiceoverEnabled = true
                applyDraft(selected)
            }
            lastNotice = "当前配音与台词、音色一致，已保留现有音轨。"
            return
        }
        if take.previousSound?.inputs == requested {
            restoreShotSound(shotID: shotID, original: false)
            return
        }

        guard shotRunTokens[shotID] == nil, shotTasksByID[shotID] == nil, takeBatches[shotID] == nil else { return }
        shotErrorByID.removeValue(forKey: shotID)
        let runToken = UUID()
        shotRunTokens[shotID] = runToken
        activeShotProgressByID[shotID] = .init(stage: "正在更新本镜声音…", percent: 35, elapsedSeconds: 0)
        activeShotGenerationID = shotID
        activeShotProgress = activeShotProgressByID[shotID]
        beginBackgroundProtection(name: "WuMindShortDramaRedub")

        let emotionTone = shot.emotionTone
        let store = WuMindStore.shared
        let useManaged = cloud && store.channel == .managed && store.hasGatewayURL
        let gatewayBaseURL = store.gatewayBaseURL
        let takeID = take.id
        let takeNumber = take.takeNumber

        let t = Task { @MainActor [weak self] in
            defer {
                if let self, self.shotRunTokens[shotID] == runToken {
                    self.shotRunTokens.removeValue(forKey: shotID)
                    self.activeShotProgressByID.removeValue(forKey: shotID)
                    self.shotTasksByID.removeValue(forKey: shotID)
                    if self.activeShotGenerationID == shotID {
                        self.activeShotGenerationID = self.activeShotProgressByID.keys.first
                        self.activeShotProgress = self.activeShotGenerationID.flatMap { self.activeShotProgressByID[$0] }
                    }
                }
                self?.endBackgroundProtection()
            }
            guard let self else { return }

            @MainActor func isCurrent() -> Bool {
                guard !Task.isCancelled, self.activeOwnerID == owner, self.project.id == projectID,
                      self.shotRunTokens[shotID] == runToken,
                      let live = self.project.shots.first(where: { $0.id == shotID }),
                      live.activeTake?.id == takeID, live.activeTake?.videoFilename == currentFilename else { return false }
                return requested == WuMindDramaSoundInputs(project: self.project, shot: live, cloud: cloud)
            }
            guard !dialogue.isEmpty || hasMultiBeats else {
                self.lastError = "请先填写台词。"
                Haptics.warning()
                return
            }

            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("wumind-drama-redub-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let measuredDur = await Self.measureActualVideoDurationSeconds(url: rawURL) ?? max(2.0, take.durationSeconds)
            var ttsToken: String? = nil
            if useManaged {
                ttsToken = try? await store.ensureManagedAccount()
            }
            guard isCurrent() else { return }
            let synthesizedURL: URL?
            if hasMultiBeats {
                synthesizedURL = await WuMindShortDramaComposer.synthesizeMultiBeatDialogueTrack(
                    beats: shotBeats,
                    characters: shotCharacters,
                    fallbackPreset: voicePreset,
                    fallbackEmotion: emotionTone,
                    shotDurationSeconds: measuredDur,
                    tempDir: tempDir,
                    shotIndex: takeNumber,
                    gatewayURL: useManaged ? gatewayBaseURL : nil,
                    gatewayUserToken: ttsToken
                )
            } else {
                let audit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: dialogue, shotSeconds: measuredDur)
                synthesizedURL = await WuMindShortDramaComposer.synthesizeVoiceoverAudio(
                    text: dialogue,
                    preset: voicePreset,
                    emotionTone: emotionTone,
                    targetMaxSeconds: measuredDur,
                    suggestedSpeed: audit.suggestedTTSSpeed,
                    tempDir: tempDir,
                    shotIndex: takeNumber,
                    gatewayURL: useManaged ? gatewayBaseURL : nil,
                    gatewayUserToken: ttsToken
                )
            }
            guard isCurrent() else { return }
            guard let voURL = synthesizedURL else {
                guard !Task.isCancelled, self.shotRunTokens[shotID] == runToken else { return }
                self.lastError = "配音未完成，请检查语音设置和可用预算。"
                Haptics.warning()
                return
            }

            let newFilename = "dub_\(runToken.uuidString).mp4"
            let outURL = dir.appendingPathComponent(newFilename)
            do {
                _ = try await WuMindShortDramaComposer.muxVoiceoverOntoSingleClip(
                    videoURL: rawURL,
                    audioURL: voURL,
                    hasExistingAudio: false,
                    duckExistingAudio: false,
                    muteOriginalAudio: true,
                    outputURL: outURL
                )
                guard isCurrent() else {
                    try? FileManager.default.removeItem(at: outURL)
                    return
                }
                if let pIdx = self.project.shots.firstIndex(where: { $0.id == shotID }),
                   let tIdx = self.project.shots[pIdx].takes.firstIndex(where: { $0.id == takeID }) {
                    var edited = self.project.shots[pIdx]
                    edited.qaReport = nil
                    edited.takes[tIdx].replaceSound(filename: newFilename, inputs: requested)
                    edited.voiceoverEnabled = true
                    edited.preferredAudioMode = .unifiedNeuralDubbing
                    self.project.shots[pIdx] = edited
                    self.project.updatedAt = Date()
                    self.exportedMP4URL = nil
                    self.lastExportSummary = nil
                    self.persistProject()
                    self.lastNotice = "已更新本镜配音（\(useManaged ? voicePreset.displayName : "本机语音")）。"
                    Haptics.success()
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: outURL)
            } catch {
                try? FileManager.default.removeItem(at: outURL)
                guard self.shotRunTokens[shotID] == runToken else { return }
                self.lastError = "合音失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
        shotTasksByID[shotID] = t
    }

    @discardableResult
    private func executeSingleShot(
        shotID: UUID,
        engine: WuMindDramaVideoEngine,
        preferredManagedModelID: String? = nil,
        reshootInstruction: String,
        keepDialogueAndVoice: Bool,
        updatedDialogue: String?,
        suppressGlobalError: Bool,
        bypassReferenceImages: Bool = false
    ) async -> Bool {
        guard let shot = project.shots.first(where: { $0.id == shotID }) else { return false }
        guard !Task.isCancelled, shotRunTokens[shotID] == nil else { return false }
        if let blocker = shot.isLocked ? "此镜已锁定，请先解锁再拍摄。" : shot.continuityIssue(in: project) {
            shotErrorByID[shotID] = blocker
            if !suppressGlobalError { lastError = blocker }
            return false
        }
        guard !shot.hasPendingVideo else {
            let reason = "原任务仍待确认，请先点「恢复原任务」。"
            shotErrorByID[shotID] = reason
            if !suppressGlobalError { lastError = reason }
            return false
        }
        let owner = activeOwnerID
        let initialAccount = WuMindStore.shared.managedAccountID
        let initialSession = WuMindStore.shared.managedSessionID
        let useManaged = WuMindStore.shared.channel == .managed
        let ownRoute = useManaged ? nil : selectedOwnRoute(engine)
        let managedModel: WuMindCatalogModel? = {
            guard useManaged else { return nil }
            let videoModels = WuMindStore.shared.enabledManagedVideoModels
            if let overrideID = preferredManagedModelID?.trimmingCharacters(in: .whitespacesAndNewlines), !overrideID.isEmpty {
                return videoModels.first(where: { $0.id == overrideID })
            }
            return resolvedManagedVideoModel(for: shot)
        }()

        if useManaged {
            guard managedModel != nil else {
                let msg = "所选视频模型不可用，请先在分镜里重新选定模型。"
                shotErrorByID[shotID] = msg
                if !suppressGlobalError { lastError = msg }
                return false
            }
        } else if let msg = ownUnavailableReason(for: engine) {
            shotErrorByID[shotID] = msg
            if !suppressGlobalError { lastError = msg }
            return false
        }

        let effectiveResolution = shot.preferredResolution ?? project.resolution
        let effectiveAspect = project.aspectRatio
        let allowedModelDurations = managedModel?.supportedParams?.seconds ?? ownRoute?.model?.supportedDurations ?? engine.supportedDurations
        let autoDurationInt = WuMindShortDramaEngine.recommendedGenerationDuration(
            for: shot,
            allowedDurations: allowedModelDurations,
            autoExtendForDialogue: !shot.userDidCustomTrim
        )

        let genPlan: WuMindDramaShotGenerationPlan = {
            if useManaged, let managedModel {
                let character = project.character(for: shot)
                let hasRef = character?.referenceImageBase64?.isEmpty == false
                let customPerSec = (managedModel.pricingMode == "per_second" && (managedModel.unitPriceYuan) > 0)
                    ? managedModel.unitPriceYuan
                    : nil
                return engine.generationPlan(
                    timelineSeconds: Double(autoDurationInt),
                    aspectRatio: effectiveAspect.aiVideoAspectRatio,
                    hasReferenceImage: hasRef,
                    customSupportedDurations: managedModel.supportedParams?.seconds,
                    customUnitPricePerSecondYuan: customPerSec
                )
            }
            return engine.generationPlan(timelineSeconds: Double(autoDurationInt),
                aspectRatio: effectiveAspect.aiVideoAspectRatio,
                hasReferenceImage: shot.keyframeImageBase64?.isEmpty == false || project.character(for: shot)?.referenceImageBase64?.isEmpty == false,
                customSupportedDurations: allowedModelDurations,
                customSupportsReferenceImage: ownSupportsReference(for: engine))
        }()
        if !useManaged, !genPlan.canSubmit {
            let msg = genPlan.aspectRatioWarning ?? "当前所选引擎不支持本镜参数配置。"
            shotErrorByID[shotID] = msg
            if !suppressGlobalError { lastError = msg }
            return false
        }

        let runToken = UUID()
        shotRunTokens[shotID] = runToken
        let setShotProgress: @MainActor (AIVideoTool.ProgressUpdate) -> Void = { [weak self] update in
            guard let self, self.shotRunTokens[shotID] == runToken else { return }
            self.activeShotProgressByID[shotID] = update
            self.activeShotGenerationID = shotID
            self.activeShotProgress = update
        }

        shotErrorByID.removeValue(forKey: shotID)
        if !suppressGlobalError {
            lastError = nil
            lastNotice = nil
        }
        let extendedNote = autoDurationInt > Int(ceil(shot.durationSeconds)) ? "（防漏词自动升至 \(autoDurationInt)s）" : ""
        setShotProgress(.init(
            stage: "正在按 \(effectiveResolution.shortLabel) · \(autoDurationInt)s 提交生成\(extendedNote)…",
            percent: 5,
            elapsedSeconds: 0
        ))
        beginBackgroundProtection(name: "WuMindShortDramaSingleShot")

        defer {
            if shotRunTokens[shotID] == runToken {
                shotRunTokens.removeValue(forKey: shotID)
                activeShotProgressByID.removeValue(forKey: shotID)
                shotTasksByID.removeValue(forKey: shotID)
                if activeShotGenerationID == shotID {
                    activeShotGenerationID = activeShotProgressByID.keys.first
                    activeShotProgress = activeShotGenerationID.flatMap { activeShotProgressByID[$0] }
                }
            }
            endBackgroundProtection()
        }

        let currentProject = project
        let character = currentProject.character(for: shot)
        let cleanInstruction = reshootInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReshoot = !shot.takes.isEmpty || !cleanInstruction.isEmpty
        let initialReferenceImage = shot.keyframeImageBase64 ?? character?.referenceImageBase64
        let durationInt = autoDurationInt

        let requestedSize = effectiveResolution.sizeString(for: effectiveAspect)
        let wireSize: String = {
            if let sizes = managedModel?.supportedParams?.sizes, !sizes.isEmpty {
                if sizes.contains(requestedSize) { return requestedSize }
                // Sora 2 exact fallback for 1080p
                if (managedModel?.id.lowercased().hasPrefix("sora-2") == true) {
                    if effectiveAspect == .landscape16x9 {
                        return effectiveResolution == .fhd1080 ? "1792x1024" : "1280x720"
                    }
                    return effectiveResolution == .fhd1080 ? "1024x1792" : "720x1280"
                }
                if sizes.contains(requestedSize) == false {
                    let wantPortrait = effectiveAspect == .portrait9x16 || effectiveAspect == .vertical3x4
                    if let matching = sizes.first(where: { s in
                        let p = s.split(separator: "x").compactMap { Int($0) }
                        guard p.count == 2 else { return false }
                        if effectiveAspect == .square1x1 { return p[0] == p[1] }
                        return wantPortrait ? p[1] > p[0] : p[0] > p[1]
                    }) {
                        return matching
                    }
                }
                return managedModel?.supportedParams?.defaultSize ?? sizes.first ?? requestedSize
            }
            return requestedSize
        }()
        let timelineSec = shot.durationSeconds
        let estimatedCost: Double = {
            if let managedModel {
                let tiered = managedModel.estimatedVideoCostYuan(seconds: durationInt, resolution: effectiveResolution.rawValue)
                if tiered > 0 {
                    return tiered
                }
            }
            return genPlan.estimatedCostYuan
        }()
        let nextTakeNumber = (shot.takes.map(\.takeNumber).max() ?? 0) + 1
        let projectID = currentProject.id
        let shotTitle = shot.title
        let gatewayBaseURL = WuMindStore.shared.gatewayBaseURL
        @MainActor func isCurrentRun() -> Bool {
            let store = WuMindStore.shared
            return !Task.isCancelled && self.activeOwnerID == owner && self.project.id == projectID
                && self.shotRunTokens[shotID] == runToken && self.project.shots.contains(where: { $0.id == shotID })
                && (store.channel == .managed) == useManaged
                && (!useManaged || (store.gatewayBaseURL == gatewayBaseURL && store.managedAccountID == initialAccount && store.managedSessionID == initialSession))
        }
        let idempotencyKey = "drama-\(UUID().uuidString)"
        let taskChainID = "drama-\(projectID.uuidString)"
        let rawModelSupportsRef: Bool = {
            if let managedModel {
                return (managedModel.supportedParams?.supportsInputReference == true)
                    || (managedModel.supportsReferenceImage == true)
            }
            return ownSupportsReference(for: engine)
        }()
        let modelSupportsRef = !bypassReferenceImages && rawModelSupportsRef
        let modelSupportsNativeAudio = managedModel?.supportedParams?.supportsNativeAudio ?? true
        let audioMode = shot.preferredAudioMode ?? currentProject.audioMode
        let requestNativeAudio = (audioMode != .unifiedNeuralDubbing) && modelSupportsNativeAudio
        let formatDataURI: (String?) -> String? = { rawOpt in
            guard let raw = rawOpt?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            if raw.hasPrefix("data:image/") || raw.hasPrefix("http") {
                return raw
            }
            return "data:image/jpeg;base64,\(raw)"
        }

        let workItem = WuMindWorksStore.shared.recordSubmittedTask(
            workType: .video,
            title: "\(currentProject.title) · \(shotTitle) (Take \(nextTakeNumber))",
            prompt: shot.visualPrompt,
            modelID: managedModel?.id ?? ownRoute?.modelID ?? engine.defaultModelID,
            params: [
                "taskChainID": taskChainID,
                "dramaProjectID": projectID.uuidString,
                "shotID": shotID.uuidString,
                "timelineSeconds": String(format: "%.1f", timelineSec),
                "generationSeconds": "\(durationInt)",
                "aspectRatio": effectiveAspect.rawValue,
                "resolution": effectiveResolution.rawValue,
                "size": wireSize,
                "engine": engine.rawValue,
                "channel": useManaged ? "managed" : "own_api",
                "audioMode": audioMode.rawValue,
            ],
            status: "in_progress",
            progress: 8,
            idempotencyKey: idempotencyKey,
            syncToCloud: !useManaged
        )
        let workID = workItem.id

        let ownEndpoint = WuMindOwnKlingReceipt.endpoint(klingBaseURL)
        let ownModelID = ownRoute?.modelID ?? engine.defaultModelID
        let isDirectKling = ownRoute?.id == "official" && engine == .kling

        var submittedJobID: String? = nil
        var submittedUpstreamRoute: String? = nil
        var upstreamConfirmedFailed = false
        var attemptedSubmission = false
        do {
            let videoHold = try reserveCost(estimatedCost)
            defer { budget.release(videoHold) }
            // Gate 5: Never silently bypass reference-image locking on managed Seedance without user opt-in
            let isSeedanceManaged = useManaged && (managedModel?.id.lowercased().contains("doubao-seedance") == true)
            if isSeedanceManaged,
               currentProject.autoLockCharacterPortraits,
               !bypassReferenceImages,
               !currentProject.allowSilentRefFallback {
                throw AIVideoToolError.generationFailed("内置即梦 Seedance 通道当前不支持真人参考图锁脸；请切换可灵 3.0 Omni / 通义万相 Wan 3.0，或在设置中开启「允许纯文字降级」后再拍。")
            }
            if !useManaged, !rawModelSupportsRef, initialReferenceImage?.isEmpty == false,
               !bypassReferenceImages, !currentProject.allowSilentRefFallback {
                throw AIVideoToolError.generationFailed("当前自有视频协议仅支持文字。请选择支持参考图的官方模型，或明确允许纯文字生成。")
            }
            let effectiveBypassRef = bypassReferenceImages || isSeedanceManaged || !rawModelSupportsRef
            let allowRefPayloads = modelSupportsRef && !effectiveBypassRef
            var chosenRefBase64: String? = effectiveBypassRef ? nil : initialReferenceImage
            var usedKeyframeAnchor = false

            // Gate 4: Enforce hard budget cap INCLUDING upcoming portrait/keyframe prep BEFORE generating any images
            if let cap = self.project.budgetCapYuan, cap > 0 {
                let prepUnit = self.estimatedPrepImageCostYuan()
                var requiredPrepCost = 0.0
                if !effectiveBypassRef, useManaged, currentProject.autoLockCharacterPortraits, character != nil {
                    let appearing = WuMindShortDramaEngine.appearingCharacters(in: shot, project: currentProject)
                    let missingPortraits = appearing.filter { ($0.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false) }.count
                    requiredPrepCost += Double(missingPortraits) * prepUnit
                    if allowRefPayloads && ((shot.keyframeImageBase64?.isEmpty != false) || !cleanInstruction.isEmpty) {
                        requiredPrepCost += prepUnit
                    }
                }
                if !WuMindShortDramaEngine.canAffordNextAction(
                    actualSpentYuan: self.shownSpentYuan,
                    prepCostYuan: requiredPrepCost,
                    videoCostYuan: estimatedCost,
                    budgetCapYuan: cap
                ) {
                    throw AIVideoToolError.generationFailed(String(
                        format: "本镜预计超出预算封顶 ¥%.2f（已花 ¥%.2f + 素材 ¥%.2f + 视频 ¥%.2f），已拦截避免超支。",
                        cap, self.shownSpentYuan, requiredPrepCost, estimatedCost
                    ))
                }
            }

            // Gate 8: Skip Stage 0 portrait/keyframe prep completely when recovering an already-submitted cloud video job
            do {
                if !effectiveBypassRef, useManaged, currentProject.autoLockCharacterPortraits, let char = character {
                    let appearingInShot = WuMindShortDramaEngine.appearingCharacters(in: shot, project: currentProject)
                    for castMember in appearingInShot where (castMember.referenceImageBase64?.isEmpty != false) {
                        setShotProgress(.init(
                            stage: "正在为「\(castMember.name)」自动生成锁定定妆照…",
                            percent: 6,
                            elapsedSeconds: 0
                        ))
                        _ = await self.ensureCharacterPortraitLocked(characterID: castMember.id, forceRegenerate: false)
                    }
                    let refreshedPrimaryChar = self.project.character(for: shot) ?? char
                    let portraitB64 = refreshedPrimaryChar.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if allowRefPayloads {
                        let needFreshKeyframe = (shot.keyframeImageBase64?.isEmpty != false) || !cleanInstruction.isEmpty
                        if needFreshKeyframe {
                            setShotProgress(.init(
                                stage: "正在基于定妆照与同场基准生成首帧锚点…",
                                percent: 10,
                                elapsedSeconds: 0
                            ))
                            if let kf = await self.generateShotKeyframeAnchor(
                                shotID: shotID,
                                forceRegenerate: !cleanInstruction.isEmpty,
                                reshootInstruction: cleanInstruction
                            ), !kf.isEmpty {
                                chosenRefBase64 = kf
                                usedKeyframeAnchor = true
                            } else if let portraitB64, !portraitB64.isEmpty {
                                chosenRefBase64 = portraitB64
                            }
                        } else if let existingKF = shot.keyframeImageBase64, !existingKF.isEmpty {
                            chosenRefBase64 = existingKF
                            usedKeyframeAnchor = true
                        } else if let portraitB64, !portraitB64.isEmpty {
                            chosenRefBase64 = portraitB64
                        }
                    } else if let portraitB64, !portraitB64.isEmpty {
                        chosenRefBase64 = portraitB64
                    }
                } else if allowRefPayloads {
                    if let existingKF = shot.keyframeImageBase64, !existingKF.isEmpty {
                        chosenRefBase64 = existingKF
                        usedKeyframeAnchor = true
                    }
                }

                if allowRefPayloads && (chosenRefBase64?.isEmpty != false) {
                    if let donorFrame = await self.extractFrameBase64FromPreviousSameCharacterTake(for: shot),
                       !donorFrame.isEmpty {
                        chosenRefBase64 = donorFrame
                    }
                }
            }

            try Task.checkCancellation()
            let latestShot = self.project.shots.first(where: { $0.id == shotID }) ?? shot
            let latestChar = self.project.character(for: latestShot) ?? character
            let latestAppearing = WuMindShortDramaEngine.appearingCharacters(in: latestShot, project: self.project)
            let resolvedSceneGroup = WuMindShortDramaEngine.normalizedSceneGroup(for: latestShot)
            let passFirstFrame = allowRefPayloads ? formatDataURI(chosenRefBase64) : nil
            let passLastFrame = (useManaged && allowRefPayloads && (managedModel?.supportedParams?.supportsFirstLastFrame ?? true))
                ? formatDataURI(latestShot.endKeyframeImageBase64)
                : nil
            let subjectRefURIs: [String] = {
                guard useManaged, allowRefPayloads,
                      (managedModel?.supportedParams?.supportsSubjectReference ?? true) else {
                    return []
                }
                var out: [String] = []
                let appendIfUnique: (String?) -> Void = { candidate in
                    guard out.count < 4,
                          let uri = formatDataURI(candidate),
                          uri != passFirstFrame,
                          uri != passLastFrame,
                          !out.contains(uri) else {
                        return
                    }
                    out.append(uri)
                }
                // When usedKeyframeAnchor == true, passFirstFrame is ALREADY a face-locked keyframe generated from the cast portraits.
                // Sending raw studio portraits simultaneously causes Janus double-face/two-head fusion on video models.
                if !usedKeyframeAnchor {
                    for castMember in latestAppearing {
                        appendIfUnique(castMember.referenceImageBase64)
                        if out.count >= 4 { return out }
                    }
                }
                for raw in latestShot.extraReferenceImagesBase64 {
                    appendIfUnique(raw)
                    if out.count >= 4 { break }
                }
                return out
            }()
            let passInputRef = passFirstFrame
            let hasRefLocked = (passFirstFrame != nil || !subjectRefURIs.isEmpty)
            let promptShot: WuMindDramaShot = {
                var s = latestShot
                if !keepDialogueAndVoice, let updatedDialogue {
                    let trimmed = updatedDialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                    s.updateSpokenLine(trimmed)
                }
                return s
            }()
            let finalPlan: WuMindShortDramaEngine.ReshootPlan = isReshoot
                ? WuMindShortDramaEngine.composeReshootPrompt(
                    shot: promptShot,
                    instruction: cleanInstruction,
                    keepDialogueAndVoice: keepDialogueAndVoice,
                    character: latestChar,
                    project: self.project,
                    hasReferenceImage: hasRefLocked,
                    hasLastFrame: passLastFrame != nil,
                    requestNativeAudio: requestNativeAudio,
                    targetDurationSeconds: Double(durationInt),
                    muteSpokenDialogueForExternalDub: audioMode == .unifiedNeuralDubbing,
                    appearingCharacters: latestAppearing,
                    sceneGroup: resolvedSceneGroup
                )
                : WuMindShortDramaEngine.ReshootPlan(
                    updatedFraming: promptShot.cameraFraming,
                    updatedVisualPrompt: promptShot.visualPrompt,
                    finalGenerationPrompt: WuMindShortDramaEngine.composeGenerationPrompt(
                        for: promptShot,
                        character: latestChar,
                        project: self.project,
                        hasReferenceImage: hasRefLocked,
                        hasLastFrame: passLastFrame != nil,
                        requestNativeAudio: requestNativeAudio,
                        targetDurationSeconds: Double(durationInt),
                        muteSpokenDialogueForExternalDub: audioMode == .unifiedNeuralDubbing,
                        appearingCharacters: latestAppearing,
                        sceneGroup: resolvedSceneGroup
                    ),
                    preservedDialogue: promptShot.dialogue,
                    preservedVoiceLabel: latestChar?.voicePreset.displayName
                )

            guard isCurrentRun() else { throw CancellationError() }
            guard !latestShot.isLocked, latestShot.continuity == shot.continuity,
                  latestShot.continuityIssue(in: project) == nil else {
                throw AIVideoToolError.generationFailed("本镜定妆、道具或锁定状态发生变化，请核对后再拍摄。")
            }
            var mp4Data: Data
            let resolvedModelID: String
            var remoteWorkID: String? = nil
            var gatewayUserTokenForTTS: String? = nil
            var settledVideoCost: Double?

            if useManaged {
                let store = WuMindStore.shared
                guard let managedModel, store.channel == .managed, store.gatewayBaseURL == gatewayBaseURL else {
                    throw AIVideoToolError.generationFailed("内置视频配置已改变，请重新选择当前镜头。")
                }
                let gatewayUserToken = try await store.ensureManagedAccount()
                gatewayUserTokenForTTS = gatewayUserToken
                guard store.channel == .managed, store.gatewayBaseURL == gatewayBaseURL,
                      store.managedSessionToken == gatewayUserToken else {
                    throw AIVideoToolError.generationFailed("当前账号或通道已改变，请重新选择当前镜头。")
                }
                let accountID = store.managedAccountID
                resolvedModelID = managedModel.id
                let client = WuMindGatewayClient()
                let shotCameraControl: WuMindCameraControl6Axis? = (self.shotCameraControlByID[shotID]?.isNeutral == false)
                    ? self.shotCameraControlByID[shotID]
                    : nil
                let shotMotionBrush: WuMindMotionBrushPayload? = (self.shotMotionBrushByID[shotID]?.isEmpty == false)
                    ? self.shotMotionBrushByID[shotID]
                    : nil
                let submitted: WuMindManagedVideoJob
                guard isCurrentRun(), let liveIdx = project.shots.firstIndex(where: { $0.id == shotID && !$0.hasPendingVideo }),
                      !project.shots[liveIdx].isLocked, project.shots[liveIdx].continuity == shot.continuity,
                      project.shots[liveIdx].continuityIssue(in: project) == nil,
                      let origin = WuMindManagedVideoSubmission(gateway: gatewayBaseURL, accountID: accountID, idempotencyKey: idempotencyKey),
                      Self.projectJSONURL(ownerID: owner, create: true) != nil, Self.seriesJSONURL(ownerID: owner, create: true) != nil
                else { throw AIVideoToolError.generationFailed("无法保存提交记录，已暂停。") }
                let failures = Self.diskWriter.failedWrites
                project.shots[liveIdx].pendingSubmission = WuMindDramaSubmission(origin: origin, workID: workID,
                    engine: engine, estimatedYuan: estimatedCost, prompt: finalPlan.finalGenerationPrompt,
                    usedReference: hasRefLocked, usedKeyframe: usedKeyframeAnchor && hasRefLocked)
                project.shots[liveIdx].pendingIdempotencyKey = idempotencyKey
                project.shots[liveIdx].pendingModelID = managedModel.id
                project.shots[liveIdx].pendingRequestedSeconds = durationInt
                project.shots[liveIdx].pendingSubmittedAt = Date()
                budget.release(videoHold)
                persistProject()
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Self.diskWriter.perform { done.resume() }
                }
                guard isCurrentRun(), store.managedSessionToken == gatewayUserToken,
                      project.shots.contains(where: { $0.id == shotID && $0.pendingIdempotencyKey == idempotencyKey }),
                      Self.diskWriter.failedWrites == failures,
                      WuMindWorksStore.shared.prepareManagedVideoSubmission(id: workID, gateway: gatewayBaseURL,
                          accountID: accountID, idempotencyKey: idempotencyKey) else {
                    throw AIVideoToolError.generationFailed("提交记录未保存或账号已变化，未发送请求。")
                }
                attemptedSubmission = true
                submitted = try await client.submitManagedVideo(
                    gatewayURL: gatewayBaseURL,
                    userToken: gatewayUserToken, projectBudget: self.projectBudget(),
                    modelID: managedModel.id,
                    prompt: finalPlan.finalGenerationPrompt,
                    seconds: durationInt,
                    size: wireSize,
                    idempotencyKey: idempotencyKey,
                    inputReference: passInputRef,
                    firstFrame: passFirstFrame,
                    lastFrame: passLastFrame,
                    referenceImages: subjectRefURIs,
                    soundEnabled: requestNativeAudio,
                    resolution: effectiveResolution.rawValue,
                    aspectRatio: effectiveAspect.rawValue,
                    cameraControl: shotCameraControl,
                    motionBrush: shotMotionBrush,
                    returnLastFrame: true,
                    allowRealPersonTextFallback: self.project.allowSilentRefFallback,
                    regionEdit: shot.regionEditSpec
                )
                guard isCurrentRun(), let index = project.shots.firstIndex(where: {
                    $0.id == shotID && $0.pendingIdempotencyKey == idempotencyKey
                }) else { throw CancellationError() }
                project.shots[index].pendingGatewayJobID = submitted.id
                persistProject()
                submittedJobID = submitted.id
                submittedUpstreamRoute = submitted.upstreamRoute
                remoteWorkID = submitted.workID
                if submitted.realPersonRefStripped == true && !suppressGlobalError {
                    self.lastNotice = "即梦 Seedance 已自动以纯文字高还原模式提交（避免真人脸审核拦截）；如需参考图锁脸可切换可灵 3.0 Omni / 通义万相 Wan 3.0。"
                }
                WuMindWorksStore.shared.updateProgress(id: workID, status: submitted.status, progress: max(12, submitted.progress ?? 12), upstreamJobID: submitted.id, videoJobOrigin: .init(gateway: gatewayBaseURL, accountID: accountID, jobID: submitted.id))
                let pollStart = Date()
                var currentJob = submitted
                while !currentJob.isCompleted && !currentJob.isFailed {
                    try Task.checkCancellation()
                    let elapsed = Int(Date().timeIntervalSince(pollStart))
                    if elapsed > 600 {
                        throw AIVideoToolError.generationFailed("查询超时（超过 10 分钟），服务器可能仍在渲染，请到工作台用原任务编号恢复查询。")
                    }
                    setShotProgress(.init(
                        stage: "\(managedModel.displayName) · \(effectiveResolution.shortLabel) · \(durationInt)s 渲染中…",
                        percent: max(15, min(92, currentJob.progress ?? 20)),
                        elapsedSeconds: Double(elapsed)
                    ))
                    // Adaptive fast polling: 2.0s early, 3.0s mid, 4.5s late
                    let sleepNs: UInt64 = elapsed < 30 ? 2_000_000_000 : (elapsed < 120 ? 3_000_000_000 : 4_500_000_000)
                    try await Task.sleep(nanoseconds: sleepNs)
                    guard isCurrentRun(), store.managedSessionToken == gatewayUserToken else { throw CancellationError() }
                    currentJob = try await client.fetchManagedVideoStatus(
                        gatewayURL: gatewayBaseURL,
                        userToken: gatewayUserToken,
                        jobID: submitted.id
                    )
                }
                guard isCurrentRun(), currentJob.id == submitted.id else { throw CancellationError() }
                if currentJob.isFailed {
                    upstreamConfirmedFailed = true
                    throw AIVideoToolError.generationFailed(currentJob.error ?? "云端视频生成失败。")
                }
                settledVideoCost = currentJob.billing?.costYuan ?? (currentJob.adminExempt == true ? 0 : nil)
                setShotProgress(.init(stage: "正在下载生成的 MP4 片段…", percent: 95, elapsedSeconds: Date().timeIntervalSince(pollStart)))
                mp4Data = try await client.downloadManagedVideoContent(
                    gatewayURL: gatewayBaseURL,
                    userToken: gatewayUserToken,
                    jobID: submitted.id
                )
            } else {
                guard let ownRoute, ownRoute == selectedOwnRoute(engine), ownUnavailableReason(for: engine) == nil else {
                    throw AIVideoToolError.generationFailed("自有模型或配置已变化，请重新确认。")
                }
                resolvedModelID = ownModelID
                let progress: @Sendable (AIVideoTool.ProgressUpdate) async -> Void = { [weak self] update in
                    guard let self else { return }
                    await MainActor.run {
                        guard self.shotRunTokens[shotID] == runToken else { return }
                        self.activeShotProgressByID[shotID] = update
                        self.activeShotProgress = update
                        if let job = update.jobID {
                            WuMindWorksStore.shared.updateProgress(id: workID, status: "in_progress",
                                progress: update.percent ?? 8, upstreamJobID: job)
                        }
                    }
                }
                if let model = ownRoute.model {
                    let key: String
                    let endpoint: String?
                    if ownRoute.relay {
                        guard let connection = AIProviderEndpoints.resolvedAIHubMixConnection(), connection.isSafeAggregatorHost else {
                            throw AIVideoToolError.generationFailed("中转凭据不可用，请检查 AIHubMix 配置。")
                        }
                        key = connection.apiKey
                        endpoint = connection.baseURL
                    } else {
                        guard let personal = Keychain.providerChatAPIKey(model.provider) else {
                            throw AIVideoToolError.generationFailed("自有通道缺少个人 Key。")
                        }
                        key = personal
                        endpoint = AIProviderEndpoints.baseURL(for: model.provider)
                    }
                    mp4Data = try await AIVideoTool().generate(model: model, apiKey: key,
                        prompt: finalPlan.finalGenerationPrompt,
                        options: .init(aspectRatio: effectiveAspect.aiVideoAspectRatio, durationSeconds: durationInt,
                                       resolution: effectiveResolution.aiVideoResolution, customBaseURL: endpoint),
                        onProgress: progress)
                } else if isDirectKling, let ownEndpoint, ownEndpoint == WuMindOwnKlingReceipt.endpoint(klingBaseURL) {
                    let usesImage = chosenRefBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    let configuration = klingConfig(model: ownModelID, endpoint: ownEndpoint)
                    let binding = klingBinding(configuration, work: workID)
                    let receipt = WuMindOwnKlingReceipt(taskID: "", modelID: ownModelID, endpoint: ownEndpoint,
                        imageToVideo: usesImage, workID: workID, estimatedYuan: estimatedCost, ownerID: owner,
                        projectID: projectID, shotID: shotID)
                    mp4Data = try await KlingOfficialVideoClient().generate(
                        prompt: finalPlan.finalGenerationPrompt, aspectRatio: effectiveAspect.aiVideoAspectRatio,
                        durationSeconds: durationInt, referenceImageBase64: chosenRefBase64, config: configuration,
                        onWillSubmit: { [weak self] in
                            guard let self else { throw CancellationError() }
                            try await self.prepareKling(receipt, run: runToken, seconds: durationInt, hold: videoHold, binding: binding)
                        }, onSubmitted: { [weak self] taskID in
                            await self?.rememberKling(receipt, taskID: taskID)
                        }, onProgress: progress)
                } else if engine == .seedance, let key = Keychain.volcengineArkAPIKey {
                    mp4Data = try await VolcengineArkSeedanceClient().generate(
                        prompt: finalPlan.finalGenerationPrompt, aspectRatio: effectiveAspect.aiVideoAspectRatio,
                        durationSeconds: durationInt, resolution: effectiveResolution.aiVideoResolution,
                        referenceImageBase64: chosenRefBase64,
                        config: .init(apiKey: key, modelID: ownModelID, baseURL: arkBaseURL.isEmpty ? nil : arkBaseURL),
                        onProgress: progress)
                } else {
                    throw AIVideoToolError.generationFailed("自有视频配置已变化，请重新选择模型。")
                }
            }

            try Task.checkCancellation()
            guard isCurrentRun() else { throw CancellationError() }
            let filename = "shot_\(shotID.uuidString)_\(runToken.uuidString).mp4"
            let dir = Self.projectMediaDir(projectID: projectID, create: true)
            let fileURL = dir.appendingPathComponent(filename)
            try mp4Data.write(to: fileURL, options: [.atomic, .completeFileProtection])

            // Stage 4: Real audio check + expressive zero-drop Cloud Neural TTS dubbing (preserving raw clip for free re-dub/revert)
            let hasNativeAudio = await WuMindShortDramaComposer.clipHasAudibleAudioTrack(url: fileURL)
            let effectiveDialogue = (keepDialogueAndVoice ? latestShot.dialogue : (updatedDialogue ?? latestShot.dialogue))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let hasMultiBeats = latestShot.dialogueBeats.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let expectedSpokenLine: String = {
                if hasMultiBeats {
                    let joined = latestShot.dialogueBeats
                        .sorted { $0.startSeconds < $1.startSeconds }
                        .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                    if !joined.isEmpty { return joined }
                }
                return effectiveDialogue
            }()
            var nativeTranscriptAudit: WuMindShortDramaEngine.WuMindDialogueTranscriptAudit? = nil
            if latestShot.voiceoverEnabled, cloudAudioEnabled, isCurrentRun(), audioMode == .smartAuto,
               hasNativeAudio,
               !expectedSpokenLine.isEmpty,
               useManaged,
               !gatewayBaseURL.isEmpty {
                setShotProgress(.init(
                    stage: "正在核验镜头原声与台词…",
                    percent: 95,
                    elapsedSeconds: 0
                ))
                if let audioData = await WuMindShortDramaStore.extractAudioM4AData(from: fileURL) {
                    guard isCurrentRun() else { throw CancellationError() }
                    var asrToken = gatewayUserTokenForTTS
                    if asrToken == nil {
                        asrToken = try? await WuMindStore.shared.ensureManagedAccount()
                    }
                    guard isCurrentRun() else { throw CancellationError() }
                    if let token = asrToken {
                        do {
                            let asr = try await transcribe(gateway: gatewayBaseURL, token: token, audio: audioData)
                            nativeTranscriptAudit = WuMindShortDramaEngine.evaluateDialogueTranscript(
                                expected: expectedSpokenLine,
                                actual: asr.text,
                                dialogueBeats: latestShot.dialogueBeats
                            )
                        } catch {
                            nativeTranscriptAudit = nil
                        }
                    }
                }
            }
            let shouldAutoDub = latestShot.voiceoverEnabled && WuMindShortDramaEngine.shouldAutoDubNativeAudio(
                audioMode: audioMode,
                hasNativeAudio: hasNativeAudio,
                hasExpectedDialogue: !effectiveDialogue.isEmpty || hasMultiBeats,
                transcriptAudit: nativeTranscriptAudit
            )
            let autoDubbedForMismatch = hasNativeAudio && shouldAutoDub && audioMode == .smartAuto
            var hasDubbedAudio = false
            var preservedRawFilename: String? = nil
            let measuredPreDub = await Self.measureActualVideoDurationSeconds(url: fileURL) ?? Double(durationInt)
            guard isCurrentRun() else { throw CancellationError() }
            if shouldAutoDub {
                let useCloud = cloudAudioEnabled && useManaged
                let dubStage = useCloud ? "正在合成云端配音…" : "正在合成本机配音…"
                setShotProgress(.init(
                    stage: dubStage,
                    percent: 97,
                    elapsedSeconds: 0
                ))
                let dubTempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("wumind-drama-dub-\(UUID().uuidString.prefix(8))", isDirectory: true)
                try? FileManager.default.createDirectory(at: dubTempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: dubTempDir) }

                var ttsToken: String? = gatewayUserTokenForTTS
                if useCloud && ttsToken == nil {
                    ttsToken = try? await WuMindStore.shared.ensureManagedAccount()
                }
                guard isCurrentRun() else { throw CancellationError() }
                let synthesizedURL: URL?
                if hasMultiBeats {
                    synthesizedURL = await WuMindShortDramaComposer.synthesizeMultiBeatDialogueTrack(
                        beats: latestShot.dialogueBeats,
                        characters: self.project.characters,
                        fallbackPreset: latestChar?.voicePreset ?? .narrator,
                        fallbackEmotion: latestShot.emotionTone,
                        shotDurationSeconds: measuredPreDub,
                        tempDir: dubTempDir,
                        shotIndex: nextTakeNumber,
                        gatewayURL: useCloud ? gatewayBaseURL : nil,
                        gatewayUserToken: ttsToken
                    )
                } else {
                    let postDubAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: effectiveDialogue, shotSeconds: measuredPreDub)
                    synthesizedURL = await WuMindShortDramaComposer.synthesizeVoiceoverAudio(
                        text: effectiveDialogue,
                        preset: latestChar?.voicePreset ?? .narrator,
                        emotionTone: latestShot.emotionTone,
                        targetMaxSeconds: measuredPreDub,
                        suggestedSpeed: postDubAudit.suggestedTTSSpeed,
                        tempDir: dubTempDir,
                        shotIndex: nextTakeNumber,
                        gatewayURL: useCloud ? gatewayBaseURL : nil,
                        gatewayUserToken: ttsToken
                    )
                }
                if let voURL = synthesizedURL {
                    let rawFilename = "raw_\(filename)"
                    let rawFileURL = dir.appendingPathComponent(rawFilename)
                    let muxOutURL = dubTempDir.appendingPathComponent("dubbed_\(filename)")
                    if (try? await WuMindShortDramaComposer.muxVoiceoverOntoSingleClip(
                        videoURL: fileURL,
                        audioURL: voURL,
                        hasExistingAudio: hasNativeAudio,
                        duckExistingAudio: false,
                        muteOriginalAudio: true,
                        outputURL: muxOutURL
                    )) != nil,
                       let dubbedBytes = try? Data(contentsOf: muxOutURL),
                       !dubbedBytes.isEmpty {
                        do {
                            try mp4Data.write(to: rawFileURL, options: [.atomic, .completeFileProtection])
                            try dubbedBytes.write(to: fileURL, options: [.atomic, .completeFileProtection])
                            preservedRawFilename = rawFilename
                            mp4Data = dubbedBytes
                            hasDubbedAudio = true
                        } catch {
                            try? FileManager.default.removeItem(at: rawFileURL)
                        }
                    }
                }
            }

            if shouldAutoDub && !hasDubbedAudio && isCurrentRun() {
                self.lastError = "画面已保留，配音未完成。请检查台词时长、语音设置和预算，无需重拍。"
            }
            let measuredDuration = await Self.measureActualVideoDurationSeconds(url: fileURL) ?? measuredPreDub
            var take = WuMindShotTake(
                takeNumber: nextTakeNumber,
                engine: engine,
                modelID: resolvedModelID,
                promptUsed: finalPlan.finalGenerationPrompt,
                revisionNote: cleanInstruction.isEmpty ? "首版生成" : cleanInstruction,
                videoFilename: filename,
                originalVideoFilename: preservedRawFilename,
                durationSeconds: measuredDuration,
                estimatedCostYuan: estimatedCost,
                usedReferenceImage: hasRefLocked,
                hasNativeAudio: hasNativeAudio,
                hasDubbedAudio: hasDubbedAudio,
                usedKeyframeAnchor: usedKeyframeAnchor && hasRefLocked,
                usedLastFrame: passLastFrame != nil,
                usedSubjectReference: !subjectRefURIs.isEmpty,
                gatewayJobID: submittedJobID,
                upstreamRoute: submittedUpstreamRoute,
                billedSeconds: durationInt,
                actualCostYuan: settledVideoCost
            )
            take.hasVideoBillingReceipt = settledVideoCost != nil

            if hasDubbedAudio {
                var spoken = latestShot
                spoken.dialogue = effectiveDialogue
                take.soundInputs = WuMindDramaSoundInputs(project: self.project, shot: spoken, cloud: cloudAudioEnabled && useManaged)
            }
            guard isCurrentRun() else { throw CancellationError() }
            let beforeSnapshot = self.project
            self.project = WuMindShortDramaEngine.applySingleShotTake(
                project: self.project,
                shotID: shotID,
                take: take,
                updatedFraming: finalPlan.updatedFraming,
                updatedVisualPrompt: finalPlan.updatedVisualPrompt,
                updatedDialogue: updatedDialogue,
                keepDialogueAndVoice: keepDialogueAndVoice
            )
            if let liveIdx = self.project.shots.firstIndex(where: { $0.id == shotID }) {
                self.project.shots[liveIdx].clearPendingVideo()
            }
            self.recordActualSpendYuan(settledVideoCost ?? estimatedCost)
            let audit = WuMindProjectRevisionEngine.auditShortDramaSingleShotReshoot(
                before: beforeSnapshot,
                after: self.project,
                targetShotID: shotID
            )
            WuMindAgentCoordinator.shared.upsertTaskRun(audit.taskRun)
            WuMindWorksStore.shared.completeWork(
                id: workID,
                title: "\(currentProject.title) · \(shotTitle) (Take \(nextTakeNumber))",
                assetData: mp4Data,
                assetMime: "video/mp4",
                assetExtension: "mp4",
                remoteWorkID: remoteWorkID
            )
            self.exportedMP4URL = nil
            self.lastExportSummary = nil
            self.shotErrorByID.removeValue(forKey: shotID)
            self.persistProject()
            if !suppressGlobalError {
                let renderedNow = WuMindShortDramaEngine.renderedShotCount(for: self.project)
                let totalNow = self.project.shots.count
                let lockBadge = usedKeyframeAnchor && hasRefLocked ? "已锁首帧" : (hasRefLocked ? "已锁脸" : "文字描述")
                let audioBadge = (autoDubbedForMismatch && hasDubbedAudio)
                    ? "原声纠偏已精准补音"
                    : (hasDubbedAudio ? "情感补音完成" : (hasNativeAudio ? "原生有声" : "无音轨"))
                self.lastNotice = "已完成 Take \(nextTakeNumber)（\(resolvedModelID) · \(effectiveResolution.shortLabel) · \(String(format: "%.1f", measuredDuration))s · \(lockBadge) · \(audioBadge)），进度 \(renderedNow)/\(totalNow)。"
                Haptics.success()
            }
            return true
        } catch {
            guard activeOwnerID == owner, project.id == projectID else { return false }
            if isDirectKling, let idx = project.shots.firstIndex(where: { $0.id == shotID && $0.pendingOwnKling?.workID == workID }) {
                if error is KlingOfficialVideoClient.TaskFailure || error is KlingOfficialVideoClient.SubmissionFailure {
                    project.shots[idx].clearPendingVideo()
                    persistProject()
                } else {
                    let reason = project.shots[idx].pendingOwnKling?.awaitingTaskID == true
                        ? "可灵提交结果待确认，请先在服务商控制台核对任务记录。"
                        : "可灵已受理。请查询原任务，不要重复拍摄。"
                    WuMindWorksStore.shared.markStatusUnconfirmed(id: workID, upstreamJobID: project.shots[idx].pendingOwnKling?.taskID, message: reason)
                    shotErrorByID[shotID] = reason
                    if !suppressGlobalError { lastError = reason }
                    return false
                }
            }
            let rejected = upstreamConfirmedFailed || !attemptedSubmission ||
                (submittedJobID == nil && WuMindManagedVideoSubmission.isDefinitiveRejection(error))
            let reason: String
            if rejected {
                if let index = project.shots.firstIndex(where: { $0.id == shotID && $0.pendingIdempotencyKey == idempotencyKey }) {
                    project.shots[index].clearPendingVideo()
                    persistProject()
                }
                reason = error is CancellationError ? "已取消。" : error.localizedDescription
                WuMindWorksStore.shared.failWork(id: workID, errorMessage: reason)
            } else {
                reason = "原提交结果待确认，请点「恢复原任务」查询，无需重拍。"
                WuMindWorksStore.shared.markStatusUnconfirmed(id: workID, upstreamJobID: submittedJobID, message: reason)
            }
            if isCurrentRun() {
                shotErrorByID[shotID] = reason
                if !suppressGlobalError { lastError = reason; Haptics.warning() }
            }
            return false
        }
    }

    func switchActiveTake(shotID: UUID, takeID: UUID) {
        project = WuMindShortDramaEngine.switchActiveTake(project: project, shotID: shotID, takeID: takeID)
        exportedMP4URL = nil
        persistProject()
        Haptics.tap()
    }

    func moveShot(fromIndex: Int, toIndex: Int) {
        project = WuMindShortDramaEngine.moveShot(project: project, fromIndex: fromIndex, toIndex: toIndex)
        exportedMP4URL = nil
        persistProject()
        Haptics.tap()
    }

    func updateTrim(shotID: UUID, trimStart: Double, trimEnd: Double) {
        project = WuMindShortDramaEngine.updateTrim(project: project, shotID: shotID, trimStart: trimStart, trimEnd: trimEnd)
        exportedMP4URL = nil
        persistProject()
    }

    func updateShot(_ updated: WuMindDramaShot) {
        guard let idx = project.shots.firstIndex(where: { $0.id == updated.id }) else { return }
        guard canReplaceShot(updated.id), !updated.hasPendingVideo else { return }
        project.shots[idx] = updated
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
    }

    func updateCharacterVoice(characterID: UUID, voice: WuMindDramaVoicePreset) {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }),
              project.characters[idx].voicePreset != voice else { return }
        var edited = project
        edited.characters[idx].voicePreset = voice
        for index in project.shots.indices {
            let shot = project.shots[index]
            let oldSound = WuMindDramaSoundInputs(project: project, shot: shot, cloud: true)
            guard oldSound != WuMindDramaSoundInputs(project: edited, shot: shot, cloud: true) else { continue }
            edited.shots[index].qaReport = nil
            for i in shot.takes.indices where shot.takes[i].hasDubbedAudio && shot.takes[i].soundInputs == nil {
                edited.shots[index].takes[i].soundInputs = oldSound
            }
        }
        edited.updatedAt = Date()
        project = edited
        persistProject()
    }

    func updateCharacterReferenceImage(
        characterID: UUID,
        jpegBase64: String?,
        triggerCrossShotInvalidation: Bool = true
    ) {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }) else { return }
        let hadExisting = !(project.characters[idx].referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        project.characters[idx].referenceImageBase64 = jpegBase64
        if triggerCrossShotInvalidation && hadExisting {
            let charName = project.characters[idx].name
            let res = WuMindShortDramaEngine.invalidateAffectedShotsForCharacterPortraitChange(
                project: project,
                characterID: characterID
            )
            project = res.project
            let reviewNums = res.reviewNeededShotIDs.compactMap { sid in
                project.shots.firstIndex(where: { $0.id == sid }).map { "第\($0 + 1)镜" }
            }
            if !reviewNums.isEmpty {
                lastNotice = "已更新「\(charName)」定妆照：已清理相关首帧并标记 \(reviewNums.joined(separator: "、")) 需重新核对。"
            } else if !res.invalidatedKeyframeShotIDs.isEmpty {
                lastNotice = "已更新「\(charName)」定妆照，已自动清理 \(res.invalidatedKeyframeShotIDs.count) 个关联镜头的旧首帧（含配角出镜镜）。"
            }
        } else {
            project.updatedAt = Date()
        }
        persistProject()
    }

    func setGlobalSubtitles(_ enabled: Bool) {
        project.globalSubtitlesEnabled = enabled
        exportedMP4URL = nil
        persistProject()
    }

    func setGlobalVoiceover(_ enabled: Bool) {
        project.globalVoiceoverEnabled = enabled
        exportedMP4URL = nil
        persistProject()
    }

    /// Exports a real playable 9:16 MP4 combining rendered takes, optional Neural TTS voiceover track with audio ducking,
    /// and burned-in vertical Chinese subtitles. Scripts with 0 rendered shots export as Markdown only, never fake MP4s.
    func exportRoughCutMP4() {
        guard !isExportingMP4 else { return }
        let renderedCount = WuMindShortDramaEngine.renderedShotCount(for: project)
        guard renderedCount > 0 else {
            lastError = "当前没有任何已出片镜头，无法导出 MP4。剧本请使用「复制分镜脚本 (Markdown)」，至少先拍摄 1 个镜头后再合成成片。"
            Haptics.warning()
            return
        }
        exportTask?.cancel()
        lastError = nil
        lastNotice = nil
        isExportingMP4 = true
        exportStatus = "正在拼接 \(renderedCount) 个已出片镜头、音轨与竖屏字幕轨…"
        beginBackgroundProtection(name: "WuMindShortDramaExportMP4")

        let snapshot = project
        let mediaDir = Self.projectMediaDir(projectID: snapshot.id, create: true)
        // Re-export is offline. Paid voice tracks are prepared once on the selected take.

        let myToken = UUID()
        exportRunToken = myToken
        exportTask = Task { @MainActor [weak self] in
            defer {
                if self?.exportRunToken == myToken {
                    self?.isExportingMP4 = false
                    self?.exportStatus = ""
                    self?.endBackgroundProtection()
                }
            }
            do {
                let summary = try await WuMindShortDramaComposer.exportVerticalMP4WithSummary(
                    project: snapshot,
                    mediaDirectory: mediaDir,
                    gatewayURL: nil,
                    gatewayUserToken: nil
                ) { [weak self] stage in
                    let store = self
                    await MainActor.run {
                        if store?.exportRunToken == myToken {
                            store?.exportStatus = stage
                        }
                    }
                }
                try Task.checkCancellation()
                guard let self, self.exportRunToken == myToken else { return }
                guard WuMindDramaRenderInputs(self.project) == WuMindDramaRenderInputs(snapshot) else {
                    try? FileManager.default.removeItem(at: summary.url)
                    self.lastNotice = "剪辑内容已变更，请重新导出。"
                    return
                }
                let outputURL = summary.url
                self.exportedMP4URL = outputURL
                self.lastExportSummary = summary
                let rendered = summary.includedShotCount
                let total = summary.totalShotCount
                let works = WuMindWorksStore.shared
                let archiveOwner = works.currentOwnerID
                let movie = await works.stageMovie(outputURL)
                var archived = false
                defer {
                    if !archived, let movie { try? FileManager.default.removeItem(at: movie.url) }
                }
                guard !Task.isCancelled, self.exportRunToken == myToken, works.currentOwnerID == archiveOwner,
                      WuMindDramaRenderInputs(self.project) == WuMindDramaRenderInputs(snapshot) else { return }
                if let movie {
                    let archiveItem = WuMindWorksStore.shared.recordSubmittedTask(
                        workType: .video,
                        title: "《\(snapshot.title)》短剧成片 (\(rendered)/\(total)镜)",
                        prompt: snapshot.premise,
                        modelID: "wumind-drama-composer",
                        params: [
                            "dramaProjectID": snapshot.id.uuidString,
                            "renderedShots": "\(rendered)",
                            "totalShots": "\(total)",
                            "aspectRatio": snapshot.aspectRatio.rawValue,
                        ],
                        status: "in_progress",
                        progress: 95,
                        idempotencyKey: "drama-export-\(UUID().uuidString)",
                        syncToCloud: false
                    )
                    archived = WuMindWorksStore.shared.completeWork(
                        id: archiveItem.id,
                        title: "《\(snapshot.title)》短剧成片 (\(rendered)/\(total)镜)",
                        stagedMovie: movie,
                        assetMime: "video/mp4",
                        assetExtension: "mp4"
                    ) != nil
                    if !archived {
                        WuMindWorksStore.shared.failWork(id: archiveItem.id, errorMessage: "本机归档失败，请检查剩余存储空间。", syncToCloud: false)
                    }
                }
                guard archived else {
                    self.lastError = "已导出 MP4，但作品库未保存成功。请先分享存到文件，再检查可用空间。"
                    Haptics.warning()
                    return
                }
                let durText = String(format: "%.1f", summary.verifiedDurationSeconds)
                let resTag = "\(snapshot.resolution.shortLabel) \(snapshot.aspectRatio.shortLabel) (\(summary.resolutionLabel))"
                let durationCompliant = WuMindShortDramaEngine.isStrictMasterDurationCompliant(
                    actualSeconds: summary.verifiedDurationSeconds,
                    targetSeconds: snapshot.targetDurationSeconds
                )
                let qaCheck = WuMindShortDramaEngine.buildEpisodeQASummary(for: snapshot)
                if rendered == total && durationCompliant && qaCheck.failedShots == 0 {
                    self.lastNotice = "\(resTag) 完整成片导出完成（\(rendered)/\(total) 镜 · 实测 \(durText) 秒，符合严格目标 \(snapshot.targetDurationSeconds)±0.5s），已保存至本机作品库。"
                } else if rendered == total && !durationCompliant {
                    self.lastNotice = "\(resTag) 全镜已导出，但时长存在偏差（实测 \(durText) 秒 / 严格目标 \(snapshot.targetDurationSeconds)±0.5s），请在时间轴微调后重导。"
                } else {
                    self.lastNotice = "\(resTag) 粗剪 MP4 已导出（已纳入 \(rendered)/\(total) 镜 · 实测 \(durText) 秒），已保存至本机作品库。"
                }
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self, self.exportRunToken == myToken else { return }
                self.lastError = "导出 MP4 失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    func cancelActiveTask() {
        qaTask?.cancel()
        qaTask = nil
        isRunningQA = false
        qaProgressText = ""
        resumeTask?.cancel()
        resumeTask = nil
        isResumingPendingJobs = false
        for task in takeBatches.values { task.cancel() }
        takeBatches.removeAll()
        exportRunToken = UUID()
        storyboardTask?.cancel()
        storyboardTask = nil
        polishTask?.cancel()
        polishTask = nil
        shotTask?.cancel()
        shotTask = nil
        for (_, t) in shotTasksByID { t.cancel() }
        shotTasksByID.removeAll()
        shotRunTokens.removeAll()
        batchShootTask?.cancel()
        batchShootTask = nil
        keyframeBatchTask?.cancel()
        keyframeBatchTask = nil
        fullPipelineTask?.cancel()
        fullPipelineTask = nil
        exportTask?.cancel()
        exportTask = nil
        publishRun = UUID()
        platformCopyTask?.cancel()
        platformCopyTask = nil
        isPolishingPlatformCopy = false
        publishTask?.cancel()
        publishTask = nil
        auditionTask?.cancel()
        auditionTask = nil
        auditionPlayer?.stop()
        auditioningTargetID = nil
        isGeneratingStoryboard = false
        isGeneratingAllKeyframes = false
        keyframeBatchProgressText = ""
        isBatchShooting = false
        isRunningFullPipeline = false
        isPolishingScript = false
        batchProgressText = ""
        activeShotGenerationID = nil
        activeShotProgress = nil
        activeShotProgressByID.removeAll()
        isExportingMP4 = false
        isRunningPublishBatch = false
        forceEndBackgroundProtection()
    }

    // MARK: - Persistence & Background Protection

    /// Off-main, latest-wins writer: storyboard edits no longer encode + fsync the whole project on MainActor.
    private static let diskWriter = WuMindCoalescingFileWriter(label: "com.kriswu.wumind.shortdrama.io")

    func persistProject() {
        // URL is resolved now (on MainActor) so a later account switch can never redirect this write.
        guard let url = Self.projectJSONURL(ownerID: activeOwnerID, create: true) else { return }
        Self.upsertEpisode(project, into: &episodes)
        let snapshot = project
        let episodesSnapshot = episodes
        Self.diskWriter.write(to: url, options: [.atomic, .completeFileProtection]) {
            try JSONEncoder().encode(snapshot)
        }
        if let seriesURL = Self.seriesJSONURL(ownerID: activeOwnerID, create: true) {
            Self.diskWriter.write(to: seriesURL, options: [.atomic, .completeFileProtection]) {
                try JSONEncoder().encode(episodesSnapshot)
            }
        }
    }

    private static func loadSavedEpisodes(ownerID: String, fallback: WuMindShortDramaProject) -> [WuMindShortDramaProject] {
        diskWriter.flush()
        var list: [WuMindShortDramaProject] = []
        if let url = seriesJSONURL(ownerID: ownerID, create: false),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([WuMindShortDramaProject].self, from: data) {
            list = decoded
        }
        upsertEpisode(fallback, into: &list)
        return list
    }

    private static func loadSavedProject(ownerID: String? = nil) -> WuMindShortDramaProject? {
        diskWriter.flush()
        let owner = ownerID ?? WuMindAccountScopeRegistry.shared.activeOwnerID
        if let url = projectJSONURL(ownerID: owner, create: false),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: data) {
            return decoded
        }
        // One-time legacy fallback strictly for original local owner
        if owner == "local",
           let legacyData = try? Data(contentsOf: legacyRootDir().appendingPathComponent("current_project.json")),
           let decoded = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: legacyData) {
            return decoded
        }
        return nil
    }

    private static func legacyRootDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("WuMindShortDrama", isDirectory: true)
    }

    private static func rootDir(ownerID: String? = nil, create: Bool) -> URL {
        WuMindAccountScopeRegistry.shared.moduleDirectoryURL(
            moduleName: "WuMindShortDrama",
            ownerID: ownerID,
            create: create
        )
    }

    private static func projectJSONURL(ownerID: String? = nil, create: Bool) -> URL? {
        rootDir(ownerID: ownerID, create: create).appendingPathComponent("current_project.json")
    }

    private static func seriesJSONURL(ownerID: String? = nil, create: Bool) -> URL? {
        rootDir(ownerID: ownerID, create: create).appendingPathComponent("short_drama_series_v1.json")
    }

    // MARK: - Character Asset Vault, 1080p Upgrade, Extend & Lip-Sync

    func importCharacterFromVault(_ asset: WuMindCharacterAsset) {
        let rawPortrait: String? = asset.primaryPortraitBase64.flatMap { str in
            let clean = str.components(separatedBy: ",").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return clean.isEmpty ? nil : clean
        }
        if let idx = project.characters.firstIndex(where: { $0.name == asset.name }) {
            let fullAppearance = [asset.appearancePrompt, asset.wardrobeNotes.isEmpty ? nil : "服装造型：\(asset.wardrobeNotes)"]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "；")
            if !fullAppearance.isEmpty {
                project.characters[idx].appearanceTag = fullAppearance
            }
            project.characters[idx].voicePreset = asset.voicePreset
            if let rawPortrait {
                project.characters[idx].referenceImageBase64 = rawPortrait
            }
        } else {
            var char = asset.toDramaCharacter()
            char.referenceImageBase64 = rawPortrait
            project.characters.append(char)
        }
        persistProject()
        lastNotice = "已从角色资产库导入「\(asset.name)」"
        Haptics.success()
    }

    func saveCharacterToVault(_ characterID: UUID) {
        guard let char = project.characters.first(where: { $0.id == characterID }) else { return }
        guard WuMindCharacterVaultStore.shared.importFromDramaCharacter(char) != nil else {
            lastNotice = nil
            lastError = "角色未存入资产库，请解锁设备并核对可用空间。"
            return
        }
        lastNotice = "已将「\(char.name)」存入跨项目角色资产库"
        Haptics.success()
    }

    func estimated1080pUpgradeCost(using chatStore: WuMindStore) -> (yuan: Double, upstreamUSD: Double, shotCount: Int) {
        let targets = project.shots.filter {
            $0.isRendered && ($0.preferredResolution ?? project.resolution) != .fhd1080
        }
        var totalYuan: Double = 0
        var totalUSD: Double = 0
        for shot in targets {
            if let m = resolvedManagedVideoModel(for: shot) {
                let allowed = m.supportedParams?.seconds ?? shot.preferredEngine.supportedDurations
                let secs = WuMindShortDramaEngine.recommendedGenerationDuration(
                    for: shot,
                    allowedDurations: allowed,
                    autoExtendForDialogue: !shot.userDidCustomTrim
                )
                let y = m.estimatedVideoCostYuan(seconds: secs, resolution: "1080p")
                let u = m.estimatedVideoUpstreamUSD(seconds: secs, resolution: "1080p")
                    ?? (y / ((m.fxUsdToCny ?? 7.25) * (m.markupMultiplier ?? 1.5)))
                totalYuan += y
                totalUSD += u
            }
        }
        return (totalYuan, totalUSD, targets.count)
    }

    func upgradeDraftShotsTo1080p() {
        let targetIDs = project.shots
            .filter { $0.isRendered && ($0.preferredResolution ?? project.resolution) != .fhd1080 }
            .map(\.id)
        guard !targetIDs.isEmpty, !isBatchShooting, permitsBatch(count: targetIDs.count) else { return }
        for idx in project.shots.indices where targetIDs.contains(project.shots[idx].id) {
            project.shots[idx].preferredResolution = .fhd1080
        }
        project.resolution = .fhd1080
        persistProject()
        shootBatchShots(targetIDs: targetIDs, label: "1080P 精修升档")
    }

    func extensionRate(for shot: WuMindDramaShot) -> Double? {
        let native = shot.activeTake?.upstreamRoute == "kling_official"
        let original = WuMindStore.shared.enabledManagedVideoModels.first { $0.id == shot.activeTake?.modelID }
        let pricing = native ? original : (resolvedManagedVideoModel(for: shot) ?? original)
        guard pricing != nil || native else { return nil }
        return max(0.01, pricing?.perSecondYuan(forResolution: (shot.preferredResolution ?? project.resolution).rawValue) ?? 0.9189)
    }

    func extendShot(
        shotID: UUID,
        prompt extendPrompt: String,
        extraSeconds: Int,
        lastFrameDataURI: String?
    ) async -> String? {
        let prompt = extendPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return await runShotEdit(shotID: shotID, text: prompt, extraSeconds: max(4, min(10, extraSeconds)),
                                 lastFrame: lastFrameDataURI, lipSync: nil)
    }

    func applyLipSync(
        shotID: UUID,
        dialogue: String,
        voiceID: String,
        voiceSpeed: Double
    ) async -> String? {
        let text = dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "请输入对口型台词。" }
        return await runShotEdit(shotID: shotID, text: text, extraSeconds: 0,
                                 lastFrame: nil, lipSync: (voiceID, voiceSpeed))
    }

    /// A continuation belongs to a new timeline shot. Persist that destination before sending
    /// so the same recovery code can install the take after cancellation or process termination.
    private func runShotEdit(shotID: UUID, text: String, extraSeconds: Int, lastFrame: String?,
                             lipSync: (voice: String, speed: Double)?) async -> String? {
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else { return "请先启用内置视频网关。" }
        guard let shot = project.shots.first(where: { $0.id == shotID }) else { return "未找到目标镜头。" }
        let extensionPrefix = "drama-ext-\(shotID.uuidString)-"
        guard !shot.hasPendingVideo, !project.shots.contains(where: { $0.pendingIdempotencyKey?.hasPrefix(extensionPrefix) == true }),
              shotRunTokens[shotID] == nil, shotTasksByID[shotID] == nil, takeBatches[shotID] == nil else {
            return "此镜头已有任务，请在分镜页恢复原任务，避免重复扣费。"
        }
        let isExtension = lipSync == nil
        let sourceID = shot.activeTake?.gatewayJobID
        guard isExtension || sourceID?.isEmpty == false else { return "请先选择可在原网关查询的视频，再执行对口型。" }
        let targetID = isExtension ? UUID() : shotID
        let key = (isExtension ? extensionPrefix : "drama-lip-") + UUID().uuidString
        let prompt = text.isEmpty ? "自然延续上一镜头动作、光影与构图：\(shot.visualPrompt)" : text
        let resolution = shot.preferredResolution ?? project.resolution
        let aspect = project.aspectRatio.rawValue
        let owner = activeOwnerID, pid = project.id, gateway = store.gatewayBaseURL
        let session = store.managedSessionID, account = store.managedAccountID
        let run = UUID()
        shotRunTokens[shotID] = run
        shotRunTokens[targetID] = run
        defer {
            if shotRunTokens[shotID] == run { shotRunTokens[shotID] = nil }
            if shotRunTokens[targetID] == run { shotRunTokens[targetID] = nil }
        }

        @MainActor func sameSession() -> Bool {
            activeOwnerID == owner && project.id == pid && store.gatewayBaseURL == gateway &&
            store.managedAccountID == account && store.managedSessionID == session && store.channel == .managed
        }
        @MainActor func checkCurrent(_ token: String) throws {
            try Task.checkCancellation()
            guard sameSession(), store.managedSessionToken == token, shotRunTokens[shotID] == run,
                  shotRunTokens[targetID] == run,
                  project.shots.contains(where: { $0.id == shotID && $0.activeTakeID == shot.activeTakeID }) else {
                throw CancellationError()
            }
        }
        let works = WuMindWorksStore.shared
        let client = WuMindGatewayClient()
        var workID: String?
        var attempted = false
        var acceptedID: String?
        var confirmedFailure = false
        do {
            let token = try await store.ensureManagedAccount()
            try checkCurrent(token)
            guard let origin = WuMindManagedVideoSubmission(gateway: gateway, accountID: account, idempotencyKey: key),
                  Self.projectJSONURL(ownerID: owner, create: true) != nil,
                  Self.seriesJSONURL(ownerID: owner, create: true) != nil else {
                return "无法保存提交记录，已暂停。"
            }
            // Match the billing basis of the native gateway routes. Lip-sync bills the
            // source job's seconds, even if the timeline has since been trimmed.
            let model = resolvedManagedVideoModel(for: shot)
            let modelID: String
            let seconds: Int
            let estimate: Double
            if isExtension {
                let native = shot.activeTake?.upstreamRoute == "kling_official"
                let original = store.enabledManagedVideoModels.first { $0.id == shot.activeTake?.modelID }
                let priceModel = native ? original : (model ?? original)
                guard priceModel != nil || native else { return "无法确认续写价格，请先选择可用视频模型。" }
                modelID = priceModel?.id ?? shot.activeTake?.modelID ?? "extend"
                seconds = extraSeconds
                guard let rate = extensionRate(for: shot) else { return "无法核对费用，请稍后重试。" }
                estimate = rate * Double(seconds)
            } else {
                modelID = "kling-lip-sync"
                if let billed = shot.activeTake?.billedSeconds, billed > 0 {
                    seconds = max(5, billed)
                } else if let sourceID {
                    let source = try await client.fetchManagedVideoStatus(gatewayURL: gateway, userToken: token, jobID: sourceID)
                    try checkCurrent(token)
                    guard source.id == sourceID, source.isCompleted, let billed = Int(source.seconds ?? ""), billed > 0 else {
                        return "无法核实原视频计费时长，请稍后重试。"
                    }
                    seconds = max(5, billed)
                } else { return "没有可用的原视频任务号。" }
                estimate = 0.65 * Double(seconds)
            }
            let hold = try reserveCost(estimate)
            defer { budget.release(hold) }
            guard let idx = project.shots.firstIndex(where: { $0.id == shotID && !$0.hasPendingVideo }) else {
                return "原镜头已改变，未提交。"
            }
            if isExtension {
                let next = WuMindDramaShot(id: targetID, title: "\(shot.title) · 续写", cameraFraming: shot.cameraFraming,
                    cameraMovement: shot.cameraMovement, sceneSetting: shot.sceneSetting, actionBeat: prompt,
                    emotionTone: shot.emotionTone, sfxCue: shot.sfxCue, storyBeatTag: shot.storyBeatTag,
                    visualPrompt: prompt, dialogue: "", subtitleText: "", characterID: shot.characterID,
                    durationSeconds: Double(seconds), preferredEngine: shot.preferredEngine,
                    preferredManagedModelID: modelID, preferredResolution: resolution)
                project.shots.insert(next, at: idx + 1)
            }
            let dest = isExtension ? idx + 1 : idx
            let work = works.recordSubmittedTask(workType: .video, title: project.shots[dest].title,
                prompt: prompt, modelID: modelID,
                params: ["channel": "managed", "dramaProjectID": pid.uuidString, "shotID": targetID.uuidString,
                         "seconds": String(seconds), "resolution": resolution.rawValue, "aspectRatio": aspect],
                status: "queued", progress: 5, idempotencyKey: key, syncToCloud: false)
            workID = work.id
            let failures = Self.diskWriter.failedWrites
            @MainActor func receipt(_ amount: Double) -> WuMindDramaSubmission {
                WuMindDramaSubmission(origin: origin, workID: work.id, engine: shot.preferredEngine,
                    estimatedYuan: amount, prompt: prompt, usedReference: lastFrame != nil, usedKeyframe: lastFrame != nil)
            }
            project.shots[dest].pendingSubmission = receipt(estimate)
            project.shots[dest].pendingIdempotencyKey = key
            project.shots[dest].pendingModelID = modelID
            project.shots[dest].pendingRequestedSeconds = seconds
            project.shots[dest].pendingSubmittedAt = Date()
            budget.release(hold) // The durable receipt now holds the budget.
            persistProject()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Self.diskWriter.perform { done.resume() }
            }
            try checkCurrent(token)
            guard Self.diskWriter.failedWrites == failures,
                  project.shots.contains(where: { $0.id == targetID && $0.pendingIdempotencyKey == key }),
                  works.prepareManagedVideoSubmission(id: work.id, gateway: gateway, accountID: account, idempotencyKey: key)
            else { throw AIVideoToolError.generationFailed("提交记录未保存，未发出请求。") }

            attempted = true
            let job: WuMindManagedVideoJob
            if let lipSync {
                job = try await client.submitManagedVideoLipSync(gatewayURL: gateway, userToken: token, projectBudget: self.projectBudget(),
                    sourceJobID: sourceID, videoURL: nil, text: prompt, voiceID: lipSync.voice,
                    voiceSpeed: lipSync.speed, audioURL: nil, idempotencyKey: key)
            } else {
                job = try await client.submitManagedVideoExtend(gatewayURL: gateway, userToken: token, projectBudget: self.projectBudget(),
                    sourceJobID: sourceID, modelID: modelID, prompt: prompt, seconds: seconds,
                    resolution: resolution.rawValue, aspectRatio: aspect, lastFrameImage: lastFrame, idempotencyKey: key)
            }
            try checkCurrent(token)
            guard job.id.hasPrefix("VID-"), job.id.count > 4,
                  let current = project.shots.firstIndex(where: { $0.id == targetID && $0.pendingIdempotencyKey == key })
            else { throw WuMindGatewayClient.GatewayError.invalidResponse }
            acceptedID = job.id
            if job.isFailed {
                confirmedFailure = true
                throw AIVideoToolError.generationFailed(job.error ?? "云端已确认原任务失败。")
            }
            project.shots[current].pendingGatewayJobID = job.id
            project.shots[current].pendingSubmission = receipt(job.reservedYuan ?? estimate)
            persistProject()
            works.updateProgress(id: work.id, status: "in_progress", progress: job.progress ?? 10, upstreamJobID: job.id,
                                 videoJobOrigin: .init(gateway: gateway, accountID: account, jobID: job.id))

            // Hand off the target lock to recoverShot. It alone installs the take and
            // records actual spend, whether resumed now or after a cold start.
            shotRunTokens[targetID] = nil
            for _ in 0..<200 {
                guard sameSession(), store.managedSessionToken == token, !Task.isCancelled,
                      project.shots.contains(where: { $0.id == targetID && $0.pendingIdempotencyKey == key }) else {
                    throw CancellationError()
                }
                let installed = await recoverShot(targetID)
                guard sameSession(), store.managedSessionToken == token else { return "账号已切换，请回原账号恢复查询。" }
                if installed {
                    exportedMP4URL = nil
                    lastExportSummary = nil
                    lastNotice = isExtension ? "已完成续写并插入时间线。" : "已完成对口型精修。"
                    Haptics.success()
                    try? await store.refreshManagedAccount()
                    return nil
                }
                if let error = shotErrorByID[targetID] {
                    if !project.shots.contains(where: { $0.id == targetID && $0.pendingIdempotencyKey == key }) { return error }
                    break
                }
                try await Task.sleep(nanoseconds: 3_000_000_000)
            }
            throw AIVideoToolError.generationFailed("请在分镜页恢复查询原任务。")
        } catch {
            guard sameSession() else { return "账号、网关或项目已切换，请回原项目核对任务。" }
            guard let workID,
                  let target = project.shots.firstIndex(where: { $0.id == targetID && $0.pendingIdempotencyKey == key })
            else { return error.localizedDescription }
            if !attempted || confirmedFailure || (acceptedID == nil && WuMindManagedVideoSubmission.isDefinitiveRejection(error)) {
                if isExtension { project.shots.remove(at: target) } else { project.shots[target].clearPendingVideo() }
                persistProject()
                works.failWork(id: workID, errorMessage: error.localizedDescription, syncToCloud: false)
                return error.localizedDescription
            }
            let message = "原任务待确认，请在分镜页恢复查询，避免重复扣费。"
            works.markStatusUnconfirmed(id: workID, upstreamJobID: acceptedID, message: message)
            shotErrorByID[targetID] = message
            return message
        }
    }

    // MARK: - P1/P2 Director Controls (Multi-Element, Keyframe Swap/Chain, Batch Draw, Star/Prune, BGM & Export Preset)

    func addExtraReferenceImage(base64: String, for shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let clean = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if project.shots[idx].extraReferenceImagesBase64.count >= 4 {
            lastNotice = "单镜最多绑定 4 张多主体要素参考图。"
            return
        }
        project.shots[idx].extraReferenceImagesBase64.append(clean)
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func removeExtraReferenceImage(at index: Int, for shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }),
              project.shots[idx].extraReferenceImagesBase64.indices.contains(index) else { return }
        project.shots[idx].extraReferenceImagesBase64.remove(at: index)
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func swapFirstAndLastFrame(for shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let first = project.shots[idx].keyframeImageBase64
        project.shots[idx].keyframeImageBase64 = project.shots[idx].endKeyframeImageBase64
        project.shots[idx].endKeyframeImageBase64 = first
        project.updatedAt = Date()
        persistProject()
        Haptics.tap()
    }

    func inheritPreviousShotLastFrame(for shotID: UUID) {
        guard let idx = project.shots.firstIndex(where: { $0.id == shotID }), idx > 0 else {
            lastError = "第 1 镜没有上一镜可继承尾帧。"
            return
        }
        let prevShot = project.shots[idx - 1]
        guard let prevTake = prevShot.activeTake, let videoURL = mediaURL(for: prevTake) else {
            lastError = "上一镜尚未出片，请先生成上一镜视频后再继承尾帧。"
            return
        }
        Task { @MainActor [weak self] in
            let asset = AVURLAsset(url: videoURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 960, height: 960)
            let dur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? prevTake.durationSeconds
            let targetTime = CMTime(seconds: max(0.0, dur - 0.08), preferredTimescale: 600)
            do {
                let cgImg: CGImage
                if #available(iOS 16.0, *) {
                    cgImg = try await gen.image(at: targetTime).image
                } else {
                    cgImg = try gen.copyCGImage(at: targetTime, actualTime: nil)
                }
                let uiImg = UIImage(cgImage: cgImg)
                guard let jpeg = uiImg.jpegData(compressionQuality: 0.85)?.base64EncodedString() else { return }
                guard let self, let liveIdx = self.project.shots.firstIndex(where: { $0.id == shotID }) else { return }
                self.project.shots[liveIdx].keyframeImageBase64 = jpeg
                self.project.updatedAt = Date()
                self.persistProject()
                self.lastNotice = "已提取上一镜尾帧作为本镜首帧，确保连贯衔接。"
                Haptics.success()
            } catch {
                self?.lastError = "提取上一镜尾帧失败：\(error.localizedDescription)"
            }
        }
    }

    func toggleStarTake(shotID: UUID, takeID: UUID) {
        guard let sIdx = project.shots.firstIndex(where: { $0.id == shotID }),
              let tIdx = project.shots[sIdx].takes.firstIndex(where: { $0.id == takeID }) else { return }
        project.shots[sIdx].takes[tIdx].isStarred.toggle()
        project.updatedAt = Date()
        persistProject()
        Haptics.select()
    }

    func pruneUnstarredTakes(shotID: UUID) {
        guard let sIdx = project.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let shot = project.shots[sIdx]
        guard canReplaceShot(shotID), !isExportingMP4, !isRunningPublishBatch else { return }
        let activeID = shot.activeTake?.id
        let keepIDs = Set(shot.takes.filter { $0.isStarred || $0.id == activeID }.map(\.id))
        let removed = shot.takes.filter { !keepIDs.contains($0.id) }
        guard !removed.isEmpty else {
            lastNotice = "没有可清理的未标星废片。"
            return
        }
        let dir = Self.projectMediaDir(projectID: project.id, create: false)
        var retained = project
        retained.shots[sIdx].takes.removeAll { !keepIDs.contains($0.id) }
        var protected = retained.referencedMedia
        for snapshot in retained.snapshots {
            guard let saved = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: snapshot.projectJSONData) else {
                lastError = "有快照无法核对，已暂停清理。"
                return
            }
            protected.formUnion(saved.referencedMedia)
        }
        let obsolete = Set(removed.flatMap(\.mediaFilenames)).subtracting(protected)
        project = retained
        for filename in obsolete where !filename.isEmpty && !filename.contains("/") && !filename.hasPrefix(".") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(filename))
        }
        project.updatedAt = Date()
        persistProject()
        lastNotice = "已清理 \(removed.count) 个未标星版本。快照引用的文件已保留。"
        Haptics.success()
    }

    private func permitsBatch(count: Int) -> Bool {
        guard count > 1 else { return true }
        guard !isUpdatingBudget, let cap = project.budgetCapYuan, cap.isFinite, cap > shownSpentYuan + outstandingBudgetYuan else {
            lastError = "批量拍摄需要剩余预算。请在分镜页设置本集上限，也可以先试拍一镜。"
            return false
        }
        return true
    }

    func shootBatchTakes(shotID: UUID, count: Int) {
        guard permitsBatch(count: max(2, count)) else { return }
        guard let shot = project.shots.first(where: { $0.id == shotID }) else { return }
        guard takeBatches[shotID] == nil, shotRunTokens[shotID] == nil, shotTasksByID[shotID] == nil,
              !shot.hasPendingVideo else { lastError = "请先查询或完成原任务。"; return }
        let clamped = max(2, min(4, count))
        let pid = project.id, owner = activeOwnerID, store = WuMindStore.shared
        let channel = store.channel, gateway = store.gatewayBaseURL, account = store.managedAccountID
        lastError = nil
        lastNotice = "正在依次生成 \(clamped) 个版本…"
        takeBatches[shotID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.takeBatches[shotID] = nil } }
            var successCount = 0
            for i in 1...clamped {
                guard !Task.isCancelled, self.project.id == pid, self.activeOwnerID == owner,
                      store.channel == channel, store.gatewayBaseURL == gateway, store.managedAccountID == account else { return }
                let ok = await self.executeSingleShot(
                    shotID: shotID,
                    engine: shot.preferredEngine,
                    preferredManagedModelID: shot.preferredManagedModelID,
                    reshootInstruction: "抽卡版本 \(i)/\(clamped)",
                    keepDialogueAndVoice: true,
                    updatedDialogue: nil,
                    suppressGlobalError: true
                )
                guard !Task.isCancelled else { return }
                guard ok else {
                    self.lastError = self.shotErrorByID[shotID] ?? "生成中断，后续版本已暂停。"
                    break
                }
                successCount += 1
            }
            self.lastNotice = "「\(shot.title)」抽卡完成：成功 \(successCount)/\(clamped) 版，可点击 ★ 标星留存最佳画面。"
            if successCount > 0 { Haptics.success() } else { Haptics.warning() }
        }
    }

    func setBGMPreset(_ preset: WuMindDramaBGMPreset) {
        project.bgmTrackPreset = preset
        project.updatedAt = Date()
        exportedMP4URL = nil
        lastExportSummary = nil
        persistProject()
        Haptics.select()
    }

    func importCustomBGM(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
        let filename = "bgm_custom.\(ext)"
        let dir = Self.projectMediaDir(projectID: project.id, create: true)
        let dest = dir.appendingPathComponent(filename)
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: url, to: dest)
            project.bgmCustomFilename = filename
            project.bgmTrackPreset = .customAudio
            project.updatedAt = Date()
            exportedMP4URL = nil
            lastExportSummary = nil
            persistProject()
            lastNotice = "已导入自定义 BGM：\(url.lastPathComponent)"
            Haptics.success()
        } catch {
            lastError = "导入背景音乐失败：\(error.localizedDescription)"
            Haptics.warning()
        }
    }

    func setBGMVolume(_ value: Double) {
        project.bgmVolume = max(0.0, min(1.0, value))
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
    }

    func setBGMAutoDucking(_ enabled: Bool) {
        project.bgmAutoDucking = enabled
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
        Haptics.select()
    }

    func setKenBurnsEnabled(_ enabled: Bool) {
        project.kenBurnsEnabled = enabled
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
        Haptics.select()
    }

    func setShowSafeAreaGuides(_ enabled: Bool) {
        project.showSafeAreaGuides = enabled
        project.updatedAt = Date()
        persistProject()
        Haptics.select()
    }

    func setExportPreset(_ preset: WuMindDramaExportPreset) {
        project.exportPreset = preset
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
        Haptics.select()
    }

    static func projectMediaDir(projectID: UUID, create: Bool) -> URL {
        let dir = rootDir(create: create)
            .appendingPathComponent("Media", isDirectory: true)
            .appendingPathComponent(projectID.uuidString, isDirectory: true)
        if create {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    // MARK: - Multi-Platform Adaptation & Compliant Publishing

    func refreshMultiPlatformVariants(forceReset: Bool = false) {
        let fresh = WuMindMultiPlatformPublishEngine.buildVariants(
            from: project,
            douyinAccountName: douyinAccountName,
            douyinAuthorized: isDouyinAuthorized
        )
        if forceReset || publishVariants.count != WuMindPublishPlatform.allCases.count {
            publishVariants = fresh
        } else {
            let existingByPlatform = Dictionary(uniqueKeysWithValues: publishVariants.map { ($0.platform, $0) })
            publishVariants = fresh.map { built in
                guard let old = existingByPlatform[built.platform] else { return built }
                var merged = built
                merged.isSelected = old.isSelected
                merged.title = old.title
                merged.caption = old.caption
                merged.coverHeadline = old.coverHeadline
                merged.coverSubheadline = old.coverSubheadline
                merged.hashtags = old.hashtags
                merged.pinnedCommentSuggestion = old.pinnedCommentSuggestion
                merged.aiDisclosure = old.aiDisclosure
                merged.status = old.status
                merged.exportedMP4Filename = old.exportedMP4Filename
                merged.exportedCoverPNGFilename = old.exportedCoverPNGFilename
                return merged
            }
        }
        persistPublishVariants()
    }

    func updatePublishVariant(_ updated: WuMindPlatformPublishVariant) {
        guard let idx = publishVariants.firstIndex(where: { $0.platform == updated.platform }) else { return }
        publishVariants[idx] = updated
        persistPublishVariants()
    }

    func markVariantManuallyPublished(platform: WuMindPublishPlatform) {
        guard let idx = publishVariants.firstIndex(where: { $0.platform == platform }) else { return }
        publishVariants[idx] = WuMindMultiPlatformPublishEngine.markManuallyPublished(variant: publishVariants[idx])
        persistPublishVariants()
        Haptics.success()
    }

    func packageFileURL(filename: String?) -> URL? {
        guard let filename, !filename.isEmpty else { return nil }
        let url = Self.publishPackageDir(projectID: project.id, create: false)
            .appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func polishMultiPlatformCopy(using chatStore: WuMindStore) {
        guard !isPolishingPlatformCopy else { return }
        publishError = nil
        publishNotice = nil
        isPolishingPlatformCopy = true

        let snapshot = project
        let currentVariants = publishVariants
        let overrideModel = resolvedScriptModelID(using: chatStore)
        let owner = activeOwnerID
        platformCopyTask = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled { self?.isPolishingPlatformCopy = false }
            }
            do {
                guard let self, !Task.isCancelled, self.activeOwnerID == owner, self.project.id == snapshot.id else { return }
                let prompt = WuMindMultiPlatformPublishEngine.llmPolishPrompt(for: snapshot)
                let res = try await self.runDramaChat(chatStore,
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: "你是严谨的中文短剧多平台发行主编，只返回合法 JSON。",
                    deepThinking: false,
                    overrideModelID: overrideModel
                )
                guard !Task.isCancelled, self.activeOwnerID == owner, self.project.id == snapshot.id else { return }
                self.publishVariants = WuMindMultiPlatformPublishEngine.applyPolishedCopy(
                    rawOutput: res.answer,
                    onto: currentVariants
                )
                self.persistPublishVariants()
                self.publishNotice = "已用 Yong 为 5 个平台分别重写封面主标题、发布标题与话题标签。"
                Haptics.success()
            } catch {
                guard let self, !Task.isCancelled, self.activeOwnerID == owner, self.project.id == snapshot.id else { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.publishError = "润色未完成（\(msg)），当前保留可直接使用的 5 平台默认适配文案。"
                Haptics.warning()
            }
        }
    }

    /// Executes the single-confirmation multi-platform publish batch:
    /// - Douyin: renders Douyin front-hook MP4 + cover, and if authorized submits via official Douyin OpenAPI
    ///   (transitioning strictly to `.submittedForReview(itemID:)` or `.failed`, NEVER faking `.published`!).
    /// - Other platforms (or unauthorized Douyin): renders each platform's tailored MP4 + cover PNG + copy bundle
    ///   and transitions strictly to `.pendingManualPublish` (NEVER faking `.published`!).
    func executeMultiPlatformPublish(userInformedConsent: Bool) {
        guard !isRunningPublishBatch else { return }
        publishError = nil
        publishNotice = nil

        guard WuMindShortDramaEngine.renderedShotCount(for: project) > 0 else {
            publishError = "当前没有任何已出片镜头，无法生成平台发布 MP4。请先至少拍摄 1 个镜头。"
            Haptics.warning()
            return
        }

        do {
            try WuMindMultiPlatformPublishEngine.validateBatchConfirmation(
                variants: publishVariants,
                userAcknowledgedSubmissionAndAI: userInformedConsent
            )
        } catch {
            publishError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.warning()
            return
        }

        isRunningPublishBatch = true
        publishBatchStatus = "正在为所选平台逐一生成专属剪辑版与封面…"
        beginBackgroundProtection(name: "WuMindMultiPlatformPublish")

        let baseProject = project
        let selectedVariants = publishVariants.filter(\.isSelected)
        let mediaDir = Self.projectMediaDir(projectID: baseProject.id, create: true)
        let pkgDir = Self.publishPackageDir(projectID: baseProject.id, create: true)
        let dyOpenID = Keychain.douyinOpenID
        let dyAccessToken = Keychain.douyinAccessToken
        // Re-export is offline. Paid voice tracks are prepared once on the selected take.

        let owner = activeOwnerID, run = UUID()
        publishRun = run
        publishTask = Task { @MainActor [weak self] in
            defer {
                if self?.publishRun == run {
                    self?.isRunningPublishBatch = false
                    self?.publishBatchStatus = ""
                    self?.endBackgroundProtection()
                }
            }
            guard let self, self.publishRun == run, !Task.isCancelled else { return }
            @MainActor func stillActive() -> Bool {
                !Task.isCancelled && self.publishRun == run && self.activeOwnerID == owner && self.project.id == baseProject.id
            }
            var submittedCount = 0
            var manualCount = 0
            var failedCount = 0

            for (step, variant) in selectedVariants.enumerated() {
                guard stillActive() else { return }
                let platformName = variant.platform.displayName
                await MainActor.run { [weak self] in
                    self?.publishBatchStatus = "(\(step + 1)/\(selectedVariants.count)) 正在生成「\(platformName)」专属剪辑 MP4 与封面…"
                }

                let adaptedProject = variant.cutPlan.adaptedProject(from: baseProject)
                let mp4Filename = "\(variant.platform.rawValue)_\(baseProject.id.uuidString.prefix(6)).mp4"
                let coverFilename = "\(variant.platform.rawValue)_cover_\(baseProject.id.uuidString.prefix(6)).png"
                let mp4Dest = pkgDir.appendingPathComponent(mp4Filename)
                let coverDest = pkgDir.appendingPathComponent(coverFilename)

                do {
                    // 1. Export platform-tailored MP4 with CAC explicit AI watermark & implicit metadata
                    let exportedTempURL = try await WuMindShortDramaComposer.exportVerticalMP4(
                        project: adaptedProject,
                        mediaDirectory: mediaDir,
                        aiDisclosure: variant.aiDisclosure,
                        filenamePrefix: variant.platform.rawValue,
                        gatewayURL: nil,
                        gatewayUserToken: nil
                    ) { [weak self] stage in
                        let store = self
                        await MainActor.run {
                            guard store?.publishRun == run else { return }
                            store?.publishBatchStatus = "「\(platformName)」\(stage)"
                        }
                    }
                    guard stillActive() else { return }
                    var current = self.project
                    current.actualSpentYuan = baseProject.actualSpentYuan
                    current.updatedAt = baseProject.updatedAt
                    guard current == baseProject else {
                        self.publishError = "剪辑内容已变化，已暂停发布，请检查后重新确认。"
                        return
                    }
                    try? FileManager.default.removeItem(at: mp4Dest)
                    try FileManager.default.moveItem(at: exportedTempURL, to: mp4Dest)

                    // 2. Render platform-tailored cover PNG (3:4 XHS / 16:9 Bilibili / 9:16 Douyin-KS-WeChat)
                    try WuMindShortDramaComposer.renderPlatformCoverPNG(
                        variant: variant,
                        project: baseProject,
                        to: coverDest
                    )

                    // 3. Branch honestly by verified platform capability
                    if variant.platform == .douyin,
                       let openID = dyOpenID, !openID.isEmpty,
                       let token = dyAccessToken, !token.isEmpty {
                        await MainActor.run { [weak self] in
                            self?.publishBatchStatus = "正在通过抖音官方接口提交审核（需用户知情授权）…"
                        }
                        guard stillActive() else { return }
                        let mp4Data = try Data(contentsOf: mp4Dest, options: [.mappedIfSafe])
                        do {
                            let receipt = try await DouyinOfficialPublishClient().submitForReview(.init(
                                openID: openID,
                                accessToken: token,
                                mp4Data: mp4Data,
                                titleAndHashtagsText: "\(variant.title) " + variant.hashtags.map { $0.hasPrefix("#") ? $0 : "#\($0)" }.joined(separator: " "),
                                aiDisclosure: variant.aiDisclosure,
                                userInformedConsent: userInformedConsent
                            ))
                            var updated = WuMindMultiPlatformPublishEngine.applyDirectSubmitOutcome(
                                variant: variant,
                                itemID: receipt.itemID,
                                errorMessage: nil
                            )
                            updated.exportedMP4Filename = mp4Filename
                            updated.exportedCoverPNGFilename = coverFilename
                            await MainActor.run { [weak self] in
                                guard self?.publishRun == run, self?.project.id == baseProject.id else { return }
                                self?.updatePublishVariant(updated)
                            }
                            submittedCount += 1
                        } catch {
                            let errMsg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                            var updated = WuMindMultiPlatformPublishEngine.applyDirectSubmitOutcome(
                                variant: variant,
                                itemID: nil,
                                errorMessage: errMsg
                            )
                            updated.exportedMP4Filename = mp4Filename
                            updated.exportedCoverPNGFilename = coverFilename
                            await MainActor.run { [weak self] in
                                guard self?.publishRun == run, self?.project.id == baseProject.id else { return }
                                self?.updatePublishVariant(updated)
                            }
                            failedCount += 1
                        }
                    } else {
                        let updated = WuMindMultiPlatformPublishEngine.applyPackageReadyOutcome(
                            variant: variant,
                            mp4Filename: mp4Filename,
                            coverPNGFilename: coverFilename
                        )
                        await MainActor.run { [weak self] in
                            guard self?.publishRun == run, self?.project.id == baseProject.id else { return }
                            self?.updatePublishVariant(updated)
                        }
                        manualCount += 1
                    }
                } catch {
                    let errMsg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    let updated = WuMindMultiPlatformPublishEngine.applyPackageReadyOutcome(
                        variant: variant,
                        mp4Filename: nil,
                        coverPNGFilename: nil,
                        errorMessage: errMsg
                    )
                    await MainActor.run { [weak self] in
                        guard self?.publishRun == run, self?.project.id == baseProject.id else { return }
                        self?.updatePublishVariant(updated)
                    }
                    failedCount += 1
                }
            }

            await MainActor.run { [weak self] in
                guard let self, self.publishRun == run, self.project.id == baseProject.id else { return }
                var summaryParts: [String] = []
                if submittedCount > 0 { summaryParts.append("抖音已提交审核 \(submittedCount) 条") }
                if manualCount > 0 { summaryParts.append("待手动发布包 \(manualCount) 份已备齐") }
                if failedCount > 0 { summaryParts.append("失败 \(failedCount) 项（可看明细重试）") }
                self.publishNotice = summaryParts.isEmpty ? "批处理已完成。" : summaryParts.joined(separator: " · ")
                if failedCount > 0 { Haptics.warning() } else { Haptics.success() }
            }
        }
    }

    private func persistPublishVariants() {
        let url = Self.publishVariantsURL(projectID: project.id, create: true)
        let snapshot = publishVariants
        Self.diskWriter.write(to: url, options: [.atomic, .completeFileProtection]) {
            try JSONEncoder().encode(snapshot)
        }
    }

    private static func loadSavedPublishVariants(projectID: UUID) -> [WuMindPlatformPublishVariant]? {
        diskWriter.flush()
        let url = publishVariantsURL(projectID: projectID, create: false)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([WuMindPlatformPublishVariant].self, from: data) else {
            return nil
        }
        return decoded
    }

    private static func publishVariantsURL(projectID: UUID, create: Bool) -> URL {
        publishPackageDir(projectID: projectID, create: create).appendingPathComponent("variants.json")
    }

    private static func publishPackageDir(projectID: UUID, create: Bool) -> URL {
        let dir = rootDir(create: create)
            .appendingPathComponent("PublishPackages", isDirectory: true)
            .appendingPathComponent(projectID.uuidString, isDirectory: true)
        if create {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // Platform variants are re-generated from the project: exclude from iCloud backup.
            WuMindStorageGovernance.setExcludedFromBackup(true, at: dir.deletingLastPathComponent())
        }
        return dir
    }

    private func beginBackgroundProtection(name: String) {
        backgroundProtectionCount += 1
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor [weak self] in
                self?.forceEndBackgroundProtection()
            }
        }
    }

    private func endBackgroundProtection() {
        backgroundProtectionCount = max(0, backgroundProtectionCount - 1)
        if backgroundProtectionCount == 0 {
            forceEndBackgroundProtection()
        }
    }

    private func forceEndBackgroundProtection() {
        backgroundProtectionCount = 0
        if backgroundTaskID != .invalid {
            let id = backgroundTaskID
            backgroundTaskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }
}

// MARK: - On-Device 9:16 Multi-Track MP4 Composer (Video + Voiceover + Burned-In Subtitles)

enum WuMindShortDramaComposer {
    enum ComposerError: LocalizedError {
        case emptyShots
        case noRenderedShots
        case exportSessionUnavailable
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptyShots: return "当前没有可导出的镜头。"
            case .noRenderedShots: return "当前没有已出片镜头，请先生成至少 1 个镜头再导出 MP4。剧本请复制 Markdown。"
            case .exportSessionUnavailable: return "系统未能初始化 MP4 导出器。"
            case .exportFailed(let detail): return detail
            }
        }
    }

    /// Exports a real 9:16 H.264 MP4 strictly from rendered takes (skipping unrendered shots cleanly),
    /// optional Gateway Neural TTS voiceover with real AVMutableAudioMix ducking,
    /// burned-in subtitles aligned to the rendered timeline, explicit AI-generated disclosure badge, and implicit MP4 metadata.
    @MainActor
    static func exportVerticalMP4(
        project: WuMindShortDramaProject,
        mediaDirectory: URL,
        aiDisclosure: WuMindAIGeneratedDisclosure = WuMindAIGeneratedDisclosure(),
        filenamePrefix: String? = nil,
        gatewayURL: String? = nil,
        gatewayUserToken: String? = nil,
        onProgress: @escaping @Sendable (String) async -> Void
    ) async throws -> URL {
        try await exportVerticalMP4WithSummary(
            project: project,
            mediaDirectory: mediaDirectory,
            aiDisclosure: aiDisclosure,
            filenamePrefix: filenamePrefix,
            gatewayURL: gatewayURL,
            gatewayUserToken: gatewayUserToken,
            onProgress: onProgress
        ).url
    }

    static func generatePresetBGMFile(
        preset: WuMindDramaBGMPreset,
        durationSeconds: Double,
        outputURL: URL
    ) -> Bool {
        guard preset != .none, preset != .customAudio, durationSeconds > 0.5 else { return false }
        let sampleRate = 22_050
        let totalSamples = Int(min(240.0, durationSeconds + 1.0) * Double(sampleRate))
        guard totalSamples > 0 else { return false }

        let freqs: [Double]
        let pulseHz: Double
        switch preset {
        case .suspensePulse:
            freqs = [55.0, 82.41, 110.0, 130.81] // dark A minor drone
            pulseHz = 1.6
        case .urbanCinema:
            freqs = [110.0, 164.81, 220.0, 261.63]
            pulseHz = 0.5
        case .warmAcoustic:
            freqs = [130.81, 196.0, 246.94, 293.66]
            pulseHz = 0.35
        case .sciFiAmbient:
            freqs = [73.42, 110.0, 146.83, 220.0]
            pulseHz = 0.25
        case .none, .customAudio:
            return false
        }

        var pcm = Data(capacity: 44 + totalSamples * 2)
        func appendLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
        }
        let dataBytes = UInt32(totalSamples * 2)
        pcm.append(contentsOf: "RIFF".utf8)
        appendLE(dataBytes + 36)
        pcm.append(contentsOf: "WAVEfmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(UInt16(1))
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(sampleRate * 2))
        appendLE(UInt16(2))
        appendLE(UInt16(16))
        pcm.append(contentsOf: "data".utf8)
        appendLE(dataBytes)

        let fadeSamples = min(sampleRate * 2, totalSamples / 6)
        for i in 0..<totalSamples {
            let t = Double(i) / Double(sampleRate)
            var sum = 0.0
            for (idx, f) in freqs.enumerated() {
                let detune = 1.0 + Double(idx) * 0.002
                sum += sin(2.0 * .pi * f * detune * t) * (idx == 0 ? 0.42 : 0.16)
            }
            let pulse = 0.72 + 0.28 * sin(2.0 * .pi * pulseHz * t)
            let fadeIn = fadeSamples > 0 ? min(1.0, Double(i) / Double(fadeSamples)) : 1.0
            let fadeOut = fadeSamples > 0 ? min(1.0, Double(totalSamples - 1 - i) / Double(fadeSamples)) : 1.0
            let sample = max(-1.0, min(1.0, sum * pulse * fadeIn * fadeOut * 0.35))
            appendLE(Int16(sample * 32_767.0))
        }
        do {
            try pcm.write(to: outputURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Exports a real 9:16 H.264 MP4 preserving 100% of every rendered clip unless the user explicitly trimmed it,
    /// using alternating A/B video tracks for transitions, real measured CMTime segment alignment for subtitles,
    /// safe AAC audio clamping, optional BGM auto-ducking & Ken Burns zoom, and post-export duration verification.
    @MainActor
    static func exportVerticalMP4WithSummary(
        project: WuMindShortDramaProject,
        mediaDirectory: URL,
        aiDisclosure: WuMindAIGeneratedDisclosure = WuMindAIGeneratedDisclosure(),
        filenamePrefix: String? = nil,
        gatewayURL: String? = nil,
        gatewayUserToken: String? = nil,
        onProgress: @escaping @Sendable (String) async -> Void
    ) async throws -> WuMindShortDramaExportSummary {
        guard !project.shots.isEmpty else { throw ComposerError.emptyShots }
        let basePx = project.resolution.pixelSize(for: project.aspectRatio)
        let renderSize: CGSize = {
            if project.exportPreset == .ultra4K30 {
                return project.aspectRatio == .portrait9x16
                    ? CGSize(width: 2160, height: 3840)
                    : (project.aspectRatio == .landscape16x9 ? CGSize(width: 3840, height: 2160) : CGSize(width: 2160, height: 2160))
            }
            if project.exportPreset == .smooth1080p60 || project.exportPreset == .standard1080p30 {
                let targetShort = max(basePx.width, 1080)
                if project.aspectRatio == .portrait9x16 {
                    return CGSize(width: 1080, height: 1920)
                } else if project.aspectRatio == .landscape16x9 {
                    return CGSize(width: 1920, height: 1080)
                }
                return CGSize(width: targetShort, height: targetShort)
            }
            return CGSize(width: basePx.width, height: basePx.height)
        }()

        let tempWorkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wumind-drama-export-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempWorkDir) }

        let composition = AVMutableComposition()
        guard let videoTrackA = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let videoTrackB = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ComposerError.exportSessionUnavailable
        }
        let videoTracksPool = [videoTrackA, videoTrackB]
        let originalAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )
        let voiceoverTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        struct InsertedSegment {
            let trackIndex: Int
            let startTime: CMTime
            let endTime: CMTime
            let transform: CGAffineTransform
            let shotIndex: Int
        }

        var insertedSegments: [InsertedSegment] = []
        var renderedShots: [WuMindDramaShot] = []
        let duckRanges: [CMTimeRange] = []
        var cursor = CMTime.zero
        var lastAudioEnd = CMTime.zero
        let totalCount = project.shots.count
        var hasOriginalAudio = false
        var hasVoiceoverAudio = false
        let audioMode = project.audioMode
        let transitionStyle = project.transitionStyle
        var segmentTransitionBefore: [WuMindDramaTransitionStyle] = []

        for (index, shot) in project.shots.enumerated() {
            try Task.checkCancellation()
            guard let take = shot.activeTake else { continue }
            let clipURL = mediaDirectory.appendingPathComponent(take.videoFilename)
            guard FileManager.default.fileExists(atPath: clipURL.path) else { continue }

            await onProgress("1/3 正在处理第 \(index + 1)/\(totalCount) 镜完整画面与音轨…")

            let character = project.character(for: shot)
            let asset = AVURLAsset(url: clipURL)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard let srcVideo = videoTracks.first else { continue }

            let srcTimeRange: CMTimeRange
            if let loadedRange = try? await srcVideo.load(.timeRange) {
                srcTimeRange = loadedRange
            } else {
                let assetDur = try await asset.load(.duration)
                srcTimeRange = CMTimeRange(start: .zero, duration: assetDur)
            }
            let trackDurationSec = max(0.5, CMTimeGetSeconds(srcTimeRange.duration))

            // CRITICAL FIX: default to 100% of the actual rendered clip unless the user explicitly trimmed it!
            let startSec: Double
            let desiredDur: Double
            if shot.userDidCustomTrim {
                startSec = max(0.0, min(shot.trimStartSeconds, max(0.0, trackDurationSec - 0.5)))
                let requestedEnd = min(trackDurationSec, max(startSec + 0.5, shot.trimEndSeconds))
                desiredDur = max(0.5, requestedEnd - startSec)
            } else {
                startSec = 0.0
                desiredDur = trackDurationSec
            }

            let srcStart = CMTimeAdd(srcTimeRange.start, CMTime(seconds: startSec, preferredTimescale: 600))
            let maxAvail = CMTimeSubtract(CMTimeAdd(srcTimeRange.start, srcTimeRange.duration), srcStart)
            let requestedDurCM = CMTime(seconds: desiredDur, preferredTimescale: 600)
            let safeDurCM = CMTimeMinimum(requestedDurCM, maxAvail)
            guard CMTimeGetSeconds(safeDurCM) > 0.1 else { continue }
            let srcRange = CMTimeRange(start: srcStart, duration: safeDurCM)

            // Resolve smart/per-cut transition between previous rendered shot and this shot
            let cutStyleBefore: WuMindDramaTransitionStyle = {
                guard let prevShot = renderedShots.last else { return .hardCut }
                return WuMindShortDramaEngine.resolvedTransition(
                    from: prevShot,
                    to: shot,
                    projectDefault: transitionStyle
                )
            }()
            let cutTransSec = cutStyleBefore.durationSeconds
            // Alternate A/B video tracks so cross-dissolve transitions overlap seamlessly without black frames
            let useOverlap = (cutStyleBefore == .crossDissolve && !insertedSegments.isEmpty && cutTransSec > 0.05)
            let overlapCM: CMTime = {
                guard useOverlap, let prev = insertedSegments.last else { return .zero }
                let prevDur = CMTimeGetSeconds(CMTimeSubtract(prev.endTime, prev.startTime))
                let curDur = CMTimeGetSeconds(safeDurCM)
                let clamped = min(cutTransSec, min(prevDur, curDur) * 0.25)
                return clamped > 0.05 ? CMTime(seconds: clamped, preferredTimescale: 600) : .zero
            }()
            let insertAt = CMTimeSubtract(cursor, overlapCM)
            let trackIdx = insertedSegments.count % 2
            let targetTrack = videoTracksPool[trackIdx]

            let prevEnd = targetTrack.timeRange.end
            try targetTrack.insertTimeRange(srcRange, of: srcVideo, at: insertAt)
            let measuredEnd = targetTrack.timeRange.end
            let actualEnd: CMTime = (CMTimeCompare(measuredEnd, insertAt) > 0 && CMTimeCompare(measuredEnd, prevEnd) >= 0)
                ? CMTimeMinimum(measuredEnd, CMTimeAdd(insertAt, safeDurCM))
                : CMTimeAdd(insertAt, safeDurCM)
            let actualInsertedDur = CMTimeSubtract(actualEnd, insertAt)
            guard CMTimeGetSeconds(actualInsertedDur) > 0.1 else { continue }

            let naturalSize = try await srcVideo.load(.naturalSize)
            let preferredTransform = try await srcVideo.load(.preferredTransform)
            let fitTransform = aspectFillTransform(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                targetSize: renderSize
            )
            insertedSegments.append(InsertedSegment(
                trackIndex: trackIdx,
                startTime: insertAt,
                endTime: actualEnd,
                transform: fitTransform,
                shotIndex: renderedShots.count
            ))
            segmentTransitionBefore.append(cutStyleBefore)
            renderedShots.append(shot)

            let shotAudioMode: WuMindDramaAudioMode = shot.voiceoverEnabled ? (shot.preferredAudioMode ?? audioMode) : .nativeOnly
            let rawAudioURL: URL = {
                if let rawName = take.originalVideoFilename {
                    let candidate = mediaDirectory.appendingPathComponent(rawName)
                    if FileManager.default.fileExists(atPath: candidate.path) {
                        return candidate
                    }
                }
                return clipURL
            }()
            let audioInspectionURL = (shotAudioMode == .nativeOnly || (shotAudioMode == .smartAuto && !take.hasDubbedAudio && take.originalVideoFilename != nil))
                ? rawAudioURL
                : clipURL
            let clipAudible = await clipHasAudibleAudioTrack(url: audioInspectionURL)

            // Smart audio synthesis: avoid double-dubbing, avoid overlapping native & cloud audio, and allow switching back to raw native audio.
            let cleanDialogue = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasMultiBeats = shot.dialogueBeats.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let shouldSynthesizeDub: Bool = {
                guard (!cleanDialogue.isEmpty || hasMultiBeats), voiceoverTrack != nil else { return false }
                if take.hasDubbedAudio && shotAudioMode != .nativeOnly {
                    return shot.requiresSoundUpdate(in: project)
                }
                switch shotAudioMode {
                case .smartAuto:
                    return !clipAudible
                case .unifiedNeuralDubbing:
                    return !take.hasDubbedAudio
                case .nativeOnly:
                    return false
                }
            }()

            var insertedDubForShot = false
            if shouldSynthesizeDub, let voiceoverTrack {
                await onProgress("2/3 正在合成第 \(index + 1)/\(totalCount) 镜配音轨…")
                let preset = character?.voicePreset ?? .narrator
                let voInsertAt = CMTimeMaximum(insertAt, lastAudioEnd)
                let room = CMTimeSubtract(actualEnd, voInsertAt)
                let roomForShot = max(0.2, CMTimeGetSeconds(room))
                let synthesizedURL: URL?
                if hasMultiBeats {
                    synthesizedURL = await synthesizeMultiBeatDialogueTrack(
                        beats: shot.dialogueBeats,
                        characters: project.characters,
                        fallbackPreset: preset,
                        fallbackEmotion: shot.emotionTone,
                        shotDurationSeconds: roomForShot,
                        tempDir: tempWorkDir,
                        shotIndex: index,
                        gatewayURL: gatewayURL,
                        gatewayUserToken: gatewayUserToken
                    )
                } else {
                    let segAudit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: cleanDialogue, shotSeconds: roomForShot)
                    synthesizedURL = await synthesizeVoiceoverAudio(
                        text: cleanDialogue,
                        preset: preset,
                        emotionTone: shot.emotionTone,
                        targetMaxSeconds: roomForShot,
                        suggestedSpeed: segAudit.suggestedTTSSpeed,
                        tempDir: tempWorkDir,
                        shotIndex: index,
                        gatewayURL: gatewayURL,
                        gatewayUserToken: gatewayUserToken
                    )
                }
                if let voURL = synthesizedURL {
                    let voAsset = AVURLAsset(url: voURL)
                    if let voTrack = try? await voAsset.loadTracks(withMediaType: .audio).first,
                       let voDur = try? await voAsset.load(.duration) {
                        let voSec = CMTimeGetSeconds(voDur)
                        let roomSec = CMTimeGetSeconds(room)
                        if voSec > 0.1 && roomSec > 0.1 {
                            let usedDur: CMTime
                            if voSec <= roomSec {
                                if (try? voiceoverTrack.insertTimeRange(CMTimeRange(start: .zero, duration: voDur), of: voTrack, at: voInsertAt)) != nil {
                                    usedDur = voDur
                                    hasVoiceoverAudio = true
                                    insertedDubForShot = true
                                    lastAudioEnd = CMTimeMaximum(lastAudioEnd, CMTimeAdd(voInsertAt, usedDur))
                                }
                            } else {
                                // Gentle time-fit capped at 1.18x so dialogue never turns chipmunk-fast
                                let maxAllowedInput = CMTime(seconds: roomSec * 1.18, preferredTimescale: 600)
                                guard voSec <= roomSec * 1.18 else {
                                    throw ComposerError.exportFailed("第 \(index + 1) 镜台词过长，请缩短台词或延长镜头。")
                                }
                                let safeInputDur = CMTimeMinimum(voDur, maxAllowedInput)
                                if (try? voiceoverTrack.insertTimeRange(CMTimeRange(start: .zero, duration: safeInputDur), of: voTrack, at: voInsertAt)) != nil {
                                    voiceoverTrack.scaleTimeRange(CMTimeRange(start: voInsertAt, duration: safeInputDur), toDuration: room)
                                    usedDur = room
                                    hasVoiceoverAudio = true
                                    insertedDubForShot = true
                                    lastAudioEnd = CMTimeMaximum(lastAudioEnd, CMTimeAdd(voInsertAt, usedDur))
                                }
                            }
                        }
                    }
                }
            }

            if shouldSynthesizeDub && !insertedDubForShot {
                throw ComposerError.exportFailed("第 \(index + 1) 镜配音未完成，请检查台词时长和本机语音设置后再导出。")
            }
            // Avoid overlapping source and synthesized audio.
            if !insertedDubForShot, let originalAudioTrack {
                let useRawNativeAudio = (rawAudioURL != clipURL)
                    && (shotAudioMode == .nativeOnly || (shotAudioMode == .smartAuto && !take.hasDubbedAudio && clipAudible))
                let sourceAudioAsset: AVURLAsset = useRawNativeAudio
                    ? AVURLAsset(url: rawAudioURL)
                    : asset
                if let srcAudio = try? await sourceAudioAsset.loadTracks(withMediaType: .audio).first,
                   let srcAudioRange = try? await srcAudio.load(.timeRange) {
                    // Shared cross-track boundary avoids collision with prior shot's voiceover or native audio.
                    let audioInsertAt = CMTimeMaximum(insertAt, lastAudioEnd)
                    let leadTrim = CMTimeMaximum(.zero, CMTimeSubtract(audioInsertAt, insertAt))
                    let audioStart = CMTimeMaximum(CMTimeAdd(srcStart, leadTrim), srcAudioRange.start)
                    let audioEndLimit = CMTimeAdd(srcAudioRange.start, srcAudioRange.duration)
                    let desiredAudioEnd = CMTimeMinimum(CMTimeAdd(srcStart, actualInsertedDur), audioEndLimit)
                    let safeAudioDur = CMTimeSubtract(desiredAudioEnd, audioStart)
                    if CMTimeCompare(audioInsertAt, actualEnd) < 0 && CMTimeGetSeconds(safeAudioDur) > 0.08 {
                        let clippedAudioDur = CMTimeMinimum(safeAudioDur, CMTimeSubtract(actualEnd, audioInsertAt))
                        if CMTimeGetSeconds(clippedAudioDur) > 0.08 {
                            if (try? originalAudioTrack.insertTimeRange(
                                CMTimeRange(start: audioStart, duration: clippedAudioDur),
                                of: srcAudio,
                                at: audioInsertAt
                            )) != nil {
                                hasOriginalAudio = true
                                lastAudioEnd = CMTimeMaximum(lastAudioEnd, CMTimeAdd(audioInsertAt, clippedAudioDur))
                            }
                        }
                    }
                }
            }

            cursor = actualEnd
        }

        guard !insertedSegments.isEmpty, CMTimeGetSeconds(cursor) > 0.05 else {
            try? FileManager.default.removeItem(at: tempWorkDir)
            throw ComposerError.noRenderedShots
        }

        // Build mathematically gap-free AVMutableVideoCompositionInstruction list covering [0, cursor]
        var videoInstructions: [AVMutableVideoCompositionInstruction] = []
        for i in insertedSegments.indices {
            let cur = insertedSegments[i]
            let prev = i > 0 ? insertedSegments[i - 1] : nil
            let next = i + 1 < insertedSegments.count ? insertedSegments[i + 1] : nil

            let hasLeadingOverlap = prev.map { CMTimeCompare($0.endTime, cur.startTime) > 0 } ?? false
            let hasTrailingOverlap = next.map { CMTimeCompare(cur.endTime, $0.startTime) > 0 } ?? false

            if hasLeadingOverlap, let prev {
                let ovRange = CMTimeRange(start: cur.startTime, duration: CMTimeSubtract(prev.endTime, cur.startTime))
                let inst = AVMutableVideoCompositionInstruction()
                inst.timeRange = ovRange
                let incoming = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[cur.trackIndex])
                incoming.setTransform(cur.transform, at: ovRange.start)
                incoming.setOpacityRamp(fromStartOpacity: 0.0, toEndOpacity: 1.0, timeRange: ovRange)
                let outgoing = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[prev.trackIndex])
                outgoing.setTransform(prev.transform, at: ovRange.start)
                outgoing.setOpacityRamp(fromStartOpacity: 1.0, toEndOpacity: 0.0, timeRange: ovRange)
                inst.layerInstructions = [incoming, outgoing]
                videoInstructions.append(inst)
            }

            let soloStart = hasLeadingOverlap ? (prev?.endTime ?? cur.startTime) : cur.startTime
            let soloEnd = hasTrailingOverlap ? (next?.startTime ?? cur.endTime) : cur.endTime
            if CMTimeCompare(soloEnd, soloStart) > 0 {
                let soloDurSec = CMTimeGetSeconds(CMTimeSubtract(soloEnd, soloStart))
                let leadingCut: WuMindDramaTransitionStyle = (i > 0 && i < segmentTransitionBefore.count) ? segmentTransitionBefore[i] : .hardCut
                let trailingCut: WuMindDramaTransitionStyle = (i + 1 < segmentTransitionBefore.count) ? segmentTransitionBefore[i + 1] : .hardCut
                let maxSliceSec = max(0.0, soloDurSec * 0.2)
                let leadSec: Double = {
                    guard !hasLeadingOverlap, leadingCut == .dipToBlack || leadingCut == .flashWhite else { return 0.0 }
                    let want = leadingCut == .flashWhite ? 0.14 : 0.16
                    return min(want, maxSliceSec) > 0.04 ? min(want, maxSliceSec) : 0.0
                }()
                let trailSec: Double = {
                    guard !hasTrailingOverlap, trailingCut == .dipToBlack || trailingCut == .flashWhite else { return 0.0 }
                    let want = trailingCut == .flashWhite ? 0.14 : 0.16
                    return min(want, maxSliceSec) > 0.04 ? min(want, maxSliceSec) : 0.0
                }()
                let leadEnd = leadSec > 0 ? CMTimeAdd(soloStart, CMTime(seconds: leadSec, preferredTimescale: 600)) : soloStart
                let trailStart = trailSec > 0 ? CMTimeSubtract(soloEnd, CMTime(seconds: trailSec, preferredTimescale: 600)) : soloEnd

                let makeTransform: (CMTime) -> CGAffineTransform = { t in
                    guard project.kenBurnsEnabled, soloDurSec > 0.05 else { return cur.transform }
                    let progress = max(0.0, min(1.0, CMTimeGetSeconds(CMTimeSubtract(t, soloStart)) / soloDurSec))
                    let scale = 1.0 + 0.05 * CGFloat(progress)
                    let cx = renderSize.width * 0.5
                    let cy = renderSize.height * 0.5
                    let zoom = CGAffineTransform(translationX: cx, y: cy)
                        .scaledBy(x: scale, y: scale)
                        .translatedBy(x: -cx, y: -cy)
                    return cur.transform.concatenating(zoom)
                }

                if leadSec > 0, CMTimeCompare(leadEnd, soloStart) > 0 {
                    let r = CMTimeRange(start: soloStart, duration: CMTimeSubtract(leadEnd, soloStart))
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = r
                    inst.backgroundColor = (leadingCut == .flashWhite ? UIColor.white : UIColor.black).cgColor
                    let lyr = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[cur.trackIndex])
                    lyr.setTransformRamp(fromStart: makeTransform(soloStart), toEnd: makeTransform(leadEnd), timeRange: r)
                    lyr.setOpacityRamp(fromStartOpacity: 0.0, toEndOpacity: 1.0, timeRange: r)
                    inst.layerInstructions = [lyr]
                    videoInstructions.append(inst)
                }

                if CMTimeCompare(trailStart, leadEnd) > 0 {
                    let r = CMTimeRange(start: leadEnd, duration: CMTimeSubtract(trailStart, leadEnd))
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = r
                    inst.backgroundColor = UIColor.black.cgColor
                    let lyr = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[cur.trackIndex])
                    if project.kenBurnsEnabled {
                        lyr.setTransformRamp(fromStart: makeTransform(leadEnd), toEnd: makeTransform(trailStart), timeRange: r)
                    } else {
                        lyr.setTransform(cur.transform, at: leadEnd)
                    }
                    inst.layerInstructions = [lyr]
                    videoInstructions.append(inst)
                }

                if trailSec > 0, CMTimeCompare(soloEnd, trailStart) > 0 {
                    let r = CMTimeRange(start: trailStart, duration: CMTimeSubtract(soloEnd, trailStart))
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = r
                    inst.backgroundColor = (trailingCut == .flashWhite ? UIColor.white : UIColor.black).cgColor
                    let lyr = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[cur.trackIndex])
                    lyr.setTransformRamp(fromStart: makeTransform(trailStart), toEnd: makeTransform(soloEnd), timeRange: r)
                    lyr.setOpacityRamp(fromStartOpacity: 1.0, toEndOpacity: 0.0, timeRange: r)
                    inst.layerInstructions = [lyr]
                    videoInstructions.append(inst)
                }
            }
        }

        // Remove unused empty tracks cleanly so AVAssetExportSession never fails on empty tracks
        if CMTimeGetSeconds(videoTrackB.timeRange.duration) <= 0.01 {
            composition.removeTrack(videoTrackB)
        }
        if let originalAudioTrack, !hasOriginalAudio {
            composition.removeTrack(originalAudioTrack)
        }
        if let voiceoverTrack, !hasVoiceoverAudio {
            composition.removeTrack(voiceoverTrack)
        }

        // Optional BGM Track (procedural preset WAV or custom imported audio file) with auto-ducking
        let totalExportSeconds = max(0.5, CMTimeGetSeconds(cursor))
        var bgmAudioTrack: AVMutableCompositionTrack? = nil
        if project.bgmTrackPreset != .none {
            let bgmSourceURL: URL? = {
                if project.bgmTrackPreset == .customAudio, let customName = project.bgmCustomFilename {
                    let url = mediaDirectory.appendingPathComponent(customName)
                    return FileManager.default.fileExists(atPath: url.path) ? url : nil
                }
                let wavURL = tempWorkDir.appendingPathComponent("bgm_preset_\(project.bgmTrackPreset.rawValue).wav")
                return generatePresetBGMFile(preset: project.bgmTrackPreset, durationSeconds: totalExportSeconds, outputURL: wavURL) ? wavURL : nil
            }()
            if let bgmSourceURL {
                let bgmAsset = AVURLAsset(url: bgmSourceURL)
                if let srcBGMTrack = try? await bgmAsset.loadTracks(withMediaType: .audio).first,
                   let bgmDur = try? await bgmAsset.load(.duration),
                   CMTimeGetSeconds(bgmDur) > 0.2,
                   let compBGM = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    var bgmCursor: CMTime = .zero
                    var insertedAnyBGM = false
                    while CMTimeCompare(bgmCursor, cursor) < 0 {
                        let remaining = CMTimeSubtract(cursor, bgmCursor)
                        let chunk = CMTimeMinimum(bgmDur, remaining)
                        guard CMTimeGetSeconds(chunk) > 0.05 else { break }
                        do {
                            try compBGM.insertTimeRange(CMTimeRange(start: .zero, duration: chunk), of: srcBGMTrack, at: bgmCursor)
                            bgmCursor = CMTimeAdd(bgmCursor, chunk)
                            insertedAnyBGM = true
                        } catch {
                            break
                        }
                    }
                    if insertedAnyBGM {
                        bgmAudioTrack = compBGM
                    } else {
                        composition.removeTrack(compBGM)
                    }
                }
            }
        }

        // Per-shot audio ducking for original audio / voiceover + BGM track
        var audioMixParams: [AVMutableAudioMixInputParameters] = []
        if hasOriginalAudio, hasVoiceoverAudio, !duckRanges.isEmpty, let originalAudioTrack, let voiceoverTrack {
            let origParams = AVMutableAudioMixInputParameters(track: originalAudioTrack)
            origParams.setVolume(1.0, at: .zero)
            for range in duckRanges {
                origParams.setVolume(0.0, at: range.start)
                origParams.setVolume(1.0, at: CMTimeAdd(range.start, range.duration))
            }
            let voParams = AVMutableAudioMixInputParameters(track: voiceoverTrack)
            voParams.setVolume(1.0, at: .zero)
            audioMixParams.append(origParams)
            audioMixParams.append(voParams)
        }
        if let bgmAudioTrack {
            let baseVol = Float(max(0.0, min(1.0, project.bgmVolume)))
            let duckedVol = baseVol * 0.16
            let bgmParams = AVMutableAudioMixInputParameters(track: bgmAudioTrack)
            bgmParams.setVolume(baseVol, at: .zero)
            if project.bgmAutoDucking {
                let rawDialogueRanges: [CMTimeRange] = insertedSegments.compactMap { seg in
                    guard renderedShots.indices.contains(seg.shotIndex) else { return nil }
                    let text = renderedShots[seg.shotIndex].dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : CMTimeRange(start: seg.startTime, duration: CMTimeSubtract(seg.endTime, seg.startTime))
                }.sorted { CMTimeCompare($0.start, $1.start) < 0 }
                var lastEnd: CMTime = .zero
                for range in rawDialogueRanges {
                    let s = CMTimeCompare(range.start, lastEnd) > 0 ? range.start : lastEnd
                    let e = CMTimeAdd(range.start, range.duration)
                    guard CMTimeCompare(e, s) > 0 else { continue }
                    let segDur = CMTimeSubtract(e, s)
                    let ramp = CMTimeMinimum(CMTime(seconds: 0.12, preferredTimescale: 600), CMTimeMultiplyByFloat64(segDur, multiplier: 0.4))
                    bgmParams.setVolumeRamp(fromStartVolume: baseVol, toEndVolume: duckedVol, timeRange: CMTimeRange(start: s, duration: ramp))
                    let recoverStart = CMTimeSubtract(e, ramp)
                    bgmParams.setVolumeRamp(fromStartVolume: duckedVol, toEndVolume: baseVol, timeRange: CMTimeRange(start: recoverStart, duration: ramp))
                    lastEnd = e
                }
            }
            audioMixParams.append(bgmParams)
        }
        let audioMix: AVMutableAudioMix? = audioMixParams.isEmpty ? nil : {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioMixParams
            return mix
        }()

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: project.exportPreset == .smooth1080p60 ? 60 : 30)
        videoComposition.instructions = videoInstructions

        // Align subtitle cues strictly to measured AVComposition segment timings, clamping cross-dissolve overlaps so two pills never stack.
        var renderedOnlyProject = project
        renderedOnlyProject.shots = renderedShots
        let segmentTimings: [(shotIndex: Int, startSeconds: Double, endSeconds: Double)] = insertedSegments.indices.map { i in
            let seg = insertedSegments[i]
            let startSec = CMTimeGetSeconds(seg.startTime)
            var endSec = CMTimeGetSeconds(seg.endTime)
            if i + 1 < insertedSegments.count {
                let nextStart = CMTimeGetSeconds(insertedSegments[i + 1].startTime)
                if nextStart > startSec + 0.15 {
                    endSec = min(endSec, nextStart)
                }
            }
            return (shotIndex: seg.shotIndex, startSeconds: startSec, endSeconds: endSec)
        }
        let cues = WuMindShortDramaEngine.subtitleCues(for: renderedOnlyProject, segmentTimings: segmentTimings)
        if !cues.isEmpty || aiDisclosure.enabled {
            let parentLayer = CALayer()
            parentLayer.frame = CGRect(origin: .zero, size: renderSize)
            let videoLayer = CALayer()
            videoLayer.frame = CGRect(origin: .zero, size: renderSize)
            parentLayer.addSublayer(videoLayer)

            if !cues.isEmpty {
                let overlayLayer = makeSubtitleOverlayLayer(cues: cues, canvasSize: renderSize, style: project.subtitleStyle)
                parentLayer.addSublayer(overlayLayer)
            }
            if aiDisclosure.enabled {
                let aiBadge = makeAIGeneratedBadgeLayer(text: aiDisclosure.visibleWatermarkText, canvasSize: renderSize)
                parentLayer.addSublayer(aiBadge)
            }
            videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
                postProcessingAsVideoLayer: videoLayer,
                in: parentLayer
            )
        }

        let aspectToken = project.aspectRatio.rawValue.replacingOccurrences(of: ":", with: "x")
        await onProgress("3/3 正在封装 \(project.aspectRatio.rawValue) H.264 MP4 并校验成片时长…")
        let safeTitle = sanitizedFilename(project.title)
        let prefix = filenamePrefix.map { "\(sanitizedFilename($0))_" } ?? ""
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)\(safeTitle)_\(aspectToken)_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ComposerError.exportSessionUnavailable
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        exporter.videoComposition = videoComposition
        if let audioMix {
            exporter.audioMix = audioMix
        }
        if aiDisclosure.enabled {
            exporter.metadata = makeImplicitAIMetadataItems(disclosure: aiDisclosure)
        }

        let cancelBox = ExportCancelBox(exporter)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously {
                    cont.resume()
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }

        if Task.isCancelled {
            try? FileManager.default.removeItem(at: outputURL)
            throw CancellationError()
        }

        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw ComposerError.exportFailed(exporter.error?.localizedDescription ?? "MP4 编码器异常退出（status=\(exporter.status.rawValue)）。")
        }

        var finalOutputURL = outputURL
        if project.postGradePreset != .cinemaNeutral {
            await onProgress("3/3 正在统一影视后期调色（\(project.postGradePreset.rawValue)）…")
            if let gradedURL = await Self.applyPostGradeFilterPass(inputURL: outputURL, preset: project.postGradePreset) {
                try? FileManager.default.removeItem(at: outputURL)
                finalOutputURL = gradedURL
            }
        }

        let expectedSec = max(0.5, CMTimeGetSeconds(cursor))
        let verifiedSec: Double = await Task.detached(priority: .userInitiated) {
            let outAsset = AVURLAsset(url: finalOutputURL)
            if let dur = try? await outAsset.load(.duration) {
                let s = CMTimeGetSeconds(dur)
                if s.isFinite && s > 0.1 { return (s * 10).rounded() / 10 }
            }
            return (expectedSec * 10).rounded() / 10
        }.value

        return WuMindShortDramaExportSummary(
            url: finalOutputURL,
            includedShotCount: renderedShots.count,
            totalShotCount: project.shots.count,
            verifiedDurationSeconds: verifiedSec,
            resolutionLabel: "\(Int(renderSize.width))×\(Int(renderSize.height))"
        )
    }

    @MainActor
    private static func applyPostGradeFilterPass(
        inputURL: URL,
        preset: WuMindPostGradePreset
    ) async -> URL? {
        let asset = AVURLAsset(url: inputURL)
        let gradedURL = inputURL.deletingLastPathComponent()
            .appendingPathComponent("graded_\(inputURL.lastPathComponent)")
        try? FileManager.default.removeItem(at: gradedURL)

        let contrast = preset.contrast
        let saturation = preset.saturation
        let brightness = preset.brightness
        let tempK = preset.temperatureKelvin
        let sharpness = preset.sharpness

        let composition = AVMutableVideoComposition(asset: asset) { request in
            var image = request.sourceImage.clampedToExtent()
            if let colorFilter = CIFilter(name: "CIColorControls") {
                colorFilter.setValue(image, forKey: kCIInputImageKey)
                colorFilter.setValue(contrast, forKey: kCIInputContrastKey)
                colorFilter.setValue(saturation, forKey: kCIInputSaturationKey)
                colorFilter.setValue(brightness, forKey: kCIInputBrightnessKey)
                if let out = colorFilter.outputImage { image = out }
            }
            if abs(tempK - 6500) > 50, let tempFilter = CIFilter(name: "CITemperatureAndTint") {
                tempFilter.setValue(image, forKey: kCIInputImageKey)
                tempFilter.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
                tempFilter.setValue(CIVector(x: CGFloat(tempK), y: 0), forKey: "inputTargetNeutral")
                if let out = tempFilter.outputImage { image = out }
            }
            if sharpness > 0.05, let sharpFilter = CIFilter(name: "CISharpenLuminance") {
                sharpFilter.setValue(image, forKey: kCIInputImageKey)
                sharpFilter.setValue(sharpness, forKey: kCIInputSharpnessKey)
                if let out = sharpFilter.outputImage { image = out }
            }
            request.finish(with: image.cropped(to: request.sourceImage.extent), context: nil)
        }

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        exporter.outputURL = gradedURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        exporter.videoComposition = composition

        let cancelBox = ExportCancelBox(exporter)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously {
                    cont.resume()
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
        return exporter.status == .completed ? gradedURL : nil
    }

    /// Renders a platform-proportioned cover PNG (3:4 Xiaohongshu / 16:9 Bilibili / 9:16 Douyin, Kuaishou, WeChat)
    /// with bold typography, optional character reference portrait, and explicit AI-generated disclosure badge.
    @MainActor
    static func renderPlatformCoverPNG(
        variant: WuMindPlatformPublishVariant,
        project: WuMindShortDramaProject,
        to outputURL: URL
    ) throws {
        let dims = variant.platform.coverDimensions
        let size = CGSize(width: dims.width, height: dims.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let image = renderer.image { ctx in
            let palette: (UIColor, UIColor, UIColor) = {
                switch variant.platform {
                case .douyin:
                    return (UIColor(red: 0.06, green: 0.06, blue: 0.11, alpha: 1), UIColor(red: 0.16, green: 0.05, blue: 0.18, alpha: 1), UIColor(red: 1.0, green: 0.22, blue: 0.44, alpha: 1))
                case .xiaohongshu:
                    return (UIColor(red: 0.14, green: 0.05, blue: 0.08, alpha: 1), UIColor(red: 0.28, green: 0.07, blue: 0.12, alpha: 1), UIColor(red: 1.0, green: 0.32, blue: 0.38, alpha: 1))
                case .kuaishou:
                    return (UIColor(red: 0.16, green: 0.08, blue: 0.04, alpha: 1), UIColor(red: 0.26, green: 0.12, blue: 0.05, alpha: 1), UIColor(red: 1.0, green: 0.48, blue: 0.12, alpha: 1))
                case .bilibili:
                    return (UIColor(red: 0.06, green: 0.11, blue: 0.20, alpha: 1), UIColor(red: 0.14, green: 0.09, blue: 0.24, alpha: 1), UIColor(red: 0.98, green: 0.45, blue: 0.62, alpha: 1))
                case .wechatChannels:
                    return (UIColor(red: 0.05, green: 0.14, blue: 0.11, alpha: 1), UIColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1), UIColor(red: 0.14, green: 0.78, blue: 0.48, alpha: 1))
                }
            }()

            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [palette.0.cgColor, palette.1.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // Optional character reference photo backdrop vignette
            if let refB64 = project.characters.first(where: { $0.referenceImageBase64 != nil })?.referenceImageBase64,
               let data = Data(base64Encoded: refB64),
               let portrait = UIImage(data: data) {
                ctx.cgContext.saveGState()
                ctx.cgContext.setAlpha(0.32)
                let scale = max(size.width / max(1, portrait.size.width), size.height / max(1, portrait.size.height))
                let drawW = portrait.size.width * scale
                let drawH = portrait.size.height * scale
                portrait.draw(in: CGRect(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2, width: drawW, height: drawH))
                ctx.cgContext.restoreGState()
            }

            let margin: CGFloat = size.width * 0.075
            let isLandscape = size.width > size.height

            // Platform tag pill top-left
            let tagRect = CGRect(x: margin, y: margin, width: 320, height: 56)
            let tagPath = UIBezierPath(roundedRect: tagRect, cornerRadius: 28)
            palette.2.withAlphaComponent(0.92).setFill()
            tagPath.fill()
            let tagStyle = NSMutableParagraphStyle()
            tagStyle.alignment = .center
            "\(variant.platform.displayName)专属版 · \(project.genre.rawValue)".draw(
                in: CGRect(x: tagRect.minX, y: tagRect.minY + 12, width: tagRect.width, height: 36),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: tagStyle,
                ]
            )

            // Mandatory explicit AI disclosure corner badge top-right
            if variant.aiDisclosure.enabled {
                let badgeW: CGFloat = 248
                let badgeRect = CGRect(x: size.width - margin - badgeW, y: margin, width: badgeW, height: 50)
                let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: 16)
                UIColor.black.withAlphaComponent(0.58).setFill()
                badgePath.fill()
                UIColor.white.withAlphaComponent(0.35).setStroke()
                badgePath.lineWidth = 2
                badgePath.stroke()
                variant.aiDisclosure.visibleWatermarkText.draw(
                    in: CGRect(x: badgeRect.minX, y: badgeRect.minY + 10, width: badgeW, height: 32),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                        .foregroundColor: UIColor.white.withAlphaComponent(0.94),
                        .paragraphStyle: tagStyle,
                    ]
                )
            }

            // Bold headline + subheadline
            let headlineFontSize: CGFloat = isLandscape ? 92 : 84
            let headlineY: CGFloat = isLandscape ? size.height * 0.30 : size.height * 0.34
            variant.coverHeadline.draw(
                in: CGRect(x: margin, y: headlineY, width: size.width - margin * 2, height: headlineFontSize * 2.8),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: headlineFontSize, weight: .black),
                    .foregroundColor: UIColor.white,
                ]
            )

            let subY = headlineY + (isLandscape ? 250 : 280)
            variant.coverSubheadline.draw(
                in: CGRect(x: margin, y: subY, width: size.width - margin * 2, height: 110),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: isLandscape ? 42 : 40, weight: .bold),
                    .foregroundColor: palette.2,
                ]
            )

            // Footer hook quote
            let hookCardY = size.height - margin - (isLandscape ? 160 : 220)
            let hookRect = CGRect(x: margin, y: hookCardY, width: size.width - margin * 2, height: isLandscape ? 140 : 180)
            let hookPath = UIBezierPath(roundedRect: hookRect, cornerRadius: 28)
            UIColor.black.withAlphaComponent(0.46).setFill()
            hookPath.fill()
            variant.title.draw(
                in: hookRect.insetBy(dx: 30, dy: 24),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: isLandscape ? 32 : 34, weight: .semibold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.94),
                ]
            )
        }

        guard let pngData = image.pngData() else {
            throw ComposerError.exportFailed("生成平台封面 PNG 失败。")
        }
        try pngData.write(to: outputURL, options: [.atomic, .completeFileProtection])
    }

    @MainActor
    private static func makeAIGeneratedBadgeLayer(text: String, canvasSize: CGSize) -> CALayer {
        let s = max(0.62, min(1.6, min(canvasSize.width, canvasSize.height) / 720.0))
        let badgeW: CGFloat = 204 * s
        let badgeH: CGFloat = 38 * s
        let pill = CALayer()
        // CoreAnimation bottom-left origin -> top-right safe corner
        pill.frame = CGRect(x: canvasSize.width - badgeW - 24 * s, y: canvasSize.height - badgeH - 32 * s, width: badgeW, height: badgeH)
        pill.backgroundColor = UIColor.black.withAlphaComponent(0.56).cgColor
        pill.cornerRadius = 12 * s
        pill.borderWidth = max(0.8, 1.0 * s)
        pill.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor

        let label = CATextLayer()
        label.string = text
        label.font = UIFont.systemFont(ofSize: 18 * s, weight: .bold)
        label.fontSize = 18 * s
        label.foregroundColor = UIColor.white.withAlphaComponent(0.92).cgColor
        label.alignmentMode = .center
        label.contentsScale = 2.0
        label.frame = CGRect(x: 8 * s, y: 7 * s, width: badgeW - 16 * s, height: 24 * s)
        pill.addSublayer(label)
        return pill
    }

    private static func makeImplicitAIMetadataItems(disclosure: WuMindAIGeneratedDisclosure) -> [AVMetadataItem] {
        func makeItem(key: AVMetadataKey, value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.keySpace = .common
            item.key = key as NSString
            item.value = value as NSString
            return item
        }
        return [
            makeItem(key: .commonKeyDescription, value: disclosure.implicitMetadataTag),
            makeItem(key: .commonKeyCreator, value: "Yong AI Short-Drama Studio"),
            makeItem(key: .commonKeySoftware, value: "Yong (AI-Generated Content Disclosure Enabled)"),
        ]
    }

    // MARK: - CoreAnimation Vertical Subtitle Layer

    @MainActor
    private static func renderCrispSubtitleBitmap(
        text: String,
        maxWidth: CGFloat,
        style: WuMindDramaSubtitleStyle,
        scaleFactor s: CGFloat
    ) -> (image: CGImage, size: CGSize)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fontSize: CGFloat
        let fontWeight: UIFont.Weight
        let textColor: UIColor
        let strokeColor: UIColor
        let strokeWidth: CGFloat
        let pillBg: UIColor?
        let pillBorder: UIColor?
        let cornerRadius: CGFloat
        let borderWidth: CGFloat

        switch style {
        case .dramaPill:
            fontSize = 31 * s
            fontWeight = .bold
            textColor = .white
            strokeColor = UIColor.black.withAlphaComponent(0.9)
            strokeWidth = 3.0 * s
            pillBg = UIColor.black.withAlphaComponent(0.72)
            pillBorder = UIColor.white.withAlphaComponent(0.24)
            cornerRadius = 18 * s
            borderWidth = 1.5 * s
        case .cinemaOutline:
            fontSize = 33 * s
            fontWeight = .heavy
            textColor = .white
            strokeColor = .black
            strokeWidth = 5.0 * s
            pillBg = nil
            pillBorder = nil
            cornerRadius = 0
            borderWidth = 0
        case .viralGold:
            fontSize = 34 * s
            fontWeight = .black
            textColor = UIColor(red: 1.0, green: 0.85, blue: 0.22, alpha: 1.0)
            strokeColor = .black
            strokeWidth = 4.5 * s
            pillBg = UIColor.black.withAlphaComponent(0.50)
            pillBorder = nil
            cornerRadius = 14 * s
            borderWidth = 0
        }

        let font = UIFont.systemFont(ofSize: fontSize, weight: fontWeight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.lineSpacing = 4 * s

        let padX: CGFloat = 24 * s
        let padY: CGFloat = 14 * s
        let safeMaxWidth = max(180 * s, maxWidth)
        let maxTextWidth = max(120 * s, safeMaxWidth - padX * 2)

        let measureAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
        ]
        let measured = (trimmed as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: 400 * s),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: measureAttrs,
            context: nil
        )
        let textW = min(maxTextWidth, ceil(measured.width) + 6 * s)
        let textH = ceil(measured.height) + 4 * s
        let canvasW = ceil(textW + padX * 2)
        let canvasH = ceil(textH + padY * 2)
        let logicalSize = CGSize(width: canvasW, height: canvasH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        format.opaque = false
        format.preferredRange = .standard

        let img = UIGraphicsImageRenderer(size: logicalSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: logicalSize).insetBy(dx: borderWidth * 0.5, dy: borderWidth * 0.5)
            if let bg = pillBg {
                let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
                bg.setFill()
                path.fill()
                if let border = pillBorder, borderWidth > 0 {
                    border.setStroke()
                    path.lineWidth = borderWidth
                    path.stroke()
                }
            }

            let textRect = CGRect(x: padX, y: padY, width: textW, height: textH)
            // Draw crisp outer stroke first, then solid fill on top so characters stay razor-sharp.
            let strokeAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph,
                .strokeColor: strokeColor,
                .strokeWidth: strokeWidth,
                .foregroundColor: UIColor.clear,
            ]
            cg.saveGState()
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            (trimmed as NSString).draw(
                with: textRect,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: strokeAttrs,
                context: nil
            )
            cg.restoreGState()

            let fillAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph,
                .foregroundColor: textColor,
            ]
            (trimmed as NSString).draw(
                with: textRect,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: fillAttrs,
                context: nil
            )
        }
        guard let cgImage = img.cgImage else { return nil }
        return (cgImage, logicalSize)
    }

    @MainActor
    private static func makeSubtitleOverlayLayer(cues: [WuMindSubtitleCue], canvasSize: CGSize, style: WuMindDramaSubtitleStyle = .dramaPill) -> CALayer {
        let container = CALayer()
        container.frame = CGRect(origin: .zero, size: canvasSize)
        container.isGeometryFlipped = false

        let s = max(0.62, min(1.6, min(canvasSize.width, canvasSize.height) / 720.0))
        let isLandscape = canvasSize.width > canvasSize.height
        let hMargin: CGFloat = isLandscape ? 96 * s : 32 * s
        let maxBoxWidth = max(240, canvasSize.width - hMargin * 2)
        let bottomY: CGFloat = (isLandscape ? 42 : 112) * s

        for cue in cues {
            let start = max(0.01, cue.startSeconds)
            let duration = max(0.2, cue.endSeconds - cue.startSeconds)
            let displayLine = cue.speakerName.map { "\($0)：\(cue.text)" } ?? cue.text
            guard let rendered = renderCrispSubtitleBitmap(
                text: displayLine,
                maxWidth: maxBoxWidth,
                style: style,
                scaleFactor: s
            ) else { continue }

            let pill = CALayer()
            let originX = ((canvasSize.width - rendered.size.width) * 0.5).rounded()
            // CoreAnimation bottom-left origin in AVVideoCompositionCoreAnimationTool
            pill.frame = CGRect(x: originX, y: bottomY, width: rendered.size.width, height: rendered.size.height)
            pill.contents = rendered.image
            pill.contentsScale = 3.0
            pill.contentsGravity = .resizeAspect
            pill.magnificationFilter = .trilinear
            pill.minificationFilter = .trilinear
            pill.opacity = 0

            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0.0
            show.toValue = 1.0
            show.beginTime = AVCoreAnimationBeginTimeAtZero + start
            show.duration = 0.06
            show.fillMode = .forwards
            show.isRemovedOnCompletion = false
            pill.add(show, forKey: "show")

            let hide = CABasicAnimation(keyPath: "opacity")
            hide.fromValue = 1.0
            hide.toValue = 0.0
            hide.beginTime = AVCoreAnimationBeginTimeAtZero + start + max(0.1, duration - 0.06)
            hide.duration = 0.06
            hide.fillMode = .forwards
            hide.isRemovedOnCompletion = false
            pill.add(hide, forKey: "hide")

            container.addSublayer(pill)
        }
        return container
    }

    // MARK: - Transform Normalization (Aspect Fill into 720x1280 9:16)

    private static func aspectFillTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        targetSize: CGSize
    ) -> CGAffineTransform {
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))
        guard orientedSize.width > 1, orientedSize.height > 1 else {
            return preferredTransform
        }
        let scale = max(targetSize.width / orientedSize.width, targetSize.height / orientedSize.height)
        let scaledW = orientedSize.width * scale
        let scaledH = orientedSize.height * scale
        let tx = (targetSize.width - scaledW) / 2.0 - transformedRect.origin.x * scale
        let ty = (targetSize.height - scaledH) / 2.0 - transformedRect.origin.y * scale
        return preferredTransform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
    }

    // MARK: - Audio Track Inspection & Single-Clip Muxing

    /// Inspects an MP4 clip with AVAssetReader to detect both missing audio tracks and digital-silence AAC tracks.
    static func clipHasAudibleAudioTrack(url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) { () -> Bool in
            let asset = AVURLAsset(url: url)
            guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else {
                return false
            }
            do {
                let reader = try AVAssetReader(asset: asset)
                let outputSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]
                let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
                output.alwaysCopiesSampleData = false
                guard reader.canAdd(output) else {
                    return true
                }
                reader.add(output)
                reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 8.0, preferredTimescale: 600))
                guard reader.startReading() else {
                    return true
                }
                var peak: Float = 0
                var sumSq: Double = 0
                var measuredPoints = 0
                var scannedSamples = 0
                let maxSamples = 960_000
                while scannedSamples < maxSamples, let sampleBuffer = output.copyNextSampleBuffer() {
                    guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                    var length = 0
                    var dataPointer: UnsafeMutablePointer<Int8>?
                    let status = CMBlockBufferGetDataPointer(
                        blockBuffer,
                        atOffset: 0,
                        lengthAtOffsetOut: nil,
                        totalLengthOut: &length,
                        dataPointerOut: &dataPointer
                    )
                    if status == kCMBlockBufferNoErr, let dataPointer, length >= MemoryLayout<Float>.size {
                        let floatCount = length / MemoryLayout<Float>.size
                        dataPointer.withMemoryRebound(to: Float.self, capacity: floatCount) { floats in
                            let step = max(1, floatCount / 4096)
                            var i = 0
                            while i < floatCount {
                                let v = abs(floats[i])
                                if v > peak { peak = v }
                                sumSq += Double(v) * Double(v)
                                measuredPoints += 1
                                i += step
                            }
                        }
                        scannedSamples += floatCount
                        let rmsSoFar = measuredPoints > 0 ? sqrt(sumSq / Double(measuredPoints)) : 0
                        if rmsSoFar >= 0.008 || peak >= 0.025 {
                            reader.cancelReading()
                            return true
                        }
                    }
                }
                reader.cancelReading()
                let finalRMS = measuredPoints > 0 ? sqrt(sumSq / Double(measuredPoints)) : 0
                return finalRMS >= 0.008 || peak >= 0.025
            } catch {
                // If an unusual codec fails AVAssetReader decoding, assume audible rather than clobbering.
                return true
            }
        }.value
    }

    /// Muxes a synthesized voiceover track onto a single video clip while preserving video orientation.
    @MainActor
    static func muxVoiceoverOntoSingleClip(
        videoURL: URL,
        audioURL: URL,
        hasExistingAudio: Bool,
        duckExistingAudio: Bool = false,
        muteOriginalAudio: Bool = true,
        outputURL: URL
    ) async throws -> URL {
        try? FileManager.default.removeItem(at: outputURL)
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let videoDuration = try await videoAsset.load(.duration)
        guard let srcVideo = try await videoAsset.loadTracks(withMediaType: .video).first,
              let dstVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ComposerError.exportFailed("原视频缺少可用画面轨。")
        }
        let fullRange = CMTimeRange(start: .zero, duration: videoDuration)
        try dstVideo.insertTimeRange(fullRange, of: srcVideo, at: .zero)
        if let prefTransform = try? await srcVideo.load(.preferredTransform) {
            dstVideo.preferredTransform = prefTransform
        }

        var origAudioTrack: AVMutableCompositionTrack? = nil
        if hasExistingAudio && duckExistingAudio && !muteOriginalAudio,
           let srcOrigAudio = try? await videoAsset.loadTracks(withMediaType: .audio).first,
           let dstOrigAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? dstOrigAudio.insertTimeRange(fullRange, of: srcOrigAudio, at: .zero)
            origAudioTrack = dstOrigAudio
        }

        let voAsset = AVURLAsset(url: audioURL)
        guard let srcVO = try await voAsset.loadTracks(withMediaType: .audio).first,
              let voDuration = try? await voAsset.load(.duration),
              let dstVO = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ComposerError.exportFailed("配音文件缺少可用音轨。")
        }
        let voSec = CMTimeGetSeconds(voDuration)
        let vidSec = CMTimeGetSeconds(videoDuration)
        guard voSec > 0.05, vidSec > 0.05 else {
            throw ComposerError.exportFailed("配音时长过短。")
        }
        guard voSec <= vidSec * 1.18 else {
            throw ComposerError.exportFailed("台词超出画面时长，请缩短台词或延长镜头。")
        }
        if voSec > vidSec {
            try dstVO.insertTimeRange(CMTimeRange(start: .zero, duration: voDuration), of: srcVO, at: .zero)
            dstVO.scaleTimeRange(CMTimeRange(start: .zero, duration: voDuration), toDuration: videoDuration)
        } else {
            let safeDur = CMTimeMinimum(voDuration, videoDuration)
            try dstVO.insertTimeRange(CMTimeRange(start: .zero, duration: safeDur), of: srcVO, at: .zero)
        }

        let presetName = AVAssetExportPresetHighestQuality
        guard let exporter = AVAssetExportSession(asset: composition, presetName: presetName) else {
            throw ComposerError.exportSessionUnavailable
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        if let origAudioTrack {
            let mix = AVMutableAudioMix()
            let origParams = AVMutableAudioMixInputParameters(track: origAudioTrack)
            origParams.setVolume(muteOriginalAudio ? 0.0 : 0.18, at: .zero)
            let voParams = AVMutableAudioMixInputParameters(track: dstVO)
            voParams.setVolume(1.0, at: .zero)
            mix.inputParameters = [origParams, voParams]
            exporter.audioMix = mix
        }

        let cancelBox = ExportCancelBox(exporter)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously {
                    cont.resume()
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
        guard exporter.status == .completed else {
            throw ComposerError.exportFailed(exporter.error?.localizedDescription ?? "单镜合音失败。")
        }
        return outputURL
    }

    // MARK: - Neural TTS Voiceover Synthesis (Gateway Primary + Neutral-Pitch Fallback)

    static func neuralVoiceNamePublic(for preset: WuMindDramaVoicePreset) -> String {
        switch preset {
        case .deepMale: return "onyx"
        case .steadyMale: return "echo"
        case .warmFemale: return "coral"
        case .brightFemale: return "shimmer"
        case .narrator: return "alloy"
        }
    }

    @MainActor
    static func synthesizeVoiceoverAudio(
        text: String,
        preset: WuMindDramaVoicePreset,
        emotionTone: String = "",
        targetMaxSeconds: Double? = nil,
        suggestedSpeed: Double = 1.0,
        tempDir: URL,
        shotIndex: Int,
        gatewayURL: String?,
        gatewayUserToken: String?
    ) async -> URL? {
        // 1. Primary: Cloud Neural TTS via WUMIND gateway with acting instructions & zero-drop speed fit
        if let gw = gatewayURL?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty,
           let token = gatewayUserToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            let aacURL = tempDir.appendingPathComponent("vo_\(shotIndex).aac")
            let direction = emotionTone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? preset.voiceDirectionHint
                : "\(preset.voiceDirectionHint) 本句情绪：\(emotionTone)。"
            let initialSpeed = max(1.0, min(1.22, suggestedSpeed))
            do {
                let data = try await WuMindShortDramaStore.shared.speech(gatewayURL: gw, userToken: token,
                    text: text, voice: neuralVoiceNamePublic(for: preset), format: "aac",
                    speed: initialSpeed, instructions: direction)
                try data.write(to: aacURL, options: [.atomic, .completeFileProtection])
                return aacURL
            } catch {
                if !Task.isCancelled { WuMindShortDramaStore.shared.lastError = "云端配音未完成。\(error.localizedDescription)" }
                return nil
            }
        }
        guard gatewayURL == nil, !Task.isCancelled else { return nil }

        // 2. Fallback: On-device AVSpeechSynthesizer with neutral pitch (1.0) & natural rate (only when gateway unavailable)
        let cafURL = tempDir.appendingPathComponent("vo_\(shotIndex).caf")
        if await synthesizeNeutralFallbackCAF(text: text, outputURL: cafURL) {
            return cafURL
        }
        return nil
    }

    /// Synthesizes each dialogue beat independently using its OWN speaker's resolved gender/voice preset,
    /// lays every beat non-overlappingly onto its scripted timestamp, and exports a single mixed M4A track.
    static func synthesizeMultiBeatDialogueTrack(
        beats: [WuMindDialogueBeat],
        characters: [WuMindDramaCharacter],
        fallbackPreset: WuMindDramaVoicePreset,
        fallbackEmotion: String = "",
        shotDurationSeconds: Double,
        tempDir: URL,
        shotIndex: Int,
        gatewayURL: String?,
        gatewayUserToken: String?
    ) async -> URL? {
        let activeBeats = beats
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startSeconds < $1.startSeconds }
        guard !activeBeats.isEmpty else { return nil }

        let composition = AVMutableComposition()
        guard let mixedTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return nil
        }

        let safeShotDur = max(1.0, shotDurationSeconds)
        var lastEnd = CMTime.zero
        var insertedCount = 0

        for (bIdx, beat) in activeBeats.enumerated() {
            if Task.isCancelled { return nil }
            let cleanText = beat.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }
            let resolvedPreset = WuMindDramaSoundInputs.voice(for: beat, characters: characters, fallback: fallbackPreset)
            let beatEmotion = beat.emotionTone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? fallbackEmotion
                : beat.emotionTone
            let scheduledStart = max(0.0, min(beat.startSeconds, max(0.0, safeShotDur - 0.3)))
            let insertAt = CMTimeMaximum(CMTime(seconds: scheduledStart, preferredTimescale: 600), lastEnd)
            let maxRoom = max(0.35, safeShotDur - CMTimeGetSeconds(insertAt))
            let beatWindow = max(0.35, min(maxRoom, max(beat.endSeconds - beat.startSeconds, 0.8)))
            let audit = WuMindShortDramaEngine.dialogueSpeechAudit(dialogue: cleanText, shotSeconds: beatWindow)

            guard let segURL = await synthesizeVoiceoverAudio(
                text: cleanText,
                preset: resolvedPreset,
                emotionTone: beatEmotion,
                targetMaxSeconds: maxRoom,
                suggestedSpeed: audit.suggestedTTSSpeed,
                tempDir: tempDir,
                shotIndex: shotIndex * 100 + bIdx,
                gatewayURL: gatewayURL,
                gatewayUserToken: gatewayUserToken
            ) else { return nil }

            let segAsset = AVURLAsset(url: segURL)
            guard let segTrack = try? await segAsset.loadTracks(withMediaType: .audio).first,
                  let segDur = try? await segAsset.load(.duration) else { return nil }
            let segSec = CMTimeGetSeconds(segDur)
            guard segSec > 0.08 else { return nil }

            let availCM = CMTime(seconds: maxRoom, preferredTimescale: 600)
            if segSec <= maxRoom {
                if (try? mixedTrack.insertTimeRange(CMTimeRange(start: .zero, duration: segDur), of: segTrack, at: insertAt)) != nil {
                    lastEnd = CMTimeMaximum(lastEnd, CMTimeAdd(insertAt, segDur))
                    insertedCount += 1
                }
            } else {
                guard segSec <= maxRoom * 1.18 else { return nil }
                let clampedInput = segDur
                if (try? mixedTrack.insertTimeRange(CMTimeRange(start: .zero, duration: clampedInput), of: segTrack, at: insertAt)) != nil {
                    mixedTrack.scaleTimeRange(CMTimeRange(start: insertAt, duration: clampedInput), toDuration: availCM)
                    lastEnd = CMTimeMaximum(lastEnd, CMTimeAdd(insertAt, availCM))
                    insertedCount += 1
                }
            }
        }

        guard insertedCount > 0, insertedCount == activeBeats.count else { return nil }
        let outURL = tempDir.appendingPathComponent("multibeat_vo_\(shotIndex)_\(UUID().uuidString.prefix(4)).m4a")
        try? FileManager.default.removeItem(at: outURL)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        exporter.outputURL = outURL
        exporter.outputFileType = .m4a
        let exportBox = ExportCancelBox(exporter)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously {
                    cont.resume()
                }
            }
        } onCancel: {
            exportBox.cancel()
        }
        guard exporter.status == .completed,
              FileManager.default.fileExists(atPath: outURL.path) else {
            return nil
        }
        return outURL
    }

    @MainActor
    private static func synthesizeNeutralFallbackCAF(
        text: String,
        outputURL: URL
    ) async -> Bool {
        try? FileManager.default.removeItem(at: outputURL)
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = 1.0

        let sink = VoiceoverBufferSink(outputURL: outputURL)
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            sink.attachContinuation(cont)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 4.0) {
                sink.finishIfNeeded()
            }
            synthesizer.write(utterance) { buffer in
                sink.consume(buffer)
            }
        }
        _ = synthesizer
        return ok
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t ")
        let clean = raw.components(separatedBy: bad).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "WUMIND_Drama" : String(clean.prefix(24))
    }
}

private final class ExportCancelBox: @unchecked Sendable {
    private let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
    func cancel() { session.cancelExport() }
}

/// Thread-safe bridge for `AVSpeechSynthesizer.write(_:toBufferCallback:)` so Swift 6 strict concurrency stays 0 warnings.
private final class VoiceoverBufferSink: @unchecked Sendable {
    private let lock = NSLock()
    private let outputURL: URL
    private var audioFile: AVAudioFile?
    private var wroteFrames = false
    private var isFinished = false
    private var continuation: CheckedContinuation<Bool, Never>?

    init(outputURL: URL) {
        self.outputURL = outputURL
    }

    func attachContinuation(_ cont: CheckedContinuation<Bool, Never>) {
        lock.lock()
        continuation = cont
        lock.unlock()
    }

    func consume(_ buffer: AVAudioBuffer) {
        lock.lock()
        guard !isFinished, let pcm = buffer as? AVAudioPCMBuffer else {
            lock.unlock()
            return
        }
        if pcm.frameLength == 0 {
            isFinished = true
            let cont = continuation
            continuation = nil
            audioFile = nil
            let success = wroteFrames
            lock.unlock()
            cont?.resume(returning: success)
            return
        }
        do {
            if audioFile == nil {
                audioFile = try AVAudioFile(
                    forWriting: outputURL,
                    settings: pcm.format.settings,
                    commonFormat: pcm.format.commonFormat,
                    interleaved: pcm.format.isInterleaved
                )
            }
            try audioFile?.write(from: pcm)
            wroteFrames = true
        } catch {
            // Skip corrupted frame cleanly
        }
        lock.unlock()
    }

    func finishIfNeeded() {
        lock.lock()
        isFinished = true
        let cont = continuation
        continuation = nil
        audioFile = nil
        let success = wroteFrames
        lock.unlock()
        cont?.resume(returning: success)
    }
}
