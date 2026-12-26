import Combine
import Foundation
import SwiftUI
import UIKit
import UserNotifications

@MainActor
extension WuMindStore {
    // MARK: - Stateless Ephemeral Execution (Temporary Chat / PPT Studio / Gemini Voice)

    /// Executes a completion against the currently selected WUMIND channel & model without mutating
    /// `conversations`, disk snapshots, cloud sync, or long-term `memories`.
    func runStatelessChat(
        projectBudget: WuMindProjectBudget? = nil,
        onProjectCost: ((Double) -> Void)? = nil,
        messages: [AIProviderMessage],
        systemPrompt: String?,
        deepThinking: Bool = false,
        overrideModelID: String? = nil,
        includeWarningsInAnswer: Bool = true,
        onReasoningDelta: ((String) -> Void)? = nil,
        onAnswerDelta: ((String) -> Void)? = nil
    ) async throws -> (reasoning: String, answer: String) {
        let activeChannel = channel
        let provider = selectedProvider
        let cleanOverride = overrideModelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        var modelID = (cleanOverride?.isEmpty == false)
            ? cleanOverride!
            : (activeChannel == .managed ? managedSelectedModelID : selectedModelID)

        if activeChannel == .managed {
            guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
            let request = try await managedRequest()
            if cleanOverride?.isEmpty != false {
                if enabledManagedModels.isEmpty {
                    try? await syncManagedGatewayConfig()
                }
                modelID = activeManagedModel?.id
                    ?? enabledManagedModels.first(where: { $0.id == managedSelectedModelID })?.id
                    ?? enabledManagedModels.first?.id
                    ?? "deepseek-chat"
            }
            try validateManagedRequest(request)
            var reasoning = ""
            var answer = ""
            for try await event in WuMindGatewayClient().streamChat(
                gatewayURL: request.gateway,
                userToken: request.token,
                projectBudget: projectBudget,
                modelID: modelID,
                messages: messages,
                systemPrompt: systemPrompt,
                deepThinking: deepThinking,
                sessionTag: "stateless",
                idempotencyKey: projectBudget == nil ? nil : "drama-chat-\(UUID().uuidString)"
            ) {
                try Task.checkCancellation()
                guard managedSessionID == request.sessionID else { throw CancellationError() }
                switch event {
                case .trace: break
                case .reasoning(let d):
                    reasoning += d
                    onReasoningDelta?(reasoning)
                case .content(let d):
                    answer += d
                    onAnswerDelta?(answer)
                case .billing(let b):
                    try validateManagedRequest(request)
                    managedBalanceYuan = b.balanceYuan
                    if b.adminExempt != true { onProjectCost?(b.costYuan) }
                case .warning(let warn):
                    if includeWarningsInAnswer && !warn.isEmpty {
                        answer += "\n\n⚠️ \(warn)"
                        onAnswerDelta?(answer)
                    }
                }
            }
            return (reasoning, answer)
        }

        guard let key = provider.apiKey(), !key.isEmpty else {
            throw DeepSeekChatClient.Failure.missingKey
        }

        if provider == .deepSeek {
            guard let dsModel = DeepSeekChatClient.Model(rawValue: modelID) else { throw MultiProviderAIError.unsupportedModel }
            let dsThinking: DeepSeekChatClient.Thinking = deepThinking ? .deep : .normal
            let dsMessages: [DeepSeekChatClient.Message] = messages.map {
                .init(role: $0.role == .assistant ? .assistant : .user, content: $0.text)
            }
            var reasoning = ""
            var answer = ""
            for try await event in DeepSeekChatClient.streamEvents(
                messages: dsMessages,
                apiKey: key,
                model: dsModel,
                thinking: dsThinking,
                systemPrompt: systemPrompt,
                extendedContext: true
            ) {
                try Task.checkCancellation()
                switch event {
                case .reportedModel: break
                case .reasoning(let d):
                    reasoning += d
                    onReasoningDelta?(reasoning)
                case .content(let d):
                    answer += d
                    onAnswerDelta?(answer)
                }
            }
            markModelSmokePassed(.deepSeek, modelID: modelID, host: "api.deepseek.com", endpointPath: "/chat/completions", latencyMs: nil)
            return (reasoning, answer)
        }

        guard let mp = provider.multiProvider else {
            throw DeepSeekChatClient.Failure.network
        }
        let modelObj = AIProviderModel(id: modelID, displayName: modelID, supportsTextChat: true)
        let startedAt = Date()
        do {
            let diagnosed = try await MultiProviderAIClient().sendDetailedDiagnosed(
                provider: mp,
                model: modelObj,
                apiKey: key,
                messages: messages,
                deepThinking: deepThinking,
                baseURL: AIProviderEndpoints.baseURL(for: mp),
                systemPrompt: systemPrompt
            )
            let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            markModelSmokePassed(provider, modelID: modelID, host: diagnosed.host, endpointPath: diagnosed.endpointPath, latencyMs: elapsedMs)
            let r = diagnosed.reply.reasoning ?? ""
            let a = diagnosed.reply.answer
            if !r.isEmpty { onReasoningDelta?(r) }
            if !a.isEmpty { onAnswerDelta?(a) }
            return (r, a)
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
    }

    var recentVoiceTurns: [WuMindTurn] {
        let recent = (activeConversation?.turns ?? []).reversed().lazy
            .filter { $0.state == .complete && !$0.answer.isEmpty }.prefix(6)
        return Array(recent.reversed())
    }

    /// Builds multimodal seed context from the active conversation and pending attachments
    /// so full-screen voice can seamlessly follow up on already-uploaded images, PDFs, or chats.
    func voiceSeedContext(includeImages: Bool = true) -> (
        recentMessages: [AIProviderMessage],
        attachmentSummary: String?,
        nativeImages: [AIProviderMessage.ImageAttachment],
        priorTurnCount: Int,
        attachmentCount: Int
    ) {
        let tail = recentVoiceTurns
        var msgs: [AIProviderMessage] = []
        for t in tail {
            var qText = t.question
            if let names = t.attachmentNames, !names.isEmpty {
                qText = "[已附带文件：\(names.joined(separator: "、"))]\n" + qText
            }
            msgs.append(AIProviderMessage(role: .user, text: String(qText.prefix(2_400))))
            msgs.append(AIProviderMessage(role: .assistant, text: String(t.answer.prefix(3_000))))
        }
        let items = pendingAttachments
        var docBlocks: [String] = []
        var images: [AIProviderMessage.ImageAttachment] = []
        for item in items {
            let doc = item.document
            if includeImages, let img = doc.makeAIImageAttachment() {
                images.append(img)
            }
            let body = String(doc.extractedText.prefix(3_000))
            docBlocks.append("【当前对话框已附加文件：\(doc.filename)（\(doc.summaryBadge)）】\n\(body)")
        }
        let summary = docBlocks.isEmpty ? nil : docBlocks.joined(separator: "\n\n")
        return (msgs, summary, images, tail.count, items.count)
    }

    /// Commits a completed full-screen Gemini Live Voice Q&A turn into the active conversation
    /// so the user can seamlessly continue typing, uploading files, or asking follow-up questions.
    func appendCompletedVoiceExchange(question: String, answer: String, realtimeModel: String? = nil, realtimeRoute: String? = nil) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !a.isEmpty else { return }
        let convoID = ensureActiveConversation(initialPrompt: q)
        let attachedNames = pendingAttachments.isEmpty ? nil : pendingAttachments.map(\.document.filename)
        var turn = WuMindTurn(
            id: UUID(),
            question: q,
            modelLabel: "\(realtimeModel ?? activeModelDisplayName) · 语音",
            provider: realtimeModel == nil ? activeProviderForDisplay : .openAI,
            isDeepThinking: false,
            state: .complete,
            attachmentNames: attachedNames,
            actualChannelLabel: realtimeRoute ?? activeDataDestinationLabel
        )
        turn.answer = a
        appendTurn(turn, to: convoID)
        flushSave()
    }

