import SwiftUI

/// The UTC editor never rounds until the user actually selects a new time.
@MainActor
struct DutyWorldTime: View {
    @Environment(\.dismiss) private var dismiss
    let clock: DutyGlobe.Clock
    let track: DutyGlobe.Track?
    let peaks: [Date]
    let select: (Date) -> Void
    @State private var text = ""
    @State private var nodes: [Date] = []
    @State private var waiting = true
    @State private var issue: String?
    @State private var filter = 0
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("YYYY-MM-DDThh:mm:ss.sssZ", text: $text)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .font(.callout.monospacedDigit())
                        .focused($editing)
                        .accessibilityIdentifier("duty.world.utc")
                        .onChange(of: text) { _ in issue = nil }
                    HStack {
                        ForEach([-1000,-1,1,1000],id:\.self) { n in
                            Button((n > 0 ? "+" : "") + String(n)) { shift(n) }
                                .buttonStyle(.borderless).font(.callout.monospacedDigit())
                                .frame(maxWidth:.infinity,minHeight:44)
                                .accessibilityLabel("偏移 \(n) 毫秒")
                        }
                    }
                    if let issue { Text(issue).foregroundStyle(DS.Palette.warning) }
                    Button { accept() } label: {
                        Label("定位到此时刻", systemImage:"scope").frame(maxWidth:.infinity,minHeight:44)
                    }.accessibilityIdentifier("duty.world.utc.apply")
                } header: { Text("精确时刻 · UTC") } footer: {
                    Text("下方列出当前时间轴内的升交点和已计算的过境峰值。升交点按连续轨道由南向北过赤道估算，序号仅在本页有效。")
                }
                Section {
                    Picker("时间事件",selection:$filter) {
                        Text("升交点 · \(nodes.count)").tag(0)
                        Text("过境峰值 · \(peaks.count)").tag(1)
                    }.pickerStyle(.segmented)
                    if waiting { ProgressView("提取连续轨迹") }
                    else {
                        let values = filter == 0 ? nodes : peaks.sorted()
                        if values.isEmpty {
                            Text(filter == 0 ? "此时段没有连续的升交点" : "先运行过境查询，再回到时间轴")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(values.indices,id:\.self) { i in
                            Button {
                                select(values[i])
                                dismiss()
                            } label: {
                                HStack {
                                    Text(String(format:"%02d",i+1)).font(.caption.weight(.medium))
                                    Spacer()
                                    Text(stamp(values[i])).font(.footnote.monospacedDigit())
                                    Image(systemName:"arrow.forward")
                                }.frame(minHeight:44)
                            }
                        }
                    }
                } header: {
                    if let track { Text(track.name) }
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("时间与圈次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement:.keyboard) { Spacer(); Button("收起") { editing = false } }
            }
            .task {
                text = stamp(clock.date)
                let range = clock.start...clock.end
                defer { waiting = false }
                guard let track else { return }
                let job = Task.detached(priority:.userInitiated) {
                    try DutyWorldNavigation.crossings(track:track,range:range)
                }
                do {
                    nodes = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
                } catch is CancellationError {} catch { issue = "无法提取轨迹，请检查源文件。" }
            }
        }.privacySensitive()
    }

    private func stamp(_ value: Date) -> String {
        let t = (value.timeIntervalSince1970 * 1_000).rounded() / 1_000
        return String(DutySTK.stamp(Date(timeIntervalSince1970:t)).prefix(23)) + "Z"
    }

    private func input() -> Date? {
        var parser = DutySTK.Time()
        guard let value = parser.parse(text.trimmingCharacters(in:.whitespacesAndNewlines)) else {
            issue = "请使用 UTC 日期和时间，例如按当前时刻的格式输入。"
            return nil
        }
        return value
    }

    private func shift(_ n: Int) {
        guard let time = input() else { return }
        text = stamp(time.addingTimeInterval(Double(n) / 1000))
    }

    private func accept() {
        guard let time = input() else { return }
        if let track, track.position(at:time) == nil {
            issue = "当前卫星在此时刻没有有效星历。请检查时段与中间缺口。"
            return
        }
        select(time)
        dismiss()
    }
}
