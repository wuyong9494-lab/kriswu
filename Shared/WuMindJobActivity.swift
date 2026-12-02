import ActivityKit
import Foundation

/// Live Activity attributes for long-running WUMIND studio jobs (Video / Image / PPT / 3D).
/// Shared between the main app target (`ShiftReminder`) and the widget extension (`ShiftWidget`).
/// Keep dependency-free from `ShiftCore` because `ShiftWidget` only compiles `Widget/` + `Shared/`.
struct WuMindJobActivityAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        /// 0...100 clamped progress.
        var progress: Int
        /// queued | running | completed | failed | unconfirmed
        var phaseRaw: String
        /// Localized short status line shown on Lock Screen & Dynamic Island.
        var statusText: String
        /// Job start timestamp for live elapsed counter while running.
        var startedAt: Date
    }

    var workID: String
    var workTypeTitle: String
    var iconName: String
    var title: String
    /// Sanitized WUMIND storage owner ID so account switch / sign-out can never leak across accounts.
    var ownerID: String

    var deepLinkURL: URL? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encoded = workID.addingPercentEncoding(withAllowedCharacters: allowed) ?? workID
        return URL(string: "shiftreminder://wumind/work/\(encoded)")
    }
}
