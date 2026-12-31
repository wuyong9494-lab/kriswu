import Combine
import CryptoKit
import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// Persistent local conversation history, Projects, Customizations, Scheduled Tasks,
/// Multi-Step Agent Engine, & Flagship Settings for WUMIND.
/// Never stores API keys; keys stay strictly device-only in iOS Keychain.
@MainActor
final class WuMindStore: ObservableObject {
    static let shared = WuMindStore()

    /// High-frequency streaming display buffer (intentionally NOT `@Published` on WuMindStore).
    let streamBuffer = WuMindStreamBuffer()

    // Cache only counts, never copied messages or attachments. Any edit,
    // regeneration, deletion, restore or account change replaces this snapshot.
    private var previewCounts: (conversation: UUID?, tokens: Int, canCompact: Bool)?
    @Published var conversations: [WuMindConversation] = [] {
        didSet { previewCounts = nil }
    }
    @Published var activeConversationID: UUID?
    @Published var selectedProvider: WuMindProvider = .deepSeek
    @Published var selectedModelID: String = DeepSeekChatClient.Model.pro.rawValue
    @Published var selectedModelName: String = "DeepSeek V4 Pro"
    @Published var deepThinking: Bool = false
    @Published var cachedModels: [WuMindProvider: [WuMindModelOption]] = [
        .deepSeek: WuMindModelOption.deepSeekDefaults
    ]
    @Published var providerVerifications: [String: WuMindProviderVerification] = [:]
    @Published var modelSmokeRecords: [String: WuMindModelSmokeRecord] = [:]
    @Published var consentedProviders: Set<String> = []
    @Published var customSkills: [WuMindSkill] = []
    @Published var activeSkillID: String? = nil
    @Published var attachedGitHubContext: WuMindGitHubClient.RepoContext? = nil
    @Published var pendingAttachments: [WuMindAttachment] = [] {
        didSet { previewCounts = nil }
    }

    func composerHistoryCounts() -> (tokens: Int, canCompact: Bool) {
        if let counts = previewCounts, counts.conversation == activeConversationID {
            return (counts.tokens, counts.canCompact)
        }
        let conversation = activeConversation
        let compacted = max(0, conversation?.safeCompactedTurnCount ?? 0)
        var completed = 0
        var total = WuMindContextEngine.estimateTokens(conversation?.compactedSummary ?? "")
        for turn in conversation?.turns ?? [] where turn.state == .complete && !turn.answer.isEmpty {
            completed += 1
            if completed <= compacted { continue }
            total += WuMindContextEngine.estimateTokens(turn.question)
            total += WuMindContextEngine.estimateTokens(turn.answer)
        }
        total += WuMindContextEngine.estimateTokens(pendingAttachments.map { $0.document.extractedText }.joined())
        let possible = completed - compacted >= 2
        previewCounts = (activeConversationID, total, possible)
        return (total, possible)
    }

    // Flagship Workspaces, Customizations, Automations, Memory, & Agent Mode
    @Published var projects: [WuMindProject] = []
    @Published var activeProjectID: UUID? = nil
    @Published var installedConnectorIDs: Set<String> = WuMindConnectorSpec.defaultInstalledIDs
    @Published var connectorEndpoints: [String: String] = [:]
    @Published var scheduledTasks: [WuMindScheduledTask] = []
    @Published var memories: [WuMindMemoryItem] = []
    @Published var preferences: WuMindPreferences = WuMindPreferences()
    @Published var agentModeEnabled: Bool = false
    @Published var webSearchEnabled: Bool = false
    var resetWebSearchAfterNextTurn: Bool = false
    @Published var runningScheduleID: UUID? = nil

    // Background-resilient generation lifecycle state (persists across view close / tab switch / iOS backgrounding)
    @Published var activeTurnID: UUID? = nil
    @Published var activeGenerationConversationID: UUID? = nil
    @Published var thinkingStartedAt: Date? = nil
    @Published var compactingContext: Bool = false

    // 1M Context & Claude-Style Auto-Compaction settings
    @Published var maxContextTokens: Int = WuMindContextEngine.maxSupportedContextTokens
    @Published var autoCompactContext: Bool = true

    // Dual-Channel Managed Billing Gateway state
    @Published var channel: WuMindChannel = .managed
    @Published var gatewayBaseURL: String = WuMindGatewayConfiguration.bundledAddress() ?? "" {
        didSet {
            guard oldValue != gatewayBaseURL else { return }
            invalidateManagedSession()
            directoryUpdatedAt = nil
            officialCapabilities = nil
            managedCatalogModels = []
            managedConfig = WuMindCommercialConfig(pricing: [])
            managedSelectedModelID = ""
        }
    }
    // Keep the prior install's address on disk while this build has no approved endpoint.
    var inactiveSavedGateway: String?
    @Published var managedAccountID: String = "" {
        didSet { if oldValue != managedAccountID { invalidateManagedSession() } }
    }
    @Published private(set) var managedSessionID = UUID()
    @Published var registeredDisplayName: String = ""
    @Published var registeredRole: String = ""
    @Published var managedBalanceYuan: Double? = nil
    @Published var managedAccountStatus: WuMindAccountStatus? = nil
    @Published var managedSelectedModelID: String = "" {
        didSet { updateActiveManagedModelCache() }
    }
    @Published var managedConfig = WuMindCommercialConfig(pricing: []) {
        didSet { rebuildManagedCatalogCache() }
    }
    @Published var managedCatalogModels: [WuMindCatalogModel] = [] {
        didSet { rebuildManagedCatalogCache() }
    }
    @Published var managedPaymentOrders: [WuMindPaymentOrder] = []
    @Published var lastUpstreamBalanceNotice: String? = nil
    @Published private(set) var officialCapabilities: WuMindOfficialChannelStatus? = nil

    struct VideoModelTierSection: Identifiable, Sendable {
        let id: String
        let title: String
        let models: [WuMindCatalogModel]
    }

    // Cached O(1) catalog snapshots (rebuilt only when catalog/config/selection changes)
    private var _cachedCallableCatalogModels: [WuMindCatalogModel] = []
    private var _cachedEnabledManagedModels: [WuMindPricingItem] = []
    private var _cachedEnabledManagedImageModels: [WuMindCatalogModel] = []
    private var _cachedEnabledManagedImageEditModels: [WuMindCatalogModel] = []
    private var _cachedEnabledManagedVideoModels: [WuMindCatalogModel] = []
    private var _cachedGroupedVideoModelSections: [VideoModelTierSection] = []
    private var _cachedActiveManagedModel: WuMindPricingItem? = nil

    // Cross-Device Zero-Knowledge Sync state
    @Published var isSyncingCloud: Bool = false
    @Published var lastCloudSyncAt: Date? = nil
    @Published var cloudSyncVersion: Int = 0
    @Published var lastCloudSyncDevice: String? = nil

    @Published private(set) var modelHealth = YongModelHealth()
    @Published private(set) var directoryUpdatedAt: Date?
    private var managedStreamSession: UUID?
    private var streamFailure: YongModelHealth.Outcome?

    func observeManaged(_ sample: YongModelHealth.Sample, session: UUID) {
        guard session == managedSessionID, !managedAccountID.isEmpty, !AppStore.isDemo else { return }
        modelHealth.record(sample)
    }

    @Published var recentCallTraces: [WuMindCallTraceRecord] = []

    let maxStoredConversations = 120
    let saveIOQueue = DispatchQueue(label: "com.kriswu.wumind.diskio", qos: .utility)
    /// Per-conversation file persistence. Confined to `saveIOQueue` (never touch from MainActor directly).
    let threadPartition = WuMindThreadPartitionStore<WuMindConversation>()
    var needsProtectedStoreReload = false
    var needsProtectedPrivateReload = false
    var saveTask: Task<Void, Never>?
    var activeGenerationTask: Task<Void, Never>?
    var flushTimerTask: Task<Void, Never>?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    var pendingReasoning = ""
    var pendingBody = WuMindStreamingAnswer()
    var pendingAnswer: String {
        get { pendingBody.text }
        set { pendingBody.replace(with: newValue) }
    }
    var pendingReasoningSeconds: Double? = nil
    var pendingFirstTokenMs: Int? = nil
    var pendingFirstRenderMs: Int? = nil
    var pendingCallTrace: WuMindCallTraceRecord? = nil
    var pendingDeferredBalanceYuan: Double? = nil
    var generationStartedAt: Date? = nil
    var pendingAgentSteps: [WuMindAgentStep] = []
    var pendingActiveAgentPhase: String? = nil
    var pendingInlineStatusKind: WuMindStreamBuffer.InlineStatusKind? = nil
    var pendingInlineStatusText: String? = nil
    var pendingIntroLead: String? = nil
    var pendingWebCitations: [WuMindWebCitation] = []
    var pendingAgentCitations: [WuMindAgentCitation] = []
    struct SearchContinuationPrompt: Equatable {
        let turnID: UUID
        let message: String
        let gatewayAction: String?
    }

    @Published private(set) var searchContinuationPrompt: SearchContinuationPrompt?
    private var searchChoiceContinuation: CheckedContinuation<WuMindSearchRouting.Choice, Never>?

    func resolveSearchContinuation(turnID: UUID, choice: WuMindSearchRouting.Choice) {
        guard let prompt = searchContinuationPrompt, prompt.turnID == turnID,
              choice != .tryGateway || prompt.gatewayAction != nil,
              let continuation = searchChoiceContinuation else { return }
        searchChoiceContinuation = nil
        searchContinuationPrompt = nil
        continuation.resume(returning: choice)
    }

    private func askSearchContinuation(
        turnID: UUID,
        message: String,
        gatewayAction: String? = nil
    ) async -> WuMindSearchRouting.Choice {
        guard !Task.isCancelled, activeTurnID == turnID, searchChoiceContinuation == nil else { return .cancel }
        return await withCheckedContinuation { continuation in
            searchChoiceContinuation = continuation
            searchContinuationPrompt = SearchContinuationPrompt(
                turnID: turnID, message: message, gatewayAction: gatewayAction
            )
        }
    }

    var pendingToolFailures: [WuMindToolFailureNotice] = []
    var streamDirty = false
    var activeStorageOwnerID: String = "local"
    var pendingDutyHandoffDraft: String? = nil

    private func setInlineStatus(_ kind: WuMindStreamBuffer.InlineStatusKind?, text: String?) {
        pendingInlineStatusKind = kind
        pendingInlineStatusText = text
        streamBuffer.inlineStatusKind = kind
        streamBuffer.inlineStatusText = text
        streamBuffer.tick &+= 1
        streamDirty = true
    }

    var currentStorageOwnerID: String {
        WuMindAccountStorageScope.resolvedOwnerID(
            managedAccountID: managedAccountID,
            externalWuMindUserID: AppAccountManager.shared.externalProfile?.wumindUserID,
            externalProfileID: AppAccountManager.shared.externalProfile?.id
        )
    }

    func modelCapabilityBadge(
        channel: WuMindChannel,
        provider: WuMindProvider,
        modelID: String,
        hasUsedToolsOrMultimodal: Bool = false
    ) -> String {
        if channel == .managed {
            return modelHealth.results(.chat)[modelID]?.last.outcome.rawValue ?? "待实测"
        }
        let rec = smokeRecord(for: provider, modelID: modelID)
        if rec?.status == .passed {
            return hasUsedToolsOrMultimodal ? "能力已验证" : "文字已通过"
        }
        return "目录可见"
    }

    var managedSessionToken: String? {
        guard !needsProtectedStoreReload else { return nil }
        return Keychain.wuMindGatewayUserToken(for: gatewayBaseURL, accountID: managedAccountID,
                                               external: AppAccountManager.shared.accessRole == .externalUser)
    }

    /// Invalidate in-flight requests even if the user signs back in to the same wallet.
    func invalidateManagedSession() {
        managedSessionID = UUID()
        managedStreamSession = nil
        streamFailure = nil
        modelHealth = YongModelHealth()
        recentCallTraces.removeAll()
        NotificationCenter.default.post(name: .hoursAccountChanged, object: nil)
        managedAccountStatus = nil
        managedBalanceYuan = nil
        pendingDeferredBalanceYuan = nil
        managedPaymentOrders = []
        lastUpstreamBalanceNotice = nil
    }

    func managedRequest() async throws -> WuMindManagedRequest {
        let token = try await ensureManagedAccount()
        let request = WuMindManagedRequest(
            gateway: gatewayBaseURL, accountID: managedAccountID, sessionID: managedSessionID, token: token
        )
        try validateManagedRequest(request)
        return request
    }

    func validateManagedRequest(_ request: WuMindManagedRequest, responseUserID: String? = nil) throws {
        try Task.checkCancellation()
        guard request.matches(gateway: gatewayBaseURL, accountID: managedAccountID,
                              sessionID: managedSessionID, token: managedSessionToken,
                              responseUserID: responseUserID) else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
    }

    var isGenerating: Bool { activeTurnID != nil }

    var isBillingExempt: Bool {
        managedAccountStatus?.isBillingExempt == true
    }

    /// True once the current user (internal duty staff OR external user) has registered a WUMIND user profile.
    var isRegisteredWuMindUser: Bool {
        if let external = AppAccountManager.shared.externalProfile, external.wumindUserID == managedAccountID,
           AppAccountManager.shared.accessRole == .externalUser, managedSessionToken != nil {
            return true
        }
        let hasName = !registeredDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAccount = !managedAccountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (managedSessionToken?.isEmpty == false)
        return hasName && hasAccount
    }

    /// Mandatory registration wall disabled so users enter WuMind immediately; managed accounts auto-activate silently.
    var requiresWuMindRegistration: Bool {
        false
    }

    var activeGenerationConversationTitle: String? {
        guard let id = activeGenerationConversationID else { return nil }
        return conversations.first(where: { $0.id == id })?.title
    }

    private init() {
        #if DEBUG
        if WuMindChatPageReview.enabled {
            let material = WuMindThreadMaterial(
                filename: "资料核对.txt", summaryBadge: "文本", extractedText: "先阅读资料，再核对原文。",
                byteCount: "先阅读资料，再核对原文。".utf8.count
            )
            var fixture = WuMindConversation(title: "资料核对", sharedMaterials: [material])
            fixture.turns = [WuMindTurn(
                question: "如何核对资料？",
                answer: "核对步骤如下。\n\n```mermaid\nflowchart TD\nA[读取资料] --> B[核对原文]\n```",
                modelLabel: "离线样本", provider: .deepSeek, isDeepThinking: false, state: .complete
            )]
            gatewayBaseURL = ""
            conversations = [fixture]
            activeConversationID = fixture.id
            return
        }
        if Self.longHistoryQA {
            var fixture = WuMindConversation(title: "长历史离线样本")
            fixture.turns = (1...108).map { index in
                WuMindTurn(question: "离线历史第 \(index) 轮", reasoning: "",
                           answer: "第 \(index) 轮已完成。", modelLabel: "离线样本",
                           provider: .deepSeek, isDeepThinking: false, state: .complete)
            }
            conversations = [fixture]
            activeConversationID = fixture.id
            return
        }
        #endif
        load()
        rebuildManagedCatalogCache()
    }

    private func updateActiveManagedModelCache() {
        _cachedActiveManagedModel = WuMindCatalogSelection.current(managedSelectedModelID, in: _cachedEnabledManagedModels)
    }

    func rebuildManagedCatalogCache() {
        let source = managedCatalogModels.isEmpty ? (managedConfig.callableModels ?? []) : managedCatalogModels
        let callable = WuMindCatalogSelection.options(source)
        _cachedCallableCatalogModels = callable

        let chatCatalog = callable.filter(\.supportsChat)
        if !chatCatalog.isEmpty {
            _cachedEnabledManagedModels = chatCatalog.map { m in
                WuMindPricingItem(
                    id: m.id,
                    provider: WuMindCatalogSelection.brand(m.id, vendor: m.vendor ?? m.provider),
                    displayName: m.displayName,
                    inputPricePerMillion: m.inputPricePerMillion,
                    outputPricePerMillion: m.outputPricePerMillion,
                    officialReferenceNote: m.officialReferenceNote ?? "",
                    supportsThinking: m.supportsThinking ?? false,
                    enabled: true
                )
            }
        } else {
            _cachedEnabledManagedModels = []
        }

        _cachedEnabledManagedImageModels = callable.filter { $0.supportsTextToImage || $0.supportsImageEdit }
        _cachedEnabledManagedImageEditModels = callable.filter(\.supportsImageEdit)
        _cachedEnabledManagedVideoModels = callable.filter(\.supportsVideo).sorted { lhs, rhs in
            if lhs.videoCostTierRank != rhs.videoCostTierRank {
                return lhs.videoCostTierRank < rhs.videoCostTierRank
            }
            if abs(lhs.unitPriceYuan - rhs.unitPriceYuan) > 0.0001 {
                return lhs.unitPriceYuan < rhs.unitPriceYuan
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
        let econ = _cachedEnabledManagedVideoModels.filter { $0.videoCostTier == "economy" }
        let bal = _cachedEnabledManagedVideoModels.filter { $0.videoCostTier == "balanced" }
        let flag = _cachedEnabledManagedVideoModels.filter { $0.videoCostTier == "flagship" }
        var sections: [VideoModelTierSection] = []
        if !econ.isEmpty { sections.append(.init(id: "economy", title: "极速省钱（推荐日常）", models: econ)) }
        if !bal.isEmpty { sections.append(.init(id: "balanced", title: "均衡声画", models: bal)) }
        if !flag.isEmpty { sections.append(.init(id: "flagship", title: "电影旗舰（高价慎选）", models: flag)) }
        _cachedGroupedVideoModelSections = sections
        updateActiveManagedModelCache()
    }

    /// Callable catalog models advertised by Gateway (cached O(1); do not hide models client-side if server enabled them).
    var callableCatalogModels: [WuMindCatalogModel] {
        _cachedCallableCatalogModels
    }

    /// Strictly CHAT-capable managed models (cached O(1); never exposes image-only or video-only models in Chat picker!).
    var enabledManagedModels: [WuMindPricingItem] {
        _cachedEnabledManagedModels
    }

    /// Strictly IMAGE-capable managed models (cached O(1); text-to-image + reference-image edit).
    var enabledManagedImageModels: [WuMindCatalogModel] {
        _cachedEnabledManagedImageModels
    }

    /// Strictly REFERENCE-IMAGE-EDIT-capable managed models (cached O(1)).
    var enabledManagedImageEditModels: [WuMindCatalogModel] {
        _cachedEnabledManagedImageEditModels
    }

    /// Strictly VIDEO-capable managed models (cached O(1)).
    var enabledManagedVideoModels: [WuMindCatalogModel] {
        _cachedEnabledManagedVideoModels
    }

    /// Pre-grouped O(1) cost-tier sections for zero-lag video model pickers.
    var groupedManagedVideoModelSections: [VideoModelTierSection] {
        _cachedGroupedVideoModelSections
    }

    func refreshOfficialCapabilities() async {
        guard hasGatewayURL else { return }
        let gateway = gatewayBaseURL
        if let status = try? await WuMindGatewayClient().fetchGatewayCapabilities(gatewayURL: gateway),
           !Task.isCancelled, gatewayBaseURL == gateway {
            officialCapabilities = status
        }
    }

    var activeManagedModel: WuMindPricingItem? {
        _cachedActiveManagedModel
    }

    var activeModelDisplayName: String {
        if channel == .managed {
            return activeManagedModel?.displayName ?? "Yong 内置模型"
        }
        let name = selectedModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? selectedProvider.displayName : name
    }

    var activeProviderForDisplay: WuMindProvider {
        if channel == .managed, let raw = activeManagedModel?.provider, let p = WuMindProvider(rawValue: raw) {
            return p
        }
        return channel == .managed ? .openAI : selectedProvider
    }

    var activeModelCapabilities: WuMindModelCapabilities {
        let modelID = channel == .managed
            ? (activeManagedModel?.id ?? managedSelectedModelID)
            : selectedModelID
        let provider = activeProviderForDisplay
        let isRelay: Bool = {
            guard channel == .ownAPI, let mp = provider.multiProvider else { return false }
            return ((try? AIProvider.normalizedBaseURL(AIProviderEndpoints.baseURL(for: mp))) ?? nil) != nil
        }()
        return WuMindModelCapabilityMatrix.capabilities(
            providerRaw: provider.rawValue,
            modelID: modelID,
            isRelayBaseURL: isRelay
        )
    }

    var activeSupportsDeepThinking: Bool {
        if channel == .managed, let m = activeManagedModel {
            return m.supportsThinking && activeModelCapabilities.supportsDeepThinking
        }
        return activeModelCapabilities.supportsDeepThinking
    }

    /// True ONLY when the active Connection × Model genuinely supports multimodal image input.
    var activeSupportsNativeVision: Bool {
        if channel == .managed, let selected = activeManagedModel,
           let vision = callableCatalogModels.first(where: { $0.id == selected.id })?.supportedParams?.supportsVision {
            return vision
        }
        return activeModelCapabilities.visionAttachments
    }

    var hasGatewayURL: Bool {
        (try? WuMindGatewayConfiguration.address(gatewayBaseURL)) != nil
    }

    func setChannel(_ newChannel: WuMindChannel) {
        channel = newChannel
        scheduleSave()
    }

    func selectManagedModel(_ item: WuMindPricingItem) {
        channel = .managed
        managedSelectedModelID = item.id
        scheduleSave()
    }

    func updateManagedConfigLocally(_ config: WuMindCommercialConfig) {
        managedConfig = config
        if let callable = config.callableModels {
            managedCatalogModels = callable
        }
        if managedSelectedModelID.isEmpty,
           let first = enabledManagedModels.first {
            managedSelectedModelID = first.id
        }
        scheduleSave()
    }

    func addAttachment(_ doc: WuMindAttachmentParser.ExtractedDocument) {
        if pendingAttachments.count >= 6 {
            pendingAttachments.removeFirst()
        }
        pendingAttachments.append(WuMindAttachment(document: doc))
    }

    func removeAttachment(_ id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
    }

    func clearAttachments() {
        pendingAttachments.removeAll()
    }

    private var catalogRevision: UInt64 = 0
    func syncManagedGatewayConfig(client: WuMindGatewayClient = .init()) async throws {
        let gateway = gatewayBaseURL
        guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
        catalogRevision &+= 1
        let revision = catalogRevision
        var config = try await client.fetchPublicConfig(gatewayURL: gateway)
        if config.callableModels == nil {
            config.callableModels = try await client.fetchPublicModels(gatewayURL: gateway)
        }
        guard !Task.isCancelled, revision == catalogRevision, gateway == gatewayBaseURL else {
            throw CancellationError()
        }
        updateManagedConfigLocally(config)
        directoryUpdatedAt = Date()
    }

    /// Registers a WUMIND user (mandatory for BOTH internal duty staff and external users before entering WUMIND).
    /// Records the user into Cloudflare D1 `users` (when gateway URL is set) so Admin sees every registered member.
    @discardableResult
    func registerWuMindUser(displayName: String, role: String? = nil) async throws -> String {
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw WuMindGatewayClient.GatewayError.serverMessage("请先输入您的姓名或昵称以完成 Yong 用户注册。")
        }
        let resolvedRole = role ?? (AppAccountManager.shared.isExternalRestricted ? "external" : "internal_duty")

        if hasGatewayURL {
            if let existingToken = managedSessionToken, !existingToken.isEmpty {
                registeredDisplayName = cleanName
                registeredRole = resolvedRole
                if managedAccountID.isEmpty {
                    try? await refreshManagedAccount()
                }
                scheduleSave()
                WuMindWorksStore.shared.reloadForCurrentAccount()
                return existingToken
            }
            let token = try await activateManagedAccount(displayName: cleanName, registrationRole: resolvedRole)
            Task { @MainActor in
                await WuMindIAPManager.shared.recoverUnfinishedTransactions(store: self, silent: true)
            }
            return token
        }

        // Offline / gateway-not-yet-configured fallback: create local registration profile so user can use Own API
        // and auto-bind to D1 once gateway URL is configured.
        registerLocalWuMindProfile(displayName: cleanName, role: resolvedRole)
        return ""
    }

    /// Creates a local-only WuMind profile (`WM-LOC-*`) so users can enter WuMind immediately
    /// (for Own API keys, offline drafts, or later cloud binding) when the built-in gateway is unreachable.
    func registerLocalWuMindProfile(displayName: String, role: String? = nil) {
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        let resolvedRole = role ?? (AppAccountManager.shared.isExternalRestricted ? "external" : "internal_duty")
        registeredDisplayName = cleanName
        registeredRole = resolvedRole
        if managedAccountID.isEmpty {
            let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6).uppercased()
            managedAccountID = "WM-LOC-\(suffix)"
        }
        if activeStorageOwnerID != currentStorageOwnerID {
            reloadForCurrentAccount()
        } else {
            WuMindWorksStore.shared.reloadForCurrentAccount()
        }
        scheduleSave()
    }

