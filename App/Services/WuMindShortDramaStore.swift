import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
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
    }

    @Published var project: WuMindShortDramaProject
    @Published var publishVariants: [WuMindPlatformPublishVariant]
    @Published var isGeneratingStoryboard = false
    @Published var storyboardStatus = ""
    @Published var activeShotGenerationID: UUID?
    @Published var activeShotProgress: AIVideoTool.ProgressUpdate?
    @Published var isExportingMP4 = false
    @Published var exportStatus = ""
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
    @Published var takeThumbnails: [UUID: UIImage] = [:]
    @Published var lastExportSummary: WuMindShortDramaExportSummary?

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

    var isDouyinAuthorized: Bool {
        Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
    }

    @Published var isBatchShooting = false
    @Published var batchProgressText = ""

    private var storyboardTask: Task<Void, Never>?
    private var shotTask: Task<Void, Never>?
    private var batchShootTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var publishTask: Task<Void, Never>?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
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

        let initialProject: WuMindShortDramaProject
        if let restored = Self.loadSavedProject(ownerID: owner) {
            initialProject = restored
        } else {
            initialProject = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: Self.initialPreferredEngine())
        }
        self.project = initialProject

        let authorized = Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
        if let savedVariants = Self.loadSavedPublishVariants(projectID: initialProject.id),
           savedVariants.count == WuMindPublishPlatform.allCases.count {
            self.publishVariants = savedVariants
        } else {
            self.publishVariants = WuMindMultiPlatformPublishEngine.buildVariants(
                from: initialProject,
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

        activeOwnerID = normalized
        exportedMP4URL = nil
        lastExportSummary = nil
        takeThumbnails.removeAll()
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

        let nextProject = Self.loadSavedProject(ownerID: normalized)
            ?? WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: Self.initialPreferredEngine())
        project = nextProject
        let authorized = Keychain.douyinOpenID != nil && Keychain.douyinAccessToken != nil
        if let savedVariants = Self.loadSavedPublishVariants(projectID: nextProject.id),
           savedVariants.count == WuMindPublishPlatform.allCases.count {
            publishVariants = savedVariants
        } else {
            publishVariants = WuMindMultiPlatformPublishEngine.buildVariants(
                from: nextProject,
                douyinAccountName: savedDouyinName,
                douyinAuthorized: authorized
            )
        }
    }

    private static func initialPreferredEngine() -> WuMindDramaVideoEngine {
        if Keychain.volcengineArkAPIKey != nil { return .seedance }
        if Keychain.klingAccessKey != nil && Keychain.klingSecretKey != nil { return .kling }
        if Keychain.providerChatAPIKey(.grok) != nil { return .grok }
        if Keychain.providerChatAPIKey(.openAI) != nil { return .sora2 }
        if Keychain.providerChatAPIKey(.gemini) != nil { return .veo3 }
        return .seedance
    }

    func hasOwnKey(for engine: WuMindDramaVideoEngine) -> Bool {
        switch engine {
        case .seedance:
            return Keychain.volcengineArkAPIKey != nil
        case .kling:
            return Keychain.klingAccessKey != nil && Keychain.klingSecretKey != nil
        case .grok:
            return Keychain.providerChatAPIKey(.grok) != nil
        case .sora2:
            return Keychain.providerChatAPIKey(.openAI) != nil
        case .veo3:
            return Keychain.providerChatAPIKey(.gemini) != nil
        }
    }

    func managedCatalogModel(for engine: WuMindDramaVideoEngine) -> WuMindCatalogModel? {
        let store = WuMindStore.shared
        guard store.channel == .managed, store.hasGatewayURL else { return nil }
        let videoModels = store.enabledManagedVideoModels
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
            return hasOwnKey(for: engine) ? "自有 API Key" : "待配置个人凭据"
        }
        if let managed = managedCatalogModel(for: engine) {
            return "WUMIND 内置（\(managed.id)）"
        }
        return "未配置"
    }

    func generationPlan(for shot: WuMindDramaShot, engine: WuMindDramaVideoEngine) -> WuMindDramaShotGenerationPlan {
        let character = project.character(for: shot)
        let hasRef = character?.referenceImageBase64?.isEmpty == false
        let managed = managedCatalogModel(for: engine)
        let customDurations = managed?.supportedParams?.seconds
        let customPerSec = (managed?.pricingMode == "per_second" && (managed?.unitPriceYuan ?? 0) > 0)
            ? managed?.unitPriceYuan
            : nil
        return engine.generationPlan(
            timelineSeconds: shot.durationSeconds,
            aspectRatio: .portrait9x16,
            hasReferenceImage: hasRef,
            customSupportedDurations: customDurations,
            customUnitPricePerSecondYuan: customPerSec
        )
    }

    func preferredConfiguredEngine() -> WuMindDramaVideoEngine {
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
        if let customID = shot.preferredManagedModelID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customID.isEmpty,
           let exact = videoModels.first(where: { $0.id == customID }) {
            return exact
        }
        if let projectDefault = project.defaultManagedModelID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !projectDefault.isEmpty,
           let exact = videoModels.first(where: { $0.id == projectDefault }) {
            return exact
        }
        return managedCatalogModel(for: shot.preferredEngine) ?? videoModels.first
    }

    func updateShotDetails(
        shotID: UUID,
        visualPrompt: String? = nil,
        dialogue: String? = nil,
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
            project.shots[idx].dialogue = trimmed
            project.shots[idx].subtitleText = trimmed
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

    func setSubtitleStyle(_ style: WuMindDramaSubtitleStyle) {
        project.subtitleStyle = style
        exportedMP4URL = nil
        lastExportSummary = nil
        project.updatedAt = Date()
        persistProject()
    }

    func applyDefaultManagedModelToAllShots(_ modelID: String, includeRendered: Bool = false) {
        let cleanID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty else { return }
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
            if includeRendered || !project.shots[i].isRendered {
                project.shots[i].preferredManagedModelID = cleanID
                project.shots[i].preferredEngine = mappedEngine
                updatedCount += 1
            }
        }
        project.updatedAt = Date()
        persistProject()
        let display = WuMindStore.shared.enabledManagedVideoModels.first(where: { $0.id == cleanID })?.displayName ?? cleanID
        lastError = nil
        lastNotice = "已将「\(display)」应用到 \(updatedCount) 个镜头（后续新拍与重拍均按此模型执行）。"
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

    func ensureTakeThumbnail(for take: WuMindShotTake) {
        if takeThumbnails[take.id] != nil { return }
        guard let url = mediaURL(for: take) else { return }
        let takeID = take.id
        Task { @MainActor [weak self] in
            let image = await Self.extractVideoThumbnail(url: url, atSeconds: 0.25, maxSide: 420)
            guard let self, let image else { return }
            self.takeThumbnails[takeID] = image
        }
    }

    nonisolated private static func extractVideoThumbnail(url: URL, atSeconds: Double, maxSide: CGFloat) async -> UIImage? {
        await Task.detached(priority: .utility) { () -> UIImage? in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSide, height: maxSide)
            let target = CMTime(seconds: max(0.0, atSeconds), preferredTimescale: 600)
            guard let cgImage = try? generator.copyCGImage(at: target, actualTime: nil) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }.value
    }

    nonisolated private static func extractVideoFrameBase64(url: URL, atFraction: Double, maxSide: CGFloat) async -> String? {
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
        let missingIDs = project.characters.filter { ($0.referenceImageBase64 ?? "").isEmpty }.map(\.id)
        guard !missingIDs.isEmpty else {
            lastNotice = "所有角色均已锁定定妆照。"
            return
        }
        isGeneratingAllPortraits = true
        lastError = nil
        lastNotice = nil
        Task { @MainActor [weak self] in
            defer { self?.isGeneratingAllPortraits = false }
            var okCount = 0
            for cid in missingIDs {
                guard let self else { return }
                if let b64 = await self.ensureCharacterPortraitLocked(characterID: cid, forceRegenerate: false), !b64.isEmpty {
                    okCount += 1
                }
            }
            if let self {
                if okCount == missingIDs.count {
                    self.lastNotice = "已锁定全部 \(okCount) 位角色定妆照，开始出片时将自动按此锁脸。"
                    Haptics.success()
                } else {
                    self.lastNotice = "已锁定 \(okCount)/\(missingIDs.count) 位角色定妆照，未成功的角色可单独重试或从相册上传。"
                    Haptics.warning()
                }
            }
        }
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
        let existing = project.characters[idx].referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
            let token = try await store.ensureManagedAccount()
            let res = try await WuMindGatewayClient().generateManagedImages(
                gatewayURL: gatewayBaseURL,
                userToken: token,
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
            guard let first = res.data.first,
                  let rawData = Data(base64Encoded: first.b64_json),
                  let compressedB64 = await Self.compressReferenceImageBase64(from: rawData) else {
                lastError = "「\(character.name)」定妆照解码失败。"
                return nil
            }
            updateCharacterReferenceImage(characterID: characterID, jpegBase64: compressedB64)
            // Clear stale shot keyframes for this character if portrait was regenerated manually
            if forceRegenerate {
                var dirty = false
                for i in project.shots.indices where project.shots[i].characterID == characterID {
                    if project.shots[i].keyframeImageBase64 != nil {
                        project.shots[i].keyframeImageBase64 = nil
                        dirty = true
                    }
                }
                if dirty {
                    project.updatedAt = Date()
                    persistProject()
                }
            }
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

        let shot = project.shots[sIdx]
        var refPortraitB64: String? = nil
        if let cid = shot.characterID {
            refPortraitB64 = await ensureCharacterPortraitLocked(characterID: cid, forceRegenerate: false)
        }
        guard let refPortraitB64, !refPortraitB64.isEmpty,
              let refData = Data(base64Encoded: refPortraitB64) else {
            return existing.isEmpty ? nil : existing
        }

        let snapshotProject = project
        guard let currentShot = snapshotProject.shots.first(where: { $0.id == shotID }) else { return nil }
        let character = snapshotProject.character(for: currentShot)
        let prompt = WuMindShortDramaEngine.shotKeyframePrompt(
            for: currentShot,
            character: character,
            project: snapshotProject,
            reshootInstruction: reshootInstruction
        )
        let gatewayBaseURL = store.gatewayBaseURL
        let refObj = AIImageTool.ReferenceImage(
            data: refData,
            mimeType: "image/jpeg",
            filename: "character_\(currentShot.characterID?.uuidString.prefix(8) ?? "lead").jpg"
        )

        generatingKeyframeShotID = shotID
        defer {
            if generatingKeyframeShotID == shotID { generatingKeyframeShotID = nil }
        }

        do {
            let token = try await store.ensureManagedAccount()
            let res = try await WuMindGatewayClient().generateManagedImages(
                gatewayURL: gatewayBaseURL,
                userToken: token,
                modelID: editModel.id,
                prompt: prompt,
                size: "1024x1536",
                aspectRatio: "9:16",
                quality: "medium",
                n: 1,
                outputFormat: "jpeg",
                referenceImage: refObj,
                idempotencyKey: "drama-kf-\(snapshotProject.id.uuidString.prefix(8))-\(shotID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
            )
            guard let first = res.data.first,
                  let rawData = Data(base64Encoded: first.b64_json),
                  let compressedB64 = await Self.compressReferenceImageBase64(from: rawData) else {
                return existing.isEmpty ? nil : existing
            }
            updateShotKeyframeImage(shotID: shotID, jpegBase64: compressedB64)
            return compressedB64
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastNotice = "本镜首帧锚点生成未成功（\(msg)），将改用角色定妆照直接锁脸出片。"
            return existing.isEmpty ? nil : existing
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
        lastError = nil
        project = WuMindShortDramaProject(
            title: title,
            premise: "",
            genre: .suspense,
            targetDurationSeconds: 36,
            characters: [],
            shots: [],
            globalSubtitlesEnabled: true,
            globalVoiceoverEnabled: false
        )
        lastNotice = "已创建空白短剧草稿。输入创意后点击「AI 生成分镜脚本」即可编排。"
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

    func shootAllUnrenderedShots() {
        guard !isBatchShooting else { return }
        let unrenderedIDs = project.shots.filter { !$0.isRendered }.map(\.id)
        guard !unrenderedIDs.isEmpty else {
            lastNotice = "所有分镜均已出片，无需重复生成。"
            return
        }
        batchShootTask?.cancel()
        isBatchShooting = true
        lastError = nil
        lastNotice = nil
        let total = unrenderedIDs.count
        batchShootTask = Task { @MainActor [weak self] in
            defer {
                self?.isBatchShooting = false
                self?.batchProgressText = ""
            }
            for (idx, sid) in unrenderedIDs.enumerated() {
                if Task.isCancelled { break }
                guard let self, let shot = self.project.shots.first(where: { $0.id == sid }) else { continue }
                self.batchProgressText = "正在批量拍摄 \(idx + 1)/\(total) 镜…"
                self.shootOrReshootSingleShot(
                    shotID: sid,
                    engine: shot.preferredEngine,
                    preferredManagedModelID: shot.preferredManagedModelID,
                    reshootInstruction: "",
                    keepDialogueAndVoice: true,
                    updatedDialogue: nil
                )
                // Wait for the current shotTask to complete before submitting the next shot
                if let currentShotTask = self.shotTask {
                    await currentShotTask.value
                }
                if self.lastError != nil {
                    self.lastNotice = "批量拍摄已在第 \(idx + 1)/\(total) 镜暂停（可修复后继续）。"
                    break
                }
            }
            if let self, !Task.isCancelled, self.lastError == nil {
                self.lastNotice = "批量拍摄完成（共处理 \(total) 个镜头），可前往「4 成片」合成 MP4。"
            }
        }
    }

    func loadSampleDrama() {
        cancelActiveTask()
        exportedMP4URL = nil
        lastError = nil
        project = WuMindShortDramaEngine.sampleVerticalDrama(defaultEngine: preferredConfiguredEngine())
        lastNotice = "已载入 6 镜 36 秒竖屏悬疑样板，可直接试剪、配参考图或单镜生成与重拍。"
        persistProject()
    }

    func generateStoryboard(
        premise: String,
        genre: WuMindDramaGenre,
        targetDurationSeconds: Int,
        using chatStore: WuMindStore
    ) {
        let cleanPremise = premise.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPremise.isEmpty else {
            lastError = "请先输入一句话短剧创意，例如：暴雨夜值班室收到明天的告警短信。"
            return
        }

        storyboardTask?.cancel()
        lastError = nil
        lastNotice = nil
        exportedMP4URL = nil
        isGeneratingStoryboard = true
        storyboardStatus = "正在用 WUMIND 编排 \(targetDurationSeconds) 秒 9:16 竖屏分镜与角色表…"
        beginBackgroundProtection(name: "WuMindShortDramaStoryboard")

        let preferredEngine = preferredConfiguredEngine()
        storyboardTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isGeneratingStoryboard = false
                    self?.storyboardStatus = ""
                    self?.endBackgroundProtection()
                }
            }
            do {
                let sys = WuMindShortDramaEngine.storyboardSystemPrompt(
                    premise: cleanPremise,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds
                )
                let userMsg = AIProviderMessage(
                    role: .user,
                    text: "短剧创意：\(cleanPremise)\n目标时长：\(targetDurationSeconds) 秒\n题材风格：\(genre.rawValue)"
                )
                let result = try await chatStore.runStatelessChat(
                    messages: [userMsg],
                    systemPrompt: sys,
                    deepThinking: false,
                    onAnswerDelta: { [weak self] partial in
                        self?.storyboardStatus = "正在生成分镜与台词（已输出 \(partial.count) 字）…"
                    }
                )
                try Task.checkCancellation()
                guard let self else { return }
                let parsed = WuMindShortDramaEngine.parseStoryboard(
                    from: result.answer,
                    premise: cleanPremise,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    defaultEngine: preferredEngine
                )
                self.project = parsed
                self.persistProject()
                self.lastNotice = "已生成《\(parsed.title)》共 \(parsed.shots.count) 镜分镜，可点任意镜头单独生成或重拍。"
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self else { return }
                // Even if chat model isn't configured yet, let user keep working with structured draft cleanly
                let fallback = WuMindShortDramaEngine.parseStoryboard(
                    from: "",
                    premise: cleanPremise,
                    genre: genre,
                    targetDurationSeconds: targetDurationSeconds,
                    defaultEngine: preferredEngine
                )
                self.project = fallback
                self.persistProject()
                let errText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.lastError = "智能分镜调用未成功（\(errText)），已为你生成可编辑的 \(fallback.shots.count) 镜结构草稿。"
                Haptics.warning()
            }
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
        updatedDialogue: String?
    ) {
        guard let shot = project.shots.first(where: { $0.id == shotID }) else { return }
        let useManaged = WuMindStore.shared.channel == .managed
        let managedModel: WuMindCatalogModel? = {
            guard useManaged else { return nil }
            let videoModels = WuMindStore.shared.enabledManagedVideoModels
            if let overrideID = preferredManagedModelID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !overrideID.isEmpty,
               let exact = videoModels.first(where: { $0.id == overrideID }) {
                return exact
            }
            if let shotIDPref = shot.preferredManagedModelID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !shotIDPref.isEmpty,
               let exact = videoModels.first(where: { $0.id == shotIDPref }) {
                return exact
            }
            return managedCatalogModel(for: engine) ?? videoModels.first
        }()

        if useManaged {
            guard managedModel != nil else {
                lastError = "内置通道尚无可用的视频模型，请先在模型广场启用或检查余额。"
                return
            }
        } else if !isEngineConfigured(engine) {
            lastError = "请先保存「\(engine.displayName)」官方接口凭据。"
            return
        }

        let genPlan: WuMindDramaShotGenerationPlan = {
            if useManaged, let managedModel {
                let character = project.character(for: shot)
                let hasRef = character?.referenceImageBase64?.isEmpty == false
                let customDurations = managedModel.supportedParams?.seconds
                let customPerSec = (managedModel.pricingMode == "per_second" && (managedModel.unitPriceYuan) > 0)
                    ? managedModel.unitPriceYuan
                    : nil
                return engine.generationPlan(
                    timelineSeconds: shot.durationSeconds,
                    aspectRatio: .portrait9x16,
                    hasReferenceImage: hasRef,
                    customSupportedDurations: customDurations,
                    customUnitPricePerSecondYuan: customPerSec
                )
            }
            return generationPlan(for: shot, engine: engine)
        }()
        if !useManaged, !genPlan.canSubmit {
            lastError = genPlan.aspectRatioWarning ?? "当前所选引擎不支持本镜参数配置。"
            return
        }

        shotTask?.cancel()
        lastError = nil
        lastNotice = nil
        activeShotGenerationID = shotID
        let stagePrefix = genPlan.needsTrimToTimeline
            ? "按 \(genPlan.generationDurationSeconds) 秒提交生成（导出时自动剪入 \(Int(shot.durationSeconds.rounded())) 秒时间线）…"
            : "正在按 \(genPlan.generationDurationSeconds) 秒提交单镜生成（其余时间线不变）…"
        activeShotProgress = .init(stage: stagePrefix, percent: 5, elapsedSeconds: 0)
        beginBackgroundProtection(name: "WuMindShortDramaSingleShot")

        let currentProject = project
        let character = currentProject.character(for: shot)
        let cleanInstruction = reshootInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReshoot = !shot.takes.isEmpty || !cleanInstruction.isEmpty

        let plan: WuMindShortDramaEngine.ReshootPlan
        if isReshoot {
            plan = WuMindShortDramaEngine.composeReshootPrompt(
                shot: shot,
                instruction: cleanInstruction,
                keepDialogueAndVoice: keepDialogueAndVoice,
                character: character,
                project: currentProject
            )
        } else {
            let prompt = WuMindShortDramaEngine.composeGenerationPrompt(
                for: shot,
                character: character,
                project: currentProject
            )
            plan = WuMindShortDramaEngine.ReshootPlan(
                updatedFraming: shot.cameraFraming,
                updatedVisualPrompt: shot.visualPrompt,
                finalGenerationPrompt: prompt,
                preservedDialogue: shot.dialogue,
                preservedVoiceLabel: character?.voicePreset.displayName
            )
        }

        let initialReferenceImage = shot.keyframeImageBase64 ?? character?.referenceImageBase64
        let durationInt: Int = {
            if let supported = managedModel?.supportedParams?.seconds, !supported.isEmpty {
                let target = max(1, Int(shot.durationSeconds.rounded()))
                if let ge = supported.sorted().first(where: { $0 >= target }) {
                    return ge
                }
                return supported.sorted().last ?? genPlan.generationDurationSeconds
            }
            return genPlan.generationDurationSeconds
        }()
        let portraitSize: String = {
            if let sizes = managedModel?.supportedParams?.sizes, !sizes.isEmpty {
                if let exact = sizes.first(where: { $0 == "720x1280" || $0 == "1080x1920" || $0 == "9:16" }) {
                    return exact
                }
                if let vertical = sizes.first(where: { s in
                    let parts = s.split(separator: "x").compactMap { Int($0) }
                    return parts.count == 2 && parts[1] > parts[0]
                }) {
                    return vertical
                }
                return managedModel?.supportedParams?.defaultSize ?? sizes.first ?? "720x1280"
            }
            return managedModel?.supportedParams?.defaultSize ?? "720x1280"
        }()
        let timelineSec = shot.durationSeconds
        let estimatedCost: Double = {
            if let managedModel {
                if managedModel.pricingMode == "per_second", managedModel.unitPriceYuan > 0 {
                    return managedModel.unitPriceYuan * Double(durationInt)
                }
                if managedModel.unitPriceYuan > 0 {
                    return managedModel.unitPriceYuan
                }
            }
            return genPlan.estimatedCostYuan
        }()
        let nextTakeNumber = (shot.takes.map(\.takeNumber).max() ?? 0) + 1
        let projectID = currentProject.id
        let shotTitle = shot.title
        let gatewayBaseURL = WuMindStore.shared.gatewayBaseURL
        let idempotencyKey = "drama-\(projectID.uuidString.prefix(8))-\(shotID.uuidString.prefix(8))-t\(nextTakeNumber)"
        let taskChainID = "drama-\(projectID.uuidString)"
        let modelSupportsRef = (managedModel?.supportedParams?.supportsInputReference == true)
            || (managedModel?.supportsReferenceImage == true)
            || engine.supportsReferenceImage
        let audioMode = currentProject.audioMode
        let requestNativeAudio = (audioMode != .unifiedNeuralDubbing)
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
            prompt: plan.finalGenerationPrompt,
            modelID: managedModel?.id ?? engine.defaultModelID,
            params: [
                "taskChainID": taskChainID,
                "dramaProjectID": projectID.uuidString,
                "shotID": shotID.uuidString,
                "timelineSeconds": String(format: "%.1f", timelineSec),
                "generationSeconds": "\(durationInt)",
                "aspectRatio": "9:16",
                "size": portraitSize,
                "engine": engine.rawValue,
                "channel": useManaged ? "managed" : "own_api",
                "audioMode": audioMode.rawValue,
            ],
            status: "in_progress",
            progress: 8,
            idempotencyKey: idempotencyKey
        )
        let workID = workItem.id

        let arkKey = !useManaged && engine == .seedance ? (Keychain.volcengineArkAPIKey ?? "") : ""
        let arkModel = arkModelID
        let arkURL = arkBaseURL.isEmpty ? nil : arkBaseURL
        let klingAK = !useManaged && engine == .kling ? (Keychain.klingAccessKey ?? "") : ""
        let klingSK = !useManaged && engine == .kling ? (Keychain.klingSecretKey ?? "") : ""
        let klingModel = klingModelName
        let klingGenMode = klingMode
        let klingURL = klingBaseURL.isEmpty ? nil : klingBaseURL
        let grokKey = !useManaged && engine == .grok ? (Keychain.providerChatAPIKey(.grok) ?? "") : ""
        let grokBase = AIProviderEndpoints.baseURL(for: .grok)
        let openAIKey = !useManaged && engine == .sora2 ? (Keychain.providerChatAPIKey(.openAI) ?? "") : ""
        let openAIBase = AIProviderEndpoints.baseURL(for: .openAI)
        let geminiKey = !useManaged && engine == .veo3 ? (Keychain.providerChatAPIKey(.gemini) ?? "") : ""
        let geminiBase = AIProviderEndpoints.baseURL(for: .gemini)

        shotTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.activeShotGenerationID = nil
                    self?.activeShotProgress = nil
                    self?.endBackgroundProtection()
                }
            }
            var submittedJobID: String? = nil
            var upstreamConfirmedFailed = false
            do {
                guard let self else { return }

                // Stage 0: 3-Layer Character Lock (Canonical Portrait -> Shot 9:16 Keyframe Anchor -> Fallback Frame)
                var chosenRefBase64: String? = initialReferenceImage
                var usedKeyframeAnchor = false
                if useManaged, currentProject.autoLockCharacterPortraits, let char = character {
                    var portraitB64 = char.referenceImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if portraitB64 == nil || portraitB64?.isEmpty == true {
                        self.activeShotProgress = .init(
                            stage: "正在为「\(char.name)」自动生成锁定定妆照…",
                            percent: 6,
                            elapsedSeconds: 0
                        )
                        portraitB64 = await self.ensureCharacterPortraitLocked(characterID: char.id, forceRegenerate: false)
                    }
                    if modelSupportsRef {
                        let needFreshKeyframe = (shot.keyframeImageBase64?.isEmpty != false) || !cleanInstruction.isEmpty
                        if needFreshKeyframe {
                            self.activeShotProgress = .init(
                                stage: "正在基于「\(char.name)」定妆照生成本镜 9:16 首帧锚点…",
                                percent: 10,
                                elapsedSeconds: 0
                            )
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
                } else if modelSupportsRef {
                    if let existingKF = shot.keyframeImageBase64, !existingKF.isEmpty {
                        chosenRefBase64 = existingKF
                        usedKeyframeAnchor = true
                    }
                }

                if modelSupportsRef && (chosenRefBase64?.isEmpty != false) {
                    if let donorFrame = await self.extractFrameBase64FromPreviousSameCharacterTake(for: shot),
                       !donorFrame.isEmpty {
                        chosenRefBase64 = donorFrame
                    }
                }

                try Task.checkCancellation()
                let latestShot = self.project.shots.first(where: { $0.id == shotID }) ?? shot
                let latestChar = self.project.character(for: latestShot) ?? character
                let passFirstFrame = modelSupportsRef ? formatDataURI(chosenRefBase64) : nil
                let passLastFrame = (modelSupportsRef && (managedModel?.supportedParams?.supportsFirstLastFrame ?? true))
                    ? formatDataURI(latestShot.endKeyframeImageBase64)
                    : nil
                let passPortraitURI = modelSupportsRef ? formatDataURI(latestChar?.referenceImageBase64) : nil
                let subjectRefURIs: [String] = {
                    guard modelSupportsRef,
                          (managedModel?.supportedParams?.supportsSubjectReference ?? true),
                          let portraitURI = passPortraitURI else {
                        return []
                    }
                    return [portraitURI]
                }()
                let passInputRef = passFirstFrame
                let hasRefLocked = (passFirstFrame != nil || !subjectRefURIs.isEmpty)
                let finalPlan: WuMindShortDramaEngine.ReshootPlan = isReshoot
                    ? WuMindShortDramaEngine.composeReshootPrompt(
                        shot: latestShot,
                        instruction: cleanInstruction,
                        keepDialogueAndVoice: keepDialogueAndVoice,
                        character: latestChar,
                        project: self.project,
                        hasReferenceImage: hasRefLocked,
                        hasLastFrame: passLastFrame != nil,
                        requestNativeAudio: requestNativeAudio
                    )
                    : WuMindShortDramaEngine.ReshootPlan(
                        updatedFraming: latestShot.cameraFraming,
                        updatedVisualPrompt: latestShot.visualPrompt,
                        finalGenerationPrompt: WuMindShortDramaEngine.composeGenerationPrompt(
                            for: latestShot,
                            character: latestChar,
                            project: self.project,
                            hasReferenceImage: hasRefLocked,
                            hasLastFrame: passLastFrame != nil,
                            requestNativeAudio: requestNativeAudio
                        ),
                        preservedDialogue: latestShot.dialogue,
                        preservedVoiceLabel: latestChar?.voicePreset.displayName
                    )

                var mp4Data: Data
                let resolvedModelID: String
                var remoteWorkID: String? = nil
                var gatewayUserTokenForTTS: String? = nil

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
                    let submitted = try await client.submitManagedVideo(
                        gatewayURL: gatewayBaseURL,
                        userToken: gatewayUserToken,
                        modelID: managedModel.id,
                        prompt: finalPlan.finalGenerationPrompt,
                        seconds: durationInt,
                        size: portraitSize,
                        idempotencyKey: idempotencyKey,
                        inputReference: passInputRef,
                        firstFrame: passFirstFrame,
                        lastFrame: passLastFrame,
                        referenceImages: subjectRefURIs,
                        soundEnabled: requestNativeAudio
                    )
                    submittedJobID = submitted.id
                    remoteWorkID = submitted.workID
                    await MainActor.run {
                        WuMindWorksStore.shared.updateProgress(id: workID, status: submitted.status, progress: max(12, submitted.progress ?? 12), upstreamJobID: submitted.id, videoJobOrigin: .init(gateway: gatewayBaseURL, accountID: accountID, jobID: submitted.id))
                    }
                    let pollStart = Date()
                    var currentJob = submitted
                    while !currentJob.isCompleted && !currentJob.isFailed {
                        try Task.checkCancellation()
                        let elapsed = Int(Date().timeIntervalSince(pollStart))
                        if elapsed > 600 {
                            throw AIVideoToolError.generationFailed("查询超时（超过 10 分钟），服务器可能仍在渲染，请到工作台用原任务编号恢复查询。")
                        }
                        await MainActor.run { [weak self] in
                            self?.activeShotProgress = .init(
                                stage: "WUMIND 云端生成中（\(managedModel.id) · \(durationInt) 秒）…",
                                percent: max(15, min(92, currentJob.progress ?? 20)),
                                elapsedSeconds: Double(elapsed)
                            )
                        }
                        try await Task.sleep(nanoseconds: 4_000_000_000)
                        currentJob = try await client.fetchManagedVideoStatus(
                            gatewayURL: gatewayBaseURL,
                            userToken: gatewayUserToken,
                            jobID: submitted.id
                        )
                    }
                    if currentJob.isFailed {
                        upstreamConfirmedFailed = true
                        throw AIVideoToolError.generationFailed(currentJob.error ?? "云端视频生成失败。")
                    }
                    await MainActor.run { [weak self] in
                        self?.activeShotProgress = .init(stage: "正在下载生成的 MP4 片段…", percent: 95, elapsedSeconds: Date().timeIntervalSince(pollStart))
                    }
                    mp4Data = try await client.downloadManagedVideoContent(
                        gatewayURL: gatewayBaseURL,
                        userToken: gatewayUserToken,
                        jobID: submitted.id
                    )
                } else {
                    switch engine {
                    case .seedance:
                        resolvedModelID = arkModel
                        mp4Data = try await VolcengineArkSeedanceClient().generate(
                            prompt: finalPlan.finalGenerationPrompt,
                            aspectRatio: .portrait9x16,
                            durationSeconds: durationInt,
                            resolution: .hd720,
                            referenceImageBase64: chosenRefBase64,
                            config: .init(apiKey: arkKey, modelID: arkModel, baseURL: arkURL)
                        ) { [weak self] update in
                            let store = self
                            await MainActor.run {
                                store?.activeShotProgress = update
                            }
                        }

                    case .kling:
                        resolvedModelID = klingModel
                        mp4Data = try await KlingOfficialVideoClient().generate(
                            prompt: finalPlan.finalGenerationPrompt,
                            aspectRatio: .portrait9x16,
                            durationSeconds: durationInt,
                            referenceImageBase64: chosenRefBase64,
                            config: .init(
                                accessKey: klingAK,
                                secretKey: klingSK,
                                modelName: klingModel,
                                mode: klingGenMode,
                                baseURL: klingURL
                            )
                        ) { [weak self] update in
                            let store = self
                            await MainActor.run {
                                store?.activeShotProgress = update
                            }
                        }

                    case .grok:
                        guard let model = AIVideoTool.models.first(where: { $0.provider == .grok }) else {
                            throw MultiProviderAIError.unsupportedModel
                        }
                        resolvedModelID = model.id
                        mp4Data = try await AIVideoTool().generate(
                            model: model,
                            apiKey: grokKey,
                            prompt: finalPlan.finalGenerationPrompt,
                            options: .init(aspectRatio: .portrait9x16, durationSeconds: durationInt, resolution: .hd720, customBaseURL: grokBase)
                        ) { [weak self] update in
                            let store = self
                            await MainActor.run {
                                store?.activeShotProgress = update
                            }
                        }

                    case .sora2:
                        guard let model = AIVideoTool.models.first(where: { $0.id == "sora-2" }) else {
                            throw MultiProviderAIError.unsupportedModel
                        }
                        resolvedModelID = model.id
                        mp4Data = try await AIVideoTool().generate(
                            model: model,
                            apiKey: openAIKey,
                            prompt: finalPlan.finalGenerationPrompt,
                            options: .init(aspectRatio: .portrait9x16, durationSeconds: durationInt, resolution: .hd720, customBaseURL: openAIBase)
                        ) { [weak self] update in
                            let store = self
                            await MainActor.run {
                                store?.activeShotProgress = update
                            }
                        }

                    case .veo3:
                        guard let model = AIVideoTool.models.first(where: { $0.id == "gemini-omni-1.2-flash" })
                            ?? AIVideoTool.models.first(where: { $0.provider == .gemini }) else {
                            throw MultiProviderAIError.unsupportedModel
                        }
                        resolvedModelID = model.id
                        mp4Data = try await AIVideoTool().generate(
                            model: model,
                            apiKey: geminiKey,
                            prompt: finalPlan.finalGenerationPrompt,
                            options: .init(aspectRatio: .portrait9x16, durationSeconds: durationInt, resolution: .hd720, customBaseURL: geminiBase)
                        ) { [weak self] update in
                            let store = self
                            await MainActor.run {
                                store?.activeShotProgress = update
                            }
                        }
                    }
                }

                try Task.checkCancellation()
                let filename = "shot_\(shotID.uuidString.prefix(8))_take\(nextTakeNumber).mp4"
                let dir = Self.projectMediaDir(projectID: projectID, create: true)
                let fileURL = dir.appendingPathComponent(filename)
                try mp4Data.write(to: fileURL, options: [.atomic, .completeFileProtection])

                // Stage 4: Real audio check (missing track OR silent AAC) + automatic Cloud Neural TTS dubbing
                let hasNativeAudio = await WuMindShortDramaComposer.clipHasAudibleAudioTrack(url: fileURL)
                let effectiveDialogue = (keepDialogueAndVoice ? shot.dialogue : (updatedDialogue ?? shot.dialogue))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let shouldAutoDub: Bool = {
                    switch audioMode {
                    case .smartAuto:
                        return !hasNativeAudio && !effectiveDialogue.isEmpty
                    case .unifiedNeuralDubbing:
                        return !effectiveDialogue.isEmpty
                    case .nativeOnly:
                        return false
                    }
                }()
                var hasDubbedAudio = false
                if shouldAutoDub {
                    self.activeShotProgress = .init(
                        stage: !hasNativeAudio
                            ? "检测到本镜无有效声音，正在用云端神经配音补全…"
                            : "正在合成角色专属云端神经配音…",
                        percent: 97,
                        elapsedSeconds: 0
                    )
                    let dubTempDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("wumind-drama-dub-\(UUID().uuidString.prefix(8))", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dubTempDir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: dubTempDir) }

                    var ttsToken: String? = gatewayUserTokenForTTS
                    if useManaged && ttsToken == nil {
                        ttsToken = try? await WuMindStore.shared.ensureManagedAccount()
                    }
                    if let voURL = await WuMindShortDramaComposer.synthesizeVoiceoverAudio(
                        text: effectiveDialogue,
                        preset: character?.voicePreset ?? .narrator,
                        tempDir: dubTempDir,
                        shotIndex: nextTakeNumber,
                        gatewayURL: useManaged ? gatewayBaseURL : nil,
                        gatewayUserToken: ttsToken
                    ) {
                        let muxOutURL = dubTempDir.appendingPathComponent("dubbed_\(filename)")
                        if (try? await WuMindShortDramaComposer.muxVoiceoverOntoSingleClip(
                            videoURL: fileURL,
                            audioURL: voURL,
                            hasExistingAudio: hasNativeAudio,
                            duckExistingAudio: audioMode == .unifiedNeuralDubbing,
                            outputURL: muxOutURL
                        )) != nil,
                           let dubbedBytes = try? Data(contentsOf: muxOutURL),
                           !dubbedBytes.isEmpty {
                            try? dubbedBytes.write(to: fileURL, options: [.atomic, .completeFileProtection])
                            mp4Data = dubbedBytes
                            hasDubbedAudio = true
                        }
                    }
                }

                let measuredDuration = await Self.measureActualVideoDurationSeconds(url: fileURL) ?? Double(durationInt)
                let take = WuMindShotTake(
                    takeNumber: nextTakeNumber,
                    engine: engine,
                    modelID: resolvedModelID,
                    promptUsed: finalPlan.finalGenerationPrompt,
                    revisionNote: cleanInstruction.isEmpty ? "首版生成" : cleanInstruction,
                    videoFilename: filename,
                    durationSeconds: measuredDuration,
                    estimatedCostYuan: estimatedCost,
                    usedReferenceImage: hasRefLocked,
                    hasNativeAudio: hasNativeAudio,
                    hasDubbedAudio: hasDubbedAudio,
                    usedKeyframeAnchor: usedKeyframeAnchor && hasRefLocked,
                    usedLastFrame: passLastFrame != nil,
                    usedSubjectReference: !subjectRefURIs.isEmpty
                )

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
                self.persistProject()
                self.ensureTakeThumbnail(for: take)
                let renderedNow = WuMindShortDramaEngine.renderedShotCount(for: self.project)
                let totalNow = self.project.shots.count
                let trimNote = genPlan.needsTrimToTimeline
                    ? "（已生成 \(durationInt) 秒，导出将自动剪入 \(Int(timelineSec.rounded())) 秒时间线）"
                    : ""
                let lockBadge = usedKeyframeAnchor && hasRefLocked ? "已锁首帧" : (hasRefLocked ? "已锁脸" : "文字描述")
                let audioBadge = hasDubbedAudio ? "云端补音完成" : (hasNativeAudio ? "原生有声" : "无音轨")
                self.lastNotice = "已完成本镜 Take \(nextTakeNumber)（\(resolvedModelID) · \(lockBadge) · \(audioBadge)），已生成镜头 \(renderedNow)/\(totalNow)\(trimNote)，其余镜头未改动。"
                Haptics.success()
            } catch is CancellationError {
                await MainActor.run {
                    if let jobID = submittedJobID, !jobID.isEmpty {
                        WuMindWorksStore.shared.markStatusUnconfirmed(
                            id: workID,
                            upstreamJobID: jobID,
                            message: "页面已离开，任务号 \(jobID) 可能仍在云端生成，请在工作台点击「恢复查询」，不会重复扣费。"
                        )
                    } else {
                        WuMindWorksStore.shared.failWork(id: workID, errorMessage: "用户已取消提交")
                    }
                }
            } catch {
                guard let self else { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let classification = WuMindVideoJobFailureClassifier.classify(
                    upstreamJobID: submittedJobID,
                    upstreamConfirmedFailed: upstreamConfirmedFailed
                )
                if classification == .pollStatusUnconfirmed {
                    let unconfirmedMsg = "暂时无法确认进度（\(msg)）。服务器可能仍在生成（任务号 \(submittedJobID ?? "")），请在工作台点「恢复查询」，不要重复提交。"
                    WuMindWorksStore.shared.markStatusUnconfirmed(id: workID, upstreamJobID: submittedJobID, message: unconfirmedMsg)
                    self.lastError = unconfirmedMsg
                } else {
                    WuMindWorksStore.shared.failWork(id: workID, errorMessage: msg)
                    self.lastError = msg
                }
                Haptics.warning()
            }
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
        project.shots[idx] = updated
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
    }

    func updateCharacterVoice(characterID: UUID, voice: WuMindDramaVoicePreset) {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }) else { return }
        project.characters[idx].voicePreset = voice
        project.updatedAt = Date()
        exportedMP4URL = nil
        persistProject()
    }

    func updateCharacterReferenceImage(characterID: UUID, jpegBase64: String?) {
        guard let idx = project.characters.firstIndex(where: { $0.id == characterID }) else { return }
        project.characters[idx].referenceImageBase64 = jpegBase64
        project.updatedAt = Date()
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
        let useManagedTTS = WuMindStore.shared.channel == .managed && WuMindStore.shared.hasGatewayURL
        let gatewayBaseURL = WuMindStore.shared.gatewayBaseURL

        exportTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isExportingMP4 = false
                    self?.exportStatus = ""
                    self?.endBackgroundProtection()
                }
            }
            do {
                let ttsToken: String? = useManagedTTS ? (try? await WuMindStore.shared.ensureManagedAccount()) : nil
                let summary = try await WuMindShortDramaComposer.exportVerticalMP4WithSummary(
                    project: snapshot,
                    mediaDirectory: mediaDir,
                    gatewayURL: useManagedTTS ? gatewayBaseURL : nil,
                    gatewayUserToken: ttsToken
                ) { [weak self] stage in
                    let store = self
                    await MainActor.run {
                        store?.exportStatus = stage
                    }
                }
                try Task.checkCancellation()
                guard let self else { return }
                let outputURL = summary.url
                self.exportedMP4URL = outputURL
                self.lastExportSummary = summary
                let rendered = summary.includedShotCount
                let total = summary.totalShotCount
                // Archive real finished MP4 into WuMindWorksStore so user can revisit/share it anytime
                if let mp4Data = try? Data(contentsOf: outputURL), !mp4Data.isEmpty {
                    let archiveItem = WuMindWorksStore.shared.recordSubmittedTask(
                        workType: .video,
                        title: "《\(snapshot.title)》短剧成片 (\(rendered)/\(total)镜)",
                        prompt: snapshot.premise,
                        modelID: "wumind-drama-composer",
                        params: [
                            "dramaProjectID": snapshot.id.uuidString,
                            "renderedShots": "\(rendered)",
                            "totalShots": "\(total)",
                            "aspectRatio": "9:16",
                        ],
                        status: "in_progress",
                        progress: 95,
                        idempotencyKey: "drama-export-\(snapshot.id.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
                    )
                    WuMindWorksStore.shared.completeWork(
                        id: archiveItem.id,
                        title: "《\(snapshot.title)》短剧成片 (\(rendered)/\(total)镜)",
                        assetData: mp4Data,
                        assetMime: "video/mp4",
                        assetExtension: "mp4"
                    )
                }
                let durText = String(format: "%.1f", summary.verifiedDurationSeconds)
                if rendered == total {
                    self.lastNotice = "9:16 完整成片导出完成（\(rendered)/\(total) 镜 · 实测 \(durText) 秒），已归档至作品库。"
                } else {
                    self.lastNotice = "9:16 粗剪 MP4 已导出（已纳入 \(rendered)/\(total) 镜 · 实测 \(durText) 秒，跳过未拍镜），已归档至作品库。"
                }
                Haptics.success()
            } catch is CancellationError {
                // Clean cancellation
            } catch {
                guard let self else { return }
                self.lastError = "导出 MP4 失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    func cancelActiveTask() {
        storyboardTask?.cancel()
        storyboardTask = nil
        shotTask?.cancel()
        shotTask = nil
        batchShootTask?.cancel()
        batchShootTask = nil
        exportTask?.cancel()
        exportTask = nil
        publishTask?.cancel()
        publishTask = nil
        isGeneratingStoryboard = false
        isBatchShooting = false
        batchProgressText = ""
        activeShotGenerationID = nil
        activeShotProgress = nil
        isExportingMP4 = false
        isRunningPublishBatch = false
        endBackgroundProtection()
    }

    // MARK: - Persistence & Background Protection

    /// Off-main, latest-wins writer: storyboard edits no longer encode + fsync the whole project on MainActor.
    private static let diskWriter = WuMindCoalescingFileWriter(label: "com.kriswu.wumind.shortdrama.io")

    private func persistProject() {
        // URL is resolved now (on MainActor) so a later account switch can never redirect this write.
        guard let url = Self.projectJSONURL(ownerID: activeOwnerID, create: true) else { return }
        let snapshot = project
        Self.diskWriter.write(to: url, options: [.atomic, .completeFileProtection]) {
            try JSONEncoder().encode(snapshot)
        }
    }

    private static func loadSavedProject(ownerID: String? = nil) -> WuMindShortDramaProject? {
        diskWriter.flush()
        let owner = ownerID ?? WuMindAccountScopeRegistry.shared.activeOwnerID
        if let url = projectJSONURL(ownerID: owner, create: false),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: data),
           !decoded.shots.isEmpty {
            return decoded
        }
        // One-time legacy fallback strictly for original local owner
        if owner == "local",
           let legacyData = try? Data(contentsOf: legacyRootDir().appendingPathComponent("current_project.json")),
           let decoded = try? JSONDecoder().decode(WuMindShortDramaProject.self, from: legacyData),
           !decoded.shots.isEmpty {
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

    private static func projectMediaDir(projectID: UUID, create: Bool) -> URL {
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
        Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isPolishingPlatformCopy = false
                }
            }
            do {
                let prompt = WuMindMultiPlatformPublishEngine.llmPolishPrompt(for: snapshot)
                let res = try await chatStore.runStatelessChat(
                    messages: [AIProviderMessage(role: .user, text: prompt)],
                    systemPrompt: "你是严谨的中文短剧多平台发行主编，只返回合法 JSON。",
                    deepThinking: false
                )
                guard let self else { return }
                self.publishVariants = WuMindMultiPlatformPublishEngine.applyPolishedCopy(
                    rawOutput: res.answer,
                    onto: currentVariants
                )
                self.persistPublishVariants()
                self.publishNotice = "已用 WUMIND 为 5 个平台分别重写封面主标题、发布标题与话题标签。"
                Haptics.success()
            } catch {
                guard let self else { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.publishError = "AI 润色未完成（\(msg)），当前保留可直接使用的 5 平台默认适配文案。"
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
        let useManagedTTS = WuMindStore.shared.channel == .managed && WuMindStore.shared.hasGatewayURL
        let gatewayBaseURL = WuMindStore.shared.gatewayBaseURL

        publishTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isRunningPublishBatch = false
                    self?.publishBatchStatus = ""
                    self?.endBackgroundProtection()
                }
            }

            let ttsToken: String? = useManagedTTS ? (try? await WuMindStore.shared.ensureManagedAccount()) : nil
            var submittedCount = 0
            var manualCount = 0
            var failedCount = 0

            for (step, variant) in selectedVariants.enumerated() {
                if Task.isCancelled { break }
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
                        gatewayURL: useManagedTTS ? gatewayBaseURL : nil,
                        gatewayUserToken: ttsToken
                    ) { [weak self] stage in
                        let store = self
                        await MainActor.run {
                            store?.publishBatchStatus = "「\(platformName)」\(stage)"
                        }
                    }
                    try? FileManager.default.removeItem(at: mp4Dest)
                    try FileManager.default.copyItem(at: exportedTempURL, to: mp4Dest)
                    try? FileManager.default.removeItem(at: exportedTempURL)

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
                        let mp4Data = try Data(contentsOf: mp4Dest)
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
                        self?.updatePublishVariant(updated)
                    }
                    failedCount += 1
                }
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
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
        endBackgroundProtection()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor [weak self] in
                self?.endBackgroundProtection()
            }
        }
    }

    private func endBackgroundProtection() {
        if backgroundTaskID != .invalid {
            let id = backgroundTaskID
            backgroundTaskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }
}

