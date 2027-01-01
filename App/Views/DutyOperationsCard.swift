import SwiftUI

private typealias MonitorSnapshot = DutyOperations.Snapshot
private typealias MonitorChannel = DutyOperations.Channel
private typealias MonitorBoard = DutyOperations.Dashboard

@MainActor
private extension DutyMonitorSession {
    func board(_ store: AppStore, visible: Bool) -> MonitorBoard {
        MonitorBoard(running: running, authorized: visible && active(for: store),
                     failed: failed, received: lastUpdate != nil, packet: operations)
    }
}

/// The five destinations are permanent. Only an active, authorized v2 session
/// can replace the entire offline preview. Opening a preview never connects.
struct DutyOperationsCard: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var link = DutyMonitorSession.shared

    var body: some View {
        let board = link.board(store, visible: phase == .active && account.approvedWorkspace != nil)
        TimelineView(.everyMinute) { _ in
            OperationsHome(board: board, now: Date())
        }
        .privacySensitive()
    }
}

private extension DutyOperations.Channel {
    var icon: String {
        switch self {
        case .telemetry: return "waveform.path.ecg"
        case .uplinks: return "arrow.up.to.line"
        case .production: return "square.stack.3d.up"
        case .returns: return "clock.arrow.circlepath"
        case .devices: return "server.rack"
        }
    }

    var tint: Color {
        switch self {
        case .telemetry: return DS.Palette.info
        case .uplinks: return Color(light: 0x285BBB, dark: 0x8CC4FF)
        case .production: return Color(light: 0x6852B2, dark: 0xC7B4FF)
        case .returns: return DS.Palette.warning
        case .devices: return Color(light: 0x00746E, dark: 0x71DACC)
        }
    }

    var unit: String {
        switch self {
        case .telemetry: return "条未恢复"
        case .uplinks: return "次失败"
        case .production: return "项异常"
        case .returns: return "圈超时未齐"
        case .devices: return "台未恢复"
        }
    }
}

private struct MonitorTarget: Identifiable {
    let id = UUID()
    let shift: String
    var pass: String?
    var filter: MonitorChannel?
}

private struct OperationsHome: View {
    let board: MonitorBoard
    let now: Date
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var horizontal
    @State private var target: MonitorTarget?
    @State private var setup = false
    @State private var channel: MonitorChannel?
    @State private var pending = true

    private var status: String {
        switch board {
        case .preview: return "未接入"
        case .unavailable: return "连接中断"
        case .eventsOnly: return "仅事件提醒"
        case .connecting: return "连接中"
        case let .active(packet, offline):
            if offline || now >= packet.endsAt || now < packet.startsAt { return "等待更新" }
            if packet.channels.contains(where: { !packet.current($0, now: now) }) { return "部分待核对" }
            return packet.channels.count == MonitorChannel.allCases.count ? "已接入" : "部分接入"
        }
    }

    private var filter: MonitorChannel? {
        guard let channel, board.packet?.channels.contains(channel) == true else { return nil }
        return channel
    }