    private var autoManagedSetupInFlight = false

    /// Silently syncs the built-in catalog and activates a managed account without blocking the user.
    func autoEnsureManagedAccountIfNeeded() async {
        guard hasGatewayURL, !autoManagedSetupInFlight, !needsProtectedStoreReload else { return }
        autoManagedSetupInFlight = true
        defer { autoManagedSetupInFlight = false }
        let sessionID = managedSessionID
        try? await syncManagedGatewayConfig()
        guard !Task.isCancelled, sessionID == managedSessionID else { return }
        if managedSessionToken == nil {
            _ = try? await ensureManagedAccount()
        }
    }

    @discardableResult
    func ensureManagedAccount(displayName: String = "") async throws -> String {
        guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
        if let existing = managedSessionToken, !existing.isEmpty {
            return existing
        }
        return try await activateManagedAccount(displayName: displayName, registrationRole: nil)
    }

    private var registeringManagedAccount = false

    /// Called only after looking for an existing session. Do not silently
    /// replace the identity that owns this device's wallet or hours files.
    private func activateManagedAccount(displayName: String, registrationRole: String?) async throws -> String {
        if let token = managedSessionToken, !token.isEmpty { return token }
        guard !registeringManagedAccount else {
            throw WuMindGatewayClient.GatewayError.serverMessage("正在连接内置账号，请稍后重试。")
        }
        let external = AppAccountManager.shared.accessRole == .externalUser
        if external && AppAccountManager.shared.externalProfile?.loginMethod != "guest" {
            throw WuMindGatewayClient.GatewayError.serverMessage("请重新登录 Yong，以连接当前网关的账号。")
        }
        guard !needsProtectedStoreReload, UIApplication.shared.isProtectedDataAvailable,
              !needsProtectedPrivateReload, !AppStore.isDemo,
              Keychain.permitsWuMindRegistration(accountID: managedAccountID, external: external, priorWallet: !external && hadRosterWallet) else {
            throw WuMindGatewayClient.GatewayError.serverMessage(
                "无法确认原内置账号，已暂停创建新账号。请解锁设备后重试，或从原设备通过「跨设备加密同步」配对。"
            )
        }
        registeringManagedAccount = true
        defer { registeringManagedAccount = false }
        let requestedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedName = registeredDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let externalName = (AppAccountManager.shared.externalProfile?.nickname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rosterName = (AppStore.shared.myRosterName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = [requestedName, savedName, externalName, rosterName].first(where: { !$0.isEmpty }) ?? "Yong 用户"
        let role = registrationRole ?? (registeredRole.isEmpty
            ? (AppAccountManager.shared.isExternalRestricted ? "external" : "internal_duty")
            : registeredRole)
        let gateway = gatewayBaseURL
        let owner = currentStorageOwnerID
        let sessionID = managedSessionID
        let reg = try await WuMindGatewayClient().registerAccount(
            gatewayURL: gateway,
            displayName: effectiveName,
            registeredRole: role
        )
        guard !Task.isCancelled, !needsProtectedStoreReload, UIApplication.shared.isProtectedDataAvailable,
              sessionID == managedSessionID, gatewayBaseURL == gateway, owner == currentStorageOwnerID,
              Keychain.addFirstWuMindSession(reg.userToken, gateway: gateway, accountID: reg.userID, external: external) else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        managedAccountID = reg.userID
        if !external { rememberRosterWallet() }
        managedBalanceYuan = reg.balanceYuan
        if registrationRole != nil || registeredDisplayName.isEmpty {
            registeredDisplayName = effectiveName
        }
        if registrationRole != nil || registeredRole.isEmpty {
            registeredRole = reg.registeredRole ?? role
        }
        if activeStorageOwnerID != currentStorageOwnerID {
            reloadForCurrentAccount()
        } else {
            WuMindWorksStore.shared.reloadForCurrentAccount()
        }
        saveSettingsOnly()
        scheduleSave()
        return reg.userToken
    }

    func didSignInExternalUser(displayName: String) {
        registeredDisplayName = displayName
        registeredRole = "external"
        invalidateManagedSession()
        saveSettingsOnly()
    }

    func refreshManagedAccount() async throws {
        // A background balance refresh must never provision a different wallet.
        guard let token = managedSessionToken, !needsProtectedStoreReload else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        let request = WuMindManagedRequest(gateway: gatewayBaseURL, accountID: managedAccountID,
                                           sessionID: managedSessionID, token: token)
        let status = try await WuMindGatewayClient().fetchAccountStatus(gatewayURL: request.gateway, userToken: request.token)
        try validateManagedRequest(request, responseUserID: status.userID)
        rememberRosterWallet()
        managedBalanceYuan = status.balanceYuan
        managedAccountStatus = status
        if let name = status.displayName, !name.isEmpty, registeredDisplayName.isEmpty {
            registeredDisplayName = name
        }
        if let role = status.registeredRole, !role.isEmpty, registeredRole.isEmpty {
            registeredRole = role
        }
        if activeStorageOwnerID != currentStorageOwnerID {
            reloadForCurrentAccount()
        } else {
            WuMindWorksStore.shared.reloadForCurrentAccount()
        }
        scheduleSave()
    }

    func redeemManagedVoucher(_ code: String) async throws -> WuMindAccountStatus {
        let request = try await managedRequest()
        let status = try await WuMindGatewayClient().redeemVoucher(gatewayURL: request.gateway, userToken: request.token, code: code)
        try validateManagedRequest(request, responseUserID: status.userID)
        managedBalanceYuan = status.balanceYuan
        managedAccountStatus = status
        scheduleSave()
        return status
    }

    var allSkills: [WuMindSkill] {
        customSkills + WuMindSkill.builtIn
    }

    var activeSkill: WuMindSkill? {
        guard let id = activeSkillID else { return nil }
        return allSkills.first { $0.id == id }
    }

    func selectSkill(_ skill: WuMindSkill?) {
        activeSkillID = skill?.id
        if skill?.id == "builtin.deep_research" {
            agentModeEnabled = true
        }
        scheduleSave()
    }

    func saveCustomSkill(id: String? = nil, name: String, icon: String = "wand.and.stars", summary: String, prompt: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanPrompt.isEmpty else { return }
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id, let idx = customSkills.firstIndex(where: { $0.id == id }) {
            customSkills[idx].name = cleanName
            customSkills[idx].icon = icon
            customSkills[idx].summary = cleanSummary.isEmpty ? "自定义 Skill" : cleanSummary
            customSkills[idx].prompt = cleanPrompt
        } else {
            let newSkill = WuMindSkill(
                id: "custom.\(UUID().uuidString)",
                name: cleanName,
                icon: icon,
                summary: cleanSummary.isEmpty ? "自定义 Skill" : cleanSummary,
                prompt: cleanPrompt,
                isBuiltIn: false
            )
            customSkills.insert(newSkill, at: 0)
            activeSkillID = newSkill.id
        }
        scheduleSave()
    }

    func deleteCustomSkill(_ id: String) {
        customSkills.removeAll { $0.id == id }
        if activeSkillID == id { activeSkillID = nil }
        scheduleSave()
    }

    func setMaxContextTokens(_ tokens: Int) {
        maxContextTokens = min(WuMindContextEngine.maxSupportedContextTokens, max(32_000, tokens))
        scheduleSave()
    }

    func setAutoCompactContext(_ enabled: Bool) {
        autoCompactContext = enabled
        scheduleSave()
    }

    var maxContextLabel: String {
        if maxContextTokens >= 1_000_000 { return "1M" }
        return "\(maxContextTokens / 1_000)K"
    }

    func updateCompaction(conversationID: UUID, summary: String, compactedTurnCount: Int) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].compactedSummary = summary
        conversations[idx].compactedTurnCount = min(max(0, compactedTurnCount), conversations[idx].turns.count)
        conversations[idx].updatedAt = Date()
        scheduleSave()
    }

