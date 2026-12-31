import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Multi-provider AI video generation client:
/// - AIHubMix unified `/v1/videos` & `/ai/v1/videos` (Wan 2.6/3.0, Veo 3.1, Kling v3 Omni, Doubao Seedance, Sora 2)
/// - Google Gemini Official Interactions API (`POST /v1beta/interactions` for `gemini-omni-1.2-flash`) + legacy Veo `:predictLongRunning`
/// - OpenAI Sora 2 (`/v1/videos`) & xAI Grok Imagine Video (`/v1/videos/generations`)
///
/// Enforces HTTPS host pinning (official or validated custom HTTPS relay), per-model duration/aspect validation
/// (zero silent model swaps), structured upstream error diagnostics (never text-chat errors),
/// and validates ISO BMFF MP4 headers (`ftyp`) before handing media data to AVPlayer.
public struct AIVideoTool: Sendable {
    public enum ProtocolKind: String, Sendable, Hashable {
        case openAIVideos
        case aihubmixKling
        case aihubmixSeedance
        case geminiInteractions
        case geminiVeoLegacy
        case grokVideos

        public static func inferred(modelID: String, provider: AIProvider) -> ProtocolKind {
            let lower = modelID.lowercased()
            if lower.hasPrefix("kling-") {
                return .aihubmixKling
            }
            if lower.contains("seedance") {
                return .aihubmixSeedance
            }
            if lower.hasPrefix("gemini-omni-") {
                return .geminiInteractions
            }
            if lower.hasPrefix("veo-") {
                return provider == .gemini ? .geminiVeoLegacy : .openAIVideos
            }
            if provider == .grok || lower.contains("grok-imagine-video") {
                return provider == .grok ? .grokVideos : .openAIVideos
            }
            if provider == .gemini {
                return .geminiInteractions
            }
            return .openAIVideos
        }
    }

    public struct Model: Identifiable, Sendable, Hashable {
        public let id: String
        public let displayName: String
        public let provider: AIProvider
        public let subtitle: String
        public let supportedDurations: [Int]
        public let supportedAspectRatios: [AspectRatio]
        public let defaultDuration: Int
        public let requiresOpenAIRelay: Bool
        public let protocolKind: ProtocolKind
        public var videoChoiceID: String { provider.rawValue + (requiresOpenAIRelay ? "|relay|" : "|direct|") + id }

        public init(
            id: String,
            displayName: String,
            provider: AIProvider,
            subtitle: String,
            supportedDurations: [Int] = [4, 8, 12],
            supportedAspectRatios: [AspectRatio] = [.landscape16x9, .portrait9x16],
            defaultDuration: Int? = nil,
            requiresOpenAIRelay: Bool = false,
            protocolKind: ProtocolKind? = nil
        ) {
            self.id = id
            self.displayName = displayName
            self.provider = provider
            self.subtitle = subtitle
            let cleanDurations = supportedDurations.isEmpty ? [4, 8] : supportedDurations
            self.supportedDurations = cleanDurations
            self.supportedAspectRatios = supportedAspectRatios.isEmpty ? [.landscape16x9, .portrait9x16] : supportedAspectRatios
            self.defaultDuration = defaultDuration ?? cleanDurations[0]
            self.requiresOpenAIRelay = requiresOpenAIRelay
            self.protocolKind = protocolKind ?? ProtocolKind.inferred(modelID: id, provider: provider)
        }

        public func openAISize(for aspectRatio: AspectRatio, resolution: Resolution) -> String {
            let lower = id.lowercased()
            if lower.contains("sora-2-pro") {
                if resolution == .fhd1080 {
                    switch aspectRatio {
                    case .landscape16x9: return "1792x1024"
                    case .portrait9x16: return "1024x1792"
                    case .square1x1: return "1280x720"
                    }
                }
                return aspectRatio.openAISize
            }
            if lower.hasPrefix("sora-") {
                return aspectRatio.openAISize
            }
            if resolution == .sd480 {
                switch aspectRatio {
                case .landscape16x9: return "854x480"
                case .portrait9x16: return "480x854"
                case .square1x1: return "480x480"
                }
            }
            if resolution == .fhd1080 {
                switch aspectRatio {
                case .landscape16x9: return "1920x1080"
                case .portrait9x16: return "1080x1920"
                case .square1x1: return "1440x1440"
                }
            }
            switch aspectRatio {
            case .landscape16x9: return "1280x720"
            case .portrait9x16: return "720x1280"
            case .square1x1: return lower.hasPrefix("wan") ? "960x960" : "720x720"
            }
        }
    }

    public enum AspectRatio: String, CaseIterable, Identifiable, Sendable, Hashable {
        case landscape16x9 = "16:9"
        case portrait9x16 = "9:16"
        case square1x1 = "1:1"

        public var id: String { rawValue }
        public var displayLabel: String { rawValue }

        internal var openAISize: String {
            switch self {
            case .landscape16x9: return "1280x720"
            case .portrait9x16: return "720x1280"
            case .square1x1: return "720x720"
            }
        }
    }

    public enum Resolution: String, CaseIterable, Identifiable, Sendable, Hashable {
        case sd480 = "480p"
        case hd720 = "720p"
        case fhd1080 = "1080p"

        public var id: String { rawValue }
        public var displayLabel: String {
            switch self {
            case .sd480: return "480p 省钱"
            case .hd720: return "720p 高清"
            case .fhd1080: return "1080p 超清"
            }
        }
    }

    public struct Options: Equatable, Sendable {
        public var aspectRatio: AspectRatio
        public var durationSeconds: Int
        public var resolution: Resolution
        public var customBaseURL: String?

        public init(
            aspectRatio: AspectRatio = .landscape16x9,
            durationSeconds: Int = 4,
            resolution: Resolution = .hd720,
            customBaseURL: String? = nil
        ) {
            self.aspectRatio = aspectRatio
            self.durationSeconds = max(3, min(15, durationSeconds))
            self.resolution = resolution
            self.customBaseURL = customBaseURL
        }
    }

    public struct ProgressUpdate: Equatable, Sendable {
        public let stage: String
        public let percent: Int?
        public let elapsedSeconds: Double
        public let jobID: String?
        public let downloading: Bool
        public let unifiedVideoAPI: Bool?

        public init(stage: String, percent: Int?, elapsedSeconds: Double, jobID: String? = nil,
                    downloading: Bool = false, unifiedVideoAPI: Bool? = nil) {
            self.stage = stage
            self.percent = percent
            self.elapsedSeconds = elapsedSeconds
            self.jobID = jobID
            self.downloading = downloading
            self.unifiedVideoAPI = unifiedVideoAPI
        }
    }

