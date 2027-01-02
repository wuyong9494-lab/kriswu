import SwiftUI

@MainActor
struct DutyCloudCoverPanel: View {
    let point: DutyGlobe.Point
    var selection: Date? = nil
    var windows: [DutyGlobeAccess.Window] = []
    var imaging = false
    var region: DutyImagingRegion? = nil
    var swath: DutyImagingSwath? = nil
    var connectTimeline: ((DutyCloudCover.Snapshot?) -> Void)? = nil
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
                    CloudPointContent(query: query, selection: selection, windows: windows, imaging: imaging,
                                      region: region, swath: swath,connectTimeline:connectTimeline).id(query)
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
    let selection: Date?
    let windows: [DutyGlobeAccess.Window]
    let imaging: Bool
    let region: DutyImagingRegion?
    let swath: DutyImagingSwath?
    let connectTimeline: ((DutyCloudCover.Snapshot?) -> Void)?
    @State private var order = 0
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
            if region != nil || swath != nil {
                Section {
                    NavigationLink {
                        DutyWeatherGridView(region: region, swath: swath, date: selection ?? now)
                    } label: { Label("区域与条带气象", systemImage: "cloud.sun") }
                }
            }
            Section {
                LabeledContent("查询纬度", value: query.latitude + "°")
                LabeledContent("查询经度", value: query.longitude + "°")
                Text("当前与未来云量来自天气模型。未来按最接近的整点匹配，最多相差 30 分钟。分辨率随地区变化，云量不参与可见性判定。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if consent {
                if let snapshot {
                    forecasts(snapshot)
                    readings(snapshot)
                    if let connectTimeline {
                        Button("用于本次窗口时间轴") { connectTimeline(snapshot) }
                            .disabled(snapshot.age(at:now) != .fresh || AppAccountManager.shared.isExternalRestricted)
                            .accessibilityIdentifier("duty.cloud.linkTimeline")
                    }
                }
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
                    Button("停止查询并清除结果", role: .destructive) { connectTimeline?(nil); stop() }
                } footer: {
                    Text("前台显示本页时每 15 分钟刷新一次，两次请求至少间隔 1 分钟。关闭后停止查询。")
                }
            } else {
                Section("本次联网授权") {
                    Text("仅向 Open-Meteo 发送上方四舍五入至 0.1° 的经纬度，纬度每格约 11 千米。服务方可见网络 IP。不会申请定位或发送站名、账号、星历与计划。请勿查询敏感坐标。")
                    Text("一次请求包含当前和 8 个自然日的逐小时预报，所有过境时刻只在本机匹配。仅本页在前台时每 15 分钟刷新。关闭页面即停止，再次打开需重新同意。")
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

    private func forecastLine(_ instant: Date, _ value: DutyCloudCover.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let data = value.forecast(at: instant, now: now) {
                LabeledContent("预报整点 " + data.time.formatted(date: .abbreviated, time: .shortened),
                               value: data.total.map { "\($0)%" } ?? "未知")
                Text("低 \(pct(data.low))　中 \(pct(data.mid))　高 \(pct(data.high))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(instant < now ? "已过时刻，不用当前值回填" : "该时刻没有有效预报")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func pct(_ n: Int?) -> String { n.map { "\($0)%" } ?? "未知" }

    @ViewBuilder private func forecasts(_ value: DutyCloudCover.Snapshot) -> some View {
        if let selection {
            Section("轨道所选时刻") {
                Text(selection, format: .dateTime.year().month().day().hour().minute().second())
                forecastLine(selection, value)
            }
        }
        if !windows.isEmpty {
            Section {
                Picker("排序", selection: $order) {
                    Text("时间").tag(0)
                    Text("仰角高").tag(1)
                    Text("云量低").tag(2)
                }.pickerStyle(.segmented)
                ForEach(ordered(value)) { w in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(w.track).font(.headline)
                        Text((imaging ? "成像候选 " : "最高点 ") + w.peak.formatted(date: .abbreviated, time: .standard))
                        Text(String(format: "仰角 %.1f° · 可见 %.0f 秒", w.elevation, w.end.timeIntervalSince(w.start)))
                            .font(.footnote).foregroundStyle(.secondary)
                        forecastLine(w.peak, value)
                    }.padding(.vertical, 4)
                }
            } header: { Text(imaging ? "同点成像 · 按候选时刻匹配" : "同点过境 · 按最高点时刻匹配") }
              footer: { Text("仅比较几何窗口。云量未知的窗口排在已知云量之后。") }
        }
        Section("预报来源") {
            LabeledContent("获取于", value: value.received.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("模型网格中心", value: value.grid.orbitLabel)
            Text(value.forecasts.isEmpty ? "未取得有效逐时预报。" : "服务未提供本次模式起报时刻及确切网格分辨率。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func ordered(_ value: DutyCloudCover.Snapshot) -> [DutyGlobeAccess.Window] {
        windows.sorted {
            if order == 1, $0.elevation != $1.elevation { return $0.elevation > $1.elevation }
            if order == 2 {
                let a = value.forecast(at: $0.peak, now: now)?.total ?? 101
                let b = value.forecast(at: $1.peak, now: now)?.total ?? 101
                if a != b { return a < b }
            }
            return $0.peak < $1.peak
        }
    }

    @ViewBuilder private func readings(_ value: DutyCloudCover.Snapshot) -> some View {
        Section("当前模型云量") {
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