    @ViewBuilder private var tiles: some View {
        if size >= .xxLarge {
            ForEach(MonitorChannel.allCases, id: \.self) { tile($0) }
        } else if horizontal == .regular && size <= .large {
            VStack(spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.xs) { tile(.telemetry); tile(.production); tile(.uplinks) }
                HStack(spacing: DS.Space.xs) { tile(.returns); tile(.devices) }
            }
        } else {
            Grid(horizontalSpacing: DS.Space.xs, verticalSpacing: DS.Space.xs) {
                GridRow { tile(.telemetry); tile(.production) }
                GridRow { tile(.uplinks); tile(.returns) }
                GridRow { tile(.devices, expanded: true).gridCellColumns(2) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            header
            tiles
            if case let .active(packet, offline) = board {
                liveRows(packet, offline: offline)
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.top, DS.Space.xxs)
        .padding(.bottom, DS.Space.s)
        .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(DS.Palette.rim, lineWidth: 0.5).allowsHitTesting(false))
        .onChange(of: board.packet?.shiftID) { _ in
            channel = nil
            pending = true
            target = nil
        }
        .sheet(item: $target) { OperationsSheet(initial: $0) }
        .sheet(isPresented: $setup) {
            NavigationStack {
                DutyMonitorView(homeFeed: true)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { setup = false }
                        }
                    }
            }
        }
    }

    private var header: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        return layout {
            Text("运行监控").font(.headline).foregroundStyle(DS.Palette.textPrimary)
            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(board.offline ? DS.Palette.warning : DS.Palette.textSecondary)
                .padding(.vertical, 4).padding(.horizontal, 8)
                .background(DS.Palette.surfaceSunken, in: Capsule())
                .accessibilityIdentifier("today.monitor.status")
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            Button {
                setup = true
            } label: {
                HStack(spacing: DS.Space.xxs) {
                    Text("接入设置").font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .foregroundStyle(DS.Palette.accent)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.monitor.settings")
        }
        .padding(.horizontal, DS.Space.xxs)
    }

    private func caption(_ item: MonitorChannel) -> String {
        switch board {
        case .connecting: return "等待平台响应"
        case .unavailable: return "暂无可用数据"
        case .eventsOnly: return "快照未接入"
        case .preview, .active:
            guard board.packet?.stamp(item) != nil else { return "未接入" }
            guard let count = board.total(item, now: now) else { return "数据待核对" }
            let prefix = board.simulated ? "模拟 · " : ""
            return prefix + "\(count) " + item.unit
        }
    }

    private func choose(_ item: MonitorChannel) {
        guard let packet = board.packet else { setup = true; return }
        target = MonitorTarget(shift: packet.shiftID, filter: item)
    }

    private func tile(_ item: MonitorChannel, expanded: Bool = false) -> some View {
        let detail = caption(item)
        let count = board.total(item, now: now)
        let pendingChecks = item == .uplinks && count != nil ? board.packet?.unconfirmedUplinkCount ?? 0 : 0
        let warning = !board.simulated && ((count ?? 0) > 0 || pendingChecks > 0)
        let checks = pendingChecks > 0 ? "另有 \(pendingChecks) 次待核对" : ""
        let wide = horizontal == .regular && size <= .large
        let sharesUplinkRow = item == .uplinks || (wide ? item == .telemetry || item == .production : item == .returns)
        let extraLine = sharesUplinkRow && board.total(.uplinks, now: now) != nil
            && (board.packet?.unconfirmedUplinkCount ?? 0) > 0
        let height: CGFloat = expanded ? 48 : (extraLine ? 76 : 58)
        return Button { choose(item) } label: {
            HStack(alignment: .center, spacing: DS.Space.xs) {
                Image(systemName: item.icon)
                    .font(.title3.weight(.medium))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 23)
                    .foregroundStyle(item.tint)
                let stack = expanded ? AnyLayout(HStackLayout(spacing: DS.Space.xs))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                stack {
                    Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                    if expanded { Spacer(minLength: 0) }
                    VStack(alignment: expanded ? .trailing : .leading, spacing: 3) {
                        Text(detail).font(.caption.weight(.medium)).monospacedDigit()
                            .foregroundStyle(warning ? DS.Palette.warning : DS.Palette.textSecondary)
                        if !checks.isEmpty {
                            Text(checks).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if !board.simulated, let date = board.packet?.stamp(item) {
                            Text(date.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if expanded {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(item.tint.opacity(0.085), in: RoundedRectangle(cornerRadius: DS.Radius.m))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(item.name + "，" + status + "，" + detail + checks)
        .accessibilityHint(board.simulated ? "查看模拟数据" : (board.packet == nil ? "查看接入设置" : "核对这类记录"))
        .accessibilityIdentifier("today.monitor." + item.rawValue)
    }

    @ViewBuilder
    private func liveRows(_ packet: MonitorSnapshot, offline: Bool) -> some View {
        let visible = packet.orderedPasses(channel: filter, pending: pending)
        let stale = offline || now >= packet.endsAt || now < packet.startsAt
        HStack {
            Text((stale ? "上次记录 · 待更新  " : "本班快照  ") + packet.generatedAt.monitorTime)
                .font(.caption.monospacedDigit())
                .foregroundStyle(stale ? DS.Palette.warning : DS.Palette.textSecondary)
                .accessibilityIdentifier("today.monitor.snapshot")
            Spacer(minLength: 4)
            if packet.passes != nil {
                Picker("筛选圈次类别", selection: $channel) {
                    Text("全类别").tag(Optional<MonitorChannel>.none)
                    ForEach(packet.channels, id: \.self) { item in
                        Text(item.name).tag(Optional(item))
                    }
                }.pickerStyle(.menu)
            }
        }
        if let filter, !packet.unlinked(filter).isEmpty {
            Text("另有未关联或待核对记录，点「查看该类记录」查看。").font(.caption).foregroundStyle(.secondary)
        }
        if let feed = packet.passes {
            if stale || !feed.current(now) {
                Text("圈次清单待核对 · " + feed.asOf.monitorTime).font(.caption).foregroundStyle(DS.Palette.warning)
            }
            Picker("圈次范围", selection: $pending) {
                Text("待跟进").tag(true)
                Text(filter == nil ? "全部圈次" : "所有相关").tag(false)
            }.pickerStyle(.segmented)
            ForEach(visible.prefix(3)) { pass in
                Button {
                    target = MonitorTarget(shift: packet.shiftID, pass: pass.id)
                } label: {
                    MonitorPassLine(packet: packet, pass: pass, channel: filter)
                }.buttonStyle(.plain)
                Divider()
            }
            if visible.isEmpty {
                Text(pending ? "本次记录中没有匹配的待跟进圈次" : "本次清单没有匹配的圈次")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else {
            Text("平台未提供圈次清单，可查看已授权记录。").font(.subheadline).foregroundStyle(.secondary)
        }
        Button {
            target = MonitorTarget(shift: packet.shiftID, filter: filter)
        } label: {
            HStack {
                Text(filter == nil ? "查看全部记录" : "查看该类记录")
                Spacer()
                if packet.channels.contains(where: { !packet.unlinked($0).isEmpty }) {
                    Text("含未关联项").font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                Image(systemName: "chevron.right").font(.caption.bold())
            }.frame(minHeight: 44)
        }.buttonStyle(.plain).foregroundStyle(DS.Palette.accent)
    }
}

private extension Date {
    var monitorTime: String { formatted(.dateTime.month().day().hour().minute().second()) }
}

private struct MonitorPassLine: View {
    let packet: MonitorSnapshot
    let pass: DutyOperations.Pass
    let channel: MonitorChannel?

    private func status(_ item: MonitorChannel) -> String? {
        switch item {
        case .telemetry:
            let rows = packet.telemetry?.rows.filter { $0.passID == pass.id } ?? []
            guard !rows.isEmpty else { return nil }
            let open = rows.filter(\.requiresAttention)
            if open.isEmpty { return "遥测异常已恢复" }
            let urgent = open.contains { $0.level == .critical }
            return "遥测 \(open.count) 条未恢复" + (urgent ? "（含紧急）" : "")
        case .uplinks:
            let states = packet.uplinks?.rows.filter { $0.passID == pass.id }.map { $0.status.title } ?? []
            return states.isEmpty ? nil : "上注 " + Set(states).sorted().joined(separator: "、")
        case .production:
            let rows = packet.production?.rows.filter { $0.passIDs.contains(pass.id) } ?? []
            guard !rows.isEmpty else { return nil }
            let count = rows.filter(\.requiresAttention).count
            return count > 0 ? "生产异常 \(count) 项" : "生产异常已恢复"
        case .returns:
            let states = packet.returns?.rows.filter { $0.passID == pass.id }.map { $0.status.title } ?? []
            return states.isEmpty ? nil : "数传 " + Set(states).sorted().joined(separator: "、")
        case .devices:
            let devices = packet.devices?.rows.filter { $0.passIDs.contains(pass.id) } ?? []
            guard !devices.isEmpty else { return nil }
            let open = Set(devices.filter(\.requiresAttention).map(\.deviceID))
            return open.isEmpty ? "设备异常已恢复" : "设备异常 \(open.count) 台"
        }
    }

    var body: some View {
        let items = (channel.map { [$0] } ?? packet.channels).compactMap { status($0) }
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(pass.satellite) · \(pass.orbit) 圈").font(.headline)
                Text("\(pass.station) · \(pass.start.monitorTime)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(items.isEmpty ? "未返回关联状态" : items.joined(separator: "  /  ")).font(.subheadline)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct OperationsSheet: View {
    let shift: String
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var link = DutyMonitorSession.shared
    @State private var selected: String?
    @State private var focused: MonitorChannel?

    init(initial: MonitorTarget) {
        shift = initial.shift
        _focused = State(initialValue: initial.filter)
        _selected = State(initialValue: initial.filter == nil ? initial.pass : "")
    }

    var body: some View {
        let board = link.board(store, visible: phase == .active && account.approvedWorkspace != nil)
        NavigationStack {
            VStack(spacing: 0) {
                if phase == .active, let packet = board.packet, packet.shiftID == shift {
                    if board.simulated {
                        HStack {
                            Text("模拟数据")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityIdentifier("today.monitor.demo")
                            Spacer()
                            Text("仅供预览 · 不会播报").font(.footnote)
                        }
                        .foregroundStyle(DS.Palette.textSecondary)
                        .padding(.horizontal).padding(.vertical, 10)
                        .background(DS.Palette.cardElevated)
                    }
                    GeometryReader { geo in
                        let wide = geo.size.width >= 710 && !type.isAccessibilitySize
                        TimelineView(.everyMinute) { _ in
                            let now = board.asOf(Date())
                            HStack(spacing: 0) {
                                if wide || selected == nil {
                                    index(packet, now: now, offline: board.offline)
                                        .frame(width: wide ? 285 : nil)
                                }
                                if wide { Divider() }
                                if wide || selected != nil {
                                    if let id = selected, !id.isEmpty, packet.passes?.rows.contains(where: { $0.id == id }) != true {
                                        Text("当前快照未包含该圈次，请返回清单。").padding()
                                    } else {
                                        ScrollView {
                                            OperationsRecords(packet: packet, passID: selected,
                                                              focused: showingPass ? nil : focused,
                                                              now: now, offline: board.offline) { id in
                                                selected = id
                                            }.padding()
                                        }
                                        .scrollDismissesKeyboard(.immediately)
                                        .id(selected)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text("授权或班次已变化，请返回今天页。").font(.callout).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("本班运行记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if showingPass && focused != nil {
                        Button("返回分类") { selected = "" }
                            .accessibilityIdentifier("today.monitor.backToCategory")
                    } else if selected != nil {
                        Button("圈次") { focused = nil; selected = nil }
                            .accessibilityIdentifier("today.monitor.passes")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("today.monitor.close")
                }
            }
        }
        .privacySensitive()
    }

    private var showingPass: Bool { !(selected ?? "").isEmpty }

    private func index(_ packet: MonitorSnapshot, now: Date, offline: Bool) -> some View {
        List {
            if offline || packet.channels.contains(where: { !packet.current($0, now: now) }) {
                Label("部分数据待核对", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(DS.Palette.warning)
            }
            Button("全部记录与未关联项") { focused = nil; selected = "" }
            if let feed = packet.passes {
                Section {
                    ForEach(packet.orderedPasses(channel: nil, pending: false)) { pass in
                        Button { focused = nil; selected = pass.id } label: {
                            MonitorPassLine(packet: packet, pass: pass, channel: nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(packet.version == 0 ? "today.monitor.pass." + pass.id : "today.monitor.pass")
                    }
                } header: {
                    Text((feed.current(now) && !offline ? "圈次清单 · " : "清单待核对 · ") + feed.asOf.monitorTime)
                }
            }
        }.listStyle(.plain)
    }
}

private extension DutyOperations.Uplink.Status {
    var title: String {
        switch self {
        case .notRequired: return "无需上注"
        case .pending: return "待上注"
        case .running: return "上注中"
        case .sent: return "已发送待确认"
        case .confirmed: return "确认成功"
        case .failed: return "失败"
        case .unknown: return "未知"
        }
    }
}

private extension DutyOperations.Receipt.Status {
    var title: String {
        switch self {
        case .pending: return "等待回传"
        case .partial: return "部分回传"
        case .overdue: return "超时未回"
        case .overduePartial: return "超时未回齐"
        case .complete: return "已回齐"
        case .late: return "超时已回齐"
        case .unknown: return "未知"
        }
    }
}

private struct OperationsRecords: View {
    let packet: MonitorSnapshot
    let passID: String?
    let focused: MonitorChannel?
    let now: Date
    let offline: Bool
    let openPass: (String) -> Void

    private enum RecordFilter: String, CaseIterable {
        case all = "全部状态"
        case pending = "待跟进"
        case resolved = "已恢复或已确认"
        case unlinked = "未关联或关联待核对"
    }
    @State private var scope = RecordFilter.all
    @State private var keyword = ""
    @FocusState private var searching: Bool

    private func records(_ channel: MonitorChannel, index: [String: DutyOperations.Pass]) -> [any DutyOperations.Row] {
        let list = scope == .unlinked ? packet.unlinked(channel) : packet.rows(channel)
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return list.filter { row in
            if let passID, !passID.isEmpty, !row.links.contains(passID) { return false }
            if !query.isEmpty, !matches(row, query: query, index: index) { return false }
            switch scope {
            case .all, .unlinked: return true
            case .pending: return row.requiresAttention
            case .resolved: return row.alertState == .recovered
            }
        }.sorted { a, b in
            if a.requiresAttention != b.requiresAttention { return a.requiresAttention }
            if a.level != b.level { return a.level == .critical }
            return a.changedAt > b.changedAt
        }
    }

    private func matches(_ row: any DutyOperations.Row, query: String, index: [String: DutyOperations.Pass]) -> Bool {
        var terms = [row.id]
        if let device = row as? DutyOperations.Device {
            terms += [device.deviceID, device.station, device.device, device.code]
        } else if let alarm = row as? DutyOperations.Alarm {
            terms.append(alarm.code)
        } else if let job = row as? DutyOperations.Job {
            terms += [job.stage, job.reason]
        } else if let up = row as? DutyOperations.Uplink {
            terms += [up.batch, up.status.title]
        } else if let receipt = row as? DutyOperations.Receipt {
            terms.append(receipt.status.title)
        }
        if terms.contains(where: { $0.localizedStandardContains(query) }) { return true }
        return row.links.contains { id in
            if id.localizedStandardContains(query) { return true }
            guard let item = index[id] else { return false }
            return [item.satellite, item.orbit, item.station].contains { $0.localizedStandardContains(query) }
        }
    }

    private var channels: [MonitorChannel] {
        guard let focused else { return packet.channels }
        return packet.channels.filter { $0 == focused }
    }
    private var pass: DutyOperations.Pass? { packet.passes?.rows.first { $0.id == passID } }

    var body: some View {
        let index = Dictionary(uniqueKeysWithValues: (packet.passes?.rows ?? []).map { ($0.id, $0) })
        return LazyVStack(alignment: .leading, spacing: 12) {
            if let pass {
                if packet.passes?.current(now) != true || offline {
                    Text("圈次清单待核对").font(.caption).foregroundStyle(DS.Palette.warning)
                }
                Text("\(pass.satellite) · \(pass.orbit) 圈 · \(pass.station)").font(.title3.bold())
                    .accessibilityIdentifier("today.monitor.detail.pass")
                Text("\(pass.start.monitorTime) — \(pass.end.monitorTime)").font(.subheadline.monospacedDigit())
            } else {
                Text(focused?.name ?? "本班全部记录").font(.title3.bold())
                    .accessibilityIdentifier("today.monitor.detail.title")
                Text("\(packet.startsAt.monitorTime) — \(packet.endsAt.monitorTime)").font(.subheadline.monospacedDigit())
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(focused == .devices ? "设备、站点或告警" : "卫星、圈次、站点或关键词", text: $keyword)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($searching)
                        .submitLabel(.search)
                        .accessibilityIdentifier("today.monitor.search")
                    if !keyword.isEmpty {
                        Button { keyword = ""; searching = false } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("清空搜索")
                        .accessibilityIdentifier("today.monitor.search.clear")
                    }
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 10)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 12))
            }
            Picker("筛选记录", selection: $scope) {
                ForEach(RecordFilter.allCases, id: \.self) { option in
                    if pass == nil || option != .unlinked { Text(option.rawValue).tag(option) }
                }
            }.pickerStyle(.menu)
            if channels.isEmpty { Text("本次快照没有这一类数据。请核对平台授权范围和接口配置。").foregroundStyle(.secondary) }
            ForEach(channels, id: \.self) { item in
                let records = self.records(item, index: index)
                Divider()
                if focused == nil { Label(item.name, systemImage: item.icon).font(.headline) }
                if let stamp = packet.stamp(item) {
                    Text(stamp.monitorTime + ((offline || !packet.current(item, now: now)) ? " · 上次记录，待核对" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if records.isEmpty { Text("本次没有匹配的记录").font(.callout).foregroundStyle(.secondary) }
                ForEach(Array(records.enumerated()), id: \.offset) { _, row in
                    entry(row, index: index)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func references(_ row: any DutyOperations.Row, index: [String: DutyOperations.Pass]) -> some View {
        let links = row.links.compactMap { index[$0] }
        if row.links.isEmpty {
            Text("未关联圈次").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("today.monitor.independent")
        } else if links.count == 1, let site = links.first {
            Button { openPass(site.id) } label: {
                HStack {
                    Text("\(site.satellite) · \(site.orbit) 圈 · \(site.station)")
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption)
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier(packet.version == 0 ? "today.monitor.open." + site.id : "today.monitor.open")
        } else if links.count > 1 {
            Menu {
                ForEach(links) { site in
                    Button("\(site.satellite) · \(site.orbit) 圈 · \(site.station)") { openPass(site.id) }
                }
            } label: {
                Label("查看关联的 \(links.count) 圈", systemImage: "list.bullet").frame(minHeight: 44)
            }
        }
        if links.count < row.links.count {
            let missing = row.links.filter { index[$0] == nil }
            Text("关联待核对 · " + missing.joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
        }
        if !links.isEmpty && (offline || packet.passes?.current(now) != true) {
            Text("圈次清单待核对").font(.caption).foregroundStyle(DS.Palette.warning)
        }
    }

    private func entry(_ row: any DutyOperations.Row, index: [String: DutyOperations.Pass]) -> some View {
        return VStack(alignment: .leading, spacing: 5) {
            if let alarm = row as? DutyOperations.Alarm {
                Text("\(alarm.level == .critical ? "紧急" : "异常") · \(alarm.code) · \(alarm.state == .active ? "未恢复" : "已恢复")")
                Text("首次出现 " + alarm.firstAt.monitorTime).font(.footnote)
            } else if let device = row as? DutyOperations.Device {
                Text("\(device.station) · \(device.device)").font(.headline)
                    .accessibilityIdentifier("today.monitor.device.name")
                Text("\(device.level == .critical ? "紧急" : "异常") · \(device.code) · \(device.state == .active ? "未恢复" : "已恢复")")
                let end = device.state == .active ? packet.devices?.asOf ?? device.changedAt : device.changedAt
                Text("首次出现 " + device.firstAt.monitorTime + " · 持续 " + duration(end.timeIntervalSince(device.firstAt)))
                    .font(.footnote)
            } else if let up = row as? DutyOperations.Uplink {
                Text("\(up.batch) · 第 \(up.attempt) 次 · \(up.status.title)")
            } else if let job = row as? DutyOperations.Job {
                Text("\(job.id) · \(job.stage) · \(job.state == .active ? "异常" : "已恢复")")
                Text(job.reason).font(.callout)
                let end = job.state == .active ? packet.production?.asOf ?? job.changedAt : job.changedAt
                Text("开始 " + job.firstAt.monitorTime + " · 持续 " + duration(end.timeIntervalSince(job.firstAt))).font(.footnote)
            } else if let receipt = row as? DutyOperations.Receipt {
                Text(receipt.status.title)
                Text("应回 " + (receipt.dueAt?.monitorTime ?? "未提供")).font(.footnote)
                Text("回齐 " + (receipt.completeAt?.monitorTime ?? "未确认")).font(.footnote)
                if let stamp = packet.returns?.asOf, let delay = receipt.delay(asOf: stamp) {
                    Text("超时 " + duration(delay)).font(.footnote)
                }
            }
            Text("状态变更 " + row.changedAt.monitorTime).font(.caption).foregroundStyle(.secondary)
            if pass == nil { references(row, index: index) }
        }
        .font(.body.weight(.medium))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((row.requiresAttention ? DS.Palette.warning : DS.Palette.accent).opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    private func duration(_ seconds: TimeInterval) -> String {
        let value = max(0, Int(seconds))
        return "\(value / 60) 分 \(value % 60) 秒"
    }
}
