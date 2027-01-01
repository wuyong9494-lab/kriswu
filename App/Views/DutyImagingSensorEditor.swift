import SwiftUI

func imagingNumber(_ raw: String) throws -> Double? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let text = trimmed.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
    guard let value = Double(text), value.isFinite else { throw DutyImaging.Issue("请核对数值，留空可取消此项。") }
    return value
}

/// Keep all user-entered instrument data scoped to this analysis, including when selecting another target.
/// A per-satellite profile is a complete override. Blank fields there must never inherit another calibration.
@MainActor
struct DutyImagingSensorEditor: View {
    typealias Profile = DutyImaging.Sensor
    let tracks: [DutyGlobe.Track]
    @Binding var shared: Profile?
    @Binding var sensors: [String: Profile]
    @Environment(\.dismiss) private var dismiss
    @State private var selected: TrackProfile?
    @State private var query = ""

    private struct TrackProfile: Identifiable {
        let track: String?
        var id: String { track.map { "track." + $0 } ?? "shared" }
        var label: String { track ?? "通用参数" }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    entry(.init(track: nil), shared)
                } footer: {
                    Text("仅在本次分析中使用。仅当所选卫星具有相同参数时才设置通用值。")
                }
                Section {
                    ForEach(tracks.filter { query.isEmpty || $0.name.localizedStandardContains(query) }) { track in
                        entry(.init(track: track.id), sensors[track.id])
                    }
                } header: { Text("分星设置") } footer: {
                    Text("单星设置完全替代通用值。未提供的参数不参与估算。")
                }
            }
            .appList()
            .searchable(text: $query, prompt: "查找卫星")
            .navigationTitle("载荷与指向").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item: $selected) { item in
                let current: Profile? = item.track.map { sensors[$0] } ?? shared
                InstrumentValues(name: item.label, profile: current) { updated in
                    if let id = item.track { sensors[id] = updated } else { shared = updated }
                }
            }
        }.privacySensitive()
    }

    private func entry(_ item: TrackProfile, _ profile: Profile?) -> some View {
        Button { selected = item } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.label).font(.headline).foregroundStyle(DS.Palette.textPrimary)
                    if let profile {
                        Text(summary(profile)).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(item.track != nil && shared != nil ? "沿用通用参数" : "未配置")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote)
            }.frame(minHeight: 46).contentShape(Rectangle())
        }
    }

    private func summary(_ profile: Profile) -> String {
        var pieces: [String] = []
        if let angle = profile.halfAngle { pieces.append(String(format: "半视场 %.3f°", angle)) }
        if let span = profile.scanSeconds { pieces.append(String(format: "推扫 %.2f s", span)) }
        if profile.focalMM != nil { pieces.append("焦平面") }
        if profile.rollBias != nil || profile.pitchBias != nil || profile.trackingRate != nil { pieces.append("指向") }
        return pieces.joined(separator: " · ")
    }
}

@MainActor
private struct InstrumentValues: View {
    typealias Profile = DutyImaging.Sensor
    let name: String
    let commit: (Profile?) -> Void
    let configured: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String]
    @State private var message: String?
    @FocusState private var editing: Bool

    init(name: String, profile: Profile?, commit: @escaping (Profile?) -> Void) {
        self.name = name
        self.configured = profile != nil
        self.commit = commit
        let p = profile ?? Profile()
        let numbers = [p.halfAngle,p.scanSeconds,p.focalMM,p.pixelMicrons,p.rollBias,p.pitchBias,p.trackingRate]
        _values = State(initialValue: numbers.map { $0.map { String($0) } ?? "" })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("横向半视场（°）", 0)
                    field("推扫时长（秒）", 1)
                } header: { Text("成像范围") } footer: {
                    Text("不填时长按瞬时圆锥视场。填写后按恒定指向角估算推扫条带，最长 300 秒。")
                }
                Section {
                    field("焦距（毫米）", 2)
                    field("探元间距（微米）", 3)
                } header: { Text("地面采样距离 GSD") } footer: {
                    Text("同时填写两项，估计局部切平面上较差方向的采样间距。")
                }
                Section {
                    field("横向偏置（°）", 4)
                    field("沿轨偏置（°）", 5)
                    field("跟踪速率上限（°/秒）", 6)
                } header: { Text("指向约束") } footer: {
                    Text("右摆、前视为正。按角度差近似扣除偏置。速率针对局部轨道坐标系中的视线变化。")
                }
                if configured { Button("移除此设置", role: .destructive) { commit(nil); dismiss() } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("收起键盘") { editing = false } }
            }
            .alert("请核对参数", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") { message = nil }
            } message: { Text(message ?? "") }
        }.privacySensitive()
    }

    private func field(_ title: String, _ i: Int) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 6)
            TextField("未提供", text: $values[i]).keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing).frame(maxWidth: 116)
                .focused($editing).accessibilityLabel(title)
        }
    }

    private func save() {
        do {
            let v = try values.map(imagingNumber)
            let profile = Profile(halfAngle: v[0], scanSeconds: v[1], focalMM: v[2], pixelMicrons: v[3],
                                  rollBias: v[4], pitchBias: v[5], trackingRate: v[6])
            try profile.validate()
            commit(profile == Profile() ? nil : profile)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}

struct ImagingAngleInput: View {
    let title: String
    @Binding var value: Double
    var lower: Double = 0
    @State private var input = ""
    @State private var editing = false

    private var validAngle: Double? {
        guard let angle = try? imagingNumber(input), (lower...90).contains(angle) else { return nil }
        return angle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent(title) {
                Button {
                    input = String(value)
                    editing = true
                } label: {
                    Label(value.formatted(.number.precision(.fractionLength(1...6))) + "°", systemImage: "pencil")
                        .monospacedDigit().frame(minHeight: 44)
                }.accessibilityLabel("精确输入" + title)
            }.font(.subheadline.weight(.medium))
            Slider(value: $value, in: lower...90, step: 0.1).accessibilityLabel(title)
        }
        .alert(title, isPresented: $editing) {
            TextField("角度", text: $input).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("使用") { if let validAngle { value = validAngle } }.disabled(validAngle == nil)
        } message: {
            Text("\(Int(lower))° 至 90°")
        }
    }
}
