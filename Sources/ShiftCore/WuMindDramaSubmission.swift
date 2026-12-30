import Foundation

/// Stored with the shot before sending a billable request. Never contains a session token.
public struct WuMindDramaSubmission: Codable, Equatable, Sendable {
    public let origin: WuMindManagedVideoSubmission
    public let workID: String
    public let engine: WuMindDramaVideoEngine
    public let estimatedYuan: Double
    public let prompt: String
    public let usedReference: Bool
    public let usedKeyframe: Bool

    public init(origin: WuMindManagedVideoSubmission, workID: String, engine: WuMindDramaVideoEngine,
                estimatedYuan: Double, prompt: String, usedReference: Bool, usedKeyframe: Bool) {
        self.origin = origin
        self.workID = workID
        self.engine = engine
        self.estimatedYuan = estimatedYuan
        self.prompt = prompt
        self.usedReference = usedReference
        self.usedKeyframe = usedKeyframe
    }
}

public extension WuMindDramaShot {
    var hasPendingVideo: Bool {
        pendingOwnKling != nil || pendingSubmission != nil || [pendingGatewayJobID, pendingIdempotencyKey].contains {
            $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    /// Describe the original submission even after a channel or model change.
    var pendingVideoDescription: String {
        guard hasPendingVideo else { return "" }
        var fields = [pendingOwnKling == nil ? "内置" : "自有 · 可灵"]
        if let model = pendingOwnKling?.modelID ?? pendingModelID, !model.isEmpty { fields.append(model) }
        if let cost = pendingOwnKling?.estimatedYuan ?? pendingSubmission?.estimatedYuan, cost.isFinite, cost > 0 {
            fields.append(String(format: "原预估 ¥%.2f", cost))
        }
        return fields.joined(separator: " · ")
    }

    mutating func clearPendingVideo() {
        pendingGatewayJobID = nil
        pendingIdempotencyKey = nil
        pendingModelID = nil
        pendingRequestedSeconds = nil
        pendingSubmittedAt = nil
        pendingSubmission = nil
        pendingOwnKling = nil
    }
}

/// The store serializes reservations on MainActor. Persisted receipts replace in-memory
/// reservations as soon as a video is submitted, including after a cold start.
public struct WuMindDramaBudget {
    private var holds: [UUID: (project: UUID, amount: Double)] = [:]
    public init() {}

    public func outstanding(for project: WuMindShortDramaProject) -> Double {
        let pending = project.shots.reduce(0.0) { sum, shot in
            guard shot.hasPendingVideo else { return sum }
            // No reliable price for an old in-flight job. Resolve it before spending a capped budget.
            return sum + (shot.pendingSubmission?.estimatedYuan ?? shot.pendingOwnKling?.estimatedYuan ?? project.budgetCapYuan ?? 0)
        }
        return holds.values.reduce(pending) { $0 + ($1.project == project.id ? $1.amount : 0) }
    }

    public mutating func reserve(_ amount: Double, for project: WuMindShortDramaProject) -> UUID? {
        guard amount.isFinite, amount >= 0 else { return nil }
        if let cap = project.budgetCapYuan, cap > 0 {
            guard amount > 0, project.actualSpentYuan + outstanding(for: project) + amount <= cap + 0.0000001 else { return nil }
        }
        let id = UUID()
        holds[id] = (project.id, amount)
        return id
    }

    public mutating func release(_ id: UUID) {
        holds.removeValue(forKey: id)
    }
}

/// Match the gateway's UTF-16 count and four-decimal yuan rounding.
public enum WuMindDramaAudioPricing {
    public static func speech(_ text: String) -> Double {
        max(0.02, (Double(text.utf16.count) * 1.8).rounded() / 10_000)
    }
    public static func transcription(byteCount: Int) -> Double {
        let size = Double(byteCount) / 1_048_576
        return min(1.5, (600 + max(0, size - 1) * 400).rounded() / 10_000)
    }
}
