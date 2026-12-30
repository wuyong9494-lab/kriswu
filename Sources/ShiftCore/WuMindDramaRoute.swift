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
        for model in AIVideoTool.availableBuiltInModels(openAIUsesRelay: true) + discovered {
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
    public let taskID: String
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
