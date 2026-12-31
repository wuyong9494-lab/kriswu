import CryptoKit
import Foundation

/// Ephemeral request settings. Only the receipt, never the provider credential,
/// goes to the work index. The same model ID may have several different owners.
struct YongOwnVideoRoute: Sendable {
    let modelID: String
    let provider: String
    let endpoint: String
    let mode: String
    let model: AIVideoTool.Model?
    private let apiKey: String
    private let kling: KlingOfficialVideoClient.Config?

    var label: String {
        if provider == "kling" { return "可灵 · " + mode }
        return AIProviderToolHTTP.isOpenAICompatibleRelay(endpoint) ? "AIHubMix" : (model?.provider.displayName ?? provider)
    }

    @MainActor
    static func resolve(model: AIVideoTool.Model?, klingID: String?) -> Self? {
        if let klingID {
            let drama = WuMindShortDramaStore.shared
            guard drama.klingIssue(model: klingID) == nil,
                  let endpoint = WuMindOwnKlingReceipt.endpoint(drama.klingBaseURL) else { return nil }
            let config = drama.klingConfig(model: klingID, endpoint: endpoint)
            return Self(modelID: klingID, provider: "kling", endpoint: endpoint, mode: config.mode,
                        model: nil, apiKey: "", kling: config)
        }
        guard let model else { return nil }
        let key: String
        let base: String
        if model.requiresOpenAIRelay {
            guard let relay = AIProviderEndpoints.resolvedAIHubMixConnection(), relay.isSafeAggregatorHost else { return nil }
            key = relay.apiKey
            base = relay.baseURL
        } else {
            let configured = AIProviderEndpoints.baseURL(for: model.provider)
            guard let personal = Keychain.providerChatAPIKey(model.provider, baseURL: configured) else { return nil }
            key = personal
            base = configured ?? model.provider.defaultBaseURLString
        }
        guard let endpoint = WuMindOwnKlingReceipt.endpoint(base) else { return nil }
        return Self(modelID: model.id, provider: model.provider.rawValue, endpoint: endpoint,
                    mode: model.protocolKind.rawValue, model: model, apiKey: key, kling: nil)
    }

    func binding(_ work: String) -> String {
        let keys: [String]
        if let kling {
            keys = kling.apiKey.isEmpty ? [kling.accessKey, kling.secretKey] : [kling.apiKey]
        } else { keys = [apiKey] }
        let value = ([work, provider, endpoint, mode, modelID] + keys).joined(separator: "\u{0}")
        return Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    func run(prompt: String, aspect: AIVideoTool.AspectRatio, duration: Int, resolution: AIVideoTool.Resolution,
             firstFrame: String?, recovery: (WuMindOwnClipReceipt, String)?,
             progress: @escaping @Sendable (AIVideoTool.ProgressUpdate) async -> Void) async throws -> Data {
        if let kling {
            let client = KlingOfficialVideoClient()
            if let (origin, id) = recovery {
                return try await client.resume(taskID: id, imageToVideo: origin.imageToVideo, config: kling, onProgress: progress)
            }
            return try await client.generate(prompt: prompt, aspectRatio: aspect, durationSeconds: duration,
                referenceImageBase64: firstFrame, config: kling, onProgress: progress)
        }
        guard let model else { throw MultiProviderAIError.invalidRequest }
        let client = AIVideoTool()
        if let (origin, id) = recovery {
            return try await client.resume(model: model, apiKey: apiKey, taskID: id, baseURL: endpoint,
                                           unifiedVideoAPI: origin.unifiedVideoAPI, onProgress: progress)
        }
        let options = AIVideoTool.Options(aspectRatio: aspect, durationSeconds: duration,
                                          resolution: resolution, customBaseURL: endpoint)
        return try await client.generate(model: model, apiKey: apiKey, prompt: prompt, options: options, onProgress: progress)
    }
}

@MainActor
extension AIVideoStudioSessionStore {
    func startOwnClip(route: YongOwnVideoRoute, prompt: String, aspect: AIVideoTool.AspectRatio,
                      duration: Int, resolution: AIVideoTool.Resolution, firstFrame: String?, key: String) {
        guard !isGenerating, WuMindStore.shared.channel == .ownAPI else { return }
        guard !prompt.isEmpty, prompt.utf8.count <= AIVideoTool.maxPromptBytes else {
            errorMessage = "镜头描述为空或过长，请精简后重试。"
            return
        }
        let works = WuMindWorksStore.shared
        let work = works.recordSubmittedTask(workType: .video, title: String(prompt.prefix(40)), prompt: prompt,
            modelID: route.modelID, params: ["seconds": "\(duration)", "aspect": aspect.rawValue,
                "channel": "own_api", "studio": "single_clip", "provider": route.label,
                "resolution": resolution.rawValue, "charge": "provider"],
            status: "queued", progress: 5, idempotencyKey: key, syncToCloud: false)
        let receipt = WuMindOwnClipReceipt(owner: work.ownerID, binding: route.binding(work.id),
            model: route.modelID, provider: route.provider, mode: route.mode, endpoint: route.endpoint,
            imageToVideo: firstFrame?.isEmpty == false)
        guard works.prepareOwnClip(id: work.id, receipt: receipt) else {
            errorMessage = "未能保存任务记录，已停止提交。请检查设备存储空间。"
            works.failWork(id: work.id, errorMessage: errorMessage ?? "", syncToCloud: false)
            return
        }
        runOwnClip(route: route, work: work, aspect: aspect, duration: duration,
                   resolution: resolution, firstFrame: firstFrame, recovery: nil)
    }

