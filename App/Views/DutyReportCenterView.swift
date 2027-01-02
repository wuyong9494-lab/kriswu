import SwiftUI

/// Read-only reporting from the accepted roster. The existing day detail is
/// still the sole route for an authorised correction.
struct DutyReportCenterView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.dynamicTypeSize) private var type
    @State private var period: DutyReportPeriod = .month
    @State private var anchor: DayKey
    init(anchor: DayKey = .today) { _anchor = State(initialValue: anchor) }
    @State private var showTeam = false
    @State private var loaded = ""
    @State private var report: DutyReport?
    @State private var failed = false
    @State private var retry = 0
    @State private var session: DutyReportSession?

    private var allowed: Bool { !account.isExternalRestricted && !AppStore.isDemo }
    private var request: String {
        "\(allowed)-\(store.role.rawValue)-\(store.dataRevision)-\(period.rawValue)-\(anchor)-\(DayKey.today)-\(retry)"
    }

    var body: some View {
        let token = request
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if !allowed {
                    AppEmptyStateCard(icon: "lock", title: "工作档案仅供值班成员使用",
                                      message: AppStore.isDemo ? "请退出演示模式，使用本机已同步的班表。" : "请先登录值班账号。")
                } else {
                    periodControls
                    if loaded != token {
                        ProgressView("正在核对本机班表").frame(maxWidth: .infinity).padding()
                    } else if failed {
                        AppEmptyStateCard(icon: "exclamationmark.triangle", title: "未能生成档案", message: "请重新读取本机班表。",
                                          actionTitle: "重新读取") { retry += 1 }
                    } else if let report {
                        source(report)
                        if report.people.isEmpty {
                            AppEmptyStateCard(icon: "calendar", title: "本期没有可统计的班表",
                                              message: "可切换日期，或在「今天」下拉同步。未发布和未来日期不参与统计。")
                        } else {
                            sections(report)
                        }
                    }
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .appBackground()
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("工作档案")
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .task(id: token) { await load(token) }
        .sheet(item: $session) { item in
            DutyReportEditor(session: item)
        }
    }

    @MainActor private func load(_ token: String) async {
        guard allowed else { report = nil; loaded = ""; return }
        let (window, date, today) = (period, anchor, DayKey.today)
        let (published, roster, matcher, forced) = (store.publishedDays, store.roster, store.matcher, store.rotationMembers)
        let job = Task.detached(priority: .userInitiated) {
            try DutyReport.build(period: window, anchor: date, today: today, published: published,
                                 roster: roster, matcher: matcher, forced: forced, calendar: .app)
        }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled, token == request else { return }
            report = result
            failed = false
            loaded = token
        } catch {
            guard !Task.isCancelled, token == request else { return }
            report = nil
            failed = true
            loaded = token
        }
    }

    private var periodPicker: some View {
        Picker("统计周期", selection: $period) {
            ForEach(DutyReportPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .accessibilityIdentifier("duty.report.period")
    }

    private var periodControls: some View {
        VStack(spacing: DS.Space.s) {
            if type.isAccessibilitySize { periodPicker.pickerStyle(.menu) }
            else { periodPicker.pickerStyle(.segmented) }
            HStack(spacing: DS.Space.xs) {
                Button { anchor = period.offset(anchor, -1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(anchor.year < 1901)
                .accessibilityLabel("上一期")
                DatePicker("定位日期", selection: Binding(
                    get: { min(Date(), anchor.date(calendar: .app, hour: 12)) },
                    set: { anchor = DayKey(date: $0, calendar: .app) }
                ), in: ...Date(), displayedComponents: .date)
                .environment(\.calendar, Calendar.app)
                .environment(\.timeZone, Calendar.app.timeZone)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                Button { anchor = period.offset(anchor, 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(period.offset(anchor, 1) > .today)
                .accessibilityLabel("下一期")
            }
        }
    }

    private func source(_ report: DutyReport) -> some View {
        let revision = store.dataRevision
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(report.dateSpan, systemImage: "calendar")
                .font(.headline.monospacedDigit()).padding(.bottom, 6)
            ProgressView(value: Double(report.days.count), total: Double(max(1, report.expected.count)))
                .tint(report.days.count == report.expected.count ? DS.Palette.success : DS.Palette.info)
                .accessibilityHidden(true)
            DisclosureGroup(report.coverage) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    if let date = store.settings.lastSync {
                        Text("最近同步 " + date.formatted(date: .abbreviated, time: .shortened))
                    } else { Text("本机班表没有同步时间") }
                    Text("按已发布班表、人员档案、历史规则与手动纠正计算。上班天数按统计规则折算，未核实打卡或任务完成情况。")
                    Text("工作量含日常、遥测、值班调休、出差。普通工作日未排岗位可按规则计日常。")
                    if report.expected.count > report.days.count {
                        let available = Set(report.days)
                        Text("未发布 " + report.expected.filter { !available.contains($0) }.map(\.description).joined(separator: "、"))
                    }
                }.font(.footnote).foregroundStyle(.secondary).padding(.top, DS.Space.xs)
            }.font(.subheadline)
            if store.pendingScheduleReview != nil || store.syncLooksBroken || store.settings.syncState?.isFailure == true {
                Label("当前使用上次保留的班表，请先核对「今天」的同步状态。", systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(DS.Palette.warning).font(.footnote)
            }
            if store.canEdit, let month = report.monthly {
                if let login = store.dutyAdminLoginID {
                    NavigationLink {
                        DutyMonthAudit(current: month, revision: revision, login: login).id(month.id)
                    } label: {
                        HStack {
                            Label("保存与对比同月版本", systemImage: "doc.on.doc")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote)
                        }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }.accessibilityIdentifier("duty.month.open")
                } else {
                    Label("重新以管理员身份登录后可保存和对比月结版本。", systemImage: "lock")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if report.unknownHolidays {
                Text("部分年份暂缺节假日日历。工作日按现有规则估算，假期指标暂不显示。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
        }
        .card()
    }

    @ViewBuilder private func sections(_ report: DutyReport) -> some View {
        if store.role != .manager {
            Picker("查看范围", selection: $showTeam) {
                Text("我的档案").tag(false)
                Text("全员对比").tag(true)
            }.pickerStyle(.segmented)
        }
        if showTeam || store.role == .manager {
            DutyReportGrid(report: report)
        } else if let name = store.myRosterName, let member = report.members[name] {
            DutyReportProfile(report: report, member: member, personal: true, onCompose: { session = $0 })
                .id(name + loaded)
        } else {
            AppEmptyStateCard(icon: "person.crop.circle.badge.questionmark", title: "本期未匹配到我的排班",
                              message: "请在设置核对姓名与别名，或切换到有排班的日期。",
                              actionTitle: "查看全员对比") { showTeam = true }
        }
    }
}

struct DutyReportProfile: View {
    let report: DutyReport
    let member: DutyReport.Member
    let personal: Bool
    var onCompose: ((DutyReportSession) -> Void)?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var type

    private var person: PersonWorkload { member.summary }
    var body: some View {
        let rows = report.months(for: member)
        VStack(alignment: .leading, spacing: DS.Space.m) {
            identity
            if personal, store.role != .manager, store.myRosterName == person.name, let onCompose {
                DutyReportComposer(report: report, member: member, onCompose: onCompose)
            }
            previous
            DutyReportComparison(report: report, member: member)
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("逐月核对").font(.headline)
                Text("横条表示本月工作量占纳入统计日期的比例。").font(.footnote).foregroundStyle(.secondary)
                ForEach(rows) { month in
                    DutyReportMonthView(month: month, member: member, days: report.expected,
                                        published: Set(report.days), known: !report.unknownHolidays, expanded: rows.count == 1)
                }
            }.card()
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Avatar(name: person.name, size: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(person.name).font(.title3.bold())
                    Text(member.roleNames).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
                figure("工作量", person.workDays)
                figure("上班天数", person.presentDays)
                figure("遥测", person.dutyDays)
            }
            if !report.unknownHolidays {
                Text("遥测中节假日 \(person.holidayDutyDays) 次 · 节假日上班 \(person.holidayWorkedDays) 天")
                    .font(.subheadline).foregroundStyle(DS.Palette.accent)
            }
            Divider()
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(member.activeRange)
                Text("纳入 \(member.covered)")
                Text("班表有记录 \(member.individuallyAssigned) 天 · 最长连续上班 \(member.longest) 天")
                if person.blankWorkDays > 0 {
                    Text("未排岗位但计日常 \(person.blankWorkDays) 天").foregroundStyle(DS.Palette.warning)
                }
                if member.dates.count < report.days.count {
                    Text("有 \(report.days.count - member.dates.count) 个已发布日未纳入，可能涉及在岗日期、角色或手动排除。")
                }
            }.font(.footnote).foregroundStyle(.secondary)
            NavigationLink {
                WorkloadDetailView(name: person.name, days: report.days)
            } label: {
                Label("核对每天的原班表与计算依据", systemImage: "list.bullet.rectangle")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }
        }.card(tint: DS.Palette.accent)
    }

    private func figure(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(value)).font(.title.bold().monospacedDigit())
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var previous: some View {
        let prior = report.previous
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("上期对照").font(.headline)
            Text(prior.title).font(.footnote).foregroundStyle(.secondary)
            if let old = prior.people[person.name] {
                let count = prior.covered(old)
                let equal = count == member.dates.count && count == report.expected.count && count == prior.expected.count
                Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 9) {
                    GridRow {
                        Text("指标")
                        Text("上期")
                        Text("本期")
                        if equal && !type.isAccessibilitySize { Text("变化") }
                    }.foregroundStyle(.secondary)
                    ForEach([DutyWorkloadMetric.work, .present, .duty, .regular, .trip]) { key in
                        if let a = key.value(old, rest: [:]), let b = key.value(person, rest: [:]) {
                            GridRow {
                                Text(key.rawValue)
                                Text(String(a))
                                Text(String(b))
                                if equal && !type.isAccessibilitySize {
                                    Text(b > a ? "+\(b - a)" : String(b - a)).foregroundStyle(DS.Palette.accent)
                                }
                            }
                        }
                    }
                }.font(.subheadline.monospacedDigit())
                if !equal {
                    Text("上期纳入 \(count) / \(prior.expected.count) 天，本期 \(member.dates.count) / \(report.expected.count) 天。统计天数不同或覆盖不全，仅列实际汇总。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("上期没有可比班表").font(.subheadline).foregroundStyle(.secondary)
            }
        }.card()
    }
}
