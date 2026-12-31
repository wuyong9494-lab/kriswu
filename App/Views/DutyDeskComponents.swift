import SwiftUI

/// The timestamp only describes the roster. A plan is an independently
/// imported file, never an online command or a live telemetry reading.
struct DutySourceStrip: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var type
    let now: Date
    var body: some View {
        let current = DutyExecutionSource.active(store, now: now)
        let stale = store.syncLooksBroken || store.settings.syncState?.isFailure == true || store.pendingScheduleReview != nil
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            NavigationLink {
                DataCheckView()
            } label: {
                source("排班核对", rosterStatus(stale), "calendar", stale ? DS.Palette.warning : DS.Palette.info)
            }.accessibilityIdentifier("today.sources.roster")
            if store.role == .manager {
                NavigationLink { DutyReportCenterView() } label: {
                    source("工作档案", "周 · 月 · 年", "chart.bar.doc.horizontal", DS.Palette.accent)
                }.accessibilityIdentifier("today.sources.reports")
            } else {
                NavigationLink { DutyExecutionView() } label: {
                    source("数传执行", current.map { "导入 \($0.rows.count) 行" } ?? "无有效导入", "antenna.radiowaves.left.and.right", DS.Palette.accent)
                }.accessibilityIdentifier("today.sources.execution")
            }
        }
        .buttonStyle(PressableStyle())
    }

    private func rosterStatus(_ stale: Bool) -> String {
        if AppStore.isDemo { return "演示模式" }
        if stale { return "需核对 · 本机记录" }
        if let date = store.settings.lastSync { return date.formatted(.dateTime.month().day().hour().minute()) }
        return store.roster.isEmpty && store.schedule.isEmpty ? "尚未同步" : "本机记录"
    }

    private func source(_ title: String, _ detail: String, _ icon: String, _ tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(tint).font(.headline).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(light: 0xFFFFFF, dark: 0x16253D), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Calendar navigation uses only the user's saved schedule, never forecast shifts.
struct DutyCalendarIndex: View {
    @EnvironmentObject private var store: AppStore
    let days: [DayKey]
    let selected: DayKey
    let select: (DayKey) -> Void

    var body: some View {
        let recorded = days.filter { store.isCovered($0) || store.shift(on: $0) != nil }
        let telemetry = recorded.filter { day in
            store.shift(on: day).map { WorkloadCounter.isDuty(store.matcher.displayName($0)) } ?? false
        }
        let holidays = telemetry.allSatisfy { ChinaHolidays.knownYears.contains($0.year) }
        let detail = holidays ? "其中节假日 \(telemetry.filter { ChinaHolidays.isHoliday($0) }.count) 次" : "节假日待核对"
        VStack(alignment: .leading, spacing: 8) {
            if recorded.isEmpty {
                Label("这段时间还没有个人排班记录", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            } else {
                Text("已知排班 \(recorded.count)/\(days.count) 天 · 遥测 \(telemetry.count) 次，\(detail)")
                    .fixedSize(horizontal: false, vertical: true)
                if !telemetry.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(telemetry, id: \.self) { day in
                                let holiday = ChinaHolidays.knownYears.contains(day.year) && ChinaHolidays.isHoliday(day)
                                Button { select(day) } label: {
                                    Text("\(day.month)/\(day.day)" + (holiday ? " · 节假日" : ""))
                                        .font(.footnote.weight(.semibold))
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .foregroundStyle(day == selected ? .white : DS.Palette.accent)
                                        .background(day == selected ? DS.Palette.accentFill : DS.Palette.accentSoft, in: Capsule())
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("\(day.description) \(holiday ? "节假日" : "")遥测，查看详情")
                                .accessibilityAddTraits(day == selected ? .isSelected : [])
                            }
                        }
                    }
                }
            }
        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DutyRosterWeek: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var type
    let day: DayKey
    let select: (DayKey) -> Void
    var body: some View {
        let weekday = Calendar.app.component(.weekday, from: day.date(calendar: .app))
        let monday = day.adding(days: -((weekday + 5) % 7))
        let columns = type >= .xxLarge ? 3 : 7
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns), spacing: 6) {
            ForEach(0..<7, id: \.self) { index in
                let date = monday.adding(days: index)
                let selected = date == day
                let published = store.publishedDays.contains(date)
                Button { select(date) } label: {
                    VStack(spacing: 4) {
                        Text(["一", "二", "三", "四", "五", "六", "日"][index]).font(.caption)
                        Text("\(date.day)").font(.body.weight(.semibold).monospacedDigit())
                        Capsule().fill(published ? Color.primary : Color.clear).frame(width: 10, height: 2)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(selected ? DS.Palette.accentFill : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityIdentifier("duty.roster.week.\(index)")
                .accessibilityLabel("\(date.description) \(published ? "有排班记录" : "未确认排班")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Text stays on the device. Keep the existing member filters and restrict
/// personal results to the unlocked personal workspace.
struct DutyLocalMatches: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = WorkLogStore.shared
    let query: String
    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty && !AppAccountManager.shared.isExternalRestricted {
            if let date = DayKey(string: term), store.publishedDays.contains(date) {
                Section("全员排班") {
                    NavigationLink { DayRosterView(day: date) } label: { Label(date.description, systemImage: "calendar") }
                }
            }
            if store.role != .manager && (!store.settings.workLogLock || log.unlocked) {
                let days = store.settings.personalTasks.keys.sorted(by: >).compactMap { DayKey(string: $0) }
                let matching = days.filter { day in
                    day.description.contains(term) || store.personalTasks(on: day).contains { $0.localizedCaseInsensitiveContains(term) }
                }
                if !matching.isEmpty {
                    Section("本班自建 · 本机") {
                        ForEach(matching.prefix(15), id: \.self) { day in
                            NavigationLink {
                                ScrollView {
                                    TaskChecklistCard(day: day, alwaysShowAdd: true).padding().frame(maxWidth: DS.readableWidth)
                                }.appBackground().navigationTitle(day.description)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(day.description).font(.subheadline.weight(.semibold))
                                    Text(store.personalTasks(on: day).first { $0.localizedCaseInsensitiveContains(term) } ?? "查看清单")
                                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            let hits = store.dayRoster(.today).filter { $0.post.localizedCaseInsensitiveContains(term) }
            if !hits.isEmpty {
                Section("今日岗位 · 全员表") {
                    ForEach(hits.prefix(8), id: \.post) { item in
                        NavigationLink {
                            DayRosterView(day: .today)
                        } label: { LabeledContent(item.post, value: item.names.joined(separator: "、")) }
                    }
                }
            }
        }
    }
}
