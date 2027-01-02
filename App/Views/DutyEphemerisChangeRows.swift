import SwiftUI

/// A shared event ledger for the orbit catalog and the imaging archive.
/// A missing delta means a difference was not defined or a boundary was clipped.
struct DutyEphemerisChangeRows: View {
    typealias Change = DutyWindowChange
    let events: [Change.Event]
    var title = "窗口变化"
    @State private var limit = 24
    @State private var mode = 0

    private var rows: [Change.Event] {
        switch mode {
        case 1: return events.filter { $0.kind != .matched }
        case 2: return events.filter { $0.kind == .ambiguous || $0.clipped || $0.nearbyOnly }
        default: return events
        }
    }
    var body: some View {
        Section {
            if events.isEmpty {
                Label("两次计算均无窗口", systemImage:"clock")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(summary).font(.subheadline.weight(.medium)).monospacedDigit()
                Picker("窗口筛选",selection:$mode) {
                    Text("全部").tag(0)
                    Text("增减与拆合").tag(1)
                    Text("需留意").tag(2)
                }.pickerStyle(.segmented)
                    .onChange(of:mode) { _ in limit = 24 }
                let list = rows
                if list.isEmpty { Text("没有符合筛选条件的变化").font(.callout).foregroundStyle(.secondary) }
                ForEach(list.prefix(limit)) { row in
                    DisclosureGroup {
                        if row.nearbyOnly {
                            Label("时段不重叠，仅按唯一的相近峰值配对，请复核。",systemImage:"clock.badge.questionmark")
                                .foregroundStyle(DS.Palette.warning).font(.footnote)
                        }
                        if row.clipped {
                            Text("边界截断，受影响的时间和侧摆差不作判断。")
                                .foregroundStyle(DS.Palette.warning).font(.footnote)
                        }
                        if row.kind == .matched {
                            if let delta = row.startDelta { LabeledContent("进入",value:shift(delta)) }
                            if let delta = row.endDelta { LabeledContent("离开",value:shift(delta)) }
                            if let delta = row.rollDelta {
                                LabeledContent("侧摆差 · 右正",value:String(format:"%+.4f°",delta))
                            }
                        }
                        samples(row.old,version:"A")
                        samples(row.new,version:"B")
                    } label: {
                        badge(row)
                    }
                }
                if limit < list.count {
                    Button("继续查看 · 余 \(list.count-limit) 组") { limit += 24 }
                }
            }
        } header: {
            Text(title + " · \(events.count) 组")
        } footer: {
            if !events.isEmpty {
                Text("UTC · B 减 A。按同星同目标的时段重叠配对，无重叠时仅接受唯一相近峰值。截断、近邻和歧义列在「需留意」。")
            }
        }
    }

    private var summary: String {
        let counts = Dictionary(grouping:events,by:\.kind).mapValues(\.count)
        return Change.Kind.allCases.compactMap { k in
            counts[k].map { k.rawValue+" \($0)" }
        }.joined(separator:"　")
    }

    private func shift(_ seconds: Double) -> String {
        if abs(seconds) < 0.0005 { return "无变化（< 1 ms）" }
        let magnitude = abs(seconds)
        return (seconds < 0 ? "提前 " : "延后 ") + String(format:"%.3f s",magnitude)
    }

    private func badge(_ row: Change.Event) -> some View {
        let w = row.new.first ?? row.old.first
        let review = row.kind == .ambiguous || row.clipped || row.nearbyOnly
        return VStack(alignment:.leading,spacing:5) {
            HStack(alignment:.firstTextBaseline) {
                Text(row.kind.rawValue).font(.subheadline.bold())
                    .foregroundStyle(review ? DS.Palette.warning : DS.Palette.accent)
                if row.clipped { Text("截断").font(.caption).foregroundStyle(DS.Palette.warning) }
                if row.nearbyOnly { Text("近邻").font(.caption).foregroundStyle(DS.Palette.warning) }
                Spacer(minLength:4)
                if let d = row.peakDelta {
                    Text(shift(d)).font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text("\(row.old.count) → \(row.new.count)").font(.subheadline).monospacedDigit()
                }
            }
            if let w {
                Text(w.track+" · "+w.target).font(.subheadline)
                Text((row.new.isEmpty ? "A" : "B")+"  "+DutySTK.stamp(w.peak))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }

    @ViewBuilder private func samples(_ data: [Change.Window],version:String) -> some View {
        ForEach(data.indices,id:\.self) { i in
            let w = data[i]
            VStack(alignment:.leading,spacing:4) {
                Text(version+"  ·  "+w.track+"  /  "+w.target).font(.subheadline.weight(.semibold))
                Text((w.clippedStart ? "已入 " : "进入 ")+DutySTK.stamp(w.start))
                Text((w.roll == nil ? "峰值 " : "中心 ")+DutySTK.stamp(w.peak))
                Text((w.clippedEnd ? "仍在 " : "离开 ")+DutySTK.stamp(w.end))
                if let roll = w.roll {
                    let name = roll == 0 ? "零侧摆" : roll < 0 ? "左摆" : "右摆"
                    Text(name+String(format:" %.4f°",abs(roll))).font(.callout.bold())
                }
            }.font(.caption.monospacedDigit()).padding(.vertical,4)
        }
    }
}
