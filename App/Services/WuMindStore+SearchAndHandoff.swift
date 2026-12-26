import Foundation

extension Notification.Name {
    static let wumindOpenWithDutyDraft = Notification.Name("com.kriswu.wumind.openWithDutyDraft")
}

/// Manages per-account isolated SQLite (WAL + FTS5) search indexes off the main thread
/// so chat sidebar search and Duty WorkLog search return in < 2ms without O(N*M) main-thread scans.
@MainActor
final class WuMindSearchIndexCoordinator {
    static let shared = WuMindSearchIndexCoordinator()

    private let ioQueue = DispatchQueue(label: "com.kriswu.wumind.searchindex", qos: .utility)
    private var activeOwnerID: String = ""
    private var conversationDB: WuMindSearchDatabase?
    private var indexedConversationOwner: String = ""
    private var queuedConversations: [UUID: WuMindConversation] = [:]
    private var indexRevision = UUID()

    private var workLogDB: WuMindSearchDatabase?
    private var workLogIndexedCount: Int = -1

    private init() {}

    func syncConversations(ownerID: String, databaseURL: URL, conversations: [WuMindConversation]) {
        let normalizedOwner = ownerID.isEmpty ? "local" : ownerID
        let db: WuMindSearchDatabase
        let rebuild: Bool
        if activeOwnerID == normalizedOwner, let existing = conversationDB, existing.databaseURL == databaseURL {
            db = existing
            rebuild = false
        } else {
            db = WuMindSearchDatabase(databaseURL: databaseURL)
            conversationDB = db
            activeOwnerID = normalizedOwner
            rebuild = true
        }
        // Keep value snapshots (copy-on-write), never concatenate a whole account on the main actor.
        let next = Dictionary(conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let previous = queuedConversations
        queuedConversations = next
        let revision = UUID()
        indexRevision = revision
        indexedConversationOwner = ""
        ioQueue.async { [weak self] in
            let records = next.values.compactMap { convo -> WuMindSearchDatabase.ConversationRecord? in
                if !rebuild, previous[convo.id] == convo { return nil }
                let body = convo.turns.map { "\($0.question)\n\($0.answer)" }.joined(separator: "\n")
                return .init(id: convo.id, title: convo.title, modelName: convo.modelDisplayName,
                             bodyText: body, updatedAt: convo.updatedAt.timeIntervalSince1970, isArchived: convo.isArchived)
            }
            if rebuild {
                db.replaceAllConversations(records)
            } else {
                for id in previous.keys where next[id] == nil { db.deleteConversation(id: id) }
                for record in records { db.upsertConversation(record) }
            }
            Task { @MainActor [weak self] in
                guard let self, self.indexRevision == revision else { return }
                self.indexedConversationOwner = normalizedOwner
            }
        }
    }

    func resetConversationIndex() {
        queuedConversations = [:]
        indexRevision = UUID()
        activeOwnerID = ""
        indexedConversationOwner = ""
        conversationDB = nil
    }

    func searchConversations(
        query: String,
        ownerID: String,
        includeArchived: Bool,
        pool: [WuMindConversation]
    ) -> [WuMindConversation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return pool }
        let normalizedOwner = ownerID.isEmpty ? "local" : ownerID

        if indexedConversationOwner == normalizedOwner, let db = conversationDB {
            let rankedIDs = db.searchConversationIDs(query: trimmed, includeArchived: includeArchived, limit: max(pool.count, 120))
            if !rankedIDs.isEmpty {
                let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let hits = rankedIDs.compactMap { byID[$0] }
                if !hits.isEmpty {
                    return hits
                }
            }
        }

        // Exact fallback while initial background FTS5 hydration finishes or for punctuation-only queries
        return pool.filter { convo in
            convo.title.localizedCaseInsensitiveContains(trimmed)
                || convo.modelDisplayName.localizedCaseInsensitiveContains(trimmed)
                || convo.turns.contains {
                    $0.question.localizedCaseInsensitiveContains(trimmed)
                        || $0.answer.localizedCaseInsensitiveContains(trimmed)
                }
        }
    }

