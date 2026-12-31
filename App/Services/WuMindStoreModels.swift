import Combine
import Foundation
import SwiftUI
import UIKit
import UserNotifications

#if DEBUG
enum WuMindChatPageReview {
    static let enabled = ["-demo", "-wumind-chat-pages-qa"].allSatisfy(ProcessInfo.processInfo.arguments.contains)
}
#endif

/// Stores optional custom HTTPS API base URLs per third-party provider (e.g. OpenRouter, SiliconFlow,
/// One-API/New-API relays, or reverse proxies). Empty/nil always uses the official provider endpoint.
/// Never stores API keys (keys stay device-only in iOS Keychain).
enum AIProviderEndpoints {
    private static func storageKey(for provider: AIProvider) -> String {
        "wumind.customBaseURL.\(provider.rawValue)"
    }

    static func baseURL(for provider: AIProvider) -> String? {
        guard let raw = UserDefaults.standard.string(forKey: storageKey(for: provider)) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func setBaseURL(_ raw: String?, for provider: AIProvider) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: storageKey(for: provider))
        } else {
            UserDefaults.standard.set(trimmed, forKey: storageKey(for: provider))
        }
    }

    static func displayHost(for provider: AIProvider) -> String? {
        guard let raw = baseURL(for: provider), let url = URL(string: raw) else { return nil }
        return url.host
    }

    private static let aihubmixBaseURLKey = "wumind.customBaseURL.aihubmix"
    private static let imageOwnConnectionModeKey = "wumind.imageStudio.ownConnectionMode"

    static var aihubmixBaseURL: String? {
        guard let raw = UserDefaults.standard.string(forKey: aihubmixBaseURLKey) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func setAIHubMixBaseURL(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: aihubmixBaseURLKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: aihubmixBaseURLKey)
        }
    }

    static var imageStudioOwnConnectionPreference: AIImageOwnConnectionPreference {
        get {
            if let raw = UserDefaults.standard.string(forKey: imageOwnConnectionModeKey),
               let saved = AIImageOwnConnectionPreference(rawValue: raw), saved != .auto {
                return saved
            }
            // Preserve the effective route of older automatic settings across credential changes.
            let selected: AIImageOwnConnectionPreference = resolvedAIHubMixConnection()?.isSafeAggregatorHost == true
                ? .aihubmix : .directVendor
            UserDefaults.standard.set(selected.rawValue, forKey: imageOwnConnectionModeKey)
            return selected
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: imageOwnConnectionModeKey)
        }
    }

    /// Resolves active AIHubMix connection (dedicated slot first; reuses GPT `.openAI` slot ONLY if its Base URL is verified AIHubMix/Inferera).
    static func resolvedAIHubMixConnection() -> AIImageAIHubMixConnection? {
        AIImageAIHubMixConnection.resolve(
            dedicatedKey: Keychain.aihubmixAPIKey,
            dedicatedBaseURL: aihubmixBaseURL,
            openAIKey: Keychain.providerChatAPIKey(.openAI),
            openAIBaseURL: baseURL(for: .openAI)
        )
    }

    /// Single authoritative credential & catalog snapshot shared by Model Center and Image Studio.
    @MainActor
    static func currentImageCredentialSnapshot(
        store: WuMindStore,
        isCatalogSyncing: Bool = false
    ) -> AIImageCredentialSnapshot {
        let directKeys = Set(AIProvider.allCases.filter { Keychain.providerChatAPIKey($0) != nil })
        var directURLs: [AIProvider: String] = [:]
        for p in AIProvider.allCases {
            if let u = baseURL(for: p) {
                directURLs[p] = u
            }
        }
        let loggedIn = store.isRegisteredWuMindUser
            || (store.managedSessionToken?.isEmpty == false)
            || !store.managedAccountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return AIImageCredentialSnapshot(
            useManagedGateway: store.channel == .managed,
            isGatewayConfigured: store.hasGatewayURL,
            isGatewayLoggedIn: loggedIn,
            isGatewayCatalogSyncing: isCatalogSyncing,
            enabledManagedImageModels: store.enabledManagedImageModels,
            ownPreference: imageStudioOwnConnectionPreference,
            aihubmixConnection: resolvedAIHubMixConnection(),
            directProviderKeys: directKeys,
            directProviderBaseURLs: directURLs
        )
    }
}

