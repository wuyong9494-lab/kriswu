import Foundation

/// The horizon follows the roster calendar, not the device's current time zone.
/// Archived rows remain readable but no stale assignment is promoted to a confirmed handover.
enum DutyRosterStrip {
    typealias Row = (post: String, names: [String])
    struct Evidence {
        var published: Bool
        var stale: Bool
        var conflicts: Set<String>
        var telemetry: [String]
        var relay: String {
            if stale { return "排班待核对" }
            guard published else { return "名单未发布" }
            guard conflicts.isDisjoint(with:telemetry) else { return "接班岗位冲突，需核对" }
            return telemetry.isEmpty ? "未列出遥测人员" : telemetry.joined(separator:"、")
        }
    }

    static func evidence(rows:[Row], matcher:ShiftMatcher, published:Bool, stale:Bool) -> Evidence {
        let names = rows.filter { DutyWorkbench.isStandardTelemetryPost($0.post,matcher:matcher) }
            .flatMap(\.names).filter { !$0.isEmpty }
        var seen = Set<String>()
        return Evidence(published:published, stale:stale, conflicts:DutyAgenda.conflicts(rows:rows,matcher:matcher),
                        telemetry:names.filter { seen.insert($0).inserted })
    }

    static func status(assigned: String?, covered: Bool, stale: Bool) -> String {
        if let name = assigned, !name.isEmpty { return name }
        if stale { return "待核" }
        return covered ? "无分工" : "未发布"
    }
}
