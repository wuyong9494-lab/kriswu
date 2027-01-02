import SwiftUI
import UniformTypeIdentifiers

/// The preview is scoped to a single globe session. No background jobs, web views,
/// stored bookmarks to sensitive files or automatic import of a reference object.
@MainActor
struct DutyPrecisionCenter: View {
    let data: DutyGlobe.Dataset
    let selected: String
    let source: String
    let date: Date
    let target: DutyGlobe.Station?
    var orientation: DutyPrecision.Table?
    @Environment(\.dismiss) private var dismiss
    @State private var choice = ""
    @State private var page = 0
    @State private var batch = false
    @State private var lastSummary: [String:String] = [:]

    private var track: DutyGlobe.Track? {
        data.tracks.first { $0.id == (choice.isEmpty ? selected : choice) } ?? data.tracks.first
    }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                Picker("分析", selection:$page) {
                    Text("轨道质量").tag(0)
                    Text("STK 对账").tag(1)
                    Text("轨道对比").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical,8)
                .accessibilityIdentifier("duty.precision.mode")
                if page == 1, !data.tracks.isEmpty, !source.contains("模拟"), !source.contains("示例") {
                    Button { batch = true } label: {
                        Label("批量对账与历史",systemImage:"square.stack.3d.up").frame(minHeight:44)
                    }.accessibilityIdentifier("duty.precision.batch")
                }
                if data.tracks.count > 1 {
                    Picker("分析对象",selection:Binding(get:{ track?.name ?? "" },set:{ choice = $0 })) {
                        ForEach(data.tracks) { t in Text(t.name).tag(t.id) }
                    }.pickerStyle(.menu).frame(minHeight:44)
                }
                if let track {
                    if page == 0 { quality(track) }
                    else {
                        DutyAuditDesk(track:track, sites:data.stations, target:target, date:date,
                                      source:source, comparingTracks:page == 2, orientation:orientation,
                                      completed:{ lastSummary[track.id] = $0 })
                            .id("\(track.id)-\(page)")
                    }
                } else {
                    VStack(spacing:14) {
                        Image(systemName:"tray").font(.largeTitle)
                        Text("未载入可分析的轨道").font(.headline)
                        Text("先在轨道数据中导入星历、公开根数或六根数。").foregroundStyle(.secondary)
                        Button("返回地球") { dismiss() }.frame(minHeight:44)
                    }.multilineTextAlignment(.center).frame(maxWidth:.infinity,maxHeight:.infinity).padding()
                }
            }
            .navigationTitle("精度中心").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented:$batch) {
                let known = target.map { data.addingStations([$0]) } ?? data
                DutySTKBatchView(scope:.init(tracks:data.tracks,sites:known.stations))
            }
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.precision.close")
                }
            }
        }.privacySensitive()
    }

    private func quality(_ track: DutyGlobe.Track) -> some View {
        let preview = track.simulation != nil || source.contains("示例") || source.contains("模拟")
        return ScrollView {
            VStack(alignment:.leading, spacing:14) {
                VStack(alignment:.leading,spacing:10) {
                    Label(track.precisionLabel,systemImage:"scope").font(.footnote.weight(.medium)).foregroundStyle(.cyan)
                    Text(track.name).font(.title2.bold())
                    Text(source).font(.callout)
                    Divider().overlay(.white.opacity(0.3))
                    Label(preview ? "演示数据 · 不参与验收" : (lastSummary[track.id] ?? "未与基准报告核对"),systemImage:"shield.lefthalf.filled")
                        .font(.subheadline.weight(.medium))
                    if let first = track.samples.first, let end = track.samples.last {
                        Text(DutySTK.stamp(first.date) + "\n" + DutySTK.stamp(end.date))
                            .font(.caption.monospacedDigit())
                    }
                }.foregroundStyle(.white).frame(maxWidth:.infinity,alignment:.leading).padding(20)
                .background(LinearGradient(colors:[Color(red:0.04,green:0.12,blue:0.24),Color(red:0.04,green:0.29,blue:0.38)],
                                           startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
                .accessibilityElement(children:.combine).accessibilityIdentifier("duty.precision.quality")
                if let info = track.precision {
                    VStack(alignment:.leading,spacing:9) {
                        Text("计算依据").font(.headline)
                        LabeledContent("参考系",value:info.frame)
                        LabeledContent("方法",value:info.method)
                        LabeledContent("地球定向",value:info.earthOrientation)
                        if let t = info.epoch {
                            LabeledContent("历元 UTC",value:DutySTK.stamp(t))
                            LabeledContent("距历元",value:String(format:"%+.2f h",date.timeIntervalSince(t)/3600))
                        }
                        ForEach(info.notes,id:\.self) { note in Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }.font(.callout).card()
                }
                if !preview {
                    DutyTrackHealth(track:track, instant:date)
                    Button { page = 1 } label: { Label("导入 STK 报告对账",systemImage:"arrow.left.arrow.right") }
                        .buttonStyle(.primaryWide).accessibilityIdentifier("duty.precision.audit")
                    DutyOrbitExport(track:track,source:source)
                }
                DutyAuditGuide()
            }.frame(maxWidth:DS.readableWidth).padding().frame(maxWidth:.infinity)
        }
    }
}

private struct DutyTrackHealth: View {
    let track: DutyGlobe.Track
    let instant: Date
    var body: some View {
        let pairs = zip(track.samples,track.samples.dropFirst())
        let gaps = pairs.filter { !$0.0.canInterpolate(to:$0.1) }.count
        let spans = pairs.map { $0.1.date.timeIntervalSince($0.0.date) }
        return VStack(alignment:.leading,spacing:10) {
            Text("数据完整性").font(.headline)
            LabeledContent("采样点",value:String(track.samples.count))
            if let maximum = spans.max() {
                LabeledContent("最大间隔",value:String(format:"%.3f s",maximum))
            }
            LabeledContent("不可跨越的段界或空缺",value:String(gaps))
            if let p = track.position(at:instant) {
                LabeledContent("当前时刻",value:DutySTK.stamp(instant))
                LabeledContent("星下点",value:p.orbitLabel)
                LabeledContent("椭球高",value:String(format:"%.3f km",p.altitude))
            } else {
                Label("当前时刻缺少星历，不外推",systemImage:"exclamationmark.triangle")
                    .foregroundStyle(DS.Palette.warning)
            }
        }.font(.callout.monospacedDigit()).card()
    }
}

private struct DutyAuditGuide: View {
    var body: some View {
        DisclosureGroup("如何从 STK 导出") {
            VStack(alignment:.leading,spacing:12) {
                Text("在 Report & Graph Manager 中选择单颗卫星或一对卫星与目标，时间设为 UTCG，导出 UTF-8 CSV 或制表符文本。")
                Text("轨道位置").font(.headline)
                Text("选择地固系 Fixed。列名示例为 Time (UTCG), x (km), y (km), z (km)。可附 x Velocity (km/sec) 等三个速度分量。")
                Text("过境与成像").font(.headline)
                Text("Access 报告需含 Start Time (UTCG) 与 Stop Time (UTCG)。在两端使用相同区间、椭球高和最低仰角，关闭折射与地形限制。")
                Text("逐时刻比较可用 Azimuth (deg)、Elevation (deg)、Range (km)、Roll (deg)、Pitch (deg) 或 Off Nadir (deg)。侧摆相对地固系沿轨方向，右侧为正，须核对机体系定义。")
                Text("比成像窗口时从成像结果进入对账。Center UTC 为最小离轴时刻，Coverage (%) 须用相同的区域与载荷假设。")
                Text("仅比对所提供的列。输入源一致时的差值不能证明真实定轨精度。").foregroundStyle(.secondary)
            }.font(.subheadline).padding(.vertical,8)
        }.card()
    }
}

@MainActor
struct DutyImagingAuditButton: View {
    let report: DutyImaging.Report
    let source: String
    let tracks: [DutyGlobe.Track]
    @State private var open = false
    @State private var batch = false
    var body: some View {
        Button { open = true } label: {
            Label("成像窗口对账",systemImage:"checkmark.seal")
                .font(.subheadline.weight(.medium)).frame(minHeight:44)
        }.accessibilityIdentifier("duty.imaging.audit")
        .sheet(isPresented:$open) {
            NavigationStack {
                DutyAuditDesk(track:nil,sites:[],target:nil,date:report.interval.lowerBound,
                              source:source, comparingTracks:false, imaging:report, imagingTracks:tracks)
                    .navigationTitle("成像窗口对账").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button("关闭") { open = false } }
                        ToolbarItem(placement:.primaryAction) {
                            if !source.contains("模拟") && !source.contains("示例") && !source.contains("演示") {
                                Button("批量") { batch = true }.accessibilityIdentifier("duty.imaging.batch")
                            }
                        }
                    }
                    .sheet(isPresented:$batch) {
                        DutySTKBatchView(scope:.init(tracks:tracks,sites:report.targets,imaging:report))
                    }
            }.privacySensitive()
        }
    }
}

