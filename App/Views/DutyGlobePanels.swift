import SwiftUI

struct DutyGlobeTransport: View {
    @Binding var clock: DutyGlobe.Clock
    @Binding var playing: Bool
    @Binding var speed: Int
    let interval: ClosedRange<Date>?
    let hasImport: Bool
    let clear: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("推演时间").font(.headline)
                Spacer()
                Button("现在") { playing = false; clock.restart(at: Date()) }
                    .frame(minHeight: 44)
            }
            DatePicker("推演时间", selection: Binding(get: { clock.date }, set: { playing = false; clock.seek($0) }))
                .labelsHidden()
            Picker("推演跨度", selection: Binding(get: { clock.horizon }, set: { clock.resize(to: $0) })) {
                ForEach(DutyGlobe.Clock.Horizon.allCases, id: \.self) { horizon in
                    Text(horizon == .week ? "7 天" : "\(horizon.rawValue) 小时").tag(horizon)
                }
            }
            .pickerStyle(.segmented)
            VStack(spacing: 0) {
                Slider(value: Binding(get: { clock.offset }, set: { playing = false; clock.scrub(to: $0) }),
                       in: 0...clock.horizon.duration)
                    .accessibilityLabel("时间轴")
                    .accessibilityValue(clock.date.formatted(date: .abbreviated, time: .standard))
                HStack {
                    Text(clock.start, format: .dateTime.month().day().hour().minute())
                    Spacer()
                    Text(clock.end, format: .dateTime.month().day().hour().minute())
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Menu {
                    Picker("播放速度", selection: $speed) {
                        ForEach([1, 10, 60, 300, 900], id: \.self) { value in
                            Text("\(value)×").tag(value)
                        }
                    }
                } label: {
                    Text("\(speed)×").font(.callout.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("播放速度 \(speed) 倍")
                Spacer(minLength: 0)
                HStack(spacing: DS.Space.xs) {
                    step(seconds: -60)
                    Button {
                        if !playing {
                            if let interval, clock.date < interval.lowerBound || clock.date >= interval.upperBound {
                                clock.restart(at: interval.lowerBound)
                            } else if clock.date >= clock.end {
                                clock.restart(at: clock.start)
                            }
                        }
                        playing.toggle()
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .frame(width: 50, height: 50)
                            .foregroundStyle(.white)
                            .background(DS.Palette.accentFill, in: Circle())
                    }
                    .accessibilityLabel(playing ? "暂停" : "播放")
                    step(seconds: 60)
                }
                Spacer(minLength: 0)
                Text(clock.date, format: .dateTime.hour().minute().second())
                    .font(.caption.monospacedDigit())
            }
            if hasImport {
                Divider()
                if let interval {
                    Button {
                        playing = false
                        clock.restart(at: interval.lowerBound)
                    } label: {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Label("星历时段 · 跳到起点", systemImage: "clock.arrow.circlepath")
                            Text(interval.lowerBound.formatted(date: .abbreviated, time: .standard))
                            Text(interval.upperBound.formatted(date: .abbreviated, time: .standard))
                        }
                        .font(.footnote.monospacedDigit())
                    }
                }
                Button("清除本次导入", action: clear).frame(minHeight: 44)
            }
        }
    }

    private func step(seconds: Double) -> some View {
        Button {
            playing = false
            clock.seek(clock.date.addingTimeInterval(seconds))
        } label: {
            Image(systemName: seconds > 0 ? "goforward.60" : "gobackward.60")
                .font(.title2).frame(width: 44, height: 44)
        }
        .accessibilityLabel(seconds > 0 ? "前进一分钟" : "后退一分钟")
    }
}

