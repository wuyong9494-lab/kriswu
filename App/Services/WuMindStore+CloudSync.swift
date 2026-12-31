import Combine
import Foundation
import SwiftUI
import UIKit
import UserNotifications

@MainActor
extension WuMindStore {
    // MARK: - Cross-Device Zero-Knowledge Encrypted Cloud Sync, Pairing & Cloud Cron Pull

    private struct SyncVaultPayload: Codable {
        var owner: String?
        var exportedAt: Date
        var conversations: [WuMindConversation]
        var projects: [WuMindProject]
        var memories: [WuMindMemoryItem]
        var preferences: WuMindPreferences
        var customSkills: [WuMindSkill]
        var scheduledTasks: [WuMindScheduledTask]
        var installedConnectorIDs: [String]
    }

    func exportEncryptedBackupEnvelope(passphrase: String) throws -> String {
        let managed = WuMindIdentityPolicy.isWallet(managedAccountID)
        guard currentStorageOwnerID == activeStorageOwnerID, !managed || managedSessionToken != nil else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        let vault = SyncVaultPayload(
            owner: managed ? backupOwner : nil,
            exportedAt: Date(),
            conversations: conversations,
            projects: projects,
            memories: memories,
            preferences: preferences,
            customSkills: customSkills,
            scheduledTasks: scheduledTasks,
            installedConnectorIDs: Array(installedConnectorIDs).sorted()
        )
        let data = try JSONEncoder().encode(vault)
        return try WuMindSyncCrypto.encrypt(data, passphrase: passphrase)
    }

    @discardableResult
    func importEncryptedBackupEnvelope(_ envelope: String, passphrase: String) throws -> Int {
        let plaintext = try WuMindSyncCrypto.decrypt(envelope, passphrase: passphrase)
        let vault = try JSONDecoder().decode(SyncVaultPayload.self, from: plaintext)

        guard !isGenerating, currentStorageOwnerID == activeStorageOwnerID,
              WuMindIdentityPolicy.canMergeBackup(savedOwner: vault.owner, currentOwner: backupOwner,
                                                   hasSession: managedSessionToken != nil) else {
            throw WuMindGatewayClient.GatewayError.serverMessage("请在原内置账号中完成当前生成，再恢复备份。")
        }
        guard WuMindIdentityPolicy.safeMergeCount(local: conversations.map(\.id),
                                                  incoming: vault.conversations.map(\.id),
                                                  limit: maxStoredConversations) else {
            throw WuMindGatewayClient.GatewayError.serverMessage("合并将超过本机对话上限，已停止，未覆盖任何对话。")
        }

        // Non-destructive merge by ID: content follows newest updatedAt/turns, archive state follows newest archiveStateUpdatedAt.
        var addedOrUpdated = 0
        for incoming in vault.conversations {
            if let idx = conversations.firstIndex(where: { $0.id == incoming.id }) {
                let local = conversations[idx]
                let decision = WuMindConversationArchivePolicy.resolveMerge(
                    localUpdatedAt: local.updatedAt,
                    localTurnCount: local.turns.count,
                    localIsArchived: local.isArchived,
                    localArchivedAt: local.archivedAt,
                    localArchiveStateUpdatedAt: local.archiveStateUpdatedAt,
                    incomingUpdatedAt: incoming.updatedAt,
                    incomingTurnCount: incoming.turns.count,
                    incomingIsArchived: incoming.isArchived,
                    incomingArchivedAt: incoming.archivedAt,
                    incomingArchiveStateUpdatedAt: incoming.archiveStateUpdatedAt
                )
                var merged = decision.preferIncomingContent ? incoming : local
                // Union attachments so neither side drops shared thread materials
                let existingMats = merged.sharedMaterials ?? []
                let otherMats = (decision.preferIncomingContent ? local.sharedMaterials : incoming.sharedMaterials) ?? []
                if !otherMats.isEmpty {
                    let existingIDs = Set(existingMats.map(\.id))
                    let combined = existingMats + otherMats.filter { !existingIDs.contains($0.id) }
                    merged.sharedMaterials = combined.isEmpty ? nil : combined
                }
                merged.isArchived = decision.isArchived
                merged.archivedAt = decision.archivedAt
                merged.archiveStateUpdatedAt = decision.archiveStateUpdatedAt
                if merged != local {
                    conversations[idx] = merged
                    if merged.isArchived && activeConversationID == merged.id {
                        activeConversationID = nil
                    }
                    addedOrUpdated += 1
                }
            } else {
                conversations.append(incoming)
                addedOrUpdated += 1
            }
        }

        for incomingProj in vault.projects {
            if let idx = projects.firstIndex(where: { $0.id == incomingProj.id }) {
                if incomingProj.updatedAt > projects[idx].updatedAt {
                    projects[idx] = incomingProj
                    addedOrUpdated += 1
                }
            } else {
                projects.append(incomingProj)
                addedOrUpdated += 1
            }
        }

        for mem in vault.memories where !memories.contains(where: { $0.id == mem.id || $0.content == mem.content }) {
            memories.append(mem)
            addedOrUpdated += 1
        }
        for skill in vault.customSkills where !customSkills.contains(where: { $0.id == skill.id }) {
            customSkills.append(skill)
            addedOrUpdated += 1
        }
        for sched in vault.scheduledTasks {
            if let idx = scheduledTasks.firstIndex(where: { $0.id == sched.id }) {
                if (sched.lastRunAt ?? .distantPast) > (scheduledTasks[idx].lastRunAt ?? .distantPast) {
                    scheduledTasks[idx] = sched
                    addedOrUpdated += 1
                }
            } else {
                scheduledTasks.append(sched)
                addedOrUpdated += 1
            }
        }
        installedConnectorIDs.formUnion(vault.installedConnectorIDs)
        if preferences.userDisplayName.isEmpty && !vault.preferences.userDisplayName.isEmpty {
            preferences = vault.preferences
        }
        saveNow()
        return addedOrUpdated
    }

