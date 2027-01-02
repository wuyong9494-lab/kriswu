import SwiftUI

struct DutyCrossDayTrack: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var size
    let day: DayKey
    let select: (DayKey) -> Void

    var body: some View {
        let spans = DutyShiftContinuity.touching(day, schedule: store.mySchedule, matcher: store.matcher,
                                                 handover: store.settings.dutyStart, calendar: .app)
        ForEach(spans, id: \.day) { span in
            let previous = span.day != day
            let next = span.day.adding(days: 1)
            let clock = store.settings.dutyStart.text
            VStack(alignment: .leading, spacing: 7) {
                Label(span.label + (previous ? " · 交班日" : " · 跨日班"), systemImage: "antenna.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                let axis = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                axis {
                    Text("\(span.day.month)/\(span.day.day)  \(clock) 接班")
                    if size < .xxLarge { Spacer() }
                    Text("\(next.month)/\(next.day)  \(clock) 交班")
                }
                .font(.footnote.weight(.medium).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                ZStack {
                    Capsule().fill(LinearGradient(colors: [DS.Palette.accent, DS.Palette.success],
                                                 startPoint: .leading, endPoint: .trailing)).frame(height: 4)
                    HStack {
                        Circle().fill(DS.Palette.accent).frame(width: 10, height: 10)
                        Spacer()
                        Circle().fill(DS.Palette.success).frame(width: 10, height: 10)
                    }
                }.accessibilityHidden(true)
                Button { select(previous ? span.day : next) } label: {
                    Label(previous ? "回到起班记录" : "查看交班日", systemImage: previous ? "arrow.left" : "arrow.right")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                .accessibilityIdentifier(previous ? "calendar.shift.start" : "calendar.shift.end")
            }
            .padding(.horizontal, 14).padding(.top, 12)
            .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

struct DutyDateChangesLink: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey

    var body: some View {
        NavigationLink { DutyDateChanges(day: day) } label: {
            HStack {
                Label(store.role == .manager ? "岗位变更" : "变更、待休与提醒", systemImage: "clock.arrow.circlepath")
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote)
            }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("duty.changes.open")
    }
}

struct ScheduleImpactSection: View {
    @EnvironmentObject private var store: AppStore
    let review: AppStore.ScheduleReview

    var body: some View {
        Section {
            if let synced = store.settings.lastSync {
                Text("上次同步 " + synced.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
            }
            if let attempt = store.settings.lastSyncAttempt {
                Text("本次读取 " + attempt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
            }
            if DutyShiftContinuity.needsDeletionReview(review.changes, calendar: .app) {
                Label("连续多天缺少原有岗位。请先核对网站是否完整，确认前保留原记录。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(DS.Palette.warning)
            }
            if store.role != .manager {
                DisclosureGroup("查看受影响的班次 · \(review.changes.count) 天") {
                    ForEach(review.changes, id: \.day) { change in
                        NavigationLink { DutyDateChanges(day: change.day) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(change.day.dateText).font(.headline)
                                let swaps = store.settings.swapRecords.filter { !$0.settled && $0.day == change.day }
                                Text(swaps.isEmpty ? "查看交班、待休和提醒" : "有 \(swaps.count) 笔未结换班待核")
                                    .font(.subheadline).foregroundStyle(swaps.isEmpty ? Color.secondary : DS.Palette.warning)
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }
        } header: {
            Text("值班网站 · 变更影响")
        } footer: {
            Text("仅预览。确认后重新读取网站，同一来源和同一组差异才能生效。")
        }
    }
}

private struct DutyDateChanges: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    let day: DayKey

    var body: some View {
        List {
            if account.isExternalRestricted || store.persistenceBlocked {
                Label("暂无权读取本机值班记录。", systemImage: "lock")
            } else {
                let pending = store.pendingScheduleReview?.changes.first { $0.day == day }
                if store.role != .manager {
                    personalShift(pending)
                    balanceAndSwaps
                    notifications(pending)
                }
                rosterChanges
            }
        }
        .appList().navigationTitle(day.description).navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar().privacySensitive()
    }

    private func personalShift(_ pending: ScheduleChange?) -> some View {
        let raw = store.shift(on: day)
        let old = pending == nil ? raw : pending?.old
        let new = pending == nil ? raw : pending?.new
        let wasDuty = old.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } == true
        let isDuty = new.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } == true
        let next = day.adding(days: 1)
        let handover = store.settings.dutyStart.text
        return Section {
            LabeledContent("当前显示", value: raw ?? (store.isCovered(day) ? "无分工" : "未发布"))
            if let pending {
                LabeledContent("原个人排班", value: pending.old ?? "无记录")
                LabeledContent("网站待核", value: pending.new ?? "无记录")
            }
            if wasDuty || isDuty {
                Label("\(day.month)/\(day.day) \(handover) 接班 → \(next.month)/\(next.day) \(handover) 交班",
                      systemImage: "clock").font(.body.monospacedDigit())
                if wasDuty != isDuty {
                    Text(isDuty ? "新增跨日班，确认后请核对交接。" : "原交接安排可能取消，请核对次日。")
                        .foregroundStyle(DS.Palette.warning)
                }
            }
            if let name = store.myRosterName, let source = store.provenance(name, day) {
                Text(source.sourceTitle + " · " + source.at.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("班次与交接")
        } footer: {
            Text("按本机设定的交班时间计算。网站已发布的全员岗位优先，待核内容不覆盖当前排班。")
        }
    }

    private var balanceAndSwaps: some View {
        let records = store.settings.swapRecords.filter { $0.day == day }
        let points = store.myRosterName.flatMap { store.settings.restHistory[$0] } ?? []
        let previous = points.last { $0.day < day && $0.live != false }
        let current = points.last { $0.day == day && $0.live != false }
        return Section {
            if let previous, let current {
                LabeledContent("待休变化", value: "\(previous.value) → \(current.value) 天")
                Text("与 \(previous.day.description) 的记录相比，不能据此确定变化原因。").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("缺少当日或此前的同步待休记录，无法核实差额。").foregroundStyle(.secondary)
            }
            if records.isEmpty {
                Text("没有当天的换班记录。").foregroundStyle(.secondary)
            }
            ForEach(records) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.summary)
                    Text((item.manual ? "本机手记" : "班表推断") + (item.settled ? " · 已结清" : " · 未结，请核对"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            NavigationLink("换班账本") { SwapLedgerView() }
        } header: { Text("待休与换班") }
    }

    private func notifications(_ pending: ScheduleChange?) -> some View {
        let now = Date()
        let before = store.reminderSchedule
        var after = before
        if let pending { after[day] = pending.new ?? (store.settings.remindUnassigned ? "无分工" : nil) }
        let base = store.planner
        let old = base.plan(schedule: before, now: now).filter { DutyShiftAudit.about($0, calendar: .app) == day }
        let new = base.plan(schedule: after, now: now).filter { DutyShiftAudit.about($0, calendar: .app) == day }
        return Section {
            if old.isEmpty && new.isEmpty {
                Text("当前滚动计划中没有这天的待发提醒。").foregroundStyle(.secondary)
            }
            ForEach(old, id: \.id) { item in
                let kept = new.contains(where: { $0.id == item.id })
                let state = new.contains(item) ? "计划中" : (kept ? "拟更新" : "拟移除")
                LabeledContent(item.day.description + " " + item.time.text, value: state)
            }
            ForEach(new.filter { item in !old.contains { $0.id == item.id } }, id: \.id) { item in
                LabeledContent(item.day.description + " " + item.time.text, value: "拟新增")
            }
            NavigationLink { DutyReminderAuditView(selectedDay: day) } label: {
                Label("核对未来七天系统登记", systemImage: "bell.badge")
            }
        } header: { Text("值班提醒") }
        footer: { Text("按本机滚动计划预览，确认后以最新全员班表与系统登记为准。") }
    }

    private var rosterChanges: some View {
        let edits = store.rosterLog.reversed().filter { $0.day == day && $0.new != $0.old }
        return Section {
            if let sync = store.settings.lastSync {
                Text("上次同步 " + sync.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
            }
            if edits.isEmpty { Text("没有留存的岗位变动。").foregroundStyle(.secondary) }
            ForEach(Array(edits.enumerated()), id: \.offset) { _, edit in
                NavigationLink { MemberScheduleView(name: edit.name, anchor: day) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(edit.name).font(.headline)
                        Text((edit.old ?? "无记录") + " → " + (edit.new ?? "无记录"))
                        Text(Provenance(source: edit.source, at: edit.at).sourceTitle + " · " +
                             edit.at.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { Text("全员岗位变更") }
    }
}