    public static let models: [Model] = [
        .init(
            id: "wan2.6-t2v",
            displayName: "通义万相 Wan 2.6（中转）",
            provider: .openAI,
            subtitle: "AIHubMix 官方主推 · 中文提示词优化 · 原生配音（5/8/10 秒 · 720p/1080p）",
            supportedDurations: [5, 8, 10],
            supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
            defaultDuration: 5,
            requiresOpenAIRelay: true,
            protocolKind: .openAIVideos
        ),
        .init(
            id: "veo-3.1-fast-generate-preview",
            displayName: "Google Veo 3.1 Fast（中转）",
            provider: .openAI,
            subtitle: "极速高帧率直出 · 原生音效（通过 AIHubMix 统一接口调用 · 4/6/8 秒）",
            supportedDurations: [4, 6, 8],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 8,
            requiresOpenAIRelay: true,
            protocolKind: .openAIVideos
        ),
        .init(
            id: "veo-3.1-generate-preview",
            displayName: "Google Veo 3.1（中转）",
            provider: .openAI,
            subtitle: "电影光影与原生音频同步（通过 AIHubMix 统一接口调用 · 4/6/8 秒）",
            supportedDurations: [4, 6, 8],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 8,
            requiresOpenAIRelay: true,
            protocolKind: .openAIVideos
        ),
        .init(
            id: "kling-v3-omni",
            displayName: "可灵 Kling v3 Omni（中转）",
            provider: .openAI,
            subtitle: "原生音频 · 中文运镜细腻（通过 AIHubMix 可灵协议 · 5/10 秒）",
            supportedDurations: [5, 10],
            supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
            defaultDuration: 5,
            requiresOpenAIRelay: true,
            protocolKind: .aihubmixKling
        ),
        .init(
            id: "doubao-seedance-2-0-fast-260128",
            displayName: "豆包 Seedance 2.0 Fast（中转）",
            provider: .openAI,
            subtitle: "高速电影质感短视频 · 默认原生有声（通过 AIHubMix 调用 · 4/5/8/10 秒）",
            supportedDurations: [4, 5, 8, 10],
            supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
            defaultDuration: 5,
            requiresOpenAIRelay: true,
            protocolKind: .aihubmixSeedance
        ),
        .init(
            id: "gemini-omni-1.2-flash",
            displayName: "Google Gemini Omni 1.2 Flash",
            provider: .gemini,
            subtitle: "Google Gemini API 官方现役视频模型（替代已下线的 Veo 3/3.1 Preview · 4/5/8/10/15 秒）",
            supportedDurations: [4, 5, 8, 10, 15],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 5,
            requiresOpenAIRelay: false,
            protocolKind: .geminiInteractions
        ),
        .init(
            id: "sora-2",
            displayName: "OpenAI Sora 2",
            provider: .openAI,
            subtitle: "仅中转目录标记支持时显示（4/8/12 秒）",
            supportedDurations: [4, 8, 12],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 4,
            requiresOpenAIRelay: false,
            protocolKind: .openAIVideos
        ),
        .init(
            id: "sora-2-pro",
            displayName: "OpenAI Sora 2 Pro",
            provider: .openAI,
            subtitle: "仅中转目录标记支持时显示（4/8/12 秒）",
            supportedDurations: [4, 8, 12],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 4,
            requiresOpenAIRelay: false,
            protocolKind: .openAIVideos
        ),
        .init(
            id: "grok-imagine-video",
            displayName: "Grok Imagine Video",
            provider: .grok,
            subtitle: "xAI 高速写实与电影感短视频（支持 4/5/8/10 秒）",
            supportedDurations: [4, 5, 8, 10],
            supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
            defaultDuration: 5,
            requiresOpenAIRelay: false,
            protocolKind: .grokVideos
        ),
    ]

    public static let maxPromptBytes = 4_000
    private static let metadataByteLimit = 2 * 1024 * 1024
    private static let interactionByteLimit = 32 * 1024 * 1024
    private static let videoByteLimit = 64 * 1024 * 1024

    private let transport: MultiProviderAIClient.Transport?
    private let pollIntervalNanoseconds: UInt64
    private let maxPollAttempts: Int

    public init() {
        self.transport = nil
        self.pollIntervalNanoseconds = 3_000_000_000
        self.maxPollAttempts = 90
    }

    public init(
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        maxPollAttempts: Int = 30,
        transport: @escaping MultiProviderAIClient.Transport
    ) {
        self.transport = transport
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.maxPollAttempts = maxPollAttempts
    }

    public static func availableBuiltInModels(openAIUsesRelay: Bool) -> [Model] {
        // Retired Sora is not a static, selectable endpoint. A third-party relay
        // may still return it through explicit model discovery.
        return models.filter { !isSora2($0.id) && (openAIUsesRelay || !$0.requiresOpenAIRelay) }
    }

    /// Catalog identity includes the billing route. A direct and a relay rendition of the
    /// same model must both remain selectable, with separate credential checks.
    public static func videoChoices(discovered: [Model]) -> [Model] {
        var seen = Set<String>()
        return (availableBuiltInModels(openAIUsesRelay: true) + discovered).filter {
            !$0.id.isEmpty && seen.insert($0.videoChoiceID).inserted
        }
    }

    public static func preferredModel(
        configuredProviders: Set<AIProvider>,
        lastSelectedID: String? = nil,
        openAIUsesRelay: Bool = false
    ) -> Model {
        let pool = availableBuiltInModels(openAIUsesRelay: openAIUsesRelay)
        if let lastSelectedID,
           let saved = pool.first(where: { $0.id == lastSelectedID }),
           configuredProviders.isEmpty || configuredProviders.contains(saved.provider) {
            return saved
        }
        if openAIUsesRelay && configuredProviders.contains(.openAI),
           let relayDefault = pool.first(where: { $0.id == "wan2.6-t2v" }) {
            return relayDefault
        }
        if let configured = pool.first(where: { configuredProviders.contains($0.provider) }) {
            return configured
        }
        return pool.first ?? models[0]
    }

    /// Validates options against the exact selected model schema before touching network (zero silent rewriting).
    public static func validate(options: Options, for model: Model) throws {
        if !model.supportedDurations.contains(options.durationSeconds) {
            let allowed = model.supportedDurations.map(String.init).joined(separator: " / ")
            throw AIVideoToolError.unsupportedParameters(
                "模型 \(model.displayName)（\(model.id)）不支持 \(options.durationSeconds) 秒时长，仅支持 \(allowed) 秒。"
            )
        }
        if !model.supportedAspectRatios.contains(options.aspectRatio) {
            let allowed = model.supportedAspectRatios.map(\.displayLabel).joined(separator: " / ")
            throw AIVideoToolError.unsupportedParameters(
                "模型 \(model.displayName)（\(model.id)）不支持 \(options.aspectRatio.displayLabel) 比例，仅支持 \(allowed)。"
            )
        }
    }

    /// Discovers currently available video models from the user's configured OpenAI/AIHubMix relay or Gemini account.
    public func discoverVideoModels(
        provider: AIProvider,
        apiKey: String,
        baseURL: String?
    ) async throws -> [Model] {
        let isRelay = AIProviderToolHTTP.isOpenAICompatibleRelay(baseURL)
        let url: URL
        if provider == .gemini && !isRelay {
            url = try provider.toolURL(
                path: "/v1beta/models",
                query: [URLQueryItem(name: "pageSize", value: "200")],
                baseURL: baseURL
            )
        } else {
            url = try provider.toolURL(path: "/v1/models", baseURL: baseURL)
        }
        let data = try await sendJSON(
            url: url,
            method: "GET",
            body: nil,
            provider: provider,
            apiKey: apiKey,
            baseURL: baseURL,
            forceBearer: isRelay
        )
        return Self.parseDiscoveredVideoModels(from: data, provider: provider, isRelay: isRelay)
    }

