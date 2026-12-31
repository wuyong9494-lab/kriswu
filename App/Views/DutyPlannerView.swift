import SwiftUI

@MainActor
struct DutyPlannerView: View {
    enum Page: String, CaseIterable {
        case timeline = "时间线", swap = "换班推演", handover = "交接稿", questions = "问班表"
    }

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase
    @State private var page: Page

    init(start: Page = .timeline) {
        _page = State(initialValue: start)
    }

    var body: some View {
        Group {
            if account.isExternalRestricted {
                Label("请使用值班账号查看", systemImage: "lock")
            } else {
                DutyPlannerSession(page: $page)
                    .privacySensitive()
                    .overlay { if phase == .background { DS.Palette.background.ignoresSafeArea() } }
                    .id("\(store.role.rawValue)-\(store.dutyAdminLoginID?.uuidString ?? "")-\(DutyPlannerDrafts.scope(store) ?? "local")")
            }
        }
        .appBackground()
        .navigationTitle("值班推演")
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
    }
}

@MainActor
private struct DutyPlannerSession: View {
    typealias Page = DutyPlannerView.Page
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var page: Page
    @State private var loaded: (stamp: String, passes: DutyPlanner.Passes, history: Bool)?

    private var menu: some View {
        Picker("值班助手", selection: $page) {
            ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("duty.planner.page")
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if typeSize >= .xxLarge { menu.pickerStyle(.menu) }
                else { menu.pickerStyle(.segmented) }
            }
            .padding(.horizontal).frame(minHeight: 52)
            TimelineView(.everyMinute) { context in
                content(now: max(context.date, Date()))
            }
        }
    }

    private func content(now: Date) -> some View {
        let history = store.passPlanHistory.first?.id.uuidString ?? ""
        let stamp = "\(store.passPlan.sourceID)-\(store.passPlan.revision)-\(store.passPlan.changesRecordedAt?.timeIntervalSince1970 ?? 0)-\(history)-\(DayKey(date: now, calendar: .app))-\(Calendar.app.timeZone.identifier)"
        let refresh = store.passPlan.rows.isEmpty && !history.isEmpty ? Int(now.timeIntervalSince1970 / 60) : 0
        let shifts = DutyPlannerSource.shifts(store: store, now: now)
        let stale = store.syncLooksBroken || store.pendingScheduleReview != nil || store.settings.syncState?.isFailure == true
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if AppStore.isDemo {
                    Label("演示数据 · 不写入个人记录", systemImage: "play.rectangle").foregroundStyle(DS.Palette.info)
                }
                if stale {
                    Label("班表同步异常或有变更待确认，以下仅供核对。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
                if shifts.isEmpty {
                    Label("交接时间无效，请检查值班设置。", systemImage: "clock.badge.exclamationmark")
                } else if let loaded, loaded.stamp == stamp {
                    switch page {
                    case .timeline:
                        DutyPlanTimeline(now: now, shifts: shifts, passes: loaded.passes, history: loaded.history)
                    case .swap:
                        DutyPlannerTrial(today: DayKey(date: now, calendar: .app))
                    case .handover:
                        if let current = shifts.first {
                            DutyPlannerHandover(now: now, current: current.day, passes: loaded.passes)
                        }
                    case .questions:
                        DutyPlannerQuestions(passes: loaded.passes)
                    }
                } else {
                    ProgressView("正在整理本机排班与数传计划")
                }
                HStack {
                    Image(systemName: "internaldrive")
                    if let last = store.settings.lastSync {
                        Text("班表同步 \(last.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("本机数据 · 未记录同步时间")
                    }
                }
                .foregroundStyle(.secondary).font(.footnote)
            }
            .padding()
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
            .id(page)
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: "\(stamp)-\(refresh)") {
            if let known = loaded, known.stamp == stamp {
                if !known.history || known.passes.batchDate.map({ now.timeIntervalSince($0) < 86_400 }) == true { return }
            }
            let batch = DutyPlannerSource.batch(store: store, now: now)
            let calendar = Calendar.app
            let result = await Task.detached(priority: .utility) { batch.parsed(at: now, calendar: calendar) }.value
            guard !Task.isCancelled, !AppAccountManager.shared.isExternalRestricted else { return }
            loaded = (stamp, result, batch.history)
        }
    }
}

@MainActor
private struct DutyPlanTimeline: View {
    private enum Horizon: Int, CaseIterable {
        case day = 24, three = 72, week = 168
        var title: String { self == .week ? "未来 7 天" : "\(rawValue) 小时" }
    }

    private enum Item: Identifiable {
        case shift(DutyPlanner.Shift), pass(DutyPlanner.Pass)
        var id: String {
            switch self {
            case .shift(let s): return "day-\(s.day)"
            case .pass(let p): return "pass-\(p.id)"
            }
        }
        var start: Date {
            switch self {
            case .shift(let s): return s.start
            case .pass(let p): return p.start
            }
        }
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var horizon: Horizon = .day
    @State private var review = false
    let now: Date
    let shifts: [DutyPlanner.Shift]
    let passes: DutyPlanner.Passes
    let history: Bool

