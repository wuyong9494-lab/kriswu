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
    let unexpected: Int
    let checkedAt: Date

    init(_ passes: [UpcomingPass], lead: Int, enabled: Bool, authorized: Bool,
         pending: [Request], now: Date, calendar: Calendar) {
        checkedAt = now
        let slots = NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: lead, now: now, calendar: calendar)
        let expected = Set(slots.map { $0.pass.id })
        // A request can still be pending when its time is now <15 s away.
        // Match against its payload and fire date, not just its slot number.
        var remaining = pending
        let imminent = NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: lead,
            now: now.addingTimeInterval(-15), maxCount: 16, calendar: calendar)
        var byPass: [String: NotificationPlanner.PassSlot] = [:]
        for slot in imminent + slots { byPass[slot.pass.id] = slot }
        var result: [Row] = []
        for pass in passes.sorted(by: { $0.start < $1.start }) {
            let fire = Date(timeIntervalSince1970: floor(pass.start.timeIntervalSince1970 / 60) * 60 - Double(lead) * 60)
            let state: Status
            if !enabled { state = .disabled }
            else if !authorized { state = .denied }
            else if pass.start.timeIntervalSince(now) > 86_400 { state = .outside }
            else if let slot = byPass[pass.id], let index = remaining.firstIndex(where: {
                $0.id.hasPrefix("pass-upcoming-") && $0.fire == slot.fire &&
                $0.title == slot.notification.title && $0.body == slot.notification.body
            }) {
                state = .registered
                remaining.remove(at: index)
            } else if fire.timeIntervalSince(now) < 15 { state = .late }
            else if expected.contains(pass.id) { state = .unverified }
            else { state = .queued }
            result.append(.init(pass: pass, fire: fire, status: state))
        }
        rows = result
        unexpected = remaining.filter { $0.id.hasPrefix("pass-upcoming-") }.count
    }
}