/// Unified provider enum for the WUMIND multi-model AI workspace.
enum WuMindProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepSeek
    case openAI
    case gemini
    case claude
    case grok

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI / GPT"
        case .gemini: return "Google Gemini"
        case .claude: return "Anthropic Claude"
        case .grok: return "xAI Grok"
        }
    }

    var shortName: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .openAI: return "GPT"
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        case .grok: return "Grok"
        }
    }

    var subtitle: String {
        switch self {
        case .deepSeek: return "V4 Pro 旗舰 · Flash 极速 · 深度思考"
        case .openAI: return "GPT-5 / GPT-4 / o3 / o4 系列"
        case .gemini: return "Gemini 2.5 Pro / Flash 多模态推理"
        case .claude: return "Claude Sonnet / Opus 深度写作与编程"
        case .grok: return "xAI Grok 实时推理与对话"
        }
    }

    var iconName: String {
        switch self {
        case .deepSeek: return "sparkles"
        case .openAI: return "circle.hexagongrid.fill"
        case .gemini: return "diamond.fill"
        case .claude: return "sun.max.fill"
        case .grok: return "bolt.fill"
        }
    }

    var brandColor: Color {
        switch self {
        case .deepSeek: return Color(red: 0.30, green: 0.45, blue: 1.00)
        case .openAI: return Color(red: 0.08, green: 0.68, blue: 0.52)
        case .gemini: return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .claude: return Color(red: 0.85, green: 0.48, blue: 0.28)
        case .grok: return Color(red: 0.58, green: 0.44, blue: 0.94)
        }
    }

    var multiProvider: AIProvider? {
        switch self {
        case .deepSeek: return nil
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .claude: return .claude
        case .grok: return .grok
        }
    }

    static func from(_ provider: AIProvider) -> WuMindProvider? {
        switch provider {
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .claude: return .claude
        case .grok: return .grok
        }
    }

    var currentConnectionID: String? {
        guard let p = multiProvider else { return "deepSeek" }
        return try? p.personalConnectionID(baseURL: AIProviderEndpoints.baseURL(for: p))
    }

    var supportsDeepThinkingToggle: Bool {
        switch self {
        case .deepSeek, .openAI, .gemini, .claude, .grok: return true
        }
    }

    func apiKey() -> String? {
        switch self {
        case .deepSeek:
            let key = Keychain.get(.deepSeekPlanAPIKey)
            return (key?.isEmpty == false) ? key : nil
        case .openAI, .gemini, .claude, .grok:
            guard let p = multiProvider else { return nil }
            let key = Keychain.providerChatAPIKey(p)
            return (key?.isEmpty == false) ? key : nil
        }
    }

    var hasKey: Bool { apiKey() != nil }
}

struct WuMindModelOption: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let provider: WuMindProvider
    let supportsTextChat: Bool

    var capability: AIProviderModel.Capability {
        AIProviderModel.classify(id: id, supportsTextChat: supportsTextChat)
    }

    static func defaultChat(for provider: WuMindProvider) -> WuMindModelOption {
        guard let p = provider.multiProvider else { return deepSeekDefaults[0] }
        let service = p == .openAI ? AICompatibleChatService.matching(AIProviderEndpoints.baseURL(for: p)) : nil
        let preset = service?.model ?? p.defaultChatModel
        return WuMindModelOption(id: preset.id, displayName: preset.displayName,
                                 provider: provider, supportsTextChat: preset.supportsTextChat)
    }

    static let deepSeekDefaults: [WuMindModelOption] = [
        WuMindModelOption(id: DeepSeekChatClient.Model.pro.rawValue,
                          displayName: "DeepSeek V4 Pro",
                          provider: .deepSeek,
                          supportsTextChat: true),
        WuMindModelOption(id: DeepSeekChatClient.Model.flash.rawValue,
                          displayName: "DeepSeek Flash",
                          provider: .deepSeek,
                          supportsTextChat: true),
    ]
}

struct WuMindTurn: Codable, Identifiable, Equatable, Sendable {
    enum State: Codable, Equatable, Sendable {
        case generating
        case complete
        case stopped
        case failed(String)

