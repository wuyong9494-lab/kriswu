import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct DutyEphemerisChangeLink: View {
    let current: DutySatelliteCatalog.Snapshot
    let versions: [DutyJilin.Version]
    let origin: DutySatelliteCatalog.Origin
    let selection: Set<String>
    let initialStart: Date
    let stations: [DutyGlobe.Station]
    let table: DutyPrecision.Table?
    let single: Bool
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Label(single ? "对比本星两期根数" : "新旧星历对比",systemImage:"arrow.triangle.2.circlepath")
        }
        .accessibilityIdentifier(single ? "duty.catalog.changes.single" : "duty.catalog.changes")
        .sheet(isPresented:$presented) {
            DutyEphemerisChangeView(input:self)
        }
    }
}

@MainActor
private struct DutyEphemerisChangeView: View {
    typealias Change = DutyEphemerisChange
    typealias Catalog = DutySatelliteCatalog
    struct Source: Identifiable {
        let snapshot: Catalog.Snapshot
        let label: String
        var id: Date { snapshot.received }
        var stamp: String { label+" · "+DutySTK.stamp(id).prefix(19).replacingOccurrences(of:"T",with:" ") }
    }

    let input: DutyEphemerisChangeLink
    let archive: [Source]
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = AppAccountManager.shared
    @State private var fixed: Source
    @State private var previous: Source?
    @State private var swapped = false
    @State private var all = false
    @State private var start: Date
    @State private var hours = 6
    @State private var checkSite = false
    @State private var siteIndex = 0
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var height = ""
    @State private var minimum = "0"
    @State private var checkImaging = false
    @State private var left = ""
    @State private var right = ""
    @State private var pitch = ""
    @State private var sun = "-90"
    @State private var importing = false
    @State private var worker: Task<Void,Never>?
    @State private var message: String?
    @State private var result: Change.Report?

    init(input: DutyEphemerisChangeLink) {
        self.input = input
        let label = input.origin.rawValue
        let saved = input.versions.filter { $0.id != input.current.received }.map {
            Source(snapshot:$0.snapshot,label:label)
        }
        archive = saved
        _fixed = State(initialValue:Source(snapshot:input.current,label:label))
        _previous = State(initialValue:saved.first { $0.id < input.current.received } ?? saved.first)
        _start = State(initialValue:input.initialStart)
        _siteIndex = State(initialValue:input.stations.isEmpty ? -1 : 0)
    }

    private var ids: Set<String> { all ? [] : input.selection }
    private var permitted: Bool { !account.isExternalRestricted && !AppStore.isDemo }
    private var period: ClosedRange<Date>? {
        guard let previous else { return nil }
        return Change.starts(old:previous.snapshot,new:fixed.snapshot,selection:ids,hours:hours,table:input.table)
    }

