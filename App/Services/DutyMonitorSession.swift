import AVFoundation
import Foundation
import Combine
import SwiftUI
import UIKit

/// A separate connection for an explicitly approved monitoring endpoint.
/// Never share website sessions, server keys, department cookies or log bodies.
private final class MonitorNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum MonitorTransport {
    static func fetch(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 18
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: MonitorNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw DutyMonitorAccess.Failure.response }
        try DutyMonitorAccess.validate(status: http.statusCode, type: http.mimeType, length: http.expectedContentLength)
        var data = Data()
        for try await byte in bytes {
            guard data.count < DutyMonitor.maximumBytes else { throw DutyMonitorAccess.Failure.response }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}

@MainActor
final class DutyMonitorSession: ObservableObject {
    static let shared = DutyMonitorSession()
    @Published private(set) var running = false
    @Published private(set) var message = "未接入"
    @Published private(set) var lastUpdate: Date?
    @Published private(set) var recent: [DutyMonitor.Event] = []
    @Published private(set) var spoken = false
    @Published private(set) var failed = false
    @Published private(set) var operations: DutyOperations.Snapshot?
    private weak var workspace: WeeklyPlannerWorkspace?
    private var identityObservers: Set<AnyCancellable> = []
    private var job: Task<Void, Never>?
    private var owner: DutyMonitorAccess.Grant?
    private var generation = UUID()
    private var speaker: AVSpeechSynthesizer?
    private var ledger = DutyMonitor.Ledger()

    private init() {}

    static func grant(_ store: AppStore) -> DutyMonitorAccess.Grant? {
        guard let workspace = store.department.approvedWorkspace else { return nil }
        return DutyMonitorAccess.Grant(administrator: store.dutyAdminLoginID,
            approvedMember: workspace.weeklyPlannerMe?.userID, epoch: workspace.weeklyPlannerSessionEpoch,
            internalAccount: !AppAccountManager.shared.isExternalRestricted, demo: AppStore.isDemo, adminRole: store.role == .admin)
    }

    func stop(_ reason: String = "已断开，继续接收需重新授权", error: Bool = false) {
        generation = UUID()
        job?.cancel()
        job = nil
        owner = nil
        identityObservers.removeAll()
        workspace = nil
        operations = nil
        running = false
        failed = error
        message = reason
        lastUpdate = nil
        recent = []
        ledger = DutyMonitor.Ledger()
        setSpeech(false)
        if error { ToastCenter.shared.show("监控连接已停止，请回到提醒设置核对。", style: .warning) }
    }

    func active(for store: AppStore) -> Bool {
        guard running, let owner, let workspace, store.department.approvedWorkspace === workspace,
              UIApplication.shared.applicationState == .active else { return false }
        return owner == Self.grant(store)
    }

    func checkIdentity(_ store: AppStore) {
        if running && !active(for: store) { stop("账号或授权已变更，已断开") }
    }

    func setSpeech(_ value: Bool) {
        if !value {
            speaker?.stopSpeaking(at: .immediate)
            speaker = nil
        }
        spoken = running && value
    }

    func connect(store: AppStore, endpoint: String, bearer: String, confirmed: Bool, voice: Bool, shiftFeed: Bool = false) {
        guard !running, confirmed, let grant = Self.grant(store), let dept = store.department.approvedWorkspace,
              UIApplication.shared.applicationState == .active else { return }
        let request: URLRequest
        do {
            request = try DutyMonitorAccess.request(endpoint: endpoint, bearer: bearer)
        } catch DutyMonitorAccess.Failure.token {
            message = "请输入本次监控专用的短期访问凭证。"
            return
        } catch {
            message = "请核对 HTTPS 接口地址，不能包含账号、查询参数或片段。"
            return
        }
        owner = grant
        workspace = dept
        for publisher in [dept.objectWillChange, store.department.objectWillChange, AppAccountManager.shared.objectWillChange] {
            publisher.sink { [weak self, weak store] _ in
                Task { @MainActor in
                    if let store { self?.checkIdentity(store) }
                }
            }.store(in: &identityObservers)
        }
        message = "正在验证监控接口"
        running = true
        failed = false
        setSpeech(voice)
        let id = UUID()
        generation = id
        job = Task { [weak self, weak store] in
            guard let self, let store else { return }
            await self.receive(request, store: store, grant: grant, id: id, shiftFeed: shiftFeed)
        }
    }