    func pushEncryptedCloudSync(passphrase: String) async throws -> WuMindCloudSyncAck {
        guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
        isSyncingCloud = true
        defer { isSyncingCloud = false }
        let request = try await managedRequest()
        let encrypted = try exportEncryptedBackupEnvelope(passphrase: passphrase)
        guard encrypted.utf8.count <= 3_500_000 else {
            throw WuMindGatewayClient.GatewayError.serverMessage("完整备份超过云端 3.5 MB 限制。请使用离线加密备份，云端原备份未改动。")
        }
        let nextVersion = cloudSyncVersion + 1
        let devName = UIDevice.current.name
        let ack = try await WuMindGatewayClient().pushCloudSyncSnapshot(
            gatewayURL: request.gateway,
            userToken: request.token,
            encryptedPayload: encrypted,
            version: nextVersion,
            deviceName: devName
        )
        try validateManagedRequest(request)
        cloudSyncVersion = ack.version
        lastCloudSyncAt = Date()
        lastCloudSyncDevice = devName
        return ack
    }

    @discardableResult
    func pullEncryptedCloudSync(passphrase: String) async throws -> Int {
        guard hasGatewayURL else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
        isSyncingCloud = true
        defer { isSyncingCloud = false }
        let request = try await managedRequest()
        let env = try await WuMindGatewayClient().pullCloudSyncSnapshot(gatewayURL: request.gateway, userToken: request.token)
        try validateManagedRequest(request)
        guard env.hasSnapshot, let payload = env.encryptedPayload, !payload.isEmpty else {
            return 0
        }
        let merged = try importEncryptedBackupEnvelope(payload, passphrase: passphrase)
        cloudSyncVersion = max(cloudSyncVersion, env.version)
        lastCloudSyncAt = Date()
        lastCloudSyncDevice = env.deviceName
        return merged
    }

    func createDevicePairingCode() async throws -> WuMindSyncPairingCode {
        let request = try await managedRequest()
        let code = try await WuMindGatewayClient().createPairingCode(gatewayURL: request.gateway, userToken: request.token)
        try validateManagedRequest(request)
        return code
    }

