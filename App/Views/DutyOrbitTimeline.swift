import SwiftUI

/// Interaction remains in the same clock when the sheet, camera or basemap changes.
struct DutyOrbitTimeline: View {
    @Binding var clock: DutyGlobe.Clock
    @Binding var playing: Bool
    @Binding var speed: Int
    @Binding var fineStep: Bool
    @Binding var details: Bool
    let fullscreen: Bool
    let peaks: [Date]
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: 0) {
            let stack = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            stack {
                HStack(spacing: 0) {
                    step(-1)
                    Button(action: toggle) {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44)
                            .background(DS.Palette.accentSoft, in: Circle())
                    }.accessibilityLabel(playing ? "暂停" : "播放")
                    step(1)
                }
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Button { details.toggle() } label: {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(clock.date, format: .dateTime.month().day())
                                .font(.caption).foregroundStyle(.secondary)
                            Text(clock.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                                .font(.callout.weight(.medium)).monospacedDigit()
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("调整时间").accessibilityIdentifier("duty.orbit.time")
                    Menu {
                        Picker("播放速度", selection: $speed) {
                            ForEach([1, 10, 60, 300, 900], id: \.self) { Text("\($0)×").tag($0) }
                        }
                        Picker("步长", selection: $fineStep) {
                            Text("1 秒").tag(true)
                            Text("1 分钟").tag(false)
                        }
                        Button("回到现在") { playing = false; clock.restart(at: Date()) }
                        if !peaks.isEmpty {
                            Button("上一个过境最高点") { jump(-1) }
                            Button("下一个过境最高点") { jump(1) }
                        }
                    } label: {
                        Text("\(speed)×").font(.footnote.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("时间控制，播放速度 \(speed) 倍")
                }
            }
            ZStack(alignment: .bottom) {
                Slider(value: Binding(get: { clock.offset }, set: { playing = false; clock.scrub(to: $0) }),
                       in: 0...clock.horizon.duration)
                    .accessibilityLabel(fullscreen ? "全屏时间轴" : "时间轴")
                    .accessibilityValue(clock.date.formatted(date: .abbreviated, time: .standard))
                if !peaks.isEmpty {
                    Canvas { context, bounds in
                        for instant in peaks where instant >= clock.start && instant <= clock.end {
                            let x = bounds.width * instant.timeIntervalSince(clock.start) / clock.horizon.duration
                            context.fill(Path(ellipseIn: CGRect(x: x - 2, y: 0, width: 4, height: 4)), with: .color(DS.Palette.warning))
                        }
                    }.frame(height: 4).padding(.horizontal, 14).allowsHitTesting(false)
                }
            }
            if details && fullscreen {
                DatePicker("时间", selection: Binding(get: { clock.date }, set: { playing = false; clock.seek($0) })).labelsHidden()
            }
        }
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