    func clearCompaction(conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].compactedSummary = nil
        conversations[idx].compactedTurnCount = 0
        scheduleSave()
    }

    // MARK: - Long-Term Memory, Preferences & Export

    /// Transparent destination label showing exactly which provider/host receives messages and private attachments.
    var activeDataDestinationLabel: String {
        if channel == .managed {
            let host = URL(string: gatewayBaseURL)?.host ?? "未配置网关"
            return "Yong 托管网关 (\(host))"
        }
        if let ext = selectedProvider.multiProvider,
           let customHost = AIProviderEndpoints.displayHost(for: ext), !customHost.isEmpty {
            return "\(selectedProvider.displayName) 自定义中转 (\(customHost))"
        }
        switch selectedProvider {
        case .deepSeek: return "DeepSeek 官方 (api.deepseek.com)"
        case .openAI: return "OpenAI 官方 (api.openai.com)"
        case .gemini: return "Google Gemini (generativelanguage.googleapis.com)"
        case .claude: return "Anthropic Claude (api.anthropic.com)"
        case .grok: return "xAI Grok (api.x.ai)"
        }
    }

    func addMemory(
        content: String,
        category: String = "偏好",
        ruleVersion: String? = nil,
        projectID: UUID? = nil,
        isTemporaryChat: Bool = false
    ) {
        // Strict privacy guarantee: temporary chats NEVER write to long-term memory!
        guard !isTemporaryChat else { return }
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        memories.insert(
            WuMindMemoryItem(
                content: String(clean.prefix(300)),
                category: category,
                ruleVersion: ruleVersion,
                projectID: projectID,
                updatedAt: Date()
            ),
            at: 0
        )
        if memories.count > 50 { memories = Array(memories.prefix(50)) }
        scheduleSave()
    }

    func updateMemory(
        _ id: UUID,
        content: String,
        category: String,
        ruleVersion: String?,
        projectID: UUID?
    ) {
        guard let idx = memories.firstIndex(where: { $0.id == id }) else { return }
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        memories[idx].content = String(clean.prefix(300))
        memories[idx].category = category
        let v = ruleVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        memories[idx].ruleVersion = (v?.isEmpty == false) ? v : nil
        memories[idx].projectID = projectID
        memories[idx].updatedAt = Date()
        scheduleSave()
    }

    func deleteMemory(_ id: UUID) {
        memories.removeAll { $0.id == id }
        scheduleSave()
    }

    func updatePreferences(_ mutate: (inout WuMindPreferences) -> Void) {
        mutate(&preferences)
        scheduleSave()
    }

    func toggleAgentMode() {
        agentModeEnabled.toggle()
        scheduleSave()
    }

    func exportConversationsMarkdown() -> String {
        var out: [String] = ["# Yong 对话记录导出（\(Date().formatted(date: .abbreviated, time: .shortened))）"]
        for convo in sortedConversations {
            out.append("\n## \(convo.title)（\(convo.modelDisplayName)）")
            for turn in convo.turns {
                out.append("\n**用户**：\(turn.question)")
                if !turn.answer.isEmpty {
                    out.append("\n**助手**：\(turn.answer)")
                }
            }
        }
        return out.joined(separator: "\n")
    }

    /// Combines User Personalization/Memories (strictly project-isolated with rule-version conflict resolution),
    /// active Project workspace (instructions + knowledge docs), active Skill, attached GitHub repo,
    /// active Agent tool directive, and Claude-style compacted memory.
    func composedSystemPrompt(conversationID: UUID? = nil,
                              extraGitHubContext: WuMindGitHubClient.RepoContext? = nil,
                              includeAgentDirective: Bool = false,
                              isTemporaryChat: Bool = false) -> String? {
        var sections: [String] = []
        let targetConvo = conversationID.flatMap { id in conversations.first(where: { $0.id == id }) } ?? activeConversation
        let scopedProjectID = isTemporaryChat ? nil : (targetConvo?.projectID ?? activeProjectID)

        if let profile = preferences.formattedSystemProfileBlock(
            memories: memories,
            activeProjectID: scopedProjectID,
            isTemporaryChat: isTemporaryChat
        ) {
            sections.append(profile)
        }
        if !isTemporaryChat, let proj = project(for: targetConvo) {
            sections.append(proj.formattedProjectSystemBlock())
        }
        if !isTemporaryChat,
           let shared = targetConvo?.sharedMaterials,
           let sharedBlock = WuMindMultiModelEngine.formattedSharedMaterialsBlock(materials: shared) {
            sections.append(sharedBlock)
        }
        if let skill = activeSkill {
            sections.append("[当前启用 Skill：\(skill.name)]\n\(skill.prompt)")
        }
        if let repoCtx = extraGitHubContext ?? attachedGitHubContext {
            sections.append(repoCtx.formattedPromptContext())
        }
        if includeAgentDirective {
            let activeSpecs: [WuMindConnectorSpec] = {
                if let proj = project(for: targetConvo), !proj.enabledConnectorIDs.isEmpty {
                    let allowed = installedConnectorIDs.union(proj.enabledConnectorIDs)
                    return WuMindConnectorSpec.marketplaceCatalog.filter { allowed.contains($0.id) }
                }
                return installedConnectors
            }()
            sections.append(WuMindAgentProtocol.agentSystemDirective(
                enabledConnectors: activeSpecs,
                maxSteps: preferences.agentMaxSteps
            ))
        }
        if let convo = targetConvo,
           let summary = convo.compactedSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            sections.append(
                WuMindContextEngine.formatCompactedSystemBlock(
                    summary: summary,
                    compactedTurnCount: max(1, convo.safeCompactedTurnCount)
                )
            )
        }
        guard !sections.isEmpty else { return nil }
        return sections.joined(separator: "\n\n---\n\n")
    }

    var activeConversation: WuMindConversation? {
        guard let id = activeConversationID else { return nil }
        return conversations.first { $0.id == id }
    }

    var sortedConversations: [WuMindConversation] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    var activeConversations: [WuMindConversation] {
        sortedConversations.filter { !$0.isArchived }
    }

    var archivedConversations: [WuMindConversation] {
        conversations
            .filter(\.isArchived)
            .sorted { lhs, rhs in
                let lDate = lhs.archivedAt ?? lhs.updatedAt
                let rDate = rhs.archivedAt ?? rhs.updatedAt
                if lDate != rDate { return lDate > rDate }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    func models(for provider: WuMindProvider) -> [WuMindModelOption] {
        if provider == .deepSeek { return WuMindModelOption.deepSeekDefaults }
        var list = cachedModels[provider] ?? []
        let preferred = preferredOwnModel(for: provider)
        if !list.contains(where: { $0.id == preferred.id }) {
            list.insert(preferred, at: 0)
        }
        return list
    }

    func updateCachedModels(_ list: [AIProviderModel], for provider: WuMindProvider, verifiedHost: String? = nil) {
        let mapped = list.map {
            WuMindModelOption(id: $0.id, displayName: $0.displayName, provider: provider, supportsTextChat: $0.supportsTextChat)
        }
        cachedModels[provider] = mapped
        if let verifiedHost {
            markProviderCatalogReadable(provider, host: verifiedHost, modelCount: mapped.filter(\.supportsTextChat).count)
        }
        scheduleSave()
    }

    func resolvedHost(for provider: WuMindProvider) -> String {
        if let mp = provider.multiProvider {
            return mp.resolvedHost(baseURL: AIProviderEndpoints.baseURL(for: mp))
        }
        return "api.deepseek.com"
    }

    func verification(for provider: WuMindProvider) -> WuMindProviderVerification? {
        guard provider.hasKey else { return nil }
        let currentHost = resolvedHost(for: provider)
        if let stored = providerVerifications[provider.rawValue], stored.host == currentHost {
            return stored
        }
        return WuMindProviderVerification(
            status: .saved,
            host: currentHost,
            summary: "已保存 · 待验证（\(currentHost)）",
            updatedAt: Date()
        )
    }

    private func smokeKey(provider: WuMindProvider, modelID: String) -> String {
        "\(provider.rawValue)::\(modelID)"
    }

    func smokeRecord(for provider: WuMindProvider, modelID: String) -> WuMindModelSmokeRecord? {
        let currentHost = resolvedHost(for: provider)
        guard let record = modelSmokeRecords[smokeKey(provider: provider, modelID: modelID)],
              record.host == currentHost else { return nil }
        return record
    }

    func verifiedModelCount(for provider: WuMindProvider) -> Int {
        let currentHost = resolvedHost(for: provider)
        let prefix = "\(provider.rawValue)::"
        return modelSmokeRecords.reduce(0) { acc, entry in
            acc + (entry.key.hasPrefix(prefix) && entry.value.host == currentHost && entry.value.status == .passed ? 1 : 0)
        }
    }

    func markProviderSaved(_ provider: WuMindProvider) {
        let prefix = provider.rawValue + "::"
        modelSmokeRecords = modelSmokeRecords.filter { !$0.key.hasPrefix(prefix) }
        let host = resolvedHost(for: provider)
        providerVerifications[provider.rawValue] = WuMindProviderVerification(
            status: .saved,
            host: host,
            summary: "已保存 · 待校验目录与试跑模型（\(host)）",
            updatedAt: Date()
        )
        scheduleSave()
    }

    /// Marks the provider as "catalog readable" (/v1/models succeeded).
    /// Preserves green `.verified` only if at least one model on the same host has already passed live inference.
    func markProviderCatalogReadable(_ provider: WuMindProvider, host: String? = nil, modelCount: Int? = nil) {
        let h = host ?? resolvedHost(for: provider)
        let passedCount = verifiedModelCount(for: provider)
        if passedCount > 0 {
            let totalPart = modelCount.map { "目录 \($0) · " } ?? ""
            providerVerifications[provider.rawValue] = WuMindProviderVerification(
                status: .verified,
                host: h,
                summary: "\(h) · \(totalPart)已试跑可用 \(passedCount) 个",
                updatedAt: Date()
            )
        } else {
            let summary = modelCount.map { "\(h) · 目录可读（\($0) 个聊天模型，待试跑验证）" } ?? "\(h) · 目录可读"
            providerVerifications[provider.rawValue] = WuMindProviderVerification(
                status: .catalogReadable,
                host: h,
                summary: summary,
                updatedAt: Date()
            )
        }
        scheduleSave()
    }

    func markProviderVerified(_ provider: WuMindProvider, host: String? = nil, modelCount: Int? = nil) {
        let h = host ?? resolvedHost(for: provider)
        let summary = modelCount.map { "\(h) · 已试跑可用（目录 \($0)）" } ?? "\(h) · 已试跑可用"
        providerVerifications[provider.rawValue] = WuMindProviderVerification(
            status: .verified,
            host: h,
            summary: summary,
            updatedAt: Date()
        )
        scheduleSave()
    }

    func markModelSmokePassed(_ provider: WuMindProvider, modelID: String, host: String, endpointPath: String, latencyMs: Int?) {
        let key = smokeKey(provider: provider, modelID: modelID)
        modelSmokeRecords[key] = WuMindModelSmokeRecord(
            status: .passed,
            host: host,
            endpointPath: endpointPath,
            httpStatus: 200,
            errorCode: nil,
            detail: "\(host)\(endpointPath) 真实调用成功",
            latencyMs: latencyMs,
            testedAt: Date()
        )
        let passedCount = verifiedModelCount(for: provider)
        providerVerifications[provider.rawValue] = WuMindProviderVerification(
            status: .verified,
            host: host,
            summary: "\(host) · 已试跑可用 \(passedCount) 个模型",
            updatedAt: Date()
        )
        scheduleSave()
    }

    func markModelSmokeFailed(_ provider: WuMindProvider, modelID: String, host: String,
                              httpStatus: Int?, errorCode: String?, detail: String) {
        let key = smokeKey(provider: provider, modelID: modelID)
        let safeDetail = MultiProviderAIClient.redactSecrets(in: detail)
        modelSmokeRecords[key] = WuMindModelSmokeRecord(
            status: .failed,
            host: host,
            endpointPath: nil,
            httpStatus: httpStatus,
            errorCode: errorCode,
            detail: safeDetail.isEmpty ? "调用失败" : safeDetail,
            latencyMs: nil,
            testedAt: Date()
        )
        scheduleSave()
    }

    func markProviderFailed(_ provider: WuMindProvider, host: String? = nil, summary: String) {
        let h = host ?? resolvedHost(for: provider)
        let safeSummary = MultiProviderAIClient.redactSecrets(in: summary)
        providerVerifications[provider.rawValue] = WuMindProviderVerification(
            status: .failed,
            host: h,
            summary: safeSummary.isEmpty ? "\(h) · 验证失败" : safeSummary,
            updatedAt: Date()
        )
        scheduleSave()
    }

    func markProviderRemoved(_ provider: WuMindProvider) {
        providerVerifications.removeValue(forKey: provider.rawValue)
        let prefix = "\(provider.rawValue)::"
        modelSmokeRecords = modelSmokeRecords.filter { !$0.key.hasPrefix(prefix) }
        if provider != .deepSeek {
            cachedModels[provider] = []
        }
        scheduleSave()
    }

    func addManualModel(_ rawID: String, for provider: WuMindProvider) {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, provider != .deepSeek else { return }
        let option = WuMindModelOption(id: id, displayName: id, provider: provider, supportsTextChat: true)
        var list = cachedModels[provider] ?? []
        if !list.contains(where: { $0.id == id }) {
            list.insert(option, at: 0)
            cachedModels[provider] = list
        }
        selectModel(option)
    }

    func rememberOwnModel(_ option: WuMindModelOption) {
        guard let scope = option.provider.currentConnectionID, let data = try? JSONEncoder().encode(option) else { return }
        UserDefaults.standard.set(data, forKey: "wumind.ownChatModel." + scope)
    }

    func preferredOwnModel(for provider: WuMindProvider) -> WuMindModelOption {
        if let scope = provider.currentConnectionID,
           let data = UserDefaults.standard.data(forKey: "wumind.ownChatModel." + scope),
           let option = try? JSONDecoder().decode(WuMindModelOption.self, from: data),
           option.provider == provider, !option.id.isEmpty { return option }
        return .defaultChat(for: provider)
    }

    /// Called only after the destination credential has been persisted successfully.
    func activateOwnEndpoint(_ raw: String?, for api: AIProvider) {
        guard let provider = WuMindProvider.from(api),
              let next = try? api.personalConnectionID(baseURL: raw) else { return }
        let prior = provider.currentConnectionID
        if next != prior, selectedProvider == provider, !selectedModelID.isEmpty {
            rememberOwnModel(.init(id: selectedModelID, displayName: selectedModelName, provider: provider, supportsTextChat: true))
        }
        if next != prior { UserDefaults.standard.set(true, forKey: "wumind.switchedOwnService." + provider.rawValue) }
        AIProviderEndpoints.setBaseURL(raw, for: api)
        guard next != prior else { return }
        cachedModels[provider] = []
        if selectedProvider == provider { selectModel(preferredOwnModel(for: provider)) }
    }

    func selectModel(_ option: WuMindModelOption) {
        rememberOwnModel(option)
        selectedProvider = option.provider
        selectedModelID = option.id
        selectedModelName = option.displayName
        if let id = activeConversationID, let idx = conversations.firstIndex(where: { $0.id == id }) {
            conversations[idx].provider = option.provider
            conversations[idx].modelID = option.id
            conversations[idx].modelDisplayName = option.displayName
        }
        scheduleSave()
    }

    func selectProvider(_ provider: WuMindProvider) {
        guard provider != selectedProvider || selectedModelID.isEmpty else { return }
        let preferred = preferredOwnModel(for: provider)
        selectModel(preferred)
    }

    func toggleDeepThinking() {
        deepThinking.toggle()
        if let id = activeConversationID, let idx = conversations.firstIndex(where: { $0.id == id }) {
            conversations[idx].deepThinking = deepThinking
        }
        scheduleSave()
    }

    func startNewConversation() {
        activeConversationID = nil
        webSearchEnabled = false
        agentModeEnabled = false
        resetWebSearchAfterNextTurn = false
    }

    func openConversation(_ id: UUID) {
        guard let convo = conversations.first(where: { $0.id == id }) else { return }
        activeConversationID = id
        selectedProvider = convo.provider
        selectedModelID = convo.modelID
        selectedModelName = convo.modelDisplayName
        deepThinking = convo.deepThinking
        webSearchEnabled = false
        resetWebSearchAfterNextTurn = false
        activeProjectID = convo.projectID
        scheduleSave()
    }

    @discardableResult
    func ensureActiveConversation(initialPrompt: String, projectIDOverride: UUID? = nil) -> UUID {
        let targetProject = projectIDOverride ?? activeProjectID
        if projectIDOverride == nil, let id = activeConversationID, let idx = conversations.firstIndex(where: { $0.id == id }) {
            if conversations[idx].turns.isEmpty && conversations[idx].title == "新对话" {
                conversations[idx].title = WuMindConversation.autoTitle(from: initialPrompt)
            }
            conversations[idx].provider = selectedProvider
            conversations[idx].modelID = selectedModelID
            conversations[idx].modelDisplayName = selectedModelName
            conversations[idx].deepThinking = deepThinking
            if conversations[idx].projectID == nil, let targetProject {
                conversations[idx].projectID = targetProject
            }
            conversations[idx].updatedAt = Date()
            scheduleSave()
            return id
        }
        let convo = WuMindConversation(
            title: WuMindConversation.autoTitle(from: initialPrompt),
            provider: selectedProvider,
            modelID: selectedModelID,
            modelDisplayName: selectedModelName,
            deepThinking: deepThinking,
            projectID: targetProject
        )
        conversations.insert(convo, at: 0)
        if conversations.count > maxStoredConversations {
            // Drop oldest unpinned conversations past limit
            let unpinned = conversations.indices.filter { !conversations[$0].isPinned }
            if let drop = unpinned.last { conversations.remove(at: drop) }
        }
        activeConversationID = convo.id
        scheduleSave()
        return convo.id
    }

    func appendTurn(_ turn: WuMindTurn, to conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].turns.append(turn)
        conversations[idx].updatedAt = Date()
        scheduleSave()
    }

    func mutateTurn(conversationID: UUID, turnID: UUID, persist: Bool = false, _ body: (inout WuMindTurn) -> Void) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let tIdx = conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        body(&conversations[cIdx].turns[tIdx])
        if persist {
            conversations[cIdx].updatedAt = Date()
            scheduleSave()
        }
    }

    func editAndBranchTurn(conversationID: UUID, turnID: UUID, newQuestion: String) {
        let cleaned = newQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isGenerating, !cleaned.isEmpty else { return }
        activeConversationID = conversationID
        let autoRepoName = attachedGitHubContext == nil ? WuMindGitHubClient.detectRepoInText(cleaned) : nil
        startGeneration(
            displayQuestion: cleaned,
            outgoingPrompt: cleaned,
            attachmentNames: nil,
            imageAttachments: [],
            autoRepoName: autoRepoName,
            replacingTurnID: turnID
        )
    }

    func switchTurnBranch(conversationID: UUID, turnID: UUID, delta: Int) {
        guard !isGenerating else { return }
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let tIdx = conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        var turn = conversations[cIdx].turns[tIdx]
        guard var list = turn.branches, list.count > 1 else { return }
        let currentIdx = min(max(0, turn.activeBranchIndex ?? (list.count - 1)), list.count - 1)
        list[currentIdx] = WuMindTurnBranchSnapshot(
            id: list[currentIdx].id,
            question: turn.question,
            reasoning: turn.reasoning,
            reasoningSeconds: turn.reasoningSeconds,
            answer: turn.answer,
            modelLabel: turn.modelLabel,
            createdAt: turn.createdAt
        )
        let targetIdx = WuMindTurnBranchPolicy.nextIndex(current: currentIdx, delta: delta, total: list.count)
        guard targetIdx != currentIdx else { return }
        let snap = list[targetIdx]
        turn.question = snap.question
        turn.reasoning = snap.reasoning
        turn.reasoningSeconds = snap.reasoningSeconds
        turn.answer = snap.answer
        turn.modelLabel = snap.modelLabel
        turn.createdAt = snap.createdAt
        turn.state = .complete
        turn.branches = list
        turn.activeBranchIndex = targetIdx
        conversations[cIdx].turns[tIdx] = turn
        scheduleSave()
    }

    func togglePin(_ id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        scheduleSave()
    }

    func renameConversation(_ id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].title = String(trimmed.prefix(48))
        scheduleSave()
    }

    /// Archives a conversation without altering its original `updatedAt`, `createdAt`, turns, or attachments.
    /// Updates `archiveStateUpdatedAt` so cloud sync propagates archive status across devices cleanly.
    @discardableResult
    func archiveConversation(_ id: UUID) -> WuMindConversation? {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return nil }
        let now = Date()
        conversations[idx].isArchived = true
        conversations[idx].archivedAt = now
        conversations[idx].archiveStateUpdatedAt = now
        if activeConversationID == id {
            activeConversationID = nil
        }
        let snapshot = conversations[idx]
        let owner = activeStorageOwnerID.isEmpty ? currentStorageOwnerID : activeStorageOwnerID
        WuMindSpotlightIndexer.shared.removeConversation(id: id, ownerID: owner)
        scheduleSave()
        return snapshot
    }

    /// Restores an archived conversation to the main history list in its exact original sort order
    /// without losing messages, attachments, or creating duplicates.
    @discardableResult
    func unarchiveConversation(_ id: UUID) -> WuMindConversation? {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return nil }
        let now = Date()
        conversations[idx].isArchived = false
        conversations[idx].archivedAt = nil
        conversations[idx].archiveStateUpdatedAt = now
        let snapshot = conversations[idx]
        scheduleSave()
        return snapshot
    }

    func deleteConversation(_ id: UUID) {
        if activeGenerationConversationID == id {
            stopGeneration()
        }
        conversations.removeAll { $0.id == id }
        if activeConversationID == id {
            activeConversationID = nil
        }
        let owner = activeStorageOwnerID.isEmpty ? currentStorageOwnerID : activeStorageOwnerID
        WuMindReadingHistory.shared.record(nil, owner: owner, conversation: id)
        WuMindSpotlightIndexer.shared.removeConversation(id: id, ownerID: owner)
        scheduleSave()
    }

    func deleteAllConversations() {
        stopGeneration()
        let owner = activeStorageOwnerID.isEmpty ? currentStorageOwnerID : activeStorageOwnerID
        WuMindReadingHistory.shared.clear(owner: owner)
        let removedIDs = conversations.map(\.id)
        conversations.removeAll()
        activeConversationID = nil
        for id in removedIDs {
            WuMindSpotlightIndexer.shared.removeConversation(id: id, ownerID: owner)
        }
        saveNow()
    }

    func markConsented(_ provider: WuMindProvider) {
        consentedProviders.insert(provider.rawValue)
        scheduleSave()
    }

    func hasConsented(_ provider: WuMindProvider) -> Bool {
        consentedProviders.contains(provider.rawValue)
    }

    func flushSave() {
        saveTask?.cancel()
        saveTask = nil
        saveNow()
    }

    // MARK: - Background-Resilient Multi-Step Agent & 60 FPS Streaming Engine

    private struct StepOutput {
        let reasoning: String
        let answer: String
        let promptTokens: Int
        let completionTokens: Int
        let reasoningTokens: Int
        let costYuan: Double
        let billedByGateway: Bool
    }

    /// Run the user-selected artifact tool in the same conversation, with its own work receipt.
    @discardableResult
    func startChatBuild(_ tool: WuMindChatBuild, question: String, prompt: String, attachments: [WuMindAttachment], mediaRoute: WuMindChatBuildService.MediaRoute?) -> Bool {
        guard !isGenerating else { return false }
        let conversationID = ensureActiveConversation(initialPrompt: question)
        let turnID = UUID()
        let owner = currentStorageOwnerID
        let modelID = mediaRoute?.id ?? (channel == .managed ? (activeManagedModel?.id ?? managedSelectedModelID) : selectedModelID)
        let works = WuMindWorksStore.shared
        let buildChannel = mediaRoute?.id == "local-avfoundation" ? "local" : (channel == .managed ? "managed" : "own_api")
        let work = works.recordSubmittedTask(
            workType: tool.workType, title: String(question.prefix(42)), prompt: question,
            modelID: modelID, params: ["channel": buildChannel, "origin": "chat_build"],
            idempotencyKey: "chat-build-\(turnID.uuidString)", syncToCloud: false
        )
        var turn = WuMindTurn(id: turnID, question: question, modelLabel: (mediaRoute?.id ?? activeModelDisplayName) + " · " + tool.title,
                              provider: activeProviderForDisplay, isDeepThinking: false,
                              attachmentNames: attachments.isEmpty ? nil : attachments.map(\.document.filename))
        turn.chatBuildWorkID = work.id
        appendTurn(turn, to: conversationID)
        streamBuffer.reset()
        activeGenerationConversationID = conversationID
        activeTurnID = turnID
        thinkingStartedAt = Date()
        generationStartedAt = thinkingStartedAt
        setInlineStatus(.agent, text: tool == .ppt ? "正在准备演示文稿" : "正在准备\(tool.title)")
        beginBackgroundExecution()
        startStreamFlusher(turnID: turnID)
        saveNow()
        activeGenerationTask = Task { [weak self] in
            guard let self else { return }
            var remoteJobID: String? { works.works.first { $0.id == work.id }?.upstreamJobID }
            do {
                let status: (String) -> Void = { stage in
                    guard self.activeTurnID == turnID else { return }
                    self.setInlineStatus(.agent, text: stage)
                }
                let output: WuMindChatBuildService.Artifact
                if let mediaRoute {
                    output = try await WuMindChatBuildService.generateMedia(
                        mediaRoute, prompt: question, attachments: attachments,
                        idempotency: "chat-build-\(turnID.uuidString)",
                        jobAccepted: { id, origin in
                            guard self.activeTurnID == turnID, self.currentStorageOwnerID == owner,
                                  works.works.first(where: { $0.id == work.id })?.upstreamJobID != id else { return }
                            works.updateProgress(id: work.id, status: "in_progress", progress: 10, upstreamJobID: id, videoJobOrigin: origin)
                        }, status: status
                    )
                } else {
                    output = try await WuMindChatBuildService.generate(
                        tool, question: question, prompt: prompt, attachments: attachments, using: self, status: status
                    )
                }
                try Task.checkCancellation()
                guard self.activeTurnID == turnID, self.currentStorageOwnerID == owner else { return }
                guard let saved = works.completeWork(
                    id: work.id, title: output.title, assetData: output.bytes, assetMime: output.mime,
                    assetExtension: output.fileExtension, projectJSON: output.projectJSON,
                    remoteWorkID: output.remoteWorkID, syncToCloud: false
                ), works.localAssetURL(for: saved) != nil else {
                    throw WuMindChatBuildService.BuildError.invalidArtifact
                }
                self.mutateTurn(conversationID: conversationID, turnID: turnID, persist: false) { $0.chatBuildWorkID = saved.id }
                self.pendingAnswer = output.detail
                self.finishGeneration(conversationID: conversationID, turnID: turnID, state: .complete)
            } catch is CancellationError {
                if self.currentStorageOwnerID == owner {
                    if let remoteJobID {
                        works.markStatusUnconfirmed(id: work.id, upstreamJobID: remoteJobID, message: "已停止等待，服务商原任务可能仍在运行。不会自动重发。")
                    } else {
                        works.failWork(id: work.id, errorMessage: "已停止等待，不会自动重发。", syncToCloud: false)
                    }
                }
                self.finishGeneration(conversationID: conversationID, turnID: turnID, state: .stopped)
            } catch {
                guard self.activeTurnID == turnID, self.currentStorageOwnerID == owner else { return }
                let detail = MultiProviderAIClient.redactSecrets(in: error.localizedDescription)
                let phase = remoteJobID == nil ? "提交" : "查询或获取成片"
                let clean = tool == .video && buildChannel != "local" ? "视频" + phase + "失败（" + modelID + "）：" + detail : detail
                if let buildError = error as? WuMindChatBuildService.BuildError, case .providerFailed = buildError {
                    works.failWork(id: work.id, errorMessage: clean, syncToCloud: false)
                } else if let remoteJobID {
                    works.markStatusUnconfirmed(id: work.id, upstreamJobID: remoteJobID, message: clean)
                } else {
                    works.failWork(id: work.id, errorMessage: clean, syncToCloud: false)
                }
                self.finishGeneration(conversationID: conversationID, turnID: turnID, state: .failed(clean))
            }
        }
        return true
    }

    /// Starts streaming generation inside `WuMindStore.shared` so closing WUMIND, switching tabs,
    /// or briefly putting the app in the background does not cancel it. The OS may suspend long local tasks.
    /// Supports both single-turn 60 FPS streaming and Multi-Step Agent tool calling with exact cumulative metering.
    func startGeneration(
        displayQuestion: String,
        outgoingPrompt: String,
        attachmentNames: [String]?,
        imageAttachments: [AIProviderMessage.ImageAttachment] = [],
        autoRepoName: String?,
        agentOverride: Bool? = nil,
        sessionTagPrefix: String? = nil,
        forceNewConversationInProject: UUID? = nil,
        sendTriggeredAt: Date = Date(),
        attachmentPrepMs: Int = 0,
        replacingTurnID: UUID? = nil,
        localDuty: WuMindDutyQueryEngine.DutyQueryExecution? = nil
    ) {
        guard !isGenerating else { return }
        let direct = imageAttachments.isEmpty
            ? (localDuty ?? WuMindDutyBridge.tryExecuteLocalDutyQuery(prompt: displayQuestion, activeModelLabel: activeModelDisplayName))
            : nil
        guard direct != nil || channel != .managed || activeManagedModel != nil else {
            ToastCenter.shared.show("请在模型中心选择当前目录中的对话模型。", style: .info)
            return
        }
        let activeChannel = channel
        let provider = activeProviderForDisplay
        let requestedDeepThinking = deepThinking
        let isDeep = deepThinking && activeSupportsDeepThinking
        let useAgent = agentOverride ?? agentModeEnabled
        let modelLabel = activeModelDisplayName
        let convoID = ensureActiveConversation(
            initialPrompt: displayQuestion,
            projectIDOverride: forceNewConversationInProject
        )

        let turnID: UUID
        let priorTurns: [WuMindTurn]
        var archivedBranches: [WuMindTurnBranchSnapshot]? = nil
        var nextBranchIndex: Int? = nil

        if let targetTurnID = replacingTurnID,
           let cIdx = conversations.firstIndex(where: { $0.id == convoID }),
           let tIdx = conversations[cIdx].turns.firstIndex(where: { $0.id == targetTurnID }) {
            turnID = targetTurnID
            priorTurns = Array(conversations[cIdx].turns.prefix(tIdx))
            let existingTurn = conversations[cIdx].turns[tIdx]
            let currentSnap = WuMindTurnBranchSnapshot(
                question: existingTurn.question,
                reasoning: existingTurn.reasoning,
                reasoningSeconds: existingTurn.reasoningSeconds,
                answer: existingTurn.answer,
                modelLabel: existingTurn.modelLabel,
                createdAt: existingTurn.createdAt
            )
            var existingList = existingTurn.branches ?? []
            if existingList.isEmpty {
                let archived = WuMindTurnBranchPolicy.archiveCurrentBeforeRegenerating(
                    current: currentSnap,
                    existingBranches: []
                )
                existingList = archived.branches
            } else if let activeIdx = existingTurn.activeBranchIndex, existingList.indices.contains(activeIdx) {
                existingList[activeIdx] = currentSnap
            } else {
                existingList.append(currentSnap)
            }
            let placeholder = WuMindTurnBranchSnapshot(
                question: displayQuestion,
                reasoning: "",
                reasoningSeconds: nil,
                answer: "",
                modelLabel: modelLabel,
                createdAt: sendTriggeredAt
            )
            existingList.append(placeholder)
            if existingList.count > WuMindTurnBranchPolicy.maxStoredBranches {
                existingList = Array(existingList.suffix(WuMindTurnBranchPolicy.maxStoredBranches))
            }
            archivedBranches = existingList
            nextBranchIndex = existingList.count - 1
        } else {
            turnID = UUID()
            priorTurns = conversations.first(where: { $0.id == convoID })?.turns ?? []
        }

        // A branch index is reused once old branches roll off the bounded history.
        // The branch UUID stays unique across retries and across every agent step.
        let runID = archivedBranches?.last?.id ?? turnID
        let stableClientRequestID = "turn-\(runID.uuidString)-s1"

        // Clear any stale streaming buffer before starting
        pendingReasoning = ""
        pendingAnswer = ""
        pendingReasoningSeconds = nil
        pendingFirstTokenMs = nil
        pendingFirstRenderMs = nil
        pendingDeferredBalanceYuan = nil
        generationStartedAt = sendTriggeredAt
        pendingAgentSteps = []
        pendingWebCitations = []
        pendingAgentCitations = []
        pendingToolFailures = []
        let activeSkillName = activeSkill?.name
        let willUseSearchOrAgent = useAgent || (activeSkillName != nil)
        pendingIntroLead = willUseSearchOrAgent ? "我帮你查一下并核对相关来源。" : nil
        pendingActiveAgentPhase = useAgent ? "正在调用：\(activeSkillName ?? "WUMIND 智能体")" : nil
        pendingInlineStatusKind = useAgent ? .agent : nil
        pendingInlineStatusText = useAgent ? "正在调用：\(activeSkillName ?? "WUMIND 智能体")" : nil
        streamDirty = true
        streamBuffer.reset()
        streamBuffer.inlineIntroLead = pendingIntroLead
        streamBuffer.activeAgentPhase = pendingActiveAgentPhase
        streamBuffer.inlineStatusKind = pendingInlineStatusKind
        streamBuffer.inlineStatusText = pendingInlineStatusText

        activeTurnID = turnID
        activeGenerationConversationID = convoID
        thinkingStartedAt = sendTriggeredAt

        let foregroundModelID = activeChannel == .managed ? managedSelectedModelID : selectedModelID
        let resolvedModelID = activeChannel == .managed
            ? (activeManagedModel?.id ?? managedSelectedModelID)
            : selectedModelID
        let ownIsRelay: Bool = {
            guard activeChannel == .ownAPI, let mp = provider.multiProvider else { return false }
            return ((try? AIProvider.normalizedBaseURL(AIProviderEndpoints.baseURL(for: mp))) ?? nil) != nil
        }()
        let resolvedCaps = WuMindModelCapabilityMatrix.capabilities(
            providerRaw: provider.rawValue,
            modelID: resolvedModelID,
            isRelayBaseURL: ownIsRelay
        )
        let initialCapabilityBadge = modelCapabilityBadge(
            channel: activeChannel,
            provider: provider,
            modelID: resolvedModelID,
            hasUsedToolsOrMultimodal: !imageAttachments.isEmpty || webSearchEnabled || useAgent
        )
        let chainID = "chat-\(convoID.uuidString)"

        let badgeSuffix: String = {
            var tags: [String] = []
            if activeChannel == .managed { tags.append("内置") }
            if useAgent { tags.append("智能体") }
            if !imageAttachments.isEmpty && resolvedCaps.visionAttachments { tags.append("视觉") }
            return tags.isEmpty ? "" : " · " + tags.joined(separator: "·")
        }()

        let destinationLabel = activeDataDestinationLabel
        managedStreamSession = nil
        streamFailure = nil
        pendingCallTrace = WuMindCallTraceRecord(
            clientRequestID: stableClientRequestID,
            selectedChannel: activeChannel == .managed ? "Yong 内置" : "自有 API",
            selectedProvider: provider.rawValue,
            selectedModelID: foregroundModelID.isEmpty ? resolvedModelID : foregroundModelID,
            requestedDeepThinking: requestedDeepThinking,
            attachedImageCount: imageAttachments.count,
            requestedWebSearch: webSearchEnabled,
            actualModelID: resolvedModelID,
            upstreamRoute: activeChannel == .managed ? "gateway_pending" : (ownIsRelay ? "own_relay" : "own_direct"),
            host: activeChannel == .managed ? (URL(string: gatewayBaseURL)?.host ?? gatewayBaseURL) : (provider.multiProvider?.resolvedHost(baseURL: provider.multiProvider.flatMap { AIProviderEndpoints.baseURL(for: $0) }) ?? "api.deepseek.com"),
            endpointPath: activeChannel == .managed ? "/v1/chat/completions" : "/v1/chat/completions",
            thinkingParamSent: isDeep ? resolvedCaps.thinkingProtocol.wireParamSummary : "none",
            imagesSentCount: imageAttachments.count,
            timing: WuMindPhaseTimingMetrics(
                clientPrepMs: max(1, Int(Date().timeIntervalSince(sendTriggeredAt) * 1000)),
                attachmentPrepMs: attachmentPrepMs
            )
        )

        let turn = WuMindTurn(
            id: turnID,
            question: displayQuestion,
            modelLabel: modelLabel + badgeSuffix,
            provider: provider,
            isDeepThinking: isDeep,
            state: .generating,
            attachmentNames: attachmentNames,
            actualChannelLabel: destinationLabel,
            taskChainID: chainID,
            modelCapabilityBadge: initialCapabilityBadge,
            clientRequestID: activeChannel == .managed ? stableClientRequestID : nil,
            callTrace: pendingCallTrace,
            branches: archivedBranches,
            activeBranchIndex: nextBranchIndex
        )
        if replacingTurnID != nil,
           let cIdx = conversations.firstIndex(where: { $0.id == convoID }),
           let tIdx = conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) {
            conversations[cIdx].turns[tIdx] = turn
            conversations[cIdx].updatedAt = Date()
            scheduleSave()
        } else {
            appendTurn(turn, to: convoID)
        }

        // Programmatic-first intranet Duty query path:
        // Only triggers on Duty App questions (normal chat returns nil and never touches internal data).
        // Executes 100% deterministically on-device regardless of selected model and NEVER sends intranet data to external LLMs.
        if let dutyExec = direct {
            pendingCallTrace = nil
            pendingAgentSteps = dutyExec.toolCalls.enumerated().map { idx, call in
                WuMindAgentStep(
                    stepIndex: idx + 1,
                    phase: .toolCall,
                    toolName: call.toolName,
                    toolSummary: "\(call.sourceName)（\(call.status.chineseLabel)）",
                    resultPreview: call.summary,
                    promptTokens: 0,
                    completionTokens: 0,
                    reasoningTokens: 0,
                    costYuan: 0,
                    durationSeconds: 0.01,
                    succeeded: call.status != .queryFailed
                )
            }
            pendingAnswer = dutyExec.formattedReport
            pendingActiveAgentPhase = nil
            pendingFirstTokenMs = 10
            mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                item.callTrace = nil
                item.modelLabel = "本机内网直查 · 零外发"
                item.actualChannelLabel = "App 内网只读引擎（独立于 \(modelLabel)）"
                item.modelCapabilityBadge = "能力已验证"
                item.agentSteps = self.pendingAgentSteps
            }
            finishGeneration(conversationID: convoID, turnID: turnID, state: .complete)
            return
        }

        // Strict Pre-Flight Capability Honesty: NEVER silently drop attached images or silently swap models!
        if let violation = WuMindModelCapabilityMatrix.validateChatRequest(
            providerRaw: provider.rawValue,
            modelID: resolvedModelID,
            connectionLabel: destinationLabel,
            isRelayBaseURL: ownIsRelay,
            deepThinking: requestedDeepThinking && activeSupportsDeepThinking,
            attachedImageCount: imageAttachments.count
        ) {
            pendingCallTrace?.failureCode = violation.errorCode
            pendingCallTrace?.imagesSentCount = 0
            mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                item.failureStage = "发送前能力校验（未扣费）"
                item.callTrace = self.pendingCallTrace
            }
            finishGeneration(conversationID: convoID, turnID: turnID, state: .failed(violation.userMessage))
            return
        }

        beginBackgroundExecution()
        startStreamFlusher(turnID: turnID)

        let modelID = resolvedModelID
        let ownBaseURL = provider.multiProvider.flatMap { AIProviderEndpoints.baseURL(for: $0) }
        let apiKey = activeChannel == .ownAPI ? provider.apiKey() : nil

        if activeChannel == .ownAPI && (apiKey?.isEmpty != false) {
            mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                item.failureStage = "API Key 校验"
            }
            finishGeneration(conversationID: convoID, turnID: turnID, state: .failed("未配置 \(provider.displayName) API Key。"))
            return
        }

        let maxSteps = useAgent ? min(10, max(2, preferences.agentMaxSteps)) : 1
        let maxCostYuan = preferences.agentMaxCostYuanPerRun
        let useWebSearch = webSearchEnabled

        activeGenerationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var lastRequestID = stableClientRequestID
            let turnSession = self.managedSessionID
            var currentStage = activeChannel == .managed ? "Yong 钱包鉴权与余额校验" : "准备上下文与通道连接"
            do {
                let userToken: String? = activeChannel == .managed
                    ? try await self.ensureManagedAccount()
                    : managedSessionToken

                try Task.checkCancellation()
                guard self.activeTurnID == turnID else { return }
                if let repoName = autoRepoName,
                   let fetched = try? await WuMindGitHubClient().fetchRepoContext(fullName: repoName, token: Keychain.githubToken) {
                    try Task.checkCancellation()
                    guard self.activeTurnID == turnID else { return }
                    self.attachedGitHubContext = fetched
                }

                try Task.checkCancellation()
                guard self.activeTurnID == turnID else { return }
                var enrichedPrompt = outgoingPrompt
                var preSearchCostYuan = 0.0
                var continueWithoutWeb = false
                if useWebSearch {
                    currentStage = "程序化拆解问题并联网核验来源原文"
                    let researchPlan = WuMindDeepResearchEngine.buildResearchPlan(
                        for: displayQuestion,
                        maxSubQueries: isDeep ? 3 : 2
                    )
                    let subQueries = researchPlan.subQueries.isEmpty ? [displayQuestion] : researchPlan.subQueries
                    if subQueries.count > 1 {
                        self.pendingAgentSteps.append(
                            WuMindAgentStep(
                                stepIndex: 0,
                                phase: .planning,
                                toolName: "research_plan",
                                toolSummary: "拆解 \(subQueries.count) 个检索维度",
                                resultPreview: subQueries.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"),
                                promptTokens: 0,
                                completionTokens: 0,
                                reasoningTokens: 0,
                                costYuan: 0,
                                durationSeconds: 0.01,
                                succeeded: true
                            )
                        )
                    }

                    var observations: [WuMindDeepResearchEngine.SubQueryObservation] = []
                    let personalKeys = activeChannel == .ownAPI ? self.personalWebSearchKeys() : (tavily: nil, brave: nil)
                    let gatewayURL = self.gatewayBaseURL
                    let validGatewayURL = self.hasGatewayURL
                    var route = WuMindSearchRouting.firstRoute(
                        usesOwnChat: activeChannel == .ownAPI,
                        hasPersonalKey: personalKeys.tavily != nil || personalKeys.brave != nil,
                        hasGatewaySession: validGatewayURL && userToken?.isEmpty == false
                    )
                    var readyGateway: SearchGatewayReadiness?
                    if route == .gateway, let userToken {
                        readyGateway = await self.searchGatewayReadiness(url: gatewayURL, token: userToken)
                        try Task.checkCancellation()
                        guard self.activeTurnID == turnID else { return }
                        if WuMindSearchRouting.requiresGatewayConsent(usesOwnChat: activeChannel == .ownAPI, route: route),
                           let readyGateway, readyGateway.failure == nil {
                            let action = readyGateway.actionLabel(maxSearches: subQueries.count)
                            self.setInlineStatus(.warning, text: "等待确认搜索通道")
                            let choice = await self.askSearchContinuation(
                                turnID: turnID,
                                message: "未配置个人搜索 Key。是否将本轮检索词发送到 Yong 网关？\n\(action)。",
                                gatewayAction: action
                            )
                            try Task.checkCancellation()
                            guard self.activeTurnID == turnID else { return }
                            switch choice {
                            case .cancel:
                                self.finishGeneration(conversationID: convoID, turnID: turnID, state: .stopped)
                                return
                            case .continueOffline: continueWithoutWeb = true
                            case .tryGateway: break
                            }
                        }
                    }

                    searchPass: while !continueWithoutWeb {
                        var lastFailure = validGatewayURL
                            ? "请登录 Yong 后使用内置联网搜索。"
                            : "当前版本的内置搜索网关尚未配置，请联系管理员。"
                        if let reason = readyGateway?.failure, route == .gateway {
                            lastFailure = reason
                        } else if route != .unavailable {
                            for (qIdx, subQuery) in subQueries.enumerated() {
                                try Task.checkCancellation()
                                guard self.activeTurnID == turnID else { return }
                                if useAgent, maxCostYuan > 0, preSearchCostYuan >= maxCostYuan { break }
                                let searchStart = Date()
                                let searchRes = await self.performVerifiedWebSearch(
                                    query: subQuery,
                                    channel: activeChannel,
                                    userToken: userToken,
                                    depth: isDeep ? "advanced" : "basic",
                                    selectedRoute: route,
                                    gatewayURLOverride: gatewayURL
                                )
                                try Task.checkCancellation()
                                guard self.activeTurnID == turnID else { return }
                                preSearchCostYuan += searchRes.extraCostYuan
                                if searchRes.extraCostYuan > 0 {
                                    // Keep an acknowledged search charge even if the user stops before chat.
                                    self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                                        item.costYuan = preSearchCostYuan
                                    }
                                }
                                let fullTextCount = searchRes.searchResults.filter(\.isFullTextRead).count
                                observations.append(.init(
                                    query: subQuery,
                                    succeeded: searchRes.succeeded,
                                    summary: searchRes.summary,
                                    observationText: searchRes.observationText,
                                    fullTextCount: fullTextCount
                                ))
                                self.pendingAgentSteps.append(.init(
                                    stepIndex: self.pendingAgentSteps.count + 1,
                                    phase: .toolCall,
                                    toolName: "web_search",
                                    toolSummary: subQueries.count > 1 ? "[\(qIdx + 1)/\(subQueries.count)] \(searchRes.summary)" : searchRes.summary,
                                    resultPreview: String(searchRes.observationText.prefix(500)),
                                    promptTokens: 0,
                                    completionTokens: 0,
                                    reasoningTokens: 0,
                                    costYuan: searchRes.extraCostYuan,
                                    durationSeconds: Date().timeIntervalSince(searchStart),
                                    succeeded: searchRes.succeeded
                                ))
                                if !searchRes.succeeded {
                                    lastFailure = searchRes.summary
                                    // Another distinct planned query may find results. Do not replay
                                    // when the connection itself failed or a charge is uncertain.
                                    if searchRes.searchStatus != "no_results" { break }
                                }
                            }
                        }
                        try Task.checkCancellation()
                        guard self.activeTurnID == turnID else { return }
                        let hasSearchEvidence = observations.contains(where: \.succeeded)
                        if !hasSearchEvidence, route == .personal, validGatewayURL, let userToken, !userToken.isEmpty {
                            readyGateway = await self.searchGatewayReadiness(url: gatewayURL, token: userToken)
                        }
                        try Task.checkCancellation()
                        guard self.activeTurnID == turnID else { return }
                        let decision = WuMindSearchRouting.decision(
                            hasSearchEvidence: hasSearchEvidence, route: route,
                            gatewayReady: readyGateway?.failure == nil && readyGateway != nil
                        )
                        guard decision.shouldAsk else { break searchPass }
                        let gatewayAction: String? = decision.offerGateway
                            ? readyGateway?.actionLabel(maxSearches: subQueries.count) : nil
                        var choiceMessage = lastFailure + "\n未调用聊天模型。"
                        if let gatewayAction {
                            choiceMessage += "\n备用通道：\(gatewayAction)。"
                        } else if route == .personal, let reason = readyGateway?.failure {
                            choiceMessage += "\n备用网关：\(reason)"
                        }
                        self.pendingIntroLead = nil
                        self.pendingActiveAgentPhase = nil
                        self.setInlineStatus(.warning, text: "联网搜索未完成，等待你的选择")
                        if !self.pendingToolFailures.contains(where: { $0.toolKind == "web_search" && $0.message == lastFailure }) {
                            self.pendingToolFailures.append(.init(toolKind: "web_search", targetName: displayQuestion, message: lastFailure))
                        }
                        let choice = await self.askSearchContinuation(
                            turnID: turnID, message: choiceMessage, gatewayAction: gatewayAction
                        )
                        try Task.checkCancellation()
                        guard self.activeTurnID == turnID else { return }
                        switch choice {
                        case .tryGateway:
                            route = .gateway
                        case .continueOffline:
                            continueWithoutWeb = true
                            break searchPass
                        case .cancel:
                            self.finishGeneration(conversationID: convoID, turnID: turnID, state: .stopped)
                            return
                        }
                    }

                    if continueWithoutWeb {
                        self.setInlineStatus(.warning, text: "已选择不联网继续")
                        enrichedPrompt = "【本轮用户已选择不联网继续。明确说明未进行联网核验，不提供未经验证的实时事实或来源。】\n\n\(outgoingPrompt)"
                    } else {
                        self.pendingActiveAgentPhase = "已收到联网搜索结果，正在汇总回答…"
                        self.streamDirty = true
                        let wrappedEvidence = WuMindDeepResearchEngine.wrapUntrustedWebEvidence(
                            plan: researchPlan,
                            observations: observations
                        )
                        enrichedPrompt = "\(wrappedEvidence)\n\n【用户问题】\n\(outgoingPrompt)"
                    }
                }

                if useAgent, maxCostYuan > 0, preSearchCostYuan >= maxCostYuan {
                    self.pendingCallTrace?.failureCode = "budget_stopped"
                    self.pendingAnswer = "本轮联网检索已达到费用上限，未继续调用聊天模型。"
                    self.finishGeneration(conversationID: convoID, turnID: turnID, state: .stopped)
                    return
                }
                currentStage = "整理上下文与项目规则"
                let prepared = await self.prepareContextTurnsAndAutoCompact(
                    conversationID: convoID,
                    priorTurns: priorTurns,
                    outgoingPrompt: enrichedPrompt,
                    channel: activeChannel,
                    provider: provider,
                    modelID: modelID,
                    apiKey: apiKey,
                    ownBaseURL: ownBaseURL
                )
                var workingMessages = Self.buildMultiProviderContext(
                    verbatimTurns: prepared.verbatimTurns,
                    prompt: enrichedPrompt,
                    images: imageAttachments,
                    maxBytes: prepared.maxBytes
                )
                currentStage = "调用上游模型与流式接收"

                var totalPromptTokens = 0
                var totalCompletionTokens = 0
                var totalReasoningTokens = 0
                var totalCostYuan = preSearchCostYuan
                var billedByGateway = preSearchCostYuan > 0

                var budgetStopped = false
                for stepIndex in 1...maxSteps {
                    try Task.checkCancellation()
                    guard self.activeTurnID == turnID else { return }
                    if useAgent, maxCostYuan > 0, totalCostYuan >= maxCostYuan {
                        budgetStopped = true
                        break
                    }

                    let isFinalForcedStep = useAgent && stepIndex == maxSteps
                    let allowToolsThisStep = useAgent && !isFinalForcedStep && !continueWithoutWeb
                    let sysPrompt = self.composedSystemPrompt(
                        conversationID: convoID,
                        includeAgentDirective: allowToolsThisStep
                    )
                    let stepTag: String? = {
                        if let prefix = sessionTagPrefix, !prefix.isEmpty {
                            return useAgent ? "\(prefix) · 第 \(stepIndex) 步" : prefix
                        }
                        return useAgent ? "Agent 第 \(stepIndex) 步" : nil
                    }()

                    if useAgent {
                        self.pendingActiveAgentPhase = stepIndex == 1
                            ? "智能体规划中…"
                            : "正在综合观察结果（第 \(stepIndex) 步）…"
                        self.streamDirty = true
                    }

                    let stepStart = Date()
                    lastRequestID = "turn-\(runID.uuidString)-s\(stepIndex)"
                    if activeChannel == .managed, stepIndex > 1 {
                        self.mutateTurn(conversationID: convoID, turnID: turnID, persist: true) {
                            $0.clientRequestID = lastRequestID
                        }
                    }
                    let stepOut = try await self.runSingleModelStep(
                        turnID: turnID,
                        channel: activeChannel,
                        provider: provider,
                        modelID: modelID,
                        apiKey: apiKey,
                        ownBaseURL: ownBaseURL,
                        userToken: userToken,
                        messages: workingMessages,
                        systemPrompt: sysPrompt,
                        isDeep: isDeep,
                        sessionTag: stepTag,
                        clientRequestID: lastRequestID
                    )
                    let stepElapsed = Date().timeIntervalSince(stepStart)

                    totalPromptTokens += stepOut.promptTokens
                    totalCompletionTokens += stepOut.completionTokens
                    totalReasoningTokens += stepOut.reasoningTokens
                    totalCostYuan += stepOut.costYuan
                    if stepOut.billedByGateway { billedByGateway = true }

                    // Check if Agent emitted a structured tool call
                    if allowToolsThisStep,
                       let invocation = WuMindAgentProtocol.parseToolInvocation(from: stepOut.answer) {
                        // Budget & step guardrail check BEFORE running next tool
                        if WuMindAgentProtocol.budgetStopReason(
                            completedSteps: stepIndex,
                            maxSteps: maxSteps,
                            accumulatedCostYuan: totalCostYuan,
                            maxCostYuan: maxCostYuan,
                            isManagedChannel: activeChannel == .managed
                        ) != nil {
                            self.pendingAgentSteps.append(
                                WuMindAgentStep(
                                    stepIndex: stepIndex,
                                    phase: .budgetStopped,
                                    toolName: invocation.tool,
                                    toolSummary: "达到费用或步数上限，未再调用工具或模型。",
                                    resultPreview: "",
                                    promptTokens: stepOut.promptTokens,
                                    completionTokens: stepOut.completionTokens,
                                    reasoningTokens: stepOut.reasoningTokens,
                                    costYuan: stepOut.costYuan,
                                    durationSeconds: stepElapsed,
                                    succeeded: true
                                )
                            )
                            budgetStopped = true
                            break
                        }

                        // Execute live Agent tool asynchronously
                        let toolDisplayName: String = {
                            switch invocation.tool {
                            case "web_search": return "联网搜索"
                            case "web_fetch": return "网页原文核验"
                            case "calculator_verify": return "精准计算核验"
                            case "project_search": return "项目资料检索"
                            case "github_read": return "GitHub 仓库助手"
                            default: return self.activeSkill?.name ?? invocation.tool
                            }
                        }()
                        if invocation.tool == "web_search" {
                            let q = invocation.args["query"] ?? ""
                            self.pendingActiveAgentPhase = "正在搜索：\(q)"
                            self.setInlineStatus(.searching, text: "正在搜索：\(q)")
                        } else if invocation.tool == "web_fetch" {
                            let host = URL(string: invocation.args["url"] ?? "")?.host ?? (invocation.args["url"] ?? "网页")
                            self.pendingActiveAgentPhase = "正在阅读：\(host)"
                            self.setInlineStatus(.reading, text: "正在阅读：\(host)")
                        } else {
                            self.pendingActiveAgentPhase = "正在调用：\(toolDisplayName)"
                            self.setInlineStatus(.agent, text: "正在调用：\(toolDisplayName)")
                        }
                        self.streamDirty = true
                        let toolStart = Date()
                        let toolResult = await self.executeAgentTool(
                            invocation,
                            conversationID: convoID,
                            channel: activeChannel,
                            userToken: userToken
                        )
                        try Task.checkCancellation()
                        guard self.activeTurnID == turnID else { return }
                        if invocation.tool == "web_fetch", toolResult.succeeded {
                            self.appendSearchCitations(toolResult.searchResults)
                        }
                        let totalStepSec = stepElapsed + Date().timeIntervalSince(toolStart)
                        if toolResult.extraCostYuan > 0 {
                            totalCostYuan += toolResult.extraCostYuan
                            billedByGateway = true
                        }

                        if invocation.tool != "web_search" {
                            let citation = WuMindAgentCitation(
                                agentID: invocation.tool,
                                agentName: toolDisplayName,
                                summary: toolResult.summary,
                                succeeded: toolResult.succeeded,
                                errorMessage: toolResult.succeeded ? nil : toolResult.summary
                            )
                            self.pendingAgentCitations.append(citation)
                            if !toolResult.succeeded {
                                self.pendingToolFailures.append(
                                    WuMindToolFailureNotice(
                                        toolKind: invocation.tool == "web_fetch" ? "web_fetch" : "agent",
                                        targetName: toolDisplayName,
                                        message: toolResult.summary
                                    )
                                )
                            }
                        }

                        self.pendingAgentSteps.append(
                            WuMindAgentStep(
                                stepIndex: stepIndex,
                                phase: .toolCall,
                                toolName: invocation.tool,
                                toolSummary: toolResult.summary,
                                resultPreview: String(toolResult.observationText.prefix(280)),
                                promptTokens: stepOut.promptTokens,
                                completionTokens: stepOut.completionTokens,
                                reasoningTokens: stepOut.reasoningTokens,
                                costYuan: stepOut.costYuan + toolResult.extraCostYuan,
                                durationSeconds: totalStepSec,
                                succeeded: toolResult.succeeded
                            )
                        )
                        // Reset visible answer buffer for the next synthesis step cleanly
                        self.pendingAnswer = ""
                        self.streamDirty = true

                        workingMessages.append(.init(role: .assistant, text: stepOut.answer))
                        workingMessages.append(.init(
                            role: .user,
                            text: "[工具 \(invocation.tool) 返回结果]\n\(toolResult.observationText)\n\n请基于以上真实观察结果继续推理；如信息已足够，请直接输出最终回答。"
                        ))
                        continue
                    }

                    // Final visible answer produced!
                    let cleanedAnswer = useAgent
                        ? WuMindAgentProtocol.stripToolTags(from: stepOut.answer)
                        : stepOut.answer
                    self.pendingAnswer = cleanedAnswer
                    if useAgent && !self.pendingAgentSteps.isEmpty {
                        self.pendingAgentSteps.append(
                            WuMindAgentStep(
                                stepIndex: stepIndex,
                                phase: .synthesizing,
                                toolName: "final_synthesis",
                                toolSummary: "汇总最终交付内容",
                                resultPreview: "",
                                promptTokens: stepOut.promptTokens,
                                completionTokens: stepOut.completionTokens,
                                reasoningTokens: stepOut.reasoningTokens,
                                costYuan: stepOut.costYuan,
                                durationSeconds: stepElapsed,
                                succeeded: true
                            )
                        )
                    }
                    break
                }

                if budgetStopped {
                    self.pendingAnswer = "已达到本次智能体的费用或步数上限，未再调用工具或模型。已完成的步骤可在上方查看。"
                    self.pendingCallTrace?.failureCode = "budget_stopped"
                }
                // Commit exact cumulative token & billing metrics across ALL steps!
                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                    if totalPromptTokens > 0 || totalCompletionTokens > 0 {
                        item.promptTokens = totalPromptTokens
                        item.completionTokens = totalCompletionTokens
                        item.reasoningTokens = totalReasoningTokens
                    }
                    if billedByGateway {
                        item.costYuan = (totalCostYuan * 1_000_000).rounded() / 1_000_000
                    }
                    if !self.pendingAgentSteps.isEmpty {
                        item.agentSteps = self.pendingAgentSteps
                    }
                }

                try Task.checkCancellation()
                if !budgetStopped && self.pendingAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.pendingCallTrace?.failureCode = "missing_answer"
                    self.finishGeneration(conversationID: convoID, turnID: turnID,
                                          state: .failed("没有收到可显示的回复正文。未自动重新提交。"))
                } else {
                    self.finishGeneration(conversationID: convoID, turnID: turnID, state: budgetStopped ? .stopped : .complete)
                }
                if activeChannel == .managed {
                    Task { @MainActor [weak self] in
                        guard self?.managedSessionID == turnSession else { return }
                        try? await self?.refreshManagedAccount()
                    }
                }
            } catch is CancellationError {
                guard self.activeTurnID == turnID, self.pendingCallTrace?.clientRequestID == stableClientRequestID else { return }
                self.compactingContext = false
                self.finishGeneration(conversationID: convoID, turnID: turnID, state: .stopped)
            } catch {
                guard self.activeTurnID == turnID, !Task.isCancelled else { return }
                self.compactingContext = false
                if case WuMindGatewayClient.GatewayError.upstreamBalanceInsufficient(let upMsg) = error {
                    self.lastUpstreamBalanceNotice = upMsg
                }

                let modelRefused = (error as? WuMindGatewayClient.GatewayError) == .modelRefused
                    || (error as? MultiProviderAIError) == .modelRefused
                    || (error as? AIProviderDiagnosticError)?.underlying == .modelRefused
                if modelRefused {
                    self.pendingAnswer = ""
                    self.pendingReasoning = ""
                    self.pendingCallTrace?.succeeded = false
                    self.pendingCallTrace?.failureCode = "model_refused"
                    self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) {
                        $0.failureStage = "上游模型拒答"
                    }
                    self.finishGeneration(conversationID: convoID, turnID: turnID,
                                          state: .failed("模型拒绝了本次请求，未自动重发或切换模型。"))
                    return
                }

                // Network-drop safe recovery: before marking a managed request failed,
                // query the original clientRequestID so settled answers recover with ¥0 extra charge
                // and in-progress requests NEVER trigger duplicate submission.
                let isAuthOrBalanceErr: Bool = {
                    if case WuMindGatewayClient.GatewayError.unauthorized = error { return true }
                    if case WuMindGatewayClient.GatewayError.insufficientBalance = error { return true }
                    if case WuMindGatewayClient.GatewayError.upstreamBalanceInsufficient = error { return true }
                    return false
                }()
                if activeChannel == .managed && !isAuthOrBalanceErr && self.hasGatewayURL,
                   self.managedSessionID == turnSession, let token = managedSessionToken, !token.isEmpty {
                    let recovered = try? await WuMindGatewayClient().recoverChatTask(
                        gatewayURL: self.gatewayBaseURL,
                        userToken: token,
                        clientRequestID: lastRequestID
                    )
                    guard self.activeTurnID == turnID, !Task.isCancelled else { return }
                    if let rec = recovered, rec.clientRequestID == lastRequestID,
                       self.managedSessionID == turnSession, self.managedSessionToken == token {
                        if rec.status == "settled" {
                            if let recReasoning = rec.reasoning, !recReasoning.isEmpty {
                                self.pendingReasoning = recReasoning
                            }
                            if let recContent = rec.content, !recContent.isEmpty {
                                self.pendingAnswer = recContent
                            }
                            self.pendingCallTrace?.recoveredFromOriginalTask = true
                            self.pendingCallTrace?.succeeded = rec.outputComplete != false
                            if let b = rec.billing {
                                self.pendingDeferredBalanceYuan = b.balanceYuan
                                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                                    item.promptTokens = b.promptTokens
                                    item.completionTokens = b.completionTokens
                                    item.reasoningTokens = b.reasoningTokens
                                    item.costYuan = b.costYuan
                                }
                            } else if let cost = rec.costYuan {
                                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                                    item.costYuan = cost
                                }
                            }
                            if rec.failureCode == "model_refused" {
                                self.pendingAnswer = ""
                                self.pendingReasoning = ""
                                self.pendingCallTrace?.failureCode = "model_refused"
                                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) {
                                    $0.failureStage = "上游模型拒答"
                                }
                                self.finishGeneration(conversationID: convoID, turnID: turnID,
                                                      state: .failed("原任务被模型拒绝，未重新提交。"))
                                return
                            }
                            if rec.outputComplete == false {
                                self.pendingCallTrace?.failureCode = "stream_interrupted_partial"
                                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) {
                                    $0.failureStage = "原任务中断 · 仅恢复片段"
                                }
                                self.finishGeneration(conversationID: convoID, turnID: turnID,
                                                      state: .failed("已保留原任务生成的片段。这不是完整答案，未重新提交。"))
                                return
                            }
                            if rec.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                                self.finishGeneration(conversationID: convoID, turnID: turnID, state: .complete)
                            } else {
                                self.finishGeneration(conversationID: convoID, turnID: turnID,
                                                      state: .failed("原任务已结算，但未取回完整正文。已保留现有片段，未重新提交。"))
                            }
                            return
                        } else if rec.status == "in_progress" {
                            self.pendingCallTrace?.failureCode = "network_interrupted_in_progress"
                            let holdMsg = rec.message ?? "网络连接已中断，但原任务仍在云端生成中（未重新提交、不重复扣费）。请稍候点击「查询原任务结果」恢复，不要重复发送。"
                            self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                                item.failureStage = "网络中断 · 原任务仍在云端生成"
                            }
                            self.finishGeneration(conversationID: convoID, turnID: turnID, state: .failed(holdMsg))
                            return
                        }
                    }
                }

                let hadPartialOutput = !self.pendingAnswer.isEmpty || !self.pendingReasoning.isEmpty
                let fallbackMsg = activeChannel == .managed
                    ? (hadPartialOutput
                        ? "流式接收中途断开，已保留已收到的片段（为避免重复计费不会自动重发）。请先点击「查询原任务结果」，确认未完成后再重发。"
                        : "未能确认原任务结果及扣费状态，请先查询原任务或核对账单。未自动重发。")
                    : (hadPartialOutput
                        ? "流式接收中途断开，已保留已收到的片段（未自动重发）。如需重跑请点击「立即重试发送」。"
                        : "未收到完整回复，请检查网络或 API Key。")
                if activeChannel == .managed, self.managedStreamSession == self.managedSessionID {
                    self.streamFailure = YongModelHealth.Outcome.gateway(error)
                }
                let rawMessage = (error as? LocalizedError)?.errorDescription ?? fallbackMsg
                let message = (hadPartialOutput && !rawMessage.contains("已保留"))
                    ? "\(rawMessage)（已保留已收到片段，不会自动重发以防重复计费）"
                    : rawMessage
                let diagnostic = error as? AIProviderDiagnosticError
                self.pendingCallTrace?.failureCode = diagnostic?.isDisabledAPIKey == true
                    ? "provider_key_disabled" : diagnostic?.errorCode ?? "stream_error"
                self.mutateTurn(conversationID: convoID, turnID: turnID, persist: false) { item in
                    item.failureStage = hadPartialOutput ? "流式接收中途中断（未自动重发）" : currentStage
                }
                self.finishGeneration(conversationID: convoID, turnID: turnID, state: .failed(message))
            }
        }
    }

    /// Reconnect on foreground without sending a model request or changing connectivity route.
    func reconcileBackgroundTasks() async {
        let owner = currentStorageOwnerID
        guard let conversation = activeConversation else { return }
        let recentTurns = Array(conversation.turns.suffix(10).reversed())
        let videoWorkIDs = recentTurns.filter { $0.id != activeTurnID }.compactMap(\.chatBuildWorkID)
        let works = WuMindWorksStore.shared
        if !videoWorkIDs.isEmpty {
            await works.reconcileBackgroundVideos(preferredWorkIDs: videoWorkIDs)
            guard !Task.isCancelled, currentStorageOwnerID == owner else { return }
            for turn in recentTurns where turn.state != .complete && turn.id != activeTurnID {
                guard let id = turn.chatBuildWorkID,
                      let work = works.works.first(where: { $0.id == id && $0.workType == .video }),
                      work.isCompleted, works.localAssetURL(for: work) != nil else { continue }
                mutateTurn(conversationID: conversation.id, turnID: turn.id, persist: true) {
                    $0.state = .complete
                    $0.failureStage = nil
                    $0.answer = "已恢复原视频任务，可以在对话中打开或分享。"
                }
            }
        }
        guard !Task.isCancelled, currentStorageOwnerID == owner,
              let interrupted = recentTurns.first(where: {
                  $0.id != activeTurnID && $0.state != .complete
                      && $0.callTrace?.failureCode == "network_interrupted_in_progress"
              }) else { return }
        _ = await recoverInterruptedTurn(conversationID: conversation.id, turnID: interrupted.id)
    }

    /// Queries the original Gateway task status by `clientRequestID` for an interrupted/failed managed turn
    /// so the user can recover settled output with ¥0 duplicate billing instead of resubmitting blindly.
    @discardableResult
    func recoverInterruptedTurn(conversationID: UUID, turnID: UUID) async -> String {
        guard let convo = conversations.first(where: { $0.id == conversationID }),
              let turn = convo.turns.first(where: { $0.id == turnID }),
              let requestID = turn.clientRequestID, !requestID.isEmpty else {
            return "该轮次没有可查询的原任务编号，请直接重新发送。"
        }
        guard hasGatewayURL, let token = managedSessionToken, !token.isEmpty else {
            return "未连接到 Yong 内置网关，无法查询原任务状态。"
        }
        let owner = currentStorageOwnerID
        let gateway = gatewayBaseURL
        let sessionID = managedSessionID
        do {
            let rec = try await WuMindGatewayClient().recoverChatTask(
                gatewayURL: gateway,
                userToken: token,
                clientRequestID: requestID
            )
            guard !Task.isCancelled, currentStorageOwnerID == owner, sessionID == managedSessionID,
                  gatewayBaseURL == gateway, managedSessionToken == token else {
                return "账号或网关已切换，没有写入查询结果。"
            }
            guard rec.clientRequestID == requestID, activeTurnID != turnID,
                  conversations.first(where: { $0.id == conversationID })?.turns
                    .first(where: { $0.id == turnID })?.clientRequestID == requestID else {
                return "任务编号不符或对话已更新，未写入查询结果。"
            }
            switch rec.status {
            case "settled":
                if let bal = rec.billing?.balanceYuan {
                    managedBalanceYuan = bal
                }
                let hasAnswer = rec.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                mutateTurn(conversationID: conversationID, turnID: turnID, persist: true) { item in
                    if let r = rec.reasoning, !r.isEmpty { item.reasoning = r }
                    if let c = rec.content, !c.isEmpty { item.answer = c }
                    if let b = rec.billing {
                        item.promptTokens = b.promptTokens
                        item.completionTokens = b.completionTokens
                        item.reasoningTokens = b.reasoningTokens
                        item.costYuan = b.costYuan
                    } else if let cost = rec.costYuan {
                        item.costYuan = cost
                    }
                    item.callTrace?.recoveredFromOriginalTask = true
                    item.callTrace?.succeeded = hasAnswer && rec.outputComplete != false && rec.failureCode != "model_refused"
                    item.callTrace?.failureCode = rec.outputComplete == false ? "stream_interrupted_partial" : nil
                    item.failureStage = rec.outputComplete == false ? "原任务中断 · 仅恢复片段" : nil
                    if rec.failureCode == "model_refused" {
                        item.answer = ""
                        item.reasoning = ""
                        item.callTrace?.failureCode = "model_refused"
                        item.failureStage = "上游模型拒答"
                        item.state = .failed("原任务被模型拒绝，未重新提交。")
                        item.modelCapabilityBadge = "上游模型拒答"
                    } else if rec.outputComplete == false {
                        item.state = .failed("已保留原任务生成的片段。这不是完整答案，未重新提交。")
                        item.modelCapabilityBadge = "原任务仅恢复片段"
                    } else if hasAnswer {
                        item.state = .complete
                        item.modelCapabilityBadge = "原任务已恢复"
                    } else {
                        item.state = .failed("原任务已结算，但未取回完整正文。未自动重新提交。")
                        item.failureStage = "未取回正文"
                        item.callTrace?.failureCode = "missing_recovery_content"
                        item.modelCapabilityBadge = nil
                    }
                }
                if rec.failureCode == "model_refused" {
                    return "原任务被模型拒绝，未重新提交。"
                }
                if rec.outputComplete == false {
                    return "已保留原任务生成的片段，不是完整答案。未重新提交。"
                }
                if hasAnswer {
                    return "已从原任务恢复完整结果（未重新提交、未重复扣费）。"
                }
                return "原任务已结算，但未取回完整正文。未自动重新提交，请核对账单。"
            case "in_progress":
                return rec.message ?? "原任务仍在云端生成中，请稍候再次点击「查询原任务结果」，不要重复发送。"
            case "released":
                return rec.message ?? "原任务未完成且预扣额已退回，可安全重新发送。"
            default:
                return rec.message ?? "服务端未找到该任务记录。请先核对账单，避免重复提交。"
            }
        } catch {
            return "暂时无法连接网关查询原任务状态，请待网络恢复后再点「查询原任务结果」。"
        }
    }

    private func appendStreamingAnswer(_ delta: String) {
        pendingBody.append(delta)
        streamDirty = true
        guard pendingFirstRenderMs == nil, let started = generationStartedAt,
              !delta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        streamBuffer.answer = pendingBody
        streamBuffer.tick &+= 1
        streamBuffer.answerLayoutChanges.send()
        pendingFirstRenderMs = max(0, Int(Date().timeIntervalSince(started) * 1000))
    }

    #if DEBUG
    static let longHistoryQA = ["-demo", "-wumind-long-history-qa"].allSatisfy(ProcessInfo.processInfo.arguments.contains)
    static let offlineFixtureFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("WuMindOfflineTest-" + UUID().uuidString, isDirectory: true)

    private(set) var streamBenchmark: WuMindFrameProbe?
    @Published private(set) var streamBenchmarkResult = ""

    func startStreamBenchmark(batched: Bool) {
        guard !isGenerating else { return }
        let question = "长回答滚动与主动中断"
        let conversation = ensureActiveConversation(initialPrompt: question)
        let turn = WuMindTurn(question: question, reasoning: "", answer: "", modelLabel: "离线流样例",
                              provider: .deepSeek, isDeepThinking: true, state: .generating)
        appendTurn(turn, to: conversation)
        pendingFirstRenderMs = nil
        pendingAnswer = ""
        pendingReasoning = "测试用思考摘要"
        streamBuffer.reset()
        streamDirty = true
        generationStartedAt = Date()
        thinkingStartedAt = generationStartedAt
        activeGenerationConversationID = conversation
        activeTurnID = turn.id
        streamBenchmarkResult = ""
        let probe = WuMindFrameProbe(batchedBaseline: batched)
        streamBenchmark = probe
        probe.start()
        startStreamFlusher(turnID: turn.id)
        activeGenerationTask = Task { @MainActor in
            let interval: UInt64 = Self.longHistoryQA ? 240_000_000 : 12_000_000
            for index in 1...1500 {
                do { try await Task.sleep(nanoseconds: interval) } catch { return }
                guard activeTurnID == turn.id else { return }
                let delta = "第" + String(index) + "段：核对输入、处理过程和输出结果。\n\n"
                if batched {
                    pendingBody.append(delta)
                    streamDirty = true
                } else { appendStreamingAnswer(delta) }
            }
            finishGeneration(conversationID: conversation, turnID: turn.id, state: .complete)
        }
    }
    #endif

    private func recordFirstTokenLatencyIfNeeded() {
        guard pendingFirstTokenMs == nil, let started = generationStartedAt else { return }
        pendingFirstTokenMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
    }

    private func runSingleModelStep(
        turnID: UUID,
        channel: WuMindChannel,
        provider: WuMindProvider,
        modelID: String,
        apiKey: String?,
        ownBaseURL: String?,
        userToken: String?,
        messages: [AIProviderMessage],
        systemPrompt: String?,
        isDeep: Bool,
        sessionTag: String?,
        clientRequestID: String? = nil
    ) async throws -> StepOutput {
        let estPrompt = WuMindContextEngine.estimateTokens(
            (systemPrompt ?? "") + messages.map(\.text).joined(separator: "\n")
        )

        if channel == .managed {
            guard let token = userToken, token == managedSessionToken else { throw WuMindGatewayClient.GatewayError.unauthorized }
            let session = managedSessionID
            guard activeTurnID == turnID else { throw CancellationError() }
            managedStreamSession = session
            var stepReasoning = ""
            var stepAnswer = ""
            var answerStarted = false
            var receipt: WuMindBillingReceipt? = nil

            for try await event in WuMindGatewayClient().streamChat(
                gatewayURL: gatewayBaseURL,
                userToken: token,
                modelID: modelID,
                messages: messages,
                systemPrompt: systemPrompt,
                deepThinking: isDeep,
                sessionTag: sessionTag,
                idempotencyKey: clientRequestID ?? "turn-\(turnID.uuidString)-\(messages.count)"
            ) {
                guard !Task.isCancelled, activeTurnID == turnID, session == managedSessionID else { throw CancellationError() }
                switch event {
                case .trace(let tr):
                    pendingCallTrace?.actualModelID = tr.actualModel
                    if let reported = tr.providerReportedModel { recordReportedModel(reported) }
                    if tr.providerModelConflict == true { pendingCallTrace?.providerModelConflict = true }
                    if tr.reasoningObserved == true { pendingCallTrace?.reasoningObserved = true }
                    pendingCallTrace?.upstreamRoute = tr.upstreamRoute
                    pendingCallTrace?.thinkingParamSent = tr.thinkingParam
                    pendingCallTrace?.imagesSentCount = tr.imagesSent
                    pendingCallTrace?.recoveredFromOriginalTask = tr.recoveredFromOriginalTask
                    pendingCallTrace?.timing.gatewayWaitMs = tr.gatewayPrepMs + tr.upstreamHeaderMs
                case .reasoning(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    stepReasoning += delta
                    pendingReasoning += delta
                    streamDirty = true
                case .content(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    if !answerStarted {
                        answerStarted = true
                        if !pendingReasoning.isEmpty, pendingReasoningSeconds == nil {
                            pendingReasoningSeconds = thinkingStartedAt.map { Date().timeIntervalSince($0) }
                        }
                    }
                    stepAnswer += delta
                    appendStreamingAnswer(delta)
                case .billing(let b):
                    receipt = b
                    // Defer balance @Published update until finishGeneration so mid-stream doesn't redraw whole page
                    pendingDeferredBalanceYuan = b.balanceYuan
                case .warning(let warn):
                    if !warn.isEmpty {
                        stepAnswer += "\n\n> ⚠️ \(warn)"
                        pendingBody.append("\n\n> ⚠️ \(warn)")
                        streamDirty = true
                    }
                }
            }
            return StepOutput(
                reasoning: stepReasoning,
                answer: stepAnswer,
                promptTokens: receipt?.promptTokens ?? estPrompt,
                completionTokens: receipt?.completionTokens ?? WuMindContextEngine.estimateTokens(stepAnswer),
                reasoningTokens: receipt?.reasoningTokens ?? WuMindContextEngine.estimateTokens(stepReasoning),
                costYuan: receipt?.costYuan ?? 0,
                billedByGateway: receipt != nil
            )
        }

        guard let key = apiKey, !key.isEmpty else {
            throw DeepSeekChatClient.Failure.missingKey
        }

        if provider == .deepSeek {
            guard let dsModel = DeepSeekChatClient.Model(rawValue: modelID) else { throw MultiProviderAIError.unsupportedModel }
            let dsThinking: DeepSeekChatClient.Thinking = isDeep ? .deep : .normal
            pendingCallTrace?.actualModelID = dsModel.rawValue
            pendingCallTrace?.upstreamRoute = "own_direct"
            pendingCallTrace?.host = "api.deepseek.com"
            pendingCallTrace?.endpointPath = "/chat/completions"
            pendingCallTrace?.thinkingParamSent = isDeep ? "thinking={type:enabled}" : "none"
            let dsMessages: [DeepSeekChatClient.Message] = messages.map {
                .init(role: $0.role == .assistant ? .assistant : .user, content: $0.text)
            }
            var stepReasoning = ""
            var stepAnswer = ""
            var answerStarted = false

            for try await event in DeepSeekChatClient.streamEvents(
                messages: dsMessages,
                apiKey: key,
                model: dsModel,
                thinking: dsThinking,
                systemPrompt: systemPrompt,
                extendedContext: true
            ) {
                guard !Task.isCancelled, activeTurnID == turnID else { throw CancellationError() }
                switch event {
                case .reportedModel(let model):
                    recordReportedModel(model)
                case .reasoning(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    stepReasoning += delta
                    pendingReasoning += delta
                    streamDirty = true
                case .content(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    if !answerStarted {
                        answerStarted = true
                        if !pendingReasoning.isEmpty, pendingReasoningSeconds == nil {
                            pendingReasoningSeconds = thinkingStartedAt.map { Date().timeIntervalSince($0) }
                        }
                    }
                    stepAnswer += delta
                    appendStreamingAnswer(delta)
                }
            }
            markModelSmokePassed(.deepSeek, modelID: modelID, host: "api.deepseek.com", endpointPath: "/chat/completions", latencyMs: pendingFirstTokenMs)
            return StepOutput(
                reasoning: stepReasoning,
                answer: stepAnswer,
                promptTokens: estPrompt,
                completionTokens: WuMindContextEngine.estimateTokens(stepAnswer),
                reasoningTokens: WuMindContextEngine.estimateTokens(stepReasoning),
                costYuan: 0,
                billedByGateway: false
            )
        }

        guard let mp = provider.multiProvider else {
            throw DeepSeekChatClient.Failure.network
        }
        let modelObj = AIProviderModel(id: modelID, displayName: modelID, supportsTextChat: true)
        let startedAt = Date()
        let baseURL = ownBaseURL
        var stepReasoning = ""
        var stepAnswer = ""
        var answerStarted = false
        var resolvedHost = mp.resolvedHost(baseURL: baseURL)
        var resolvedPath = "/v1/chat/completions"

        do {
            for try await event in MultiProviderAIClient().streamChatDiagnosed(
                provider: mp,
                model: modelObj,
                apiKey: key,
                messages: messages,
                deepThinking: isDeep,
                baseURL: baseURL,
                systemPrompt: systemPrompt,
                strictFidelity: true
            ) {
                guard !Task.isCancelled, activeTurnID == turnID else { throw CancellationError() }
                switch event {
                case .reasoning(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    stepReasoning += delta
                    pendingReasoning += delta
                    streamDirty = true
                case .content(let delta):
                    recordFirstTokenLatencyIfNeeded()
                    if !answerStarted {
                        answerStarted = true
                        if !pendingReasoning.isEmpty, pendingReasoningSeconds == nil {
                            pendingReasoningSeconds = thinkingStartedAt.map { Date().timeIntervalSince($0) }
                        }
                    }
                    stepAnswer += delta
                    appendStreamingAnswer(delta)
                case .reportedModel(let model):
                    recordReportedModel(model)
                case .finished(let host, let endpointPath):
                    resolvedHost = host
                    resolvedPath = endpointPath
                    pendingCallTrace?.host = host
                    pendingCallTrace?.endpointPath = endpointPath
                    pendingCallTrace?.upstreamRoute = baseURL == nil ? "own_direct" : "own_relay"
                }
            }
        } catch let diag as AIProviderDiagnosticError {
            markModelSmokeFailed(
                provider,
                modelID: modelID,
                host: diag.host,
                httpStatus: diag.httpStatus,
                errorCode: diag.errorCode,
                detail: diag.sanitizedDetail ?? diag.shortBadgeSummary
            )
            throw diag
        }
        guard !Task.isCancelled, activeTurnID == turnID else { throw CancellationError() }
        let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
        markModelSmokePassed(
            provider,
            modelID: modelID,
            host: resolvedHost,
            endpointPath: resolvedPath,
            latencyMs: elapsedMs
        )
        return StepOutput(
            reasoning: stepReasoning,
            answer: stepAnswer,
            promptTokens: estPrompt,
            completionTokens: WuMindContextEngine.estimateTokens(stepAnswer),
            reasoningTokens: WuMindContextEngine.estimateTokens(stepReasoning),
            costYuan: 0,
            billedByGateway: false
        )
    }

    private struct SearchGatewayReadiness {
        let failure: String?
        let perSearchCostYuan: Double?

        func actionLabel(maxSearches: Int) -> String {
            guard let cost = perSearchCostYuan else {
                return "改用网关搜索（可能按次扣费）"
            }
            if cost == 0 { return "改用网关搜索（免扣）" }
            return "改用网关搜索（每次 ¥\(String(format: "%.2f", cost))，最多 \(maxSearches) 次）"
        }
    }

    private func searchGatewayReadiness(url: String, token: String) async -> SearchGatewayReadiness {
        let client = WuMindGatewayClient()
        do {
            let config = try await client.fetchPublicConfig(gatewayURL: url)
            if config.searchConfigured == false {
                return .init(failure: "网关已连接，但服务端尚未开启搜索。请联系管理员配置。", perSearchCostYuan: nil)
            }
            guard url == gatewayBaseURL, token == managedSessionToken else {
                return .init(failure: "内置搜索登录状态已更改，请重新登录。", perSearchCostYuan: nil)
            }
            let account = try await client.fetchAccountStatus(gatewayURL: url, userToken: token)
            guard url == gatewayBaseURL, token == managedSessionToken, account.userID == managedAccountID else {
                return .init(failure: "内置搜索登录状态已更改，请重新登录。", perSearchCostYuan: nil)
            }
            let cost = account.isBillingExempt ? 0 : config.webSearchCostYuan
            return .init(failure: nil, perSearchCostYuan: cost)
        } catch let error as WuMindGatewayClient.GatewayError {
            let reason = error == .unauthorized ? "Yong 网关登录已失效，请重新登录。" : (error.errorDescription ?? "无法检查网关搜索状态。")
            return .init(failure: reason, perSearchCostYuan: nil)
        } catch {
            return .init(failure: "暂时无法连接内置搜索，请检查网络或联系管理员。", perSearchCostYuan: nil)
        }
    }

    private func personalWebSearchKeys() -> (tavily: String?, brave: String?) {
        let rawKey = Keychain.connectorToken(for: "dev.websearch")?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawKey, !rawKey.isEmpty else { return (nil, nil) }
        return rawKey.hasPrefix("tvly-") ? (rawKey, nil) : (nil, rawKey)
    }

    private func appendSearchCitations(_ results: [WuMindWebSearchResult]) {
        for item in results {
            let url = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard WuMindAgentTools.isUsableSearchURL(url) else { continue }
            if let index = pendingWebCitations.firstIndex(where: { $0.url == url }) {
                if item.isFullTextRead {
                    pendingWebCitations[index].verifiedRead = true
                    pendingWebCitations[index].fetchFailed = false
                }
                continue
            }
            let host = URL(string: url)?.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? url
            pendingWebCitations.append(.init(
                title: item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : item.title,
                domain: host,
                url: url,
                snippet: String(item.snippet.prefix(240)),
                verifiedRead: item.isFullTextRead,
                fetchFailed: item.isFetchFailed
            ))
        }
        streamBuffer.liveWebCitations = pendingWebCitations
        streamBuffer.tick &+= 1
    }

    func performVerifiedWebSearch(
        query: String,
        channel: WuMindChannel,
        userToken: String?,
        depth: String = "basic",
        selectedRoute: WuMindSearchRouting.Route? = nil,
        gatewayURLOverride: String? = nil,
        updateChat: Bool = true,
        gatewayClient: WuMindGatewayClient = .init(),
        currentSessionToken: @MainActor () -> String? = { WuMindStore.shared.managedSessionToken }
    ) async -> WuMindAgentTools.ToolResult {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func fail(_ status: String, _ detail: String, cost: Double = 0) -> WuMindAgentTools.ToolResult {
            if updateChat && !Task.isCancelled {
                setInlineStatus(.warning, text: detail)
                pendingToolFailures.append(.init(toolKind: "web_search", targetName: cleanQuery, message: detail))
            }
            return .init(
                succeeded: false,
                summary: detail,
                observationText: WuMindAgentTools.formatSearchFailureObservation(query: cleanQuery, status: status, error: detail),
                extraCostYuan: cost,
                searchStatus: status
            )
        }
        guard !cleanQuery.isEmpty else { return fail("invalid_query", "搜索关键词为空。") }

        let keys = channel == .ownAPI ? personalWebSearchKeys() : (tavily: nil, brave: nil)
        let route = selectedRoute ?? WuMindSearchRouting.firstRoute(
            usesOwnChat: channel == .ownAPI, hasPersonalKey: keys.tavily != nil || keys.brave != nil,
            hasGatewaySession: hasGatewayURL && userToken?.isEmpty == false
        )
        if selectedRoute == nil, WuMindSearchRouting.requiresGatewayConsent(usesOwnChat: channel == .ownAPI, route: route) {
            return fail("search_not_configured", "未配置个人搜索 Key，未自动改用收费网关。请在对话中开启联网搜索并确认通道。")
        }
        if route == .personal {
            guard keys.tavily != nil || keys.brave != nil else {
                return fail("search_not_configured", "个人搜索配置已更改，请重新选择搜索通道。")
            }
            if updateChat { setInlineStatus(.searching, text: "正在搜索：\(cleanQuery)") }
            let result = await WuMindAgentTools.directWebSearch(
                query: cleanQuery, maxResults: 5, depth: depth,
                tavilyKey: keys.tavily, braveKey: keys.brave,
                allowPublicFallback: false
            )
            if Task.isCancelled { return fail("cancelled", "联网搜索已取消。") }
            if result.succeeded {
                if updateChat { appendSearchCitations(result.searchResults) }
                return result
            }
            return fail(result.searchStatus ?? "upstream_error", result.summary)
        }

        let gatewayURL = gatewayURLOverride ?? gatewayBaseURL
        guard (try? WuMindGatewayClient.normalizedGatewayURL(gatewayURL)) != nil else {
            return fail("search_not_configured", "当前版本的内置搜索网关尚未配置，请联系管理员。")
        }
        guard route == .gateway, let token = userToken, !token.isEmpty,
              gatewayURL == gatewayBaseURL, token == currentSessionToken() else {
            return fail("unauthorized", "请登录 Yong 后使用内置联网搜索。")
        }

        do {
            let events = gatewayClient.streamWebSearch(
                gatewayURL: gatewayURL, userToken: token,
                query: cleanQuery, maxResults: 5, depth: depth,
                readTopPages: 2, allowFallback: false
            )
            var finalResponse: WuMindWebSearchResponse?
            for try await event in events {
                try Task.checkCancellation()
                switch event {
                case .searching(let realQuery):
                    if updateChat { setInlineStatus(.searching, text: "正在搜索：\(realQuery.isEmpty ? cleanQuery : realQuery)") }
                case .reading(let title, let domain, let url, _, _):
                    guard updateChat else { continue }
                    let source = [domain, title, URL(string: url)?.host ?? ""]
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty } ?? "来源网页"
                    setInlineStatus(.reading, text: "正在阅读：\(source)")
                case .done(let response):
                    finalResponse = response
                case .error(let httpStatus, let code, let detail):
                    if httpStatus == 401 || code == "unauthorized" {
                        return fail(code, "Yong 网关登录已失效，请重新登录。")
                    }
                    return fail(code, detail)
                case .searchResults, .pageResult:
                    break
                }
            }
            try Task.checkCancellation()
            guard gatewayURL == gatewayBaseURL, token == currentSessionToken() else {
                return fail("unauthorized", "内置搜索登录状态已更改，请重新登录。")
            }
            // An interrupted stream may already have been billed. Do not POST a second search.
            guard let response = finalResponse else {
                return fail("upstream_error", "网关未返回完整的搜索结果。本轮没有自动重复提交。")
            }

            if let balance = response.balanceYuan { managedBalanceYuan = balance }
            let results = WuMindAgentTools.usableSearchResults(response.results)
            let status = response.evidenceStatus
            if status != "ok" && status != "no_results" {
                return fail(status, response.error ?? "Yong 网关搜索不可用。", cost: response.costYuan)
            }
            guard status == "ok", !results.isEmpty else {
                return fail("no_results", "联网搜索未搜到有效结果。", cost: response.costYuan)
            }
            if updateChat { appendSearchCitations(results) }
            let fullCount = results.filter(\.isFullTextRead).count
            let failedCount = results.filter(\.isFetchFailed).count
            let label = response.provider.isEmpty ? "Yong 网关" : "Yong · \(response.provider)"
            var summary = "\(label) 搜得 \(results.count) 条"
            if fullCount > 0 { summary += " · 已读原文 \(fullCount) 篇" }
            else if failedCount > 0 { summary += " · 仅摘要（原文打不开）" }
            else { summary += " · 仅摘要" }
            return .init(
                succeeded: true,
                summary: summary,
                observationText: WuMindAgentTools.formatSearchObservation(query: cleanQuery, provider: label, results: results),
                extraCostYuan: response.costYuan,
                searchResults: results
            )
        } catch let error as WuMindGatewayClient.GatewayError {
            let reason = error == .unauthorized ? "Yong 网关登录已失效，请重新登录。" : (error.errorDescription ?? "联网搜索受阻。")
            return fail("upstream_error", reason)
        } catch is CancellationError {
            return fail("cancelled", "联网搜索已取消。")
        } catch {
            return fail("upstream_error", "联网搜索连接失败，请检查网络。")
        }
    }

    private func executeAgentTool(
        _ invocation: WuMindAgentProtocol.ToolInvocation,
        conversationID: UUID,
        channel: WuMindChannel,
        userToken: String?
    ) async -> WuMindAgentTools.ToolResult {
        switch invocation.tool {
        case "web_search":
            let query = invocation.args["query"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let depth = invocation.args["depth"] ?? "basic"
            return await performVerifiedWebSearch(
                query: query,
                channel: channel,
                userToken: userToken,
                depth: depth
            )

        case "web_fetch":
            let url = invocation.args["url"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if channel == .ownAPI { return await WuMindAgentTools.webFetch(urlString: url) }
            if let token = userToken, !token.isEmpty, token == managedSessionToken, hasGatewayURL, !url.isEmpty {
                if let res = try? await WuMindGatewayClient().webFetch(
                    gatewayURL: gatewayBaseURL,
                    userToken: token,
                    url: url
                ) {
                    if res.isFullTextRead, WuMindAgentTools.isUsableSearchURL(res.url),
                       !res.extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return WuMindAgentTools.ToolResult(
                            succeeded: true,
                            summary: "已读取原文（\(res.extractedText.count) 字）",
                            observationText: "【网页原文已核实：\(res.url)】\n\(res.extractedText)",
                            searchResults: [.init(title: URL(string: res.url)?.host ?? "网页", url: res.url,
                                                  snippet: String(res.extractedText.prefix(240)),
                                                  readStatus: "full_text", extractedText: res.extractedText)]
                        )
                    } else {
                        let reason = res.fetchError ?? "原文无法打开"
                        return WuMindAgentTools.ToolResult(
                            succeeded: false,
                            summary: reason,
                            observationText: "【网页原文读取失败：\(res.url)】\(reason)。请勿编造该网页正文内容。"
                        )
                    }
                }
            }
            return .init(succeeded: false, summary: "网关未能读取网页原文",
                         observationText: "未读取正文，不得引用或编造网页内容。")

        case "calculator_verify":
            let expr = invocation.args["expression"] ?? ""
            return WuMindAgentTools.evaluateMathExpression(expr)

        case "project_search":
            let query = invocation.args["query"] ?? ""
            let convo = conversations.first(where: { $0.id == conversationID })
            let docs = project(for: convo)?.knowledgeDocs ?? []
            return WuMindAgentTools.searchProjectKnowledge(query: query, docs: docs)

        case "github_inspect":
            let repoArg = invocation.args["repo"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let convo = conversations.first(where: { $0.id == conversationID })
            let targetRepo = !repoArg.isEmpty
                ? repoArg
                : (attachedGitHubContext?.repo.fullName ?? project(for: convo)?.attachedRepoFullName ?? "")
            guard !targetRepo.isEmpty else {
                return WuMindAgentTools.ToolResult(succeeded: false, summary: "未指定 GitHub 仓库", observationText: "请提供 owner/repo 参数或先在 Yong 连接 GitHub 仓库。")
            }
            let token = Keychain.githubToken
            let client = WuMindGitHubClient()
            if let filePath = invocation.args["path"]?.trimmingCharacters(in: .whitespacesAndNewlines), !filePath.isEmpty {
                do {
                    let file = try await client.fetchFileContent(fullName: targetRepo, path: filePath, ref: nil, token: token)
                    return WuMindAgentTools.ToolResult(
                        succeeded: true,
                        summary: "已读取 \(targetRepo)/\(file.path)",
                        observationText: "【GitHub 源码：\(targetRepo)/\(file.path)】\n\(String(file.content.prefix(16_000)))"
                    )
                } catch {
                    return WuMindAgentTools.ToolResult(succeeded: false, summary: "读取源码失败", observationText: "无法读取 \(targetRepo)/\(filePath)，请检查路径或授权。")
                }
            } else {
                do {
                    let ctx = try await client.fetchRepoContext(fullName: targetRepo, token: token)
                    attachedGitHubContext = ctx
                    return WuMindAgentTools.ToolResult(
                        succeeded: true,
                        summary: "已拉取仓库 \(ctx.repo.fullName)",
                        observationText: ctx.formattedPromptContext()
                    )
                } catch {
                    return WuMindAgentTools.ToolResult(succeeded: false, summary: "仓库访问失败", observationText: "无法访问 GitHub 仓库 \(targetRepo)。")
                }
            }

        case "duty_schedule_lookup":
            if AppAccountManager.shared.isExternalRestricted {
                return WuMindAgentTools.ToolResult(
                    succeeded: false,
                    summary: "外部账号无权读取内部排班",
                    observationText: "权限拒绝：当前为外部账号，受隔离边界禁止访问内部排班与值班记录。"
                )
            }
            return WuMindAgentTools.ToolResult(
                succeeded: true,
                summary: "内网值班查询已受零外发保护",
                observationText: "内网值班与排班数据禁止发送给外部公共模型；用户直接提问值班相关问题时，将由 App 本机内网只读引擎直接查全员排班、调班、轮休与权威请假源并在本地合成答复。"
            )

        case "webhook_call":
            let cid = invocation.args["connector_id"] ?? "dev.webhook"
            let endpoint = connectorEndpoints[cid] ?? connectorEndpoints["dev.webhook"] ?? ""
            let token = Keychain.connectorToken(for: cid) ?? Keychain.connectorToken(for: "dev.webhook")
            let action = invocation.args["action"] ?? "run"
            let payload = invocation.args["payload"] ?? ""
            return await WuMindAgentTools.callCustomWebhook(
                endpointURL: endpoint,
                authToken: token,
                action: action,
                payload: payload
            )

        default:
            return WuMindAgentTools.ToolResult(
                succeeded: false,
                summary: "未知工具 \(invocation.tool)",
                observationText: "不支持的工具名称：\(invocation.tool)。"
            )
        }
    }

    // MARK: - Local + Background Scheduled Task Execution Engine

    /// Checks enabled LOCAL (Own API Key) scheduled tasks and executes any due tasks cleanly.
    /// IMPORTANT: Cloud-managed (`channelRaw == "managed"`) tasks execute EXCLUSIVELY on Cloudflare Cron
    /// and are NEVER double-executed locally on iOS!
    func runDueScheduledTasksIfNeeded() async {
        guard !isGenerating, runningScheduleID == nil else { return }
        let now = Date()
        let dueTasks = scheduledTasks.filter { task in
            guard task.enabled,
                  task.serverStatus != "paused",
                  task.serverStatus != "completed",
                  task.serverStatus != "cancelled" else { return false }
            // Never double-run cloud-managed schedules locally!
            guard !task.isManagedCloudTask else { return false }
            return (task.nextRunAt ?? .distantFuture) <= now
        }
        let sessionID = managedSessionID
        for task in dueTasks.prefix(2) {
            guard !Task.isCancelled, managedSessionID == sessionID else { return }
            await runScheduledTaskNow(task, manualTrigger: false)
        }
    }

    func runScheduledTaskNow(_ task: WuMindScheduledTask, manualTrigger: Bool = true) async {
        guard runningScheduleID == nil else { return }
        let sessionID = managedSessionID
        runningScheduleID = task.id
        beginBackgroundExecution()
        defer {
            runningScheduleID = nil
            endBackgroundExecution()
        }

        let startedAt = Date()
        let runStamp = WuMindScheduleCadence.formatBeijingDate(startedAt)
        let runIdemKey = "local:\(task.id.uuidString):\(Int(startedAt.timeIntervalSince1970))"

        // Pre-claim non-manual runs BEFORE network call so a one-time task can NEVER execute twice!
        if !manualTrigger, let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
            if case .once = scheduledTasks[idx].cadence {
                scheduledTasks[idx].enabled = false
                scheduledTasks[idx].serverStatus = "completed"
                scheduledTasks[idx].nextRunAt = nil
                scheduledTasks[idx].nextRunBeijingText = nil
            } else {
                let nextDate = scheduledTasks[idx].cadence.nextRunDate(after: startedAt)
                scheduledTasks[idx].nextRunAt = nextDate
                scheduledTasks[idx].nextRunBeijingText = nextDate.map { WuMindScheduleCadence.formatBeijingDate($0) }
            }
            saveNow()
        }

        // Reminder-only mode: explicitly record `reminderSent`, zero LLM call & ¥0 cost!
        if task.executionMode == .reminderOnly {
            let reminderText = "⏰ 到点提醒已送达：\(task.title)\n\(task.prompt)"
            let convo = WuMindConversation(
                title: "⏰ \(task.title)",
                provider: selectedProvider,
                modelID: "reminder_only",
                modelDisplayName: "仅到点提醒",
                deepThinking: false,
                projectID: task.projectID
            )
            var fullConvo = convo
            fullConvo.turns = [
                WuMindTurn(
                    question: task.prompt,
                    answer: reminderText,
                    modelLabel: "到点提醒已送达（未调用 AI）",
                    provider: selectedProvider,
                    isDeepThinking: false,
                    state: .complete,
                    costYuan: 0
                )
            ]
            conversations.insert(fullConvo, at: 0)
            if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                let rec = WuMindScheduleRunRecord(
                    idempotencyKey: runIdemKey,
                    executedAtText: runStamp,
                    status: .reminderSent,
                    executionMode: .reminderOnly,
                    modelID: "",
                    costYuan: 0,
                    answerPreview: reminderText,
                    conversationID: fullConvo.id
                )
                scheduledTasks[idx].runs.insert(rec, at: 0)
                if scheduledTasks[idx].runs.count > 20 { scheduledTasks[idx].runs = Array(scheduledTasks[idx].runs.prefix(20)) }
                scheduledTasks[idx].lastRunAt = startedAt
                scheduledTasks[idx].lastStatus = WuMindScheduleRunStatus.reminderSent.badgeLabel
                scheduledTasks[idx].lastCostYuan = 0
                scheduledTasks[idx].lastConversationID = fullConvo.id
            }
            saveNow()
            if preferences.backgroundNotificationsEnabled {
                postBackgroundCompletionNotification(title: "到点提醒：\(task.title)", preview: task.prompt)
            }
            return
        }

        let targetChannel = WuMindChannel(rawValue: task.channelRaw) ?? channel
        let provider: WuMindProvider = {
            if targetChannel == .managed,
               let item = managedConfig.pricing.first(where: { $0.id == task.modelID }),
               let p = WuMindProvider(rawValue: item.provider) {
                return p
            }
            return selectedProvider
        }()
        let modelID = task.modelID.isEmpty ? selectedModelID : task.modelID

        let convo = WuMindConversation(
            title: "⏰ \(task.title)",
            provider: provider,
            modelID: modelID,
            modelDisplayName: task.title,
            deepThinking: false,
            projectID: task.projectID
        )
        conversations.insert(convo, at: 0)
        let turnID = UUID()
        let turn = WuMindTurn(
            id: turnID,
            question: task.prompt,
            modelLabel: "定时任务 · \(modelID)",
            provider: provider,
            isDeepThinking: false,
            state: .generating
        )
        appendTurn(turn, to: convo.id)

        do {
            let userToken: String? = targetChannel == .managed ? try await ensureManagedAccount() : nil
            guard sessionID == managedSessionID, !Task.isCancelled else { return }
            let apiKey = targetChannel == .ownAPI ? provider.apiKey() : nil
            let sysPrompt = composedSystemPrompt(conversationID: convo.id, includeAgentDirective: false)
            let estPrompt = WuMindContextEngine.estimateTokens((sysPrompt ?? "") + task.prompt)
            var answerText = ""
            var promptTokens = estPrompt
            var completionTokens = 0
            var reasoningTokens = 0
            var costYuan: Double? = nil

            if targetChannel == .managed, let token = userToken, hasGatewayURL {
                for try await ev in WuMindGatewayClient().streamChat(
                    gatewayURL: gatewayBaseURL,
                    userToken: token,
                    modelID: modelID,
                    messages: [.init(role: .user, text: task.prompt)],
                    systemPrompt: sysPrompt,
                    deepThinking: false,
                    sessionTag: "定时任务 · \(task.title)"
                ) {
                    guard sessionID == managedSessionID, !Task.isCancelled else { return }
                    switch ev {
                    case .trace: break
                    case .reasoning: break
                    case .content(let delta): answerText += delta
                    case .billing(let b):
                        managedBalanceYuan = b.balanceYuan
                        promptTokens = b.promptTokens
                        completionTokens = b.completionTokens
                        reasoningTokens = b.reasoningTokens
                        costYuan = b.costYuan
                    case .warning(let warn):
                        if !warn.isEmpty { answerText += "\n⚠️ \(warn)" }
                    }
                }
            } else if let key = apiKey, !key.isEmpty {
                if provider == .deepSeek {
                    let dsModel = DeepSeekChatClient.Model(rawValue: modelID) ?? .flash
                    for try await ev in DeepSeekChatClient.streamEvents(
                        messages: [.init(role: .user, content: task.prompt)],
                        apiKey: key,
                        model: dsModel,
                        thinking: .normal,
                        systemPrompt: sysPrompt,
                        extendedContext: true
                    ) {
                        if case .content(let delta) = ev { answerText += delta }
                    }
                    completionTokens = WuMindContextEngine.estimateTokens(answerText)
                } else if let mp = provider.multiProvider {
                    let reply = try await MultiProviderAIClient().sendDetailed(
                        provider: mp,
                        model: AIProviderModel(id: modelID, displayName: modelID, supportsTextChat: true),
                        apiKey: key,
                        messages: [.init(role: .user, text: task.prompt)],
                        deepThinking: false,
                        baseURL: AIProviderEndpoints.baseURL(for: mp),
                        systemPrompt: sysPrompt
                    )
                    answerText = reply.answer
                    completionTokens = WuMindContextEngine.estimateTokens(answerText)
                }
            } else {
                throw DeepSeekChatClient.Failure.missingKey
            }

            guard sessionID == managedSessionID, !Task.isCancelled else { return }
            mutateTurn(conversationID: convo.id, turnID: turnID, persist: true) { item in
                item.answer = answerText
                item.promptTokens = promptTokens
                item.completionTokens = completionTokens
                item.reasoningTokens = reasoningTokens
                item.costYuan = costYuan
                item.state = .complete
            }

            if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                let rec = WuMindScheduleRunRecord(
                    idempotencyKey: runIdemKey,
                    executedAtText: runStamp,
                    status: .aiCompleted,
                    executionMode: .aiRun,
                    modelID: modelID,
                    costYuan: costYuan ?? 0,
                    answerPreview: String(answerText.prefix(160)),
                    conversationID: convo.id
                )
                scheduledTasks[idx].runs.insert(rec, at: 0)
                if scheduledTasks[idx].runs.count > 20 { scheduledTasks[idx].runs = Array(scheduledTasks[idx].runs.prefix(20)) }
                scheduledTasks[idx].lastRunAt = Date()
                scheduledTasks[idx].lastStatus = WuMindScheduleRunStatus.aiCompleted.badgeLabel
                scheduledTasks[idx].lastCostYuan = costYuan
                scheduledTasks[idx].lastTokens = promptTokens + completionTokens + reasoningTokens
                scheduledTasks[idx].lastConversationID = convo.id
            }
            saveNow()
            if preferences.backgroundNotificationsEnabled {
                postBackgroundCompletionNotification(title: "AI 定时任务完成：\(task.title)", preview: answerText)
            }
        } catch {
            guard sessionID == managedSessionID else { return }
            let errMsg = (error as? LocalizedError)?.errorDescription ?? "定时任务执行失败"
            let isInsufficient = errMsg.contains("余额") || errMsg.lowercased().contains("insufficient")
            let runStatus: WuMindScheduleRunStatus = isInsufficient ? .failedInsufficientBalance : .failedUpstream
            mutateTurn(conversationID: convo.id, turnID: turnID, persist: true) { item in
                item.state = .failed(errMsg)
            }
            if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                let rec = WuMindScheduleRunRecord(
                    idempotencyKey: runIdemKey,
                    executedAtText: runStamp,
                    status: runStatus,
                    executionMode: .aiRun,
                    modelID: modelID,
                    costYuan: 0,
                    failureReason: errMsg,
                    conversationID: convo.id
                )
                scheduledTasks[idx].runs.insert(rec, at: 0)
                if scheduledTasks[idx].runs.count > 20 { scheduledTasks[idx].runs = Array(scheduledTasks[idx].runs.prefix(20)) }
                scheduledTasks[idx].lastRunAt = Date()
                scheduledTasks[idx].lastStatus = "\(runStatus.badgeLabel)：\(errMsg)"
                scheduledTasks[idx].lastConversationID = convo.id
            }
            saveNow()
        }
    }

    func stopGeneration() {
        let stopPressedAt = Date()
        activeGenerationTask?.cancel()
        if let cID = activeGenerationConversationID, let tID = activeTurnID {
            finishGeneration(conversationID: cID, turnID: tID, state: .stopped, stopPressedAt: stopPressedAt)
        } else {
            flushTimerTask?.cancel()
            flushTimerTask = nil
            activeGenerationTask = nil
            activeTurnID = nil
            activeGenerationConversationID = nil
            thinkingStartedAt = nil
            compactingContext = false
            pendingAgentSteps = []
            pendingActiveAgentPhase = nil
            pendingCallTrace = nil
            pendingDeferredBalanceYuan = nil
            streamBuffer.reset()
            endBackgroundExecution()
        }
    }

    /// Aggregated P50 / P95 phase-split latency metrics across recent real calls (never conflating client vs upstream).
    var latencySummaryForDiagnostics: (
        clientPrep: WuMindLatencyPercentiles,
        gatewayWait: WuMindLatencyPercentiles,
        upstreamTTFT: WuMindLatencyPercentiles,
        firstRender: WuMindLatencyPercentiles,
        stopLatency: WuMindLatencyPercentiles
    ) {
        (
            clientPrep: WuMindLatencyPercentiles.compute(from: recentCallTraces.map(\.timing.clientPrepMs)),
            gatewayWait: WuMindLatencyPercentiles.compute(from: recentCallTraces.compactMap(\.timing.gatewayWaitMs)),
            upstreamTTFT: WuMindLatencyPercentiles.compute(from: recentCallTraces.compactMap(\.timing.upstreamTTFTMs)),
            firstRender: WuMindLatencyPercentiles.compute(from: recentCallTraces.compactMap(\.timing.firstRenderMs)),
            stopLatency: WuMindLatencyPercentiles.compute(from: recentCallTraces.compactMap(\.timing.stopLatencyMs))
        )
    }

    func triggerManualCompaction(conversationID: UUID) {
        guard !isGenerating, !compactingContext,
              let convo = conversations.first(where: { $0.id == conversationID }) else { return }
        let snapshots = convo.turns
            .filter { $0.state == .complete && !$0.answer.isEmpty }
            .map { WuMindContextEngine.TurnSnapshot(question: $0.question, answer: $0.answer) }
        guard let manualPlan = WuMindContextEngine.planManualCompaction(
            turns: snapshots,
            compactedTurnCount: convo.safeCompactedTurnCount
        ) else {
            ToastCenter.shared.show("当前对话轮次较少，暂无需压缩", style: .info)
            return
        }
        let existingSummary = convo.compactedSummary
        let activeChannel = channel
        let provider = activeProviderForDisplay
        guard activeChannel != .managed || activeManagedModel != nil else {
            ToastCenter.shared.show("请先选择对话模型，再压缩上下文。", style: .info)
            return
        }
        let modelID = activeChannel == .managed
            ? (activeManagedModel?.id ?? managedSelectedModelID)
            : selectedModelID
        let ownBaseURL = provider.multiProvider.flatMap { AIProviderEndpoints.baseURL(for: $0) }
        let apiKey = activeChannel == .ownAPI ? provider.apiKey() : nil

        compactingContext = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.compactingContext = false }
            let summary = await self.runSemanticCompaction(
                existingSummary: existingSummary,
                turnsToCompact: manualPlan.turnsToCompact,
                channel: activeChannel,
                provider: provider,
                modelID: modelID,
                apiKey: apiKey,
                ownBaseURL: ownBaseURL
            )
            self.updateCompaction(
                conversationID: conversationID,
                summary: summary,
                compactedTurnCount: manualPlan.newCompactedTurnCount
            )
            ToastCenter.shared.show("已压缩前 \(manualPlan.newCompactedTurnCount) 轮上下文", style: .success)
        }
    }

    private func recordReportedModel(_ reported: String) {
        if let previous = pendingCallTrace?.providerReportedModelID {
            if previous != reported { pendingCallTrace?.providerModelConflict = true }
        } else {
            pendingCallTrace?.providerReportedModelID = reported
        }
    }

    private func startStreamFlusher(turnID: UUID) {
        flushTimerTask?.cancel()
        flushTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let intervalNs: UInt64 = {
                    guard let self else { return 80_000_000 }
                    return WuMindStreamPacer.flushIntervalNanoseconds(
                        answerByteCount: self.pendingAnswer.utf8.count,
                        smoothMode: self.preferences.streamSmoothMode
                    )
                }()
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled, let self, self.activeTurnID == turnID else { break }

                // Monotonic 1Hz thinking/connecting clock independent of streamDirty so timer NEVER stalls
                // even during quiet upstream TTFT or reasoning-only pauses inside LazyVStack.
                var clockChanged = false
                if let started = self.thinkingStartedAt {
                    let sec = max(1, Int(Date().timeIntervalSince(started).rounded(.down)) + 1)
                    if self.streamBuffer.liveElapsedSeconds != sec {
                        self.streamBuffer.liveElapsedSeconds = sec
                        clockChanged = true
                    }
                }

                if self.streamDirty {
                    self.streamDirty = false
                    if self.pendingFirstRenderMs == nil,
                       !self.pendingAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let started = self.generationStartedAt {
                        self.pendingFirstRenderMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
                    }
                    let answerChanged = self.streamBuffer.answer.revision != self.pendingBody.revision
                    if self.streamBuffer.reasoning.utf8.count != self.pendingReasoning.utf8.count || self.streamBuffer.reasoning != self.pendingReasoning {
                        self.streamBuffer.reasoning = self.pendingReasoning
                    }
                    if answerChanged { self.streamBuffer.answer = self.pendingBody }
                    if self.streamBuffer.reasoningSeconds != self.pendingReasoningSeconds {
                        self.streamBuffer.reasoningSeconds = self.pendingReasoningSeconds
                    }
                    if self.streamBuffer.agentSteps != self.pendingAgentSteps {
                        self.streamBuffer.agentSteps = self.pendingAgentSteps
                    }
                    if self.streamBuffer.activeAgentPhase != self.pendingActiveAgentPhase {
                        self.streamBuffer.activeAgentPhase = self.pendingActiveAgentPhase
                    }
                    if self.streamBuffer.inlineStatusKind != self.pendingInlineStatusKind {
                        self.streamBuffer.inlineStatusKind = self.pendingInlineStatusKind
                    }
                    if self.streamBuffer.inlineStatusText != self.pendingInlineStatusText {
                        self.streamBuffer.inlineStatusText = self.pendingInlineStatusText
                    }
                    if self.streamBuffer.inlineIntroLead != self.pendingIntroLead {
                        self.streamBuffer.inlineIntroLead = self.pendingIntroLead
                    }
                    if self.streamBuffer.liveWebCitations != self.pendingWebCitations {
                        self.streamBuffer.liveWebCitations = self.pendingWebCitations
                    }
                    if self.streamBuffer.liveAgentCitations != self.pendingAgentCitations {
                        self.streamBuffer.liveAgentCitations = self.pendingAgentCitations
                    }
                    if self.streamBuffer.liveToolFailures != self.pendingToolFailures {
                        self.streamBuffer.liveToolFailures = self.pendingToolFailures
                    }
                    self.streamBuffer.tick &+= 1
                    if answerChanged { self.streamBuffer.answerLayoutChanges.send() }
                } else if clockChanged {
                    self.streamBuffer.tick &+= 1
                }
            }
        }
    }

    private func finishGeneration(
        conversationID: UUID,
        turnID: UUID,
        state: WuMindTurn.State,
        stopPressedAt: Date? = nil
    ) {
        guard activeTurnID == turnID else { return }
        resolveSearchContinuation(turnID: turnID, choice: .cancel)
        flushTimerTask?.cancel()
        flushTimerTask = nil

        #if DEBUG
        if let probe = streamBenchmark {
            streamBenchmarkResult = probe.finish(firstBodyMs: pendingFirstRenderMs, bytes: pendingAnswer.utf8.count)
            streamBenchmark = nil
        }
        #endif
        let finalReasoning = pendingReasoning
        let finalAnswer = pendingAnswer
        let finalSteps = pendingAgentSteps
        let finalWebCitations = pendingWebCitations
        let finalAgentCitations = pendingAgentCitations
        let finalToolFailures = pendingToolFailures
        let finalIntroLead = pendingIntroLead
        let elapsed = pendingReasoningSeconds ?? thinkingStartedAt.map { Date().timeIntervalSince($0) }
        let finalTTFT = pendingFirstTokenMs
        let finalFirstRender = pendingFirstRenderMs
        let finalTotalMs = generationStartedAt.map { max(1, Int(Date().timeIntervalSince($0) * 1000)) }
        let finalStopLatencyMs = stopPressedAt.map { max(1, Int(Date().timeIntervalSince($0) * 1000)) }

        var finalizedTrace = pendingCallTrace
        finalizedTrace?.timing.upstreamTTFTMs = finalTTFT
        finalizedTrace?.timing.firstRenderMs = finalFirstRender
        finalizedTrace?.timing.totalMs = finalTotalMs
        finalizedTrace?.timing.stopLatencyMs = finalStopLatencyMs
        finalizedTrace?.succeeded = (state == .complete)
        if !finalReasoning.isEmpty { finalizedTrace?.reasoningObserved = true }
        let wasManaged = managedStreamSession != nil
        var observed: YongModelHealth.Outcome?
        if let session = managedStreamSession, let trace = finalizedTrace {
            let result = YongModelHealth.chatOutcome(trace, hasAnswer: !finalAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            observed = result ?? streamFailure
            if let observed {
                observeManaged(.init(key: trace.clientRequestID, model: trace.selectedModelID,
                                     capability: .chat, outcome: observed, firstMs: finalTTFT), session: session)
            }
        }
        managedStreamSession = nil
        streamFailure = nil
        if let finalizedTrace {
            recentCallTraces.insert(finalizedTrace, at: 0)
            if recentCallTraces.count > 30 {
                recentCallTraces = Array(recentCallTraces.prefix(30))
            }
        }
        if let deferredBal = pendingDeferredBalanceYuan {
            managedBalanceYuan = deferredBal
        }

        let anyStepFailed = finalSteps.contains(where: { !$0.succeeded })
        let hasToolFailure = anyStepFailed || WuMindToolTruthfulnessPolicy.hasAnyToolFailure(
            agentCitations: finalAgentCitations,
            failureNotices: finalToolFailures
        )

        // Commit final buffered text, citations, trace & failure notices to the conversation turn ONCE
        mutateTurn(conversationID: conversationID, turnID: turnID, persist: false) { item in
            if !finalReasoning.isEmpty {
                item.reasoning = finalReasoning
            }
            if !item.reasoning.isEmpty && item.reasoningSeconds == nil {
                item.reasoningSeconds = elapsed
            }
            if !finalAnswer.isEmpty {
                item.answer = finalAnswer
            }
            if !finalSteps.isEmpty {
                item.agentSteps = finalSteps
            }
            if !finalWebCitations.isEmpty {
                item.webCitations = finalWebCitations
            }
            if !finalAgentCitations.isEmpty {
                item.agentCitations = finalAgentCitations
            }
            if !finalToolFailures.isEmpty {
                item.toolFailureNotices = finalToolFailures
            }
            if let finalIntroLead, !finalIntroLead.isEmpty {
                item.assistantIntroLead = finalIntroLead
            }
            if let finalTTFT {
                item.firstTokenMs = finalTTFT
            }
            if let finalTotalMs {
                item.totalLatencyMs = finalTotalMs
            }
            if let finalizedTrace {
                item.callTrace = finalizedTrace
            }
            if state == .complete {
                // Strict Failure Honesty: if ANY search or agent step failed, NEVER mark "能力已验证"!
                if hasToolFailure {
                    item.modelCapabilityBadge = nil
                } else if wasManaged {
                    item.modelCapabilityBadge = observed?.rawValue
                } else if finalizedTrace == nil {
                    item.modelCapabilityBadge = "本机处理"
                } else {
                    let usedAdvanced = !finalSteps.isEmpty || (item.attachmentNames?.isEmpty == false)
                    item.modelCapabilityBadge = usedAdvanced ? "能力已验证" : "文字已通过"
                }
            }
            item.state = state
            if var branchList = item.branches, !branchList.isEmpty {
                let idx = min(max(0, item.activeBranchIndex ?? (branchList.count - 1)), branchList.count - 1)
                branchList[idx] = WuMindTurnBranchSnapshot(
                    id: branchList[idx].id,
                    question: item.question,
                    reasoning: item.reasoning,
                    reasoningSeconds: item.reasoningSeconds,
                    answer: item.answer,
                    modelLabel: item.modelLabel,
                    createdAt: item.createdAt
                )
                item.branches = branchList
                item.activeBranchIndex = idx
            }
        }

        let convoTitle = conversations.first(where: { $0.id == conversationID })?.title ?? "Yong"
        activeTurnID = nil
        activeGenerationConversationID = nil
        activeGenerationTask = nil
        thinkingStartedAt = nil
        generationStartedAt = nil
        compactingContext = false
        pendingReasoning = ""
        pendingAnswer = ""
        pendingReasoningSeconds = nil
        pendingFirstTokenMs = nil
        pendingFirstRenderMs = nil
        pendingCallTrace = nil
        pendingDeferredBalanceYuan = nil
        pendingAgentSteps = []
        pendingActiveAgentPhase = nil
        pendingInlineStatusKind = nil
        pendingInlineStatusText = nil
        pendingIntroLead = nil
        pendingWebCitations = []
        pendingAgentCitations = []
        pendingToolFailures = []
        streamDirty = false
        streamBuffer.reset()
        if resetWebSearchAfterNextTurn {
            webSearchEnabled = false
            resetWebSearchAfterNextTurn = false
        }

        saveNow()
        if state == .complete && preferences.backgroundNotificationsEnabled && UIApplication.shared.applicationState != .active {
            postBackgroundCompletionNotification(title: convoTitle, preview: finalAnswer)
        }
        endBackgroundExecution()
    }

    private func beginBackgroundExecution() {
        endBackgroundExecution()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "WUMIND.StreamGeneration") { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleBackgroundTimeExpiring()
            }
        }
    }

    private func handleBackgroundTimeExpiring() {
        // Persist whatever has been generated so far before iOS suspends the process.
        saveNow()
        endBackgroundExecution()
    }

    func endBackgroundExecution() {
        guard backgroundTaskID != .invalid else { return }
        let taskID = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(taskID)
    }

    private func postBackgroundCompletionNotification(title: String, preview: String) {
        let cleanPreview = preview
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = cleanPreview.isEmpty
            ? "回复已生成，回到 Yong 查看。"
            : String(cleanPreview.prefix(64)) + (cleanPreview.count > 64 ? "…" : "")
        let notifTitle = "Yong · \(title)"
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = notifTitle
            content.body = bodyText
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "wumind.bg.done.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request)
        }
    }

    private func runSemanticCompaction(
        existingSummary: String?,
        turnsToCompact: [WuMindContextEngine.TurnSnapshot],
        channel: WuMindChannel,
        provider: WuMindProvider,
        modelID: String,
        apiKey: String?,
        ownBaseURL: String?
    ) async -> String {
        let instruction = WuMindContextEngine.compactionInstruction(
            existingSummary: existingSummary,
            turnsToCompact: turnsToCompact
        )
        let fallback = WuMindContextEngine.localCompact(
            existingSummary: existingSummary,
            turnsToCompact: turnsToCompact
        )

        do {
            if channel == .managed, hasGatewayURL {
                let userToken = try await ensureManagedAccount()
                var collected = ""
                for try await event in WuMindGatewayClient().streamChat(
                    gatewayURL: gatewayBaseURL,
                    userToken: userToken,
                    modelID: modelID,
                    messages: [.init(role: .user, text: instruction)],
                    systemPrompt: "你是高精度对话上下文压缩引擎，只输出压缩后的结构化记忆摘要。",
                    deepThinking: false
                ) {
                    if case .content(let delta) = event {
                        collected += delta
                    }
                }
                let clean = collected.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? fallback : clean
            }

            if let key = apiKey, !key.isEmpty {
                if provider == .deepSeek {
                    var collected = ""
                    for try await event in DeepSeekChatClient.streamEvents(
                        messages: [.init(role: .user, content: instruction)],
                        apiKey: key,
                        model: .flash,
                        thinking: .normal,
                        systemPrompt: "你是高精度对话上下文压缩引擎，只输出压缩后的结构化记忆摘要。",
                        extendedContext: true
                    ) {
                        if case .content(let delta) = event {
                            collected += delta
                        }
                    }
                    let clean = collected.trimmingCharacters(in: .whitespacesAndNewlines)
                    return clean.isEmpty ? fallback : clean
                } else if let mp = provider.multiProvider, !modelID.isEmpty {
                    let reply = try await MultiProviderAIClient().sendDetailed(
                        provider: mp,
                        model: AIProviderModel(id: modelID, displayName: modelID, supportsTextChat: true),
                        apiKey: key,
                        messages: [.init(role: .user, text: instruction)],
                        deepThinking: false,
                        baseURL: ownBaseURL,
                        systemPrompt: "你是高精度对话上下文压缩引擎，只输出压缩后的结构化记忆摘要。"
                    )
                    let clean = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    return clean.isEmpty ? fallback : clean
                }
            }
        } catch {
            // Fall through smoothly to deterministic local compaction so chat never blocks.
        }
        return fallback
    }

    private func prepareContextTurnsAndAutoCompact(
        conversationID: UUID,
        priorTurns: [WuMindTurn],
        outgoingPrompt: String,
        channel: WuMindChannel,
        provider: WuMindProvider,
        modelID: String,
        apiKey: String?,
        ownBaseURL: String?
    ) async -> (verbatimTurns: [WuMindContextEngine.TurnSnapshot], maxBytes: Int) {
        let completeSnapshots = priorTurns
            .filter { $0.state == .complete && !$0.answer.isEmpty }
            .map { WuMindContextEngine.TurnSnapshot(question: $0.question, answer: $0.answer) }
        let convo = conversations.first(where: { $0.id == conversationID })
        let windowTokens = WuMindContextEngine.supportedWindowTokens(
            provider: provider.rawValue,
            modelID: modelID,
            preferredCap: maxContextTokens
        )
        let plan = WuMindContextEngine.planContext(
            turns: completeSnapshots,
            existingSummary: convo?.compactedSummary,
            compactedTurnCount: convo?.safeCompactedTurnCount ?? 0,
            pendingPrompt: outgoingPrompt,
            systemPrompt: composedSystemPrompt(conversationID: conversationID),
            maxWindowTokens: windowTokens,
            autoCompactRatio: preferences.autoCompactRatio
        )
        let maxBytes = min(windowTokens * 3, 3_600_000)

        if autoCompactContext && plan.needsCompaction && !plan.turnsToCompact.isEmpty {
            compactingContext = true
            let summary = await runSemanticCompaction(
                existingSummary: convo?.compactedSummary,
                turnsToCompact: plan.turnsToCompact,
                channel: channel,
                provider: provider,
                modelID: modelID,
                apiKey: apiKey,
                ownBaseURL: ownBaseURL
            )
            updateCompaction(
                conversationID: conversationID,
                summary: summary,
                compactedTurnCount: plan.newCompactedTurnCount
            )
            compactingContext = false
            return (plan.verbatimTurns, maxBytes)
        }
        return (plan.verbatimTurns, maxBytes)
    }

    private static func buildMultiProviderContext(
        verbatimTurns: [WuMindContextEngine.TurnSnapshot],
        prompt: String,
        images: [AIProviderMessage.ImageAttachment] = [],
        maxBytes: Int
    ) -> [AIProviderMessage] {
        var remaining = max(0, maxBytes - prompt.utf8.count)
        var reversedPairs: [AIProviderMessage] = []
        for turn in verbatimTurns.lazy.reversed().prefix(118) {
            let cost = turn.question.utf8.count + turn.answer.utf8.count
            guard cost <= remaining else { break }
            remaining -= cost
            reversedPairs.append(.init(role: .assistant, text: turn.answer))
            reversedPairs.append(.init(role: .user, text: turn.question))
        }
        return Array(reversedPairs.reversed()) + [.init(role: .user, text: prompt, images: images)]
    }

}

