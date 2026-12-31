import Foundation

/// One device-only Keychain entry holds both the bearer and its issuing gateway and account.
struct WuMindGatewayCredential: Codable {
    private let gateway: String
    private let accountID: String
    private let token: String

    // Absence of a matching bearer can also mean the device is locked, the
    // gateway changed, or the settings and Keychain belong to different users.
    static func permitsFirstRegistration(accountID: String, slotIsMissing: Bool, priorWallet: Bool = false) -> Bool {
        !priorWallet && slotIsMissing && (accountID.isEmpty || accountID.hasPrefix("WM-LOC-"))
    }

    init?(gateway: String, accountID: String, token: String) {
        guard let address = try? WuMindGatewayConfiguration.address(gateway),
              !accountID.isEmpty, !token.isEmpty else { return nil }
        self.gateway = address
        self.accountID = accountID
        self.token = token
    }

    func token(for address: String, accountID: String) -> String? {
        guard !token.isEmpty, !accountID.isEmpty, accountID == self.accountID,
              (try? WuMindGatewayConfiguration.address(address)) == gateway else { return nil }
        return token
    }

    /// A candidate for device authentication only. Never a grant to open the wallet.
    func rosterCandidate(for address: String) -> String? {
        guard WuMindIdentityPolicy.isWallet(accountID),
              let bearer = token(for: address, accountID: accountID),
              bearer.hasPrefix("wm_live_"), bearer.count > "wm_live_".count else { return nil }
        return accountID
    }
}

/// Transient only. Never persist or log a request or its bearer.
struct WuMindManagedRequest: Sendable {
    let gateway: String
    let accountID: String
    let sessionID: UUID
    let token: String

    func matches(gateway: String, accountID: String, sessionID: UUID,
                 token: String?, responseUserID: String? = nil) -> Bool {
        !gateway.isEmpty && !accountID.isEmpty && !self.token.isEmpty
            && self.gateway == gateway && self.accountID == accountID
            && self.sessionID == sessionID && self.token == token
            && (responseUserID == nil || responseUserID == accountID)
    }
}
