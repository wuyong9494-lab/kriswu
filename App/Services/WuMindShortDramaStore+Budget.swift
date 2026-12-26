import Foundation

/// Script generation knows the next episode's ID before a model returns its story.
@MainActor
final class WuMindDraftBudget {
    let projectID: UUID
    let cap: Double?
    var spent: Double

    init(current: WuMindShortDramaProject, reuseBlank: Bool) {
        let reuse = reuseBlank && current.shots.isEmpty
        projectID = reuse ? current.id : UUID()
        cap = current.budgetCapYuan
        spent = reuse ? current.actualSpentYuan : 0
    }

    func apply(to project: inout WuMindShortDramaProject) {
        if project.seriesID == project.id { project.seriesID = projectID }
        project.id = projectID
        project.budgetCapYuan = cap
        project.actualSpentYuan = spent
    }
}

@MainActor
extension WuMindShortDramaStore {
    private var currentBudgetStatus: WuMindProjectBudgetStatus? {
        let store = WuMindStore.shared
        guard store.channel == .managed, let status = remoteBudget,
              status.projectID == project.id, budgetSession == store.managedSessionID,
              budgetGateway == store.gatewayBaseURL, budgetAccount == store.managedAccountID else { return nil }
        return status
    }

    // Local costs already overlap server settlements. Summing the two would charge the same shot twice.
    var shownSpentYuan: Double { max(project.actualSpentYuan, currentBudgetStatus?.spentYuan ?? 0) }
    var remoteReservedYuan: Double { currentBudgetStatus?.reservedYuan ?? 0 }

    func projectBudget(draft: WuMindDraftBudget? = nil) throws -> WuMindProjectBudget {
        guard !isUpdatingBudget else { throw WuMindGatewayClient.GatewayError.budgetRejected(.changed) }
        if let draft {
            return try WuMindProjectBudget(projectID: draft.projectID, capYuan: draft.cap, priorYuan: draft.spent)
        }
        return try WuMindProjectBudget(projectID: project.id, capYuan: project.budgetCapYuan, priorYuan: project.actualSpentYuan)
    }

    private func acceptProjectBudget(_ status: WuMindProjectBudgetStatus, explicit: Bool) {
        let store = WuMindStore.shared
        guard status.projectID == project.id, status.revision >= (currentBudgetStatus?.revision ?? 0) else { return }
        remoteBudget = status
        budgetGateway = store.gatewayBaseURL
        budgetAccount = store.managedAccountID
        budgetSession = store.managedSessionID
        guard status.revision > 0, status.capYuan != project.budgetCapYuan else { return }
        guard explicit else {
            lastError = "云端预算与本机不同，请同步后确认。"
            return
        }
        project.budgetCapYuan = status.capYuan
        project.updatedAt = Date()
        persistProject()
    }

    /// Background reads never register guest accounts or change a user's chosen cap.
    func refreshProjectBudget(showError: Bool = false) async {
        let store = WuMindStore.shared
        guard !isUpdatingBudget, store.channel == .managed else { return }
        guard let token = store.managedSessionToken, !token.isEmpty else {
            if showError { lastError = "请先登录原账号，再同步本集预算。" }
            return
        }
        let pid = project.id, gateway = store.gatewayBaseURL, session = store.managedSessionID
        let account = store.managedAccountID
        let run = UUID()
        budgetRead = run
        func current() -> Bool {
            !Task.isCancelled && budgetRead == run && project.id == pid && !isUpdatingBudget &&
            store.channel == .managed && session == store.managedSessionID && gateway == store.gatewayBaseURL &&
            store.managedSessionToken == token && store.managedAccountID == account
        }
        do {
            let status = try await WuMindGatewayClient().projectBudgetStatus(
                gatewayURL: gateway, userToken: token, projectID: pid)
            guard current() else { return }
            acceptProjectBudget(status, explicit: showError)
            if showError {
                lastError = nil
                lastNotice = status.revision > 0 ? "已同步本集预算和待结算金额。" : "云端尚无本集账单，保留本机预算。"
            }
        } catch {
            if current(), showError { lastError = "未能同步预算。\(error.localizedDescription)" }
        }
    }

    func setBudgetCapYuan(_ cap: Double?) {
        setBudgetThenProduce(cap, start: {})
    }