    func syncWorkLogs(databaseURL: URL, entries: [WorkLogEntry]) {
        let records = entries.map { entry -> WuMindSearchDatabase.WorkLogRecord in
            let day = DayKey(date: entry.date, calendar: .app).description
            let title = [entry.kind.title, entry.shift ?? "", entry.file ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            let body = [entry.note, entry.transcript ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            return WuMindSearchDatabase.WorkLogRecord(
                id: entry.id,
                dayKey: day,
                title: title,
                bodyText: body,
                updatedAt: entry.date.timeIntervalSince1970
            )
        }
        let db: WuMindSearchDatabase
        if let existing = workLogDB, existing.databaseURL == databaseURL {
            db = existing
        } else {
            db = WuMindSearchDatabase(databaseURL: databaseURL)
            workLogDB = db
        }
        workLogIndexedCount = records.count
        ioQueue.async {
            db.replaceAllWorkLogs(records)
        }
    }

    func searchWorkLogs(query: String, entries: [WorkLogEntry]) -> [WorkLogEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        if workLogIndexedCount == entries.count, let db = workLogDB {
            let ids = Set(db.searchWorkLogIDs(query: trimmed, limit: max(entries.count, 200)))
            if !ids.isEmpty {
                return entries.filter { ids.contains($0.id) }
            }
        }
        return entries.filter { $0.matches(trimmed) }
    }
}

@MainActor
extension WuMindStore {
    static func accountSearchIndexURL(ownerID: String) -> URL? {
        guard let accountJSON = try? accountStorageURL(ownerID: ownerID, create: true) else { return nil }
        return accountJSON.deletingLastPathComponent().appendingPathComponent("search_index.sqlite")
    }

    func syncPerAccountSearchIndex(ownerID: String, conversations snapshot: [WuMindConversation]) {
        guard let dbURL = Self.accountSearchIndexURL(ownerID: ownerID) else { return }
        WuMindSearchIndexCoordinator.shared.syncConversations(
            ownerID: ownerID,
            databaseURL: dbURL,
            conversations: snapshot
        )
    }

    func searchConversations(query: String, includeArchived: Bool) -> [WuMindConversation] {
        let pool = includeArchived ? sortedConversations : activeConversations
        return WuMindSearchIndexCoordinator.shared.searchConversations(
            query: query,
            ownerID: activeStorageOwnerID.isEmpty ? currentStorageOwnerID : activeStorageOwnerID,
            includeArchived: includeArchived,
            pool: pool
        )
    }

    /// Hands off a structured local Duty summary (WorkLog / Handoff memo) into WuMind's chat composer
    /// without auto-sending, so the user reviews & confirms before triggering any AI call.
    func handoffDutyDraftToWuMind(_ prompt: String) {
        let cleaned = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !AppAccountManager.shared.isExternalRestricted else { return }
        pendingDutyHandoffDraft = cleaned
        NotificationCenter.default.post(name: .wumindOpenWithDutyDraft, object: nil)
    }

    func consumePendingDutyHandoffDraft() -> String? {
        guard let draft = pendingDutyHandoffDraft, !draft.isEmpty else { return nil }
        pendingDutyHandoffDraft = nil
        return draft
    }

    /// Universal prompt handoff into WuMind chat composer (used by Works "带入对话继续改" &
    /// Workbench Workflow Recipes). Works for both internal and external accounts without auto-sending.
    func handoffPromptToWuMind(_ prompt: String, enableWebSearch: Bool = false) {
        let cleaned = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if enableWebSearch {
            webSearchEnabled = true
        }
        WuMindPromptHandoffBox.shared.pendingDraft = cleaned
        NotificationCenter.default.post(name: .wumindOpenWithPromptDraft, object: nil)
    }
}

extension Notification.Name {
    static let wumindOpenWithPromptDraft = Notification.Name("com.kriswu.wumind.openWithPromptDraft")
}

@MainActor
final class WuMindPromptHandoffBox {
    static let shared = WuMindPromptHandoffBox()
    var pendingDraft: String?
    private init() {}

    func consume() -> String? {
        defer { pendingDraft = nil }
        return pendingDraft
    }
}
