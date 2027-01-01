import SwiftUI

@MainActor
struct DutyOrbitLayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var layers: DutyOrbitLayers
    @Binding var names: Bool
    @Binding var labels: Bool
    @Binding var trails: Bool
    let frame: DutyGlobeFrame
    let map: Bool
    let scene: Bool
    let clouds: Bool
    let aim: (DutyOrbitLayers.Camera) -> Void

    private func available(_ camera: DutyOrbitLayers.Camera) -> Bool {
        switch camera {
        case .free: return true
        case .chase: return frame.vehicles.first(where: { $0.palette == 0 })?.forward != nil
        case .nadir: return frame.focus != nil
        case .site: return frame.targetPoint != nil
        }
    }

    private var cameras: some View {
        Section {
            ForEach(DutyOrbitLayers.Camera.allCases, id: \.rawValue) { camera in
                Button {
                    aim(camera)
                    dismiss()
                } label: {
                    HStack {
                        Label(camera.rawValue, systemImage: camera.symbol)
                        Spacer()
                        if camera == layers.camera { Image(systemName: "checkmark") }
                    }.contentShape(Rectangle())
                }
                .disabled(!available(camera))
                .accessibilityAddTraits(camera == layers.camera ? .isSelected : [])
            }
        } header: {
            Text("三维视角")
        } footer: {
            Text("跟飞和俯视需要当前轨迹，聚焦选点需要先长按地球。拖动或缩放可退出锁定。三维高度经过缩放，模型仅作朝向示意。")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if scene { cameras }
                Section {
                    Toggle("经纬网 · 15°", isOn: $layers.grid).accessibilityIdentifier("duty.globe.grid")
                    Toggle("晨昏线", isOn: $layers.terminator)
                    if !map { Toggle("离线地名", isOn: $names) }
                    Toggle("地面站", isOn: $layers.stations)
                    if scene { Toggle("可见范围与星地连线", isOn: $layers.links) }
                } header: { Text("地表") }
                if !frame.tracks.isEmpty {
                    Section {
                        Toggle("卫星名称", isOn: $labels)
                        Toggle("卫星轨迹", isOn: $trails)
                        if scene { Toggle("主星地面投影", isOn: $layers.ground).disabled(!trails) }
                        if frame.replay != nil { Toggle("成像区域与条带", isOn: $layers.showImaging) }
                    } header: { Text("在轨") } footer: {
                        Text("实线为推演时刻之后的轨迹，虚线为此前轨迹。点按轨迹可跳到对应时刻。")
                    }
                }
                if clouds {
                    Section {
                        VStack(alignment: .leading) {
                            Text("红外云图不透明度 \(Int((100 * layers.opacity).rounded()))%")
                            Slider(value: $layers.opacity, in: 0.1...1, step: 0.05)
                                .accessibilityLabel("云图不透明度")
                        }
                    }
                }
            }
            .appList()
            .navigationTitle("视角与图层").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.globe.layers.done")
                }
            }
        }
    }
}

