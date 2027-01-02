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
    let allowFiles: Bool
    let toggleCloud: () -> Void
    let cloudPoint: (() -> Void)?
    let locate: (DutyGlobe.Point) -> Void
    let aim: (DutyOrbitLayers.Camera) -> Void

    private func available(_ camera: DutyOrbitLayers.Camera) -> Bool {
        switch camera {
        case .free: return true
        case .chase: return frame.vehicles.first(where: { $0.palette == 0 })?.forward != nil
        case .nadir: return frame.focus != nil
        case .observer: return frame.visibleFromTarget
        case .sensor: return frame.payloadAim != nil
        case .payload: return frame.projection?.center != nil && layers.showImaging
        case .constellation: return frame.tracks.count > 1
        case .site: return frame.targetPoint != nil
        }
    }

    private var cameras: some View {
        Section {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:90),spacing:8)], spacing:8) {
                ForEach(DutyOrbitLayers.Camera.allCases, id: \.rawValue) { camera in
                    if camera != .payload || frame.replay != nil { button(camera) }
                }
            }.listRowInsets(EdgeInsets(top:4,leading:0,bottom:4,trailing:0))
                .listRowBackground(Color.clear)
        } header: {
            Text("三维视角")
        } footer: {
            Text("长按地球选择可见目标后可切到相机或地面视角。拖动解除锁定，画面为几何预览。")
        }
    }

    private func button(_ camera: DutyOrbitLayers.Camera) -> some View {
        let active = camera == layers.camera
        let enabled = available(camera)
        return Button {
            aim(camera)
            dismiss()
        } label: {
            VStack(spacing:6) {
                Image(systemName:camera.symbol).font(.headline)
                Text(camera.rawValue).font(.caption.weight(.semibold))
            }
            .frame(maxWidth:.infinity,minHeight:60)
            .padding(.vertical,3)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.accentColor : DS.Palette.cardSurface, in:RoundedRectangle(cornerRadius:15))
            .contentShape(Rectangle())
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .buttonStyle(.plain)
        .accessibilityIdentifier("duty.world.camera." + camera.code)
        .accessibilityAddTraits(active ? .isSelected : [])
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
                    if scene {
                        Toggle("可见范围与星地连线", isOn: $layers.links)
                        Toggle("夜间城市灯光",isOn:$layers.lights).accessibilityIdentifier("duty.world.night")
                    }
                } header: { Text("地表") }
                if !frame.tracks.isEmpty {
                    Section {
                        if scene {
                            Toggle("增强卫星模型与轨道高度",isOn:$layers.enhanced).accessibilityIdentifier("duty.world.scale")
                        }
                        Toggle("卫星名称", isOn: $labels)
                        Toggle("卫星轨迹", isOn: $trails)
                        if trails {
                            Picker("轨迹时段",selection:$layers.arc) {
                                ForEach(DutyArcFilter.Span.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            Picker("轨道方向",selection:$layers.leg) {
                                ForEach(DutyArcFilter.Leg.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            Toggle("仅绘制主星轨迹",isOn:$layers.primaryOnly)
                            if layers.arc == .revolution {
                                Text("按相邻两次升交点截取。缺少边界或有断段的轨道不绘制，不外推。").font(.footnote)
                            }
                        }
                        if scene { Toggle("主星地面投影", isOn: $layers.ground).disabled(!trails) }
                        if frame.replay != nil { Toggle("成像区域与条带", isOn: $layers.showImaging) }
                    } header: { Text("在轨") } footer: {
                        Text("实线为未来，虚线为过去，点按轨迹定位。关闭增强后，高度按球形地球等比例显示。模型朝向为沿轨示意。")
                    }
                }
                Section("气象") {
                    Button(clouds ? "关闭红外云图" : "加载红外云图") { toggleCloud(); dismiss() }
                    if let cloudPoint { Button("点位云量") { cloudPoint(); dismiss() } }
                }
                if allowFiles {
                    DutyWorldTerrainControls(layers:$layers) { point in
                        locate(point)
                        dismiss()
                    }
                    if let track = frame.track {
                        NavigationLink {
                            DutyWorldMovieView(track:track, date:frame.date, replay:frame.replay)
                        } label: {
                            Label("导出轨迹回放视频",systemImage:"video")
                        }
                        .accessibilityIdentifier("duty.world.movie")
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
    @Binding var reverse: Bool
    @Binding var layers: DutyOrbitLayers
    @Binding var displayTime: DutyGlobe.DisplayTime
    let scene: Bool
    let aim: (DutyOrbitLayers.Camera) -> Void
    let toggle: () -> Void
    let close: () -> Void

    private var row: DutyImaging.Candidate { replay.candidate }
    private var start: Date { replay.interval.lowerBound }
    private var duration: Double { max(0, replay.interval.upperBound.timeIntervalSince(start)) }
    private var offset: Double { max(0, min(duration, clock.date.timeIntervalSince(start))) }

    private func position(_ value: Double) {
        playing = false
        clock.seek(start.addingTimeInterval(max(0, min(duration, value))))
    }

    private var angles: some View {
        Group {
            if let sample = frame.projection?.requirement {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text("需求 " + sample.rollText).foregroundStyle(DS.Palette.accent)
                        Text(sample.pitchText)
                        Text(String(format: "%.1f km", sample.range))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("需求 " + sample.rollText).foregroundStyle(DS.Palette.accent)
                        Text(sample.pitchText)
                        Text(String(format: "斜距 %.1f km", sample.range))
                    }
                }.font(.subheadline.weight(.medium).monospacedDigit())
            } else {
                Text("该时刻无有效指向解").font(.subheadline).foregroundStyle(DS.Palette.warning)
            }
        }
    }

    private var payloadMenu: some View {
        Menu {
            if scene {
                Section("视角") {
                    camera(.payload, available:frame.projection?.center != nil)
                    camera(.sensor, available:frame.payloadAim != nil)
                    camera(.site, available:frame.targetPoint != nil)
                    camera(.nadir, available:frame.focus != nil)
                }
            }
            if replay.attitude != nil {
                Picker("光轴来源",selection:$layers.useAttitude) {
                    Text("导入姿态 / 光轴").tag(true)
                    Text("几何指向估算").tag(false)
                }.pickerStyle(.inline)
                if let sample = nearestRecord {
                    Button("定位最近姿态记录") { playing = false; clock.seek(sample) }
                }
            }
            if let strip = row.swath, strip.start < strip.end {
                Section("推扫时段") {
                    Button("定位起扫") { playing = false; clock.seek(strip.start) }
                    Button("定位终扫") { playing = false; clock.seek(strip.end) }
                }
            }
            Button {
                layers.showImaging.toggle()
                if !layers.showImaging && layers.camera == .payload { aim(.site) }
            } label: {
                Label(layers.showImaging ? "隐藏成像投影" : "显示成像投影",
                      systemImage:layers.showImaging ? "eye.slash" : "eye")
            }.accessibilityIdentifier("duty.world.payload.visibility")
        } label: {
            HStack(spacing:4) {
                Image(systemName:"viewfinder")
                Text("载荷")
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal,9).frame(minHeight:44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("载荷视角与投影")
        .accessibilityIdentifier("duty.world.payload")
    }

    private var nearestRecord: Date? {
        guard let samples = replay.attitude?.records[row.track] else { return nil }
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo+hi)/2
            if samples[mid].time < clock.date { lo = mid+1 } else { hi = mid }
        }
        let dates = [lo-1,lo].compactMap { i -> Date? in
            guard samples.indices.contains(i), replay.interval.contains(samples[i].time) else { return nil }
            return samples[i].time
        }
        return dates.min { abs($0.timeIntervalSince(clock.date)) < abs($1.timeIntervalSince(clock.date)) }
    }

    private func camera(_ option: DutyOrbitLayers.Camera, available: Bool) -> some View {
        Button {
            if option == .payload || option == .sensor { layers.showImaging = true }
            aim(option)
        } label: {
            Label(option.rawValue,systemImage:option == layers.camera ? "checkmark" : option.symbol)
        }
        .disabled(!available)
        .accessibilityIdentifier("duty.world.payload." + option.code)
    }

    private var status: String {
        if !frame.layers.showImaging { return "成像投影已隐藏" }
        if let view = frame.projection {
            let source = view.limit == .gap ? "导入文件" : view.source.rawValue
            return source + " · " + frame.payloadStatus
        }
        return frame.payloadStatus
    }

    @ViewBuilder private var details: some View {
        if let view = frame.projection {
            DisclosureGroup("指向与地面投影") {
                VStack(alignment:.leading,spacing:6) {
                    if view.imported, let gap = view.interval {
                        Text(gap == 0 ? "姿态原始采样" : String(format:"姿态球面插值 · 样本间隔 %.3f 秒",gap))
                    }
                    if view.source != .tracking, let label = frame.angleLabel {
                        Text(view.source.rawValue + " · " + label)
                    }
                    if let center = view.center {
                        Text("光轴落点 " + center.orbitLabel)
                        let delta = DutySurfaceSurvey.leg(row.target.point,center)
                        Text(String(format:"距目标 %@%.3f km",delta.approximate ? "约 " : "",delta.distance))
                    }
                    if let strip = row.swath, strip.start < strip.end {
                        let seconds = strip.end.timeIntervalSince(strip.start)
                        let progress = max(0,min(seconds,clock.date.timeIntervalSince(strip.start)))
                        ProgressView(value:progress,total:seconds)
                            .accessibilityLabel("候选推扫时段进度")
                        Text(String(format:"候选推扫 %.2f / %.2f 秒",progress,seconds))
                    }
                    Text(String(format:"WGS84 参考面 · 目标椭球高 %.1f m · 未计入地形遮挡",row.target.point.altitude*1000))
                    if view.imported {
                        Text(view.line ? "黄色为当前导入指向。推扫线按传感器 +X 投影，未推断实际开机时段。" :
                                         "黄色为导入光轴的几何投影，视场判定仅针对目标中心。")
                    } else if row.swath != nil {
                        Text("青色为候选范围，绿色为当前投影。推扫按固定侧摆与俯仰估算。")
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .accessibilityIdentifier("duty.world.payload.details")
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
                    .rotationEffect(.degrees(reverse && !playing ? 180 : 0))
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
                Button(reverse ? "切为正向播放" : "切为反向播放") { playing = false; reverse.toggle() }
                DutyOrbitTimePicker(displayTime:$displayTime)
                Picker("回放速度", selection: $speed) {
                    ForEach([1, 2, 5, 10], id: \.self) { Text("\($0)×").tag($0) }
                }
            } label: { Text((reverse ? "−" : "") + "\(speed)×").frame(minWidth: 44, minHeight: 44) }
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
                    Text(String(displayTime.stamp(clock.date).dropFirst(5)) + " " + displayTime.rawValue)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                payloadMenu
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("退出回放").accessibilityIdentifier("duty.globe.replay.close")
            }
            angles
            Text(status).font(.caption.monospacedDigit())
                .foregroundStyle(frame.projection?.limit != nil ? DS.Palette.warning : DS.Palette.accent)
                .accessibilityIdentifier("duty.world.payload.status")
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
                Text(String(displayTime.stamp(start,milliseconds:false).suffix(8)))
                Spacer()
                Text(String(format: "%.1f / %.1f 秒", offset, duration))
                Spacer()
                Text(String(displayTime.stamp(replay.interval.upperBound,milliseconds:false).suffix(8)))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { transport }
                VStack(alignment: .leading) { transport }
            }.font(.subheadline.weight(.medium))
            details
        }
    }
}
