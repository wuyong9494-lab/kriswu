import Foundation
import Security
import CryptoKit
import UIKit

/// 密码保存在系统钥匙串里，不写进普通文件。
enum Keychain {
    enum Key: String {
        case sourcePassword
        case pushPlusToken
        /// 数传识图私钥，只在本机解锁时使用，不同步或迁移。
        case deepSeekPlanAPIKey
        case openAIChatAPIKey, geminiChatAPIKey, claudeChatAPIKey, grokChatAPIKey
        case githubPAT
        case wumindGatewayUserToken, wumindExternalSession
        case dutyHoursDeviceOwner
        case dutyTestPushLease
        case wumindGatewayAdminSecret
        case externalAuthToken
        case volcengineArkAPIKey
        case klingAPIKey
        case klingAccessKey
        case klingSecretKey
        case douyinOpenID
        case douyinAccessToken
        case tripoAPIKey
        case wumindPendingIAPQueue
        case aihubmixAPIKey
        /// WorkBuddy 部门周工作台登录凭证（仅本机存储）
        case workBuddyPlannerSession
    }

    private static func chatKey(_ provider: AIProvider) -> Key {
        switch provider {
        case .openAI: return .openAIChatAPIKey
        case .gemini: return .geminiChatAPIKey
        case .claude: return .claudeChatAPIKey
        case .grok: return .grokChatAPIKey
        }
    }

    private static let providerKeyLock = NSLock()

