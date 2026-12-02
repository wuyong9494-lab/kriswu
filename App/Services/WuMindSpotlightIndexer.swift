import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

extension Notification.Name {
    /// Posted on MainActor when the user opens a WUMIND deep link (from Lock Screen Live Activity or Spotlight).
    static let wumindOpenDeepLink = Notification.Name("com.kriswu.wumind.openDeepLink")
}

/// Holds a pending WUMIND deep link across cold launches until `WuMindWorkspaceView` is mounted.
@MainActor
final class WuMindDeepLinkRouter {
    static let shared = WuMindDeepLinkRouter()
    private var pending: WuMindDeepLink?

    private init() {}

    func dispatch(_ link: WuMindDeepLink) {
        pending = link
        NotificationCenter.default.post(name: .wumindOpenDeepLink, object: nil)
    }

    func consumePending() -> WuMindDeepLink? {
        defer { pending = nil }
        return pending
    }
}

/// Per-account CoreSpotlight indexer for WUMIND conversations & completed works.
///
/// Privacy & isolation guarantees:
/// - ONLY indexes WUMIND conversations and works belonging to the active account (`wumind.account.<owner>`).
/// - NEVER indexes internal Duty schedules, work logs, roster records, or TenderShareInbox items.
/// - Wipes ALL Spotlight items immediately on account switch / sign-out so User B on a shared device
///   can never discover User A's conversations or works via system Spotlight.
/// - Serializes all `CSSearchableIndex` operations on one background queue using Sendable value payloads
///   (zero MainActor stalls, zero Swift 6 concurrency warnings).
@MainActor
final class WuMindSpotlightIndexer {
    static let shared = WuMindSpotlightIndexer()

    private struct ItemPayload: Sendable {
        let uniqueIdentifier: String
        let domainIdentifier: String
        let title: String
        let contentDescription: String
        let keywords: [String]
        let contentModificationDate: Date
        let thumbnailFileURL: URL?
    }

    private static let indexQueue = DispatchQueue(label: "com.kriswu.wumind.spotlight", qos: .utility)
    private static let lastOwnerKey = "wumind.spotlight.lastIndexedOwner.v1"

    private var debounceTask: Task<Void, Never>?
    private var accountSwitchToken: UUID?

    private init() {
        accountSwitchToken = WuMindAccountScopeRegistry.shared.registerAccountSwitchHandler { [weak self] _ in
            self?.clearAllForAccountSwitch()
            WuMindJobLiveActivityManager.endAll()
        }
    }

    /// Wipes every Spotlight entry written by this app (called on account switch / sign-out).
    func clearAllForAccountSwitch() {
        debounceTask?.cancel()
        debounceTask = nil
        UserDefaults.standard.removeObject(forKey: Self.lastOwnerKey)
        Self.indexQueue.async {
            CSSearchableIndex.default().deleteAllSearchableItems(completionHandler: nil)
        }
    }

