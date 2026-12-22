import SwiftUI
import CryptoKit
import UserNotifications

/// Compact operational workbench strip paired below TodayHero — avoids duplicating today's shift
/// while keeping 1-tap access to PassPlan review, Duty Handoff, checklist, and telemetry status.
struct DutyWorkbenchCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var notificationStatus: UNAuthorizationStatus?
    let now: Date

    private func telemetryNames(on day: DayKey) -> String? {
        let names = store.dayRoster(day)
            .filter { DutyWorkbench.isStandardTelemetryPost($0.post, matcher: store.matcher) }
            .flatMap(\.names)
        return names.isEmpty ? nil : names.joined(separator: "、")
    }

    var body: some View {
        let today = DayKey(date: now, calendar: .app)
        let knownSchedule = store.mySchedule.filter { day, _ in
            day <= today || store.schedule[day] != nil || store.publishedDays.contains(day)
        }
        let active = DutyWorkbench.current(now: now, schedule: knownSchedule, matcher: store.matcher,
                                           handover: store.settings.dutyStart, calendar: .app)
        let previous = DutyWorkbench.window(on: today.adding(days: -1), schedule: knownSchedule,
                                             matcher: store.matcher, handover: store.settings.dutyStart, calendar: .app)
            .flatMap { $0.end <= now ? $0 : nil }
        let next = DutyWorkbench.next(atOrAfter: active?.end ?? now, schedule: knownSchedule,
                                      matcher: store.matcher, handover: store.settings.dutyStart, calendar: .app)
        let taskDay = active?.day ?? today
        let tasks = store.liveTaskRecord(on: taskDay)
        let handoff = active ?? previous
        let canPrepareHandoff = handoff.map(allPlanRecipientsConfirmed) ?? false
        let todayTelemetry = telemetryNames(on: today)
        let tomorrowTelemetry = telemetryNames(on: today.adding(days: 1))

        VStack(alignment: .leading, spacing: DS.Space.s) {
            // Compact telemetry & next-handover info bar (replaces redundant separate cards)
            if todayTelemetry != nil || tomorrowTelemetry != nil {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                    Text("遥测").font(.caption).foregroundStyle(DS.Palette.textSecondary)
                    Text(todayTelemetry ?? "—").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                    if let tomorrowTelemetry {
                        Text("· 明日").font(.caption).foregroundStyle(DS.Palette.textSecondary)
                        Text(tomorrowTelemetry).font(.subheadline.weight(.medium)).foregroundStyle(DS.Palette.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
            }

            if let active {
                compactRow(icon: "clock.badge.checkmark", title: "当前值班时段",
                           value: "\(dutyStamp(active.start)) – \(dutyStamp(active.end))")
            } else if let first = tasks?.todo.first {
                compactRow(icon: "list.bullet.rectangle", title: "待办", value: first)
            } else if let next {
                compactRow(icon: "clock", title: "下次接班",
                           value: "\(dutyStamp(next.start)) · \(next.label)")
            }

            // Primary + secondary quick action pills on one clean row (stacks on accessibility text sizes)
            let actionLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: DS.Space.xs))
                : AnyLayout(HStackLayout(spacing: DS.Space.xs))
            actionLayout {
                if let handoff, canPrepareHandoff {
                    NavigationLink {
                        DutyHandoffView(window: handoff, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
                    } label: {
                        Label(active == nil ? "上一班交班卡" : "准备交班", systemImage: "list.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DS.Palette.accentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("today.workbench.handoff")
                } else {
                    NavigationLink {
                        PassPlanView()
                    } label: {
                        Label(store.passPlan.rows.isEmpty ? "导入数传计划" : "复核数传计划", systemImage: "paperplane")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DS.Palette.accentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("today.workbench.plan")
                }

                if let handoff, !canPrepareHandoff {
                    NavigationLink {
                        DutyHandoffView(window: handoff, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
                    } label: {
                        Label("交班卡", systemImage: "list.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
                            .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 1))
                            .foregroundStyle(DS.Palette.textPrimary)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("today.workbench.handoff")
                } else {
                    NavigationLink {
                        DayRosterView(day: today)
                    } label: {
                        Label("值班表", systemImage: "tablecells")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
                            .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.Palette.rim, lineWidth: 1))
                            .foregroundStyle(DS.Palette.textPrimary)
                    }
                    .buttonStyle(PressableStyle())
                }
            }

            // Conditional lightweight status alerts (only shown when action is needed)
            if let tasks, !tasks.todo.isEmpty {
                workLink("有 \(tasks.todo.count) 项本机清单未勾选", "checklist") {
                    DutyChecklistView(day: taskDay)
                }
            }
            if notificationStatus == .denied {
                workLink("系统通知已关闭 · 查看诊断", "bell.slash") { DiagnosticsView() }
            }
            if store.syncLooksBroken {
                workLink("排班同步可能过期 · 查看诊断", "exclamationmark.arrow.triangle.2.circlepath") { DiagnosticsView() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let status = await NotificationService.authorizationStatus()
            guard !Task.isCancelled else { return }
            notificationStatus = status
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.dutyWorkbench")
    }

    private func allPlanRecipientsConfirmed(in window: DutyWorkbench.Window) -> Bool {
        let rules = store.settings.passPlanOperators.filter { !$0.name.isEmpty }
        let skipped = Set(store.settings.passPlanSkipped)
        let groups = PassPlan.grouped(store.passPlan.rows, rules: rules, batchRoutes: store.passPlan.batchRoutes)
        guard !groups.contains(where: { $0.name == PassPlan.unassigned }) else { return false }
        let recipients = Set(groups.map(\.name)).subtracting(skipped)
        let verified = Set(DutyWorkbench.confirmed(store.passPlan.confirmedReceipts, in: window, now: Date()))
        return !recipients.isEmpty && recipients.isSubset(of: verified)
    }

    private func compactRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DS.Palette.accent)
            Text(title).font(.caption).foregroundStyle(DS.Palette.textSecondary)
            Text(value).font(.subheadline.weight(.medium))
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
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

private struct DutyChecklistView: View {
    let day: DayKey

    var body: some View {
        ScrollView { TaskChecklistCard(day: day).padding() }
            .appBackground()
            .navigationTitle("组别任务清单")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct DutyHandoffView: View {
    @EnvironmentObject private var store: AppStore
    @State private var memo = DutyHandoffMemo()
    @State private var savedMemo = DutyHandoffMemo()
    @State private var memoStatus: String?
    @State private var memoReady = false
    let window: DutyWorkbench.Window
    let personScope: String

    private var endDay: DayKey { DayKey(date: window.end, calendar: .app) }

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
            outstanding
            nextSection
            planSection
            confirmationSection
            if !AppAccountManager.shared.isExternalRestricted {
                wumindHandoffSection
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                AppSaveToolbarButton(isDisabled: !memoReady || memo.normalized == savedMemo,
                                     accessibilityID: "duty.handoff.save", action: { saveMemo(silent: false) })
            }
        }
        .navigationTitle("交班卡")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(window.day.description)|\(personScope)") { loadMemo() }
        .task(id: memo) {
            guard memoReady, memo.normalized != savedMemo else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            saveMemo(silent: true)
        }
        .onDisappear {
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
        let edited = store.passPlan.changesRecordedAt.flatMap { window.contains($0) && $0 <= now ? $0 : nil }
        let receipts = DutyWorkbench.confirmed(store.passPlan.confirmedReceipts, in: window, now: now)
        return Section {
            if let edited {
                Text("\(dutyStamp(edited)) · 本机会话记录到数传计划内容编辑")
                Text("仅当前这一批，不代表已发布、已送达或由谁编辑。").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("当前批次没有本班可确认的数传计划编辑记录。切换批次或重开 App 后的历史不在这里。")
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
            NavigationLink("查看数传计划") { PassPlanView() }
        } header: {
            Text("本班改过的计划")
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
            TextField("补记未完成事项", text: $memo.outstanding, axis: .vertical).lineLimit(1...4)
            TextField("补记本班计划变更", text: $memo.planChanges, axis: .vertical).lineLimit(1...4)
            TextField("补记接班核对异常", text: $memo.anomalies, axis: .vertical).lineLimit(1...4)
            if !memoReady {
                Button("重新读取本机记录", action: loadMemo)
            }
            if let memoStatus { Text(memoStatus).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("接班确认异常")
        } footer: {
            Text("手录仅供本机查看，不会替他人确认，不会发送给下一班或自动上传。")
        }
    }

    private var wumindHandoffSection: some View {
        Section {
            Button {
                let brief = buildInstantWeChatBrief()
                UIPasteboard.general.string = brief
                Haptics.success()
                ToastCenter.shared.show("已复制微信交班简报，可直接粘贴发送", style: .success)
            } label: {
                Label("一键生成并复制微信交班简报", systemImage: "doc.on.clipboard")
            }
            .accessibilityIdentifier("duty.handoff.copyBrief")

            Button {
                Haptics.tap()
                WuMindStore.shared.handoffDutyDraftToWuMind(handoffDraftText())
            } label: {
                Label("交给 WuMind 生成交班摘要", systemImage: "sparkles")
            }
            .accessibilityIdentifier("duty.handoff.wumind")
        } header: {
            Text("AI 辅助整理")
        } footer: {
            Text("「复制微信交班简报」完全在本地按事实汇总，零外发；「交给 WuMind」仅填入输入框作为草稿，由你确认后再发送。")
        }
    }

    private func buildInstantWeChatBrief() -> String {
        let activeMemo = memo.normalized
        let tasks = store.taskRecord(on: window.day)
        let openMeetings = store.myPendingWeeklyWorks().map(\.title)
        let workLogSummary = WorkLogStore.shared.handoverSummary(for: window.day, store: store)
        let input = DutyIntelligenceEngine.HandoverInput(
            shiftLabel: window.label,
            windowText: "\(dutyStamp(window.start)) ～ \(dutyStamp(window.end))",
            doneTasks: tasks?.done ?? [],
            todoTasks: tasks?.todo ?? [],
            outstandingMemo: activeMemo.outstanding,
            planChangesMemo: activeMemo.planChanges,
            anomaliesMemo: activeMemo.anomalies,
            workLogSummary: workLogSummary,
            myOpenMeetingItems: openMeetings
        )
        return DutyIntelligenceEngine.buildWeChatHandoverBrief(input)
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
        if !activeMemo.outstanding.isEmpty {
            lines.append("- 补记未完成事项：\(activeMemo.outstanding)")
        }
        if !activeMemo.planChanges.isEmpty {
            lines.append("- 本班计划变更：\(activeMemo.planChanges)")
        }
        if !activeMemo.anomalies.isEmpty {
            lines.append("- 接班核对异常：\(activeMemo.anomalies)")
        }
        let workLogSummary = WorkLogStore.shared.handoverSummary(for: window.day, store: store)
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
