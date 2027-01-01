import SwiftUI
import UniformTypeIdentifiers

/// Keep file access and parsing outside the main actor. Security-scoped access
/// ends before the validated in-memory data is attached to a new forecast.
private enum DutyPrecisionFile {
    static func read(_ url: URL, limit: Int) throws -> Data {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DutyGlobeCSV.Problem("请选择本机可读取的文件。")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let bytes = try input.read(upToCount: limit + 1) ?? Data()
        try Task.checkCancellation()
        return bytes
    }
}

@MainActor
private struct DutyPrecisionImport<Value: Sendable, Details: View>: View {
    let title: String
    let limit: Int
    let parse: @Sendable (Data) throws -> Value
    @Binding var value: Value?
    @ViewBuilder var details: () -> Details

    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var selected: URL?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        issue = nil
                        choosing = true
                    } label: {
                        if selected != nil { ProgressView("校验中") }
                        else { Label(value == nil ? "选择文件" : "更换文件", systemImage: "doc.badge.plus") }
                    }
                    .disabled(selected != nil)
                    if let issue { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.danger) }
                    if value != nil {
                        Button("移除本次设置", role: .destructive) { value = nil; dismiss() }
                            .disabled(selected != nil)
                    }
                } footer: {
                    Text("文件仅在本机使用。设置只影响此后重新导入或推演的轨道。")
                }
                details()
            }
            .appList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) {
                switch $0 {
                case .success(let url): selected = url
                case .failure: issue = "文件读取失败，请确认已下载到本机。"
                }
            }
            .task(id: selected) {
                guard let url = selected else { return }
                defer { selected = nil }
                let read = parse, maximum = limit
                let worker = Task.detached(priority: .userInitiated) {
                    try read(DutyPrecisionFile.read(url, limit: maximum))
                }
                do {
                    let source = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                        onCancel: { worker.cancel() })
                    guard !Task.isCancelled else { return }
                    value = source
                } catch is CancellationError {
                    return
                } catch let problem as DutyGlobeCSV.Problem {
                    issue = problem.localizedDescription
                } catch {
                    issue = "请检查文件是否已下载，或重新选择文件。"
                }
            }
        }
        .privacySensitive()
    }
}

@MainActor
struct DutyPrecisionButton: View {
    @Binding var table: DutyPrecision.Table?
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            LabeledContent {
                Text(table == nil ? "未设置" : "已载入").font(.subheadline)
            } label: {
                Label("地球定向 EOP", systemImage: "globe.asia.australia")
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("duty.precision.eop")
        .sheet(isPresented: $showing) {
            DutyPrecisionImport(title: "地球定向", limit: DutyPrecision.Table.byteLimit,
                                parse: { try DutyPrecision.Table.parse($0) }, value: $table) {
                if let table {
                    Section("当前表") {
                        Label(table.source, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(table.label).font(.callout.monospacedDigit())
                        if table.includesPrediction { Text("内含 IERS 预报段，请核对使用时段。") }
                        if table.missingLOD { Text("缺少日长的时段按标称自转速度计算。") }
                        if table.missingPole { Text("缺少 dX、dY 的时段不校正天极偏移。") }
                        if table.inferredLeap { Text("闰秒表更新至 2017 年。如有新增，请用含 TAI−UTC 的完整 CSV。") }
                    }
                }
                Section("使用范围") {
                    Text("提供 UT1、极移和日长修正。无表时，TEME 按 UTC 近似 UT1，忽略极移。GCRF 和 EME2000 必须提供同一时段的数据。")
                    Text("从 IERS 下载 finals2000A.all，或导入连续日期的 CSV。每日一行，时间为 UTC 零时。文件上限 6 MB，不能跨闰秒推演。")
                }
                Section("CSV 表头 · 二选一") {
                    Text(DutyPrecision.Table.header).textSelection(.enabled).font(.footnote.monospaced())
                    Text(DutyPrecision.Table.longHeader).textSelection(.enabled).font(.footnote.monospaced())
                    Text("MJD 为整数简化儒略日，UT1−UTC 和 TAI−UTC 用秒，极移用角秒，日长用毫秒，dX、dY 用毫角秒。")
                }
            }
        }
    }
}

@MainActor
struct DutyPrecisionGravityButton: View {
    @Binding var field: DutyPrecision.Gravity?
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label(field?.summary ?? "导入静态重力场", systemImage: "square.stack.3d.up")
        }
        .accessibilityIdentifier("duty.precision.gravity")
        .sheet(isPresented: $showing) {
            DutyPrecisionImport(title: "静态重力场", limit: DutyPrecision.Gravity.byteLimit,
                                parse: { try DutyPrecision.Gravity.parse($0) }, value: $field) {
                if let field {
                    Section("计算参数") {
                        LabeledContent("模型", value: field.name)
                        LabeledContent("原始阶数", value: String(field.originalDegree))
                        LabeledContent("计算阶次", value: "\(field.degree) × \(field.degree)")
                        LabeledContent("GM", value: "\(field.mu) km³/s²")
                        LabeledContent("参考半径", value: "\(field.radius) km")
                        LabeledContent("潮汐系统", value: field.tide)
                    }
                }
                Section("文件要求") {
                    Text("使用 ICGEM 的 fully_normalized 静态 .gfc 文件，最大 16 MB。仅计算到 12 阶 12 次，保留文件中的地球引力常数、参考半径和潮汐系统。")
                    Text("选择 GCRF 或 EME2000 并载入地球定向表。时变系数需预先在授权工具中处理。")
                }
            }
        }
    }
}

struct DutyPrecisionDetails: View {
    let track: DutyGlobe.Track
    let date: Date

    var body: some View {
        if let info = track.precision {
            Section {
                DisclosureGroup {
                    LabeledContent("原坐标系", value: info.frame)
                    if let epoch = info.epoch { LabeledContent("历元", value: epoch.ISO8601Format()) }
                    Text(info.method)
                    Text(info.earthOrientation)
                    ForEach(info.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
                } label: {
                    Label(track.precisionLabel, systemImage: "slider.horizontal.3")
                }
                if let state = track.state(at: date) {
                    DisclosureGroup {
                        Text(date.ISO8601Format())
                        vector(state.position, unit: "km")
                        vector(state.velocity, unit: "km/s")
                    } label: {
                        Label("当前地固系状态", systemImage: "scope")
                    }
                }
            }
            .font(.callout)
            .textSelection(.enabled)
        }
    }

    private func vector(_ values: SIMD3<Double>, unit: String) -> some View {
        VStack(alignment: .leading) {
            Text(unit).foregroundStyle(.secondary)
            Text(String(format: "X %+.8f\nY %+.8f\nZ %+.8f", values.x, values.y, values.z))
                .font(.footnote.monospaced())
        }
    }
}
