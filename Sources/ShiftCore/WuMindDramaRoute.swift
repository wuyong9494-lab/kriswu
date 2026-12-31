import Foundation

/// A relay and the official service can have the same model name but never share credentials.
public struct WuMindDramaRoute: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let modelID: String
    public let model: AIVideoTool.Model?
    public let relay: Bool

    public static func options(engine: WuMindDramaVideoEngine, ark: String, kling: String,
                               discovered: [AIVideoTool.Model]) -> [Self] {
        var routes: [Self] = []
        if engine == .seedance || engine == .kling {
            let value = (engine == .kling ? kling : ark).trimmingCharacters(in: .whitespacesAndNewlines)
            let id = value.isEmpty ? engine.defaultModelID : value
            routes.append(.init(id: "official", title: "官方直连 · \(id)", modelID: id, model: nil, relay: false))
        }
        for model in AIVideoTool.videoChoices(discovered: discovered) {
            let name = model.id.lowercased()
            let family: WuMindDramaVideoEngine
            if name.contains("kling") { family = .kling }
            else if name.contains("grok") { family = .grok }
            else if name.contains("veo") || name.contains("gemini-omni") { family = .veo3 }
            else if name.contains("seedance") { family = .seedance }
            else { family = .sora2 } // OpenAI-compatible video models, including Wan and MiniMax.
            guard family == engine else { continue }
            let relay = model.requiresOpenAIRelay || model.provider == .openAI
            guard !relay || model.provider == .openAI else { continue }
            let key = (relay ? "relay:" : "vendor:") + model.id
            guard !routes.contains(where: { $0.id == key }) else { continue }
            routes.append(.init(id: key, title: (relay ? "AIHubMix · " : "直连 · ") + model.id,
                                modelID: model.id, model: model, relay: relay))
        }
        return routes
    }
}

/// Stored with the account's project. No credential or signed URL is persisted.
public struct WuMindOwnKlingReceipt: Codable, Hashable, Sendable {
    public private(set) var taskID: String
    public var awaitingTaskID: Bool { taskID.isEmpty }

    public func bindingTask(_ id: String) throws -> Self {
        guard awaitingTaskID else { throw AIVideoToolError.invalidJobResponse }
        var copy = self
        copy.taskID = try KlingOfficialVideoClient.checkedID(id.trimmingCharacters(in: .whitespacesAndNewlines))
        return copy
    }
    public let modelID: String
    public let endpoint: String
    public let imageToVideo: Bool
    public let workID: String
    public let estimatedYuan: Double
    public let ownerID: String
    public let projectID: UUID
    public let shotID: UUID

    public static func endpoint(_ configured: String) -> String? {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? KlingOfficialVideoClient.defaultBaseURL : trimmed
        guard var parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil,
              parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        parts.host = host
        if parts.port == 443 { parts.port = nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.string
    }

    public init(taskID: String, modelID: String, endpoint: String, imageToVideo: Bool, workID: String,
                estimatedYuan: Double, ownerID: String, projectID: UUID, shotID: UUID) {
        self.taskID = taskID
        self.modelID = modelID
        self.endpoint = endpoint
        self.imageToVideo = imageToVideo
        self.workID = workID
        self.estimatedYuan = estimatedYuan
        self.ownerID = ownerID
        self.projectID = projectID
        self.shotID = shotID
    }
}

public extension KlingOfficialVideoClient {
    /// Presets shared by both editors. The provider decides actual availability for the account.
    static let modelIDs = [
        "kling-v3", "kling-v3-omni", "kling-3.0-turbo", "kling-video-o1", "kling-v2-6",
        "kling-v2-5-turbo", "kling-v2-1-master", "kling-v2-1", "kling-v2-master", "kling-v1-6"
    ]

    static func validModelID(_ name: String) -> Bool {
        (1...128).contains(name.utf8.count) && name.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 95 || $0 == 46
        }
    }

    static func isOfficialEndpoint(_ value: String) -> Bool {
        guard let canonical = WuMindOwnKlingReceipt.endpoint(value),
              let parts = URLComponents(string: canonical),
              let host = parts.host, parts.port == nil else { return false }
        let hosts = ["api.klingai.com", "api-beijing.klingai.com", "api-singapore.klingai.com"]
        return hosts.contains(host) && ["", "/v1", "/v1/videos", "/v1/videos/text2video",
            "/v1/videos/image2video", "/v1/videos/omni-video"].contains(parts.percentEncodedPath)
    }

    /// Keep both device keychain entries. A deliberate pair selection never falls back to a single
    /// key when a protected keychain item is unavailable, or vice versa.
    static func selectedCredentials(single: String?, access: String?, secret: String?, preference: String?) -> Config? {
        let single = single?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let access = access?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secret = secret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch preference {
        case "single": return single.isEmpty ? nil : Config(apiKey: single)
        case "pair": return access.isEmpty || secret.isEmpty ? nil : Config(accessKey: access, secretKey: secret)
        case nil, "":
            if !single.isEmpty { return Config(apiKey: single) }
            return access.isEmpty || secret.isEmpty ? nil : Config(accessKey: access, secretKey: secret)
        default: return nil
        }
    }
}

/// Local-only metadata. The original request may have reached the provider even when there
/// is no upstream ID. Do not turn that state into an implicit retry.
public struct WuMindOwnClipReceipt: Codable, Sendable, Equatable {
    public let owner: String
    public let binding: String
    public let model: String
    public let provider: String
    public let mode: String
    public var unifiedVideoAPI = false
    public let endpoint: String
    public let imageToVideo: Bool

    public init(owner: String, binding: String, model: String, provider: String, mode: String, endpoint: String, imageToVideo: Bool) {
        self.owner = owner
        self.binding = binding
        self.model = model
        self.provider = provider
        self.mode = mode
        self.endpoint = endpoint
        self.imageToVideo = imageToVideo
    }

    public func canResume(owner: String, binding: String, endpoint: String, taskID: String?) -> Bool {
        guard let taskID, !taskID.isEmpty, !owner.isEmpty, !binding.isEmpty else { return false }
        return self.owner == owner && self.binding == binding && self.endpoint == WuMindOwnKlingReceipt.endpoint(endpoint)
    }
}