    var body: some View {
        NavigationStack {
            List {
                sources
                if previous != nil {
                    timeline
                    conditions
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .disabled(worker != nil)
            .navigationTitle("新旧星历对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("关闭") { cancel(); dismiss() } }
            }
            .safeAreaInset(edge:.bottom) {
                if previous != nil || worker != nil { action }
            }
            .navigationDestination(isPresented:Binding(get:{ result != nil },set:{ if !$0 { result = nil } })) {
                if let result { DutyEphemerisChangeResult(report:result) }
            }
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { outcome in
            switch outcome {
            case .success(let url): read(url)
            case .failure: message = "无法打开根数文件，请确认文件已下载。"
            }
        }
        .alert("新旧星历对比",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
            Button("知道了",role:.cancel) {}
        } message: { Text(message ?? "") }
        .privacySensitive()
        .onDisappear { cancel() }
    }

    private var sources: some View {
        Section {
            if let previous {
                source(swapped ? fixed : previous,"A",hint:"基准")
                source(swapped ? previous : fixed,"B",hint:"对照")
                Button { swapped.toggle() } label: {
                    Label("交换 A 和 B",systemImage:"arrow.up.arrow.down")
                }
            } else {
                source(fixed,"B",hint:"当前目录")
                Text("还没有另一期快照。选择本机一份含相同 NORAD 编号的根数即可对比。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !archive.isEmpty {
                Menu {
                    ForEach(archive) { item in
                        Button(item.stamp) { previous = item }
                    }
                } label: {
                    Label("选择历史快照 · "+(swapped ? "B" : "A"),systemImage:"clock.arrow.circlepath")
                }
            }
            if permitted {
                Button { importing = true } label: {
                    Label("导入 TLE / OMM CSV · "+(swapped ? "B" : "A"),systemImage:"folder")
                }.accessibilityIdentifier("duty.changes.import")
            }
            if input.single, let id = ids.first {
                LabeledContent("本次仅对比",value:"NORAD "+id)
            } else if !input.selection.isEmpty {
                Picker("对比范围",selection:$all) {
                    Text("已选 \(input.selection.count) 颗").tag(false)
                    Text("完整目录").tag(true)
                }.pickerStyle(.segmented)
            }
        } header: {
            Text("两期目录 · 接收时间 UTC")
        } footer: {
            Text("按 NORAD 编号匹配，差值为 B 减 A。逐星核对根数历元。导入仅本次使用，保留当前目录。")
        }
    }

    private func source(_ item:Source,_ mark:String,hint:String) -> some View {
        HStack(spacing:12) {
            Text(mark).font(.headline).frame(width:36,height:36)
                .background(DS.Palette.accentSoft,in:Circle()).foregroundStyle(DS.Palette.accent)
            VStack(alignment:.leading,spacing:4) {
                Text("\(hint) · \(item.label) · \(item.snapshot.items.count) 颗").font(.subheadline.weight(.medium))
                Text(DutySTK.stamp(item.id)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if item.snapshot.rejected > 0 {
                    Text("未读入 \(item.snapshot.rejected) 条").font(.caption).foregroundStyle(DS.Palette.warning)
                }
            }
        }.accessibilityElement(children:.combine)
    }

    private var timeline: some View {
        Section {
            DatePicker("起点 UTC",selection:$start).environment(\.timeZone,TimeZone(secondsFromGMT:0)!)
            Picker("时长",selection:$hours) {
                ForEach([1,3,6,12,24],id:\.self) { Text("\($0) h").tag($0) }
            }.pickerStyle(.segmented)
            if let period {
                if !period.contains(start) {
                    let near = min(period.upperBound,max(period.lowerBound,start))
                    Button("改用共同有效起点\n"+DutySTK.stamp(near)) { start = near }
                        .accessibilityIdentifier("duty.changes.commonStart")
                }
            } else {
                Text("缺少可共同计算的时段或编号。可缩短时长或只选部分卫星，继续将逐颗列出原因。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
        } header: {
            Text("同一时段 · 每 60 秒对比位置")
        } footer: {
            Text("两期各限历元前后 7 天。"+DutyPrecision.Frame.teme.description(input.table))
        }
    }

    private var conditions: some View {
        Section {
            Toggle("同时核对目标过境",isOn:$checkSite).accessibilityIdentifier("duty.changes.access")
            if checkSite {
                Picker("目标",selection:$siteIndex) {
                    ForEach(input.stations.indices,id:\.self) { i in
                        Text(input.stations[i].name).tag(i)
                    }
                    Text("输入坐标").tag(-1)
                }
                if siteIndex == -1 {
                    number("纬度 ° · 北正",$latitude)
                    number("经度 ° · 东正",$longitude)
                    number("WGS84 椭球高 m",$height)
                } else if input.stations.indices.contains(siteIndex) {
                    let p = input.stations[siteIndex].point
                    Text(String(format:"%.6f°, %.6f° · 椭球高 %.1f m",p.latitude,p.longitude,p.altitude*1000))
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                number("过境最低仰角 °",$minimum)
                Toggle("对比成像几何窗口",isOn:$checkImaging).accessibilityIdentifier("duty.changes.imaging")
                if checkImaging {
                    number("左摆上限 °",$left)
                    number("右摆上限 °",$right)
                    number("前后俯仰上限 °",$pitch)
                    number("太阳最低高度 °",$sun)
                }
            }
        } footer: {
            if checkSite {
                Text("按同一目标逐星计算。过境最低仰角仅用于过境。成像按几何地平线与手填角度筛选，太阳最低高度 −90° 表示不限光照。未纳入地形、载荷与姿态计划。")
            }
        }
    }

    private func number(_ name:String,_ text:Binding<String>) -> some View {
        LabeledContent(name) {
            TextField("必填",text:text).keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing).frame(minWidth:76).accessibilityLabel(name)
        }
    }

    private var action: some View {
        Button {
            if worker == nil { run() } else { cancel() }
        } label: {
            HStack {
                if worker != nil { ProgressView().tint(.white) }
                Text(worker == nil ? (ids.isEmpty ? "对比完整目录" : "开始对比") : "本机计算中 · 点此取消")
            }.font(.headline).frame(maxWidth:.infinity,minHeight:42)
        }
        .buttonStyle(.borderedProminent)
        .padding(.horizontal).padding(.vertical,8).background(.thinMaterial)
        .accessibilityIdentifier("duty.changes.run")
    }

    private func cancel() { worker?.cancel(); worker = nil }

    private func read(_ url:URL) {
        guard permitted,worker == nil else { return }
        worker = Task { @MainActor in
            let job = Task.detached(priority:.userInitiated) {
                try Catalog.parse(DutyOrbitCatalog.readBytes(url),publicOnly:false,received:Date())
            }
            let loaded = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            worker = nil
            guard permitted else { return }
            switch loaded {
            case .success(let item): previous = Source(snapshot:item,label:Catalog.Origin.local.rawValue)
            case .failure(let error): message = (error as? Catalog.Issue)?.localizedDescription ?? "请检查文件是否已下载、可读取。"
            }
        }
    }

    private func observation() throws -> Change.Observation? {
        guard checkSite else { return nil }
        func n(_ raw:String) throws -> Double {
            guard let value = Double(raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"−",with:"-")),
                  value.isFinite else { throw Change.Issue("请为每项已启用的条件填写数字。") }
            return value
        }
        let site: DutyGlobe.Station
        if input.stations.indices.contains(siteIndex) { site = input.stations[siteIndex] }
        else {
            let p = try DutyGlobe.Point(latitude:n(latitude),longitude:n(longitude),altitude:n(height)/1000)
            site = DutyGlobe.Station(name:"输入点",point:p)
        }
        let limits: DutyImaging.Limits? = checkImaging ? try .init(left:n(left),right:n(right),pitch:n(pitch),sun:n(sun)) : nil
        return try Change.Observation(site:site,minimum:n(minimum),imaging:limits)
    }

    private func run() {
        guard let previous, worker == nil else { return }
        do {
            let a = swapped ? fixed : previous, b = swapped ? previous : fixed
            let start = start, hours = hours, ids = ids, table = input.table
            let target = try observation()
            worker = Task { @MainActor in
                let job = Task.detached(priority:.userInitiated) {
                    try Change.compare(old:a.snapshot,new:b.snapshot,reference:a.stamp,candidate:b.stamp,
                                       selection:ids,start:start,hours:hours,table:table,observation:target)
                }
                let outcome = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
                guard !Task.isCancelled else { return }
                worker = nil
                switch outcome {
                case .success(let report): result = report
                case .failure(let error): message = error.localizedDescription
                }
            }
        } catch { message = error.localizedDescription }
    }
}
