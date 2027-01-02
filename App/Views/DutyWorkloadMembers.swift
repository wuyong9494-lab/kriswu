import SwiftUI

/// Each section keeps its own sort while searching or navigating to a day.
/// The ranked projection never changes roster values, the chart, or the export.
struct DutyWorkloadOrder {
    var metric: DutyWorkloadMetric = .work
    var post: String?
    var ascending = false
    var pinMe = false

    var title: String { post.map { "岗位 · " + $0 } ?? metric.rawValue }

    mutating func choose(_ next: DutyWorkloadMetric, post name: String? = nil) {
        metric = next
        post = name
        ascending = next == .name && name == nil
        pinMe = false
    }

    @MainActor
    func members(_ people: [PersonWorkload], store: AppStore, query: String) -> [PersonWorkload] {
        let filtered = people.filter { PinyinMatcher.matches(name: $0.name, query: query) }
        let result: [PersonWorkload]
        if let post {
            result = DutyWorkloadMetric.rankedByPost(post, people: filtered, ascending: ascending)
        } else {
            result = metric.ranked(filtered, rest: store.settings.restBalance, ascending: ascending)
        }
        if !pinMe { return result }
        return result.filter { store.isMe($0.name) } + result.filter { !store.isMe($0.name) }
    }
}

struct DutyWorkloadSortBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var order: DutyWorkloadOrder
    let people: [PersonWorkload]
    let count: Int
    let scope: String
    var isGroup = false
    var allowPin = false
    var expanded: Binding<Bool>?

    private var posts: [String] {
        let all = Set(people.flatMap { $0.posts.keys })
        return all.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var title: String {
        (isGroup ? "轮组别的人" : "全员") + "（" + String(count) + " 人）"
    }

    @ViewBuilder private var heading: some View {
        if let expanded {
            Button { expanded.wrappedValue.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    Text(title).font(.headline)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityValue(expanded.wrappedValue ? "已展开" : "已收起")
            .accessibilityIdentifier(scope + ".toggle")
        } else {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(DutyWorkloadMetric.allCases) { metric in
                    Button {
                        order.choose(metric)
                        expanded?.wrappedValue = true
                    } label: {
                        if metric == order.metric && order.post == nil {
                            Label(metric.rawValue, systemImage: "checkmark")
                        } else { Text(metric.rawValue) }
                    }
                }
                if !posts.isEmpty {
                    Menu("具体岗位（原排班）") {
                        ForEach(posts, id: \.self) { post in
                            Button {
                                order.choose(.work, post: post)
                                expanded?.wrappedValue = true
                            } label: {
                                if order.post == post { Label(post, systemImage: "checkmark") }
                                else { Text(post) }
                            }
                        }
                    }
                }
                if allowPin {
                    Divider()
                    Toggle("本人置顶", isOn: $order.pinMe)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(order.title).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(isGroup ? "轮组别排序" : "全员排序")
            .accessibilityValue(order.title)
            .accessibilityIdentifier(scope + ".sort")
            Button {
                order.pinMe = false
                order.ascending.toggle()
                expanded?.wrappedValue = true
            } label: {
                Image(systemName: order.ascending ? "arrow.up" : "arrow.down")
                    .font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(order.ascending ? "改为降序" : "改为升序")
            .accessibilityValue(order.ascending ? "升序" : "降序")
            .accessibilityIdentifier(scope + ".direction")
        }
        .foregroundStyle(DS.Palette.accent)
        .background(DS.Palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
    }

    var body: some View {
        let stack = typeSize >= .xxLarge || order.title.count > 4
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                           : AnyLayout(HStackLayout(spacing: 4))
        layout {
            heading
            if !stack { Spacer(minLength: 0) }
            controls
        }
        .buttonStyle(.borderless)
        .textCase(nil)
    }
}

/// One row design for the rotation and whole-team lists. Values are read
/// directly from the same PersonWorkload, including explicit zeros.
struct DutyWorkloadMemberRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let person: PersonWorkload
    let order: DutyWorkloadOrder
    let days: [DayKey]
    let scope: String
    let index: Int
    var includeBalance = false
    @State private var drill: Drill?
    private struct Drill: Identifiable {
        let id = UUID()
        let metric: DutyWorkloadMetric
        var post: String?
    }

    private var metrics: [DutyWorkloadMetric] {
        var items: [DutyWorkloadMetric] = [.duty, .holidayDuty, .holidayWork, .regular, .blank, .dutyRest, .trip, .off, .holiday, .attendance, .unassigned]
        if includeBalance || order.metric == .rest { items.append(.rest) }
        if order.post == nil && items.contains(order.metric) && order.metric != .holidayDuty {
            items.removeAll { $0 == order.metric }
            items.insert(order.metric, at: 0)
        }
        return items.filter { key in
            if order.post == nil && order.metric == key { return true }
            if [DutyWorkloadMetric.duty, .holidayDuty, .holidayWork, .regular, .blank, .off, .holiday].contains(key) { return true }
            if key == .rest { return store.settings.restBalance[person.name] != nil }
            return key.value(person, rest: store.settings.restBalance) != 0
        }
    }

    private var header: some View {
        let stacked = typeSize >= .xLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 8))
        return layout {
            NavigationLink {
                WorkloadDetailView(name: person.name, days: days)
            } label: {
                HStack(spacing: 8) {
                    Avatar(name: person.name, size: 32).accessibilityHidden(true)
                    Text(person.name).font(.headline)
                        .foregroundStyle(store.isMe(person.name) ? DS.Palette.accent : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(person.name + "，" + metrics.map(text).joined(separator: "，"))
            .accessibilityHint("查看该成员全部日期")
            .accessibilityIdentifier(scope + ".row." + String(index))
            if !stacked { Spacer(minLength: 0) }
            let pair = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 14))
            pair {
                total(.work, "工作量", person.workDays)
                total(.present, "上班", person.presentDays)
            }
        }
    }

    private func total(_ metric: DutyWorkloadMetric, _ title: String, _ count: Int) -> some View {
        Button { drill = Drill(metric: metric) } label: {
            VStack(alignment: .trailing, spacing: 1) {
                Text(String(count) + " 天").font(.headline.monospacedDigit()).foregroundStyle(Color.primary)
                Text(title).font(.footnote).foregroundStyle(.secondary)
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(person.name + " " + title + " " + String(count) + " 天")
        .accessibilityHint("查看计入的日期")
    }

    private func text(_ key: DutyWorkloadMetric) -> String {
        if key == .duty {
            return "遥测 \(person.dutyDays) 次"
        }
        if key == .holidayDuty { return "其中节假日 \(person.holidayDutyDays) 次" }
        let label = key == .blank ? "其中没排岗位" : key.rawValue
        let value = key.value(person, rest: store.settings.restBalance)
        return label + " " + (value.map { String($0) } ?? "—")
    }

    private func tint(_ key: DutyWorkloadMetric) -> Color {
        if order.post == nil && key == .holidayDuty { return DS.Palette.accent }
        if order.post == nil && key == order.metric { return DS.Palette.accent }
        if key == .blank && person.blankWorkDays > 0 { return Color(light: 0x924C0D, dark: 0xFFBE78) }
        if key == .duty && (order.metric == .work || order.metric == .present) { return DS.Palette.accent }
        return .secondary
    }

    private func metricButton(_ key: DutyWorkloadMetric) -> some View {
        Button { drill = Drill(metric: key) } label: {
            Text(text(key)).font(.footnote.weight(.medium).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(tint(key))
                .background(tint(key).opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityHint(key == .rest ? "查看待休账本" : "查看计入的日期")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            if let post = order.post {
                Button { drill = Drill(metric: .work, post: post) } label: {
                    Text(post + " ×" + String(person.posts[post] ?? 0))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                        .fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
                }
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(metrics) { key in metricButton(key) }
                }
            } else {
                FlowLayout(spacing: 8, rowSpacing: 0) {
                    ForEach(metrics) { key in metricButton(key) }
                }
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.borderless)
        .sheet(item: $drill) { request in
            NavigationStack {
                Group {
                    if request.metric == .rest {
                        RestTrendView(name: person.name)
                    } else {
                        WorkloadDetailView(name: person.name, days: days, metric: request.metric, post: request.post)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { drill = nil }.accessibilityIdentifier("workload.detail.close")
                    }
                }
            }
        }
    }
}

struct GroupAttendanceSection: View {
    @EnvironmentObject private var store: AppStore
    let people: [PersonWorkload]
    let days: [DayKey]
    let query: String
    let scope: String
    @State private var order = DutyWorkloadOrder(metric: .present)
    @State private var expanded = true

    var body: some View {
        let rotating = people.filter(\.isGroupMember)
        let members = order.members(rotating, store: store, query: query)
        if !members.isEmpty {
            Section {
                DutyWorkloadSortBar(order: $order, people: rotating, count: members.count, scope: scope,
                                    isGroup: true, expanded: $expanded)
                if expanded {
                    ForEach(Array(members.enumerated()), id: \.element.name) { index, person in
                        DutyWorkloadMemberRow(person: person, order: order, days: days, scope: scope, index: index)
                    }
                }
            } footer: {
                if expanded {
                    ExpandableText(text: "工作日没排岗位且没写休息，照常计入日常和工作量。上班天数还包含只计上班的日期。轮组身份优先按人员档案，未建档时按最近三个月的排班判断。")
                }
            }
        }
    }
}
