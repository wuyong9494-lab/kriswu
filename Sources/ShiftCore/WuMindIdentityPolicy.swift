import Foundation

/// An authenticated app session can confirm an association, never grant a role.
enum WuMindIdentityPolicy {
    static func isWallet(_ account: String) -> Bool {
        account.utf8.count == 9 && account.hasPrefix("WM-")
            && account.utf8.dropFirst(3).allSatisfy { (48...57).contains($0) }
    }

    static func mayReconnect(savedID: String, requestedID: String, gateway: String, bundled: String?,
                             external: Bool, demo: Bool, busy: Bool) -> Bool {
        !external && !demo && !busy && !gateway.isEmpty && gateway == bundled && isWallet(requestedID)
            && (savedID.isEmpty || savedID == requestedID || savedID.hasPrefix("WM-LOC-"))
    }

    static func canMergeBackup(savedOwner: String?, currentOwner: String, hasSession: Bool) -> Bool {
        // Old offline envelopes have no identity field. They retain passphrase-only import.
        guard let savedOwner else { return true }
        return hasSession && !savedOwner.isEmpty && savedOwner == currentOwner
    }

    static func safeMergeCount<ID: Hashable>(local: [ID], incoming: [ID], limit: Int) -> Bool {
        Set(local).union(incoming).count <= limit
    }
}
