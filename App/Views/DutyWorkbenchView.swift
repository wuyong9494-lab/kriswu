import SwiftUI
import UIKit
import CryptoKit
import UserNotifications

/// Keep one-tap shift actions visible. The expanded schedule is secondary to the
/// current/next shift in the hero. Pending items and warnings always take precedence.
struct DutyWorkbenchCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var expanded = false
    let now: Date
    let active: DutyWorkbench.Window?

    private func telemetryNames(on day: DayKey) -> String? {
        let names = store.dayRoster(day)
            .filter { DutyWorkbench.isStandardTelemetryPost($0.post, matcher: store.matcher) }
            .flatMap(\.names)
        return names.isEmpty ? nil : names.joined(separator: "、")
    }

    let assignment: DayKey?
    let upcomingDuty: DutyWorkbench.Window?
    let focus: DutyAgenda.Focus

    private var heroShowsTasks: Bool {
        if case .schedule = focus { return true }
        return false
    }
    private var heroShowsHandoff: Bool {
        if case .handover = focus { return true }
        return false
    }

    var body: some View {
        let today = DayKey(date: now, calendar: .app)
        let handoff = active ?? DutyWorkbench.window(on: today.adding(days: -1), schedule: store.mySchedule,
                                                       matcher: store.matcher, handover: store.settings.dutyStart,
                                                       calendar: .app)
            .flatMap { $0.end <= now ? $0 : nil }
        let taskDay = active?.day ?? today
        let tasks = store.liveTaskRecord(on: taskDay)
        let tomorrow = today.adding(days: 1)
        let dutyEnding = active.map { $0.end.timeIntervalSince(now) <= 3600 } == true
        let stale = store.syncLooksBroken || store.settings.syncState?.isFailure == true || store.pendingScheduleReview != nil

        VStack(alignment: .leading, spacing: 0) {
            if let active {
                let day = DayKey(date:active.end,calendar:.app)
                let next = DutyRosterStrip.evidence(rows:store.dayRoster(day),matcher:store.matcher,
                    published:store.publishedDays.contains(day),stale:stale)
                NavigationLink { DayRosterView(day:day) } label: {
                    DutyAgendaRow(time:timeLabel(active.end,today:today),title:"接班 · " + next.relay,
                                  detail:"距交班 " + DutyAgenda.countdown(to:active.end,now:now),
                                  color:dutyEnding || stale ? DS.Palette.warning : DS.Palette.accent)
                }.accessibilityIdentifier("today.workbench.relay")
            }
            if let first = tasks?.todo.first, !heroShowsTasks || taskDay != today {
                NavigationLink {
                    DutyChecklistView(day: taskDay)
                } label: {
                    DutyAgendaRow(time: "待办", title: first,
                                  detail: "\(tasks?.todo.count ?? 0) 项未勾选", color: DS.Palette.warning)
                }
                .accessibilityIdentifier("today.workbench.tasks")
            }

            if notificationStatus == .denied {
                workLink("系统通知已关闭 · 查看诊断", "bell.slash") { DiagnosticsView() }
            }
            actionRow(handoff: handoff, ending: dutyEnding, stale: stale)
            if expanded {
                Divider().padding(.vertical, DS.Space.xs)
                let conflicts = DutyAgenda.conflicts(rows:store.dayRoster(today),matcher:store.matcher)
                NavigationLink { DayRosterView(day:today) } label: {
                    DutyAgendaRow(time:"核对",title:conflicts.isEmpty ? (stale ? "数据待核对" : "查看今日排班") : "同日岗位冲突 · \(conflicts.count) 人",
                        detail:store.settings.lastSync.map { "上次同步 " + $0.formatted(date:.abbreviated,time:.shortened) } ?? "没有同步记录",
                        color:conflicts.isEmpty && !stale ? DS.Palette.accent : DS.Palette.warning)
                }.accessibilityIdentifier("today.workbench.check")
                workLink("个人待办", "checklist") { DutyChecklistView(day:taskDay) }
                details(today: today, tomorrow: tomorrow, dutyEnding: dutyEnding)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: DS.Space.xs)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let status = await NotificationService.authorizationStatus()
            guard !Task.isCancelled else { return }
            notificationStatus = status
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.dutyWorkbench")
    }

    @ViewBuilder private func details(today: DayKey, tomorrow: DayKey, dutyEnding: Bool) -> some View {
        if let assignment {
            NavigationLink { DayRosterView(day: assignment) } label: {
                DutyAgendaRow(time: "\(assignment.month)/\(assignment.day)",
                              title: "下次上班 · \(store.matcher.displayName(store.mySchedule[assignment] ?? ""))",
                              detail: "\(assignment.weekdayText) · 查看排班")
            }
            .accessibilityIdentifier("today.workbench.nextWork")
        }
        if let active {
            NavigationLink { DayRosterView(day: DayKey(date: active.end, calendar: .app)) } label: {
                DutyAgendaRow(time: timeLabel(active.end, today: today), title: "交接班",
                              detail: "本班从 \(dutyStamp(active.start)) 开始",
                              color: dutyEnding ? DS.Palette.warning : DS.Palette.accent)
            }
            .accessibilityIdentifier("today.workbench.shiftEnd")
        } else if let next = upcomingDuty, next.day != assignment {
            NavigationLink { DayRosterView(day: next.day) } label: {
                DutyAgendaRow(time: timeLabel(next.start, today: today), title: "下次接班", detail: next.label)
            }
        }
        telemetry(today: today, tomorrow: tomorrow)
        if DutyPlannerDrafts.scope(store) != nil {
            workLink("整班复盘", "clock.arrow.circlepath") { DutyShiftReviewView() }
                .accessibilityIdentifier("today.workbench.review")
        }
        workLink("值班表", "tablecells") { DayRosterView(day: today) }
    }

    private func timeLabel(_ date: Date, today: DayKey) -> String {
        let day = DayKey(date: date, calendar: .app)
        let fields = Calendar.app.dateComponents([.hour, .minute], from: date)
        let clock = String(format: "%02d:%02d", fields.hour ?? 0, fields.minute ?? 0)
        if day == today { return clock }
        let prefix = day == today.adding(days: 1) ? "明天" : "\(day.month)/\(day.day)"
        return prefix + "\n" + clock
    }

    @ViewBuilder private func telemetry(today: DayKey, tomorrow: DayKey) -> some View {
        let names = telemetryNames(on: today)
        let next = telemetryNames(on: tomorrow)
        if names != nil || next != nil {
            NavigationLink { DayRosterView(day: today) } label: {
                DutyAgendaRow(time: "遥测", title: names ?? "今日暂无名单",
                              detail: next.map { "明日  " + $0 } ?? "查看当日值班表", color: DS.Palette.textSecondary)
            }
        }
    }

    private func actionRow(handoff: DutyWorkbench.Window?, ending: Bool, stale: Bool) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: DS.Space.xxs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xxs))
        return layout {
            NavigationLink { DataCheckView() } label: {
                actionLabel(stale ? "排班待核" : "排班核对", icon: stale ? "exclamationmark.triangle" : "calendar",
                            primary: false, warning: stale)
            }.accessibilityIdentifier("today.sources.roster")
            NavigationLink { DutyExecutionView() } label: {
                actionLabel("数传执行", icon: "antenna.radiowaves.left.and.right", primary: false)
            }.accessibilityIdentifier("today.sources.execution")
            if let handoff, !heroShowsHandoff { handoffLink(handoff, primary: ending) }
            Button { expanded.toggle() } label: {
                actionLabel(expanded ? "收起" : "班次详情", icon: expanded ? "chevron.up" : "chevron.down", primary: false)
            }
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityIdentifier("today.workbench.more")
        }
    }

    private func handoffLink(_ handoff: DutyWorkbench.Window, primary: Bool) -> some View {
        NavigationLink {
            DutyHandoffView(window: handoff, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
        } label: {
            actionLabel(active == nil ? "上次交班" : "准备交班", icon: "list.clipboard", primary: primary)
        }
        .accessibilityIdentifier("today.workbench.handoff")
    }

    private func actionLabel(_ text: String, icon: String, primary: Bool, warning: Bool = false) -> some View {
        let large = typeSize >= .xxLarge
        let layout = large ? AnyLayout(HStackLayout(spacing: DS.Space.s))
                           : AnyLayout(VStackLayout(spacing: DS.Space.xxs))
        return layout {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary ? Color.white : (warning ? DS.Palette.warning : DS.Palette.accent))
                .accessibilityHidden(true)
            Text(text)
                .font(large ? .body : .caption.weight(.medium))
                .foregroundStyle(primary ? Color.white : DS.Palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: large ? .leading : .center)
        .background(primary ? DS.Palette.accentFill : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func workLink<Destination: View>(_ title: String, _ image: String,
                                             @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack {
                Label(title, systemImage: image)
                    .font(DS.Font.callout)
                    .foregroundStyle(DS.Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Space.xs)
                Image(systemName: "chevron.right").font(DS.Font.caption).foregroundStyle(DS.Palette.textMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A stable leading time column in compact layouts. With accessibility sizes,
/// the time moves above the label so long task and station names can wrap.
private struct DutyAgendaRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let time: String
    let title: String
    let detail: String
    var color: Color = DS.Palette.accent

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: DS.Space.s))
        HStack(spacing: DS.Space.s) {
            VStack(spacing: 3) {
                Rectangle().fill(DS.Palette.hairline).frame(width: 1)
                Circle().fill(color).frame(width: 8, height: 8)
                Rectangle().fill(DS.Palette.hairline).frame(width: 1)
            }.accessibilityHidden(true)
            layout {
                Text(time)
                    .font(DS.Font.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(color)
                    .frame(width: typeSize >= .xxLarge ? nil : 62, alignment: .leading)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title).foregroundStyle(DS.Palette.textPrimary).font(DS.Font.callout.weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(detail).font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DS.Space.xs)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.textMuted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct DutyChecklistView: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                let entries = store.taskEntries(on: day)
                let remaining = entries.filter { !store.isTaskDone($0, on: day) }.count
                LabeledContent(day.dateText, value: entries.isEmpty ? "尚无任务" : remaining == 0 ? "全部完成" : "待办 \(remaining) 项")
                    .font(.subheadline.weight(.medium))
                if !entries.isEmpty {
                    ProgressView(value: Double(entries.count - remaining), total: Double(entries.count))
                        .accessibilityLabel("当班任务进度")
                }
                TaskChecklistCard(day: day, alwaysShowAdd: true)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .hidesFloatingTabBar()
        .appBackground()
        .navigationTitle("组别任务清单")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DutyHandoffView: View {
    /// The weekly report receives only presence flags. Never copy shift notes.
    static func weeklyMemoCounts(day: DayKey, personScope: String) throws -> (outstanding: Bool, changes: Bool, anomalies: Bool) {
        guard !personScope.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (false, false, false) }
        let memo = try DutyHandoffMemoStorage.read(day, personScope: personScope).normalized
        return (!memo.outstanding.isEmpty, !memo.planChanges.isEmpty, !memo.anomalies.isEmpty)
    }


    @EnvironmentObject private var store: AppStore
    @ObservedObject private var workLog = WorkLogStore.shared
    @ObservedObject private var incidentStore = IncidentKnowledgeStore.shared
    @StateObject private var dictation = WuMindDictationController()
    @State private var activeDictationField: DictationField?
    @State private var dictationPrefix = ""
    @State private var memo = DutyHandoffMemo()
    @State private var savedMemo = DutyHandoffMemo()
    @State private var memoStatus: String?
    @State private var memoReady = false
    @State private var showingPassPlanHistory = false
    let window: DutyWorkbench.Window
    let personScope: String

    private enum DictationField: Hashable { case outstanding, planChanges, anomalies }

    private var endDay: DayKey { DayKey(date: window.end, calendar: .app) }

    private var passPlanSnapshotForWindow: PassPlanBatchSnapshot? {
        DutyAgenda.latestSnapshot(DutyExecutionSource.ownedHistory(store), window: window, now: Date())
    }

    private var currentPlan: PassPlanSession? {
        guard DutyExecutionSource.active(store, now: Date())?.id == store.passPlan.sourceID else { return nil }
        return store.passPlan
    }

    private var workLogHighlights: [String] {
        guard !store.settings.workLogLock || workLog.unlocked else { return [] }
        return workLog.entries
            .filter { window.contains($0.date) && $0.date <= Date() }
            .prefix(5)
            .compactMap { entry -> String? in
                let text = [entry.note, entry.transcript ?? ""].first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : "\(entry.kind.title)：\(String(clean.prefix(40)))"
            }
    }

    private static let sensitive = try? NSRegularExpression(
        pattern: #"(?i)(?:bearer[ \t]+[a-z0-9._\-+/=]+|(?:sk-|xai-|AIza|gh[pousr]_)[a-z0-9_\-]{8,}|(?:密码|口令|密钥|令牌|验证码|password|token|api[_ -]?key|authorization)["']?[ \t]*(?:[:：=]|为|是)[ \t]*["']?(?:(?:bearer|basic)[ \t]+)?[^"'\s，；,;]+)"#
    )

    static func redactedForShare(_ text: String) -> String {
        Self.sensitive?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                withTemplate: "［凭据已隐藏］") ?? text
    }

    private var overview: some View {
        let tasks = store.taskEntries(on: window.day)
        let todo = tasks.filter { !store.isTaskDone($0, on: window.day) }.count
        let changes = DutyWorkbench.changes(store.rosterLog.filter { store.isMe($0.name) }, in: window, now: Date())
        let edited = currentPlan?.changesRecordedAt.map { window.contains($0) && $0 <= Date() } == true
        return Section("交接核对") {
            LabeledContent("清单未完成", value: tasks.isEmpty ? "无清单" : "\(todo) 项")
            LabeledContent("未闭环故障", value: "\(incidentStore.openIncidents.count) 条")
            LabeledContent("本人排班变动", value: "\(changes.count) 条")
            LabeledContent("数传计划", value: edited ? "本班有编辑" : passPlanSnapshotForWindow == nil ? "暂无记录" : "有归档可核对")
        }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("排班开始", value: dutyStamp(window.start))
                LabeledContent("排班结束", value: dutyStamp(window.end))
            } header: {
                Text("\(window.label) · \(Date() < window.end ? "值班中" : "已下班")")
            } footer: {
                Text("时间来自本机排班和接班设置，实际签到请以值班记录为准。")
            }
            overview
            if DutyShiftReviewView.available(window.day, store: store) {
                NavigationLink { DutyShiftReviewView(day: window.day) } label: {
                    Label("复盘本班记录", systemImage: "clock.arrow.2.circlepath")
                }
            }
            outstanding
            nextSection
            planSection
            confirmationSection
            if memoReady && !AppAccountManager.shared.isExternalRestricted {
                wumindHandoffSection
            }
        }
        .appList()
        .hidesFloatingTabBar()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                AppSaveToolbarButton(isDisabled: !memoReady || memo.normalized == savedMemo,
                                     accessibilityID: "duty.handoff.save", action: { saveMemo(silent: false) })
            }
        }
        .navigationTitle("交班卡")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !memoReady || memo.normalized != savedMemo {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: memoReady ? "square.and.pencil" : "lock")
                    Text(memoReady ? "本机草稿有改动" : "本机交班记录尚未读取")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 0)
                    if memoReady {
                        Button("保存草稿") { saveMemo() }.frame(minHeight: 44)
                    } else {
                        Button("重读") { loadMemo() }.frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, DS.Space.m)
                .background(.regularMaterial)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingPassPlanHistory) {
            PassPlanHistoryDiffView(currentRows: currentPlan?.rows ?? [], currentLayout: currentPlan?.layout, onlyOwned: true)
        }
        .task(id: "\(window.day.description)|\(personScope)") { loadMemo() }
        .task(id: memo) {
            guard memoReady, memo.normalized != savedMemo else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            saveMemo(silent: true)
        }
        .onDisappear {
            dictation.stop()
            if memoReady && memo.normalized != savedMemo {
                saveMemo(silent: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("duty.handoff")
    }

    private var outstanding: some View {
        Section("本班任务清单与未完成") {
            let entries = store.taskEntries(on: window.day)
            let undone = entries.filter { !store.isTaskDone($0, on: window.day) }
            if !entries.isEmpty {
                ForEach(entries) { entry in
                    let done = store.isTaskDone(entry, on: window.day)
                    Button {
                        Haptics.tap()
                        store.toggleTask(entry, on: window.day)
                    } label: {
                        HStack(alignment: .top, spacing: DS.Space.xs) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(done ? DS.Palette.success : DS.Palette.iconSecondary)
                            Text(entry.text)
                                .font(.subheadline)
                                .strikethrough(done)
                                .foregroundStyle(done ? Color.secondary : Color.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if !undone.isEmpty {
                    Button {
                        rolloverUnfinishedTasks(undone.map(\.text))
                    } label: {
                        Label("将 \(undone.count) 项未完事项顺延到明天", systemImage: "arrow.uturn.right.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
                NavigationLink("展开完整任务清单（含自建事项）") { DutyChecklistView(day: window.day) }
                    .accessibilityIdentifier("duty.handoff.checklist")
            } else {
                Text("本班暂无组别清单，可在下方直接补记未完成事项或打开任务清单自建。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                NavigationLink("打开本班任务清单") { DutyChecklistView(day: window.day) }
                    .accessibilityIdentifier("duty.handoff.checklist")
            }
            if !savedMemo.outstanding.isEmpty {
                Text("本机手录：\(savedMemo.outstanding)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func rolloverUnfinishedTasks(_ titles: [String]) {
        let tomorrow = window.day.adding(days: 1)
        var existing = Set(store.personalTasks(on: tomorrow))
        var added = 0
        for title in titles {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, existing.insert(trimmed).inserted else { continue }
            store.addPersonalTask(trimmed, on: tomorrow)
            added += 1
        }
        Haptics.success()
        if added > 0 {
            ToastCenter.shared.show("已将 \(added) 项未完事项顺延到 \(tomorrow.month)/\(tomorrow.day)", style: .success)
        } else {
            ToastCenter.shared.show("这些事项已在明日待办中", style: .info)
        }
    }

    private var nextSection: some View {
        let upcoming = store.publishedDays.contains(endDay)
            ? store.dayRoster(endDay).filter { DutyWorkbench.isStandardTelemetryPost($0.post, matcher: store.matcher) }
            : []
        let evidence = upcoming.flatMap(\.names).filter { !$0.isEmpty }
        return Section {
            if evidence.isEmpty {
                Text("未找到已发布的下一班遥测安排；不推测接班人或其他任务的开始时刻。")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent("排班表中下一班开始", value: dutyStamp(window.end))
                Text("排班人员：" + evidence.joined(separator: "、"))
                NavigationLink("查看原排班") { DayRosterView(day: endDay) }
            }
        } header: {
            Text(Date() < window.end ? "下班后即将开始" : "下班后的排班")
        }
    }

    private var planSection: some View {
        let now = Date()
        let changes = DutyWorkbench.changes(store.rosterLog.filter { store.isMe($0.name) }, in: window, now: now)
        let edited = currentPlan?.changesRecordedAt.flatMap { window.contains($0) && $0 <= now ? $0 : nil }
        let receipts = DutyWorkbench.confirmed(currentPlan?.confirmedReceipts ?? [:], in: window, now: now)
        let persisted = passPlanSnapshotForWindow
        return Section {
            if let edited {
                Text("\(dutyStamp(edited)) · 本机会话记录到数传计划内容编辑")
                Text("当前会话：共 \(store.passPlan.rows.count) 条。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let persisted {
                Text("最近归档：\(persisted.label)（\(persisted.sendableCount) 条可发）")
                let confirmed = DutyWorkbench.confirmed(persisted.ledger.confirmedReceipts, in: window, now: now)
                if !confirmed.isEmpty {
                    Text("本班已确认收到 " + confirmed.joined(separator: "、"))
                        .font(.caption).foregroundStyle(DS.Palette.success)
                }
            } else {
                Text("本班暂无已记录的数传计划编辑或归档快照。")
                    .foregroundStyle(.secondary)
            }
            if !savedMemo.planChanges.isEmpty { Text("本机手录：\(savedMemo.planChanges)") }
            if !changes.isEmpty {
                DisclosureGroup("同步发现的本人排班变动 · \(changes.count) 条（非数传计划）") {
                    ForEach(changes.indices, id: \.self) { i in
                        let item = changes[i]
                        Text("\(dutyStamp(item.at)) 发现 \(item.day.description)：\(item.old ?? "空白") → \(item.new ?? "空白")")
                            .font(.footnote)
                    }
                }
            }
            if !receipts.isEmpty {
                Text("当前批次人工确认收到：" + receipts.joined(separator: "、"))
            }
            if window.contains(now), let batch = DutyExecutionSource.active(store, now: now) {
                DutyExecutionHandover(window: window).id(batch.stamp)
            }
            NavigationLink("查看数传计划") { PassPlanView() }
            Button("查看数传历史与变更对比") { showingPassPlanHistory = true }
        } header: {
            Text("本班改过的计划")
        }
    }

    private func dictationRow(placeholder: String, field: DictationField, text: Binding<String>) -> some View {
        HStack(alignment: .top, spacing: 8) {
            TextField(placeholder, text: text, axis: .vertical).lineLimit(1...4)
                .privacySensitive()
            Button {
                Haptics.tap()
                if dictation.isListening && activeDictationField == field {
                    dictation.stop()
                    activeDictationField = nil
                } else {
                    if dictation.isListening { dictation.stop() }
                    activeDictationField = field
                    dictationPrefix = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    dictation.start(vocabulary: store.speechVocabulary, onDeviceOnly: store.settings.speechOnDeviceOnly) { spoken in
                        guard activeDictationField == field else { return }
                        let prefix = dictationPrefix
                        text.wrappedValue = prefix.isEmpty ? spoken : "\(prefix)\n\(spoken)"
                    }
                }
            } label: {
                Image(systemName: (dictation.isListening && activeDictationField == field) ? "waveform.circle.fill" : "mic.circle")
                    .font(.title3)
                    .foregroundStyle((dictation.isListening && activeDictationField == field) ? DS.Palette.danger : DS.Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音输入\(placeholder)")
        }
    }

    private var confirmationSection: some View {
        Section {
            if !savedMemo.anomalies.isEmpty {
                Label("本机已记异常：\(savedMemo.anomalies)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text("没有自动签到或接班回执；未记录不等于无异常。")
                    .foregroundStyle(.secondary)
            }
            dictationRow(placeholder: "补记未完成事项", field: .outstanding, text: $memo.outstanding)
            dictationRow(placeholder: "补记本班计划变更", field: .planChanges, text: $memo.planChanges)
            dictationRow(placeholder: "补记接班核对异常", field: .anomalies, text: $memo.anomalies)
            let openCount = incidentStore.openIncidents.count
            NavigationLink {
                IncidentKnowledgeView()
            } label: {
                HStack {
                    Label(openCount > 0 ? "未闭环故障（\(openCount) 条）· 查看/速记" : "查看 / 速记故障知识库",
                          systemImage: "wrench.and.screwdriver")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(openCount > 0 ? DS.Palette.warning : DS.Palette.accent)
                }
            }
            if let status = dictation.statusMessage {
                Text(status).font(.caption).foregroundStyle(DS.Palette.accent)
            }
            if !memoReady {
                Button("重新读取本机记录", action: loadMemo)
            }
            if let memoStatus { Text(memoStatus).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("风险与异常")
        } footer: {
            Text("支持右侧麦克风语音口述（自动匹配卫星与同事词库）。手录仅供本机查看，不会替他人确认。")
        }
    }

    private var wumindHandoffSection: some View {
        let brief = Self.redactedForShare(buildInstantWeChatBrief())
        return Section {
            DisclosureGroup("预览交班简报") {
                Text(brief).font(.subheadline).textSelection(.enabled).privacySensitive()
            }
            if store.settings.workLogLock && !workLog.unlocked {
                Label("工作留痕已锁定，简报不含留痕正文。", systemImage: "lock.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                UIPasteboard.general.setItems([["public.utf8-plain-text": brief]],
                                             options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                Haptics.success()
                ToastCenter.shared.show("已复制微信交班简报，可直接粘贴发送", style: .success)
            } label: {
                Label("复制交班简报", systemImage: "doc.on.clipboard")
            }
            .accessibilityIdentifier("duty.handoff.copyBrief")

            ShareLink(item: brief) {
                Label("分享简报", systemImage: "square.and.arrow.up")
            }

            Button {
                if WorkLogStore.shared.addNote(brief) {
                    Haptics.success()
                    ToastCenter.shared.show("交班报告已归档到工作留痕", style: .success)
                } else {
                    ToastCenter.shared.show("归档失败，请检查设备存储", style: .error)
                }
            } label: {
                Label("归档到工作留痕", systemImage: "archivebox")
            }

            Button {
                Haptics.tap()
                WuMindStore.shared.handoffDutyDraftToWuMind(Self.redactedForShare(handoffDraftText()))
            } label: {
                Label("交给 Yong 生成交班摘要", systemImage: "sparkles")
            }
            .accessibilityIdentifier("duty.handoff.wumind")
        } header: {
            Text("交班输出与归档")
        } footer: {
            Text("发送前请核对简报中的人名与敏感内容。复制仅限本机，有效期 10 分钟。交给 Yong 后先生成草稿。")
        }
    }

    private func buildInstantWeChatBrief() -> String {
        let activeMemo = memo.normalized
        let tasks = store.taskRecord(on: window.day)
        let openMeetings = store.department.approvedWorkspace?.myPendingWeeklyWorks().map(\.title) ?? []
        let workLogSummary = WorkLogStore.shared.handoverSummary(for: window.day, store: store, window: window)
        let passSummary: String? = {
            let now = Date()
            if let plan = currentPlan, !plan.rows.isEmpty, let edit = plan.changesRecordedAt,
               window.contains(edit), edit <= now {
                let sendable = store.passPlan.rows.filter { !PassPlan.isExcludedFromSending($0) }.count
                let confirmed = DutyWorkbench.confirmed(store.passPlan.confirmedReceipts, in: window, now: now).count
                return "当前批次 \(sendable) 条，已确认收到 \(confirmed) 家"
            }
            if let snap = passPlanSnapshotForWindow {
                let count = DutyWorkbench.confirmed(snap.ledger.confirmedReceipts, in: window, now: now).count
                return "\(snap.label)（\(snap.sendableCount) 条，本班已确认 \(count) 家）"
            }
            return nil
        }()
        let input = DutyIntelligenceEngine.HandoverInput(
            shiftLabel: window.label,
            windowText: "\(dutyStamp(window.start)) ～ \(dutyStamp(window.end))",
            doneTasks: tasks?.done ?? [],
            todoTasks: tasks?.todo ?? [],
            outstandingMemo: activeMemo.outstanding,
            planChangesMemo: activeMemo.planChanges,
            anomaliesMemo: activeMemo.anomalies,
            workLogSummary: workLogSummary,
            myOpenMeetingItems: openMeetings,
            workLogHighlights: workLogHighlights,
            openIncidents: incidentStore.openIncidents.map { item in
                let head = [item.satellite, item.station].filter { !$0.isEmpty }.joined(separator: " ")
                return head.isEmpty ? item.symptom : "\(head)：\(item.symptom)"
            },
            passPlanSummary: passSummary
        )
        var brief = DutyIntelligenceEngine.buildWeChatHandoverBrief(input)
        if let summary = DutyExecutionSource.handover(store, from: window.start, until: window.end, now: Date()) {
            brief += "\n" + summary
        }
        if let changes = shiftChangesText { brief += "\n" + changes }
        return brief
    }

    private var shiftChangesText: String? {
        let items = DutyWorkbench.changes(store.rosterLog.filter { store.isMe($0.name) }, in: window, now: Date())
        guard !items.isEmpty else { return nil }
        let summary = items.prefix(3).map { "\($0.day.dateText) \($0.old ?? "空白") → \($0.new ?? "空白")" }
        let extra = items.count > 3 ? "（仅列 3 条）" : ""
        return "同步发现本人排班变动 \(items.count) 条\(extra)：" + summary.joined(separator: "；")
    }

    private func handoffDraftText() -> String {
        let activeMemo = memo.normalized
        var lines: [String] = [
            "请帮我将以下值班交班卡内容整理成简洁、可直接发给接班同事的交班摘要（严格按提供的事实整理，不编造额外数据）：",
            "",
            "- 班次：\(window.label)",
            "- 时间：\(dutyStamp(window.start)) ～ \(dutyStamp(window.end))",
        ]
        if let tasks = store.taskRecord(on: window.day), !tasks.todo.isEmpty {
            lines.append("- 未完成清单：" + tasks.todo.joined(separator: "；"))
        }
        if let changes = shiftChangesText { lines.append("- " + changes) }
        if !activeMemo.outstanding.isEmpty {
            lines.append("- 补记未完成事项：\(activeMemo.outstanding)")
        }
        if !activeMemo.planChanges.isEmpty {
            lines.append("- 本班计划变更：\(activeMemo.planChanges)")
        }
        if !activeMemo.anomalies.isEmpty {
            lines.append("- 接班核对异常：\(activeMemo.anomalies)")
        }
        let workLogSummary = WorkLogStore.shared.handoverSummary(for: window.day, store: store, window: window)
        if !workLogSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("当日工作留痕参考：")
            lines.append(workLogSummary)
        }
        return lines.joined(separator: "\n")
    }

    private func loadMemo() {
        do {
            memo = try DutyHandoffMemoStorage.read(window.day, personScope: personScope)
            savedMemo = memo
            memoStatus = nil
            memoReady = true
        } catch {
            memoReady = false
            memoStatus = "本机记录暂时无法读取。未覆盖原记录。"
        }
    }

    private func saveMemo(silent: Bool = false) {
        guard memoReady else { return }
        let value = memo.normalized
        do {
            try DutyHandoffMemoStorage.save(value, day: window.day, personScope: personScope)
            savedMemo = value
            memo = value
            memoStatus = silent ? "已自动保存草稿。" : "已在这台设备保存。"
        } catch {
            memoStatus = "未保存：每栏最多 2000 字节，并请确认设备已解锁。"
        }
    }
}

private func dutyStamp(_ date: Date) -> String {
    let parts = Calendar.app.dateComponents([.month, .day, .hour, .minute], from: date)
    return "\(parts.month ?? 0)/\(parts.day ?? 0) " + String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

private struct DutyHandoffMemo: Codable, Equatable {
    var outstanding = ""
    var planChanges = ""
    var anomalies = ""

    var normalized: Self {
        .init(outstanding: outstanding.trimmingCharacters(in: .whitespacesAndNewlines),
              planChanges: planChanges.trimmingCharacters(in: .whitespacesAndNewlines),
              anomalies: anomalies.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

private enum DutyHandoffMemoStorage {
    private static func file(_ day: DayKey, personScope: String, create: Bool) throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: create)
        var folder = root.appendingPathComponent("DutyHandoffLocal", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        let digest = SHA256.hash(data: Data(personScope.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(day.description + "-" + digest + ".json")
    }

    static func read(_ day: DayKey, personScope: String) throws -> DutyHandoffMemo {
        let url = try file(day, personScope: personScope, create: true)
        do {
            return try JSONDecoder().decode(DutyHandoffMemo.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return DutyHandoffMemo()
        }
    }

    static func save(_ value: DutyHandoffMemo, day: DayKey, personScope: String) throws {
        guard [value.outstanding, value.planChanges, value.anomalies].allSatisfy({ $0.utf8.count <= 2_000 }) else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let url = try file(day, personScope: personScope, create: true)
        if value == DutyHandoffMemo() {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } else {
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}


/// Keep a single validation and submission path for both keyboard and navigation actions.
extension View {
    func dutyEditorToolbar(
        id: String,
        title: String = "保存",
        isSaving: Bool = false,
        disabled: Bool,
        cancel: @escaping () -> Void,
        save: @escaping () -> Void
    ) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消", action: cancel).disabled(isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                AppSaveToolbarButton(title: title, isSaving: isSaving, isDisabled: disabled,
                                     accessibilityID: id, action: save)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Button("收起键盘") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                Spacer()
                AppSaveToolbarButton(title: title, isSaving: isSaving, isDisabled: disabled,
                                     accessibilityID: id + ".keyboard", action: save)
            }
        }
        .interactiveDismissDisabled(isSaving)
    }
}