    func resumeOwnClip(_ work: WuMindLocalWork) {
        guard !isGenerating, WuMindStore.shared.channel == .ownAPI, work.isInProgress,
              let receipt = work.ownClipReceipt, work.ownerID == WuMindWorksStore.shared.currentOwnerID else { return }
        guard let id = work.upstreamJobID, !id.isEmpty else {
            errorMessage = "尚未收到任务号。请在服务商核对提交和账单，确认前不要重新生成。"
            return
        }
        let model: AIVideoTool.Model?
        if receipt.provider == "kling" {
            model = nil
        } else {
            guard let provider = AIProvider(rawValue: receipt.provider),
                  let kind = AIVideoTool.ProtocolKind(rawValue: receipt.mode) else { return }
            model = .init(id: receipt.model, displayName: receipt.model, provider: provider, subtitle: "",
                requiresOpenAIRelay: provider == .openAI && AIProviderToolHTTP.isOpenAICompatibleRelay(receipt.endpoint),
                protocolKind: kind)
        }
        guard let route = YongOwnVideoRoute.resolve(model: model, klingID: receipt.provider == "kling" ? receipt.model : nil),
              receipt.canResume(owner: work.ownerID, binding: route.binding(work.id), endpoint: route.endpoint, taskID: id),
              let aspect = AIVideoTool.AspectRatio(rawValue: work.params["aspect"] ?? ""),
              let duration = Int(work.params["seconds"] ?? ""),
              let resolution = AIVideoTool.Resolution(rawValue: work.params["resolution"] ?? "") else {
            errorMessage = "请恢复 \(receipt.model) 提交时的服务商、地址、画质档位和凭据。原任务仍保留。"
            return
        }
        runOwnClip(route: route, work: work, aspect: aspect, duration: duration, resolution: resolution,
                   firstFrame: nil, recovery: (receipt, id))
    }

    private func runOwnClip(route: YongOwnVideoRoute, work: WuMindLocalWork, aspect: AIVideoTool.AspectRatio,
                            duration: Int, resolution: AIVideoTool.Resolution, firstFrame: String?,
                            recovery: (WuMindOwnClipReceipt, String)?) {
        let works = WuMindWorksStore.shared
        errorMessage = nil
        isGenerating = true
        activeJobID = recovery?.1
        activeWorkID = work.id
        progress = .init(stage: recovery == nil ? "正在提交视频任务…" : "正在查询原任务…", percent: 5, elapsedSeconds: 0)
        let started = Date()
        generateTask?.cancel()
        generateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeWorkID == work.id && !Task.isCancelled {
                    self.activeWorkID = nil
                    self.isGenerating = false
                    self.progress = nil
                    self.generateTask = nil
                }
            }
            guard !Task.isCancelled, self.activeWorkID == work.id, works.currentOwnerID == work.ownerID,
                  WuMindStore.shared.channel == .ownAPI else { return }
            do {
                let data = try await route.run(prompt: work.prompt, aspect: aspect, duration: duration, resolution: resolution,
                                               firstFrame: firstFrame, recovery: recovery) { [weak self] update in
                    await self?.receiveOwnUpdate(update, work: work)
                }
                guard self.activeWorkID == work.id, !Task.isCancelled, works.currentOwnerID == work.ownerID else { return }
                guard let saved = works.completeWork(id: work.id, assetData: data, assetMime: "video/mp4", assetExtension: "mp4"),
                      let file = works.localAssetURL(for: saved) else {
                    throw AIVideoToolError.generationFailed("无法保存成片，请检查设备存储空间。")
                }
                self.clips.insert(.init(prompt: work.prompt, modelName: route.modelID, aspect: aspect,
                    duration: duration, fileURL: file, elapsedSeconds: Date().timeIntervalSince(started)), at: 0)
                Haptics.success()
            } catch {
                guard self.activeWorkID == work.id, !Task.isCancelled, works.currentOwnerID == work.ownerID else { return }
                let status = (error as? AIProviderToolDiagnosticError)?.statusCode
                let rejected = self.activeJobID == nil && (status.map { [400, 401, 403, 404, 422, 429].contains($0) } == true
                    || error as? MultiProviderAIError == .invalidCredential || error as? MultiProviderAIError == .invalidRequest)
                let message: String
                if let refusal = error as? KlingOfficialVideoClient.SubmissionFailure {
                    message = refusal.localizedDescription
                    works.failWork(id: work.id, errorMessage: message, syncToCloud: false)
                } else if rejected || error is KlingOfficialVideoClient.TaskFailure {
                    message = "服务商未完成任务。请核对模型权限、凭据、可用额度与所选区域。"
                    works.failWork(id: work.id, errorMessage: message, syncToCloud: false)
                } else {
                    message = self.activeJobID == nil ? "未收到任务号。请先核对服务商的提交记录和账单。" :
                        "任务号已保存。检查网络或设备空间，再点「恢复进度」查询下载。"
                    works.markStatusUnconfirmed(id: work.id, upstreamJobID: self.activeJobID, message: message)
                }
                self.errorMessage = message
                Haptics.warning()
            }
        }
    }

    private func receiveOwnUpdate(_ update: AIVideoTool.ProgressUpdate, work: WuMindLocalWork) {
        let works = WuMindWorksStore.shared
        guard works.currentOwnerID == work.ownerID else { return }
        if let id = update.jobID, !id.isEmpty, activeJobID != id {
            works.recordOwnJob(id: work.id, taskID: id, unifiedAPI: update.unifiedVideoAPI)
        }
        guard activeWorkID == work.id, !Task.isCancelled else { return }
        progress = update
        if let id = update.jobID, !id.isEmpty { activeJobID = id }
        if let percent = update.percent {
            works.updateProgress(id: work.id, status: "in_progress", progress: percent, upstreamJobID: update.jobID)
        }
    }
}