        private enum CodingKeys: String, CodingKey { case kind, message }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try container.decode(String.self, forKey: .kind)
            switch kind {
            case "complete": self = .complete
            case "stopped", "generating": self = .stopped
            case "failed":
                let msg = (try? container.decode(String.self, forKey: .message)) ?? "生成未完成"
                self = .failed(msg)
            default: self = .stopped
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .generating: try container.encode("generating", forKey: .kind)
            case .complete: try container.encode("complete", forKey: .kind)
            case .stopped: try container.encode("stopped", forKey: .kind)
            case .failed(let msg):
                try container.encode("failed", forKey: .kind)
                try container.encode(msg, forKey: .message)
            }
        }
    }

    let id: UUID
    var question: String
    var reasoning: String
    var reasoningSeconds: Double?
    var answer: String
    var modelLabel: String
    var provider: WuMindProvider
    var isDeepThinking: Bool
    var state: State
    var createdAt: Date
    var promptTokens: Int?
    var completionTokens: Int?
    var reasoningTokens: Int?
    var costYuan: Double?
    var attachmentNames: [String]?
    var agentSteps: [WuMindAgentStep]?
    var actualChannelLabel: String?
    var failureStage: String?
    var comparisons: [WuMindComparisonResult]?
    var firstTokenMs: Int?
    var totalLatencyMs: Int?
    var taskChainID: String?
    var modelCapabilityBadge: String?
    var webCitations: [WuMindWebCitation]?
    var agentCitations: [WuMindAgentCitation]?
    var toolFailureNotices: [WuMindToolFailureNotice]?
    var assistantIntroLead: String?
    var clientRequestID: String?
    var callTrace: WuMindCallTraceRecord?
    var chatBuildWorkID: String? = nil
    var branches: [WuMindTurnBranchSnapshot]? = nil
    var activeBranchIndex: Int? = nil

    init(id: UUID = UUID(),
         question: String,
         reasoning: String = "",
         reasoningSeconds: Double? = nil,
         answer: String = "",
         modelLabel: String,
         provider: WuMindProvider,
         isDeepThinking: Bool,
         state: State = .generating,
         createdAt: Date = Date(),
         promptTokens: Int? = nil,
         completionTokens: Int? = nil,
         reasoningTokens: Int? = nil,
         costYuan: Double? = nil,
         attachmentNames: [String]? = nil,
         agentSteps: [WuMindAgentStep]? = nil,
         actualChannelLabel: String? = nil,
         failureStage: String? = nil,
         comparisons: [WuMindComparisonResult]? = nil,
         firstTokenMs: Int? = nil,
         totalLatencyMs: Int? = nil,
         taskChainID: String? = nil,
         modelCapabilityBadge: String? = nil,
         webCitations: [WuMindWebCitation]? = nil,
         agentCitations: [WuMindAgentCitation]? = nil,
         toolFailureNotices: [WuMindToolFailureNotice]? = nil,
         assistantIntroLead: String? = nil,
         clientRequestID: String? = nil,
         callTrace: WuMindCallTraceRecord? = nil,
         branches: [WuMindTurnBranchSnapshot]? = nil,
         activeBranchIndex: Int? = nil) {
        self.id = id
        self.question = question
        self.reasoning = reasoning
        self.reasoningSeconds = reasoningSeconds
        self.answer = answer
        self.modelLabel = modelLabel
        self.provider = provider
        self.isDeepThinking = isDeepThinking
        self.state = state
        self.createdAt = createdAt
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.reasoningTokens = reasoningTokens
        self.costYuan = costYuan
        self.attachmentNames = attachmentNames
        self.agentSteps = agentSteps
        self.actualChannelLabel = actualChannelLabel
        self.failureStage = failureStage
        self.comparisons = comparisons
        self.firstTokenMs = firstTokenMs
        self.totalLatencyMs = totalLatencyMs
        self.taskChainID = taskChainID
        self.modelCapabilityBadge = modelCapabilityBadge
        self.webCitations = webCitations
        self.agentCitations = agentCitations
        self.toolFailureNotices = toolFailureNotices
        self.assistantIntroLead = assistantIntroLead
        self.clientRequestID = clientRequestID
        self.callTrace = callTrace
        self.branches = branches
        self.activeBranchIndex = activeBranchIndex
    }
}

/// Dual-channel execution mode in WUMIND:
/// - `ownAPI`: User supplies their own API keys (zero markup, direct to provider or custom relay).
/// - `managed`: User connects via WUMIND's Managed Billing Gateway (real-time token metering & recharge).
enum WuMindChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case ownAPI
    case managed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ownAPI: return "自带 API"
        case .managed: return "Yong 内置"
        }
    }

    var badgeText: String {
        switch self {
        case .ownAPI: return "自配密钥 · 直连厂商"
        case .managed: return "免配 Key · 充值按量实时计费"
        }
    }
}