private struct DutyAuditDesk: View {
    let track: DutyGlobe.Track?
    let sites: [DutyGlobe.Station]
    let target: DutyGlobe.Station?
    let date: Date
    let source: String
    let comparingTracks: Bool
    var imaging: DutyImaging.Report?
    var imagingTracks: [DutyGlobe.Track] = []
    var orientation: DutyPrecision.Table?
    var completed: ((String) -> Void)?
    @State private var document: DutySTK.Report?
    @State private var picking = false
    @State private var processing = false
    @State private var error: String?
    @State private var approved = false
    @State private var flip = false
    @State private var choice = -1
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var altitude = ""
    @State private var start = ""
    @State private var end = ""
    @State private var limit = "0"
    @State private var selectedTrack = 0
    @State private var selectedTarget = 0
    @State private var output: DutySTK.Result?
    @State private var mapContext: DutyAuditMapContext?
    @State private var task: Task<Void,Never>?
    @State private var otherTracks: [DutyGlobe.Track] = []
    @State private var otherChoice = 0
    @FocusState private var typing: Bool
    private var ground: [DutyGlobe.Station] {
        if let target { return [target] + sites.filter { $0.name != target.name } }
        return sites
    }
    private var isPreview: Bool {
        track?.simulation != nil || source.contains("模拟") || source.contains("示例") || source.contains("演示")
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                if isPreview {
                    Label("演示轨道不做精度对账",systemImage:"lock").font(.headline).card()
                } else {
                    intro
                    if !otherTracks.isEmpty && otherTracks.count > 1 {
                        Picker("参照轨道",selection:$otherChoice) {
                            ForEach(otherTracks.indices,id:\.self) { i in Text(otherTracks[i].name).tag(i) }
                        }.onChange(of:otherChoice) { i in
                            approved = false
                            if otherTracks.indices.contains(i) {
                                do { document = try DutySTK.referenceTrack(otherTracks[i]); error = nil }
                                catch { self.error = error.localizedDescription; document = nil }
                            }
                        }
                    }
                    if let document {
                        settings(document)
                        DutyInputGuide().card()
                    }
                    if processing { ProgressView("本机处理中").padding() }
                    if let error { Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(DS.Palette.warning) }
                    if let document {
                        Toggle("已确认同一对象、坐标系、时段与计算约束",isOn:$approved).font(.callout)
                        Button { run(document) } label: { Text("开始逐项核对") }
                            .buttonStyle(.primaryWide).disabled(!approved || processing)
                            .accessibilityIdentifier("duty.precision.run")
                    }
                }
                DutyAuditGuide()
            }.frame(maxWidth:DS.readableWidth).padding().frame(maxWidth:.infinity)
            .disabled(processing)
        }
        .background(AppBackground())
        .scrollDismissesKeyboard(.interactively)
        .onChange(of:[latitude,longitude,altitude,start,end,limit,String(choice),String(flip)]) { _ in approved = false }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.data]) { result in
            if case let .success(url) = result { load(url) }
            else if case let .failure(err) = result { error = err.localizedDescription }
        }
        .sheet(isPresented:Binding(get:{ output != nil },set:{ if !$0 { output = nil } })) {
            if let output { DutyAuditSummary(result:output,epoch:mapContext?.track.precision?.epoch ?? track?.precision?.epoch,
                                              mapContext:mapContext) }
        }
        .onAppear { if let chosen = ground.first, choice == -1 && latitude.isEmpty { choice = 0; select(chosen) } }
        .onDisappear { task?.cancel(); processing = false }
    }

    private var intro: some View {
        VStack(alignment:.leading,spacing:10) {
            Label(comparingTracks ? "不同批次轨道对比" : "本机核对 · UTC",systemImage:"point.3.connected.trianglepath.dotted")
                .font(.headline)
            Text(comparingTracks ? "选择另一份历史 OEM 或轨迹 CSV。按参照历元比较位置、速度及径向、沿迹和横迹偏差。不会改写当前星历。" :
                 "使用一个对象的 STK 报告，保留表头与单位。结果仅在本机计算，退出后不保留原文件。")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { picking = true } label: {
                Label(comparingTracks ? "选择参照星历" : "选择报告",systemImage:"doc.badge.plus")
                    .frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(.bordered).accessibilityIdentifier("duty.precision.import")
        }.card()
    }
    @ViewBuilder private func settings(_ doc: DutySTK.Report) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text("\(doc.title) · \(doc.rows.count) 条").font(.headline)
            if let name = doc.object { LabeledContent("参照对象",value:name) }
            if let name = doc.site { LabeledContent("参照目标",value:name) }
            if let first = doc.rows.first, let last = doc.rows.last {
                Text(DutySTK.stamp(first.time)+"\n"+DutySTK.stamp(last.end ?? last.time)).font(.caption.monospacedDigit())
            }
            if !doc.ignored.isEmpty {
                Text("未识别的列：" + doc.ignored.joined(separator:"、")).foregroundStyle(DS.Palette.warning)
            }
            if doc.hasRoll { Toggle("参照报告使用左摆为正",isOn:$flip) }
        }.card()
        if let imaging {
            VStack(alignment:.leading,spacing:9) {
                Picker("本机卫星",selection:$selectedTrack) {
                    ForEach(imaging.trackNames.indices,id:\.self) { i in Text(imaging.trackNames[i]).tag(i) }
                }.onChange(of:selectedTrack) { _ in approved = false }
                Picker("本机目标",selection:$selectedTarget) {
                    ForEach(imaging.targetNames.indices,id:\.self) { i in Text(imaging.targetNames[i]).tag(i) }
                }.onChange(of:selectedTarget) { _ in approved = false }
                if imaging.candidates.isEmpty { Text("本机无候选，仍可核对参照中的窗口。") }
                Text("计算时段 UTC\n"+DutySTK.stamp(imaging.interval.lowerBound)+" — "+DutySTK.stamp(imaging.interval.upperBound))
                    .font(.footnote.monospacedDigit())
            }.card()
        } else {
            if doc.needsSite {
                VStack(alignment:.leading,spacing:8) {
                    Text("目标 · WGS84").font(.headline)
                    Picker("站点",selection:$choice) {
                        Text("手动输入").tag(-1)
                        ForEach(ground.indices,id:\.self) { i in Text(ground[i].name).tag(i) }
                    }.onChange(of:choice) { i in if ground.indices.contains(i) { select(ground[i]) } }
                    Group {
                        input("纬度 °",$latitude)
                        input("经度 °",$longitude)
                        input("椭球高 m",$altitude)
                    }.disabled(choice >= 0)
                }.card()
            }
            if doc.windows {
                VStack(alignment:.leading,spacing:8) {
                    Text("完整场景区间 · UTC").font(.headline)
                    Text("须来自 STK 场景设置，不能用首末过境时刻代替。").font(.footnote).foregroundStyle(.secondary)
                    input("开始",$start)
                    input("结束",$end)
                    input("最低仰角 °",$limit)
                }.card()
            }
        }
    }

    private func input(_ label: String,_ value: Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label,text:value).textFieldStyle(.roundedBorder).font(.body.monospacedDigit())
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing)
        }
    }
    private func select(_ site: DutyGlobe.Station) {
        latitude = String(site.point.latitude)
        longitude = String(site.point.longitude)
        altitude = String(site.point.altitude*1000)
    }

    @MainActor private func load(_ url: URL) {
        processing = true; approved = false; document = nil; error = nil; otherTracks = []; otherChoice = 0
        flip = false
        let comparison = comparingTracks, eop = orientation
        task = Task {
            let work = Task.detached(priority:.userInitiated) { () throws -> (DutySTK.Report,[DutyGlobe.Track]) in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {
                    throw DutySTK.Issue("请选择本机报告文件。")
                }
                let file = try FileHandle(forReadingFrom:url)
                defer { try? file.close() }
                let bytes = try file.read(upToCount:DutySTK.maxBytes+1) ?? Data()
                if comparison {
                    let items = try DutyGlobeCSV.parse(bytes,orientation:eop).tracks
                    guard let first = items.first else { throw DutySTK.Issue("参照文件没有轨道。") }
                    return (try DutySTK.referenceTrack(first),items)
                }
                return (try DutySTK.parse(bytes),[])
            }
            defer { processing = false }
            do {
                let imported = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                otherTracks = imported.1; document = imported.0
                if let imaging {
                    selectedTrack = imaging.trackNames.firstIndex(where:{ $0 == imported.0.object }) ?? 0
                    selectedTarget = imaging.targetNames.firstIndex(where:{ $0 == imported.0.site }) ?? 0
                }
                start = DutySTK.stamp(track?.samples.first?.date ?? date)
                end = DutySTK.stamp(track?.samples.last?.date ?? date.addingTimeInterval(86400))
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    @MainActor private func run(_ doc: DutySTK.Report) {
        typing = false
        let left = flip, track = self.track, imaging = self.imaging
        var site: DutyGlobe.Station?
        var interval: ClosedRange<Date>?
        var minimum = 0.0
        let star = selectedTrack, point = selectedTarget, sourceTracks = imagingTracks
        if imaging == nil && doc.needsSite {
            guard let lat = Double(latitude), let lon = Double(longitude), let h = Double(altitude),
                  (-90...90).contains(lat),(-180...180).contains(lon),(-500...10000).contains(h) else {
                error = "请核对经纬度和椭球高。"; return
            }
            site = .init(name:ground.indices.contains(choice) ? ground[choice].name : "手动目标",
                         point:.init(latitude:lat,longitude:lon,altitude:h/1000))
            if doc.windows {
                var parser = DutySTK.Time()
                guard let lo = parser.parse(start), let hi = parser.parse(end), lo < hi,
                      let angle = Double(limit), (0...90).contains(angle) else {
                    error = "请核对时间和最低仰角。"; return
                }
                interval = lo...hi; minimum = angle
            }
        }
        error = nil; processing = true
        task = Task { [site,interval,minimum] in
            let work = Task.detached(priority:.userInitiated) { () throws -> DutySTK.Result in
                if let imaging, imaging.trackNames.indices.contains(star), imaging.targetNames.indices.contains(point) {
                    let orbit = sourceTracks.first { $0.name == imaging.trackNames[star] }
                    let digest = try orbit.map { try DutyStudyLibrary.fingerprint($0) }
                    return try DutySTK.imaging(doc,computed:imaging,track:imaging.trackNames[star],
                                               target:imaging.targetNames[point],leftPositive:left,orbit:orbit,samples:digest)
                }
                guard let track else { throw DutySTK.Issue("没有对应轨道。") }
                return try DutySTK.compare(doc,track:track,site:site,interval:interval,minimum:minimum,referenceLeftPositive:left,
                                           samples:DutyStudyLibrary.fingerprint(track))
            }
            defer { processing = false }
            do {
                let result = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                completed?((comparingTracks ? "轨道对比" : "STK 报告") + " · " + result.title + " · " + result.verdict)
                if let imaging, imaging.trackNames.indices.contains(star), imaging.targets.indices.contains(point) {
                    mapContext = imagingTracks.first { $0.name == imaging.trackNames[star] }.map {
                        .init(track:$0,site:imaging.targets[point],minimum:0,imaging:imaging)
                    }
                } else {
                    mapContext = track.map { .init(track:$0,site:site,minimum:minimum,imaging:nil) }
                }
                output = result
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
