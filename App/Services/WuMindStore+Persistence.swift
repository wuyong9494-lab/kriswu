import Combine
import Foundation
import SwiftUI
import UIKit
import UserNotifications

@MainActor
extension WuMindStore {
    // MARK: - Per-Account Isolated Persistence & Account Switching

    private static func baseFolderURL(create: Bool) throws -> URL {
        #if DEBUG
        if longHistoryQA || WuMindChatPageReview.enabled {
            if create { try FileManager.default.createDirectory(at: offlineFixtureFolder, withIntermediateDirectories: true) }
            return offlineFixtureFolder
        }
        #endif
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: create)
        var folder = root.appendingPathComponent("WuMindLocal", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        return folder
    }

    private static func legacySharedStorageURL(create: Bool) throws -> URL {
        try baseFolderURL(create: create).appendingPathComponent("conversations.json")
    }

    private static func settingsURL(create: Bool) throws -> URL {
        try baseFolderURL(create: create).appendingPathComponent("settings.json")
    }

    static func accountStorageURL(ownerID: String, create: Bool) throws -> URL {
        let base = try baseFolderURL(create: create)
        let url = WuMindAccountStorageScope.conversationsFileURL(baseFolder: base, ownerID: ownerID)
        if create {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        return url
    }

    /// Cancels any active generation and wipes ALL in-memory private chat, project, memory,
    /// attachment, and stream buffer state before reloading the active account's isolated store.
    func reloadForCurrentAccount() {
        let targetOwner = currentStorageOwnerID
        saveTask?.cancel()
        saveTask = nil
        clearInMemoryPrivateState()
        activeStorageOwnerID = targetOwner
        WuMindAccountScopeRegistry.shared.setActiveOwner(targetOwner, broadcast: true)
        loadAccountPrivateState(for: targetOwner)
        WuMindWorksStore.shared.reloadForCurrentAccount()
    }

    /// Signs out the current WUMIND account on a shared device (e.g. office iPad):
    /// flushes current account data to its own isolated file, wipes credentials and ALL in-memory
    /// conversations/projects/attachments/memories, and switches cleanly to a fresh empty scope.
    func signOutCurrentAccount() {
        // The outgoing profile has been saved before changing the App role.
        saveTask?.cancel()
        saveTask = nil
        clearInMemoryPrivateState()
        providerVerifications = [:]
        modelSmokeRecords = [:]
        if managedAccountID.isEmpty { invalidateManagedSession() }
        managedAccountID = ""
        registeredDisplayName = ""
        registeredRole = ""
        activeStorageOwnerID = currentStorageOwnerID
        WuMindAccountScopeRegistry.shared.setActiveOwner(activeStorageOwnerID, broadcast: true)
        saveSettingsOnly()
        loadAccountPrivateState(for: activeStorageOwnerID)
        WuMindWorksStore.shared.reloadForCurrentAccount()
    }

    func clearInMemoryPrivateState() {
        activeGenerationTask?.cancel()
        if let pending = searchContinuationPrompt {
            resolveSearchContinuation(turnID: pending.turnID, choice: .cancel)
        }
        activeGenerationTask = nil
        flushTimerTask?.cancel()
        flushTimerTask = nil
        endBackgroundExecution()
        AIImageStudioSessionStore.shared.resetForAccountSwitch()
        AIVideoStudioSessionStore.shared.resetForAccountSwitch()

        conversations = []
        activeConversationID = nil
        projects = []
        activeProjectID = nil
        memories = []
        scheduledTasks = []
        customSkills = []
        activeSkillID = nil
        pendingAttachments = []
        attachedGitHubContext = nil
        pendingDutyHandoffDraft = nil
        activeTurnID = nil
        activeGenerationConversationID = nil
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
        recentCallTraces = []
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
        lastCloudSyncAt = nil
        cloudSyncVersion = 0
        lastCloudSyncDevice = nil
        WuMindSearchIndexCoordinator.shared.resetConversationIndex()
        WuMindSpotlightIndexer.shared.clearAllForAccountSwitch()
        WuMindJobLiveActivityManager.endAll()
        WuMindQuickWidgetStore.clear()
        WuMindPromptHandoffBox.shared.pendingDraft = nil
    }

    func applySettings(from snapshot: WuMindDiskSnapshot) {
        var restoredModels: [WuMindProvider: [WuMindModelOption]] = [
            .deepSeek: WuMindModelOption.deepSeekDefaults
        ]
        for (raw, list) in snapshot.cachedModels {
            if let provider = WuMindProvider(rawValue: raw), provider != .deepSeek {
                restoredModels[provider] = list
            }
        }
        cachedModels = restoredModels
        selectedProvider = snapshot.lastProvider
        selectedModelID = snapshot.lastModelID
        selectedModelName = snapshot.lastModelName
        let changedConnection = snapshot.lastOwnConnectionID.map { $0 != selectedProvider.currentConnectionID }
            ?? UserDefaults.standard.bool(forKey: "wumind.switchedOwnService." + selectedProvider.rawValue)
        if selectedModelID.isEmpty || changedConnection {
            let option = preferredOwnModel(for: selectedProvider)
            selectedModelID = option.id
            selectedModelName = option.displayName
        }
        rememberOwnModel(.init(id: selectedModelID, displayName: selectedModelName, provider: selectedProvider, supportsTextChat: true))
        deepThinking = snapshot.lastDeepThinking
        consentedProviders = Set(snapshot.consentedProviders)
        channel = snapshot.channel ?? .managed
        let priorGateway = try? WuMindGatewayConfiguration.address(snapshot.gatewayBaseURL ?? "")
        let bundled = WuMindGatewayConfiguration.bundledAddress()
        gatewayBaseURL = WuMindGatewayConfiguration.resolvedAddress(saved: priorGateway, bundled: bundled) ?? ""
        inactiveSavedGateway = gatewayBaseURL.isEmpty ? priorGateway : nil
        let identity = AppAccountManager.shared
        let external = identity.accessRole == .externalUser
        let boundary = external ? identity.externalProfile?.id : ""
        let sameProfile = WuMindIdentityPolicy.matchesProfile(
            saved: snapshot.managedExternalProfileID, current: boundary, savedID: snapshot.managedAccountID,
            externalID: identity.externalProfile?.wumindUserID, legacyRole: snapshot.registeredRole)
        let sameEnvironment = sameProfile && (priorGateway == gatewayBaseURL || gatewayBaseURL.isEmpty)
        let localProfile = snapshot.managedAccountID?.hasPrefix("WM-LOC-") == true
        managedAccountID = sameEnvironment || (sameProfile && localProfile) ? (snapshot.managedAccountID ?? "") : ""
        Keychain.migrateLegacyWuMindSession(savedGateway: snapshot.gatewayBaseURL, activeGateway: gatewayBaseURL, accountID: managedAccountID)
        if sameEnvironment && !external { rememberRosterWallet() }
        managedBalanceYuan = sameEnvironment ? snapshot.managedBalanceYuan : nil
        managedSelectedModelID = sameEnvironment ? (snapshot.managedSelectedModelID ?? "") : ""
        if sameEnvironment, let cfg = snapshot.managedConfig {
            managedConfig = cfg
        }
        if let savedMax = snapshot.maxContextTokens {
            maxContextTokens = min(WuMindContextEngine.maxSupportedContextTokens, max(32_000, savedMax))
        }
        autoCompactContext = snapshot.autoCompactContext ?? true
        if let savedConnectors = snapshot.installedConnectorIDs {
            installedConnectorIDs = Set(savedConnectors)
        }
        connectorEndpoints = snapshot.connectorEndpoints ?? [:]
        if let prefs = snapshot.preferences {
            preferences = prefs
        }
        agentModeEnabled = snapshot.agentModeEnabled ?? preferences.agentEnabledByDefault
        providerVerifications = sameProfile ? (snapshot.providerVerifications ?? [:]) : [:]
        modelSmokeRecords = sameProfile ? (snapshot.modelSmokeRecords ?? [:]) : [:]
        registeredDisplayName = sameProfile ? (snapshot.registeredDisplayName ?? "") : ""
        registeredRole = sameProfile ? (snapshot.registeredRole ?? "") : ""
        if sameEnvironment, let savedCatalog = snapshot.managedCatalogModels, !savedCatalog.isEmpty {
            managedCatalogModels = savedCatalog
        }
    }

    func loadAccountPrivateState(for ownerID: String) {
        needsProtectedPrivateReload = true
        guard !needsProtectedStoreReload, UIApplication.shared.isProtectedDataAvailable else { return }
        // Ensure any queued background disk write finishes before reading on account switch/reload.
        saveIOQueue.sync {}
        let url: URL
        let priv: WuMindAccountPrivateSnapshot
        do {
            url = try Self.accountStorageURL(ownerID: ownerID, create: false)
            guard let snapshot = try WuMindProtectedSnapshot.read(
                WuMindAccountPrivateSnapshot.self, at: url,
                available: { UIApplication.shared.isProtectedDataAvailable }
            ) else {
                let partition = threadPartition
                saveIOQueue.sync { partition.reset() }
                needsProtectedPrivateReload = false
                return
            }
            priv = snapshot
        } catch {
            // This owner's unreadable history must never be replaced by an empty snapshot.
            return
        }
        let partition = threadPartition
        let threadsDir = WuMindThreadPartitionStore<WuMindConversation>.threadsDirectory(forSnapshotFile: url)
        let index = priv.threadIndex
        let partitioned: [WuMindConversation] = saveIOQueue.sync {
            partition.load(index: index, directory: threadsDir)
        }
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        // A locked or damaged thread must not disappear from the committed index on autosave.
        needsProtectedPrivateReload = index.map { $0.threadIDs.count != partitioned.count } ?? false
        if index != nil {
            conversations = partitioned
        } else {
            // Legacy inline snapshot; also recover thread files left by a newer build (downgrade round-trip).
            let inlineIDs = Set(priv.conversations.map(\.id))
            conversations = priv.conversations + partitioned.filter { !inlineIDs.contains($0.id) }
        }
        projects = priv.projects
        activeProjectID = priv.activeProjectID
        memories = priv.memories
        scheduledTasks = priv.scheduledTasks
        customSkills = priv.customSkills
        activeSkillID = priv.activeSkillID
        syncPerAccountSearchIndex(ownerID: ownerID, conversations: conversations)
        WuMindSpotlightIndexer.shared.reindexConversations(conversations, ownerID: ownerID)
        WuMindQuickWidgetStore.updateConversationCount(activeConversations.count)
    }

    func load() {
        needsProtectedStoreReload = true
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let legacyURL: URL
        let source: WuMindProtectedSnapshot.Source<WuMindDiskSnapshot>
        do {
            legacyURL = try Self.legacySharedStorageURL(create: false)
            source = try WuMindProtectedSnapshot.startup(
                WuMindDiskSnapshot.self, settings: Self.settingsURL(create: false), legacy: legacyURL,
                available: { UIApplication.shared.isProtectedDataAvailable }
            )
        } catch {
            // Locked, unreadable or malformed settings are not evidence of a new installation.
            return
        }

        switch source {
        case .current(let settings), .legacy(let settings): applySettings(from: settings)
        case .missing: break
        }
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        needsProtectedStoreReload = false
        let owner = currentStorageOwnerID
        activeStorageOwnerID = owner
        WuMindAccountScopeRegistry.shared.setActiveOwner(owner, broadcast: false)
        // A legacy single-file history belongs to the original account even across build editions.
        guard case .legacy(let legacy) = source,
              (legacy.managedAccountID ?? "").isEmpty || legacy.managedAccountID == managedAccountID else {
            loadAccountPrivateState(for: owner)
            return
        }
        needsProtectedPrivateReload = false
        conversations = legacy.conversations
        projects = legacy.projects ?? []
        activeProjectID = legacy.activeProjectID
        memories = legacy.memories ?? []
        scheduledTasks = legacy.scheduledTasks ?? []
        customSkills = legacy.customSkills ?? []
        activeSkillID = legacy.activeSkillID

        // Do not remove the only legacy copy after a failed migration write.
        saveNow(migratingLegacyURL: legacyURL)
    }

    /// Recover only a blocked read, never reload a healthy session over unsaved edits.
    func retryProtectedStoreLoadIfNeeded() {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        if needsProtectedStoreReload {
            load()
            guard !needsProtectedStoreReload else { return }
            rebuildManagedCatalogCache()
            WuMindAccountScopeRegistry.shared.setActiveOwner(activeStorageOwnerID, broadcast: true)
            WuMindWorksStore.shared.reloadForCurrentAccount()
        } else if needsProtectedPrivateReload, activeStorageOwnerID == currentStorageOwnerID {
            loadAccountPrivateState(for: activeStorageOwnerID)
        }
    }

    func scheduleSave() {
        saveTask?.cancel()
        guard !needsProtectedStoreReload else { return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func makeSettingsSnapshot() -> WuMindDiskSnapshot {
        var encodedCache: [String: [WuMindModelOption]] = [:]
        for (provider, list) in cachedModels where provider != .deepSeek {
            encodedCache[provider.rawValue] = list
        }
        // Device settings file intentionally stores ZERO conversations, projects, memories, or private skills!
        return WuMindDiskSnapshot(
            conversations: [],
            cachedModels: encodedCache,
            lastProvider: selectedProvider,
            lastModelID: selectedModelID,
            lastModelName: selectedModelName,
            lastOwnConnectionID: selectedProvider.currentConnectionID,
            lastDeepThinking: deepThinking,
            consentedProviders: Array(consentedProviders).sorted(),
            customSkills: nil,
            activeSkillID: nil,
            channel: channel,
            gatewayBaseURL: inactiveSavedGateway ?? gatewayBaseURL,
            managedAccountID: managedAccountID,
            managedExternalProfileID: AppAccountManager.shared.accessRole == .externalUser
                ? AppAccountManager.shared.externalProfile?.id : "",
            managedBalanceYuan: managedBalanceYuan,
            managedSelectedModelID: managedSelectedModelID,
            managedConfig: managedConfig,
            maxContextTokens: maxContextTokens,
            autoCompactContext: autoCompactContext,
            projects: nil,
            activeProjectID: nil,
            installedConnectorIDs: Array(installedConnectorIDs).sorted(),
            connectorEndpoints: connectorEndpoints,
            scheduledTasks: nil,
            memories: nil,
            preferences: preferences,
            agentModeEnabled: agentModeEnabled,
            providerVerifications: providerVerifications,
            modelSmokeRecords: modelSmokeRecords,
            registeredDisplayName: registeredDisplayName,
            registeredRole: registeredRole,
            managedCatalogModels: managedCatalogModels
        )
    }

    func saveSettingsOnly() {
        guard !needsProtectedStoreReload, UIApplication.shared.isProtectedDataAvailable else { return }
        let settingsSnap = makeSettingsSnapshot()
        guard let sURL = try? Self.settingsURL(create: true) else { return }
        saveIOQueue.async {
            if let sData = try? JSONEncoder().encode(settingsSnap) {
                try? sData.write(to: sURL, options: [.atomic, .completeFileProtection])
            }
        }
    }

    func saveNow(migratingLegacyURL: URL? = nil) {
        guard !needsProtectedStoreReload, UIApplication.shared.isProtectedDataAvailable else { return }
        if migratingLegacyURL == nil { saveSettingsOnly() }
        guard !needsProtectedPrivateReload else { return }

        // Snapshot in-flight streaming buffers to disk safely without mutating `@Published conversations`.
        var conversationsToSave = conversations
        if let cID = activeGenerationConversationID,
           let tID = activeTurnID,
           let cIdx = conversationsToSave.firstIndex(where: { $0.id == cID }),
           let tIdx = conversationsToSave[cIdx].turns.firstIndex(where: { $0.id == tID }) {
            if !pendingReasoning.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].reasoning = pendingReasoning
            }
            if !pendingAnswer.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].answer = pendingAnswer
            }
            if !pendingAgentSteps.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].agentSteps = pendingAgentSteps
            }
            if !pendingWebCitations.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].webCitations = pendingWebCitations
            }
            if !pendingAgentCitations.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].agentCitations = pendingAgentCitations
            }
            if !pendingToolFailures.isEmpty {
                conversationsToSave[cIdx].turns[tIdx].toolFailureNotices = pendingToolFailures
            }
        }
        let owner = activeStorageOwnerID.isEmpty ? currentStorageOwnerID : activeStorageOwnerID
        let privSnap = WuMindAccountPrivateSnapshot(
            conversations: conversationsToSave,
            projects: projects,
            activeProjectID: activeProjectID,
            memories: memories,
            scheduledTasks: scheduledTasks,
            customSkills: customSkills,
            activeSkillID: activeSkillID
        )
        guard let url = try? Self.accountStorageURL(ownerID: owner, create: true) else { return }
        if let legacy = migratingLegacyURL {
            guard let settingsURL = try? Self.settingsURL(create: true) else { return }
            let settingsSnap = makeSettingsSnapshot()
            saveIOQueue.async {
                try? WuMindGatewayConfiguration.finalizeLegacyMigration(
                    writePrivateData: {
                        try JSONEncoder().encode(privSnap).write(to: url, options: [.atomic, .completeFileProtection])
                    },
                    writeSettings: {
                        try JSONEncoder().encode(settingsSnap).write(to: settingsURL, options: [.atomic, .completeFileProtection])
                    },
                    removeLegacy: { try FileManager.default.removeItem(at: legacy) }
                )
            }
            return
        }
        // Encode and write off MainActor on a dedicated serial queue so long chat histories NEVER hitch UI/scrolling.
        // Per-thread partitioning: only conversations that changed since the last write are re-encoded,
        // so streaming into one chat no longer rewrites the account's entire history every 350 ms.
        syncPerAccountSearchIndex(ownerID: owner, conversations: conversationsToSave)
        if activeGenerationTask == nil {
            WuMindSpotlightIndexer.shared.scheduleConversationSync(conversationsToSave, ownerID: owner)
            WuMindQuickWidgetStore.updateConversationCount(activeConversations.count)
        }
        let partition = threadPartition
        let threadsDir = WuMindThreadPartitionStore<WuMindConversation>.threadsDirectory(forSnapshotFile: url)
        let threadPairs = conversationsToSave.map { (id: $0.id.uuidString, thread: $0) }
        saveIOQueue.async {
            let protection: Data.WritingOptions = [.atomic, .completeFileProtection]
            do {
                let report = try partition.save(threadPairs, directory: threadsDir, writeOptions: protection)
                var indexed = privSnap
                indexed.conversations = []
                indexed.threadIndex = report.index
                try JSONEncoder().encode(indexed).write(to: url, options: protection)
                partition.commitDeletions()
            } catch {
                // Never lose history: fall back to the legacy inline snapshot and force a full rewrite next time.
                partition.reset()
                if let data = try? JSONEncoder().encode(privSnap),
                   (try? data.write(to: url, options: protection)) != nil {
                    partition.pruneFiles(keeping: threadPairs.map(\.id), directory: threadsDir)
                }
            }
        }
    }

}
