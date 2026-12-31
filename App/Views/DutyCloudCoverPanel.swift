import SwiftUI

@MainActor
struct DutyCloudCoverPanel: View {
    let point: DutyGlobe.Point
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var account = AppAccountManager.shared

    var body: some View {
        NavigationStack {
            Group {
                #if DEBUG || DUTY_CLOUD_TESTING
                if AppStore.isDemo || account.isExternalRestricted {
                    Label("当前账号无法联网查询云量", systemImage: "lock")
                } else if let query = DutyCloudCover.Query(point) {
                    // A different rounded location requires its own consent.
                    CloudPointContent(query: query).id(query)
                } else {
                    Label("请先选择有效的地面坐标", systemImage: "mappin.slash")
                }
                #else
                Text("点位云量仅供非商业测试，正式使用需另行获取服务授权。")
                #endif
            }
            .navigationTitle("点位云量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        .privacySensitive()
        .overlay { if phase != .active { DS.Palette.background.ignoresSafeArea() } }
    }
}

#if DEBUG || DUTY_CLOUD_TESTING
// Free Open-Meteo access is limited to eligible non-commercial testing.
// Commercial and operational deployments require a separately licensed service.
@MainActor
private struct CloudPointContent: View {
    let query: DutyCloudCover.Query
    @Environment(\.scenePhase) private var phase
    @State private var consent = false
    @State private var revision = 0
    @State private var loading = false
    @State private var snapshot: DutyCloudCover.Snapshot?
    @State private var issue: DutyCloudCover.Issue?
    @State private var now = Date()
    @State private var nextUpdate = Date.distantPast
    @State private var available = Date.distantPast
    private static var quota = DutyCloudCover.Quota()

    var body: some View {
        List {
            Section {
                LabeledContent("查询纬度", value: query.latitude + "°")
                LabeledContent("查询经度", value: query.longitude + "°")
                Text("显示当前时刻附近的天气模型估算，与轨道推演时间无关。全球网格分辨率随区域变化，无法代表现场实测或实时卫星观测。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if consent {
                if let snapshot { readings(snapshot) }
                Section {
                    if let issue {
                        Label(issue.localizedDescription, systemImage: "exclamationmark.triangle")
                        if let snapshot, snapshot.age(at: now) != .expired {
                            Text("上方保留本次打开期间的上次结果。").font(.footnote)
                        }
                    }
                    if loading {
                        ProgressView("正在查询云量")
                    } else if now < available {
                        Text("可再次查询的时间为 \(available.formatted(date: .omitted, time: .standard))")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button {
                            nextUpdate = .distantPast
                            revision += 1
                        } label: {
                            Label("立即刷新", systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("duty.cloud.refresh")
                    }
                    Button("停止查询并清除结果", role: .destructive) { stop() }
                } footer: {
                    Text("前台显示本页时每 15 分钟刷新一次，两次请求至少间隔 1 分钟。关闭后停止查询。")
                }
            } else {
                Section("本次联网授权") {
                    Text("仅向 Open-Meteo 发送上方四舍五入至 0.1° 的经纬度，纬度每格约 11 千米。服务方可见网络 IP。不会申请定位或发送站名、账号、星历与计划。请勿查询敏感坐标。")
                    Text("同意后仅在本页前台显示时每 15 分钟查询一次。关闭页面即停止，再次打开需重新同意。")
                    Text("免费接口仅限符合条款的非商业测试。商用或业务部署须另行取得服务许可。")
                    Button("确认非商业测试并同意查询") { consent = true }
                        .accessibilityIdentifier("duty.cloud.consent")
                }
            }
            Section("数据来源") {
                Text("天气数据由 [Open-Meteo](https://open-meteo.com/) 提供，按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 使用，已取整并译为中文。")
                Text("[查看免费接口使用条款](https://open-meteo.com/en/terms)")
            }
            .font(.footnote)
        }
        .appList()
        .task(id: phase == .active && consent ? revision : nil) { await refreshWhileVisible() }
        .onDisappear { stop() }
    }

    @ViewBuilder private func readings(_ value: DutyCloudCover.Snapshot) -> some View {
        Section("模型云量") {
            if value.age(at: now) == .expired {
                Text("数据已失效，请重新查询。")
            } else {
                if value.age(at: now) == .stale {
                    Label("已超过 30 分钟，数据可能过时", systemImage: "clock.badge.exclamationmark")
                }
                LabeledContent("总云量", value: "\(value.total)%").font(.title2.bold())
                layer("低云", value.low)
                layer("中云", value.mid)
                layer("高云", value.high)
                Text("各层云可重叠，分层百分比不能直接相加。缺测不代表无云。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent("模型时刻（本地）", value: value.time.formatted(date: .abbreviated, time: .shortened))
            Text("模型时间步长 \(value.intervalMinutes) 分钟 · \(value.time.formatted(.relative(presentation: .numeric)))")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func layer(_ label: String, _ percent: Int?) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(label, value: percent.map { "\($0)%" } ?? "缺测")
            if let percent {
                ProgressView(value: Double(percent), total: 100).accessibilityHidden(true)
            }
        }
    }

    private func stop() {
        consent = false
        snapshot = nil
        issue = nil
        loading = false
        nextUpdate = .distantPast
    }

    private func refreshWhileVisible() async {
        guard consent, phase == .active else { loading = false; return }
        while !Task.isCancelled, consent, phase == .active,
              !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted {
            now = Date()
            available = Self.quota.available
            let delay = max(nextUpdate, available).timeIntervalSince(now)
            if delay > 0 {
                try? await Task.sleep(for: .seconds(min(30, delay)))
                continue
            }
            guard Self.quota.reserve(at: now) else { continue }
            nextUpdate = now.addingTimeInterval(DutyCloudCover.refresh)
            loading = true
            issue = nil
            do {
                let value = try await CloudRequest.fetch(query)
                guard !Task.isCancelled, consent else { return }
                snapshot = value
            } catch {
                guard !Task.isCancelled, consent else { return }
                issue = error as? DutyCloudCover.Issue ?? .offline
                if issue == .limited { Self.quota.throttle(at: Date()) }
            }
            loading = false
        }
    }
}

private final class CloudRequest: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func fetch(_ query: DutyCloudCover.Query) async throws -> DutyCloudCover.Snapshot {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: CloudRequest(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: query.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DutyCloudCover/1.0", forHTTPHeaderField: "User-Agent")
        let (stream, raw) = try await session.bytes(for: request)
        guard let http = raw as? HTTPURLResponse, http.url == query.url else { throw DutyCloudCover.Issue.offline }
        if http.statusCode == 429 { throw DutyCloudCover.Issue.limited }
        guard http.statusCode == 200, http.expectedContentLength <= DutyCloudCover.byteLimit else {
            throw DutyCloudCover.Issue.offline
        }
        var data = Data()
        for try await byte in stream {
            guard data.count < DutyCloudCover.byteLimit else { throw DutyCloudCover.Issue.invalid }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try DutyCloudCover.parse(data, for: query, now: Date())
    }
}
#endif
