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
    static func read(_ url: URL) throws -> DutyGlobe.Dataset {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Problem("请选择一个 CSV 文件。")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let data = try input.read(upToCount: limit + 1) ?? Data()
        try Task.checkCancellation()
        return try parse(data)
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
                    Text("拖动地球旋转，双指缩放。点卫星或从列表选择后跟随，拖动时间轴查看昼夜与轨迹。")
                    Text("金色标出所选卫星与轨道，青线是星下点轨迹。白点为地面站，绿圈按当前星高与最低仰角计算。进入可见范围时站点变绿并连线。")
                    Text("球形地球近似，忽略地形、折射与设备限制。图中极高或极低的轨道做了缩放。仅用于推演，不能取代调度或测控依据。")
                }
                Section("导入模板") {
                    Button {
                        example = DutyGlobeCSVExample()
                        exporting = true
                    } label: {
                        Label("保存 1 小时模拟星历 CSV", systemImage: "square.and.arrow.down")
                    }
                    Text(DutyGlobeCSV.header).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("使用 UTF-8 纯文本，无引号，英文逗号分隔。首列填 satellite 或 station，第二列为名称。计划仅按卫星名称或编号精确匹配。")
                    Text("卫星时间用 UTC，如 2026-01-01T00:00:00Z。纬度、经度用十进制度，北纬和东经为正。高度是距地面千米数，可填 80 至 50,000。地面站时间和高度留空。")
                    Text("每颗卫星至少 2 个采样点。相邻点间隔超过 5 分钟会断开轨迹，范围外不外推。支持 64 颗卫星和 64 个站点，最多 60,000 行、8 MB。")
                }
                Section("来源与隐私") {
                    Text("只导入已获授权的文件。星历仅在此次浏览中使用，不上传。导入同名站仅临时优先显示，不覆盖本机坐标。示例不读取本机站点与计划。")
                    Text("地理和城镇分布来自 Natural Earth 公有领域数据。灯光为示意，太阳位置按所选时刻估算。")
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