    var body: some View {
        let end = now.addingTimeInterval(Double(horizon.rawValue) * 3600)
        let visible = shifts.filter { $0.end > now && $0.start < end }
        let circles = passes.between(now, end)
        let alerts = circles.filter { !$0.overlaps.isEmpty || $0.end == nil }
        let days = visible.filter { $0.needsReview }
        let items = ((review ? days : visible).map(Item.shift) + (review ? alerts : circles).map(Item.pass))
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let picker = Picker("查看范围", selection: $horizon) {
            ForEach(Horizon.allCases, id: \.self) { Text($0.title).tag($0) }
        }.accessibilityIdentifier("duty.planner.horizon")
        if typeSize >= .xxLarge { picker.pickerStyle(.menu) }
        else { picker.pickerStyle(.segmented) }

        VStack(alignment: .leading, spacing: 12) {
            Text("计划至 \(end.formatted(date: .abbreviated, time: .shortened))")
                .font(.subheadline).foregroundStyle(.secondary)
            DutyPlanStrip(start: now, end: end, shifts: visible, circles: circles)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                count("交接点", visible.filter { $0.start > now }.count)
                count("计划圈次", circles.count)
                count("待核对", days.count + alerts.count + passes.missingStart)
            }
            Divider()
            Toggle("仅看需核对的班次与圈次", isOn: $review)
                .font(.subheadline).tint(DS.Palette.accent)
            if history {
                Text("使用最近 24 小时内保存的历史批次，请核对原计划。").font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if passes.missingStart > 0 {
                Text("有 \(passes.missingStart) 条计划缺少可靠起始时间，未排入时间线。").font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if circles.isEmpty {
                Text("本机未载入此时段的有效数传计划。").font(.footnote).foregroundStyle(.secondary)
            }
        }.card(tint: DS.Palette.accent)

        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            NavigationLink { PassPlanView() } label: {
                Label("数传计划", systemImage: "antenna.radiowaves.left.and.right").frame(maxWidth: .infinity, minHeight: 44)
            }
            NavigationLink { DutyGlobeView() } label: {
                Label("三维地球", systemImage: "globe.asia.australia").frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
        if items.isEmpty {
            Text("此时段没有匹配的班次或圈次。").foregroundStyle(.secondary)
        }
        ForEach(items) { item in
            switch item {
            case .shift(let shift): dutyRow(shift)
            case .pass(let pass): passRow(pass)
            }
        }
    }

    private func count(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(value)").font(.title.weight(.semibold)).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func dutyRow(_ shift: DutyPlanner.Shift) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink {
                DayRosterView(day: shift.day)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(shift.start.formatted(date: .abbreviated, time: .shortened))  \(shift.start <= now ? "本班" : "交接")",
                          systemImage: shift.start <= now ? "clock.fill" : "clock")
                        .foregroundStyle(DS.Palette.accent).font(.subheadline.weight(.semibold))
                    HStack {
                        Text("遥测 · \(shift.coverage)").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    if let post = shift.personal { Text("我的岗位  \(post)").foregroundStyle(.secondary) }
                    if !shift.contradictions.isEmpty {
                        Text("岗位与休假重叠  " + shift.contradictions.joined(separator: "、")).foregroundStyle(DS.Palette.warning)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if shift.done > 0 || !shift.todo.isEmpty {
                Divider()
                NavigationLink {
                    DutyChecklistView(day: shift.day)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("待办 \(shift.todo.count) 项  ·  已勾选 \(shift.done) 项", systemImage: "checklist")
                        if let first = shift.todo.first { Text(first).lineLimit(2).foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.font(.subheadline)
            }
        }.card(tint: shift.needsReview ? DS.Palette.warning : nil)
    }

    private func passRow(_ pass: DutyPlanner.Pass) -> some View {
        let active = pass.start <= now && (pass.end ?? pass.start) > now
        let start = pass.start.formatted(date: .abbreviated, time: .shortened)
        let end = pass.end.map { $0.formatted(date: Calendar.app.isDate(pass.start, inSameDayAs: $0) ? .omitted : .abbreviated, time: .shortened) }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .foregroundStyle(active ? DS.Palette.success : DS.Palette.info)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(start) – \(end ?? "结束待核")").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                Text(pass.title).font(.body.weight(.medium))
                if active { Text("计划时段内").font(.subheadline).foregroundStyle(DS.Palette.success) }
                if !pass.overlaps.isEmpty {
                    Text(pass.overlaps.sorted().joined(separator: "、") + "时段重叠，请核对")
                        .font(.subheadline).foregroundStyle(DS.Palette.warning)
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 6)
    }
}

/// Two tracks use one time scale. The text list below repeats every event and warning.
private struct DutyPlanStrip: View {
    let start: Date
    let end: Date
    let shifts: [DutyPlanner.Shift]
    let circles: [DutyPlanner.Pass]

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let duration = max(1, end.timeIntervalSince(start))
                func position(_ date: Date) -> CGFloat {
                    size.width * CGFloat(max(0, min(1, date.timeIntervalSince(start) / duration)))
                }
                for y in [CGFloat(4), CGFloat(23)] {
                    let rect = CGRect(x: 0, y: y, width: size.width, height: 8)
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(.secondary.opacity(0.12)))
                }
                for shift in shifts {
                    let x = position(shift.start)
                    let rect = CGRect(x: x, y: 4, width: max(1, position(shift.end) - x - 2), height: 8)
                    let color = shift.needsReview ? DS.Palette.warning : DS.Palette.accent
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color.opacity(shift.published ? 0.78 : 0.25)))
                }
                for pass in circles {
                    let x = position(pass.start)
                    let warning = !pass.overlaps.isEmpty || pass.end == nil
                    let rect = CGRect(x: x, y: warning ? 18 : 21, width: max(2, position(pass.end ?? pass.start) - x),
                                      height: warning ? 18 : 12)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(warning ? DS.Palette.warning : DS.Palette.info))
                }
            }.frame(height: 38).accessibilityHidden(true)
            HStack {
                Text("上方班次 · 下方数传")
                Spacer()
                Text("橙色待核").foregroundStyle(DS.Palette.warning)
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}