    /// User-initiated only. Any stale revision or unverified response prevents follow-up production.
    func setBudgetThenProduce(_ cap: Double?, start: @escaping @MainActor () -> Void) {
        let store = WuMindStore.shared
        guard !isUpdatingBudget else { return }
        let desired: WuMindProjectBudget
        do {
            desired = try WuMindProjectBudget(projectID: project.id, capYuan: cap, priorYuan: project.actualSpentYuan)
        } catch { lastError = error.localizedDescription; return }
        if store.channel != .managed {
            project.budgetCapYuan = desired.capYuan
            project.updatedAt = Date()
            persistProject()
            lastNotice = "已保存本机预算。自有通道按服务商账单结算。"
            start()
            return
        }
        guard let token = store.managedSessionToken, !token.isEmpty else {
            lastError = "请先登录，再确认项目预算。"
            return
        }
        let pid = project.id, session = store.managedSessionID, gateway = store.gatewayBaseURL
        let account = store.managedAccountID, savedCap = project.budgetCapYuan
        let seenRevision = currentBudgetStatus?.revision
        let run = UUID()
        budgetRead = run
        isUpdatingBudget = true
        lastError = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.budgetRead == run { self.isUpdatingBudget = false } }
            @MainActor func current() -> Bool {
                !Task.isCancelled && self.budgetRead == run && self.project.id == pid && store.channel == .managed &&
                session == store.managedSessionID && gateway == store.gatewayBaseURL && account == store.managedAccountID &&
                token == store.managedSessionToken
            }
            let client = WuMindGatewayClient()
            do {
                let prior = try await client.projectBudgetStatus(gatewayURL: gateway, userToken: token, projectID: pid)
                guard current() else { return }
                guard savedCap == self.project.budgetCapYuan,
                      prior.revision == 0 || prior.capYuan == savedCap,
                      seenRevision == nil || seenRevision == prior.revision else {
                    self.acceptProjectBudget(prior, explicit: false)
                    throw WuMindGatewayClient.GatewayError.budgetRejected(.changed)
                }
                let updated: WuMindProjectBudgetStatus
                if prior.revision > 0, desired.capMicros == prior.capMicros {
                    updated = prior
                } else {
                    updated = try await client.updateProjectBudget(gatewayURL: gateway, userToken: token,
                        budget: desired, expectedRevision: prior.revision)
                }
                guard current() else { return }
                self.acceptProjectBudget(updated, explicit: true)
                self.isUpdatingBudget = false
                self.lastNotice = cap.map { String(format: "本集预算 ¥%.2f，预计超出时将暂停。", $0) } ?? "已取消本集预算上限。"
                Haptics.tap()
                start()
            } catch {
                if current() { self.lastError = "预算尚未确认，未启动拍摄。\(error.localizedDescription)" }
            }
        }
    }

    func clearCloudAudioCache() async {
        let store = WuMindStore.shared
        guard !isClearingAudioCache else { return }
        speechCache.removeAllObjects()
        guard let token = store.managedSessionToken, !token.isEmpty else {
            lastError = "本机临时缓存已清除。请登录原账号再清除云端缓存。"
            return
        }
        let session = store.managedSessionID, gateway = store.gatewayBaseURL
        let account = store.managedAccountID
        func current() -> Bool {
            !Task.isCancelled && session == store.managedSessionID && gateway == store.gatewayBaseURL &&
            account == store.managedAccountID && token == store.managedSessionToken
        }
        isClearingAudioCache = true
        defer { isClearingAudioCache = false }
        do {
            let count = try await WuMindGatewayClient().clearAudioCache(gatewayURL: gateway, userToken: token)
            guard current() else { return }
            speechCache.removeAllObjects()
            lastError = nil
            lastNotice = "已清除本机临时缓存和 \(count) 条云端语音缓存，项目音轨与账单仍保留。"
        } catch {
            if current() { lastError = "本机临时缓存已清除，云端未确认删除。\(error.localizedDescription)" }
        }
    }

    func runDramaChat(
        _ store: WuMindStore, draft: WuMindDraftBudget? = nil,
        messages: [AIProviderMessage], systemPrompt: String?, deepThinking: Bool = false,
        overrideModelID: String? = nil, includeWarningsInAnswer: Bool = true,
        onReasoningDelta: ((String) -> Void)? = nil, onAnswerDelta: ((String) -> Void)? = nil
    ) async throws -> (reasoning: String, answer: String) {
        let pid = project.id, session = store.managedSessionID, channel = store.channel
        let budget = try channel == .managed ? projectBudget(draft: draft) : nil
        let result = try await store.runStatelessChat(
            projectBudget: budget, onProjectCost: { [weak self] amount in
                guard let self, self.project.id == pid, session == store.managedSessionID,
                      amount.isFinite, amount > 0 else { return }
                if let draft { draft.spent += amount }
                if draft == nil || draft?.projectID == pid { self.recordActualSpendYuan(amount) }
            },
            messages: messages, systemPrompt: systemPrompt, deepThinking: deepThinking,
            overrideModelID: overrideModelID, includeWarningsInAnswer: includeWarningsInAnswer,
            onReasoningDelta: onReasoningDelta, onAnswerDelta: onAnswerDelta)
        try Task.checkCancellation()
        guard project.id == pid, store.managedSessionID == session, store.channel == channel else {
            throw CancellationError()
        }
        return result
    }
}
