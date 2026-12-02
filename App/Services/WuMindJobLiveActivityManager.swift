import ActivityKit
import Foundation
import UIKit

/// Drives Dynamic Island & Lock Screen Live Activities for long-running WUMIND studio jobs
/// (Video / Image / PPT / 3D). Strictly scoped per WUMIND account and auto-cleared on account switch.
@MainActor
enum WuMindJobLiveActivityManager {
    /// Starts or updates the Live Activity matching `work`.
    /// Terminal states (`completed` / `failed`) update the Lock Screen banner briefly and auto-dismiss.
    static func sync(work: WuMindLocalWork) {
        guard !AppStore.isDemo,
              WuMindJobLiveActivityPolicy.shouldTrack(workType: work.workType),
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let owner = WuMindAccountStorageScope.sanitize(work.ownerID)
        let phase = WuMindJobLiveActivityPolicy.phase(forWorkStatus: work.status)
        let progress = WuMindJobLiveActivityPolicy.clampedProgress(work.progress, phase: phase)
        let statusText = WuMindJobLiveActivityPolicy.statusText(
            phase: phase,
            progress: progress,
            workTypeTitle: work.workType.title
        )
        let state = WuMindJobActivityAttributes.ContentState(
            progress: progress,
            phaseRaw: phase.rawValue,
            statusText: statusText,
            startedAt: work.createdAt
        )

        // End any activity belonging to a different account before showing this account's job.
        for activity in Activity<WuMindJobActivityAttributes>.activities where activity.attributes.ownerID != owner {
            let id = activity.id
            Task { await endActivity(id: id, finalState: nil, dismissAfterSeconds: nil) }
        }

        let existing = Activity<WuMindJobActivityAttributes>.activities.first(where: {
            $0.attributes.workID == work.id && $0.activityState == .active
        })

        if let existing {
            let id = existing.id
            if WuMindJobLiveActivityPolicy.isTerminal(phase) {
                let linger: TimeInterval = phase == .completed ? 120 : 45
                Task { await endActivity(id: id, finalState: state, dismissAfterSeconds: linger) }
            } else if existing.content.state != state {
                let staleDate = Date().addingTimeInterval(30 * 60)
                Task { await updateActivity(id: id, state: state, staleDate: staleDate) }
            }
            return
        }

        // iOS only allows starting a new Live Activity while the app is foregrounded, and only for active jobs.
        guard !WuMindJobLiveActivityPolicy.isTerminal(phase),
              UIApplication.shared.applicationState == .active else {
            return
        }

        let cleanTitle = work.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let attrs = WuMindJobActivityAttributes(
            workID: work.id,
            workTypeTitle: work.workType.title,
            iconName: work.workType.iconName,
            title: cleanTitle.isEmpty ? "\(work.workType.title)任务" : String(cleanTitle.prefix(60)),
            ownerID: owner
        )
        let staleDate = Date().addingTimeInterval(30 * 60)
        _ = try? Activity.request(
            attributes: attrs,
            content: ActivityContent(state: state, staleDate: staleDate),
            pushType: nil
        )
    }

    /// Ends the Live Activity for a single work (e.g. deleted by user).
    static func end(workID: String) {
        for activity in Activity<WuMindJobActivityAttributes>.activities where activity.attributes.workID == workID {
            let id = activity.id
            Task { await endActivity(id: id, finalState: nil, dismissAfterSeconds: nil) }
        }
    }

    /// Ends all WUMIND job Live Activities (account switch / sign-out).
    static func endAll() {
        for activity in Activity<WuMindJobActivityAttributes>.activities {
            let id = activity.id
            Task { await endActivity(id: id, finalState: nil, dismissAfterSeconds: nil) }
        }
    }

    /// Ends activities that do not belong to `ownerID` (defensive cleanup on reload).
    static func endActivitiesNotOwned(by ownerID: String) {
        let sanitized = WuMindAccountStorageScope.sanitize(ownerID)
        for activity in Activity<WuMindJobActivityAttributes>.activities where activity.attributes.ownerID != sanitized {
            let id = activity.id
            Task { await endActivity(id: id, finalState: nil, dismissAfterSeconds: nil) }
        }
    }

    // Activity handles aren't Sendable; cross executor boundaries with value data only.
    private nonisolated static func updateActivity(
        id: String,
        state: WuMindJobActivityAttributes.ContentState,
        staleDate: Date
    ) async {
        guard let activity = Activity<WuMindJobActivityAttributes>.activities.first(where: { $0.id == id }),
              activity.activityState == .active else { return }
        await activity.update(ActivityContent(state: state, staleDate: staleDate))
    }

    private nonisolated static func endActivity(
        id: String,
        finalState: WuMindJobActivityAttributes.ContentState?,
        dismissAfterSeconds: TimeInterval?
    ) async {
        guard let activity = Activity<WuMindJobActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        let content = finalState.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = dismissAfterSeconds.map {
            .after(Date().addingTimeInterval($0))
        } ?? .immediate
        await activity.end(content, dismissalPolicy: policy)
    }
}