    // MARK: - Cross-Model Shared Materials, Pre-Flight Cost & Dual-Model Comparison / Cross-Review

    struct ComparisonTarget: Identifiable, Equatable, Hashable {
        let id: String
        let channel: WuMindChannel
        let provider: WuMindProvider
        let modelID: String
        let displayName: String
        let channelLabel: String
        let priceNote: String?
    }

    func destinationLabel(for targetChannel: WuMindChannel, provider targetProvider: WuMindProvider) -> String {
        if targetChannel == .managed {
            let host = URL(string: gatewayBaseURL)?.host ?? "未配置网关"
            return "Yong 托管网关 (\(host))"
        }
        if let ext = targetProvider.multiProvider,
           let customHost = AIProviderEndpoints.displayHost(for: ext), !customHost.isEmpty {
            return "\(targetProvider.displayName) 自定义中转 (\(customHost))"
        }
        switch targetProvider {
        case .deepSeek: return "DeepSeek 官方 (api.deepseek.com)"
        case .openAI: return "OpenAI 官方 (api.openai.com)"
        case .gemini: return "Google Gemini (generativelanguage.googleapis.com)"
        case .claude: return "Anthropic Claude (api.anthropic.com)"
        case .grok: return "xAI Grok (api.x.ai)"
        }
    }

