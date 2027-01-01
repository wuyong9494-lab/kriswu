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
    let pins: [DutyGlobe.Station]
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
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
            let ordered = bookmarks.sorted(frame.contacts)
            ForEach(ordered.prefix(expanded ? ordered.count : 5)) { item in
                Divider()
                HStack(spacing: 0) {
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
                if local && pins.contains(where: { $0.id == item.id && $0.point.latitude == item.station.point.latitude && $0.point.longitude == item.station.point.longitude }) {
                    DutyOrbitStar(id: bookmarks.stationID(item.id), name: item.station.name)
                }
                }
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

@MainActor
struct DutyGlobePlans: View {
    let passes: DutyPlanner.Passes?
    let history: Bool
    let now: Date
    let data: DutyGlobe.Dataset
    let pins: [DutyGlobe.Station]
    let source: String
    let epochs: [String: Date]
    let minimum: Double
    let pause: () -> Void
    let select: (Date, DutyGlobe.Track?, DutyGlobe.Station?) -> Void
    @State private var page = 0
    @State private var auditing = false
    @State private var settings = DutyOrbitAudit.Settings()
    @State private var resolver: DutyOrbitAudit.Resolver?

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
                    if data.tracks.isEmpty || data.stations.isEmpty {
                        Text("载入星历并添加地面站坐标后，可整批核对过境窗口。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button {
                            pause()
                            auditing = true
                        } label: {
                            Label("整批核对过境窗口", systemImage: "rectangle.split.2x1")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("duty.orbit.audit")
                    }
                    Text("点圈次定位到计划开始时刻。别名可在整批核对中指定。")
                        .font(.footnote).foregroundStyle(.secondary)
                    let pageSize = 5
                    let last = (passes.events.count - 1) / pageSize
                    let current = min(page, last)
                    ForEach(passes.events.dropFirst(current * pageSize).prefix(pageSize)) { pass in
                        Divider()
                        let match = resolver?.track(pass.row, settings: settings)
                        Button { select(pass.start, match, nil) } label: {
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
        // The parent keys this panel by plan stamp and data revision. Avoid rebuilding
        // satellite identities with every animation tick.
        .onAppear {
            if resolver == nil, let passes { resolver = .init(passes: passes, data: data) }
        }
        .sheet(isPresented: $auditing) {
            if let passes {
                DutyOrbitAuditView(passes: passes, data: DutyOrbitAudit.disambiguate(data, pins: pins),
                                   source: source, epochs: epochs,
                                   minimum: minimum, settings: $settings) { date, track, station in
                    auditing = false
                    select(date, track, station)
                }
                .privacySensitive()
            }
        }
    }
}