@MainActor
struct DutyGlobeStations: View {
    let frame: DutyGlobeFrame
    @Binding var minimum: Double
    let local: Bool
    let center: (DutyGlobe.Point) -> Void
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Label(frame.focus == nil ? "地面站" : "可见站点 \(frame.contacts.filter(\.visible).count)/\(frame.contacts.count)",
                      systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)
                Spacer(minLength: 0)
                if frame.focus != nil {
                    Menu {
                        Picker("最低仰角", selection: $minimum) {
                            ForEach(Array(Set([0.0, 5, 10, 15, 20, 25, 30, minimum])).sorted(), id: \.self) { value in
                                Text("\(Int(value))°").tag(value)
                            }
                        }
                    } label: {
                        Text("最低仰角 \(Int(minimum))°").frame(minHeight: 44)
                    }
                }
            }
            if frame.contacts.isEmpty {
                Text("本机暂无站点坐标。可在站点总览标记，或与星历一同导入。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(frame.contacts.prefix(expanded ? frame.contacts.count : 5)) { item in
                Divider()
                Button { center(item.station.point) } label: {
                    layout {
                        Label(item.station.name, systemImage: item.visible ? "dot.radiowaves.left.and.right" : "mappin")
                            .foregroundStyle(item.visible ? DS.Palette.success : DS.Palette.textPrimary)
                        Spacer(minLength: 0)
                        if let elevation = item.elevation {
                            Text((item.visible ? "可见 " : "未达 ") + String(format: "%.1f°", elevation))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(item.visible ? DS.Palette.success : DS.Palette.textSecondary)
                        }
                        Image(systemName: "scope")
                    }
                    .contentShape(Rectangle())
                    .frame(minHeight: 44)
                }
                .accessibilityHint("在地球上居中显示此站点")
            }
            if frame.contacts.count > 5 {
                Button(expanded ? "收起" : "查看全部 \(frame.contacts.count) 站") { expanded.toggle() }
                    .frame(minHeight: 44)
            }
            if local {
                NavigationLink { DutyStationOverview() } label: {
                    Label("站点总览", systemImage: "map").frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct DutyGlobePlans: View {
    let passes: DutyPlanner.Passes?
    let history: Bool
    let now: Date
    let tracks: [DutyGlobe.Track]
    let select: (DutyPlanner.Pass, DutyGlobe.Track?) -> Void
    @State private var page = 0

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(history ? "数传计划 · 已恢复本机批次" : "本机数传计划", systemImage: "calendar.badge.clock")
                .font(.headline)
            if let passes {
                if let imported = passes.batchDate {
                    Text("导入于 " + imported.formatted(date: .abbreviated, time: .shortened) + " · 本机时间")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if passes.events.isEmpty {
                    Text("暂无可定位到时间的圈次").foregroundStyle(.secondary)
                } else {
                    Text("点圈次定位到计划开始时刻。卫星名称或编号需与星历一致。")
                        .font(.footnote).foregroundStyle(.secondary)
                    let pageSize = 5
                    let last = (passes.events.count - 1) / pageSize
                    let current = min(page, last)
                    ForEach(passes.events.dropFirst(current * pageSize).prefix(pageSize)) { pass in
                        Divider()
                        let match = tracks.first(where: { $0.name == pass.row.satellite })
                            ?? tracks.first(where: { $0.name == pass.row.satelliteID })
                        Button { select(pass, match) } label: {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(pass.title).font(.callout.weight(.medium))
                                Text(pass.start.formatted(date: .abbreviated, time: .standard))
                                    .monospacedDigit().foregroundStyle(.secondary)
                                if (pass.end ?? pass.start) <= now {
                                    Text("已过时段 · 回看").font(.footnote).foregroundStyle(.secondary)
                                } else if pass.start <= now {
                                    Text("计划时段内").font(.footnote).foregroundStyle(DS.Palette.accent)
                                }
                                if match?.position(at: pass.start) == nil {
                                    Text(match == nil ? "未匹配星历，跳到计划时间" : "星历未覆盖该时刻")
                                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                    }
                    if last > 0 {
                        HStack {
                            Button("上一页") { page = current - 1 }.disabled(current == 0)
                            Spacer()
                            Text("\(current + 1)/\(last + 1)").monospacedDigit()
                            Spacer()
                            Button("下一页") { page = current + 1 }.disabled(current == last)
                        }
                        .frame(minHeight: 44)
                    }
                }
                if passes.missingStart > 0 {
                    Text("另有 \(passes.missingStart) 条缺少可靠时间。").font(.footnote).foregroundStyle(DS.Palette.warning)
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
