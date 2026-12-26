import Foundation

/// Local receipt written before a billable POST. Never infer its origin from a cloud work,
/// the current login, or a newly selected gateway.
public struct WuMindManagedVideoSubmission: Codable, Equatable, Sendable {
    public let gateway: String
    public let accountID: String
    public let idempotencyKey: String

    public init?(gateway: String, accountID: String, idempotencyKey: String) {
        guard let address = try? WuMindGatewayConfiguration.address(gateway),
              !accountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !idempotencyKey.isEmpty, idempotencyKey.count <= 96,
              idempotencyKey == idempotencyKey.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        self.gateway = address
        self.accountID = accountID
        self.idempotencyKey = idempotencyKey
    }

    public func matches(gateway: String, accountID: String, idempotencyKey: String?) -> Bool {
        guard let idempotencyKey else { return false }
        return self == Self(gateway: gateway, accountID: accountID, idempotencyKey: idempotencyKey)
    }

    /// A missing lookup result, a legacy gateway and a transport failure are all inconclusive.
    /// The caller keeps this receipt until a verified VID is saved or a rejection is definite.
    public func recover(
        gateway: String, accountID: String, idempotencyKey: String?,
        token: String, client: WuMindGatewayClient
    ) async throws -> WuMindManagedVideoJob? {
        guard !token.isEmpty, matches(gateway: gateway, accountID: accountID, idempotencyKey: idempotencyKey) else {
            return nil
        }
        return try await client.recoverManagedVideo(
            gatewayURL: self.gateway, userToken: token, idempotencyKey: self.idempotencyKey
        )
    }

    /// Apply only to a new POST. A rejection of a subsequent GET cannot disprove acceptance.
    public static func isDefinitiveRejection(_ error: Error) -> Bool {
        guard let error = error as? WuMindGatewayClient.GatewayError else { return false }
        switch error {
        case .invalidGatewayURL, .unauthorized, .insufficientBalance, .modelNotEnabled, .budgetRejected,
             .upstreamAuthFailed, .upstreamBalanceInsufficient:
            return true
        default:
            return false
        }
    }
}