    /// Archives staged attachments into the active conversation's persistent `sharedMaterials`
    /// so switching to ANY other model on subsequent turns or cross-review NEVER requires re-uploading.
    func archiveAttachmentsToActiveConversation(_ attachments: [WuMindAttachment], initialPrompt: String) {
        guard !attachments.isEmpty else { return }
        let convoID = ensureActiveConversation(initialPrompt: initialPrompt)
        guard let idx = conversations.firstIndex(where: { $0.id == convoID }) else { return }
        let incoming = attachments.map { item in
            WuMindThreadMaterial(
                filename: item.document.filename,
                summaryBadge: item.document.summaryBadge,
                extractedText: item.document.extractedText,
                byteCount: item.document.byteCount
            )
        }
        let merged = WuMindMultiModelEngine.mergeThreadMaterials(
            existing: conversations[idx].sharedMaterials ?? [],
            incoming: incoming
        )
        conversations[idx].sharedMaterials = merged
        conversations[idx].updatedAt = Date()
        scheduleSave()
    }

    func removeSharedMaterial(_ materialID: UUID, from conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        var list = conversations[idx].sharedMaterials ?? []
        list.removeAll { $0.id == materialID }
        conversations[idx].sharedMaterials = list.isEmpty ? nil : list
        scheduleSave()
    }

    /// Computes live pre-flight token/cost estimate before sending high-cost tasks (long docs, deep thinking, agent).
    func preFlightEstimate(draftText: String, historyTokens: Int) -> WuMindCostTransparency.PreFlightEstimate {
        let pendingChars = pendingAttachments.reduce(0) { $0 + $1.document.extractedText.count }
        let sharedChars = (activeConversation?.sharedMaterials ?? []).reduce(0) { $0 + $1.extractedText.count }
        let inPer1K = (activeManagedModel?.inputPricePerMillion ?? 4.0) / 1_000.0
        let outPer1K = (activeManagedModel?.outputPricePerMillion ?? 12.0) / 1_000.0
        return WuMindCostTransparency.estimatePreFlight(
            promptText: draftText,
            attachmentChars: pendingChars,
            sharedMaterialChars: sharedChars,
            historyTokens: historyTokens,
            isDeepThinking: deepThinking && activeSupportsDeepThinking,
            isAgentMode: agentModeEnabled,
            agentCapYuan: preferences.agentMaxCostYuanPerRun,
            isManagedChannel: channel == .managed,
            inputYuanPer1K: inPer1K,
            outputYuanPer1K: outPer1K
        )
    }