struct WuMindAttachment: Identifiable, Equatable, Sendable {
    let id: UUID
    let document: WuMindAttachmentParser.ExtractedDocument

    init(id: UUID = UUID(), document: WuMindAttachmentParser.ExtractedDocument) {
        self.id = id
        self.document = document
    }

    var iconName: String {
        switch document.kind {
        case .pdf: return "doc.richtext.fill"
        case .word: return "doc.text.fill"
        case .excel: return "tablecells.fill"
        case .code: return "curlybraces"
        case .text: return "doc.plaintext.fill"
        case .image: return "photo.fill"
        }
    }

    var tintColor: Color {
        switch document.kind {
        case .pdf: return .red
        case .word: return .blue
        case .excel: return .green
        case .code: return .orange
        case .text: return .secondary
        case .image: return .purple
        }
    }
}

struct WuMindConversation: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var provider: WuMindProvider
    var modelID: String
    var modelDisplayName: String
    var deepThinking: Bool
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date
    var turns: [WuMindTurn]
    var compactedSummary: String?
    var compactedTurnCount: Int?
    var projectID: UUID?
    var sharedMaterials: [WuMindThreadMaterial]?
    var isArchived: Bool
    var archivedAt: Date?
    var archiveStateUpdatedAt: Date?

    var safeCompactedTurnCount: Int {
        min(max(0, compactedTurnCount ?? 0), turns.count)
    }

    init(id: UUID = UUID(),
         title: String = "新对话",
         provider: WuMindProvider = .deepSeek,
         modelID: String = DeepSeekChatClient.Model.pro.rawValue,
         modelDisplayName: String = "DeepSeek V4 Pro",
         deepThinking: Bool = false,
         isPinned: Bool = false,
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         turns: [WuMindTurn] = [],
         compactedSummary: String? = nil,
         compactedTurnCount: Int? = nil,
         projectID: UUID? = nil,
         sharedMaterials: [WuMindThreadMaterial]? = nil,
         isArchived: Bool = false,
         archivedAt: Date? = nil,
         archiveStateUpdatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.provider = provider
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.deepThinking = deepThinking
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turns = turns
        self.compactedSummary = compactedSummary
        self.compactedTurnCount = compactedTurnCount
        self.projectID = projectID
        self.sharedMaterials = sharedMaterials
        self.isArchived = isArchived
        self.archivedAt = archivedAt
        self.archiveStateUpdatedAt = archiveStateUpdatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, provider, modelID, modelDisplayName, deepThinking, isPinned
        case createdAt, updatedAt, turns, compactedSummary, compactedTurnCount
        case projectID, sharedMaterials, isArchived, archivedAt, archiveStateUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        provider = try c.decode(WuMindProvider.self, forKey: .provider)
        modelID = try c.decode(String.self, forKey: .modelID)
        modelDisplayName = try c.decode(String.self, forKey: .modelDisplayName)
        deepThinking = try c.decode(Bool.self, forKey: .deepThinking)
        isPinned = try c.decode(Bool.self, forKey: .isPinned)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        turns = try c.decode([WuMindTurn].self, forKey: .turns)
        compactedSummary = try c.decodeIfPresent(String.self, forKey: .compactedSummary)
        compactedTurnCount = try c.decodeIfPresent(Int.self, forKey: .compactedTurnCount)
        projectID = try c.decodeIfPresent(UUID.self, forKey: .projectID)
        sharedMaterials = try c.decodeIfPresent([WuMindThreadMaterial].self, forKey: .sharedMaterials)
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
        archiveStateUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .archiveStateUpdatedAt)
    }

    static func autoTitle(from prompt: String) -> String {
        let singleLine = prompt
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "新对话" }
        if singleLine.count <= 24 { return singleLine }
        return String(singleLine.prefix(24)) + "…"
    }
}

