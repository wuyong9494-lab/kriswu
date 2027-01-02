import SwiftUI

/// Interaction remains in the same clock when the sheet, camera or basemap changes.
struct DutyOrbitTimeline: View {
    @Binding var clock: DutyGlobe.Clock
    @Binding var playing: Bool
    @Binding var speed: Int
    @Binding var fineStep: Bool
    @Binding var details: Bool
    @Binding var reverse: Bool
    let fullscreen: Bool
    let track: DutyGlobe.Track?
    @Binding var displayTime: DutyGlobe.DisplayTime
    let windows: [DutyGlobeAccess.Window]
    var peaks: [Date] { windows.map(\.peak) }
    let toggle: () -> Void
    @State private var intervals: [ClosedRange<Date>] = []
    @State private var exact = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: 0) {
            let stack = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            stack {
                HStack(spacing: 0) {
                    step(-1)
                    Button(action: toggle) {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .rotationEffect(.degrees(reverse && !playing ? 180 : 0))
                            .frame(width: 44, height: 44)
                            .background(DS.Palette.accentSoft, in: Circle())
                    }.accessibilityLabel(playing ? "暂停" : reverse ? "反向播放" : "播放")
                        .accessibilityIdentifier("duty.world.play")
                    step(1)
                }
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Button { playing = false; exact = true } label: {
                        VStack(alignment: .trailing, spacing: 0) {
                            let stamp = displayTime.stamp(clock.date)
                            Text(displayTime.rawValue + "  " + String(stamp.dropFirst(5).prefix(5)))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(String(stamp.suffix(12))).font(.callout.weight(.semibold).monospacedDigit())
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("调整时间").accessibilityIdentifier("duty.orbit.time")
                    timingMenu
                }
            }
            VStack(spacing: 0) {
                Slider(value: Binding(get: { clock.offset }, set: { playing = false; clock.scrub(to: $0) }),
                       in: 0...clock.horizon.duration)
                    .accessibilityLabel(fullscreen ? "全屏时间轴" : "时间轴")
                    .accessibilityValue(displayTime.rawValue + " " + displayTime.stamp(clock.date))
                DutyOrbitTimeRuler(start: clock.start, end: clock.end, intervals: intervals,
                                   peaks: peaks, windows:windows.map { $0.start...$0.end }).equatable()
            }
            if details && fullscreen {
                DatePicker(displayTime.rawValue,selection:Binding(get:{clock.date},set:{playing = false;clock.seek($0)}))
                    .labelsHidden().environment(\.timeZone,displayTime.zone)
            }
        }.onAppear { intervals = track?.orbitIntervals ?? [] }
            .onChange(of: track?.id) { _ in intervals = track?.orbitIntervals ?? [] }
            .sheet(isPresented:$exact) {
                DutyWorldTime(clock:clock,track:track,peaks:peaks.filter { $0 >= clock.start && $0 <= clock.end }) { time in
                    playing = false
                    clock.seek(time)
                }
            }
    }

    private var timingMenu: some View {
        Menu {
            Button {
                playing = false
                reverse.toggle()
            } label: {
                Label(reverse ? "切为正向播放" : "切为反向播放", systemImage:reverse ? "forward" : "backward")
            }.accessibilityIdentifier("duty.world.reverse")
            Button("时间与圈次") { playing = false; exact = true }
            DutyOrbitTimePicker(displayTime:$displayTime)
            if let item = DutyGlobeAccess.Report.focused(windows,time:clock.date) {
                Section((item.start > clock.date ? "下一窗 · " : "当前窗口 · ") + item.station.name) {
                    event(item.clippedStart ? "截取起点" : "入站",item.start)
                    event("最高点",item.peak)
                    event(item.clippedEnd ? "截取终点" : "出站",item.end)
                }
            }
            Button(details ? "收起时间设置" : "时间范围与设置") { playing = false; details.toggle() }
            Picker("播放速度", selection: $speed) {
                ForEach([1, 10, 60, 300, 900], id: \.self) { Text("\($0)×").tag($0) }
            }
            Picker("步长", selection: $fineStep) {
                Text("1 秒").tag(true)
                Text("1 分钟").tag(false)
            }
            jumpCommands
        } label: {
            Text((reverse ? "−" : "") + "\(speed)×").font(.footnote.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("时间控制，播放速度 \(speed) 倍")
            .accessibilityIdentifier("duty.world.speed")
    }

    @ViewBuilder private var jumpCommands: some View {
        Button("回到现在") { playing = false; clock.restart(at: Date()) }
        if let start = intervals.first?.lowerBound {
            Button("回到当前卫星首个样本") { playing = false; clock.restart(at: start) }
        }
        if intervals.count > 1 {
            Button("上一段星历") { jumpSegment(-1) }
                .disabled((intervals.first?.upperBound ?? clock.date) >= clock.date)
            Button("下一段星历") { jumpSegment(1) }
                .disabled((intervals.last?.lowerBound ?? clock.date) <= clock.date)
            Text("已载入 \(intervals.count) 段独立星历")
        }
        if !peaks.isEmpty {
            Button("上一个过境最高点") { jump(-1) }
            Button("下一个过境最高点") { jump(1) }
        }
    }

    private func event(_ title:String,_ date:Date) -> some View {
        Button(title + " " + String(displayTime.stamp(date,milliseconds:false).dropFirst(5))) {
            playing = false
            clock.seek(date)
        }
    }

    private func jumpSegment(_ direction: Int) {
        let date = clock.date
        let next = direction > 0 ? intervals.first(where: { $0.lowerBound > date }) : intervals.last(where: { $0.upperBound < date })
        if let next { playing = false; clock.seek(next.lowerBound) }
    }

    private func step(_ direction: Int) -> some View {
        let seconds = fineStep ? 1 : 60
        return Button {
            playing = false
            clock.seek(clock.date.addingTimeInterval(Double(direction * seconds)))
        } label: {
            Image(systemName: direction > 0 ? "forward.end.fill" : "backward.end.fill")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel((direction > 0 ? "前进" : "后退") + "\(seconds) 秒")
        .accessibilityIdentifier(direction > 0 ? "duty.orbit.step.next" : "duty.orbit.step.previous")
    }

    private func jump(_ direction: Int) {
        let next = direction > 0 ? peaks.filter { $0 > clock.date }.min() : peaks.filter { $0 < clock.date }.max()
        if let next { playing = false; clock.seek(next) }
    }
}

/// Redraw only when the time extent or its event set changes. The moving
/// slider need not rerasterize every interval on every playback tick.
private struct DutyOrbitTimeRuler: View, Equatable {
    let start: Date
    let end: Date
    let intervals: [ClosedRange<Date>]
    let peaks: [Date]
    let windows: [ClosedRange<Date>]

    var body: some View {
        let duration = end.timeIntervalSince(start)
        return Canvas { context, size in
            func x(_ date: Date) -> CGFloat {
                size.width * CGFloat(date.timeIntervalSince(start) / duration)
            }
            for tick in 0...24 {
                let height: CGFloat = tick.isMultiple(of: 6) ? 8 : 4
                let rect = CGRect(x: size.width * CGFloat(tick)/24, y: 0, width: 1, height: height)
                context.fill(Path(rect), with: .color(Color.secondary.opacity(0.55)))
            }
            for segment in intervals where segment.upperBound >= start && segment.lowerBound <= end {
                let left = x(max(start, segment.lowerBound))
                let width = x(min(end, segment.upperBound)) - left
                let rect = CGRect(x: left, y: 5, width: max(1, width), height: 3)
                context.fill(Path(rect), with: .color(.teal))
            }
            for segment in windows where segment.upperBound >= start && segment.lowerBound <= end {
                let left = x(max(start,segment.lowerBound))
                let width = x(min(end,segment.upperBound)) - left
                let bar = CGRect(x:left,y:0,width:max(2,width),height:4)
                context.fill(Path(bar),with:.color(DS.Palette.accent))
            }
            for instant in peaks where instant >= start && instant <= end {
                let marker = CGRect(x: x(instant) - 3, y: 1, width: 6, height: 6)
                context.fill(Path(ellipseIn: marker), with: .color(DS.Palette.warning))
            }
        }
        .frame(height: 8).padding(.horizontal, 14).allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct DutyOrbitTimePicker: View {
    @Binding var displayTime: DutyGlobe.DisplayTime
    var body: some View {
        Picker("时间轴时区",selection:$displayTime) {
            ForEach(DutyGlobe.DisplayTime.allCases,id:\.self) { scale in
                Text(scale.rawValue).tag(scale)
            }
        }.accessibilityIdentifier("duty.orbit.timeZone")
    }
}