    /// Debounced conversation re-index so streaming / rapid edits do not flood CoreSpotlight.
    func scheduleConversationSync(_ conversations: [WuMindConversation], ownerID: String) {
        guard WuMindSpotlightPolicy.shouldIndex(ownerID: ownerID, isDemo: AppStore.isDemo) else { return }
        let sanitizedOwner = WuMindAccountStorageScope.sanitize(ownerID)
        let domain = WuMindSpotlightPolicy.domainIdentifier(for: sanitizedOwner)
        let payloads = Self.buildConversationPayloads(conversations, ownerID: sanitizedOwner, domain: domain)

        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.commitPayloads(payloads, ownerID: sanitizedOwner, clearOtherOwnerIfChanged: true)
        }
    }

    /// Immediate full re-index of conversations after loading an account's store.
    func reindexConversations(_ conversations: [WuMindConversation], ownerID: String) {
        guard WuMindSpotlightPolicy.shouldIndex(ownerID: ownerID, isDemo: AppStore.isDemo) else { return }
        let sanitizedOwner = WuMindAccountStorageScope.sanitize(ownerID)
        let domain = WuMindSpotlightPolicy.domainIdentifier(for: sanitizedOwner)
        let payloads = Self.buildConversationPayloads(conversations, ownerID: sanitizedOwner, domain: domain)
        commitPayloads(payloads, ownerID: sanitizedOwner, clearOtherOwnerIfChanged: true)
    }

    /// Removes a single deleted or archived conversation from Spotlight.
    func removeConversation(id: UUID, ownerID: String) {
        let uid = WuMindSpotlightPolicy.conversationIdentifier(ownerID: ownerID, conversationID: id)
        Self.indexQueue.async {
            CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [uid], completionHandler: nil)
        }
    }

    /// Re-indexes completed works for the active account.
    func reindexWorks(_ works: [WuMindLocalWork], ownerID: String, thumbnailURLProvider: (WuMindLocalWork) -> URL?) {
        guard WuMindSpotlightPolicy.shouldIndex(ownerID: ownerID, isDemo: AppStore.isDemo) else { return }
        let sanitizedOwner = WuMindAccountStorageScope.sanitize(ownerID)
        let domain = WuMindSpotlightPolicy.domainIdentifier(for: sanitizedOwner)
        let payloads = works
            .filter { $0.isCompleted && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .prefix(WuMindSpotlightPolicy.maxIndexedWorks)
            .map { work in
                Self.makeWorkPayload(work, ownerID: sanitizedOwner, domain: domain, thumbnailURL: thumbnailURLProvider(work))
            }
        commitPayloads(payloads, ownerID: sanitizedOwner, clearOtherOwnerIfChanged: true)
    }

    /// Incrementally upserts a single completed work in Spotlight.
    func indexWork(_ work: WuMindLocalWork, thumbnailURL: URL?) {
        guard work.isCompleted,
              WuMindSpotlightPolicy.shouldIndex(ownerID: work.ownerID, isDemo: AppStore.isDemo) else { return }
        let sanitizedOwner = WuMindAccountStorageScope.sanitize(work.ownerID)
        let domain = WuMindSpotlightPolicy.domainIdentifier(for: sanitizedOwner)
        let payload = Self.makeWorkPayload(work, ownerID: sanitizedOwner, domain: domain, thumbnailURL: thumbnailURL)
        commitPayloads([payload], ownerID: sanitizedOwner, clearOtherOwnerIfChanged: false)
    }

    /// Removes a deleted work from Spotlight.
    func removeWork(id: String, ownerID: String) {
        let uid = WuMindSpotlightPolicy.workIdentifier(ownerID: ownerID, workID: id)
        Self.indexQueue.async {
            CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [uid], completionHandler: nil)
        }
    }

    // MARK: - Private Builders

    private func commitPayloads(
        _ payloads: [ItemPayload],
        ownerID: String,
        clearOtherOwnerIfChanged: Bool
    ) {
        let previousOwner = UserDefaults.standard.string(forKey: Self.lastOwnerKey)
        let ownerChanged = clearOtherOwnerIfChanged && previousOwner != nil && previousOwner != ownerID
        UserDefaults.standard.set(ownerID, forKey: Self.lastOwnerKey)

        Self.indexQueue.async {
            let index = CSSearchableIndex.default()
            if ownerChanged {
                index.deleteAllSearchableItems(completionHandler: nil)
            }
            guard !payloads.isEmpty else { return }
            let items: [CSSearchableItem] = payloads.map { p in
                let attrs = CSSearchableItemAttributeSet(contentType: .content)
                attrs.title = p.title
                attrs.contentDescription = p.contentDescription
                attrs.keywords = p.keywords
                attrs.contentModificationDate = p.contentModificationDate
                if let thumbURL = p.thumbnailFileURL,
                   let data = try? Data(contentsOf: thumbURL),
                   data.count <= 256 * 1024 {
                    attrs.thumbnailData = data
                }
                let item = CSSearchableItem(
                    uniqueIdentifier: p.uniqueIdentifier,
                    domainIdentifier: p.domainIdentifier,
                    attributeSet: attrs
                )
                // Expire Spotlight entries automatically after 30 days of inactivity.
                item.expirationDate = Date().addingTimeInterval(30 * 24 * 3600)
                return item
            }
            index.indexSearchableItems(items, completionHandler: nil)
        }
    }

    private static func buildConversationPayloads(
        _ conversations: [WuMindConversation],
        ownerID: String,
        domain: String
    ) -> [ItemPayload] {
        conversations
            .filter { !$0.isArchived && !$0.turns.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(WuMindSpotlightPolicy.maxIndexedConversations)
            .map { convo in
                let title = convo.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let latestTurn = convo.turns.last
                let rawBody = [latestTurn?.question, latestTurn?.answer]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                let snippet = WuMindSpotlightPolicy.sanitizedSnippet(from: rawBody, limit: 180)
                return ItemPayload(
                    uniqueIdentifier: WuMindSpotlightPolicy.conversationIdentifier(ownerID: ownerID, conversationID: convo.id),
                    domainIdentifier: domain,
                    title: title.isEmpty ? "WUMIND 对话" : title,
                    contentDescription: snippet.isEmpty ? "WUMIND AI 对话记录" : snippet,
                    keywords: ["WUMIND", "AI", "对话", convo.modelDisplayName],
                    contentModificationDate: convo.updatedAt,
                    thumbnailFileURL: nil
                )
            }
    }

    private static func makeWorkPayload(
        _ work: WuMindLocalWork,
        ownerID: String,
        domain: String,
        thumbnailURL: URL?
    ) -> ItemPayload {
        let title = work.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let promptSnippet = WuMindSpotlightPolicy.sanitizedSnippet(from: work.prompt, limit: 160)
        let desc = promptSnippet.isEmpty
            ? "WUMIND \(work.workType.title)作品"
            : "\(work.workType.title) · \(promptSnippet)"
        return ItemPayload(
            uniqueIdentifier: WuMindSpotlightPolicy.workIdentifier(ownerID: ownerID, workID: work.id),
            domainIdentifier: domain,
            title: title.isEmpty ? "WUMIND \(work.workType.title)" : title,
            contentDescription: desc,
            keywords: ["WUMIND", "作品", work.workType.title, work.modelID],
            contentModificationDate: work.updatedAt,
            thumbnailFileURL: thumbnailURL
        )
    }
}
