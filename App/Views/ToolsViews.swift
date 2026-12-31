import Charts
import SwiftUI

// MARK: - 换班助手 2.0

/// 想把某天的班换出去：默认定位到下一个未来班次，支持 30 天内班次快选与任意日期选择，
/// 实时计算双向互换方案、负荷预警、一键复制/发微信/WuMind润色/记入账本。
struct SwapHelperView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedDay: DayKey
    @State private var fallbackPost: String = ""
    @State private var selectedReturnDays: [String: DayKey?] = [:]

    init(day: DayKey) {
        _selectedDay = State(initialValue: day)
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: { selectedDay.date(calendar: .app, hour: 12) },
            set: { newDate in
                let d = DayKey(date: newDate, calendar: .app)
                if d != selectedDay {
                    Haptics.select()
                    selectedDay = d
                    selectedReturnDays = [:]
                }
            }
        )
    }

    /// 未来 30 天内我已排到实际岗位的日期（不含休息/请假/出差）
    private var upcomingWorkDays: [(day: DayKey, post: String)] {
        let today = DayKey.today
        return (0...30).compactMap { offset in
            let d = today.adding(days: offset)
            guard let raw = store.shift(on: d), !DayRules.posts(raw, matcher: store.matcher).isEmpty else { return nil }
            return (d, store.matcher.displayName(raw))
        }
    }

    private var selectableFallbackPosts: [String] {
        ["组A", "组B", "组C", "组D", "组E", "遥测", "调度"]
    }

    var body: some View {
        let today = DayKey.today
        let rawMyPost = store.shift(on: selectedDay) ?? ""
        let hasAssignedPost = !DayRules.posts(rawMyPost, matcher: store.matcher).isEmpty
        let effectivePost = hasAssignedPost ? rawMyPost : fallbackPost
        let postDisplay = store.matcher.displayName(effectivePost)
        let isToday = selectedDay == today
        let isPast = selectedDay < today
        let isUnpublished = !store.publishedDays.isEmpty && !store.publishedDays.contains(selectedDay)

        let candidates: [SwapCandidate] = effectivePost.isEmpty ? [] : SwapFinder.candidates(
            day: selectedDay,
            myPost: effectivePost,
            mine: store.mySchedule,
            roster: store.roster,
            records: store.settings.swapRecords,
            matcher: store.matcher,
            isMe: store.isMe,
            calendar: .app,
            today: today,
            publishedDays: store.publishedDays,
            profiles: Array(store.settings.profiles.values),
            sitePeople: store.settings.sitePeople
        )
        let recentDays = (-29...0).map { today.adding(days: $0) }
        let fairness = WorkloadBalance.analyze(roster: store.roster, days: recentDays, matcher: store.matcher, tolerance: 3, calendar: .app)
        let fairnessDiffByName = Dictionary(uniqueKeysWithValues: fairness.rows.map { ($0.name, $0.diff) })
        let restBalanceByName = store.settings.restBalance.mapValues(Double.init)
        let ranked: [DutyIntelligenceEngine.SwapAdvice] = DutyIntelligenceEngine.recommendSwaps(
            day: selectedDay,
            myPostDisplay: postDisplay,
            candidates: candidates,
            roster: store.roster,
            matcher: store.matcher,
            topCount: max(candidates.count, 1),
            fairnessDiffByName: fairnessDiffByName,
            restBalanceByName: restBalanceByName
        )
        let eligibleNames = Set(candidates.map(\.name))
        let myNames = Set(store.roster.keys.filter { store.isMe($0) })
        let ineligibleReasons = effectivePost.isEmpty ? [] : DutyIntelligenceEngine.explainIneligibleSwapColleagues(
            day: selectedDay,
            roster: store.roster,
            eligibleNames: eligibleNames,
            excludeNames: myNames,
            matcher: store.matcher,
            calendar: .app
        )

        List {
            // 1. 换班日期与班次选择器
            Section {
                if !upcomingWorkDays.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("快选未来 30 天我的班次")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(upcomingWorkDays, id: \.day) { item in
                                    let active = item.day == selectedDay
                                    let isTodayChip = item.day == today
                                    Button {
                                        Haptics.select()
                                        withAnimation(DS.Motion.snappy) {
                                            selectedDay = item.day
                                            selectedReturnDays = [:]
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(isTodayChip ? "今天 · \(item.day.month)/\(item.day.day)" : "\(item.day.month)/\(item.day.day) \(item.day.weekdayText)")
                                                .font(.caption2.weight(.semibold))
                                            Text(item.post)
                                                .font(.caption.weight(.bold))
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken,
                                                    in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                                        .foregroundStyle(active ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("duty.swap.dayChip.\(item.day.description)")
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }

                DatePicker(
                    "选择换班日期",
                    selection: dateBinding,
                    in: today.date(calendar: .app, hour: 0)...,
                    displayedComponents: .date
                )
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .accessibilityIdentifier("duty.swap.datePicker")

                if hasAssignedPost {
                    LabeledContent("我的班次", value: postDisplay)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("该日暂未分配岗位")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("预选岗位以提前沟通")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(selectableFallbackPosts, id: \.self) { p in
                                    let active = fallbackPost == p
                                    Button {
                                        Haptics.select()
                                        fallbackPost = p
                                    } label: {
                                        Text(p)
                                            .font(.caption.weight(active ? .bold : .medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                                            .foregroundStyle(active ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                LabeledContent("可替班人选", value: "\(ranked.count) 人")
            } header: {
                Text("选择要换出去的班")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if isToday || isPast {
                        Text("⚠️ 今天可能已开始值班，建议点上方日期条切换到明天或后续班次。")
                            .foregroundStyle(DS.Palette.warning)
                    }
                    if isUnpublished {
                        Text("ℹ️ 该日官网尚未正式发布排班，以下按近期在岗成员供提前预约沟通。")
                            .foregroundStyle(DS.Palette.info)
                    }
                    Text("自动排除当日在班/调休/请假/出差/未入职/领导及刚值完遥测的休息期；"
                         + (WorkloadCounter.isDuty(postDisplay) ? "遥测严格校验资历且前后连班无冲突；" : "")
                         + (postDisplay.contains("调度") ? "调度优先匹配值过调度的同事；" : "")
                         + "综合欠班、双向互换与近 30 天负荷统一排序。")
                }
            }

            // 2. 统一智能排序候选列表（Top 3 带金色最优推荐徽标，彻底消除双列表重复）
            if store.roster.isEmpty {
                Section {
                    AppEmptyStateCard(
                        icon: "person.2",
                        title: "还没有全员排班数据",
                        message: "同步一次全员排班即可智能推荐可替班同事。"
                    )
                    SyncNowButton(source: "找人换班")
                }
            } else if effectivePost.isEmpty {
                Section {
                    Text("上方选择一个预演岗位（例如「遥测」或「组A」），即可提前筛选可替班同事。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if ranked.isEmpty {
                Section {
                    AppEmptyStateCard(
                        icon: "person.crop.circle.badge.exclamationmark",
                        title: "\(selectedDay.dateText) 暂无合适人选",
                        message: "可能当日大家都有岗位、请假出差或处于遥测休息期，可尝试切换其他日期。"
                    )
                }
            } else {
                Section {
                    ForEach(ranked) { advice in
                        swapCandidateCard(advice: advice, postDisplay: postDisplay)
                    }
                } header: {
                    Text("推荐替班人选（共 \(ranked.count) 人 · 综合欠班/互换/30天均衡）")
                }
                .accessibilityIdentifier("duty.swap.recommendations")
            }

            if !ineligibleReasons.isEmpty {
                Section {
                    DisclosureGroup("暂不适合换班的同事及原因（\(ineligibleReasons.count) 人）") {
                        ForEach(ineligibleReasons) { item in
                            HStack {
                                Text(item.name).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(item.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section {
                NavigationLink { SwapLedgerView() } label: {
                    Label("打开换班账本", systemImage: "book.closed")
                }
                NavigationLink { RulesExplainView() } label: {
                    Label("查看换班与休息规则说明", systemImage: "text.book.closed")
                }
            }
        }
        .appList()
        .navigationTitle("找人换班")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if fallbackPost.isEmpty {
                fallbackPost = "组A"
            }
        }
    }

    @ViewBuilder
    private func swapCandidateCard(advice: DutyIntelligenceEngine.SwapAdvice, postDisplay: String) -> some View {
        let c = advice.candidate
        let chosenReturn: DayKey? = {
            if let explicit = selectedReturnDays[c.name] {
                // A roster refresh can invalidate a previously selected day.
                return explicit.flatMap { c.returnDays.contains($0) ? $0 : nil }
            }
            return c.returnDays.first
        }()
        let returnPost = chosenReturn.flatMap { store.roster[c.name]?[$0].map(store.matcher.displayName) }
        let message = DutyIntelligenceEngine.buildSwapMessage(
            day: selectedDay,
            myPostDisplay: postDisplay,
            candidateName: c.name,
            returnDay: chosenReturn,
            returnPostDisplay: returnPost
        )

        let recordAction = SwapLedger.registration(day: selectedDay, person: c.name,
                                                   returning: chosenReturn, records: store.settings.swapRecords)

        VStack(alignment: .leading, spacing: 8) {
            // 头部：点击头像/名字查看对方排班
            NavigationLink {
                MemberScheduleView(name: c.name)
            } label: {
                HStack(spacing: 10) {
                    Avatar(name: c.name, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(c.name)
                                .font(DS.Font.headline)
                                .foregroundStyle(.primary)
                            if advice.isTopPick {
                                Label("最优推荐", systemImage: "star.fill")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color.orange)
                            }
                            Text(c.thatDay)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("近30天 \(c.recentWork)天班 · \(c.recentDutyCount)次遥测")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text("\(advice.matchScore)%")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(advice.isTopPick ? DS.Palette.accent : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((advice.isTopPick ? DS.Palette.accentSoft : DS.Palette.surfaceSunken), in: Capsule())
                }
            }
            .buttonStyle(.plain)

            // 推荐理由 & 连班预警
            HStack(spacing: 6) {
                Text(advice.summaryReason)
                    .font(.caption)
                    .foregroundStyle(c.owesMe > 0 ? DS.Palette.success : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if let warning = advice.streakWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Palette.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(DS.Palette.warning.opacity(0.14), in: Capsule())
            }

            if let requested = selectedReturnDays[c.name] ?? nil, !c.returnDays.contains(requested) {
                Label("原选还班日已不可用，请核对后重新选择。", systemImage: "calendar.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if let chosenReturn, store.settings.swapRecords.contains(where: {
                $0.day == chosenReturn && $0.person != c.name && !$0.settled
            }) {
                NavigationLink { SwapLedgerView() } label: {
                    Label("还班日另有未结清记录，先核对账本", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
            }
            // 双向互换日芯片选择器
            if !c.returnDays.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("选定互换还班日（点选实时更新话术）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let isOneWay = chosenReturn == nil
                            Button {
                                Haptics.select()
                                selectedReturnDays[c.name] = .some(nil)
                            } label: {
                                Text("单向记账")
                                    .font(.caption2.weight(isOneWay ? .bold : .medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(isOneWay ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                                    .foregroundStyle(isOneWay ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)

                            ForEach(c.returnDays, id: \.self) { rDay in
                                let active = chosenReturn == rDay
                                let rPost = store.roster[c.name]?[rDay].map(store.matcher.displayName) ?? ""
                                Button {
                                    Haptics.select()
                                    selectedReturnDays[c.name] = .some(rDay)
                                } label: {
                                    Text("\(rDay.month)/\(rDay.day) \(rDay.weekdayText)" + (rPost.isEmpty ? "" : " \(rPost)"))
                                        .font(.caption2.weight(active ? .bold : .medium))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                                        .foregroundStyle(active ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // 话术预览框
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.88))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)

            // 统一操作栏
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = message
                        Haptics.success()
                        ToastCenter.shared.show("已复制换班话术，去微信发给\(c.name)", style: .success)
                    } label: {
                        Label("复制话术", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    ShareLink(item: message) {
                        Label("发给同事", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !AppAccountManager.shared.isExternalRestricted {
                        Button {
                            Haptics.tap()
                            let prompt = "请帮我将下面这段换班请求润色得更礼貌自然、简明不客套（只输出最终微信消息）：\n\n\(message)"
                            WuMindStore.shared.handoffDutyDraftToWuMind(prompt)
                        } label: {
                            Label("Yong润色", systemImage: "sparkles")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("duty.swap.wumind.\(c.name)")
                    }

                    Group {
                        switch recordAction {
                        case .unchanged:
                            Label("已记账", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                        case .conflict:
                            NavigationLink("核对原记录") { SwapLedgerView() }
                        case let .reschedule(previous):
                            let old = previous?.description ?? "未安排"
                            let new = chosenReturn?.description ?? "未安排"
                            ConfirmButton(title: "更改还班", message: "与\(c.name)的还班日从\(old)改为\(new)。原换出日不变。", role: nil) {
                                recordSwap(candidate: c.name, postDisplay: postDisplay, returnDay: chosenReturn,
                                           returnPost: returnPost, expected: recordAction)
                            }
                        case .insert:
                            Button {
                                recordSwap(candidate: c.name, postDisplay: postDisplay, returnDay: chosenReturn,
                                           returnPost: returnPost, expected: recordAction)
                            } label: { Label("记入账本", systemImage: "book.closed") }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }

    private func recordSwap(candidate: String, postDisplay: String, returnDay: DayKey?, returnPost: String?,
                            expected: SwapLedger.Registration) {
        var records = store.settings.swapRecords
        guard SwapLedger.register(day: selectedDay, person: candidate, post: postDisplay.isEmpty ? "班" : postDisplay,
                                  returning: returnDay, returnPost: returnPost, expected: expected, into: &records) else {
            ToastCenter.shared.show("账本已有变动，请重新核对", style: .error)
            return
        }
        store.settings.swapRecords = records
        Haptics.success()
        ToastCenter.shared.show(returnDay == nil ? "已记录代班，待还 1 天" : "换出与还班已成对记录", style: .success)
    }
}

// MARK: - 换班账本 2.0

/// 谁替我上过班、我替谁上过班：支持按「未还清 / 全部」筛选、单条结清/撤回与互换记账。
struct SwapLedgerView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var lookup = ""
    @EnvironmentObject private var store: AppStore
    @State private var adding = false
    @State private var removal: SwapRecord?
    @State private var filter: Filter = .unsettled

    enum Filter: String, CaseIterable, Identifiable {
        case unsettled = "未还清"
        case all = "全部记录"
        var id: String { rawValue }
    }

    var body: some View {
        let records = store.settings.swapRecords
        let balances = SwapLedger.balances(records).filter { $0.value != 0 }
            .sorted { (abs($0.value), $1.key) > (abs($1.value), $0.key) }
        let term = lookup.trimmingCharacters(in: .whitespacesAndNewlines)
        let shownRecords = records.filter {
            (filter == .all || !$0.settled) &&
            (term.isEmpty || $0.summary.localizedCaseInsensitiveContains(term) || $0.day.description.contains(term))
        }
        let balanceLayout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))

        List {
            if !records.isEmpty {
                Section {
                    if balances.isEmpty {
                        Label("所有换班班次已结清", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(DS.Palette.success)
                    }
                    ForEach(balances, id: \.key) { name, value in
                        balanceLayout {
                            HStack {
                                Avatar(name: name, size: 28)
                                Text(name).font(DS.Font.headline)
                            }
                            if textSize < .xxLarge { Spacer() }
                            Text(value > 0 ? "欠你 \(value) 天" : "你欠 \(-value) 天")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(value > 0 ? DS.Palette.success : Color.orange)
                            ConfirmButton(title: "还清", message: "和\(name)之间的换班记录都标成已还清。", role: nil) { settle(name) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                } header: {
                    Text("待还班次")
                } footer: {
                    Text("左滑撤销，右滑结清。关联的换出与还班会一起更新。旧明细请手动核对。")
                }
            }

            Section {
                Picker("记录筛选", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .adaptiveChoiceStyle()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                if !records.isEmpty {
                    TextField("搜换班人或日期", text: $lookup)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if shownRecords.isEmpty && !term.isEmpty {
                    Button("没有匹配的换班记录，清除筛选") { lookup = ""; filter = .all }
                } else if shownRecords.isEmpty {
                    AppEmptyStateCard(
                        icon: "book",
                        title: records.isEmpty ? "还没有换班记录" : "暂无未还清记录",
                        message: records.isEmpty ? "同步发现的换班和手动记录会显示在这里。" : "切到「全部记录」可查看历史已还清条目。"
                    )
                }
                ForEach(shownRecords) { r in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(r.day.dateText).font(.subheadline.bold())
                                if r.manual { Chip(text: r.transactionID == nil ? "手动" : "换班助手", color: .secondary) }
                                if r.settled { Chip(text: "已还清", color: DS.Palette.success) }
                            }
                            if let id = r.transactionID, let related = records.first(where: { $0.transactionID == id && $0.id != r.id }) {
                                Text("关联日期 · " + related.day.description).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(r.summary)
                                .font(.subheadline)
                                .foregroundStyle(r.settled ? .secondary : .primary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            toggleSettled(r.id)
                        } label: {
                            Image(systemName: r.settled ? "arrow.uturn.backward.circle" : "checkmark.circle")
                                .font(.title3)
                                .foregroundStyle(r.settled ? Color.secondary : DS.Palette.success)
                                .accessibilityLabel(r.settled ? "标为未还清" : "标为已还清")
                        }
                        .buttonStyle(.plain)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            toggleSettled(r.id)
                        } label: {
                            Label(r.settled ? "标为未还" : "标为已还", systemImage: r.settled ? "arrow.uturn.backward" : "checkmark")
                        }
                        .tint(r.settled ? .orange : .green)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            removal = r
                        } label: {
                            Label("撤销", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("明细记录（\(shownRecords.count)）")
            }
        }
        .appList()
        .navigationTitle("换班账本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("手动记一笔", systemImage: "plus") }
                    .accessibilityIdentifier("duty.swap.add")
            }
        }
        .sheet(isPresented: $adding) { AddSwapView() }
        .alert(item: $removal) { record in
            let count = SwapLedger.relatedIDs(record.id, in: records).count
            return Alert(title: Text("撤销换班记录？"),
                         message: Text("与\(record.person)的这笔换班将撤销 \(count) 条明细。"),
                         primaryButton: .destructive(Text("撤销")) { deleteRecord(record.id) },
                         secondaryButton: .cancel(Text("取消")))
        }
    }

    private func settle(_ name: String) {
        var records = store.settings.swapRecords
        for i in records.indices where records[i].person == name { records[i].settled = true }
        store.settings.swapRecords = records
        Haptics.success()
    }

    private func toggleSettled(_ id: UUID) {
        var records = store.settings.swapRecords
        SwapLedger.toggleSettled(id, in: &records)
        store.settings.swapRecords = records
        Haptics.tap()
    }

    private func deleteRecord(_ id: UUID) {
        var records = store.settings.swapRecords
        SwapLedger.cancel(id, in: &records)
        store.settings.swapRecords = records
    }
}

private struct AddSwapView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var person = ""
    @State private var swapMode: Int = 1   // 1 = 我替他, -1 = 他替我, 0 = 当天互换两清
    @State private var customPost = ""
    @FocusState private var editingPerson: Bool

    private var cleanName: String { person.trimmingCharacters(in: .whitespacesAndNewlines) }

    private let commonPosts = ["", "遥测", "调度", "组A", "组B", "组C", "组D", "组E"]

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("日期", selection: $date, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                HStack {
                    TextField("同事名字", text: $person)
                        .focused($editingPerson)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { editingPerson = false }
                        .accessibilityIdentifier("duty.swap.person")
                    if !store.roster.isEmpty {
                        Menu {
                            ForEach(store.roster.keys.filter { !store.isMe($0) }
                                .sorted { $0.compare($1, locale: Locale(identifier: "zh_CN")) == .orderedAscending }, id: \.self) { name in
                                Button(name) { person = name; editingPerson = false }
                            }
                        } label: {
                            Image(systemName: "person.crop.circle.badge.plus").accessibilityLabel("从名单里选")
                        }
                    }
                }
                Picker("岗位", selection: $customPost) {
                    Text("自动按当日排班").tag("")
                    ForEach(commonPosts.dropFirst(), id: \.self) { p in
                        Text(p).tag(p)
                    }
                }
                Picker("换班类型", selection: $swapMode) {
                    Text("我替他上了班（他欠我 1 天）").tag(1)
                    Text("他替我上了班（我欠他 1 天）").tag(-1)
                    Text("当天互换岗位（两清）").tag(0)
                }
                .pickerStyle(.inline)
                if !cleanName.isEmpty {
                    Section("记账预览") {
                        let day = DayKey(date: date, calendar: .app)
                        let post = customPost.isEmpty ? (store.shift(on: day).map(store.matcher.displayName) ?? "班") : customPost
                        LabeledContent(day.dateText, value: post)
                        if store.isMe(cleanName) {
                            Label("姓名与本人相同，请核对后再记账。", systemImage: "person.crop.circle.badge.exclamationmark")
                                .foregroundStyle(DS.Palette.warning)
                        } else {
                            Text(swapMode == 0 ? "与 \(cleanName) 当天两清" : swapMode == 1 ? "\(cleanName) 欠我 1 天" : "我欠 \(cleanName) 1 天")
                                .font(.headline)
                        }
                    }
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("手动记一笔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    AppSaveToolbarButton(isDisabled: cleanName.isEmpty,
                                         accessibilityID: "duty.swap.save") {
                        let day = DayKey(date: date, calendar: .app)
                        let name = person.trimmingCharacters(in: .whitespacesAndNewlines)
                        let post = customPost.isEmpty ? (store.shift(on: day).map(store.matcher.displayName) ?? "班") : customPost
                        var records = store.settings.swapRecords
                        records.append(SwapRecord(
                            day: day,
                            person: name,
                            myOld: post,
                            myNew: post,
                            effect: swapMode,
                            settled: swapMode == 0,
                            manual: true
                        ))
                        records.sort { ($0.day, $0.detected) > ($1.day, $1.detected) }
                        store.settings.swapRecords = records
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 全年统计

struct YearStatsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var year = DayKey.today.year
    @State private var query = ""
    @State private var order = DutyWorkloadOrder()
    @State private var file: DutyCSVFile?
    @State private var report: AppStore.Workload?

    private func changeYear(_ delta: Int) {
        report = nil
        file = nil
        year += delta
    }

    var body: some View {
        let report = self.report ?? AppStore.Workload(days: [], people: [], text: "")
        let matches = order.members(report.people, store: store, query: query)
        List {
            Section {
                PeriodPager(title: "\(String(year))年全年", canGoForward: year < DayKey.today.year,
                            back: { changeYear(-1) }, forward: { changeYear(1) })
                if let file {
                    ShareLink(item: file, preview: SharePreview(file.name)) { Label("导出表格（Excel 能打开）", systemImage: "tablecells") }
                }
                NavigationLink { YearSummaryView(year: year) } label: {
                    Label("我的 \(String(year)) 年度总结（可存图片）", systemImage: "star.circle")
                }
                NavigationLink { DutyTrendPanel(year: year) } label: {
                    Label("月度与季度趋势", systemImage: "chart.xyaxis.line")
                }
                .accessibilityIdentifier("stats.periodTrend")
                NavigationLink { MultiYearStatsView() } label: {
                    Label("历年对比", systemImage: "calendar.badge.clock")
                }
                Button {
                    Task { await store.readHistory(since: year) }
                } label: {
                    HStack {
                        Text("从电脑版网页读取 \(store.historyLabel(since: year))的全员排班")
                        if store.isReadingDesktop { Spacer(); DSSpinner() }
                    }
                }
                .disabled(store.isReadingDesktop || !store.canSync)
                if let message = store.settings.desktopRosterMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                if self.report == nil {
                    SkeletonRows(rows: 3)
                } else if report.days.isEmpty {
                    Text("这一年还没有全员排班数据。")
                } else {
                    ExpandableText(text: "统计 \(report.days.first!.dateText) – \(report.days.last!.dateText) 共 \(report.days.count) 天（只算到今天），规则和每月统计一样。前面缺的月份点上面的按钮，用电脑版「值班查看」一周周往前翻着读（翻几十周要 1–2 分钟，读的时候别离开 App）。")
                }
            }
            GroupAttendanceSection(people: report.people, days: report.days, query: query, scope: "year.rotation")
            if !report.people.isEmpty {
                Section {
                    DutyWorkloadSortBar(order: $order, people: report.people, count: matches.count, scope: "year.all")
                    if matches.isEmpty {
                        Button("清除搜索") { query = "" }
                    }
                    ForEach(Array(matches.enumerated()), id: \.element.name) { index, person in
                        DutyWorkloadMemberRow(person: person, order: order, days: report.days,
                                              scope: "year.all", index: index)
                    }
                } footer: {
                    if !query.isEmpty {
                        Text("筛选出 \(matches.count) / \(report.people.count) 人，导出仍包含全员。")
                    }
                }
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, prompt: "按姓名或拼音筛选成员")
        .navigationTitle("全年统计")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(year)-\(store.dataRevision)-\(DayKey.today)") {
            self.report = nil
            file = nil
            let r = await store.workloadInBackground(year: year, month: nil)
            guard !Task.isCancelled else { return }
            self.report = r
            if !r.days.isEmpty {
                file = DutyCSVFile(name: "工作量\(year)年全年.csv", contents: .workload(r.people, store.settings.restBalance))
            }
        }
    }
}

// MARK: - 遥测轮转雷达（异步计算，分线感知）

struct DutyForecastView: View {
    var embedded: Bool = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var onlyPublished = false
    @State private var forecastList: [DutyForecast]? = nil
    @State private var myTurn: AppStore.DutyTurn? = nil

    var body: some View {
        let today = DayKey.today
        Group {
            if embedded {
                content(today)
            } else {
                // A pushed detail owns the bottom edge, including during the push animation.
                content(today)
                    .environment(\.floatingTabBarTop, CGFloat.infinity)
                    .hidesFloatingTabBar()
            }
        }
        .navigationTitle(embedded ? "统计与洞察" : "遥测轮转雷达")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(store.dataRevision)-\(today)") { await update(today) }
    }

    @ViewBuilder private func content(_ today: DayKey) -> some View {
        if forecastList == nil {
            // A single stable placeholder. Avoid a self-sizing List and 15 repeating
            // animations while the navigation bar and accessibility text are laying out.
            Label("正在核对轮转顺序…", systemImage: "clock")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppBackground())
        } else {
            forecast(today)
        }
    }

    private func forecast(_ today: DayKey) -> some View {
        List {
            if let turn = myTurn {
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        HStack(spacing: DS.Space.s) {
                            IconBadge(icon: "antenna.radiowaves.left.and.right", color: DS.Palette.vivid[1], size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                let labels = textSize.isAccessibilitySize
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                    : AnyLayout(HStackLayout(spacing: 6))
                                labels {
                                    Text(turn.scheduled ? "网站已正式排班" : "遥测轮转雷达推算")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    if let line = turn.line {
                                        Chip(text: "\(line)线", color: DS.Palette.vivid[1])
                                    }
                                    if !turn.scheduled && turn.confidence > 0 {
                                        Chip(text: "命中率 \(Int((turn.confidence * 100).rounded()))%", color: DS.Palette.success)
                                    }
                                }
                                if turn.scheduled, let day = turn.day {
                                    Text(day == today ? "今天值遥测" : day.dateText)
                                        .font(DS.Font.title)
                                        .foregroundStyle(DS.Palette.accent)
                                } else {
                                    let head = turn.ahead == 0 ? "下一个就轮到你" : "前面还有 \(turn.ahead) 人"
                                    Text(head + (turn.day.map { " · 约 \($0.month)/\($0.day)" } ?? ""))
                                        .font(DS.Font.headline)
                                }
                            }
                            Spacer(minLength: 0)
                        }

                        if !turn.scheduled && !turn.aheadNames.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("排在你前面（共 \(turn.total) 人轮）")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(Array(turn.aheadNames.enumerated()), id: \.offset) { idx, person in
                                            let awayTag = upcomingAwayTag(for: person, from: today)
                                            NavigationLink {
                                                MemberScheduleView(name: person)
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Text("\(idx + 1)")
                                                        .font(.caption2.weight(.bold).monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                    Avatar(name: person, size: 22)
                                                    Text(person)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    if let awayTag {
                                                        Text(awayTag)
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(DS.Palette.warning)
                                                    }
                                                }
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 6)
                                                .background(DS.Palette.surfaceSunken, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    NavigationLink("查看完整轮转顺序与命中率统计") { SchedulePatternsView() }
                } header: {
                    Text("我的遥测雷达")
                } footer: {
                    Text("与今天页、锁屏小组件完全同步：官网已排优先，未排按分线轮转自动跳过请假、出差与休息日。")
                }
            }

            Section {
                if let list = forecastList {
                    if list.isEmpty {
                        AppEmptyStateCard(icon: "antenna.radiowaves.left.and.right", title: "暂无遥测记录", message: "同步全员排班后即可自动生成轮转顺序。")
                        SyncNowButton(source: "遥测雷达")
                    } else {
                        let published = list.filter { $0.scheduled != nil }
                        Toggle("只看网站已排（\(published.count) 人）", isOn: $onlyPublished)
                        if onlyPublished && published.isEmpty {
                            Text("暂无网站已排的遥测日期，关闭筛选可查看推算结果。")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(onlyPublished ? published : list, id: \.name) { item in
                            NavigationLink {
                                MemberScheduleView(name: item.name)
                            } label: {
                                row(item, today: today)
                            }
                        }
                    }
                }
            } header: {
                Text("全员轮转队列（按预计日期排序）")
            } footer: {
                Text("网站排好的直接显示具体日期，未排按当前轮转顺序推算；换班或人工指定会微调顺序。")
            }
        }
        .appList()
        .accessibilityIdentifier("duty.forecast.ready")
    }

    private func update(_ today: DayKey) async {
        await store.warmRotation()
        guard !Task.isCancelled else { return }
        let rot = store.rotationReady ? store.dutyRotation(forecastDays: 60) : nil
        let roster = store.roster
        let matcher = store.matcher
        let turn = store.myDutyTurn(computeIfNeeded: false)
        let computed = await Task.detached(priority: .userInitiated) {
            var next: [String: DayKey] = [:]
            for f in rot?.forecast ?? [] where f.day >= today && next[f.name] == nil { next[f.name] = f.day }
            let rawList = DutyForecaster.forecast(roster: roster, today: today, matcher: matcher, calendar: .app)
                .map { f -> DutyForecast in
                    var copy = f
                    copy.predicted = copy.scheduled ?? next[copy.name]
                    return copy
                }
            let never = DayKey(year: 9999, month: 12, day: 31)
            return rawList.sorted { ($0.predicted ?? never, $0.name) < ($1.predicted ?? never, $1.name) }
        }.value
        guard !Task.isCancelled else { return }
        self.myTurn = turn
        self.forecastList = computed
    }

    private func upcomingAwayTag(for name: String, from today: DayKey) -> String? {
        guard let history = store.roster[name] else { return nil }
        for offset in 0...6 {
            let d = today.adding(days: offset)
            guard let raw = history[d] else { continue }
            let parts = DayRules.parts(raw, matcher: store.matcher)
            if parts.contains(.trip) { return "近期出差" }
            if parts.contains(.leave) { return "近期请假" }
        }
        return nil
    }

    private func row(_ f: DutyForecast, today: DayKey) -> some View {
        let isMe = store.isMe(f.name)
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                Avatar(name: f.name, size: 28)
                Text(f.name)
                    .font(DS.Font.headline)
                    .foregroundStyle(isMe ? DS.Palette.accent : Color.primary)
                if isMe {
                    Chip(text: "我", color: DS.Palette.accent)
                }
                if !textSize.isAccessibilitySize { Spacer() }
                if let s = f.scheduled {
                    Text(s == today ? "今天已排" : "已排 \(s.dateText)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                } else if let p = f.predicted {
                    Text("约 \(p.dateText)")
                        .font(.subheadline)
                } else {
                    Text("推算不出").foregroundStyle(.secondary)
                }
            }
            Text("历史 \(f.count) 次" + (f.last.map { " · 上次 \($0.dateText)" } ?? "")
                 + (f.interval.map { " · 约每 \($0) 天一次" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 交互式待休账本与对账

struct RestTrendView: View {
    var embedded: Bool = false
    @EnvironmentObject private var store: AppStore
    @State private var name: String?
    @State private var scrubbedDate: Date?

    init(name: String? = nil, embedded: Bool = false) {
        self.embedded = embedded
        _name = State(initialValue: name)
    }

    var body: some View {
        let zh = Locale(identifier: "zh_CN")
        let me = store.myRosterName
        let names = Set(store.settings.restBalance.keys).union(store.settings.restHistory.keys).sorted { a, b in
            if a == b { return false }
            return a == me ? true : (b == me ? false : a.compare(b, locale: zh) == .orderedAscending)
        }
        let mine: String? = me.flatMap { names.contains($0) ? $0 : nil }
        let selected = name.flatMap { names.contains($0) ? $0 : nil } ?? mine ?? names.first
        let points = selected.flatMap { store.settings.restHistory[$0] } ?? []
        let audit = store.restBalanceAudit()
        let discrepancies = audit?.rows.filter { $0.diff != 0 } ?? []

        List {
            if let selected {
                let currentBalance = store.settings.restBalance[selected]
                let activePoint: RestPoint? = {
                    guard let d = scrubbedDate, !points.isEmpty else { return nil }
                    return points.min { abs($0.day.date(calendar: .app, hour: 12).timeIntervalSince(d)) < abs($1.day.date(calendar: .app, hour: 12).timeIntervalSince(d)) }
                }()

                Section {
                    Picker("看谁", selection: Binding(get: { selected }, set: { name = $0; scrubbedDate = nil })) {
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(activePoint != nil ? "所选节点（\(activePoint!.day.dateText)）" : "当前待休余额")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            let shownValue = activePoint?.value ?? currentBalance
                            Text(shownValue.map { "\($0) 天" } ?? "—")
                                .font(DS.Font.title.monospacedDigit())
                                .foregroundStyle((shownValue ?? 0) < 0 ? DS.Palette.danger : DS.Palette.accent)
                        }
                        Spacer()
                        if let activePoint {
                            Chip(text: activePoint.live == false ? "历史周表" : "实时记录",
                                 color: activePoint.live == false ? .secondary : DS.Palette.success)
                        } else if let updated = store.settings.restBalanceUpdated {
                            Text("更新于 \(updated.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if points.count >= 2 {
                        restChart(points: points, activePoint: activePoint)
                        if activePoint != nil { Button("回到当前余额") { scrubbedDate = nil } }
                    } else {
                        Text("数字变过两次以上才画得出趋势。App 每次同步读到人名后面的括号数字时记一笔。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    if points.count >= 2 {
                        Text("按住图表左右滑动可查看任意历史日期的待休天数。")
                    }
                }

                if !points.isEmpty {
                    DisclosureGroup("逐次记录 · \(points.count) 条") {
                        ForEach(Array(points.reversed().enumerated()), id: \.offset) { _, point in
                            LabeledContent(point.day.dateText, value: "\(point.value) 天 · \(point.live == false ? "历史周表" : "实时记录")")
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                }
                RestStepsSection(name: selected)
            } else {
                AppEmptyStateCard(icon: "clock.arrow.circlepath", title: "尚无待休记录",
                                  message: "同步时会读取排班表中姓名后的待休天数。")
                SyncNowButton(source: "待休账本")
            }

            // 全员待休对账异常审计
            if !discrepancies.isEmpty, let audit {
                Section {
                    ForEach(discrepancies, id: \.name) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Avatar(name: row.name, size: 24)
                                Text(row.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("实际 \(signed(row.observed)) · 应为 \(signed(row.expected))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(DS.Palette.warning)
                            }
                            HStack {
                                Text("\(row.from.dateText) → \(row.to.dateText)，差 \(signed(row.diff)) 天")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("复制对账") {
                                    let note = "\(row.name) 待休对账：\(row.from.dateText) 至 \(row.to.dateText)，网站变化 \(signed(row.observed))，按规律（\(audit.rule.text)）应为 \(signed(row.expected))，相差 \(signed(row.diff)) 天，麻烦核对。"
                                    UIPasteboard.general.string = note
                                    Haptics.success()
                                    ToastCenter.shared.show("已复制\(row.name)的对账说明", style: .success)
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("全员待休对账提醒（\(discrepancies.count) 人有差异）")
                } footer: {
                    Text("基于官网历史变动反推的规则（\(audit.rule.text)），列出与规律不一致的记录供核对。")
                }
            }

            Section {
                Stepper(store.settings.restAlertThreshold == 0 ? "不提醒" : "攒到 \(store.settings.restAlertThreshold) 天提醒我",
                        value: $store.settings.restAlertThreshold, in: 0...30)
            } footer: {
                Text("你的待休到了这个数会提醒一次，之后再涨才再提醒。" + (me == nil ? "（还没在全员排班里认出你的名字，先在「账号与同步」里填好名字。）" : ""))
            }
        }
        .appList()
        .navigationTitle(embedded ? "统计与洞察" : "待休账本")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    @ViewBuilder
    private func restChart(points: [RestPoint], activePoint: RestPoint?) -> some View {
        let baseChart = Chart(points, id: \.day) { p in
            AreaMark(x: .value("日期", p.day.date(calendar: .app, hour: 12)), y: .value("待休", p.value))
                .interpolationMethod(.stepEnd)
                .foregroundStyle(LinearGradient(colors: [DS.Palette.accent.opacity(0.28), DS.Palette.accent.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("日期", p.day.date(calendar: .app, hour: 12)), y: .value("待休", p.value))
                .interpolationMethod(.stepEnd)
                .foregroundStyle(DS.Palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            PointMark(x: .value("日期", p.day.date(calendar: .app, hour: 12)), y: .value("待休", p.value))
                .foregroundStyle(activePoint?.day == p.day ? Color.orange : DS.Palette.accent)
                .symbolSize(activePoint?.day == p.day ? 64 : 34)
            if let activePoint, activePoint.day == p.day {
                RuleMark(x: .value("选中", p.day.date(calendar: .app, hour: 12)))
                    .foregroundStyle(Color.orange.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(DS.Palette.hairline)
                AxisValueLabel().font(DS.Font.caption)
            }
        }
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel(format: .dateTime.month().day()).font(DS.Font.caption) }
        }
        .frame(height: 200)
        .padding(.vertical, DS.Space.xs)

        if #available(iOS 17.0, *) {
            baseChart.chartXSelection(value: $scrubbedDate)
        } else {
            baseChart
        }
    }
}

// MARK: - 法定节假日

struct HolidaysView: View {
    @EnvironmentObject private var store: AppStore
    @State private var text = ""
    @State private var year = DayKey.today.year + 1
    @State private var message: String?

    var body: some View {
        let years = ChinaHolidays.knownYears.sorted()
        List {
            Group {
                Section {
                    LabeledContent("已有安排的年份", value: years.map(String.init).joined(separator: "、"))
                    if !ChinaHolidays.knownYears.contains(DayKey.today.year + 1) {
                        Text("还没有 \(DayKey.today.year + 1) 年的安排。国务院一般在年底公布，公布后在下面粘贴，或者等 App 更新。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("统计工作量时：法定假日里没排岗位的算「节假日」，调休上班的周末算工作日。")
                }
                Section {
                    Stepper(value: $year, in: 2024...2040) { Text(verbatim: "年份：\(year)") }
                    TextField("""
                    每行一条，例如：
                    1月1日至1月3日 放假
                    2月6日至12日 春节放假
                    2月14日 上班
                    """, text: $text, axis: .vertical)
                    .lineLimit(5...12)
                    let preview = HolidayInput.parse(text, reference: DayKey(year: year, month: 7, day: 1), calendar: .app)
                    if !text.isEmpty {
                        LabeledContent("导入预览", value: "放假 \(preview.off.count) 天 · 补班 \(preview.work.count) 天")
                        if !preview.skipped.isEmpty {
                            DisclosureGroup("\(preview.skipped.count) 行暂未识别") {
                                Text(preview.skipped.joined(separator: "\n")).font(.footnote).textSelection(.enabled)
                            }
                            .foregroundStyle(DS.Palette.warning)
                        }
                    }
                    Button("加入") { add() }
                        .disabled(preview.off.isEmpty && preview.work.isEmpty)
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("自己补充")
                } footer: {
                    Text("可以直接粘贴通知里的句子，每个假期一行；写了「上班」「补班」的是调休上班的日子，其余算放假。没写年份的按上面的年份。")
                }
                let off = store.settings.customHolidayOff.sorted(), work = store.settings.customHolidayWork.sorted()
                if !off.isEmpty || !work.isEmpty {
                    Section("已补充") {
                        if !off.isEmpty { Text("放假：" + off.joined(separator: "、")).font(.footnote) }
                        if !work.isEmpty { Text("上班：" + work.joined(separator: "、")).font(.footnote) }
                        ConfirmButton(title: "全部清除", message: "自己补充的放假、上班日子都会删掉。") {
                            store.settings.customHolidayOff = []
                            store.settings.customHolidayWork = []
                        }
                    }
                }
            }
            // 只读时按钮、输入框不能用，但页面照样能滚动（整个列表 disabled 会连滚动都禁掉）
            .disabled(!store.canEdit)
        }
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .adminOnly()
        .navigationTitle("法定节假日")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        let r = HolidayInput.parse(text, reference: DayKey(year: year, month: 7, day: 1), calendar: .app)
        var off = Set(store.settings.customHolidayOff), work = Set(store.settings.customHolidayWork)
        for d in r.off { off.insert(d.description); work.remove(d.description) }
        for d in r.work { work.insert(d.description); off.remove(d.description) }
        store.settings.customHolidayOff = off.sorted()
        store.settings.customHolidayWork = work.sorted()
        message = "加入放假 \(r.off.count) 天、上班 \(r.work.count) 天" + (r.skipped.isEmpty ? "" : "；没看懂：" + r.skipped.joined(separator: " / "))
        if r.skipped.isEmpty { text = "" }
    }
}


/// 待休天数是怎么变过来的：每次变化（几号从几天变成几天），以及前后排的遥测、休息、调休、请假。
struct RestStepsSection: View {
    @EnvironmentObject private var store: AppStore
    let name: String

    var body: some View {
        let points = (store.settings.restHistory[name] ?? []).map(\.point)
        let steps = RestBalanceHistory.steps(points: points, history: store.roster[name] ?? [:],
                                             matcher: store.matcher, calendar: .app)
        let audit = store.restBalanceAudit()
        Section {
            if steps.isEmpty {
                Text(points.isEmpty ? "还没有记录。" : "从 \(points[0].day.dateText) 起一直是 \(points[0].value) 天，没变过。")
                    .foregroundStyle(.secondary)
            }
            ForEach(steps, id: \.day) { step in
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack {
                        Text(step.day.dateText).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(step.from) → \(step.to) 天")
                            .font(.subheadline.monospacedDigit())
                        Text(step.delta > 0 ? "+\(step.delta)" : "\(step.delta)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(step.delta > 0 ? Color.orange : Color.green)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((step.delta > 0 ? Color.orange : Color.green).opacity(0.15), in: Capsule())
                    }
                    // 待休对账：按反推的规律这次应该变多少
                    if let audit {
                        let expected = RestBalanceAudit.expectedChange(store.roster[name] ?? [:], from: step.since, to: step.day,
                                                                       rule: audit.rule, matcher: store.matcher, calendar: .app)
                        Label(expected == step.delta ? "和规律一致" : "按规律应该 \(expected > 0 ? "+" : "")\(expected)，对不上",
                              systemImage: expected == step.delta ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(expected == step.delta ? DS.Palette.success : DS.Palette.warning)
                    }
                    if step.events.isEmpty {
                        Text("\(step.since.dateText) 以来网站上没排遥测、休息、请假（可能是领导直接调整的）")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("这段时间：" + step.events.map { e in
                            "\(e.day.month)/\(e.day.day) \(e.post)" + (e.tag.map { "（\($0)）" } ?? "")
                        }.joined(separator: "、"))
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("怎么来的")
        } footer: {
            Text("数字取自网站上人名后面的括号。增加一般是周末、节假日值了遥测或加班，减少一般是休了、调休了；列出的是上次记录前两天到这天之间网站上排的遥测、加班、休息、请假、出差。在工作量统计页点「读取今年 1 月以来全部」能补全以前的记录。")
        }
    }
}
