import SwiftUI

/// Never starts a session. Every presentation reads the current, authorized
/// in-memory snapshot, including an already presented detail sheet.
struct DutyOperationsCard: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var link = DutyMonitorSession.shared

    var body: some View {
        if phase == .active, account.approvedWorkspace != nil, link.active(for: store), let packet = link.operations {
            TimelineView(.everyMinute) { _ in
                OperationsHome(packet: packet, now: Date(), offline: link.failed)
                    .id(packet.shiftID)
            }
            .privacySensitive()
            .accessibilityIdentifier("today.monitor.snapshot")
        }
    }
}

private typealias MonitorSnapshot = DutyOperations.Snapshot
private typealias MonitorChannel = DutyOperations.Channel

private extension DutyOperations.Channel {
    var icon: String {
        switch self {
        case .telemetry: return "waveform.path.ecg"
        case .uplinks: return "arrow.up.circle"
        case .production: return "gearshape.2"
        case .returns: return "clock.badge.exclamationmark"
        }
    }
    var unit: String {
        switch self {
        case .telemetry: return "条未恢复"
        case .uplinks: return "条待核对"
        case .production: return "项异常"
        case .returns: return "圈未回齐"
        }
    }
}

private struct MonitorTarget: Identifiable {
    let id = UUID()
    var pass: String?
    var filter: MonitorChannel?
}

private struct OperationsHome: View {
    let packet: MonitorSnapshot
    let now: Date
    let offline: Bool
    @Environment(\.dynamicTypeSize) private var size
    @State private var channel: MonitorChannel?
    @State private var pending = true
    @State private var target: MonitorTarget?

    private var filter: MonitorChannel? {
        guard let channel, packet.channels.contains(channel) else { return nil }
        return channel
    }