    // A locked or damaged keychain item must not be confused with a fresh installation.
    private static func readProviderKeys(_ provider: AIProvider, slot: Key, previousBaseURL: String?) throws -> AIProviderCredentialSet {
        var q = query(slot)
        q[kSecAttrSynchronizable as String] = false
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        let raw: String?
        switch status {
        case errSecItemNotFound: raw = nil
        case errSecSuccess:
            guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
                throw MultiProviderAIError.invalidCredential
            }
            raw = text
        default: throw MultiProviderAIError.invalidCredential
        }
        return try AIProviderCredentialSet(stored: raw, provider: provider, previousBaseURL: previousBaseURL)
    }

    static func providerChatAPIKey(_ provider: AIProvider) -> String? {
        providerChatAPIKey(provider, baseURL: AIProviderEndpoints.baseURL(for: provider))
    }

    static func providerChatAPIKey(_ provider: AIProvider, baseURL: String?) -> String? {
        scopedKey(provider, slot: chatKey(provider), baseURL: baseURL, previousBaseURL: AIProviderEndpoints.baseURL(for: provider))
    }

    private static func scopedKey(_ provider: AIProvider, slot: Key, baseURL: String?, previousBaseURL: String?) -> String? {
        providerKeyLock.lock()
        defer { providerKeyLock.unlock() }
        guard let id = try? provider.personalConnectionID(baseURL: baseURL),
              let values = try? readProviderKeys(provider, slot: slot, previousBaseURL: previousBaseURL) else { return nil }
        if values.requiresMigration {
            guard let encoded = try? values.encoded(), setDeviceOnly(encoded, for: slot) else { return nil }
        }
        return values.keys[id]
    }

    @discardableResult
    static func setProviderChatAPIKey(_ value: String, provider: AIProvider) -> Bool {
        setProviderChatAPIKey(value, provider: provider, baseURL: AIProviderEndpoints.baseURL(for: provider))
    }

    @discardableResult
    static func setProviderChatAPIKey(_ value: String, provider: AIProvider, baseURL: String?) -> Bool {
        setScopedKey(value, provider: provider, slot: chatKey(provider), baseURL: baseURL, previousBaseURL: AIProviderEndpoints.baseURL(for: provider))
    }

    private static func setScopedKey(_ value: String, provider: AIProvider, slot: Key, baseURL: String?, previousBaseURL: String?) -> Bool {
        providerKeyLock.lock()
        defer { providerKeyLock.unlock() }
        guard let id = try? provider.personalConnectionID(baseURL: baseURL),
              var values = try? readProviderKeys(provider, slot: slot, previousBaseURL: previousBaseURL) else { return false }
        values.set(value.trimmingCharacters(in: .whitespacesAndNewlines), for: id)
        guard let encoded = try? values.encoded() else { return false }
        return setDeviceOnly(encoded, for: slot)
    }

    private static var activeAIHubMixURL: String { AIProviderEndpoints.aihubmixBaseURL ?? "https://aihubmix.com/v1" }

    static var aihubmixAPIKey: String? { aiHubMixAPIKey(baseURL: activeAIHubMixURL) }

    static func aiHubMixAPIKey(baseURL: String) -> String? {
        scopedKey(.openAI, slot: .aihubmixAPIKey, baseURL: baseURL, previousBaseURL: activeAIHubMixURL)
    }

    @discardableResult
    static func setAIHubMixAPIKey(_ value: String, baseURL: String? = nil) -> Bool {
        setScopedKey(value, provider: .openAI, slot: .aihubmixAPIKey, baseURL: baseURL ?? activeAIHubMixURL, previousBaseURL: activeAIHubMixURL)
    }

    static var githubToken: String? {
        let token = get(.githubPAT)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setGitHubToken(_ value: String) -> Bool {
        setDeviceOnly(value, for: .githubPAT)
    }

    static func wuMindGatewayUserToken(for gateway: String, accountID: String, external: Bool = false) -> String? {
        guard let raw = get(external ? .wumindExternalSession : .wumindGatewayUserToken),
              let session = try? JSONDecoder().decode(WuMindGatewayCredential.self, from: Data(raw.utf8)) else { return nil }
        guard let token = session.token(for: gateway, accountID: accountID),
              external || !token.hasPrefix("wm_ext_") else { return nil }
        return token
    }

    static func wuMindRosterCandidate(for gateway: String) -> String? {
        guard let raw = get(.wumindGatewayUserToken),
              let session = try? JSONDecoder().decode(WuMindGatewayCredential.self, from: Data(raw.utf8)) else { return nil }
        return session.rosterCandidate(for: gateway)
    }

    /// Probe for absence without retrieving the credential. Every error except
    /// item-not-found must stop account creation, including a locked Keychain.
    static func permitsWuMindRegistration(accountID: String, external: Bool, priorWallet: Bool = false) -> Bool {
        var q = query(external ? .wumindExternalSession : .wumindGatewayUserToken)
        q[kSecAttrSynchronizable as String] = false
        let status = SecItemCopyMatching(q as CFDictionary, nil)
        return WuMindGatewayCredential.permitsFirstRegistration(
            accountID: accountID, slotIsMissing: status == errSecItemNotFound, priorWallet: priorWallet
        )
    }

    /// Only an explicit login, pairing, or legacy migration may replace an
    /// existing session. Registration must not win a race against another login.
    static func addFirstWuMindSession(_ token: String, gateway: String, accountID: String, external: Bool) -> Bool {
        guard let session = WuMindGatewayCredential(gateway: gateway, accountID: accountID, token: token),
              let data = try? JSONEncoder().encode(session) else { return false }
        var q = query(external ? .wumindExternalSession : .wumindGatewayUserToken)
        q[kSecAttrSynchronizable as String] = false
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecValueData as String] = data
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func setWuMindGatewayUserToken(_ token: String, gateway: String, accountID: String, external: Bool) -> Bool {
        guard let session = WuMindGatewayCredential(gateway: gateway, accountID: accountID, token: token),
              let data = try? JSONEncoder().encode(session) else { return false }
        return setDeviceOnly(String(decoding: data, as: UTF8.self), for: external ? .wumindExternalSession : .wumindGatewayUserToken)
    }

    static func clearExternalWuMindSession() {
        _ = setDeviceOnly("", for: .wumindExternalSession)
    }

    @MainActor
    static func migrateLegacyWuMindSession(savedGateway: String?, activeGateway: String, accountID: String) {
        guard let savedGateway, let address = try? WuMindGatewayConfiguration.address(savedGateway),
              address == (try? WuMindGatewayConfiguration.address(activeGateway)), !accountID.isEmpty else { return }
        let appAccount = AppAccountManager.shared
        if appAccount.accessRole != .externalUser {
            if let raw = get(.wumindGatewayUserToken), raw.hasPrefix("wm_live_") {
                _ = setWuMindGatewayUserToken(raw, gateway: address, accountID: accountID, external: false)
            }
            return
        }
        // Only migrate a confirmed legacy external bearer. A guest cannot
        // claim, overwrite or delete the internal credential on this device.
        guard appAccount.externalProfile?.wumindUserID == accountID,
              permitsWuMindRegistration(accountID: "", external: true) else { return }
        if let raw = get(.wumindGatewayUserToken),
           let previous = try? JSONDecoder().decode(WuMindGatewayCredential.self, from: Data(raw.utf8)),
           let token = previous.token(for: address, accountID: accountID), token.hasPrefix("wm_ext_"),
           addFirstWuMindSession(token, gateway: address, accountID: accountID, external: true) {
            _ = setDeviceOnly("", for: .wumindGatewayUserToken)
        } else if let legacy = get(.externalAuthToken), legacy.hasPrefix("wm_ext_"),
                  addFirstWuMindSession(legacy, gateway: address, accountID: accountID, external: true) {
            _ = setDeviceOnly("", for: .externalAuthToken)
        }
    }

    static var hasUnboundWuMindGatewayAdminSecret: Bool {
        return get(.wumindGatewayAdminSecret)?.isEmpty == false
    }

    static func wuMindGatewayAdminSecret(for address: String) -> String? {
        guard let id = try? WuMindGatewayConfiguration.administratorCredentialID(for: address) else { return nil }
        return connectorToken(for: id)
    }

    static func setWuMindGatewayAdminSecret(_ value: String, for address: String) -> Bool {
        guard !value.isEmpty,
              let id = try? WuMindGatewayConfiguration.administratorCredentialID(for: address),
              setConnectorToken(value, for: id) else { return false }
        return connectorToken(for: id) == value
    }

    @discardableResult
    static func setExternalAuthToken(_ value: String) -> Bool {
        setDeviceOnly(value, for: .externalAuthToken)
    }

    static var volcengineArkAPIKey: String? {
        let token = get(.volcengineArkAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setVolcengineArkAPIKey(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .volcengineArkAPIKey)
    }

    static var klingAPIKey: String? {
        let token = get(.klingAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setKlingAPIKey(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .klingAPIKey)
    }

    static var klingAccessKey: String? {
        let token = get(.klingAccessKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setKlingAccessKey(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .klingAccessKey)
    }

    static var klingSecretKey: String? {
        let token = get(.klingSecretKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setKlingSecretKey(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .klingSecretKey)
    }

    static var hasKlingOfficialCredentials: Bool {
        klingAPIKey != nil || (klingAccessKey != nil && klingSecretKey != nil)
    }

    static var douyinOpenID: String? {
        let token = get(.douyinOpenID)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setDouyinOpenID(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .douyinOpenID)
    }

    static var douyinAccessToken: String? {
        let token = get(.douyinAccessToken)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setDouyinAccessToken(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .douyinAccessToken)
    }

    static var tripoAPIKey: String? {
        let token = get(.tripoAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token?.isEmpty == false) ? token : nil
    }
    @discardableResult
    static func setTripoAPIKey(_ value: String) -> Bool {
        setDeviceOnly(value.trimmingCharacters(in: .whitespacesAndNewlines), for: .tripoAPIKey)
    }

    static var wumindPendingIAPQueue: String? {
        let raw = get(.wumindPendingIAPQueue)
        return (raw?.isEmpty == false) ? raw : nil
    }
    @discardableResult
    static func setWuMindPendingIAPQueue(_ value: String) -> Bool {
        setDeviceOnly(value, for: .wumindPendingIAPQueue)
    }

    private static func isDeviceOnly(_ key: Key) -> Bool {
        switch key {
        case .deepSeekPlanAPIKey, .openAIChatAPIKey, .geminiChatAPIKey, .claudeChatAPIKey, .grokChatAPIKey,
             .githubPAT, .wumindGatewayUserToken, .wumindExternalSession, .wumindGatewayAdminSecret, .externalAuthToken,
             .volcengineArkAPIKey, .klingAPIKey, .klingAccessKey, .klingSecretKey,
             .douyinOpenID, .douyinAccessToken, .tripoAPIKey, .wumindPendingIAPQueue, .aihubmixAPIKey,
             .workBuddyPlannerSession, .dutyHoursDeviceOwner, .dutyTestPushLease:
            return true
        default: return false
        }
    }

    private static let service: String = {
        #if DEBUG
        // An offline UI review must not look up or change credentials from earlier launches.
        if WuMindChatPageReview.enabled { return "com.kriswu.shiftreminder.qa." + UUID().uuidString }
        #endif
        return "com.kriswu.shiftreminder"
    }()

    private static func query(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }

    private static let legacyDutyOrigin = "duty.legacyCredential.origin.v1"

    /// One device seed, never replaced on lock, read failure, or concurrent creation.
    /// Only its per-service, per-department pseudonym leaves this method.
    @MainActor
    static func dutyHoursDeviceOwner(origin: String, department: String) throws -> String {
        let failure = DutyHoursCollection.Failure.local
        guard UIApplication.shared.isProtectedDataAvailable,
              !origin.isEmpty, !department.isEmpty,
              !origin.utf8.contains(0), !department.utf8.contains(0) else { throw failure }
        var item = query(.dutyHoursDeviceOwner)
        item[kSecAttrSynchronizable as String] = false
        var lookup = item
        lookup[kSecReturnData as String] = true
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        for attempt in 0...1 {
            var result: AnyObject?
            let status = SecItemCopyMatching(lookup as CFDictionary, &result)
            guard UIApplication.shared.isProtectedDataAvailable else { throw failure }
            if status == errSecSuccess {
                guard let attrs = result as? [String: Any],
                      (attrs[kSecAttrAccessible as String] as? String) == (kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String),
                      let seed = attrs[kSecValueData as String] as? Data, seed.count == 32 else { throw failure }
                let context = ["duty-hours-device-v1", origin, department].joined(separator: "\u{0}")
                let mac = HMAC<SHA256>.authenticationCode(for: Data(context.utf8), using: SymmetricKey(data: seed))
                return mac.map { String(format: "%02x", $0) }.joined()
            }
            guard attempt == 0, status == errSecItemNotFound else { throw failure }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecValueData as String] = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            guard UIApplication.shared.isProtectedDataAvailable else { throw failure }
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess || added == errSecDuplicateItem else { throw failure }
            // Read the durable winner in either case, never use an uncommitted candidate.
        }
        throw failure
    }

    /// 旧版单一钥匙串项只留给升级前的自定义站点，不复制其内容，也不用于新版内置站。
    static func bindLegacyDutyOrigin(_ source: String) {
        guard UserDefaults.standard.object(forKey: legacyDutyOrigin) == nil else { return }
        let origin = DutySite.origin(source)
        let legacy = origin == DutySite.origin(DutySite.defaultAddress) ? "" : (origin ?? "")
        UserDefaults.standard.set(legacy, forKey: legacyDutyOrigin)
    }

    private static func dutyQuery(_ source: String) -> [String: Any]? {
        guard let origin = DutySite.origin(source) else { return nil }
        var q = query(.sourcePassword)
        if origin == DutySite.origin(DutySite.defaultAddress) ||
            origin != UserDefaults.standard.string(forKey: legacyDutyOrigin) {
            q[kSecAttrAccount as String] = "duty.sourcePassword." + origin
        }
        return q
    }

    static func dutyPassword(for source: String) -> String? {
        guard var q = dutyQuery(source) else { return nil }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setDutyPassword(_ value: String, for source: String) {
        guard var q = dutyQuery(source) else { return }
        defer { NotificationCenter.default.post(name: .keychainChanged, object: nil) }
        if value.isEmpty {
            SecItemDelete(q as CFDictionary)
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            q.merge(attrs) { _, new in new }
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    static func set(_ value: String, for key: Key) {
        guard key != .dutyHoursDeviceOwner else { return }
        if isDeviceOnly(key) {
            _ = setDeviceOnly(value, for: key)
            return
        }
        SecItemDelete(query(key) as CFDictionary)
        // 「网站」页一直开着：改了密码要告诉它，自动登录才不会还用旧密码
        defer { NotificationCenter.default.post(name: .keychainChanged, object: nil) }
        guard !value.isEmpty else { return }
        var item = query(key)
        item[kSecValueData as String] = Data(value.utf8)
        // 解锁过一次之后后台同步也能读取
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    /// 不触发已有凭据的换密通知。更新失败时保留原条目。
    @discardableResult
    static func setDeepSeekPlanAPIKey(_ value: String) -> Bool {
        setDeviceOnly(value, for: .deepSeekPlanAPIKey)
    }

    /// WorkBuddy 周工作台会话：允许首次解锁后后台/前台无缝读取，且仅限本机存储。
    @discardableResult
    static func setWorkBuddySession(_ value: String) -> Bool {
        setDeviceOnly(value, for: .workBuddyPlannerSession)
    }

    /// Never treat a locked item as empty. If any write fails, attempt to restore the changed
    /// members of the pair and always report failure to the editor.
    private static func replaceCredentialGroup(_ entries: [(Key, String)]) -> Bool {
        var pending: [(key: Key, old: String, new: String)] = []
        for (key, input) in entries {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            var q = query(key)
            q[kSecAttrSynchronizable as String] = false
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(q as CFDictionary, &result)
            let prior: String
            if status == errSecItemNotFound {
                prior = ""
            } else if status == errSecSuccess, let data = result as? Data, let text = String(data: data, encoding: .utf8) {
                prior = text
            } else { return false }
            if value != prior { pending.append((key, prior, value)) }
        }
        for (index, entry) in pending.enumerated() {
            guard setDeviceOnly(entry.new, for: entry.key) else {
                for saved in pending.prefix(index).reversed() { _ = setDeviceOnly(saved.old, for: saved.key) }
                return false
            }
        }
        return true
    }

    static func removeKlingPairOnly() -> Bool {
        replaceCredentialGroup([(.klingAccessKey, ""), (.klingSecretKey, "")])
    }

    static func saveKlingPairOnly(access: String, secret: String) -> Bool {
        let access = access.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty, !secret.isEmpty else { return false }
        return replaceCredentialGroup([(.klingAccessKey, access), (.klingSecretKey, secret)])
    }

    static func saveKlingCredentials(apiKey: String, access: String, secret: String) -> Bool {
        guard access.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ==
              secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return replaceCredentialGroup([(.klingAPIKey, apiKey), (.klingAccessKey, access), (.klingSecretKey, secret)])
    }

    static func saveDouyinCredentials(openID: String, token: String) -> Bool {
        guard openID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ==
              token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return replaceCredentialGroup([(.douyinOpenID, openID), (.douyinAccessToken, token)])
    }

    private static func setDeviceOnly(_ value: String, for key: Key) -> Bool {
        var q = query(key)
        q[kSecAttrSynchronizable as String] = false
        if value.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let accessibility: CFString = (key == .workBuddyPlannerSession)
            ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: accessibility,
        ]
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        q.merge(attributes) { _, new in new }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: Key) -> String? {
        guard key != .dutyHoursDeviceOwner else { return nil }
        var q = query(key)
        if isDeviceOnly(key) { q[kSecAttrSynchronizable as String] = false }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func connectorToken(for connectorID: String) -> String? {
        let account = "wumind.connector.\(connectorID)"
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (str?.isEmpty == false) ? str : nil
    }

    @discardableResult
    static func setConnectorToken(_ value: String, for connectorID: String) -> Bool {
        let account = "wumind.connector.\(connectorID)"
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(clean.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        q.merge(attributes) { _, new in new }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