/// Never publish scroll offsets to the chat view or write defaults on every frame.
@MainActor
final class WuMindReadingHistory {
    static let shared = WuMindReadingHistory()
    private var pending: Task<Void, Never>?
    private var key: String?
    private var loadedOwner: String?
    private var positions = WuMindReadingPositions()

    private func load(_ owner: String) {
        guard owner != loadedOwner else { return }
        loadedOwner = owner
        let next = "wumind.readAnchor.v1." + SHA256.hash(data: Data(owner.utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard next != key else { return }
        flush()
        key = next
        positions = UserDefaults.standard.data(forKey: next).flatMap {
            try? JSONDecoder().decode(WuMindReadingPositions.self, from: $0)
        } ?? WuMindReadingPositions()
    }

    func anchor(owner: String, conversation: UUID) -> UUID? {
        load(owner)
        return positions.anchor(for: conversation)
    }

    func record(_ turn: UUID?, owner: String, conversation: UUID) {
        load(owner)
        guard positions.anchor(for: conversation) != turn else { return }
        positions.record(turn, for: conversation)
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func clear(owner: String) {
        load(owner)
        pending?.cancel()
        pending = nil
        positions = WuMindReadingPositions()
        if let key { UserDefaults.standard.removeObject(forKey: key) }
    }

    func flush() {
        guard let key, let pending else { return }
        pending.cancel()
        self.pending = nil
        if let bytes = try? JSONEncoder().encode(positions) {
            UserDefaults.standard.set(bytes, forKey: key)
        }
    }
}
