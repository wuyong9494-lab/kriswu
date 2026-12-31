import Foundation

/// Execution is tied to a named roster account and a specific real import.
/// An archive has no authority to become today's plan, regardless of saved time.
@MainActor
enum DutyExecutionSource {
    struct Batch: Sendable {
        let id: UUID
        let revision: Int
        let owner: String
        let importedAt: Date
        let rows: [PassPlanRow]
        let layout: PassPlan.Layout?
        let restored: Bool

        var passReference: String { "\(id.uuidString)-\(revision)" }
        var expiresAt: Date { importedAt.addingTimeInterval(86_400) }
        var stamp: String { "\(owner)-\(id)-\(revision)-\(importedAt.timeIntervalSince1970)" }
        func parsed(at date: Date, calendar: Calendar) -> DutyPlanner.Passes {
            DutyPlanner.passes(rows: rows, batchDate: importedAt, now: date, calendar: calendar)
        }
    }

    private static func marker(_ scope: String) -> String { "duty.execution.current.v1." + scope }

    static func ownedHistory(_ store: AppStore) -> [PassPlanBatchSnapshot] {
        guard let scope = DutyPlannerDrafts.scope(store) else { return [] }
        return store.passPlanHistory.filter { $0.executionOwner == scope }
    }

    static func active(_ store: AppStore, now: Date) -> Batch? {
        guard let scope = DutyPlannerDrafts.scope(store) else { return nil }
        let session = store.passPlan
        if session.executionOwner == scope {
            guard !session.rows.isEmpty, !session.isHistory, let date = session.importedAt,
                  DutyExecution.eligible(importedAt: date, now: now) else { return nil }
            return Batch(id: session.sourceID, revision: session.revision, owner: scope, importedAt: date,
                         rows: session.rows, layout: session.layout, restored: false)
        }
        guard let savedID = UserDefaults.standard.string(forKey: marker(scope)),
              let snapshot = store.passPlanHistory.first(where: { $0.id.uuidString == savedID && $0.executionOwner == scope }),
              !snapshot.rows.isEmpty, let date = snapshot.importedAt,
              DutyExecution.eligible(importedAt: date, now: now) else { return nil }
        return Batch(id: snapshot.id, revision: 0, owner: scope, importedAt: date,
                     rows: snapshot.rows, layout: snapshot.layout, restored: true)
    }

    static func deactivate(_ store: AppStore) {
        if let scope = DutyPlannerDrafts.scope(store) {
            UserDefaults.standard.removeObject(forKey: marker(scope))
        }
    }

    static func persist(_ store: AppStore, summary: String = "") {
        let scope = DutyPlannerDrafts.scope(store)
        guard store.passPlan.executionOwner == scope else { return }
        deactivate(store)
        store.savePassPlanSnapshot(sourceSummary: summary)
        if let scope, !store.passPlan.isHistory, let date = store.passPlan.importedAt,
           let saved = store.passPlanHistory.first, saved.executionOwner == scope,
           saved.importedAt == date, saved.rows == store.passPlan.rows {
            UserDefaults.standard.set(saved.id.uuidString, forKey: marker(scope))
        }
        store.scheduleUpcomingPassRemindersNow()
    }

    static func reminderRows(store: AppStore, now: Date) -> [PassPlanRow] {
        guard let batch = active(store, now: now) else { return [] }
        return DutyExecution.reminderRows(batch.parsed(at: now, calendar: .app), now: now, calendar: .app)
    }

    static func handover(_ store: AppStore, from: Date, until: Date, now: Date,
                         parsed: DutyPlanner.Passes? = nil) -> String? {
        guard from <= now, now < until, let batch = active(store, now: now) else { return nil }
        let passes = parsed ?? batch.parsed(at: now, calendar: .app)
        guard passes.batchDate == batch.importedAt else { return nil }
        do {
            let reports = try DutyExecutionLedger.read(scope: batch.owner)
            return DutyExecution.handover(DutyExecution.items(passes, reports: reports, now: now),
                                          from: from, until: until, now: now, calendar: .app)
        } catch {
            return "本机数传执行记录暂时无法读取，请解锁后重试。"
        }
    }
}

/// A protected, backup-excluded local ledger. Changes use compare-and-swap per
/// pass so that one window cannot silently overwrite a newer report in another.
enum DutyExecutionLedger {
    typealias Reports = [String: DutyExecution.Report]
    private static func url(scope: String) throws -> URL {
        let fm = FileManager.default
        var folder = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("DutyExecution", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        return folder.appendingPathComponent(scope + ".json")
    }

    static func read(scope: String) throws -> Reports {
        let file = try url(scope: scope)
        do { return try JSONDecoder().decode(Reports.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }

    @MainActor
    static func record(scope: String, item: DutyExecution.Item, value: DutyExecution.Report?) throws -> Reports {
        var reports = try read(scope: scope)
        guard !item.duplicate, reports[item.key] == item.report else { throw CocoaError(.fileWriteUnknown) }
        reports[item.key] = value
        try JSONEncoder().encode(reports).write(to: url(scope: scope), options: [.atomic, .completeFileProtection])
        return reports
    }
}
