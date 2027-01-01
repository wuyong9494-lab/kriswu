import Foundation

/// A pending request proves registration only. App slot identifiers are reused across batches.
struct DutyPassCoverage: Sendable {
    struct Request: Sendable {
        let id: String
        let fire: Date?
        let title, body: String
    }
    enum Status: Equatable, Sendable {
        case registered, unverified, queued, late, outside, disabled, denied
    }
    struct Row: Identifiable, Sendable {
        let pass: UpcomingPass
        var id: String { pass.id }
        let fire: Date
        let status: Status
    }
    let rows: [Row]
    let removals: [String]
    let additions: [PlannedNotification]
    var unexpected: Int { removals.count }
    let checkedAt: Date

    init(_ passes: [UpcomingPass], lead: Int, enabled: Bool, authorized: Bool,
         pending: [Request], now: Date, calendar: Calendar) {
        checkedAt = now
        var remaining = pending.filter { $0.id.hasPrefix("pass-upcoming-") }
        var keptIDs = Set<String>(), registered = Set<String>()
        func keep(_ slot: NotificationPlanner.PassSlot) -> Bool {
            guard let index = remaining.firstIndex(where: {
                $0.fire == slot.fire && $0.title == slot.notification.title && $0.body == slot.notification.body
            }) else { return false }
            keptIDs.insert(remaining.remove(at: index).id)
            registered.insert(slot.pass.id)
            return true
        }
        let limit = 8
        let slots = enabled && authorized ? NotificationPlanner.upcomingSlots(
            passes: passes, leadMinutes: lead, now: now, maxCount: limit,
            calendar: calendar, keepImminent: keep) : []
        let expected = Set(slots.map { $0.pass.id })
        // Match all future requests before assigning a new ID. A kept request
        // may occupy a different slot from its rank in today's plan.
        let missing = slots.filter { !registered.contains($0.pass.id) && !keep($0) }
        let available = (0..<limit).map { "pass-upcoming-\($0)" }.filter { !keptIDs.contains($0) }
        additions = zip(missing, available).map { slot, id in
            var notification = slot.notification
            notification.id = id
            return notification
        }
        removals = remaining.map(\.id)
        var result: [Row] = []
        for pass in passes.sorted(by: { $0.start < $1.start }) {
            let fire = Date(timeIntervalSince1970: floor(pass.start.timeIntervalSince1970 / 60) * 60 - Double(lead) * 60)
            let state: Status
            if !enabled { state = .disabled }
            else if !authorized { state = .denied }
            else if pass.start.timeIntervalSince(now) > 86_400 { state = .outside }
            else if registered.contains(pass.id) { state = .registered }
            else if fire.timeIntervalSince(now) < 15 { state = .late }
            else if expected.contains(pass.id) { state = .unverified }
            else { state = .queued }
            result.append(.init(pass: pass, fire: fire, status: state))
        }
        rows = result
    }
}