    /// Lists all other ready models (across configured Own-API providers & enabled Managed Gateway models)
    /// for 1-tap same-question side-by-side comparison or cross-review.
    func availableComparisonTargets(excludingModelLabel: String) -> [ComparisonTarget] {
        var targets: [ComparisonTarget] = []
        var seenIDs: Set<String> = []

        if channel == .managed && hasGatewayURL {
            for item in enabledManagedModels {
                let p = WuMindProvider(rawValue: item.provider) ?? .openAI
                let key = "managed:\(item.id)"
                guard !seenIDs.contains(key) else { continue }
                seenIDs.insert(key)
                let note = String(format: "约 ¥%.3f/1K 输入", item.inputPricePerMillion / 1_000.0)
                targets.append(ComparisonTarget(
                    id: key,
                    channel: .managed,
                    provider: p,
                    modelID: item.id,
                    displayName: item.displayName,
                    channelLabel: destinationLabel(for: .managed, provider: p),
                    priceNote: note
                ))
            }
        }

        for provider in WuMindProvider.allCases where provider.hasKey {
            let options = models(for: provider).filter { $0.capability == .chat }
            let primaryChoice: (id: String, name: String)
            if let first = options.first {
                primaryChoice = (first.id, first.displayName)
            } else if provider == .deepSeek {
                primaryChoice = (DeepSeekChatClient.Model.pro.rawValue, "DeepSeek V4 Pro")
            } else {
                continue
            }
            let key = "own:\(provider.rawValue):\(primaryChoice.id)"
            guard !seenIDs.contains(key) else { continue }
            seenIDs.insert(key)
            targets.append(ComparisonTarget(
                id: key,
                channel: .ownAPI,
                provider: provider,
                modelID: primaryChoice.id,
                displayName: primaryChoice.name,
                channelLabel: destinationLabel(for: .ownAPI, provider: provider),
                priceNote: "自带 API · 零加价"
            ))
        }

        // Put different models first so comparing two distinct vendors is always 1 tap away.
        return targets.sorted { lhs, rhs in
            let lSame = excludingModelLabel.localizedCaseInsensitiveContains(lhs.displayName)
            let rSame = excludingModelLabel.localizedCaseInsensitiveContains(rhs.displayName)
            if lSame != rSame { return !lSame }
            return lhs.displayName < rhs.displayName
        }
    }

    /// Runs a second model on an existing completed turn for either structured Cross-Review (consensus + divergence)
    /// or Independent Side-by-Side Comparison, reusing the thread's full shared materials without re-uploading.
    func runModelComparison(
        conversationID: UUID,
        turnID: UUID,
        mode: WuMindComparisonResult.Mode,
        target: ComparisonTarget
    ) async throws -> WuMindComparisonResult {
        guard let convo = conversations.first(where: { $0.id == conversationID }),
              let turn = convo.turns.first(where: { $0.id == turnID }) else {
            throw DeepSeekChatClient.Failure.network
        }

        let sharedBlock = WuMindMultiModelEngine.formattedSharedMaterialsBlock(materials: convo.sharedMaterials ?? [])
        let baseSystem = composedSystemPrompt(conversationID: conversationID, includeAgentDirective: false, isTemporaryChat: false)

        let sysPrompt: String
        let messages: [AIProviderMessage]
        switch mode {
        case .crossReview:
            let reviewDirective = WuMindMultiModelEngine.crossReviewSystemPrompt(
                primaryModel: turn.modelLabel,
                reviewerModel: target.displayName
            )
            sysPrompt = [baseSystem, reviewDirective].compactMap { $0 }.joined(separator: "\n\n")
            let userPayload = WuMindMultiModelEngine.crossReviewUserPrompt(
                question: turn.question,
                primaryModel: turn.modelLabel,
                primaryAnswer: turn.answer,
                sharedMaterialsBlock: sharedBlock
            )
            messages = [AIProviderMessage(role: .user, text: userPayload)]
        case .independentCompare:
            let indDirective = WuMindMultiModelEngine.independentCompareSystemPrompt(reviewerModel: target.displayName)
            sysPrompt = [baseSystem, indDirective].compactMap { $0 }.joined(separator: "\n\n")
            var historyMsgs: [AIProviderMessage] = []
            let recent = convo.turns.reversed().lazy.filter {
                $0.id != turnID && $0.state == .complete && !$0.answer.isEmpty
            }.prefix(6)
            for prior in recent.reversed() {
                historyMsgs.append(.init(role: .user, text: String(prior.question.prefix(1_800))))
                historyMsgs.append(.init(role: .assistant, text: String(prior.answer.prefix(2_400))))
            }
            historyMsgs.append(.init(role: .user, text: turn.question))
            messages = Array(historyMsgs.suffix(12))
        }

        var answer = ""
        var promptTok: Int? = nil
        var completionTok: Int? = nil
        var costY: Double? = nil

        if target.channel == .managed {
            guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
            let request = try await managedRequest()
            for try await event in WuMindGatewayClient().streamChat(
                gatewayURL: request.gateway,
                userToken: request.token,
                modelID: target.modelID,
                messages: messages,
                systemPrompt: sysPrompt,
                deepThinking: false,
                sessionTag: "compare-\(mode.rawValue)"
            ) {
                try Task.checkCancellation()
                guard managedSessionID == request.sessionID else { throw CancellationError() }
                switch event {
                case .trace: break
                case .reasoning: break
                case .content(let d): answer += d
                case .billing(let b):
                    try validateManagedRequest(request)
                    managedBalanceYuan = b.balanceYuan
                    promptTok = b.promptTokens
                    completionTok = b.completionTokens
                    costY = b.costYuan
                case .warning(let warn):
                    if !warn.isEmpty { answer += "\n⚠️ \(warn)" }
                }
            }
        } else {
            guard let key = target.provider.apiKey(), !key.isEmpty else {
                throw DeepSeekChatClient.Failure.missingKey
            }
            if target.provider == .deepSeek {
                guard let dsModel = DeepSeekChatClient.Model(rawValue: target.modelID) else { throw MultiProviderAIError.unsupportedModel }
                let dsMsgs: [DeepSeekChatClient.Message] = messages.map {
                    .init(role: $0.role == .assistant ? .assistant : .user, content: $0.text)
                }
                for try await event in DeepSeekChatClient.streamEvents(
                    messages: dsMsgs,
                    apiKey: key,
                    model: dsModel,
                    thinking: .normal,
                    systemPrompt: sysPrompt,
                    extendedContext: true
                ) {
                    try Task.checkCancellation()
                    if case .content(let d) = event { answer += d }
                }
            } else if let mp = target.provider.multiProvider {
                let modelObj = AIProviderModel(id: target.modelID, displayName: target.displayName, supportsTextChat: true)
                let diagnosed = try await MultiProviderAIClient().sendDetailedDiagnosed(
                    provider: mp,
                    model: modelObj,
                    apiKey: key,
                    messages: messages,
                    deepThinking: false,
                    baseURL: AIProviderEndpoints.baseURL(for: mp),
                    systemPrompt: sysPrompt
                )
                answer = diagnosed.reply.answer
            }
        }

        let cleanAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAnswer.isEmpty else { throw DeepSeekChatClient.Failure.network }

        let result = WuMindComparisonResult(
            mode: mode,
            providerRaw: target.provider.rawValue,
            modelID: target.modelID,
            modelLabel: target.displayName,
            channelLabel: target.channelLabel,
            answer: cleanAnswer,
            promptTokens: promptTok,
            completionTokens: completionTok,
            costYuan: costY
        )

        mutateTurn(conversationID: conversationID, turnID: turnID, persist: true) { item in
            var list = item.comparisons ?? []
            list.append(result)
            item.comparisons = list
        }
        return result
    }

