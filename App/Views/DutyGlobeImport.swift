import SwiftUI
import UniformTypeIdentifiers

struct DutyGlobeCSVExample: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let data: Data
    init() { data = DutyGlobeCSV.example(epoch: Date()) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension DutyGlobeCSV {
    static func read(_ url: URL, orientation: DutyPrecision.Table? = nil) throws -> DutyGlobe.Dataset {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Problem("请选择 CSV、OEM、SP3 或文本星历文件。")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let data = try input.read(upToCount: limit + 1) ?? Data()
        try Task.checkCancellation()
        return try parse(data, orientation: orientation)
    }
}

struct DutyGlobeHelp: View {
    let source: String
    @Environment(\.dismiss) private var dismiss
    @State private var example: DutyGlobeCSVExample?
    @State private var exporting = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section("来源与时间") {
                    LabeledContent("当前画面", value: source)
                    Text("星历文件使用 UTC。时间轴和数传计划按本机时区显示，拖动时间轴只改变推演时刻。")
                    Text("本机模式只读取本人导入后 24 小时内的有效批次。打开历史批次不会重新启用提醒。已过的圈次可回看，实际执行情况请在数传执行中确认。")
                }
                Section("操作") {
                    Text("点「轨道数据与站点」载入星历或手输根数。没有可用星历时只显示底图与本机站点。模拟轨迹仅供演示。")
                    Text("拖动地球旋转，双指缩放。点卫星切换跟踪对象。点实线或虚线跳到对应的推演时刻，拖动时间轴查看昼夜与轨迹。")
                    Text("时间轴下方的青线为当前卫星的星历覆盖，橙点为上次查询的过境最高点。点倍速菜单可切换独立星历段。")
                    Text("右上角「视角与图层」可开关经纬网、晨昏线和站点。三维模式可切换后方跟飞、星下俯视，或聚焦已有选点。拖动或缩放即可退出锁定。")
                    Text("点尺子后长按地图逐点测距，三个点起可闭合估算局部面积。结果不含地形起伏。已有轨迹时可直接分析该区域的成像机会。点「完成」结束并清除测量。")
                    Text("三维和二维可离线使用。点 🛰️ 打开选择器，选「仅当前」只看一颗，或勾选多颗。地图显示和参与计算的卫星可分别设置。切换跟踪对象会保留选点。")
                    Text("轨道颜色区分卫星。白点为地面站，绿圈按当前星高与最低仰角计算。进入可见范围时站点变绿并连线。")
                    Text("可见窗口使用 WGS84 椭球，绿圈为球面近似，忽略地形、折射与设备限制。图中极高或极低的轨道做了缩放。仅用于推演，不能取代调度或测控依据。")
                }
                Section("成像分析") {
                    Text("长按选点后进入成像分析，或手输多点、绘制区域、导入 GeoJSON。选择时段和最大侧摆角，点候选时刻查看角度曲线并回看。")
                    Text("沿卫星飞行方向区分左摆和右摆。回放显示对应时刻所需的指向角。橙线标识目标区域，青色轮廓仅在有载荷参数与有效几何解时显示。几何覆盖不代表真实成像结果。")
                }
                Section("查询与选点") {
                    Text("「过境分析」可选一颗或多颗卫星与多个站点。长按球面或地图选点后进入同一页面，便能按位置查星。上拉「轨道与工具」可查星下点轨迹和精度。")
                    Text("点结果的进入、最高点或离开时刻回看。起止截断表示超出查询或星历边界，峰值只覆盖已知范围。")
                    Text("在「精度中心」查看轨道质量，或使用获准的 STK 参考文件进行对账。仅能据相同时刻、对象、坐标系和约束下的对账结果评估偏差。")
                    Text("仅在允许查看的区域开启实景地图。Apple 地图会联网请求当前区域图块，标记和轨迹在本机叠加。不同地区图层覆盖和坐标对齐可能有差异。")
                }
                Section("地名和全屏") {
                    Text("地球按视野显示国家、地区和城市名称。左下角可切换全屏。离线地名来自 Natural Earth，国家及地区坐标为标注位置。输入地名后可主动使用 Apple 地图联网搜索。")
                    Text("二维实景地图支持街道、混合和卫星影像。点取景框查看目标附近约一公里。放大到街道级别时，图像清晰度和标注精度受地图来源与地区限制。")
                }
                Section("云图和云量") {
                    Text("NOAA/NESDIS GMGSI · nowCOAST 全球长波红外图，主要覆盖南北纬 60° 之间。亮温同时反映地表和云顶，不代表云量百分比。每小时检查一次，超过 4 小时的图像不显示。")
                    Text("点位云量针对选点，没有选点时使用当时星下点。经同意才会发送约 0.1° 精度的坐标。Open-Meteo 提供当前与逐小时模型值，仅限获准的非商业测试。未来过境取最近的预报整点。卫星红外图按观测时刻显示。")
                }
                Section("吉林一号与公开根数") {
                    Text("点「吉林一号」查询 CelesTrak。按中文名或 NORAD 编号选星，点信息按钮查看原文。主源使用 GP 的 OMM CSV 格式，支持六位编号。可手动切到 SatNOGS，查看部分卫星的两行码。")
                    Text("公开目录分别缓存两小时。请核对根数历元，获取时间不代表观测时间。仅下载固定的公开目录，不发送选星、坐标或本机资料。")
                    Text("离线时在「轨道数据 → 两行码 / OMM」导入或粘贴 TLE、带表头的 GP CSV。使用 WGS72 近地 SGP4 预报 24 小时，周期须小于 225 分钟。导入 EOP 后，按 UT1 和极移校正地固系。轨道衰减和机动会降低精度。")
                }
                Section("六根数与状态向量") {
                    Text("请使用同一 UTC 历元下的瞬时根数或惯性系位置和速度。真近点角和平近点角可切换。TLE 使用平根数，请通过目录导入。")
                    Text("可选二体、J2、J2–J4 或本机静态重力场。数值积分按局部误差调整步长，输出每 30 秒一个节点。未计日月、光压、阻力、潮汐或机动。")
                }
                Section("精密星历 SP3") {
                    Text("支持 SP3-c/d 地固位置或位置与速度，UTC 或 GPS，采样间隔不超过 300 秒。仅位置文件每段至少三个历元。GPS 超出已知闰秒时需带 TAI−UTC 的地球定向表。")
                }
                Section("星历 OEM") {
                    Text("CCSDS OEM 键值文本需使用地心和 UTC。位置单位 km，速度单位 km/s。ITRF 与 WGS84 可直接导入，GCRF、EME2000、TEME 需先载入地球定向表。")
                    Text("按原坐标系作 Hermite 插值，可指定 3、5、7 或 9 次。缺省、其他方法或邻点不足时用三次。每段至少两个点，首末时刻与元数据一致，超过 5 分钟或跨分段不插值。")
                }
                Section("地球定向与精度") {
                    Text("地球定向表只用于此后导入或推演的轨道。TEME 用 GMST82，无表时用 UTC 近似 UT1，忽略极移。GCRF 和 EME2000 使用 IAU 2006 与截断的 2000B 章动模型，仅用于 1995–2050 年。")
                    Text("模型精度受轨道源、参考框架与环境参数限制。打开星下点轨迹查看本次模型、坐标系和地固系速度。导入同条件的参考结果后再判断误差。")
                    NavigationLink("ERFA 系数与许可") {
                        ScrollView {
                            Text(DutyPrecision.erfaLicense).font(.footnote).textSelection(.enabled).padding()
                        }.navigationTitle("ERFA")
                    }
                }
                Section("CSV 导入模板") {
                    Button {
                        example = DutyGlobeCSVExample()
                        exporting = true
                    } label: {
                        Label("保存 1 小时模拟星历 CSV", systemImage: "square.and.arrow.down")
                    }
                    Text(DutyGlobeCSV.header).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("使用 UTF-8 纯文本，无引号，英文逗号分隔。首列填 satellite 或 station，第二列为名称。计划仅按卫星名称或编号精确匹配。")
                    Text("卫星时间用 UTC，如 2026-01-01T00:00:00Z。纬度、经度用十进制度，北纬和东经为正。卫星椭球高 80 至 50,000 千米。地面站时间留空，椭球高可填 −0.5 至 10 千米，留空按零处理。")
                    Text("每颗卫星至少 2 个采样点。相邻点间隔超过 5 分钟会断开轨迹，范围外不外推。支持 64 颗卫星和 64 个站点，最多 60,000 行、8 MB。")
                }
                Section("来源与隐私") {
                    Text("只导入已获授权的文件。星历仅在此次浏览中使用，不上传。导入同名站仅临时优先显示，不覆盖本机坐标。示例不读取本机站点与计划。")
                    Text("离线地球的地理和城镇分布来自 Natural Earth 公有领域数据。灯光为示意，太阳位置按所选时刻估算。")
                }
            }
            .appList()
            .navigationTitle("三维地球使用说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: example, contentType: .commaSeparatedText,
                          defaultFilename: "三维地球-模拟星历") { result in
                if case .failure = result { failed = true }
            }
            .alert("保存失败，请检查文件位置和剩余空间。", isPresented: $failed) { Button("好") {} }
        }
    }
}