    public static func parseDiscoveredVideoModels(from data: Data, provider: AIProvider, isRelay: Bool) -> [Model] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var rawIDs: [String] = []
        if let arr = root["data"] as? [[String: Any]] {
            rawIDs = arr.compactMap { ($0["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        } else if let arr = root["models"] as? [[String: Any]] {
            rawIDs = arr.compactMap { item in
                let raw = (item["id"] as? String) ?? (item["name"] as? String) ?? ""
                return raw.replacingOccurrences(of: "models/", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        var seen = Set<String>()
        var result: [Model] = []
        for rawID in rawIDs where !rawID.isEmpty && seen.insert(rawID).inserted {
            guard let built = classifyDiscoveredVideoModel(id: rawID, provider: provider, isRelay: isRelay) else { continue }
            result.append(built)
        }
        return result.sorted { $0.id < $1.id }
    }

    private static func classifyDiscoveredVideoModel(id: String, provider: AIProvider, isRelay: Bool) -> Model? {
        let lower = id.lowercased()
        // Exclude audio/embedding/realtime/text models that might contain substrings
        let excluded = ["embedding", "whisper", "transcribe", "tts", "realtime", "moderation", "rerank", "lyria", "image"]
        if !lower.contains("grok-imagine-video") && excluded.contains(where: { lower.contains($0) }) {
            return nil
        }
        let isSora = lower == "sora-2" || lower == "sora-2-pro" || lower.hasPrefix("sora-2-")
        let isVeo = lower.hasPrefix("veo-")
        let isOmni = lower.hasPrefix("gemini-omni-")
        let isWan = lower.hasPrefix("wan2.") || lower.hasPrefix("wan3.") || lower.hasPrefix("happyhorse-")
        let isSeedance = lower.contains("seedance")
        let isKling = lower.hasPrefix("kling-")
        let isMiniMax = lower.hasPrefix("minimax-h") || lower.contains("hailuo")
        let isGrokVideo = lower.contains("grok-imagine-video")

        if isSora && !isRelay { return nil }
        guard isSora || isVeo || isOmni || isWan || isSeedance || isKling || isMiniMax || isGrokVideo else {
            return nil
        }

        let effectiveProvider: AIProvider = isRelay ? .openAI : provider
        if let builtIn = models.first(where: { $0.id == id && $0.provider == effectiveProvider &&
            $0.requiresOpenAIRelay == isRelay }) {
            return builtIn
        }
        if isOmni {
            return Model(
                id: id,
                displayName: "\(id)（实盘同步）",
                provider: effectiveProvider,
                subtitle: "Google Gemini Omni 视频生成（3~15 秒）",
                supportedDurations: [4, 5, 8, 10, 15],
                supportedAspectRatios: [.landscape16x9, .portrait9x16],
                defaultDuration: 5,
                requiresOpenAIRelay: isRelay,
                protocolKind: isRelay ? .openAIVideos : .geminiInteractions
            )
        }
        if isKling {
            return Model(
                id: id,
                displayName: "\(id)（中转同步）",
                provider: effectiveProvider,
                subtitle: "可灵视频生成模型（5/10 秒）",
                supportedDurations: [5, 10],
                supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
                defaultDuration: 5,
                requiresOpenAIRelay: true,
                protocolKind: .aihubmixKling
            )
        }
        if isSeedance {
            return Model(
                id: id,
                displayName: "\(id)（中转同步）",
                provider: effectiveProvider,
                subtitle: "豆包 Seedance 视频模型（4/5/8/10 秒）",
                supportedDurations: [4, 5, 8, 10],
                supportedAspectRatios: [.landscape16x9, .portrait9x16, .square1x1],
                defaultDuration: 5,
                requiresOpenAIRelay: true,
                protocolKind: .aihubmixSeedance
            )
        }
        if isVeo {
            let isVeo2 = lower.hasPrefix("veo-2")
            return Model(
                id: id,
                displayName: "\(id)（\(isRelay ? "中转同步" : "官方同步")）",
                provider: effectiveProvider,
                subtitle: "Google Veo 视频模型",
                supportedDurations: isVeo2 ? [5, 6, 8] : [4, 6, 8],
                supportedAspectRatios: [.landscape16x9, .portrait9x16],
                defaultDuration: 8,
                requiresOpenAIRelay: isRelay,
                protocolKind: isRelay ? .openAIVideos : .geminiVeoLegacy
            )
        }
        if isSora {
            return Model(
                id: id,
                displayName: "\(id)（实盘同步）",
                provider: effectiveProvider,
                subtitle: "OpenAI Sora 视频模型（4/8/12 秒）",
                supportedDurations: [4, 8, 12],
                supportedAspectRatios: [.landscape16x9, .portrait9x16],
                defaultDuration: 4,
                requiresOpenAIRelay: true,
                protocolKind: .openAIVideos
            )
        }
        return Model(
            id: id,
            displayName: "\(id)（中转同步）",
            provider: effectiveProvider,
            subtitle: "中转站实盘可用视频模型（5/8/10 秒）",
            supportedDurations: [5, 8, 10],
            supportedAspectRatios: [.landscape16x9, .portrait9x16],
            defaultDuration: 5,
            requiresOpenAIRelay: isRelay,
            protocolKind: isGrokVideo && !isRelay ? .grokVideos : .openAIVideos
        )
    }

    /// Submits an async video generation job, polls cleanly until completion, and returns validated MP4 bytes.
    public func generate(
        model: Model,
        apiKey: String,
        prompt: String,
        options: Options = Options(),
        onProgress: (@Sendable (ProgressUpdate) async -> Void)? = nil
    ) async throws -> Data {
        let cleanID = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, model.provider != .claude else { throw MultiProviderAIError.unsupportedModel }
        let selectedHost = try AIProvider.normalizedBaseURL(options.customBaseURL)?.host?.lowercased()
        if model.provider == .openAI, Self.isSora2(cleanID), selectedHost == nil || selectedHost == "api.openai.com" {
            throw AIVideoToolError.generationFailed("OpenAI 官方 Sora 2 / Pro 视频接口已停用，请选择当前可用的视频模型。")
        }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= Self.maxPromptBytes else {
            throw AIVideoToolError.invalidPrompt
        }
        try Self.validate(options: options, for: model)

        let started = Date()
        await onProgress?(ProgressUpdate(stage: "正在提交视频生成任务（\(model.id)）…", percent: 5, elapsedSeconds: 0))

        // AIHubMix routes Wan, Veo 3.1, Kling, Seedance, and Sora uniformly through /v1/videos (or /ai/v1/videos)
        if AIProviderToolHTTP.isOpenAICompatibleRelay(options.customBaseURL) {
            return try await generateOpenAICompatibleVideosAPI(
                model: model,
                apiKey: apiKey,
                prompt: text,
                options: options,
                started: started,
                forceBearer: true,
                onProgress: onProgress
            )
        }

        switch model.protocolKind {
        case .openAIVideos, .aihubmixKling, .aihubmixSeedance:
            return try await generateOpenAICompatibleVideosAPI(
                model: model,
                apiKey: apiKey,
                prompt: text,
                options: options,
                started: started,
                forceBearer: false,
                onProgress: onProgress
            )
        case .grokVideos:
            return try await generateGrokVideo(model: model, apiKey: apiKey, prompt: text, options: options, started: started, onProgress: onProgress)
        case .geminiInteractions:
            return try await generateGeminiOmniInteractions(model: model, apiKey: apiKey, prompt: text, options: options, started: started, onProgress: onProgress)
        case .geminiVeoLegacy:
            return try await generateGeminiVeo(model: model, apiKey: apiKey, prompt: text, options: options, started: started, onProgress: onProgress)
        }
    }

    // MARK: - OpenAI Sora 2 & AIHubMix Unified Video API (/v1/videos + automatic /ai/v1/videos upgrade)

    private static func isSora2(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower == "sora-2" || lower.hasPrefix("sora-2-")
    }

    private func buildOpenAICompatibleBody(model: Model, prompt: String, options: Options, unifiedV2: Bool) -> [String: Any] {
        if unifiedV2 {
            return [
                "model": model.id,
                "prompt": prompt,
                "duration": options.durationSeconds,
                "aspect_ratio": options.aspectRatio.rawValue,
                "resolution": options.resolution.rawValue,
            ]
        }
        switch model.protocolKind {
        case .aihubmixKling:
            return [
                "model": model.id,
                "prompt": prompt,
                "duration": "\(options.durationSeconds)",
                "aspect_ratio": options.aspectRatio.rawValue,
                "mode": options.resolution == .fhd1080 ? "pro" : "std",
                "sound": "on",
            ]
        case .aihubmixSeedance:
            return [
                "model": model.id,
                "prompt": prompt,
                "extra_body": [
                    "ratio": options.aspectRatio.rawValue,
                    "duration": options.durationSeconds,
                    "resolution": options.resolution.rawValue,
                    "watermark": false,
                ],
            ]
        default:
            let size = model.openAISize(for: options.aspectRatio, resolution: options.resolution)
            return [
                "model": model.id,
                "prompt": prompt,
                "seconds": "\(options.durationSeconds)",
                "size": size,
            ]
        }
    }

    private func generateOpenAICompatibleVideosAPI(
        model: Model,
        apiKey: String,
        prompt: String,
        options: Options,
        started: Date,
        forceBearer: Bool,
        onProgress: (@Sendable (ProgressUpdate) async -> Void)?
    ) async throws -> Data {
        let customOrigin = try AIProvider.normalizedBaseURL(options.customBaseURL)
        let host = customOrigin?.host?.lowercased() ?? ""
        let nativeWan = model.id.lowercased() == "wan2.6-t2v"
            && (host == "aihubmix.com" || host.hasSuffix(".aihubmix.com"))
        var baseURL = options.customBaseURL
        if nativeWan, let customOrigin,
           var parts = URLComponents(url: customOrigin, resolvingAgainstBaseURL: false) {
            // Provider documentation defines the async path on the API origin.
            parts.path = ""
            baseURL = parts.string
        }
        var apiPrefix = nativeWan ? "/ai/v1/videos" : "/v1/videos"
        let submitURL = try model.provider.toolURL(path: apiPrefix, baseURL: baseURL)
        let primaryBody: [String: Any] = nativeWan ? [
            "model": model.id, "prompt": prompt, "duration": options.durationSeconds,
            "size": model.openAISize(for: options.aspectRatio, resolution: options.resolution)
        ] : buildOpenAICompatibleBody(model: model, prompt: prompt, options: options, unifiedV2: false)

        let createdData: Data
        do {
            createdData = try await sendJSON(
                url: submitURL,
                method: "POST",
                body: primaryBody,
                provider: model.provider,
                apiKey: apiKey,
                baseURL: baseURL,
                forceBearer: forceBearer
            )
        } catch let diag as AIProviderToolDiagnosticError where
            nativeWan && diag.statusCode == 403 &&
            (diag.upstreamCode?.lowercased() == "async_not_enabled" ||
             diag.upstreamMessage?.lowercased().contains("does not support asynchronous calls") == true) {
            throw AIVideoToolError.generationFailed("此 AIHubMix 账号尚未开启异步任务。请在 AIHubMix 控制台开启后再生成。")
        } catch let diag as AIProviderToolDiagnosticError where
            !nativeWan && forceBearer && [400, 404, 405, 422].contains(diag.statusCode) && (
                diag.upstreamCode?.lowercased() == "protocol_not_supported" ||
                (diag.upstreamMessage?.contains("/ai/v1/videos") == true)
            ) {
            // AIHubMix newer models explicitly instruct callers to use POST /ai/v1/videos (same model, upgraded endpoint).
            apiPrefix = "/ai/v1/videos"
            let v2URL = try model.provider.toolURL(path: apiPrefix, baseURL: baseURL)
            let v2Body = buildOpenAICompatibleBody(model: model, prompt: prompt, options: options, unifiedV2: true)
            await onProgress?(ProgressUpdate(stage: "正在切换至 AIHubMix 统一协议 /ai/v1/videos…", percent: 6, elapsedSeconds: Date().timeIntervalSince(started)))
            createdData = try await sendJSON(
                url: v2URL,
                method: "POST",
                body: v2Body,
                provider: model.provider,
                apiKey: apiKey,
                baseURL: baseURL,
                forceBearer: forceBearer
            )
        }

        let job = try decode(OpenAIVideoJob.self, from: createdData)
        guard Self.safeJobPath(job.id) else { throw AIVideoToolError.invalidJobResponse }

        await onProgress?(ProgressUpdate(
            stage: "任务已创建（#\(job.id.prefix(12))），排队渲染中…",
            percent: max(8, job.progress ?? 8),
            elapsedSeconds: Date().timeIntervalSince(started),
            jobID: job.id, unifiedVideoAPI: apiPrefix == "/ai/v1/videos"
        ))
        return try await finishCompatible(job: job, model: model, apiKey: apiKey, baseURL: baseURL,
            apiPrefix: apiPrefix, forceBearer: forceBearer, started: started, onProgress: onProgress)
    }

    private func finishCompatible(job: OpenAIVideoJob, model: Model, apiKey: String, baseURL: String?,
                                  apiPrefix: String, forceBearer: Bool, started: Date,
                                  onProgress: (@Sendable (ProgressUpdate) async -> Void)?) async throws -> Data {
        var current = job
        for attempt in 0..<maxPollAttempts {
            let status = current.status.lowercased()
            if status == "completed" || status == "succeeded" {
                await onProgress?(ProgressUpdate(
                    stage: "渲染完成，正在下载成片 MP4…",
                    percent: 95,
                    elapsedSeconds: Date().timeIntervalSince(started),
                    jobID: job.id, downloading: true
                ))
                if let directURLStr = current.downloadURL, let dlURL = URL(string: directURLStr) {
                    let mp4 = try await fetchSameOrTrustedVideoURL(dlURL, provider: model.provider, apiKey: apiKey, baseURL: baseURL, forceBearer: forceBearer)
                    guard Self.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                    return mp4
                }
                let contentURL = try model.provider.toolURL(path: "\(apiPrefix)/\(job.id)/content", baseURL: baseURL)
                let mp4 = try await fetchBinaryWith202Retry(
                    url: contentURL,
                    provider: model.provider,
                    apiKey: apiKey,
                    baseURL: baseURL,
                    forceBearer: forceBearer
                )
                guard Self.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                return mp4
            }
            if status == "failed" || status == "cancelled" || status == "canceled" || status == "expired" {
                throw AIVideoToolError.generationFailed(current.errorMessage ?? "服务商返回视频生成失败（status=\(current.status)）。")
            }
            let pct = current.progress ?? min(90, 12 + attempt * 5)
            await onProgress?(ProgressUpdate(
                stage: "\(model.displayName) 渲染中（\(current.status)）…",
                percent: pct,
                elapsedSeconds: Date().timeIntervalSince(started),
                jobID: job.id
            ))
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            let pollURL = try model.provider.toolURL(path: "\(apiPrefix)/\(job.id)", baseURL: baseURL)
            let pollData = try await sendJSON(
                url: pollURL,
                method: "GET",
                body: nil,
                provider: model.provider,
                apiKey: apiKey,
                baseURL: baseURL,
                forceBearer: forceBearer
            )
            current = try decode(OpenAIVideoJob.self, from: pollData)
            guard current.id == job.id else { throw AIVideoToolError.invalidJobResponse }
        }
        throw MultiProviderAIError.timedOut
    }

    // MARK: - Google Gemini Official Interactions API (gemini-omni-1.2-flash)

    private func generateGeminiOmniInteractions(
        model: Model,
        apiKey: String,
        prompt: String,
        options: Options,
        started: Date,
        onProgress: (@Sendable (ProgressUpdate) async -> Void)?
    ) async throws -> Data {
        let submitURL = try model.provider.toolURL(path: "/v1beta/interactions", baseURL: options.customBaseURL)
        let body: [String: Any] = [
            "model": model.id,
            "input": prompt,
            "response_format": [
                "type": "video",
                "delivery": "uri",
                "resolution": options.resolution.rawValue,
                "aspect_ratio": options.aspectRatio.rawValue,
                "duration": "\(options.durationSeconds)s",
            ],
            "background": true,
            "store": true,
            "stream": false,
        ]
        let createdData = try await sendJSON(
            url: submitURL,
            method: "POST",
            body: body,
            provider: .gemini,
            apiKey: apiKey,
            baseURL: options.customBaseURL,
            forceBearer: false,
            maxBytes: Self.interactionByteLimit
        )
        let current = try decode(GeminiInteractionResponse.self, from: createdData)
        return try await finishInteraction(current, model: model, apiKey: apiKey, options: options, started: started,
                                           onProgress: onProgress)
    }

    private func finishInteraction(_ job: GeminiInteractionResponse, model: Model, apiKey: String, options: Options,
                                   started: Date, onProgress: (@Sendable (ProgressUpdate) async -> Void)?) async throws -> Data {
        var current = job
        let interactionID = current.id ?? ""
        guard interactionID.isEmpty || Self.safeJobPath(interactionID) else { throw AIVideoToolError.invalidJobResponse }

        if let initialStatus = current.status?.lowercased(), initialStatus != "completed", !interactionID.isEmpty {
            await onProgress?(ProgressUpdate(
                stage: "Gemini Omni 任务已提交（#\(interactionID.prefix(12))），渲染中…",
                percent: 10,
                elapsedSeconds: Date().timeIntervalSince(started),
                jobID: interactionID
            ))
        }

        for attempt in 0..<maxPollAttempts {
            let st = (current.status ?? "").lowercased()
            if ["failed", "cancelled", "canceled", "expired"].contains(st) {
                throw AIVideoToolError.generationFailed(current.failureDescription(status: st))
            }
            if st == "completed" || current.firstVideoContent != nil {
                if let videoPart = current.firstVideoContent {
                    if let b64 = videoPart.data, !b64.isEmpty,
                       let inline = Data(base64Encoded: b64), Self.isValidMP4(inline) {
                        return inline
                    }
                    if let uriStr = videoPart.uri, let dlURL = URL(string: uriStr) {
                        await onProgress?(ProgressUpdate(
                            stage: "渲染完成，等待视频文件就绪并下载…",
                            percent: 92,
                            elapsedSeconds: Date().timeIntervalSince(started),
                            jobID: interactionID, downloading: true
                        ))
                        try await waitForGeminiFileActiveIfNeeded(downloadURL: dlURL, apiKey: apiKey, baseURL: options.customBaseURL)
                        let mp4 = try await fetchSameOrTrustedVideoURL(dlURL, provider: .gemini, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
                        guard Self.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                        return mp4
                    }
                }
                if st == "completed" {
                    throw AIVideoToolError.invalidVideoData
                }
            }
            guard !interactionID.isEmpty else { throw AIVideoToolError.invalidJobResponse }
            let estPct = min(88, 12 + attempt * 5)
            await onProgress?(ProgressUpdate(
                stage: "Gemini Omni 正在渲染有声视频（\(current.status ?? "in_progress")）…",
                percent: estPct,
                elapsedSeconds: Date().timeIntervalSince(started),
                jobID: interactionID
            ))
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            let pollURL = try model.provider.toolURL(path: "/v1beta/interactions/\(interactionID)", baseURL: options.customBaseURL)
            let pollData = try await sendJSON(
                url: pollURL,
                method: "GET",
                body: nil,
                provider: .gemini,
                apiKey: apiKey,
                baseURL: options.customBaseURL,
                forceBearer: false,
                maxBytes: Self.interactionByteLimit
            )
            current = try decode(GeminiInteractionResponse.self, from: pollData)
            if let received = current.id, received != interactionID { throw AIVideoToolError.invalidJobResponse }
        }
        throw MultiProviderAIError.timedOut
    }

    private func waitForGeminiFileActiveIfNeeded(downloadURL: URL, apiKey: String, baseURL: String?) async throws {
        // Normalize `/v1beta/files/<fileID>:download` -> `/v1beta/files/<fileID>` and poll until ACTIVE if PROCESSING.
        let path = downloadURL.path
        guard let range = path.range(of: "/files/") else { return }
        let suffix = String(path[range.upperBound...])
        let fileID = suffix.components(separatedBy: ":").first?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        guard !fileID.isEmpty else { return }
        let metaURL = try AIProvider.gemini.toolURL(path: "/v1beta/files/\(fileID)", baseURL: baseURL)

        for _ in 0..<15 {
            guard let data = try? await sendJSON(
                url: metaURL,
                method: "GET",
                body: nil,
                provider: .gemini,
                apiKey: apiKey,
                baseURL: baseURL,
                forceBearer: false
            ), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let state = (obj["state"] as? String)?.uppercased() else {
                return
            }
            if state == "ACTIVE" { return }
            if state == "FAILED" {
                throw AIVideoToolError.generationFailed("Google 视频文件封装失败（file state=FAILED）。")
            }
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
    }

    // MARK: - xAI Grok Imagine Video (/v1/videos/generations)

    private func generateGrokVideo(
        model: Model,
        apiKey: String,
        prompt: String,
        options: Options,
        started: Date,
        onProgress: (@Sendable (ProgressUpdate) async -> Void)?
    ) async throws -> Data {
        let submitURL = try model.provider.toolURL(path: "/v1/videos/generations", baseURL: options.customBaseURL)
        let body: [String: Any] = [
            "model": model.id,
            "prompt": prompt,
            "duration": options.durationSeconds,
            "aspect_ratio": options.aspectRatio.rawValue,
            "resolution": options.resolution.rawValue,
        ]
        let createdData = try await sendJSON(url: submitURL, method: "POST", body: body, provider: .grok, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
        let job = try decode(GrokVideoJob.self, from: createdData)
        if let b64 = job.video?.b64JSON, let inline = Data(base64Encoded: b64), Self.isValidMP4(inline) {
            return inline
        }
        guard let reqID = job.requestID ?? job.id, !reqID.isEmpty else {
            throw AIVideoToolError.invalidJobResponse
        }

        return try await finishGrok(reqID, model: model, apiKey: apiKey, options: options, started: started, onProgress: onProgress)
    }

    private func finishGrok(_ reqID: String, model: Model, apiKey: String, options: Options, started: Date,
                            onProgress: (@Sendable (ProgressUpdate) async -> Void)?) async throws -> Data {
        guard Self.safeJobPath(reqID) else { throw AIVideoToolError.invalidJobResponse }
        await onProgress?(ProgressUpdate(stage: "已收到 Grok 任务号，正在查询…", percent: 10,
                                         elapsedSeconds: Date().timeIntervalSince(started), jobID: reqID))
        for attempt in 0..<maxPollAttempts {
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            let pollURL = try model.provider.toolURL(path: "/v1/videos/\(reqID)", baseURL: options.customBaseURL)
            let pollData = try await sendJSON(url: pollURL, method: "GET", body: nil, provider: .grok, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
            let polled = try decode(GrokVideoJob.self, from: pollData)
            if let returned = polled.requestID, returned != reqID { throw AIVideoToolError.invalidJobResponse }
            if let b64 = polled.video?.b64JSON, let inline = Data(base64Encoded: b64), Self.isValidMP4(inline) {
                return inline
            }
            if let downloadURLStr = polled.video?.url, let dlURL = URL(string: downloadURLStr) {
                await onProgress?(ProgressUpdate(stage: "正在下载视频文件…", percent: 94, elapsedSeconds: Date().timeIntervalSince(started), jobID: reqID, downloading: true))
                let mp4 = try await fetchSameOrTrustedVideoURL(dlURL, provider: .grok, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
                guard Self.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                return mp4
            }
            let st = (polled.status ?? "pending").lowercased()
            if st == "failed" || st == "expired" || st == "cancelled" {
                throw AIVideoToolError.generationFailed(polled.error ?? "视频生成任务失败。")
            }
            let estPct = min(90, 12 + attempt * 6)
            await onProgress?(ProgressUpdate(stage: "Grok 渲染视频中…", percent: estPct, elapsedSeconds: Date().timeIntervalSince(started), jobID: reqID))
        }
        throw MultiProviderAIError.timedOut
    }

    // MARK: - Legacy Google Veo (:predictLongRunning — Vertex / Compatible Endpoints)

    private func generateGeminiVeo(
        model: Model,
        apiKey: String,
        prompt: String,
        options: Options,
        started: Date,
        onProgress: (@Sendable (ProgressUpdate) async -> Void)?
    ) async throws -> Data {
        let submitURL = try model.provider.toolURL(path: "/v1beta/models/\(model.id):predictLongRunning", baseURL: options.customBaseURL)
        let body: [String: Any] = [
            "instances": [["prompt": prompt]],
            "parameters": [
                "aspectRatio": options.aspectRatio.rawValue,
                "durationSeconds": options.durationSeconds,
                "resolution": options.resolution.rawValue,
            ],
        ]
        let createdData = try await sendJSON(url: submitURL, method: "POST", body: body, provider: .gemini, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
        let op = try decode(GeminiVideoOperation.self, from: createdData)
        guard let opName = op.name, !opName.isEmpty else { throw AIVideoToolError.invalidJobResponse }

        return try await finishVeo(op, opName: opName, model: model, apiKey: apiKey, options: options, started: started,
                                   onProgress: onProgress)
    }

    private func finishVeo(_ op: GeminiVideoOperation, opName: String, model: Model, apiKey: String,
                           options: Options, started: Date, onProgress: (@Sendable (ProgressUpdate) async -> Void)?) async throws -> Data {
        guard Self.safeJobPath(opName, operation: true) else { throw AIVideoToolError.invalidJobResponse }
        var current = op
        for attempt in 0..<maxPollAttempts {
            if current.done == true {
                if let errMsg = current.error?.message {
                    throw AIVideoToolError.generationFailed(errMsg)
                }
                if let b64 = current.response?.generateVideoResponse?.generatedSamples?.first?.video?.bytesBase64Encoded,
                   let data = Data(base64Encoded: b64), Self.isValidMP4(data) {
                    return data
                }
                if let uri = current.response?.generateVideoResponse?.generatedSamples?.first?.video?.uri,
                   let dlURL = URL(string: uri) {
                    await onProgress?(ProgressUpdate(stage: "正在下载 Veo 视频…", percent: 94, elapsedSeconds: Date().timeIntervalSince(started), jobID: opName, downloading: true))
                    let mp4 = try await fetchSameOrTrustedVideoURL(dlURL, provider: .gemini, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
                    guard Self.isValidMP4(mp4) else { throw AIVideoToolError.invalidVideoData }
                    return mp4
                }
                throw AIVideoToolError.invalidVideoData
            }
            let estPct = min(90, 12 + attempt * 6)
            await onProgress?(ProgressUpdate(stage: "Veo 正在渲染视频…", percent: estPct, elapsedSeconds: Date().timeIntervalSince(started), jobID: opName))
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            let pollPath = opName.hasPrefix("/") ? "/v1beta\(opName)" : "/v1beta/\(opName)"
            let pollURL = try model.provider.toolURL(path: pollPath, baseURL: options.customBaseURL)
            let pollData = try await sendJSON(url: pollURL, method: "GET", body: nil, provider: .gemini, apiKey: apiKey, baseURL: options.customBaseURL, forceBearer: false)
            current = try decode(GeminiVideoOperation.self, from: pollData)
            if let received = current.name, received != opName { throw AIVideoToolError.invalidJobResponse }
        }
        throw MultiProviderAIError.timedOut
    }

    private static func safeJobPath(_ id: String, operation: Bool = false) -> Bool {
        guard (1...512).contains(id.utf8.count), !id.contains("//") else { return false }
        let pieces = id.split(separator: "/")
        if !operation && id.contains("/") { return false }
        if operation && (pieces.count < 2 || pieces[pieces.count - 2] != "operations") { return false }
        return pieces.allSatisfy { part in
            part != ".." && part != "." && part.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || [45, 46, 95, 61, 126].contains($0)
            }
        }
    }

    /// Read-only recovery. Never falls back to generation, including on a missing job or lost connection.
    public func resume(model: Model, apiKey: String, taskID: String, baseURL: String?, unifiedVideoAPI: Bool,
                       onProgress: (@Sendable (ProgressUpdate) async -> Void)? = nil) async throws -> Data {
        let started = Date()
        let options = Options(customBaseURL: baseURL)
        let relay = AIProviderToolHTTP.isOpenAICompatibleRelay(baseURL)
        guard !model.requiresOpenAIRelay || relay,
              Self.safeJobPath(taskID, operation: !relay && model.protocolKind == .geminiVeoLegacy)
        else { throw AIVideoToolError.invalidJobResponse }
        try Task.checkCancellation()
        if relay || model.protocolKind == .openAIVideos {
            let prefix = unifiedVideoAPI ? "/ai/v1/videos" : "/v1/videos"
            var configured = baseURL
            if unifiedVideoAPI && model.id.lowercased() == "wan2.6-t2v", let baseURL,
               var parts = URLComponents(string: baseURL),
               let host = parts.host?.lowercased(), host == "aihubmix.com" || host.hasSuffix(".aihubmix.com") {
                parts.path = ""
                configured = parts.string
            }
            let url = try model.provider.toolURL(path: "\(prefix)/\(taskID)", baseURL: configured)
            let response = try await sendJSON(url: url, method: "GET", body: nil, provider: model.provider,
                                               apiKey: apiKey, baseURL: configured, forceBearer: relay)
            let job = try decode(OpenAIVideoJob.self, from: response)
            guard job.id == taskID else { throw AIVideoToolError.invalidJobResponse }
            return try await finishCompatible(job: job, model: model, apiKey: apiKey, baseURL: configured,
                apiPrefix: prefix, forceBearer: relay, started: started, onProgress: onProgress)
        }
        switch model.protocolKind {
        case .grokVideos where model.provider == .grok:
            return try await finishGrok(taskID, model: model, apiKey: apiKey, options: options,
                                       started: started, onProgress: onProgress)
        case .geminiInteractions where model.provider == .gemini:
            let url = try model.provider.toolURL(path: "/v1beta/interactions/\(taskID)", baseURL: baseURL)
            let data = try await sendJSON(url: url, method: "GET", body: nil, provider: .gemini, apiKey: apiKey,
                                          baseURL: baseURL, forceBearer: false, maxBytes: Self.interactionByteLimit)
            let job = try decode(GeminiInteractionResponse.self, from: data)
            guard job.id == taskID else { throw AIVideoToolError.invalidJobResponse }
            return try await finishInteraction(job, model: model, apiKey: apiKey, options: options, started: started,
                                               onProgress: onProgress)
        case .geminiVeoLegacy where model.provider == .gemini:
            let path = taskID.hasPrefix("/") ? "/v1beta\(taskID)" : "/v1beta/\(taskID)"
            let url = try model.provider.toolURL(path: path, baseURL: baseURL)
            let data = try await sendJSON(url: url, method: "GET", body: nil, provider: .gemini,
                                          apiKey: apiKey, baseURL: baseURL, forceBearer: false)
            let operation = try decode(GeminiVideoOperation.self, from: data)
            guard operation.name == taskID else { throw AIVideoToolError.invalidJobResponse }
            return try await finishVeo(operation, opName: taskID, model: model, apiKey: apiKey, options: options,
                                       started: started, onProgress: onProgress)
        default: throw AIVideoToolError.invalidJobResponse
        }
    }

    // MARK: - HTTP & MP4 Validation Helpers

    private func sendJSON(
        url: URL,
        method: String,
        body: [String: Any]?,
        provider: AIProvider,
        apiKey: String,
        baseURL: String?,
        forceBearer: Bool,
        maxBytes: Int = AIVideoTool.metadataByteLimit
    ) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try AIProviderToolHTTP.authorizeRelay(&req, provider: provider, apiKey: apiKey, baseURL: baseURL, forceBearer: forceBearer)
        if method == "GET" {
            return try await retryInterruptedRead {
                try await AIProviderToolHTTP.dataWithDiagnostics(
                    for: req, provider: provider, maxBytes: maxBytes,
                    baseURL: baseURL, transport: transport
                ).data
            }
        }
        return try await AIProviderToolHTTP.dataWithDiagnostics(
            for: req, provider: provider, maxBytes: maxBytes, baseURL: baseURL, transport: transport
        ).data
    }

    // Keep the current read across connectivity loss. Never replay a paid submission.
    private func retryInterruptedRead<T>(_ read: () async throws -> T) async throws -> T {
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await read()
            } catch let error as MultiProviderAIError where error == .networkError || error == .timedOut {
                guard retries < 2 else { throw error }
                retries += 1
                try await Task.sleep(nanoseconds: max(1_000_000, pollIntervalNanoseconds))
            } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
                guard retries < 2 else { throw error }
                retries += 1
                try await Task.sleep(nanoseconds: max(1_000_000, pollIntervalNanoseconds))
            }
        }
    }

    private func fetchBinaryWith202Retry(
        url: URL,
        provider: AIProvider,
        apiKey: String,
        baseURL: String?,
        forceBearer: Bool
    ) async throws -> Data {
        for attempt in 0..<8 {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
            req.httpMethod = "GET"
            try AIProviderToolHTTP.authorizeRelay(&req, provider: provider, apiKey: apiKey, baseURL: baseURL, forceBearer: forceBearer)
            let (data, status) = try await retryInterruptedRead {
                try await AIProviderToolHTTP.dataWithDiagnostics(
                    for: req, provider: provider, maxBytes: Self.videoByteLimit,
                    baseURL: baseURL, transport: transport
                )
            }
            if status == 202 && attempt < 7 {
                try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
                continue
            }
            return data
        }
        throw MultiProviderAIError.timedOut
    }

    /// Downloads video media strictly over HTTPS without leaking API keys to third-party CDN hosts.
    private func fetchSameOrTrustedVideoURL(
        _ url: URL,
        provider: AIProvider,
        apiKey: String,
        baseURL: String?,
        forceBearer: Bool
    ) async throws -> Data {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw MultiProviderAIError.invalidRequest
        }
        let targetHost = provider.resolvedHost(baseURL: baseURL).lowercased()
        if host == targetHost {
            return try await fetchBinaryWith202Retry(url: url, provider: provider, apiKey: apiKey, baseURL: baseURL, forceBearer: forceBearer)
        }
        // Separate CDN signed URL: NEVER send provider Authorization/API key headers!
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        let result: (Data, URLResponse)
        if let transport {
            result = try await retryInterruptedRead { try await transport(req) }
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            let session = URLSession(configuration: cfg)
            result = try await retryInterruptedRead { try await session.data(for: req) }
        }
        guard let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              result.0.count <= Self.videoByteLimit else {
            throw AIVideoToolError.invalidVideoData
        }
        return result.0
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw MultiProviderAIError.invalidResponse
        }
        return value
    }

    /// Validates ISO BMFF MP4 container magic (`ftyp` box at bytes 4..7).
    public static func isValidMP4(_ data: Data) -> Bool {
        guard data.count >= 12, data.count <= videoByteLimit else { return false }
        return data[4] == 0x66 && data[5] == 0x74 && data[6] == 0x79 && data[7] == 0x70 // "ftyp"
    }

    private struct OpenAIVideoJob: Decodable {
        struct ErrObj: Decodable { let message: String? }
        struct VideoRef: Decodable { let url: String? }

        let id: String
        let status: String
        let progress: Int?
        let errorMessage: String?
        let downloadURL: String?

        enum CodingKeys: String, CodingKey {
            case id, status, progress, error, url, video, output
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
            self.status = (try? c.decode(String.self, forKey: .status)) ?? "queued"
            if let intVal = try? c.decode(Int.self, forKey: .progress) {
                self.progress = intVal
            } else if let dblVal = try? c.decode(Double.self, forKey: .progress) {
                self.progress = Int(dblVal.rounded())
            } else if let strVal = try? c.decode(String.self, forKey: .progress) {
                let digits = strVal.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.progress = Double(digits).map { Int($0.rounded()) }
            } else {
                self.progress = nil
            }
            if let errObj = try? c.decode(ErrObj.self, forKey: .error), let m = errObj.message, !m.isEmpty {
                self.errorMessage = m
            } else if let errStr = try? c.decode(String.self, forKey: .error), !errStr.isEmpty {
                self.errorMessage = errStr
            } else {
                self.errorMessage = nil
            }
            if let direct = try? c.decode(String.self, forKey: .url), !direct.isEmpty {
                self.downloadURL = direct
            } else if let nested = try? c.decode(VideoRef.self, forKey: .video), let u = nested.url, !u.isEmpty {
                self.downloadURL = u
            } else if let outputs = try? c.decode([VideoRef].self, forKey: .output),
                      let firstURL = outputs.compactMap(\.url).first(where: { !$0.isEmpty }) {
                self.downloadURL = firstURL
            } else {
                self.downloadURL = nil
            }
        }
    }

    private struct GeminiInteractionResponse: Decodable {
        struct ErrObj: Decodable {
            let message: String?
            let status: String?
        }
        struct ContentPart: Decodable {
            let type: String?
            let mimeType: String?
            let data: String?
            let uri: String?

            enum CodingKeys: String, CodingKey {
                case type, data, uri
                case mimeType = "mime_type"
            }

            var isVideo: Bool {
                type?.lowercased() == "video" || (mimeType?.lowercased().hasPrefix("video/") == true)
            }
        }
        struct Step: Decodable {
            let type: String?
            let content: [ContentPart]?
        }

        private enum CodingKeys: String, CodingKey {
            case id, status, steps, outputs, error, errorMessage = "error_message"
        }

        let id: String?
        let status: String?
        let steps: [Step]?
        let outputs: [ContentPart]?
        let error: ErrObj?
        let errorText: String?
        let topLevelErrorMessage: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id)
            status = try c.decodeIfPresent(String.self, forKey: .status)
            steps = try c.decodeIfPresent([Step].self, forKey: .steps)
            outputs = try c.decodeIfPresent([ContentPart].self, forKey: .outputs)
            error = try? c.decode(ErrObj.self, forKey: .error)
            errorText = try? c.decode(String.self, forKey: .error)
            topLevelErrorMessage = try? c.decode(String.self, forKey: .errorMessage)
        }

        func failureDescription(status: String) -> String {
            let detail = [error?.message, errorText, topLevelErrorMessage, error?.status]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
                .map { String(MultiProviderAIClient.redactSecrets(in: $0).prefix(260)) }
            let safeID = id.flatMap { value in
                value.range(of: #"^[A-Za-z0-9_-]{1,100}$"#, options: .regularExpression) == nil ? nil : value
            }
            let trace = safeID.map { "；任务号：\($0)" } ?? ""
            let reason = detail ?? "服务商未提供失败原因，无法判断是配额、内容审核还是服务异常。"
            return "Gemini Omni 返回 \(status)\(trace)。\(reason)"
        }

        var firstVideoContent: ContentPart? {
            if let steps {
                for step in steps where step.type?.lowercased() == "model_output" {
                    if let hit = step.content?.first(where: { $0.isVideo && (($0.data?.isEmpty == false) || ($0.uri?.isEmpty == false)) }) {
                        return hit
                    }
                }
                for step in steps {
                    if let hit = step.content?.first(where: { $0.isVideo && (($0.data?.isEmpty == false) || ($0.uri?.isEmpty == false)) }) {
                        return hit
                    }
                }
            }
            if let outputs {
                return outputs.first(where: { $0.isVideo && (($0.data?.isEmpty == false) || ($0.uri?.isEmpty == false)) })
            }
            return nil
        }
    }

    private struct GrokVideoJob: Decodable {
        struct VideoPayload: Decodable {
            let url: String?
            let b64JSON: String?
            enum CodingKeys: String, CodingKey { case url; case b64JSON = "b64_json" }
        }
        let id: String?
        let requestID: String?
        let status: String?
        let video: VideoPayload?
        let error: String?
        enum CodingKeys: String, CodingKey {
            case id
            case requestID = "request_id"
            case status
            case video
            case error
        }
    }

    private struct GeminiVideoOperation: Decodable {
        struct OpError: Decodable { let message: String? }
        struct ResponsePayload: Decodable {
            struct GenVideo: Decodable {
                struct Sample: Decodable {
                    struct Video: Decodable {
                        let uri: String?
                        let bytesBase64Encoded: String?
                    }
                    let video: Video?
                }
                let generatedSamples: [Sample]?
            }
            let generateVideoResponse: GenVideo?
        }
        let name: String?
        let done: Bool?
        let response: ResponsePayload?
        let error: OpError?
    }
}

public enum AIVideoToolError: LocalizedError, Equatable, Sendable {
    case invalidPrompt
    case unsupportedParameters(String)
    case invalidJobResponse
    case invalidVideoData
    case generationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPrompt:
            return "请输入视频描述提示词（不超过 4,000 字节）。"
        case .unsupportedParameters(let msg):
            return msg
        case .invalidJobResponse:
            return "服务商未返回有效的视频任务编号，请检查当前模型权限或中转站是否支持视频接口。"
        case .invalidVideoData:
            return "返回的视频文件格式无效（缺少 MP4 ftyp 文件头）或超出预览上限。"
        case .generationFailed(let msg):
            let clean = MultiProviderAIClient.redactSecrets(in: msg)
            return "视频生成失败：\(clean)"
        }
    }
}
