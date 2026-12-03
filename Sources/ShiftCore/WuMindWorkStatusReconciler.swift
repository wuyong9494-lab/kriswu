import Foundation

/// Pure, deterministic reconciliation rules preventing finished WuMind works (e.g., generated images
/// whose binary asset already exists locally or in R2) from regressing back to stale cloud progress
/// such as `in_progress / 15%`.
public enum WuMindWorkStatusReconciler {
    public struct Result: Equatable, Sendable {
        public let status: String
        public let progress: Int
        public let needsCloudRepair: Bool

        public init(status: String, progress: Int, needsCloudRepair: Bool) {
            self.status = status
            self.progress = progress
            self.needsCloudRepair = needsCloudRepair
        }
    }

    /// True when the work type produces a final deliverable file upon completion (i.e. not an async
    /// long-polling job whose intermediate state could carry a placeholder before completion).
    public static func promotesWithBinaryAsset(_ workType: WuMindWorkType) -> Bool {
        switch workType {
        case .image, .ppt, .scene3d, .document, .code:
            return true
        case .video:
            return false
        }
    }

    private static func isActiveStatus(_ status: String) -> Bool {
        status == "queued" || status == "in_progress" || status == "status_unknown"
    }

    /// Self-heals a locally stored work record when its finished asset is already present.
    public static func healLocalStatus(
        status: String,
        progress: Int,
        workType: WuMindWorkType,
        hasLocalAsset: Bool,
        hasRemoteAsset: Bool,
        assetSyncState: WuMindAssetSyncState?
    ) -> Result {
        let clampedProgress = max(0, min(100, progress))
        if status == "completed" {
            return Result(status: "completed", progress: 100, needsCloudRepair: false)
        }
        let hasReadyAsset = hasLocalAsset || hasRemoteAsset || assetSyncState == .synced
        if promotesWithBinaryAsset(workType) && hasReadyAsset && isActiveStatus(status) {
            return Result(status: "completed", progress: 100, needsCloudRepair: true)
        }
        return Result(status: status, progress: clampedProgress, needsCloudRepair: false)
    }

    /// Reconciles local work state with a remote cloud row returned by `GET /v1/works`.
    /// Guarantees that:
    /// 1. A locally completed work never regresses to remote `queued` / `in_progress`.
    /// 2. Any non-video work that already has its final asset (local or remote R2) promotes to `completed / 100`.
    /// 3. Active in-progress progress never regresses backwards during sync races.
    /// 4. Sets `needsCloudRepair = true` whenever the remote row lags behind authoritative completion.
    public static func reconcile(
        localStatus: String?,
        localProgress: Int?,
        remoteStatus: String,
        remoteProgress: Int,
        workType: WuMindWorkType,
        hasLocalAsset: Bool,
        hasRemoteAsset: Bool,
        assetSyncState: WuMindAssetSyncState?
    ) -> Result {
        let safeRemoteProgress = max(0, min(100, remoteProgress))
        let hasReadyAsset = hasLocalAsset || hasRemoteAsset || assetSyncState == .synced

        // Remote already completed -> authoritative 100%.
        if remoteStatus == "completed" {
            return Result(status: "completed", progress: 100, needsCloudRepair: false)
        }

        // Local already completed OR non-video deliverable binary already exists -> keep completed & repair cloud!
        if localStatus == "completed" && isActiveStatus(remoteStatus) {
            return Result(status: "completed", progress: 100, needsCloudRepair: true)
        }
        if promotesWithBinaryAsset(workType) && hasReadyAsset && isActiveStatus(remoteStatus) {
            return Result(status: "completed", progress: 100, needsCloudRepair: true)
        }

        // Preserve terminal local failure over stale queued/in_progress unless remote explicitly completed.
        if localStatus == "failed" && isActiveStatus(remoteStatus) {
            return Result(status: "failed", progress: 0, needsCloudRepair: true)
        }

        // Both active: never regress progress backwards.
        if let localStatus, let localProgress, isActiveStatus(localStatus), isActiveStatus(remoteStatus) {
            let bestProgress = max(max(0, min(100, localProgress)), safeRemoteProgress)
            return Result(status: remoteStatus, progress: bestProgress, needsCloudRepair: false)
        }

        return Result(status: remoteStatus, progress: safeRemoteProgress, needsCloudRepair: false)
    }
}