struct DutyOrbitPaste: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var orientation: DutyPrecision.Table?
    let apply: (DutyGlobe.Dataset) -> Void

    init(orientation: Binding<DutyPrecision.Table?> = .constant(nil), apply: @escaping (DutyGlobe.Dataset) -> Void) {
        _orientation = orientation
        self.apply = apply
    }

    @State private var text = ""
    @State private var issue: String?
    @State private var reading = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴带表头的 CSV、OEM 或 SP3，数据仅在本机使用。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(DutyGlobeCSV.header).font(.caption.monospaced()).textSelection(.enabled)
                DutyPrecisionButton(table: $orientation).disabled(reading)
                TextEditor(text: $text).font(.callout.monospaced())
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("星历文本")
                    .disabled(reading)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.3)))
                if let issue { Text(issue).foregroundStyle(DS.Palette.warning) }
            }.padding()
            .navigationTitle("粘贴星历").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(reading ? "读取中" : "载入") { reading = true }
                        .disabled(reading || text.isEmpty)
                }
            }
            .task(id: reading) {
                guard reading else { return }
                let source = text, eop = orientation
                defer { reading = false }
                let worker = Task.detached(priority: .userInitiated) {
                    try DutyGlobeCSV.parse(Data(source.utf8.prefix(DutyGlobeCSV.limit + 1)), orientation: eop)
                }
                do {
                    let parsed = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                    guard !Task.isCancelled else { return }
                    apply(parsed)
                    dismiss()
                } catch { issue = error.localizedDescription }
            }
        }.privacySensitive()
    }
}

struct DutyOrbitSamples: View {
    let track: DutyGlobe.Track
    let source: String
    let date: Date
    let jump: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    private var rows: [DutyGlobe.Sample] {
        guard let orbit = track.simulation else { return track.samples }
        return (0...120).map { index in
            let time = date.addingTimeInterval(Double(index * 60))
            return .init(date: time, point: orbit.point(at: time))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                DutyPrecisionDetails(track: track, date: date)
                Section {
                    ForEach(rows, id: \.date) { row in
                        Button {
                            jump(row.date)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.date, format: .dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(3)))
                                    .font(.subheadline.weight(.medium))
                                Text(row.point.orbitLabel).foregroundStyle(.primary)
                                Text(String(format: "星高 %.3f km", row.point.altitude))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text(source + " · " + track.name + " · 本机时间")
                } footer: {
                    Text(track.simulation == nil ? "点采样时刻回到地球查看。" : "未来两小时模拟轨迹，每分钟一个点。")
                }
            }.appList()
            .navigationTitle("星下点轨迹").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }.privacySensitive()
    }
}
