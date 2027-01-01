import SwiftUI

struct DutyReportMonthView: View {
    @EnvironmentObject private var store: AppStore
    let month: DutyReport.Month
    let member: DutyReport.Member
    let days: [DayKey]
    let published: Set<DayKey>
    let known: Bool
    @State private var expanded: Bool
    @State private var selection: DayKey?
    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 44

    init(month: DutyReport.Month, member: DutyReport.Member, days: [DayKey],
         published: Set<DayKey>, known: Bool, expanded: Bool) {
        self.month = month
        self.member = member
        self.days = days
        self.published = published
        self.known = known
        _expanded = State(initialValue: expanded)
    }

    private var window: [DayKey] {
        days.filter { $0.year == month.start.year && $0.month == month.start.month }
    }

    var body: some View {
        Divider()
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if !month.days.isEmpty {
                        Text("上班 \(month.present) 天 · 遥测 \(month.duty) 次" +
                             (known ? "，其中节假日 \(month.holidayDuty) 次" : ""))
                            .font(.subheadline.bold())
                    }
                    heatmap
                    if let day = selection ?? month.days.first ?? window.first {
                        evidence(day)
                    }
                    if !month.days.isEmpty {
                        NavigationLink {
                            WorkloadDetailView(name: member.summary.name, days: window.filter(published.contains))
                        } label: {
                            Label("本月逐日明细", systemImage: "calendar")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }
                    }
                }.padding(.top, DS.Space.s)
            }
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(month.title).font(.headline)
                if month.days.isEmpty {
                    Text("没有纳入统计的日期").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("工作量 \(month.work) 天 · 纳入 \(month.days.count) / \(month.expected) 天")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    ProgressView(value: Double(month.work), total: Double(month.days.count))
                        .tint(DS.Palette.info).accessibilityHidden(true)
                }
            }.padding(.trailing, DS.Space.xs).frame(minHeight: 44)
        }
    }

    private var heatmap: some View {
        let size = max(side, 44)
        let start = window.first ?? month.start
        let weekday = Calendar.app.component(.weekday, from: start.date(calendar: .app, hour: 12))
        let offset = (weekday + 5) % 7
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            ScrollView(.horizontal) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(size), spacing: 0), count: 7), spacing: 0) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                        Text(day).font(.caption).foregroundStyle(.secondary).frame(height: size * 0.75)
                    }
                    ForEach(0..<offset, id: \.self) { _ in
                        Color.clear.frame(width: size, height: size).accessibilityHidden(true)
                    }
                    ForEach(window, id: \.self) { day in
                        dayCell(day, size)
                    }
                }
                .frame(width: size * 7)
                .padding(.bottom, DS.Space.xs)
            }
            FlowLayout(spacing: DS.Space.s, rowSpacing: DS.Space.xs) {
                legend("遥测", DS.Palette.accent)
                legend("其他上班", DS.Palette.info)
                legend("未上班", .secondary)
                legend("未纳入", .clear)
            }
        }
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.4)))
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func dayCell(_ day: DayKey, _ size: CGFloat) -> some View {
        let item = member.calendar[day]
        let active = (selection ?? month.days.first ?? window.first) == day
        let isDuty = item?.kind == .duty
        let tint: Color = isDuty ? DS.Palette.accent : (item?.working == true ? DS.Palette.info : .secondary)
        let shape = RoundedRectangle(cornerRadius: DS.Radius.s)
        return Button { selection = day } label: {
            ZStack {
                shape.fill(item == nil ? Color.clear : tint.opacity(isDuty ? 0.36 : 0.15))
                if active { shape.strokeBorder(DS.Palette.accent, lineWidth: 2) }
                Text(String(day.day)).font(.footnote.weight(isDuty ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(item == nil ? Color.secondary : Color.primary)
                if isDuty {
                    Circle().fill(tint).frame(width: 4, height: 4).frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 4)
                }
            }
            .padding(2).frame(width: size, height: size).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.description + " " + classification(day))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func classification(_ day: DayKey) -> String {
        guard let item = member.calendar[day] else {
            return published.contains(day) ? "已发布，未纳入个人统计" : "未发布"
        }
        if item.kind == .duty { return known && item.holiday ? "节假日遥测" : "遥测" }
        if item.kind == .attendance { return "上班，未计工作量" }
        return item.kind.rawValue
    }

    private func evidence(_ day: DayKey) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(day.description + " · " + classification(day)).font(.subheadline.bold())
            if let item = member.calendar[day] {
                Text("班表原值  " + (item.raw ?? "岗位空白")).font(.footnote)
                Text(item.reason).font(.footnote).foregroundStyle(.secondary)
                if store.myRosterName == member.summary.name, DutyShiftReviewView.available(day, store: store) {
                    NavigationLink { DutyShiftReviewView(day: day) } label: {
                        Label("复盘这一天的班次", systemImage: "clock.arrow.2.circlepath")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }.accessibilityIdentifier("duty.report.review")
                }
            } else if published.contains(day) {
                Text("请核对在岗范围、当天角色与手动排除记录。").font(.footnote).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
