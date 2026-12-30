import SwiftUI

/// Read-only schedule evidence; no model calls and no inference about actual
/// attendance, work hours, or individual performance.
struct DutyBurdenView: View {
    @EnvironmentObject private var store: AppStore
    @State private var nameQuery = ""
    @State private var onlyGaps = false
    @State private var sort: SortMode = .dutyDesc
    @State private var report: DutyBurdenAnalysis.Report? = nil

    enum SortMode: String, CaseIterable, Identifiable {
        case dutyDesc = "值班最多"
        case nightDesc = "夜班最多"
        case streakDesc = "连班最长"
        case name = "按姓名"
        var id: String { rawValue }
    }

    private func sortedMembers(in report: DutyBurdenAnalysis.Report) -> [DutyBurdenAnalysis.Member] {
        let filter = nameQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let zh = Locale(identifier: "zh_CN")
        let filtered = report.members.filter {
            (filter.isEmpty || PinyinMatcher.matches(name: $0.name, query: filter)) &&
                (!onlyGaps || !$0.isCoverageComplete || !$0.nightUnknownDates.isEmpty)
        }
        let sorted = filtered.sorted { a, b in
            switch sort {
            case .dutyDesc:
                if a.dutyDates.count != b.dutyDates.count { return a.dutyDates.count > b.dutyDates.count }
            case .nightDesc:
                let na = a.confirmedNightDays ?? -1, nb = b.confirmedNightDays ?? -1
                if na != nb { return na > nb }
            case .streakDesc:
                let sa = a.longestDutyDays ?? -1, sb = b.longestDutyDays ?? -1
                if sa != sb { return sa > sb }
            case .name:
                break
            }
            return a.name.compare(b.name, locale: zh) == .orderedAscending
        }
        return sorted.filter { store.isMe($0.name) } + sorted.filter { !store.isMe($0.name) }
    }