    private func valid(_ id: UUID, grant: DutyMonitorAccess.Grant, store: AppStore) -> Bool {
        guard generation == id, !Task.isCancelled, running else { return false }
        guard active(for: store), owner == grant else {
            stop("当前授权或前台状态已变化，已停止接收")
            return false
        }
        return true
    }

    private func receive(_ request: URLRequest, store: AppStore, grant: DutyMonitorAccess.Grant, id: UUID, shiftFeed: Bool) async {
        let start = ProcessInfo.processInfo.systemUptime
        var retries = 0
        while valid(id, grant: grant, store: store) {
            guard ProcessInfo.processInfo.systemUptime - start < 3600 else {
                stop("本次连接已满一小时，请重新授权", error: true)
                return
            }
            do {
                let bytes = try await MonitorTransport.fetch(request)
                guard valid(id, grant: grant, store: store) else { return }
                guard ProcessInfo.processInfo.systemUptime - start < 3600 else {
                    stop("本次连接已满一小时，请重新授权", error: true)
                    return
                }
                let summary: String?
                let now = Date()
                if shiftFeed {
                    let packet = try DutyOperations.parse(bytes, now: now, previous: operations)
                    if packet.shiftID != operations?.shiftID { ledger = DutyMonitor.Ledger() }
                    summary = try packet.announcements(now: now, ledger: &ledger)
                    operations = packet
                    lastUpdate = packet.generatedAt
                } else {
                    let packet = try DutyMonitor.parse(bytes, now: now)
                    let alerts = try DutyMonitor.consume(packet, ledger: &ledger, now: now)
                    lastUpdate = packet.generatedAt
                    summary = DutyMonitorAccess.announcement(alerts)
                    if summary != nil { recent = Array((alerts + recent).prefix(32)) }
                }
                failed = false
                retries = 0
                message = shiftFeed ? "本班快照已连接 · 请返回今天查看" : "正在接收 · 前台每分钟读取"
                if let summary {
                    ToastCenter.shared.show(summary, style: .warning, seconds: 6)
                    if spoken {
                        let output = speaker ?? AVSpeechSynthesizer()
                        speaker = output
                        output.stopSpeaking(at: .immediate)
                        let line = AVSpeechUtterance(string: summary)
                        line.voice = VoiceSound.currentVoice
                        line.rate = VoiceSound.rate
                        output.speak(line)
                    }
                }
            } catch {
                guard valid(id, grant: grant, store: store) else { return }
                switch error {
                case DutyMonitorAccess.Failure.forbidden:
                    stop("授权失效或权限不足，请向平台申请新的只读凭证。", error: true)
                    return
                case DutyMonitorAccess.Failure.limited:
                    stop("平台限制访问频率，请稍后重新连接。", error: true)
                    return
                case DutyMonitor.Failure.replay, DutyMonitor.Failure.stale:
                    guard shiftFeed else {
                        stop("监控事件已过期，请核对设备时间后重连。", error: true)
                        return
                    }
                    failed = true
                    message = "本班快照过期或顺序异常，暂时仅显示上次记录。"
                case is URLError, DutyMonitorAccess.Failure.unavailable:
                    retries += 1
                    guard retries <= 2 else {
                        stop("无法访问监控平台。请核对网络、服务及证书后重连。", error: true)
                        return
                    }
                    failed = true
                    message = "本次读取失败，\(retries) 分钟后重试。请直接核对监控平台。"
                default:
                    stop("数据格式、时间或来源不符合接口约定。请联系平台管理员。", error: true)
                    return
                }
            }
            let remaining = max(0, 3600 - (ProcessInfo.processInfo.systemUptime - start))
            let interval = min(remaining, Double(max(1, retries)) * 60)
            do { try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000)) }
            catch { return }
        }
    }
}
