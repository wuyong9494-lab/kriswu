import SwiftUI
import UIKit

/// 搜索成员 2.0：支持汉字/全拼/拼音首字母模糊搜索、快速筛选胶囊与行内一键收藏；
/// 个人排班页支持「我 vs 他」14 天双人同屏对照与一键找他换班。
struct MemberSearchView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var filter: Filter = .all
    var anchor: DayKey? = nil

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case favorites = "已收藏"
        case onDutyToday = "今日在班"
        case telemetry = "遥测线"
        case dispatch = "调度"
        var id: String { rawValue }
    }

    private var names: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let today = anchor ?? .today
        return store.roster.keys
            .filter { name in
                guard PinyinMatcher.matches(name: name, query: q) else { return false }
                switch filter {
                case .all:
                    return true
                case .favorites:
                    return store.isFavorite(name)
                case .onDutyToday:
                    guard let raw = store.roster[name]?[today] else { return false }
                    return !DayRules.posts(raw, matcher: store.matcher).isEmpty
                case .telemetry:
                    return store.roster[name]?.values.contains { WorkloadCounter.isDuty(store.matcher.displayName($0)) } ?? false
                case .dispatch:
                    return store.roster[name]?.values.contains { store.matcher.displayName($0).contains("调度") } ?? false
                }
            }
            .sorted { a, b in
                let fa = store.isFavorite(a), fb = store.isFavorite(b)
                if fa != fb { return fa }
                return a.compare(b, locale: Locale(identifier: "zh_CN")) == .orderedAscending
            }
    }

    var body: some View {
        let matches = names
        let memberLayout = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        List {
            if !store.roster.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Filter.allCases) { item in
                                let active = filter == item
                                Button {
                                    Haptics.select()
                                    withAnimation(DS.Motion.snappy) { filter = item }
                                } label: {
                                    Text(item == .onDutyToday && anchor != nil ? "当天在班" : item.rawValue)
                                        .font(.caption.weight(active ? .bold : .medium))
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: 44)
                                        .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                                        .foregroundStyle(active ? Color.white : Color.primary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                } footer: {
                    if let anchor { Text(anchor.description + " · " + anchor.weekdayText) }
                    Text("\(filter == .onDutyToday && anchor != nil ? "当天在班" : filter.rawValue) · \(matches.count) / \(store.roster.count) 人")
                }
            }

            if filter == .all { DutyLocalMatches(query: query) }
            if store.roster.isEmpty {
                Section {
                    AppEmptyStateCard(icon: "person.2", title: "还没有成员排班", message: "同步排班后即可按姓名或拼音查找。")
                    SyncNowButton(source: "搜索成员")
                }
            } else if matches.isEmpty {
                AppEmptyStateCard(icon: "magnifyingglass", title: "没有匹配的成员", message: "支持输入中文、全拼或拼音首字母（如 wy）。")
                Button("清除搜索与筛选") {
                    query = ""
                    filter = .all
                }
            } else {
                ForEach(matches, id: \.self) { name in
                    let todayRaw = store.roster[name]?[anchor ?? .today]
                    let todayDisplay = todayRaw.flatMap { ShiftDisplay(raw: $0, matcher: store.matcher) }
                    let fav = store.isFavorite(name)
                    HStack(spacing: DS.Space.s) {
                        NavigationLink {
                            MemberScheduleView(name: name, anchor: anchor)
                        } label: {
                            memberLayout {
                                Avatar(name: name, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name).font(.subheadline.weight(.semibold))
                                    if store.isMe(name) {
                                        Text("本人排班").font(DS.Font.caption).foregroundStyle(DS.Palette.accent)
                                    } else if let rest = store.settings.restBalance[name] {
                                        Text("待休 \(rest) 天").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                if textSize < .xxLarge { Spacer(minLength: 4) }
                                if let todayRaw {
                                    let tint = todayDisplay?.color ?? .secondary
                                    Text(todayDisplay?.name ?? store.matcher.displayName(todayRaw))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tint)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(tint.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                        if !store.isMe(name) {
                            Button {
                                Haptics.tap()
                                store.toggleFavorite(name)
                            } label: {
                                Image(systemName: fav ? "star.fill" : "star")
                                    .font(.subheadline)
                                    .foregroundStyle(fav ? Color.orange : Color.secondary)
                                    .frame(width: 44, height: 44)
                                    .accessibilityLabel(fav ? "取消收藏\(name)" : "收藏\(name)")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityIdentifier("duty.member.row")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "姓名、拼音、岗位、自建事项或日期")
        .appList()
        .navigationTitle("搜索成员")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 今天页以弹层打开搜索，功能目录则沿用已有的导航栏。
struct MemberSearchSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MemberSearchView()
                .environment(\.usesDutySurface, true)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                            .accessibilityLabel("关闭成员搜索")
                            .accessibilityIdentifier("duty.member.done")
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        } label: {
                            Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("duty.member.keyboard.dismiss")
                    }
                }
        }
        .presentationDragIndicator(.visible)
        .accessibilityAction(.escape) { dismiss() }
    }
}

struct MemberScheduleView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: AppStore
    let name: String
    var anchor: DayKey? = nil

    private var days: [(day: DayKey, post: String)] {
        (store.roster[name] ?? [:]).map { (day: $0.key, post: $0.value) }.sorted { $0.day < $1.day }
    }

    private func isOff(_ person: String, _ day: DayKey, me: String?) -> Bool {
        guard let raw = store.roster[person]?[day] ?? (person == me ? store.shift(on: day) : nil) else {
            return !ChinaHolidays.isWorkday(day, calendar: .app)
        }
        return DayRules.isOffDay(raw, matcher: store.matcher)
    }

    /// 两个人都不上班的日子（网站已经排了班的）
    private func commonOffDays(from today: DayKey) -> [DayKey] {
        guard let me = store.myRosterName else { return [] }
        return (0..<30).map { today.adding(days: $0) }
            .filter { store.publishedDays.contains($0) && isOff(me, $0, me: me) && isOff(name, $0, me: me) }
    }

    var body: some View {
        let today = DayKey.today
        let allDays = days
        let upcoming = allDays.filter { $0.day >= today }
        let past = allDays.filter { $0.day < today }
        let comparisonLayout = textSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        let showCompare = !store.isMe(name) && store.myRosterName != nil
        let compareDays = (0..<14).map { today.adding(days: $0) }
        let restBalance = store.settings.restBalance[name]

        List {
            Section {
                HStack(spacing: DS.Space.s) {
                    Avatar(name: name, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(name).font(DS.Font.headline)
                            if store.isFavorite(name) {
                                Chip(text: "已收藏", color: .orange, icon: "star.fill")
                            }
                            if let restBalance {
                                Chip(text: "待休 \(restBalance) 天", color: DS.Palette.accent)
                            }
                        }
                        Text("已记录 \(allDays.count) 天排班 · 后续 \(upcoming.count) 天")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)

                if showCompare {
                    NavigationLink {
                        NextWorkSwapView(today: today)
                    } label: {
                        Label("去「找人换班」看看哪天方便互换", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }

            if let anchor {
                Section("所选日期附近 · " + anchor.description) {
                    ForEach((-2...2).map { anchor.adding(days: $0) }, id: \.self) { date in
                        NavigationLink { DayRosterView(day: date) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(date.dateText).font(.subheadline.weight(.medium))
                                    if date == anchor {
                                        Label("所选日期", systemImage: "location.fill")
                                            .font(.caption).foregroundStyle(DS.Palette.accent)
                                    }
                                }
                                Spacer()
                                let raw = store.roster[name]?[date]
                                Text(raw.map(store.matcher.displayName) ?? (store.publishedDays.contains(date) ? "无分工" : "未发布"))
                                    .font(.body.weight(date == anchor ? .semibold : .regular))
                                    .multilineTextAlignment(.trailing)
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }

            // 我 vs 他 14 天双人同屏对照
            if showCompare {
                let singleRoster: Roster = [name: store.roster[name] ?? [:]]
                let profiles = Array(store.settings.profiles.values)
                Section {
                    ForEach(compareDays, id: \.self) { d in
                        let myRaw = store.shift(on: d)
                        let theirRaw = store.roster[name]?[d]
                        let isPublished = store.publishedDays.contains(d)
                        let bothOff = isPublished && isOff(store.myRosterName ?? "", d, me: store.myRosterName) && isOff(name, d, me: store.myRosterName)
                        let canSwapToThem: Bool = {
                            guard isPublished,
                                  let myRaw,
                                  !DayRules.posts(myRaw, matcher: store.matcher).isEmpty else { return false }
                            return !SwapFinder.candidates(
                                day: d,
                                myPost: myRaw,
                                mine: store.mySchedule,
                                roster: singleRoster,
                                records: store.settings.swapRecords,
                                matcher: store.matcher,
                                isMe: store.isMe,
                                calendar: .app,
                                today: today,
                                publishedDays: store.publishedDays,
                                profiles: profiles,
                                sitePeople: store.settings.sitePeople
                            ).isEmpty
                        }()
                        NavigationLink {
                            if canSwapToThem {
                                SwapHelperView(day: d)
                            } else {
                                DayRosterView(day: d)
                            }
                        } label: {
                            comparisonLayout {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(d.month)/\(d.day) \(d.weekdayText)")
                                        .font(.caption.weight(d == today ? .bold : .medium))
                                        .foregroundStyle(d == today ? DS.Palette.accent : .secondary)
                                    if bothOff {
                                        Text("共同休息").font(.caption2.bold()).foregroundStyle(DS.Palette.success)
                                    } else if canSwapToThem {
                                        Text("可找他替").font(.caption2.bold()).foregroundStyle(DS.Palette.accent)
                                    }
                                }
                                .frame(width: textSize >= .xLarge ? nil : 68, alignment: .leading)

                                shiftPill(prefix: "我", raw: myRaw, covered: store.isCovered(d))
                                shiftPill(prefix: String(name.prefix(2)), raw: theirRaw, covered: store.publishedDays.contains(d))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("我 vs \(name) · 未来 14 天对照")
                } footer: {
                    Text("标「可找他替」的日子点击直接进入换班助手；标「共同休息」的日子方便相约或调休。")
                }
            }

            if allDays.isEmpty {
                Section {
                    EmptyState(icon: "calendar.badge.exclamationmark", title: "暂无排班记录",
                               message: "同步全员排班后会显示该成员的班次安排。")
                }
            }
            if !upcoming.isEmpty {
                Section("今天及以后（完整排班）") {
                    ForEach(upcoming, id: \.day) { item in
                        NavigationLink { DayRosterView(day: item.day) } label: { row(item.day, item.post, isToday: item.day == today) }
                            .accessibilityIdentifier("duty.member.day")
                    }
                }
            }
            let together = commonOffDays(from: today)
            if showCompare, !together.isEmpty {
                Section {
                    Text(together.map { "\($0.month)/\($0.day) \($0.weekdayText)" }.joined(separator: "、"))
                        .font(.subheadline)
                } header: {
                    Text("接下来 30 天你们都休息的日子（\(together.count) 天）")
                }
            }
            if !past.isEmpty {
                Section("历史排班") {
                    ForEach(past.reversed(), id: \.day) { item in
                        NavigationLink { DayRosterView(day: item.day) } label: { row(item.day, item.post, isToday: false) }
                    }
                }
            }
        }
        .appList()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { store.toggleFavorite(name) } label: {
                    Label(store.isFavorite(name) ? "取消收藏" : "收藏",
                          systemImage: store.isFavorite(name) ? "star.fill" : "star")
                }
            }
        }
    }

    private func shiftPill(prefix: String, raw: String?, covered: Bool) -> some View {
        let display = ShiftDisplay.resolved(raw: raw, covered: covered, matcher: store.matcher)
        let color = display?.color ?? Color.secondary
        return HStack(spacing: 3) {
            Text(prefix).font(.caption2).foregroundStyle(.secondary)
            Text(display?.name ?? "—")
                .font(.caption.weight(.semibold))
                .foregroundStyle(display == nil ? .secondary : color)
                .lineLimit(textSize >= .xLarge ? nil : 1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(color.opacity(display == nil ? 0.08 : 0.14), in: Capsule())
    }

    private func row(_ day: DayKey, _ post: String, isToday: Bool) -> some View {
        let display = ShiftDisplay(raw: post, matcher: store.matcher)
        return HStack {
            Text(day.dateText)
                .fontWeight(isToday ? .bold : .regular)
                .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
            Spacer()
            HStack(spacing: DS.Space.xxs) {
                if let display {
                    Image(systemName: display.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(display.color)
                }
                Text(display?.name ?? post)
            }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background((display?.color ?? .gray).opacity(0.18), in: Capsule())
        }
    }
}