@MainActor
struct DutyOrbitSurveyTools: View {
    @Binding var survey: DutyOrbitSurvey
    let hasTrack: Bool
    let analyze: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("地图测量", systemImage: "ruler").font(.headline)
                Spacer(minLength: 8)
                Button("完成") { survey = DutyOrbitSurvey() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("duty.globe.measure.done")
            }
            Text(survey.summary).font(.body.weight(.medium).monospacedDigit())
                .accessibilityIdentifier("duty.globe.measure.summary")
            if let issue = survey.issue {
                Text(issue).font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            ViewThatFits(in: .horizontal) {
                HStack { controls }
                VStack(alignment: .leading) { controls }
            }.font(.subheadline)
            if survey.closed && hasTrack {
                Button(action: analyze) {
                    Label("分析此区域的成像机会", systemImage: "viewfinder")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(DS.Palette.accentFill, in: Capsule())
                }.accessibilityIdentifier("duty.globe.measure.imaging")
            } else {
                Text("按 WGS84 椭球测量水平距离，面积为局部估算。测量点仅在本次测量中保留。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Button { survey.undo() } label: {
            Label("撤销", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
        }.disabled(survey.points.isEmpty)
        Button { survey.closeLoop() } label: {
            Label("闭合算面积", systemImage: "pentagon").frame(minHeight: 44)
        }.disabled(survey.closed || survey.points.count < 3).accessibilityIdentifier("duty.globe.measure.area")
        Button { survey = DutyOrbitSurvey(active: true) } label: {
            Label("清空", systemImage: "trash").frame(minHeight: 44)
        }.disabled(survey.points.isEmpty)
    }
}

@MainActor
struct DutyOrbitReplayControls: View {
    let frame: DutyGlobeFrame
    let replay: DutyOrbitReplay
    @Binding var clock: DutyGlobe.Clock
    @Binding var playing: Bool
    @Binding var speed: Int
    let toggle: () -> Void
    let close: () -> Void

    private var row: DutyImaging.Candidate { replay.candidate }
    private var start: Date { replay.window.start }
    private var duration: Double { max(0, replay.window.end.timeIntervalSince(start)) }
    private var offset: Double { max(0, min(duration, clock.date.timeIntervalSince(start))) }

    private func position(_ value: Double) {
        playing = false
        clock.seek(start.addingTimeInterval(max(0, min(duration, value))))
    }

    private var angles: some View {
        Group {
            if let track = frame.track, track.id == row.track,
               let sample = DutyImaging.geometry(track: track, target: row.target.point, at: clock.date) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text(sample.rollText).foregroundStyle(DS.Palette.accent)
                        Text(sample.pitchText)
                        Text(String(format: "%.1f km", sample.range))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sample.rollText).foregroundStyle(DS.Palette.accent)
                        Text(sample.pitchText)
                        Text(String(format: "斜距 %.1f km", sample.range))
                    }
                }.font(.subheadline.weight(.medium).monospacedDigit())
            } else {
                Text("该时刻无有效指向解").font(.subheadline).foregroundStyle(DS.Palette.warning)
            }
        }
    }

    private func step(_ delta: Double) -> some View {
        Button { position(offset + delta) } label: {
            Image(systemName: delta < 0 ? "backward.end.fill" : "forward.end.fill")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(delta < 0 ? "后退 0.1 秒" : "前进 0.1 秒")
    }

    @ViewBuilder private var transport: some View {
        HStack(spacing: 0) {
            step(-0.1)
            Button(action: toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .background(DS.Palette.accentSoft, in: Circle())
            }
            .accessibilityLabel(playing ? "暂停回放" : "播放成像窗口")
            .accessibilityIdentifier("duty.globe.replay.play")
            .disabled(duration == 0)
            step(0.1)
        }
        HStack {
            Menu {
                Picker("回放速度", selection: $speed) {
                    ForEach([1, 2, 5, 10], id: \.self) { Text("\($0)×").tag($0) }
                }
            } label: { Text("\(speed)×").frame(minWidth: 44, minHeight: 44) }
            Button("最佳时刻") {
                playing = false
                clock.seek(row.instant)
            }.frame(minHeight: 44).accessibilityIdentifier("duty.globe.replay.best")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text((replay.wholePass ? "可见过境 · " : "成像回放 · ") + row.track).font(.subheadline.weight(.semibold))
                    Text(clock.date, format: .dateTime.month().day().hour().minute().second().secondFraction(.fractional(1)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("退出回放").accessibilityIdentifier("duty.globe.replay.close")
            }
            angles
            if replay.wholePass {
                let active = clock.date >= row.window.start && clock.date <= row.window.end
                Text(active ? "处于成像候选窗口" : "可见，当前在成像候选窗口外")
                    .font(.caption).foregroundStyle(active ? DS.Palette.accent : DS.Palette.warning)
            }
            Slider(value: Binding(get: { offset }, set: position), in: 0...max(0.001, duration))
                .disabled(duration == 0)
                .accessibilityLabel("成像窗口时间轴")
                .accessibilityValue(String(format: "%.1f 秒，共 %.1f 秒", offset, duration))
            HStack {
                Text(start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                Spacer()
                Text(String(format: "%.1f / %.1f 秒", offset, duration))
                Spacer()
                Text(replay.window.end, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { transport }
                VStack(alignment: .leading) { transport }
            }.font(.subheadline.weight(.medium))
            Text(row.swath == nil ? "几何指向需求 · 无有效载荷条带" : frame.layers.showImaging ? "青色为候选时刻对应的单景或推扫估算范围，角度为当前时刻所需指向" : "成像范围已隐藏，角度为当前时刻所需指向")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
