import Foundation

extension Notification.Name {
    /// Posted on MainActor whenever the active WUMIND account storage owner changes (login / switch / sign-out).
    static let wumindAccountScopeDidChange = Notification.Name("com.kriswu.wumind.accountScopeDidChange")
}

/// Central @MainActor account-isolation registry so EVERY studio/store (chat drafts, Short Drama,
/// Spatial 3D, PPT, Tender, Agent OS) isolates its local files & UserDefaults per account AND
/// automatically clears in-memory state when switching or signing out on shared devices (e.g. office iPad),
/// without creating circular singleton initialization deadlocks.
@MainActor
final class WuMindAccountScopeRegistry {
    static let shared = WuMindAccountScopeRegistry()

    private(set) var activeOwnerID: String = "local"
    private var handlers: [UUID: @MainActor (String) -> Void] = [:]

    private init() {
        let ext = AppAccountManager.shared.externalProfile
        activeOwnerID = WuMindAccountStorageScope.resolvedOwnerID(
            managedAccountID: "",
            externalWuMindUserID: ext?.wumindUserID,
            externalProfileID: ext?.id
        )
    }

    /// Shared Application Support root (`Application Support/WuMindLocal`).
    static func localBaseFolderURL(create: Bool) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent("WuMindLocal", isDirectory: true)
        if create {
            try? FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
        }
        return root
    }

    /// Returns `<Application Support>/WuMindLocal/Accounts/<ownerID>/<moduleName>/`.
    func moduleDirectoryURL(moduleName: String, ownerID: String? = nil, create: Bool) -> URL {
        let owner = ownerID ?? activeOwnerID
        let dir = WuMindAccountStorageScope.moduleDirectoryURL(
            baseFolder: Self.localBaseFolderURL(create: create),
            ownerID: owner,
            moduleName: moduleName
        )
        if create {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
        }
        return dir
    }

    func defaultsKey(_ prefix: String, ownerID: String? = nil) -> String {
        WuMindAccountStorageScope.scopedDefaultsKey(prefix: prefix, ownerID: ownerID ?? activeOwnerID)
    }

    /// Registers a lazily-initialized store to be wiped & reloaded whenever the active account changes.
    @discardableResult
    func registerAccountSwitchHandler(_ handler: @escaping @MainActor (String) -> Void) -> UUID {
        let id = UUID()
        handlers[id] = handler
        return id
    }

    func unregisterAccountSwitchHandler(_ id: UUID) {
        handlers.removeValue(forKey: id)
    }

    /// Called by `WuMindStore` on initial load (`broadcast: false`) and on account switch/sign-out (`broadcast: true`).
    func setActiveOwner(_ ownerID: String, broadcast: Bool) {
        let normalized = WuMindAccountStorageScope.sanitize(ownerID)
        let changed = normalized != activeOwnerID
        activeOwnerID = normalized
        guard broadcast else { return }
        if changed || !handlers.isEmpty {
            for handler in handlers.values {
                handler(normalized)
            }
            NotificationCenter.default.post(
                name: .wumindAccountScopeDidChange,
                object: nil,
                userInfo: ["ownerID": normalized]
            )
        }
    }
}
