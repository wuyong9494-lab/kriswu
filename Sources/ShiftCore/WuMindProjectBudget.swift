import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The bearer session supplies account identity. The gateway uses priorMicros only at initial bind.
public struct WuMindProjectBudget: Equatable, Sendable {
    public let projectID: UUID
    public let capMicros: Int?
    public let priorMicros: Int
    public var capYuan: Double? { capMicros.map { Double($0) / 1_000_000 } }

    public init(projectID: UUID, capYuan: Double?, priorYuan: Double) throws {
        self.projectID = projectID
        self.capMicros = try capYuan.map { try Self.micros($0, minimum: 1) }
        self.priorMicros = try Self.micros(priorYuan, minimum: 0)
    }

    static let maxAmount = 9_007_199_254_740_991 // Number.MAX_SAFE_INTEGER
    private static func micros(_ amount: Double, minimum: Int) throws -> Int {
        let value = (amount * 1_000_000).rounded()
        guard amount.isFinite, amount >= 0, value >= Double(minimum), value <= Double(maxAmount) else {
            throw WuMindGatewayClient.GatewayError.budgetRejected(.invalid)
        }
        return Int(value)
    }

    func setHeaders(_ request: inout URLRequest, idempotencyKey: String?) throws {
        guard let key = idempotencyKey, (1...96).contains(key.utf8.count),
              key.range(of: #"[^A-Za-z0-9_.:-]"#, options: .regularExpression) == nil else {
            throw WuMindGatewayClient.GatewayError.budgetRejected(.invalid)
        }
        request.setValue(projectID.uuidString, forHTTPHeaderField: "X-WuMind-Project-ID")
        request.setValue(String(capMicros ?? 0), forHTTPHeaderField: "X-WuMind-Project-Cap-Micros")
        request.setValue(String(priorMicros), forHTTPHeaderField: "X-WuMind-Project-Prior-Micros")
    }
}

/// Only explicit budget refusals can release a local video receipt. A lost reply is inconclusive.
public enum WuMindBudgetRejection: String, Sendable {
    case invalid = "project_budget_invalid"
    case changed = "project_budget_changed"
    case exceeded = "project_budget_exceeded"
    case unsupported = "project_budget_unsupported"

    public var message: String {
        switch self {
        case .invalid: return "项目预算或提交信息无效，请重新确认设置。"
        case .changed: return "其他设备已修改本集预算，请同步预算并重新确认。"
        case .exceeded: return "本集剩余预算不足，请先核对已用金额和待确认任务。"
        case .unsupported: return "当前网关不支持项目预算，请联系管理员更新网关。"
        }
    }
}

public struct WuMindProjectBudgetStatus: Decodable, Equatable, Sendable {
    public let version: Int
    public let projectID: UUID
    public let capMicros: Int?
    public let reservedMicros: Int
    public let spentMicros: Int
    public let revision: Int

    public var capYuan: Double? { capMicros.map { Double($0) / 1_000_000 } }
    public var reservedYuan: Double { Double(reservedMicros) / 1_000_000 }
    public var spentYuan: Double { Double(spentMicros) / 1_000_000 }

    private enum CodingKeys: String, CodingKey {
        case version, projectID, capMicros, reservedMicros, spentMicros, revision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        // An omitted cap is malformed. Only explicit null can disable the limit.
        capMicros = try c.decode(Int?.self, forKey: .capMicros)
        reservedMicros = try c.decode(Int.self, forKey: .reservedMicros)
        spentMicros = try c.decode(Int.self, forKey: .spentMicros)
        revision = try c.decode(Int.self, forKey: .revision)
        let upper = WuMindProjectBudget.maxAmount
        guard version == 1, (0...upper).contains(revision), (0...upper).contains(spentMicros),
              (0...upper).contains(reservedMicros), (1...upper).contains(capMicros ?? 1),
              revision > 0 || (capMicros == nil && reservedMicros == 0 && spentMicros == 0) else {
            throw WuMindGatewayClient.GatewayError.invalidResponse
        }
    }
}

extension WuMindGatewayClient {
    /// Legacy endpoints cannot silently bypass caps. Only explicitly scoped requests use these paths.
    internal func billableRequest(
        gatewayURL: String, userToken: String, path: String, timeout: TimeInterval,
        idempotencyKey: String?, projectBudget: WuMindProjectBudget?
    ) throws -> URLRequest {
        let route = projectBudget == nil ? path : "/v1/budgeted/" + String(path.dropFirst("/v1/".count))
        let url = try makeURL(base: gatewayURL, path: route)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(userToken)", forHTTPHeaderField: "Authorization")
        try projectBudget?.setHeaders(&request, idempotencyKey: idempotencyKey)
        if let key = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue(String(key.prefix(96)), forHTTPHeaderField: "Idempotency-Key")
        }
        return request
    }

    public func projectBudgetStatus(
        gatewayURL: String, userToken: String, projectID: UUID
    ) async throws -> WuMindProjectBudgetStatus {
        try await requestProjectBudget(gatewayURL: gatewayURL, userToken: userToken, projectID: projectID)
    }

    public func updateProjectBudget(
        gatewayURL: String, userToken: String, budget: WuMindProjectBudget, expectedRevision: Int
    ) async throws -> WuMindProjectBudgetStatus {
        guard (0..<WuMindProjectBudget.maxAmount).contains(expectedRevision) else {
            throw GatewayError.budgetRejected(.invalid)
        }
        let result = try await requestProjectBudget(gatewayURL: gatewayURL, userToken: userToken,
            projectID: budget.projectID, update: budget, revision: expectedRevision)
        guard result.capMicros == budget.capMicros, result.revision > expectedRevision else {
            throw GatewayError.invalidResponse
        }
        return result
    }

    private func requestProjectBudget(
        gatewayURL: String, userToken: String, projectID: UUID,
        update: WuMindProjectBudget? = nil, revision: Int = 0
    ) async throws -> WuMindProjectBudgetStatus {
        let url = try makeURL(base: gatewayURL, path: "/v1/project-budget")
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("Bearer \(userToken)", forHTTPHeaderField: "Authorization")
        req.setValue(projectID.uuidString, forHTTPHeaderField: "X-WuMind-Project-ID")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let update {
            req.httpMethod = "PUT"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "revision": revision, "capMicros": update.capMicros.map { $0 as Any } ?? NSNull(),
                "priorMicros": update.priorMicros
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            req.httpMethod = "GET"
        }
        let status: WuMindProjectBudgetStatus = try await performJSON(req, maxBytes: 16_384)
        guard status.projectID == projectID else { throw GatewayError.invalidResponse }
        return status
    }

    public func clearAudioCache(gatewayURL: String, userToken: String) async throws -> Int {
        struct Result: Decodable { let ok: Bool; let cleared: Int }
        let url = try makeURL(base: gatewayURL, path: "/v1/audio/cache")
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(userToken)", forHTTPHeaderField: "Authorization")
        let result: Result = try await performJSON(req, maxBytes: 4096)
        guard result.ok, result.cleared >= 0 else { throw GatewayError.invalidResponse }
        return result.cleared
    }
}