    var body: some View {
        let visible = packet.orderedPasses(channel: filter, pending: pending)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(now >= packet.endsAt ? "上班次快照" : "本班运行", systemImage: "dot.radiowaves.left.and.right")
                    .font(.headline)
                Spacer()
                Text(packet.generatedAt, style: .time).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if offline || now >= packet.endsAt || now < packet.startsAt {
                Label("等待更新 · 以下为上次记录", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 260 : 142), spacing: 8)], spacing: 8) {
                ForEach(packet.channels, id: \.self) { item in tile(item) }
            }
            if let feed = packet.passes {
                if offline || !feed.current(now) {
                    Text("圈次清单待核对 · " + feed.asOf.monitorTime).font(.caption).foregroundStyle(DS.Palette.warning)
                }
                Picker("圈次范围", selection: $pending) {
                    Text("待跟进").tag(true)
                    Text(filter == nil ? "全部圈次" : "所有相关").tag(false)
                }.pickerStyle(.segmented)
                ForEach(visible.prefix(3)) { pass in
                    Button {
                        target = MonitorTarget(pass: pass.id)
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
                target = MonitorTarget(filter: filter)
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
        .padding(15)
        .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .sheet(item: $target) { destination in
            OperationsSheet(shift: packet.shiftID, initial: destination)
        }
    }

    private func tile(_ item: MonitorChannel) -> some View {
        let count = offline ? nil : packet.total(item, now: now)
        let selected = item == filter
        return Button {
            channel = selected ? nil : item
            pending = false
            if !selected && (packet.passes == nil || !packet.unlinked(item).isEmpty) {
                target = MonitorTarget(filter: item)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label(item.name, systemImage: selected ? "checkmark.circle.fill" : item.icon)
                    .font(.subheadline.weight(.medium))
                Text(count.map { "\($0) " + item.unit } ?? "数据待核对")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(count == 0 ? Color.primary : DS.Palette.warning)
                if let date = packet.stamp(item) {
                    Text(date.monitorTime).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(DS.Palette.accent.opacity(selected ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension Date {
    var monitorTime: String { formatted(.dateTime.month().day().hour().minute().second()) }
}

private struct MonitorPassLine: View {
    let packet: MonitorSnapshot
    let pass: DutyOperations.Pass
    let channel: MonitorChannel?

    var body: some View {
        let items = (channel.map { [$0] } ?? packet.channels).compactMap { item -> String? in
            let matches = packet.rows(item).filter { $0.links.contains(pass.id) }
            guard !matches.isEmpty else { return nil }
            let count = matches.filter(\.requiresAttention).count
            if item == .uplinks {
                let statuses = packet.uplinks?.rows.filter { $0.passID == pass.id }.map { $0.status.title } ?? []
                return "上注 " + Set(statuses).sorted().joined(separator: "、")
            }
            return item.name + (count > 0 ? " \(count) 条待核对" : " · 有记录")
        }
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
    let initial: MonitorTarget
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var link = DutyMonitorSession.shared
    @State private var selected: String?
    @State private var focused: MonitorChannel?

    var body: some View {
        NavigationStack {
            Group {
                if phase == .active, account.approvedWorkspace != nil, link.active(for: store),
                   let packet = link.operations, packet.shiftID == shift {
                    GeometryReader { geo in
                        let wide = geo.size.width >= 710 && !type.isAccessibilitySize
                        TimelineView(.everyMinute) { _ in
                            HStack(spacing: 0) {
                                if wide || selected == nil {
                                    index(packet)
                                        .frame(width: wide ? 285 : nil)
                                }
                                if wide { Divider() }
                                if wide || selected != nil {
                                    if let id = selected, !id.isEmpty, packet.passes?.rows.contains(where: { $0.id == id }) != true {
                                        Text("当前快照未包含该圈次，请返回清单。").padding()
                                    } else {
                                        ScrollView {
                                            OperationsRecords(packet: packet, passID: selected, focused: focused, now: Date(), offline: link.failed)
                                                .padding()
                                        }.id(selected)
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
                    if selected != nil { Button("圈次") { focused = nil; selected = nil } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
            }
        }
        .onAppear {
            focused = initial.filter
            selected = initial.filter == nil ? initial.pass : ""
        }
        .privacySensitive()
    }

    private func index(_ packet: MonitorSnapshot) -> some View {
        List {
            if link.failed || Date() >= packet.endsAt || packet.channels.contains(where: { !packet.current($0, now: Date()) }) {
                Label("部分数据待核对", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(DS.Palette.warning)
            }
            Button("全部记录与未关联项") { focused = nil; selected = "" }
            if let feed = packet.passes {
                Section {
                    ForEach(packet.orderedPasses(channel: nil, pending: false)) { pass in
                        Button { focused = nil; selected = pass.id } label: {
                            MonitorPassLine(packet: packet, pass: pass, channel: nil)
                        }.buttonStyle(.plain)
                    }
                } header: {
                    Text("圈次清单 · " + feed.asOf.monitorTime)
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

    private enum RecordFilter: String, CaseIterable {
        case all = "全部状态"
        case pending = "待跟进"
        case resolved = "已恢复或已确认"
        case unlinked = "未关联或关联待核对"
    }
    @State private var scope = RecordFilter.all

    private func records(_ channel: MonitorChannel) -> [any DutyOperations.Row] {
        let list = scope == .unlinked ? packet.unlinked(channel) : packet.rows(channel)
        return list.filter { row in
            if let pass, !row.links.contains(pass.id) { return false }
            switch scope {
            case .all, .unlinked: return true
            case .pending: return row.requiresAttention
            case .resolved: return row.alertState == .recovered
            }
        }
    }

    private var channels: [MonitorChannel] {
        guard let focused else { return packet.channels }
        return packet.channels.filter { $0 == focused }
    }
    private var pass: DutyOperations.Pass? { packet.passes?.rows.first { $0.id == passID } }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if let pass {
                if packet.passes?.current(now) != true || offline {
                    Text("圈次清单待核对").font(.caption).foregroundStyle(DS.Palette.warning)
                }
                Text("\(pass.satellite) · \(pass.orbit) 圈 · \(pass.station)").font(.title3.bold())
                Text("\(pass.start.monitorTime) — \(pass.end.monitorTime)").font(.subheadline.monospacedDigit())
            } else {
                Text(focused?.name ?? "本班全部记录").font(.title3.bold())
                Text("\(packet.startsAt.monitorTime) — \(packet.endsAt.monitorTime)").font(.subheadline.monospacedDigit())
            }
            Picker("筛选记录", selection: $scope) {
                ForEach(RecordFilter.allCases, id: \.self) { option in
                    if pass == nil || option != .unlinked { Text(option.rawValue).tag(option) }
                }
            }.pickerStyle(.menu)
            if channels.isEmpty { Text("本次未返回该类数据") }
            ForEach(channels, id: \.self) { item in
                let records = self.records(item)
                Divider()
                if focused == nil { Label(item.name, systemImage: item.icon).font(.headline) }
                if let stamp = packet.stamp(item) {
                    Text(stamp.monitorTime + ((offline || !packet.current(item, now: now)) ? " · 上次记录，待核对" : ""))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if records.isEmpty { Text("本次没有匹配的记录").font(.callout).foregroundStyle(.secondary) }
                ForEach(Array(records.enumerated()), id: \.offset) { _, row in
                    entry(row)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entry(_ row: any DutyOperations.Row) -> some View {
        let ids = Set(packet.passes?.rows.map(\.id) ?? [])
        let unmatched = !Set(row.links).isSubset(of: ids)
        return VStack(alignment: .leading, spacing: 5) {
            if pass == nil {
                let refs = row.links.map { id -> String in
                    guard let site = packet.passes?.rows.first(where: { $0.id == id }) else { return id }
                    return "\(site.satellite) · \(site.orbit) 圈 · \(site.station)"
                }
                let label = refs.isEmpty ? "未关联圈次" : refs.joined(separator: "、") + (unmatched ? " · 关联待核对" : "")
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            if let alarm = row as? DutyOperations.Alarm {
                Text("\(alarm.level == .critical ? "紧急" : "异常") · \(alarm.code) · \(alarm.state == .active ? "未恢复" : "已恢复")")
                Text("首次出现 " + alarm.firstAt.monitorTime).font(.footnote)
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
