import Foundation
import LocalAuthentication
import CryptoKit

@MainActor
extension WuMindStore {
    // Only a presence bit is stored. It can block implicit registration, never
    // identify a user, authorize a request or unlock an existing wallet.
    private var rosterWalletFlag: String? {
        guard let address = try? WuMindGatewayConfiguration.address(gatewayBaseURL),
              !AppAccountManager.shared.isExternalRestricted, !AppStore.isDemo else { return nil }
        return "Yong.rosterWalletWasPresent." + address
    }

    var hadRosterWallet: Bool {
        guard let flag = rosterWalletFlag else { return false }
        return UserDefaults.standard.bool(forKey: flag)
    }

    func rememberRosterWallet() {
        guard let flag = rosterWalletFlag, WuMindIdentityPolicy.isWallet(managedAccountID),
              !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
    }

    private func mayReconnectRoster(_ id: String) -> Bool {
        !needsProtectedStoreReload && WuMindIdentityPolicy.mayReconnect(
            savedID: managedAccountID, requestedID: id,
            gateway: gatewayBaseURL, bundled: WuMindGatewayConfiguration.bundledAddress(),
            external: AppAccountManager.shared.isExternalRestricted, demo: AppStore.isDemo,
            busy: isGenerating || isSyncingCloud
        )
    }

    /// This candidate is never displayed before device and gateway verification.
    var reconnectableRosterID: String? {
        guard !needsProtectedStoreReload, !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
              managedAccountID.isEmpty || managedAccountID.hasPrefix("WM-LOC-"),
              gatewayBaseURL == WuMindGatewayConfiguration.bundledAddress(),
              let id = Keychain.wuMindRosterCandidate(for: gatewayBaseURL),
              mayReconnectRoster(id) else { return nil }
        return id
    }

    /// This action never calls ensureManagedAccount, charges a model or writes a credential.
    func verifyExistingWallet() async throws {
        let id = managedAccountID
        guard let token = managedSessionToken, !token.isEmpty,
              WuMindIdentityPolicy.isWallet(id), gatewayBaseURL == WuMindGatewayConfiguration.bundledAddress()
        else { throw WuMindGatewayClient.GatewayError.unauthorized }
        let request = WuMindManagedRequest(gateway: gatewayBaseURL, accountID: id, sessionID: managedSessionID, token: token)
        let status = try await WuMindGatewayClient().fetchAccountStatus(gatewayURL: request.gateway, userToken: token)
        try validateManagedRequest(request, responseUserID: status.userID)
        rememberRosterWallet()
        managedAccountStatus = status
        managedBalanceYuan = status.balanceYuan
    }

    /// Repair a missing local settings pointer, never a lost token. Both device
    /// authentication and a live server match are required before opening any data.
    func reconnectExistingWallet(_ id: String) async throws {
        let generation = managedSessionID
        let owner = currentStorageOwnerID
        let gateway = gatewayBaseURL
        func validate() throws {
            try Task.checkCancellation()
            guard generation == managedSessionID, owner == currentStorageOwnerID, gateway == gatewayBaseURL,
                  mayReconnectRoster(id)
            else { throw WuMindGatewayClient.GatewayError.unauthorized }
        }
        try validate()
        let context = LAContext()
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "验证本人并重新连接本机已有的内置账号") else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        try validate()
        guard let token = Keychain.wuMindGatewayUserToken(for: gateway, accountID: id), !token.isEmpty,
              !token.hasPrefix("wm_ext_") else { throw WuMindGatewayClient.GatewayError.unauthorized }
        let status = try await WuMindGatewayClient().fetchAccountStatus(gatewayURL: gateway, userToken: token)
        try validate()
        guard status.userID == id, status.registeredRole != "externalUser",
              Keychain.wuMindGatewayUserToken(for: gateway, accountID: id) == token else {
            throw WuMindGatewayClient.GatewayError.unauthorized
        }
        if managedAccountID != id {
            saveNow()
            managedAccountID = id
            reloadForCurrentAccount()
        }
        managedAccountStatus = status
        managedBalanceYuan = status.balanceYuan
        rememberRosterWallet()
        registeredDisplayName = status.displayName ?? registeredDisplayName
        registeredRole = status.registeredRole ?? registeredRole
        saveSettingsOnly()
    }

    var backupOwner: String {
        SHA256.hash(data: Data([gatewayBaseURL, managedAccountID].joined(separator: "\u{0}").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