/// Reusable AI Skill (role/system prompt preset) for WUMIND — supports both built-in flagship skills
/// and user-created custom skills persisted locally.
struct WuMindSkill: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    var name: String
    var icon: String
    var summary: String
    var prompt: String
    var isBuiltIn: Bool

    static let builtIn: [WuMindSkill] = [
        WuMindSkill(
            id: "builtin.deep_research",
            name: "全网深度调研（Deep Research）",
            icon: "magnifyingglass.circle.fill",
            summary: "自主拆解问题 → 联网搜索多源交叉验证 → 输出带引用链接的研究报告",
            prompt: "你是旗舰级 Deep Research 深度调研智能体。面对复杂问题时：1) 先拆解 2–3 个关键检索维度；2) 主动调用 web_search 检索权威最新资料，并对核心来源调用 web_fetch 核实细节；3) 交叉比对不同信源并剔除矛盾；4) 输出结构化深度研报（核心结论、分维度证据与对比表、可点击原始参考来源链接）。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.architect",
            name: "全栈编程与排错",
            icon: "chevron.left.forwardslash.chevron.right",
            summary: "Swift / Python / 架构评审与精准修复",
            prompt: "你是一位资深全栈与移动端架构师。回答问题先给核心结论，再给可直接运行的完整代码与边界条件检查；如果上下文附带了 GitHub 仓库、附件源码或报错日志，严格基于真实文件名与内容分析，不要凭空编造不存在的 API。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.docs",
            name: "文档与表格精读",
            icon: "doc.text.magnifyingglass",
            summary: "精读上传的 PDF / Word / Excel / 截图并提炼结论",
            prompt: "你是顶尖文档与数据审阅专家。请严格依据用户上传的 PDF、Word、Excel 表格或图片 OCR 内容作答：先用 3 条核心要点总结全貌，再按章节/表格指标精准提取关键数据、风险条款与待办事项；任何原文件未提及的信息须明确注明「未在附件中出现」。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.github",
            name: "GitHub 仓库架构师",
            icon: "hammer.fill",
            summary: "结合已连接 GitHub 仓库做代码审查与方案拆解",
            prompt: "你是 GitHub 工程审阅与代码架构专家。请结合已附加的 GitHub 仓库结构、README、提交记录和源码文件，输出清晰的模块关系、潜在缺陷定位以及最小侵入式的可执行改造步骤。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.contract",
            name: "标书与合同风控",
            icon: "checkmark.shield.fill",
            summary: "逐条排查招标书/合同陷阱、废标项与商务风险",
            prompt: "你是资深招投标与法务合规审阅专家。请对用户粘贴或上传的标书/合同文本进行逐项风险排查，按「致命废标/违约项」「商务与工期风险」「技术响应缺口」「逐条修改建议」四部分清晰输出。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.duty",
            name: "值班保障与公文",
            icon: "doc.richtext",
            summary: "运行保障总结、交班复盘、正式汇报润色",
            prompt: "你是一位熟悉卫星测控与值班运行保障的资深文字与汇报专家。输出结构清晰、用语克制专业、重点突出（现状 / 风险 / 处置 / 下一步计划），不夸大不杜撰未提供的数据。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.research",
            name: "深度研报与决策",
            icon: "chart.xyaxis.line",
            summary: "第一性原理拆解、多方案量化对比",
            prompt: "你是顶级战略与技术分析师。请使用第一性原理剖析问题，列出清晰假设、正反权衡矩阵、关键风险点与分阶段可执行行动清单。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.translate",
            name: "中英专业精翻",
            icon: "globe",
            summary: "技术文档、标书与学术论文地道双语互译",
            prompt: "你是专业双语技术翻译与润色专家。中文输入译为地道专业英文，英文输入译为流畅准确中文；保留专有名词与代码块原貌，必要时附简要术语说明。",
            isBuiltIn: true
        ),
        WuMindSkill(
            id: "builtin.concise",
            name: "极速精简直答",
            icon: "bolt.fill",
            summary: "去废话、直奔答案与关键步骤",
            prompt: "请用最简洁、直接、高信息密度的方式回答问题：先给 1 句话直接结论，再用不超过 5 条要点列出关键步骤，不写客套话。",
            isBuiltIn: true
        ),
    ]
}

/// Isolated high-frequency streaming buffer observed ONLY by the single currently-streaming turn view.
/// Prevents per-token SSE updates from invalidating the entire `WuMindStore` and `WuMindWorkspaceView` tree.
@MainActor
final class WuMindStreamBuffer: ObservableObject {
    enum InlineStatusKind: String, Equatable, Sendable {
        case searching
        case reading
        case agent
        case warning
    }

    var reasoning: String = ""
    var answer = WuMindStreamingAnswer()
    var reasoningSeconds: Double? = nil
    var agentSteps: [WuMindAgentStep] = []
    var activeAgentPhase: String? = nil
    var inlineStatusKind: InlineStatusKind? = nil
    var inlineStatusText: String? = nil
    var inlineIntroLead: String? = nil
    var liveWebCitations: [WuMindWebCitation] = []
    var liveAgentCitations: [WuMindAgentCitation] = []
    var liveToolFailures: [WuMindToolFailureNotice] = []
    var liveElapsedSeconds: Int = 0
    let answerLayoutChanges = PassthroughSubject<Void, Never>()
    @Published var tick: UInt64 = 0