    var body: some View {
        let today = DayKey.today
        List {
            if let report {
                let members = sortedMembers(in: report)
                overview(report)
                Section {
                    NavigationLink {
                        DutyBurdenUpcomingView()
                    } label: {
                        Label("未来 7 天排班复核与岗位变动", systemImage: "calendar.badge.exclamationmark")
                    }
                    NavigationLink {
                        NextWorkSwapView(today: today)
                    } label: {
                        Label("补位参考 · 打开找人换班", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                if !report.members.isEmpty {
                    Section {
                        Picker("排序方式", selection: $sort) {
                            ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Toggle("只看有数据缺口的人", isOn: $onlyGaps)
                    }
                }
                Section {
                    if members.isEmpty {
                        Text(report.members.isEmpty ? "这 30 天没有可用的人员排班记录。" : "没有符合筛选条件的人员。")
                            .foregroundStyle(.secondary)
                        if !report.members.isEmpty {
                            Button("显示所有人员") {
                                nameQuery = ""
                                onlyGaps = false
                            }
                        }
                    }
                    ForEach(members, id: \.name) { member in
                        NavigationLink {
                            DutyBurdenDetailView(member: member, start: report.start, end: report.end,
                                                 records: store.roster[member.name] ?? [:],
                                                 sources: store.rosterSources[member.name] ?? [:])
                        } label: {
                            memberRow(member)
                        }
                    }
                } header: {
                    Text("人员排班 \(members.count)/\(report.members.count) · 本人置顶 · \(sort.rawValue)")
                } footer: {
                    Text("人数和记录仅反映本机已有数据。查看个人排班明细可核对日期和原岗位。不会用这些数据评估个人表现。")
                }
            } else {
                Section { SkeletonRows(rows: 6) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $nameQuery, prompt: "搜索姓名或拼音")
        .appList()
        .navigationTitle("近 30 天值班负担")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("workload.dutyBurden.overview")
        .task(id: "\(store.dataRevision)-\(today)") {
            let roster = store.roster
            let matcher = store.matcher
            let published = store.publishedDays
            let computed = await Task.detached(priority: .userInitiated) {
                DutyBurdenAnalysis.analyze(roster: roster, today: today, matcher: matcher, publishedDays: published)
            }.value
            guard !Task.isCancelled else { return }
            self.report = computed
        }
    }

    private func overview(_ report: DutyBurdenAnalysis.Report) -> some View {
        let gaps = report.members.filter { !$0.isCoverageComplete }.count
        let ambiguous = report.members.filter { !$0.nightUnknownDates.isEmpty }.count
        let unknownHolidayYears = report.holidayCalendarYearsWithoutData

        return Section {
            LabeledContent("统计日期", value: "\(report.start.description) 至 \(report.end.description)")
                .font(.subheadline)
            LabeledContent("有已发布排班记录的日期", value: "\(report.rosterDates.count) / 30 天")
            if gaps > 0 || ambiguous > 0 {
                Label("记录未覆盖全部日期：\(gaps) 人；有班次未能确认是否夜班：\(ambiguous) 人",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if !unknownHolidayYears.isEmpty {
                Text("本机缺少 \(unknownHolidayYears.sorted().map { String($0) }.joined(separator: "、")) 年的节假日日历，相应日期的节假日安排未能核实。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("排班统计，不是实际工时")
        } footer: {
            Text("截至昨天，按已记录排班计算。缺失记录不当成休息，班次不明确不当成无夜班。结果仅在本机计算，不上传、不自动调整排班。")
        }
    }

    private func memberRow(_ member: DutyBurdenAnalysis.Member) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: member.name, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(member.name)
                    .font(.headline)
                    .foregroundStyle(store.isMe(member.name) ? Color.accentColor : Color.primary)
                Text("已记录 \(member.recordedDates.count)/30 天 · \(dutyText(member)) · \(nightText(member))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let count = member.confirmedHolidayWorkDays, count > 0 || !member.holidayCountIsMinimum {
                    Text("节假日排班 \(member.holidayCountIsMinimum ? "至少 " : "")\(count) 天")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let days = member.longestDutyDays, days > 0 {
                    Text("\(member.dutyCountIsMinimum ? "已知最长" : "最长")连续值班 \(days) 天")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func nightText(_ member: DutyBurdenAnalysis.Member) -> String {
        guard let nights = member.confirmedNightDays else { return "夜班未知" }
        // An explicit zero is meaningful only when both dates and night types are known.
        if nights == 0 && member.nightCountIsMinimum { return "夜班未能核全" }
        return member.nightCountIsMinimum ? "已确认夜班 \(nights) 天" : "夜班 \(nights) 天"
    }

    private func dutyText(_ member: DutyBurdenAnalysis.Member) -> String {
        let count = member.dutyDates.count
        if count == 0 && member.dutyCountIsMinimum { return "值班未能核全" }
        return member.dutyCountIsMinimum ? "已确认值班 \(count) 天" : "值班 \(count) 天"
    }
}

private struct DutyBurdenDetailView: View {
    let member: DutyBurdenAnalysis.Member
    let start: DayKey
    let end: DayKey
    let records: [DayKey: String]
    let sources: [DayKey: Provenance]
    @State private var onlyDuty = false

    var body: some View {
        let recorded = member.recordedDates.sorted(by: >)
        let nights = Set(member.nightDates)
        let nightUnknown = Set(member.nightUnknownDates)
        let holiday = Set(member.holidayWorkDates)
        let duty = Set(member.dutyDates)
        let selected = onlyDuty ? recorded.filter { duty.contains($0) } : recorded
        List {
            Section {
                LabeledContent("有排班记录", value: "\(recorded.count)/30 天")
                LabeledContent("已记录值班", value: countLabel(duty.count, minimum: member.dutyCountIsMinimum))
                LabeledContent("已确认夜班", value: nightValue)
                LabeledContent("已确认节假日排班", value: countLabel(member.confirmedHolidayWorkDays,
                                                                    minimum: member.holidayCountIsMinimum))
                if let days = member.longestDutyDays {
                    LabeledContent("已知最长连续值班", value: "\(days) 天")
                }
                ForEach(member.longestDutyStreaks.indices, id: \.self) { index in
                    let streak = member.longestDutyStreaks[index]
                    if let first = streak.first, let last = streak.last {
                        Text(first == last ? first.description : "\(first.description) 至 \(last.description)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("\(start.description) 至 \(end.description)")
            } footer: {
                Text("仅按排班，不等于实际出勤。缺失记录不会补成休息或无值班；连续天数只计算能确认的连续日期。")
            }
            if !member.unknownDates.isEmpty || !member.nightUnknownDates.isEmpty {
                Section("未能确认") {
                    if !member.unknownDates.isEmpty {
                        DisclosureGroup("无可用排班记录 · \(member.unknownDates.count) 天") {
                            ForEach(member.unknownDates.sorted(by: >), id: \.self) { day in
                                Text(day.description).font(.footnote)
                            }
                        }
                    }
                    if !member.nightUnknownDates.isEmpty {
                        DisclosureGroup("记录未明确是否夜班 · \(member.nightUnknownDates.count) 天") {
                            ForEach(member.nightUnknownDates.sorted(by: >), id: \.self) { day in
                                Text(day.description).font(.footnote)
                            }
                        }
                    }
                }
            }
            Section("逐日证据 · 原始排班") {
                if !recorded.isEmpty {
                    Toggle("只看值班日", isOn: $onlyDuty)
                }
                if selected.isEmpty {
                    Text(recorded.isEmpty ? "未保留逐日记录。" : "现有记录中没有值班日。").foregroundStyle(.secondary)
                }
                ForEach(selected, id: \.self) { day in
                    evidence(day: day, night: nights.contains(day), ambiguous: nightUnknown.contains(day),
                             holiday: holiday.contains(day), duty: duty.contains(day))
                }
            }
        }
        .appList()
        .navigationTitle(member.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var nightValue: String {
        countLabel(member.confirmedNightDays, minimum: member.nightCountIsMinimum)
    }

    private func countLabel(_ count: Int?, minimum: Bool) -> String {
        guard let count else { return "未知" }
        if minimum { return count == 0 ? "未能核全" : "至少 \(count) 天" }
        return "\(count) 天"
    }

    private func evidence(day: DayKey, night: Bool, ambiguous: Bool, holiday: Bool, duty: Bool) -> some View {
        let indicators = [duty ? "值班" : nil, night ? "明确夜班" : nil, ambiguous ? "夜班未知" : nil,
                          holiday ? "节假日排班" : nil].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 4) {
            Text(day.description).font(.subheadline.weight(.semibold))
            Text(records[day] ?? "原始排班已不可用").font(.subheadline)
            if !indicators.isEmpty {
                Text(indicators.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(ambiguous ? Color.orange : Color.accentColor)
            }
            if let source = sources[day] {
                Text("来源：\(source.sourceTitle) · \(source.at.formatted(date: .numeric, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
