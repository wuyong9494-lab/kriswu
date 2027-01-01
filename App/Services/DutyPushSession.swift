#if DEBUG || DUTY_CLOUD_TESTING
import SwiftUI
import Combine
import UserNotifications
import CryptoKit

private final class DutyPushNetwork: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    static func send(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: DutyPushNetwork(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, raw) = try await session.bytes(for: request)
        guard let response = raw as? HTTPURLResponse, response.url == request.url else { throw DutyPush.Problem.invalid }
        if response.statusCode == 401 || response.statusCode == 403 { throw DutyPush.Problem.forbidden }
        if request.httpMethod == "DELETE", response.statusCode == 204 { return Data() }
        guard request.httpMethod == "POST", response.statusCode == 200, response.mimeType == "application/json",
              response.expectedContentLength <= 1024 else { throw DutyPush.Problem.invalid }
        var data = Data()
        for try await byte in stream {
            guard data.count < 1024 else { throw DutyPush.Problem.invalid }
            data.append(byte)
        }
        return data
    }
}

@MainActor
final class DutyPushSession: ObservableObject {
    static let shared = DutyPushSession()
    @Published private(set) var busy = false
    @Published private(set) var status = "未接入测试告警源"
    @Published private(set) var expiry: Date?
    private struct Saved: Codable {
        let grantDigest: String
        let lease: DutyPush.Lease
        let tokenDigest: String
    }
    private var saved: Saved?
    private var revocationPending = false
    private var waiting: CheckedContinuation<Data?, Never>?
    private var updates = Set<AnyCancellable>()
    private var timeout: Task<Void, Never>?

    private static func digest(_ bytes: Data) -> String {
        Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    private func identity(_ store: AppStore) -> String? {
        guard let grant = DutyMonitorSession.grant(store) else { return nil }
        return Self.digest(Data("\(grant.administrator)/\(grant.member)/\(grant.epoch)".utf8))
    }

    private func observe(_ store: AppStore) {
        guard updates.isEmpty, let dept = store.department.approvedWorkspace else { return }
        for publisher in [dept.objectWillChange, store.department.objectWillChange, AppAccountManager.shared.objectWillChange, store.objectWillChange] {
            publisher.sink { [weak self, weak store] _ in
                Task { @MainActor in
                    if let self, let store, self.saved != nil, !self.busy {
                        self.verify(store)
                    }
                }
            }.store(in: &updates)
        }
    }

    func verify(_ store: AppStore) {
        guard !busy, UIApplication.shared.isProtectedDataAvailable, !AppStore.isDemo else { return }
        if saved == nil, let value = Keychain.get(.dutyTestPushLease) {
            saved = try? JSONDecoder().decode(Saved.self, from: Data(value.utf8))
        }
        guard let saved else { return }
        guard saved.lease.active(at: Date()) else {
            clear()
            status = "测试订阅已到期，请重新授权"
            return
        }
        guard !revocationPending else { return }
        guard identity(store) == saved.grantDigest else { stop(); return }
        observe(store)
        expiry = Date(timeIntervalSince1970: Double(saved.lease.expires))
        status = "测试服务已登记，送达情况以实收为准"
    }

    func registered(_ token: Data?) {
        if let resume = waiting {
            waiting = nil
            timeout?.cancel()
            timeout = nil
            resume.resume(returning: token)
        } else if let saved, let token, Self.digest(token) != saved.tokenDigest, !busy {
            stop()
        }
    }

    private func requestToken() async -> Data? {
        await withCheckedContinuation { continuation in
            waiting = continuation
            timeout = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
                self?.registered(nil)
            }
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func start(_ store: AppStore, endpoint: String, bearer: String) async {
        guard !busy, saved == nil, let owner = identity(store) else { return }
        let address = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let req = try? DutyMonitorAccess.request(endpoint: address, bearer: bearer),
              req.url?.path == "/v1/subscriptions" else {
            status = "请核对专用 HTTPS 订阅地址及凭证"
            return
        }
        busy = true
        defer { busy = false }
        guard await NotificationService.requestAuthorization() else {
            status = "请在系统设置中允许通知"
            return
        }
        status = "正在注册 Apple 远程通知"
        guard let token = await requestToken() else {
            status = "Apple 未返回设备令牌，请核对测试签名的推送权限和网络"
            return
        }
        guard identity(store) == owner, !Task.isCancelled, UIApplication.shared.applicationState == .active else {
            status = "账号或应用状态已变化，订阅已取消"
            return
        }
        do {
            let request = try DutyPush.make(endpoint: address, bearer: bearer, token: token)
            let data = try await DutyPushNetwork.send(request)
            let lease = try DutyPush.decode(data, endpoint: address, now: Date())
            let record = Saved(grantDigest: owner, lease: lease, tokenDigest: Self.digest(token))
            let text = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
            Keychain.set(text, for: .dutyTestPushLease)
            guard identity(store) == owner, Keychain.get(.dutyTestPushLease) == text,
                  !Task.isCancelled, UIApplication.shared.applicationState == .active else {
                saved = record
                await revoke(record)
                return
            }
            saved = record
            observe(store)
            expiry = Date(timeIntervalSince1970: Double(lease.expires))
            status = "测试服务已登记，送达情况以实收为准"
        } catch DutyPush.Problem.forbidden {
            status = "凭证无效或权限不足，请重新获取测试订阅凭证"
        } catch {
            status = "未能确认登记，请核对专用接口。未确认的登记最长一小时到期"
        }
    }

    func stop() {
        guard !busy, let saved else { return }
        busy = true
        Task {
            await revoke(saved)
            busy = false
        }
    }

    private func revoke(_ record: Saved) async {
        revocationPending = true
        expiry = nil
        status = "正在撤销测试订阅"
        do {
            let req = try DutyPush.make(endpoint: record.lease.endpoint, bearer: record.lease.cancellation, token: nil, revoke: true)
            _ = try await DutyPushNetwork.send(req)
            clear()
            status = "已撤销测试订阅"
        } catch {
            status = "服务端未确认撤销，可重试。测试通知可能持续到订阅到期"
            expiry = Date(timeIntervalSince1970: Double(record.lease.expires))
        }
    }

    private func clear() {
        Keychain.set("", for: .dutyTestPushLease)
        saved = nil
        revocationPending = false
        expiry = nil
        updates.removeAll()
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.filter { $0.request.content.userInfo["kind"] as? String == DutyPush.kind }.map { $0.request.identifier }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
}
#endif