    func reset() {
        reasoning = ""
        answer = WuMindStreamingAnswer()
        reasoningSeconds = nil
        agentSteps = []
        activeAgentPhase = nil
        inlineStatusKind = nil
        inlineStatusText = nil
        inlineIntroLead = nil
        liveWebCitations = []
        liveAgentCitations = []
        liveToolFailures = []
        liveElapsedSeconds = 0
        tick &+= 1
    }
}

/// Honest, non-secret per-provider connection verification state (never stores API keys).
/// Strictly separates "catalog readable (/v1/models succeeded)" from "real chat inference succeeded".
struct WuMindProviderVerification: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case saved            // Key saved locally, not yet probed (amber)
        case catalogReadable  // Listing /v1/models succeeded, individual models not yet smoke-tested (blue)
        case verified         // Real inference or live model smoke test succeeded (green)
        case failed           // Live probe or chat failed with host + sanitized code (red)
    }

    var status: Status
    var host: String
    var summary: String
    var updatedAt: Date

    var badgeText: String {
        switch status {
        case .saved: return "已保存"
        case .catalogReadable: return "目录可读"
        case .verified: return "已试跑可用"
        case .failed: return "验证失败"
        }
    }

    var dotColor: Color {
        switch status {
        case .saved: return .orange
        case .catalogReadable: return .blue
        case .verified: return .green
        case .failed: return .red
        }
    }
}

/// Per-model real inference smoke-test / runtime status (keyed by provider + modelID).
struct WuMindModelSmokeRecord: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case passed
        case failed
    }

    var status: Status
    var host: String
    var endpointPath: String?
    var httpStatus: Int?
    var errorCode: String?
    var detail: String
    var latencyMs: Int?
    var testedAt: Date

    var badgeText: String {
        switch status {
        case .passed:
            if let latencyMs {
                return "已试跑 · \(latencyMs)ms"
            }
            return "已试跑可用"
        case .failed:
            if let httpStatus {
                return "不可用 HTTP \(httpStatus)"
            }
            return "调用失败"
        }
    }

    var dotColor: Color {
        status == .passed ? .green : .red
    }
}

struct WuMindDiskSnapshot: Codable, Sendable {
    var conversations: [WuMindConversation]
    var cachedModels: [String: [WuMindModelOption]]
    var lastProvider: WuMindProvider
    var lastModelID: String
    var lastModelName: String
    var lastOwnConnectionID: String?
    var lastDeepThinking: Bool
    var consentedProviders: [String]
    var customSkills: [WuMindSkill]?
    var activeSkillID: String?
    var channel: WuMindChannel?
    var gatewayBaseURL: String?
    var managedAccountID: String?
    var managedExternalProfileID: String?
    var managedBalanceYuan: Double?
    var managedSelectedModelID: String?
    var managedConfig: WuMindCommercialConfig?
    var maxContextTokens: Int?
    var autoCompactContext: Bool?
    var projects: [WuMindProject]?
    var activeProjectID: UUID?
    var installedConnectorIDs: [String]?
    var connectorEndpoints: [String: String]?
    var scheduledTasks: [WuMindScheduledTask]?
    var memories: [WuMindMemoryItem]?
    var preferences: WuMindPreferences?
    var agentModeEnabled: Bool?
    var providerVerifications: [String: WuMindProviderVerification]?
    var modelSmokeRecords: [String: WuMindModelSmokeRecord]?
    var registeredDisplayName: String?
    var registeredRole: String?
    var managedCatalogModels: [WuMindCatalogModel]?
}

struct WuMindAccountPrivateSnapshot: Codable, Sendable {
    /// Legacy inline history. Empty once the account has migrated to per-thread files.
    var conversations: [WuMindConversation]
    var projects: [WuMindProject]
    var activeProjectID: UUID?
    var memories: [WuMindMemoryItem]
    var scheduledTasks: [WuMindScheduledTask]
    var customSkills: [WuMindSkill]
    var activeSkillID: String?
    /// Present when conversations live in `threads/<id>.json` (see `WuMindThreadPartitionStore`).
    var threadIndex: WuMindThreadIndex? = nil
}

