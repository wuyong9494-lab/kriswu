import Combine
import Foundation
import SwiftUI
import UIKit
import UserNotifications

@MainActor
extension WuMindStore {
    // MARK: - Projects (Workspaces)

    var activeProject: WuMindProject? {
        guard let id = activeProjectID else { return nil }
        return projects.first { $0.id == id }
    }

    func project(for conversation: WuMindConversation?) -> WuMindProject? {
        if let pid = conversation?.projectID, let p = projects.first(where: { $0.id == pid }) {
            return p
        }
        return activeProject
    }

    func selectProject(_ id: UUID?, startFreshChat: Bool = false) {
        activeProjectID = id
        if startFreshChat {
            activeConversationID = nil
        }
        scheduleSave()
    }

    @discardableResult
    func saveProject(_ project: WuMindProject) -> WuMindProject {
        var updated = project
        updated.updatedAt = Date()
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx] = updated
        } else {
            projects.insert(updated, at: 0)
        }
        scheduleSave()
        return updated
    }

    func deleteProject(_ id: UUID) {
        projects.removeAll { $0.id == id }
        if activeProjectID == id { activeProjectID = nil }
        for idx in conversations.indices where conversations[idx].projectID == id {
            conversations[idx].projectID = nil
        }
        scheduleSave()
    }

    func addDocument(_ extracted: WuMindAttachmentParser.ExtractedDocument, toProject projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        let doc = WuMindProjectDoc(
            filename: extracted.filename,
            kindRaw: extracted.kind.rawValue,
            summaryBadge: extracted.summaryBadge,
            extractedText: extracted.extractedText
        )
        if projects[idx].knowledgeDocs.count >= 20 {
            projects[idx].knowledgeDocs.removeFirst()
        }
        projects[idx].knowledgeDocs.append(doc)
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    func removeDocument(_ docID: UUID, fromProject projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].knowledgeDocs.removeAll { $0.id == docID }
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    // MARK: - Customizations Marketplace & Connectors

    var installedConnectors: [WuMindConnectorSpec] {
        WuMindConnectorSpec.marketplaceCatalog.filter { installedConnectorIDs.contains($0.id) }
    }

    func isConnectorInstalled(_ id: String) -> Bool {
        installedConnectorIDs.contains(id)
    }

    func toggleConnector(_ id: String) {
        if installedConnectorIDs.contains(id) {
            installedConnectorIDs.remove(id)
        } else {
            installedConnectorIDs.insert(id)
        }
        scheduleSave()
    }

    func setConnectorEndpoint(_ urlString: String, for connectorID: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            connectorEndpoints.removeValue(forKey: connectorID)
        } else {
            connectorEndpoints[connectorID] = trimmed
        }
        scheduleSave()
    }

    // MARK: - Scheduled Tasks / Automations

    func saveScheduledTask(_ task: WuMindScheduledTask) {
        var copy = task
        if copy.enabled && copy.nextRunAt == nil && copy.serverStatus != "completed" && copy.serverStatus != "cancelled" {
            copy.nextRunAt = copy.cadence.nextRunDate(after: Date())
        }
        copy.nextRunBeijingText = copy.nextRunAt.map { WuMindScheduleCadence.formatBeijingDate($0) }
        if copy.isManagedCloudTask {
            // NEVER display 「已安排」 before server ACK returns `serverConfirmed == true`!
            copy.serverConfirmed = false
            copy.cloudSynced = false
            copy.syncError = nil
            copy.serverStatus = copy.enabled ? "pending_sync" : "paused"
        } else {
            // Own API Key: explicitly local-only, NEVER silently switched to managed paid gateway!
            copy.serverConfirmed = false
            copy.cloudSynced = false
            copy.syncError = nil
            copy.serverStatus = copy.enabled ? "local_only" : "paused"
        }
        if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
            scheduledTasks[idx] = copy
        } else {
            scheduledTasks.insert(copy, at: 0)
        }
        scheduleSave()
        if copy.isManagedCloudTask {
            syncScheduleToCloudIfApplicable(copy)
        }
    }

    func toggleScheduledTask(_ id: UUID) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }) else { return }
        if scheduledTasks[idx].enabled {
            pauseScheduledTask(id)
        } else {
            resumeScheduledTask(id)
        }
    }

    func pauseScheduledTask(_ id: UUID) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }) else { return }
        scheduledTasks[idx].enabled = false
        scheduledTasks[idx].serverStatus = "paused"
        let copy = scheduledTasks[idx]
        scheduleSave()
        if copy.isManagedCloudTask {
            applyCloudScheduleStateAction(id: id, action: "pause", fallbackTask: copy)
        }
    }

    func resumeScheduledTask(_ id: UUID) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }) else { return }
        if case .once = scheduledTasks[idx].cadence, scheduledTasks[idx].serverStatus == "completed" {
            ToastCenter.shared.show("该单次任务已执行完毕，如需再次运行请新建任务", style: .info)
            return
        }
        scheduledTasks[idx].enabled = true
        let next = scheduledTasks[idx].cadence.nextRunDate(after: Date())
        scheduledTasks[idx].nextRunAt = next
        scheduledTasks[idx].nextRunBeijingText = next.map { WuMindScheduleCadence.formatBeijingDate($0) }
        scheduledTasks[idx].serverStatus = scheduledTasks[idx].isManagedCloudTask ? "pending_sync" : "local_only"
        scheduledTasks[idx].syncError = nil
        let copy = scheduledTasks[idx]
        scheduleSave()
        if copy.isManagedCloudTask {
            applyCloudScheduleStateAction(id: id, action: "resume", fallbackTask: copy)
        }
    }

    func cancelScheduledTask(_ id: UUID) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }) else { return }
        scheduledTasks[idx].enabled = false
        scheduledTasks[idx].serverStatus = "cancelled"
        scheduledTasks[idx].nextRunAt = nil
        scheduledTasks[idx].nextRunBeijingText = nil
        let copy = scheduledTasks[idx]
        scheduleSave()
        if copy.isManagedCloudTask {
            applyCloudScheduleStateAction(id: id, action: "cancel", fallbackTask: copy)
        }
    }

    func retrySyncScheduledTask(_ id: UUID) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }),
              scheduledTasks[idx].isManagedCloudTask else { return }
        scheduledTasks[idx].syncError = nil
        scheduledTasks[idx].serverStatus = scheduledTasks[idx].enabled ? "pending_sync" : "paused"
        let copy = scheduledTasks[idx]
        scheduleSave()
        syncScheduleToCloudIfApplicable(copy)
    }

    func deleteScheduledTask(_ id: UUID) {
        scheduledTasks.removeAll { $0.id == id }
        scheduleSave()
        if hasGatewayURL, let token = managedSessionToken, !token.isEmpty {
            let gw = gatewayBaseURL
            let idStr = id.uuidString
            Task {
                try? await WuMindGatewayClient().deleteCloudSchedule(gatewayURL: gw, userToken: token, id: idStr)
            }
        }
    }

    private func applyCloudScheduleStateAction(id: UUID, action: String, fallbackTask: WuMindScheduledTask) {
        guard hasGatewayURL else {
            if let idx = scheduledTasks.firstIndex(where: { $0.id == id }) {
                scheduledTasks[idx].serverConfirmed = false
                scheduledTasks[idx].syncError = "未配置 Yong 网关地址，无法同步到云端。"
                scheduleSave()
            }
            return
        }
        let sessionID = managedSessionID
        let idStr = id.uuidString
        Task { @MainActor [weak self] in
            guard let self, self.managedSessionID == sessionID else { return }
            do {
                let request = try await self.managedRequest()
                guard request.sessionID == sessionID else { return }
                let ack = try await WuMindGatewayClient().updateCloudScheduleState(
                    gatewayURL: request.gateway,
                    userToken: request.token,
                    id: idStr,
                    action: action
                )
                try self.validateManagedRequest(request)
                self.applyCloudScheduleAck(id: id, ack: ack)
            } catch {
                guard !Task.isCancelled, self.managedSessionID == sessionID else { return }
                // If schedule wasn't created remotely yet, upsert with updated state
                self.syncScheduleToCloudIfApplicable(fallbackTask)
            }
        }
    }

    private func syncScheduleToCloudIfApplicable(_ task: WuMindScheduledTask) {
        guard task.isManagedCloudTask else { return }
        guard hasGatewayURL else {
            if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                scheduledTasks[idx].serverConfirmed = false
                scheduledTasks[idx].cloudSynced = false
                scheduledTasks[idx].serverStatus = "sync_failed"
                scheduledTasks[idx].syncError = "未配置 Yong 网关地址，任务尚未在云端安排。"
                scheduleSave()
            }
            return
        }
        let sessionID = managedSessionID
        let parts = task.cadence.scheduleTimeComponents
        let nextEpoch: Int = {
            if task.serverStatus == "cancelled" || task.serverStatus == "completed" { return 0 }
            if case .once(let d) = task.cadence { return Int(d.timeIntervalSince1970) }
            return Int((task.nextRunAt ?? task.cadence.nextRunDate(after: Date()) ?? Date().addingTimeInterval(3600)).timeIntervalSince1970)
        }()
        let requestedStatus: String = {
            if task.serverStatus == "cancelled" { return "cancelled" }
            if task.serverStatus == "completed" { return "completed" }
            return task.enabled ? "active" : "paused"
        }()

        Task { @MainActor [weak self] in
            guard let self, self.managedSessionID == sessionID else { return }
            do {
                let request = try await self.managedRequest()
                guard request.sessionID == sessionID else { return }
                let ack = try await WuMindGatewayClient().upsertCloudSchedule(
                    gatewayURL: request.gateway,
                    userToken: request.token,
                    id: task.id.uuidString,
                    title: task.title,
                    prompt: task.prompt,
                    modelID: task.modelID,
                    intervalMinutes: parts.intervalMinutes,
                    recurrenceKind: task.cadence.recurrenceKindRaw,
                    timezone: task.timezoneID,
                    scheduleHour: parts.hour,
                    scheduleMinute: parts.minute,
                    scheduleWeekday: parts.weekday,
                    executionMode: task.executionMode.rawValue,
                    status: requestedStatus,
                    enabled: task.enabled,
                    nextRunEpoch: nextEpoch
                )
                try self.validateManagedRequest(request)
                self.applyCloudScheduleAck(id: task.id, ack: ack)
            } catch {
                guard !Task.isCancelled, self.managedSessionID == sessionID else { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if let idx = self.scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                    self.scheduledTasks[idx].serverConfirmed = false
                    self.scheduledTasks[idx].cloudSynced = false
                    self.scheduledTasks[idx].serverStatus = "sync_failed"
                    self.scheduledTasks[idx].syncError = "云端确认失败（未安排）：\(msg)"
                    self.scheduleSave()
                }
            }
        }
    }

    private func applyCloudScheduleAck(id: UUID, ack: WuMindCloudScheduleAck) {
        guard let idx = scheduledTasks.firstIndex(where: { $0.id == id }) else { return }
        scheduledTasks[idx].serverConfirmed = ack.ok && ack.serverConfirmed
        scheduledTasks[idx].cloudSynced = ack.ok && ack.serverConfirmed
        scheduledTasks[idx].syncError = ack.ok ? nil : "云端未确认该任务"
        if let s = ack.schedule {
            scheduledTasks[idx].serverStatus = s.status
            scheduledTasks[idx].enabled = s.enabled
            scheduledTasks[idx].nextRunAt = s.nextRunEpoch > 0 ? Date(timeIntervalSince1970: TimeInterval(s.nextRunEpoch)) : nil
            if !s.nextRunBeijingText.isEmpty {
                scheduledTasks[idx].nextRunBeijingText = s.nextRunBeijingText
            }
        }
        scheduleSave()
    }

}
