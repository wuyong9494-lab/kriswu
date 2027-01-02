import SwiftUI

@MainActor
struct DutyRosterHorizon: View {
    @EnvironmentObject private var store: AppStore
    @ScaledMetric(relativeTo:.caption) private var minimum: CGFloat = 44
    let start: DayKey
    var manager = false
    var edit: ((DayKey) -> Void)?

    private var stale: Bool {
        store.syncLooksBroken || store.settings.syncState?.isFailure == true || store.pendingScheduleReview != nil
    }

    var body: some View {
        let carry = manager ? nil : DutyWorkbench.current(now:Date(),schedule:store.mySchedule,matcher:store.matcher,
                                                          handover:store.settings.dutyStart,calendar:.app)
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:6) {
                Text(manager ? "近期排班" : "我的七天").font(.subheadline.weight(.semibold))
                Spacer(minLength:0)
                if stale {
                    Label(store.pendingScheduleReview != nil ? "有变更待核" : "上次排班待核",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
                if let last = store.settings.lastSync {
                    Text("同步 " + last.formatted(.dateTime.month().day().hour().minute())).foregroundStyle(.secondary)
                }
            }.font(.caption)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:4) {
                    ForEach(0...7,id:\.self) { offset in
                        let day = start.adding(days:offset,calendar:.app)
                        tile(day,offset:offset,overnight:offset == 0 && carry.map { $0.day < start } == true)
                    }
                }
            }
            if let edit, store.settings.todayCardOrder.isEmpty == false {
                Button { edit(start) } label: {
                    Label("查看与编辑我的班次",systemImage:"calendar.badge.clock")
                        .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                }.font(.subheadline).accessibilityIdentifier("today.week.edit")
            }
        }.padding(.horizontal,4).accessibilityElement(children:.contain)
            .accessibilityIdentifier("today.roster.horizon")
    }

    private func tile(_ day:DayKey,offset:Int,overnight:Bool) -> some View {
        let rows = store.dayRoster(day)
        let known = store.publishedDays.contains(day)
        let summary = DutyRosterStrip.evidence(rows:rows,matcher:store.matcher,published:known,stale:stale)
        let display = manager ? nil : ShiftDisplay(raw:store.shift(on:day),matcher:store.matcher)
        let post = DutyRosterStrip.status(assigned:display?.name,covered:store.isCovered(day),stale:stale)
        let managerText = !known ? (stale ? "待核" : "未发布") : "\(summary.telemetry.count) 遥测"
        let name = manager ? managerText : (overnight ? "跨日" : post)
        let count = summary.conflicts.count
        let selected = offset == 0
        let tint = count > 0 ? DS.Palette.warning : selected ? DS.Palette.accent : DS.Palette.textSecondary
        return NavigationLink { DayRosterView(day:day) } label: {
            VStack(spacing:3) {
                Text(selected ? "今天" : offset == 1 ? "明天" : day.weekdayText)
                    .font(.caption2).foregroundStyle(tint)
                Text(day.day == 1 ? "\(day.month)/1" : "\(day.day)")
                    .font(.system(.headline,design:.rounded).monospacedDigit()).foregroundStyle(DS.Palette.textPrimary)
                Text(name).foregroundStyle(DS.Palette.textPrimary).font(.caption.weight(.medium))
                if count > 0 {
                    Label("\(count)",systemImage:"exclamationmark.triangle.fill").font(.caption2).foregroundStyle(tint)
                }
            }.fixedSize(horizontal:true,vertical:false).padding(.horizontal,2).frame(minWidth:minimum,minHeight:68)
                .background(selected ? DS.Palette.accentSoft : DS.Palette.cardSurface,in:RoundedRectangle(cornerRadius:13))
                .contentShape(Rectangle())
        }.buttonStyle(PressableStyle())
            .accessibilityLabel("\(day.dateText)，\(name)" + (count > 0 ? "，\(count) 人岗位冲突" : ""))
            .accessibilityIdentifier("today.week.\(offset)")
            .contextMenu {
                if let edit { Button("查看与编辑当天班次") { edit(day) } }
            }
    }
}