    func adoptComparison(conversationID: UUID, turnID: UUID, comparisonID: UUID) {
        mutateTurn(conversationID: conversationID, turnID: turnID, persist: true) { item in
            guard var list = item.comparisons else { return }
            for idx in list.indices {
                list[idx].adopted = (list[idx].id == comparisonID)
            }
            item.comparisons = list
        }
    }
}

#if DEBUG
@MainActor
final class WuMindFrameProbe: NSObject {
    private var displayLink: CADisplayLink?
    private var previous: CFTimeInterval?
    let batchedBaseline: Bool
    private var followChecks = 0
    private var scrollRequests = 0

    init(batchedBaseline: Bool) {
        self.batchedBaseline = batchedBaseline
        super.init()
    }

    func recordFollowCheck(requestedScroll: Bool) {
        followChecks += 1
        if requestedScroll { scrollRequests += 1 }
    }

    private var frameCount = 0
    private var slowFrames = 0
    private var longest = 0.0

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(sample(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func sample(_ link: CADisplayLink) {
        defer { previous = link.timestamp }
        guard let previous else { return }
        let gap = link.timestamp - previous
        frameCount += 1
        longest = max(longest, gap)
        if gap > 1.5 * (link.targetTimestamp - link.timestamp) { slowFrames += 1 }
    }

    func finish(firstBodyMs: Int?, bytes: Int) -> String {
        displayLink?.invalidate()
        displayLink = nil
        return "firstBodyMs=\(firstBodyMs ?? -1) slowFrames=\(slowFrames)/\(frameCount) longestMs=\(Int(longest * 1000)) bytes=\(bytes) followChecks=\(followChecks) scrollRequests=\(scrollRequests)"
    }
}
#endif