// MARK: - On-Device 9:16 Multi-Track MP4 Composer (Video + Voiceover + Burned-In Subtitles)

enum WuMindShortDramaComposer {
    private static let renderSize = CGSize(width: 720, height: 1280)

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

    /// Exports a real 9:16 H.264 MP4 preserving 100% of every rendered clip unless the user explicitly trimmed it,
    /// using alternating A/B video tracks for transitions, real measured CMTime segment alignment for subtitles,
    /// safe AAC audio clamping, and post-export duration verification.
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

        let tempWorkDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wumind-drama-export-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)

        let composition = AVMutableComposition()
        guard let videoTrackA = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let videoTrackB = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            try? FileManager.default.removeItem(at: tempWorkDir)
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
        var duckRanges: [CMTimeRange] = []
        var cursor = CMTime.zero
        let totalCount = project.shots.count
        var hasOriginalAudio = false
        var hasVoiceoverAudio = false
        let audioMode = project.audioMode
        let transitionStyle = project.transitionStyle
        let rawTransSec = transitionStyle.durationSeconds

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

            let srcTimeRange = (try? await srcVideo.load(.timeRange))
                ?? CMTimeRange(start: .zero, duration: try await asset.load(.duration))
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

            // Alternate A/B video tracks so cross-dissolve transitions overlap seamlessly without black frames
            let useOverlap = (transitionStyle == .crossDissolve && !insertedSegments.isEmpty && rawTransSec > 0.05)
            let overlapCM: CMTime = {
                guard useOverlap, let prev = insertedSegments.last else { return .zero }
                let prevDur = CMTimeGetSeconds(CMTimeSubtract(prev.endTime, prev.startTime))
                let curDur = CMTimeGetSeconds(safeDurCM)
                let clamped = min(rawTransSec, min(prevDur, curDur) * 0.25)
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
            renderedShots.append(shot)

            let clipAudible = await clipHasAudibleAudioTrack(url: clipURL)

            // Safe audio range clamped strictly to actual source audio duration
            if let originalAudioTrack,
               let srcAudio = try? await asset.loadTracks(withMediaType: .audio).first,
               let srcAudioRange = try? await srcAudio.load(.timeRange) {
                let audioStart = CMTimeMaximum(srcStart, srcAudioRange.start)
                let audioEndLimit = CMTimeAdd(srcAudioRange.start, srcAudioRange.duration)
                let desiredAudioEnd = CMTimeMinimum(CMTimeAdd(srcStart, actualInsertedDur), audioEndLimit)
                let safeAudioDur = CMTimeSubtract(desiredAudioEnd, audioStart)
                if CMTimeGetSeconds(safeAudioDur) > 0.08 {
                    let audioSrcRange = CMTimeRange(start: audioStart, duration: safeAudioDur)
                    // Avoid overlapping audio collisions on the single originalAudioTrack during dissolve
                    let audioInsertAt = CMTimeMaximum(insertAt, hasOriginalAudio ? originalAudioTrack.timeRange.end : .zero)
                    if CMTimeCompare(audioInsertAt, actualEnd) < 0 {
                        let clippedAudioDur = CMTimeMinimum(safeAudioDur, CMTimeSubtract(actualEnd, audioInsertAt))
                        if CMTimeGetSeconds(clippedAudioDur) > 0.08 {
                            if (try? originalAudioTrack.insertTimeRange(
                                CMTimeRange(start: audioSrcRange.start, duration: clippedAudioDur),
                                of: srcAudio,
                                at: audioInsertAt
                            )) != nil {
                                hasOriginalAudio = true
                            }
                        }
                    }
                }
            }

            // Smart audio synthesis: never double-dub already-dubbed clips; auto-dub silent clips in smartAuto mode.
            let cleanDialogue = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            let shouldSynthesizeDub: Bool = {
                guard !cleanDialogue.isEmpty, voiceoverTrack != nil else { return false }
                if take.hasDubbedAudio && audioMode != .nativeOnly {
                    return false
                }
                switch audioMode {
                case .smartAuto:
                    return !clipAudible
                case .unifiedNeuralDubbing:
                    return shot.voiceoverEnabled
                case .nativeOnly:
                    return false
                }
            }()

            if shouldSynthesizeDub, let voiceoverTrack {
                await onProgress("2/3 正在合成第 \(index + 1)/\(totalCount) 镜云端神经配音轨…")
                let preset = character?.voicePreset ?? .narrator
                if let voURL = await synthesizeVoiceoverAudio(
                    text: cleanDialogue,
                    preset: preset,
                    tempDir: tempWorkDir,
                    shotIndex: index,
                    gatewayURL: gatewayURL,
                    gatewayUserToken: gatewayUserToken
                ) {
                    let voAsset = AVURLAsset(url: voURL)
                    if let voTrack = try? await voAsset.loadTracks(withMediaType: .audio).first,
                       let voDur = try? await voAsset.load(.duration) {
                        let voInsertAt = CMTimeMaximum(insertAt, hasVoiceoverAudio ? voiceoverTrack.timeRange.end : .zero)
                        let room = CMTimeSubtract(actualEnd, voInsertAt)
                        let clippedDur = CMTimeMinimum(voDur, room)
                        if CMTimeGetSeconds(clippedDur) > 0.1 {
                            let voRange = CMTimeRange(start: .zero, duration: clippedDur)
                            if (try? voiceoverTrack.insertTimeRange(voRange, of: voTrack, at: voInsertAt)) != nil {
                                hasVoiceoverAudio = true
                                if audioMode == .unifiedNeuralDubbing && clipAudible {
                                    duckRanges.append(CMTimeRange(start: voInsertAt, duration: clippedDur))
                                }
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
                let soloRange = CMTimeRange(start: soloStart, duration: CMTimeSubtract(soloEnd, soloStart))
                let inst = AVMutableVideoCompositionInstruction()
                inst.timeRange = soloRange
                inst.backgroundColor = UIColor.black.cgColor
                let layerInst = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracksPool[cur.trackIndex])
                layerInst.setTransform(cur.transform, at: soloStart)
                if transitionStyle == .dipToBlack {
                    let dipDur = CMTime(seconds: min(0.18, CMTimeGetSeconds(soloRange.duration) * 0.2), preferredTimescale: 600)
                    if i > 0, CMTimeGetSeconds(dipDur) > 0.04 {
                        layerInst.setOpacityRamp(fromStartOpacity: 0.0, toEndOpacity: 1.0, timeRange: CMTimeRange(start: soloStart, duration: dipDur))
                    }
                    if i + 1 < insertedSegments.count, CMTimeGetSeconds(dipDur) > 0.04 {
                        layerInst.setOpacityRamp(fromStartOpacity: 1.0, toEndOpacity: 0.0, timeRange: CMTimeRange(start: CMTimeSubtract(soloEnd, dipDur), duration: dipDur))
                    }
                }
                inst.layerInstructions = [layerInst]
                videoInstructions.append(inst)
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

        // Per-shot audio ducking when both original video audio and overlaid voiceover exist
        var audioMix: AVMutableAudioMix? = nil
        if hasOriginalAudio, hasVoiceoverAudio, !duckRanges.isEmpty, let originalAudioTrack, let voiceoverTrack {
            let mix = AVMutableAudioMix()
            let origParams = AVMutableAudioMixInputParameters(track: originalAudioTrack)
            origParams.setVolume(1.0, at: .zero)
            for range in duckRanges {
                origParams.setVolume(0.18, at: range.start)
                origParams.setVolume(1.0, at: CMTimeAdd(range.start, range.duration))
            }
            let voParams = AVMutableAudioMixInputParameters(track: voiceoverTrack)
            voParams.setVolume(1.0, at: .zero)
            mix.inputParameters = [origParams, voParams]
            audioMix = mix
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = videoInstructions

        // Align subtitle cues strictly to measured AVComposition segment timings
        var renderedOnlyProject = project
        renderedOnlyProject.shots = renderedShots
        let segmentTimings = insertedSegments.map { seg in
            (shotIndex: seg.shotIndex, startSeconds: CMTimeGetSeconds(seg.startTime), endSeconds: CMTimeGetSeconds(seg.endTime))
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

        await onProgress("3/3 正在封装 9:16 H.264 MP4 并校验成片时长…")
        let safeTitle = sanitizedFilename(project.title)
        let prefix = filenamePrefix.map { "\(sanitizedFilename($0))_" } ?? ""
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)\(safeTitle)_9x16_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            try? FileManager.default.removeItem(at: tempWorkDir)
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

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously {
                cont.resume()
            }
        }

        try? FileManager.default.removeItem(at: tempWorkDir)

        guard exporter.status == .completed else {
            throw ComposerError.exportFailed(exporter.error?.localizedDescription ?? "MP4 编码器异常退出（status=\(exporter.status.rawValue)）。")
        }

        let expectedSec = max(0.5, CMTimeGetSeconds(cursor))
        let verifiedSec: Double = await Task.detached(priority: .userInitiated) {
            let outAsset = AVURLAsset(url: outputURL)
            if let dur = try? await outAsset.load(.duration) {
                let s = CMTimeGetSeconds(dur)
                if s.isFinite && s > 0.1 { return (s * 10).rounded() / 10 }
            }
            return (expectedSec * 10).rounded() / 10
        }.value

        return WuMindShortDramaExportSummary(
            url: outputURL,
            includedShotCount: renderedShots.count,
            totalShotCount: project.shots.count,
            verifiedDurationSeconds: verifiedSec
        )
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
        let badgeW: CGFloat = 204
        let badgeH: CGFloat = 38
        let pill = CALayer()
        // CoreAnimation bottom-left origin -> top-right safe corner
        pill.frame = CGRect(x: canvasSize.width - badgeW - 24, y: canvasSize.height - badgeH - 36, width: badgeW, height: badgeH)
        pill.backgroundColor = UIColor.black.withAlphaComponent(0.56).cgColor
        pill.cornerRadius = 12
        pill.borderWidth = 1.0
        pill.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor

        let label = CATextLayer()
        label.string = text
        label.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        label.fontSize = 18
        label.foregroundColor = UIColor.white.withAlphaComponent(0.92).cgColor
        label.alignmentMode = .center
        label.contentsScale = 2.0
        label.frame = CGRect(x: 8, y: 7, width: badgeW - 16, height: 24)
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
            makeItem(key: .commonKeyCreator, value: "WUMIND AI Short-Drama Studio"),
            makeItem(key: .commonKeySoftware, value: "WUMIND (AI-Generated Content Disclosure Enabled)"),
        ]
    }

    // MARK: - CoreAnimation Vertical Subtitle Layer

    @MainActor
    private static func makeSubtitleOverlayLayer(cues: [WuMindSubtitleCue], canvasSize: CGSize, style: WuMindDramaSubtitleStyle = .dramaPill) -> CALayer {
        let container = CALayer()
        container.frame = CGRect(origin: .zero, size: canvasSize)
        container.isGeometryFlipped = false

        for cue in cues {
            let start = max(0.01, cue.startSeconds)
            let duration = max(0.2, cue.endSeconds - cue.startSeconds)

            let pill = CALayer()
            let boxWidth = canvasSize.width - 72
            let boxHeight: CGFloat = 128
            // CoreAnimation bottom-left origin in AVVideoCompositionCoreAnimationTool
            pill.frame = CGRect(x: 36, y: 118, width: boxWidth, height: boxHeight)
            let displayLine = cue.speakerName.map { "\($0)：\(cue.text)" } ?? cue.text
            let textLayer = CATextLayer()
            switch style {
            case .dramaPill:
                pill.backgroundColor = UIColor.black.withAlphaComponent(0.68).cgColor
                pill.cornerRadius = 20
                pill.borderWidth = 1.5
                pill.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
                textLayer.string = displayLine
                textLayer.font = UIFont.systemFont(ofSize: 30, weight: .bold)
                textLayer.fontSize = 30
                textLayer.foregroundColor = UIColor.white.cgColor
            case .cinemaOutline:
                pill.backgroundColor = UIColor.clear.cgColor
                pill.borderWidth = 0
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 32, weight: .heavy),
                    .foregroundColor: UIColor.white,
                    .strokeColor: UIColor.black,
                    .strokeWidth: -3.5,
                ]
                textLayer.string = NSAttributedString(string: displayLine, attributes: attrs)
            case .viralGold:
                pill.backgroundColor = UIColor.black.withAlphaComponent(0.45).cgColor
                pill.cornerRadius = 14
                pill.borderWidth = 0
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 33, weight: .black),
                    .foregroundColor: UIColor(red: 1.0, green: 0.85, blue: 0.22, alpha: 1.0),
                    .strokeColor: UIColor.black,
                    .strokeWidth: -3.0,
                ]
                textLayer.string = NSAttributedString(string: displayLine, attributes: attrs)
            }
            pill.opacity = 0
            textLayer.alignmentMode = .center
            textLayer.isWrapped = true
            textLayer.contentsScale = 2.0
            textLayer.frame = CGRect(x: 20, y: 18, width: boxWidth - 40, height: boxHeight - 36)
            pill.addSublayer(textLayer)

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
                reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 4.0, preferredTimescale: 600))
                guard reader.startReading() else {
                    return true
                }
                var peak: Float = 0
                var scannedSamples = 0
                let maxSamples = 180_000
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
                                i += step
                            }
                        }
                        scannedSamples += floatCount
                        if peak >= 0.0015 {
                            reader.cancelReading()
                            return true
                        }
                    }
                }
                reader.cancelReading()
                return peak >= 0.0015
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
        duckExistingAudio: Bool,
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
        if hasExistingAudio && duckExistingAudio,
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
        let voClipDur = CMTimeMinimum(voDuration, videoDuration)
        guard CMTimeGetSeconds(voClipDur) > 0.05 else {
            throw ComposerError.exportFailed("配音时长过短。")
        }
        try dstVO.insertTimeRange(CMTimeRange(start: .zero, duration: voClipDur), of: srcVO, at: .zero)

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
            origParams.setVolume(0.18, at: .zero)
            let voParams = AVMutableAudioMixInputParameters(track: dstVO)
            voParams.setVolume(1.0, at: .zero)
            mix.inputParameters = [origParams, voParams]
            exporter.audioMix = mix
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously {
                cont.resume()
            }
        }
        guard exporter.status == .completed else {
            throw ComposerError.exportFailed(exporter.error?.localizedDescription ?? "单镜合音失败。")
        }
        return outputURL
    }

    // MARK: - Neural TTS Voiceover Synthesis (Gateway Primary + Neutral-Pitch Fallback)

    private static func neuralVoiceName(for preset: WuMindDramaVoicePreset) -> String {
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
        tempDir: URL,
        shotIndex: Int,
        gatewayURL: String?,
        gatewayUserToken: String?
    ) async -> URL? {
        // 1. Primary: Cloud Neural TTS via WUMIND gateway (1 retry on transient error)
        if let gw = gatewayURL?.trimmingCharacters(in: .whitespacesAndNewlines), !gw.isEmpty,
           let token = gatewayUserToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            let aacURL = tempDir.appendingPathComponent("vo_\(shotIndex).aac")
            for attempt in 0..<2 {
                try? FileManager.default.removeItem(at: aacURL)
                if let result = try? await WuMindGatewayClient().synthesizeManagedSpeech(
                    gatewayURL: gw,
                    userToken: token,
                    text: text,
                    voice: neuralVoiceName(for: preset),
                    model: "gpt-4o-mini-tts",
                    format: "aac"
                ), !result.audioData.isEmpty {
                    do {
                        try result.audioData.write(to: aacURL, options: [.atomic])
                        return aacURL
                    } catch {
                        break
                    }
                }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
            }
            // Do not silently substitute robotic on-device speech when gateway TTS was explicitly configured.
            return nil
        }

        // 2. Fallback: On-device AVSpeechSynthesizer with neutral pitch (1.0) & natural rate (only when gateway unavailable)
        let cafURL = tempDir.appendingPathComponent("vo_\(shotIndex).caf")
        if await synthesizeNeutralFallbackCAF(text: text, outputURL: cafURL) {
            return cafURL
        }
        return nil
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

/// Thread-safe bridge for `AVSpeechSynthesizer.write(_:toBufferCallback:)` so Swift 6 strict concurrency stays 0 warnings.
private final class VoiceoverBufferSink: @unchecked Sendable {
    private let lock = NSLock()
    private let outputURL: URL
    private var audioFile: AVAudioFile?
    private var wroteFrames = false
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
        guard let pcm = buffer as? AVAudioPCMBuffer else {
            lock.unlock()
            return
        }
        if pcm.frameLength == 0 {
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
        let cont = continuation
        continuation = nil
        audioFile = nil
        let success = wroteFrames
        lock.unlock()
        cont?.resume(returning: success)
    }
}
