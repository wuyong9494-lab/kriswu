import SwiftUI

extension DutyReport {
    var sortableMetrics: [DutyWorkloadMetric] {
        DutyWorkloadMetric.allCases.filter {
            if $0 == .rest || $0 == .name { return false } // Today's balance is not a historical count.
            return !unknownHolidays || ![.holidayDuty, .holidayWork, .holiday].contains($0)
        }
    }
}

struct DutyReportComparison: View {
    let report: DutyReport
    let member: DutyReport.Member
    @State private var post: String?
    @State private var metric: DutyWorkloadMetric = .work

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("同岗与均衡").font(.headline)
            Picker("指标", selection: $metric) {
                ForEach(report.sortableMetrics) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 44)
            if !member.posts.isEmpty {
                Picker("可比人员", selection: $post) {
                    Text("同角色").tag(String?.none)
                    ForEach(member.posts, id: \.self) { Text("同岗 · " + $0).tag(Optional($0)) }
                }.pickerStyle(.menu).frame(minHeight: 44)
            }
            if let comparison = report.comparison(for: member, post: post, metric: metric),
               let own = metric.value(member.summary, rest: [:]) {
                comparisonPanel(comparison, own: own)
            } else {
                Label("本期没有符合条件的其他成员", systemImage: "person.2.slash")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text(post == nil
                 ? "仅与计入日期、每日角色和只按排班设置相同的其他成员对比。未建档角色按班表推算。"
                 : "在同角色、相同计入日期和设置的成员中，筛选本期排过该岗位的人。指标仍统计整个期间。")
                .font(.footnote).foregroundStyle(.secondary)
        }.card()
    }

    private func comparisonPanel(_ result: DutyReport.Comparison, own: Int) -> some View {
        let maxWidth = max(Double(own), result.average, 1.0)
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            bar(member.summary.name, String(own), Double(own) / maxWidth, DS.Palette.accent)
            bar("其他 \(result.names.count) 人均值", String(format: "%.1f", result.average), result.average / maxWidth, DS.Palette.info)
            Text(metric.rawValue + "差值 " + String(format: "%+.1f", result.difference))
                .font(.headline.monospacedDigit())
            if !result.factors.isEmpty {
                Text(result.factors.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            }
            DisclosureGroup("核对比较对象") {
                ForEach(result.names, id: \.self) { name in
                    if let peer = report.members[name], let count = metric.value(peer.summary, rest: [:]) {
                        NavigationLink {
                            WorkloadDetailView(name: name, days: report.days)
                        } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                Text(String(count)).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption)
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }.font(.subheadline)
        }
    }

    private func bar(_ name: String, _ amount: String, _ ratio: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Text(name)
                Spacer()
                Text(amount).fontWeight(.semibold).monospacedDigit()
            }.font(.subheadline)
            ProgressView(value: ratio).tint(color).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A fixed name column keeps the same row height as each scrollable metric.
/// Accessibility sizes use a stacked summary instead of squeezing the columns.
struct DutyReportGrid: View {
    let report: DutyReport
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var type
    @State private var query = ""
    @State private var order = DutyWorkloadOrder()
    @State private var groupOnly = false
    @State private var selected = ""
    @State private var drill: Drill?
    private struct Drill {
        let name: String
        let metric: DutyWorkloadMetric
        var post: String?
    }

    private var visible: [PersonWorkload] {
        let scope = groupOnly ? report.people.filter(\.isGroupMember) : report.people
        return order.members(scope, store: store, query: query)
    }

    var body: some View {
        let rows = visible
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Picker("人员范围", selection: $groupOnly) {
                Text("全部成员").tag(false)
                Text("轮组别").tag(true)
            }.pickerStyle(.segmented)
            TextField("姓名或拼音", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            tools(rows.count)
            if rows.isEmpty {
                Text("当前筛选没有匹配成员").font(.subheadline).foregroundStyle(.secondary)
            } else if type >= .xLarge {
                ForEach(rows, id: \.name) { person in
                    stacked(person)
                    Divider()
                }
            } else {
                Text("点表头排序，点数字核对日期，点姓名看工作档案。")
                    .font(.footnote).foregroundStyle(.secondary)
                table(rows)
            }
        }
        .card()
        .navigationDestination(isPresented: Binding(get: { drill != nil }, set: { if !$0 { drill = nil } })) {
            if let drill, report.members[drill.name] != nil {
                WorkloadDetailView(name: drill.name, days: report.days, metric: drill.metric, post: drill.post)
                    .hidesFloatingTabBar()
            }
        }
        .navigationDestination(isPresented: Binding(get: { !selected.isEmpty }, set: { if !$0 { selected = "" } })) {
            if let member = report.members[selected] {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text(report.dateSpan).font(.headline)
                        DutyReportProfile(report: report, member: member, personal: false)
                    }
                    .frame(maxWidth: DS.readableWidth)
                    .padding(DS.Space.m)
                    .frame(maxWidth: .infinity)
                }
                .appBackground()
                .hidesFloatingTabBar()
                .navigationTitle(member.summary.name)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func tools(_ count: Int) -> some View {
        HStack {
            Text("\(count) 人").font(.headline)
            Spacer(minLength: 4)
            Menu {
                ForEach([DutyWorkloadMetric.name] + report.sortableMetrics) { metric in
                    Button(metric.rawValue) { sort(metric) }
                }
                Menu("原班表岗位") {
                    ForEach(Set(report.people.flatMap { $0.posts.keys }).sorted(), id: \.self) { post in
                        Button(post) { order.choose(.work, post: post) }
                    }
                }
            } label: {
                Label(order.title, systemImage: "slider.horizontal.3")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }
            Button { order.ascending.toggle() } label: {
                Image(systemName: order.ascending ? "arrow.up" : "arrow.down")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(order.ascending ? "改为降序" : "改为升序")
        }
    }

    private func sort(_ metric: DutyWorkloadMetric) {
        if order.metric == metric && order.post == nil { order.ascending.toggle() }
        else { order.choose(metric) }
    }

    private func header(_ metric: DutyWorkloadMetric, width: CGFloat) -> some View {
        let active = order.metric == metric && order.post == nil
        return Button { sort(metric) } label: {
            HStack(spacing: 3) {
                Text(metric.rawValue)
                if active { Image(systemName: order.ascending ? "arrow.up" : "arrow.down").font(.caption) }
            }
            .font(.subheadline.bold())
            .frame(width: width, height: 48).contentShape(Rectangle())
        }
        .foregroundStyle(active ? DS.Palette.accent : Color.secondary)
        .accessibilityLabel("按" + metric.rawValue + "排序")
        .accessibilityValue(active ? (order.ascending ? "升序" : "降序") : "")
        .accessibilityIdentifier("duty.report.sort." + metric.rawValue)
    }

    private func table(_ rows: [PersonWorkload]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                header(.name, width: 88)
                ForEach(rows, id: \.name) { person in
                    Button { selected = person.name } label: {
                        Text(person.name).lineLimit(1).minimumScaleFactor(0.75)
                            .font(.subheadline.weight(.medium))
                            .frame(width: 88, height: 48).contentShape(Rectangle())
                    }
                    .foregroundStyle(store.isMe(person.name) ? DS.Palette.accent : Color.primary)
                    .overlay(alignment: .top) { Divider() }
                    .accessibilityLabel("查看" + person.name + "的工作档案")
                }
            }
            Divider()
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    if let post = order.post {
                        column(order.title, rows: rows, width: 142, active: true, metric: .work, post: post, header: {
                            Button { order.ascending.toggle() } label: {
                                Text(post).font(.subheadline.bold()).lineLimit(2).frame(width: 142, height: 48)
                            }
                        }, value: { $0.posts[post, default: 0] })
                    }
                    ForEach(report.sortableMetrics) { metric in
                        let width = max(82, CGFloat(metric.rawValue.count) * 18 + 32)
                        column(metric.rawValue, rows: rows, width: width,
                               active: order.metric == metric && order.post == nil, metric: metric,
                               header: { header(metric, width: width) },
                               value: { metric.value($0, rest: [:]) })
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func column<Heading: View>(_ label: String, rows: [PersonWorkload], width: CGFloat, active: Bool,
                                       metric: DutyWorkloadMetric, post: String? = nil,
                                       header: () -> Heading, value: (PersonWorkload) -> Int?) -> some View {
        let values = rows.map { ($0.name, value($0).map { String($0) } ?? "—") }
        return VStack(spacing: 0) {
            header()
            ForEach(values, id: \.0) { item in
                Button {
                    drill = Drill(name: item.0, metric: metric, post: post)
                } label: {
                    Text(item.1).monospacedDigit().font(.subheadline)
                        .frame(width: width, height: 48).contentShape(Rectangle())
                }
                .overlay(alignment: .top) { Divider() }
                .accessibilityLabel(item.0 + " " + label + " " + item.1)
                .accessibilityHint("查看计入的日期")
            }
        }
        .background(active ? DS.Palette.accentSoft : .clear, in: RoundedRectangle(cornerRadius: DS.Radius.s))
    }

    private func stacked(_ p: PersonWorkload) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button { selected = p.name } label: {
                HStack {
                    Text(p.name).font(.headline).foregroundStyle(Color.primary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityHint("打开工作档案")
            if let post = order.post {
                Button { drill = Drill(name: p.name, metric: .work, post: post) } label: {
                    Text(post + "  " + String(p.posts[post, default: 0])).frame(minHeight: 44)
                }
            }
            let main: [DutyWorkloadMetric] = report.unknownHolidays ? [.work, .present, .duty] :
                [.work, .present, .duty, .holidayDuty]
            let metrics = order.post == nil && report.sortableMetrics.contains(order.metric) &&
                !main.contains(order.metric) ? [order.metric] + main : main
            ForEach(metrics) { metric in
                Button { drill = Drill(name: p.name, metric: metric) } label: {
                    HStack {
                        Text(metric.rawValue).foregroundStyle(Color.primary)
                        Spacer()
                        Text(String(metric.value(p, rest: [:]) ?? 0)).monospacedDigit()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityHint("查看计入的日期")
            }
        }
        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }
}