    func claimDevicePairingCode(_ code: String) async throws -> WuMindRegistration {
        guard hasGatewayURL, !needsProtectedStoreReload else { throw WuMindGatewayClient.GatewayError.invalidGatewayURL }
        let gateway = gatewayBaseURL
        let owner = currentStorageOwnerID
        let sessionID = managedSessionID
        let reg = try await WuMindGatewayClient().claimPairingCode(gatewayURL: gateway, code: code)
        guard !Task.isCancelled, sessionID == managedSessionID, gatewayBaseURL == gateway, owner == currentStorageOwnerID,
              WuMindIdentityPolicy.isWallet(reg.userID), !isGenerating, !isSyncingCloud else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        if managedAccountID != reg.userID { saveNow() }
        guard Keychain.setWuMindGatewayUserToken(reg.userToken, gateway: gateway, accountID: reg.userID, external: AppAccountManager.shared.accessRole == .externalUser) else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        if managedAccountID == reg.userID { invalidateManagedSession() }
        managedAccountID = reg.userID
        managedBalanceYuan = reg.balanceYuan
        if let name = reg.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            registeredDisplayName = name
        } else if registeredDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            registeredDisplayName = AppStore.shared.myRosterName ?? reg.userID
        }
        if let role = reg.registeredRole, !role.isEmpty {
            registeredRole = role
        } else if registeredRole.isEmpty {
            registeredRole = AppAccountManager.shared.isExternalRestricted ? "external" : "internal_duty"
        }
        if activeStorageOwnerID != currentStorageOwnerID {
            reloadForCurrentAccount()
        } else {
            WuMindWorksStore.shared.reloadForCurrentAccount()
        }
        saveSettingsOnly()
        scheduleSave()
        try? await refreshManagedAccount()
        guard gateway == gatewayBaseURL, reg.userID == managedAccountID, reg.userToken == managedSessionToken else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        return reg
    }

    /// Pulls Cloudflare Cron scheduled task state and independent `schedule_runs` records from `/v1/schedules`,
    /// syncing status/nextRunBeijingText and materializing each new execution into local history cleanly without duplicates.
    @discardableResult
    func pullCloudCronResults() async throws -> Int {
        guard hasGatewayURL else { return 0 }
        let request = try await managedRequest()
        let remote = try await WuMindGatewayClient().fetchCloudSchedules(gatewayURL: request.gateway, userToken: request.token)
        try validateManagedRequest(request)
        var imported = 0
        var stateChanged = false

        for rec in remote {
            if let idx = scheduledTasks.firstIndex(where: { $0.id.uuidString == rec.id }) {
                scheduledTasks[idx].cloudSynced = true
                scheduledTasks[idx].serverConfirmed = true
                scheduledTasks[idx].syncError = nil
                scheduledTasks[idx].serverStatus = rec.status
                scheduledTasks[idx].enabled = rec.enabled
                scheduledTasks[idx].nextRunAt = rec.nextRunEpoch > 0 ? Date(timeIntervalSince1970: TimeInterval(rec.nextRunEpoch)) : nil
                if !rec.nextRunBeijingText.isEmpty {
                    scheduledTasks[idx].nextRunBeijingText = rec.nextRunBeijingText
                }
                if let lastStatusRaw = rec.lastRunStatus,
                   let parsedStatus = WuMindScheduleRunStatus(rawValue: lastStatusRaw) {
                    if let err = rec.lastError, !err.isEmpty {
                        scheduledTasks[idx].lastStatus = "\(parsedStatus.badgeLabel)：\(err)"
                    } else {
                        scheduledTasks[idx].lastStatus = parsedStatus.badgeLabel
                    }
                }
                stateChanged = true

                // Sync each independent server run record (deduped by idempotencyKey)
                for run in rec.runs.reversed() {
                    if scheduledTasks[idx].runs.contains(where: { $0.idempotencyKey == run.idempotencyKey }) {
                        continue
                    }
                    let parsedStatus = WuMindScheduleRunStatus(rawValue: run.status) ?? .aiCompleted
                    let parsedMode = WuMindScheduleExecutionMode(rawValue: run.executionMode) ?? .aiRun
                    var linkedConvoID: UUID? = nil

                    if let ans = run.answerText?.trimmingCharacters(in: .whitespacesAndNewlines), !ans.isEmpty {
                        let convo = WuMindConversation(
                            title: parsedStatus == .reminderSent ? "⏰ \(rec.title)" : "☁️ ⏰ \(rec.title)",
                            provider: .deepSeek,
                            modelID: run.modelID.isEmpty ? rec.modelID : run.modelID,
                            modelDisplayName: parsedStatus == .reminderSent ? "仅到点提醒" : (run.modelID.isEmpty ? rec.modelID : run.modelID),
                            deepThinking: false
                        )
                        let turn = WuMindTurn(
                            question: rec.prompt,
                            answer: ans,
                            modelLabel: "\(parsedStatus.badgeLabel)（\(run.executedAt)）",
                            provider: .deepSeek,
                            isDeepThinking: false,
                            state: .complete,
                            costYuan: run.costYuan > 0 ? run.costYuan : nil
                        )
                        var fullConvo = convo
                        fullConvo.turns = [turn]
                        conversations.insert(fullConvo, at: 0)
                        linkedConvoID = fullConvo.id
                        scheduledTasks[idx].lastConversationID = fullConvo.id
                    }

                    let localRun = WuMindScheduleRunRecord(
                        id: run.id,
                        idempotencyKey: run.idempotencyKey,
                        executedAtText: run.executedAt,
                        status: parsedStatus,
                        executionMode: parsedMode,
                        modelID: run.modelID,
                        costYuan: run.costYuan,
                        failureReason: run.failureReason,
                        answerPreview: run.answerText.map { String($0.prefix(160)) },
                        conversationID: linkedConvoID
                    )
                    scheduledTasks[idx].runs.insert(localRun, at: 0)
                    if scheduledTasks[idx].runs.count > 20 {
                        scheduledTasks[idx].runs = Array(scheduledTasks[idx].runs.prefix(20))
                    }
                    if run.costYuan > 0 {
                        scheduledTasks[idx].lastCostYuan = run.costYuan
                    }
                    imported += 1
                }
            }
        }
        if imported > 0 || stateChanged { saveNow() }
        return imported
    }

    func createManagedPaymentOrder(amountYuan: Double, channel: String) async throws -> WuMindPaymentOrder {
        let request = try await managedRequest()
        let order = try await WuMindGatewayClient().createPaymentOrder(
            gatewayURL: request.gateway,
            userToken: request.token,
            amountYuan: amountYuan,
            channel: channel
        )
        try validateManagedRequest(request)
        managedPaymentOrders.insert(order, at: 0)
        return order
    }

    func refreshManagedPaymentOrders() async throws {
        let request = try await managedRequest()
        let orders = try await WuMindGatewayClient().fetchPaymentOrders(
            gatewayURL: request.gateway,
            userToken: request.token
        )
        try validateManagedRequest(request)
        managedPaymentOrders = orders
    }

    func checkManagedPaymentOrderStatus(_ orderID: String) async throws -> WuMindPaymentOrderStatus {
        let request = try await managedRequest()
        let result = try await WuMindGatewayClient().fetchPaymentOrderStatus(
            gatewayURL: request.gateway,
            userToken: request.token,
            orderID: orderID
        )
        try validateManagedRequest(request)
        guard result.id == orderID else {
            throw WuMindGatewayClient.GatewayError.serverMessage("返回的订单号与查询不符，请刷新订单列表。")
        }
        managedBalanceYuan = result.balanceYuan
        if let idx = managedPaymentOrders.firstIndex(where: { $0.id == orderID }) {
            let old = managedPaymentOrders[idx]
            managedPaymentOrders[idx] = WuMindPaymentOrder(
                id: old.id,
                amountYuan: result.amountYuan,
                channel: result.channel,
                status: result.status,
                note: result.isPaid ? "已自动到账" : old.note,
                checkoutURL: old.checkoutURL,
                createdAt: old.createdAt,
                paidAt: result.paidAt ?? old.paidAt
            )
        }
        if result.isPaid {
            try? await refreshManagedAccount()
            try validateManagedRequest(request)
        }
        return result
    }

}
