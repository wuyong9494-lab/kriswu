import SwiftUI

@MainActor
struct DutyOrbitElements: View {
    let apply: (DutyGlobe.Dataset) -> Void

    private enum Field: String, CaseIterable {
        case name, seconds, a, e, i, raan, argument, anomaly
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var focus: Field?
    @State private var values: [Field: String] = [:]
    @State private var minute = Date()
    @State private var meanAnomaly = false
    @State private var request: UUID?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field(.name, "卫星名称", hint: "手动轨道")
                    DatePicker("历元（UTC）", selection: $minute, displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.compact)
                        .environment(\.calendar, Calendar(identifier: .gregorian))
                        .environment(\.timeZone, .gmt)
                        .accessibilityIdentifier("duty.elements.epoch")
                    field(.seconds, "秒", hint: "0，可填小数")
                } header: {
                    Text("历元 · UTC")
                } footer: {
                    Text("名称留空时使用「手动轨道」。秒留空按 0 计算。")
                }
                Section {
                    field(.a, "半长轴 a", unit: "km")
                    field(.e, "偏心率 e", hint: "0 ≤ e < 1")
                    field(.i, "轨道倾角 i", hint: "0–180", unit: "°")
                    field(.raan, "升交点赤经 Ω", hint: "0–360", unit: "°")
                    field(.argument, "近地点幅角 ω", hint: "0–360", unit: "°")
                } header: {
                    Text("轨道形状与方向")
                } footer: {
                    Text("圆轨道的半长轴等于地心距。近地点半径需比地球赤道半径至少大 80 km。")
                }
                Section {
                    Picker("近点角类型", selection: $meanAnomaly) {
                        Text("真近点角 ν").tag(false)
                        Text("平近点角 M").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("duty.elements.type")
                    field(.anomaly, meanAnomaly ? "平近点角 M" : "真近点角 ν", hint: "0–360", unit: "°")
                } header: {
                    Text("历元位置")
                } footer: {
                    Text("请填近似 TEME 惯性系下的瞬时根数。TLE 平根数请通过 TLE 导入。二体模型取 UT1 ≈ UTC，忽略摄动，仅供估算。")
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .disabled(request != nil)
            .safeAreaInset(edge: .bottom) { submitBar }
            .navigationTitle("轨道六根数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        request = nil
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button("收起") { focus = nil }
                    Spacer()
                    if let focus {
                        Button(focus == .anomaly ? "推演" : "下一项") { advance(from: focus) }
                    }
                }
            }
            .task(id: request) { if let request { await generate(request) } }
            .onChange(of: values) { _ in issue = nil }
            .onChange(of: minute) { _ in issue = nil }
            .onChange(of: meanAnomaly) { _ in issue = nil }
        }
        .privacySensitive()
    }

    private func field(_ key: Field, _ label: String, hint: String = "请输入", unit: String = "") -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(label).layoutPriority(1)
            HStack(spacing: 5) {
                TextField(hint, text: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 }))
                    .keyboardType(key == .name ? .default : .numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                    .monospacedDigit()
                    .focused($focus, equals: key)
                    .submitLabel(key == .anomaly ? .done : .next)
                    .onSubmit { advance(from: key) }
                    .accessibilityLabel(label + unit)
                    .accessibilityIdentifier("duty.elements." + key.rawValue)
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary).accessibilityHidden(true) }
            }
        }
    }

    private func advance(from key: Field) {
        if key == .anomaly { submit() }
        else { focus = Field.allCases.drop(while: { $0 != key }).dropFirst().first }
    }

    private var submitBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(DS.Palette.danger)
                    .accessibilityIdentifier("duty.elements.error")
            }
            Button(action: submit) {
                HStack {
                    if request != nil { ProgressView().tint(.white) }
                    Text(request == nil ? "从历元推演 24 小时" : "正在推演")
                }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(.borderedProminent)
            .disabled(request != nil)
            .accessibilityIdentifier("duty.elements.submit")
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func submit() {
        guard request == nil else { return }
        focus = nil
        issue = nil
        request = UUID()
    }

    private func number(_ key: Field) -> Double? {
        let input = (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if key == .seconds && input.isEmpty { return 0 }
        let normalized = input.folding(options: .widthInsensitive, locale: nil)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: ".")
        guard let result = Double(normalized), result.isFinite else { return nil }
        return result
    }

    private func generate(_ id: UUID) async {
        defer { if request == id { request = nil } }
        func invalid(_ key: Field, _ message: String) {
            issue = message
            focus = key
        }
        let input = (values[.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = input.isEmpty ? "手动轨道" : input
        guard name.count <= 64, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            return invalid(.name, "卫星名称最多 64 个可见字符。")
        }
        guard let seconds = number(.seconds), (0..<60).contains(seconds) else {
            return invalid(.seconds, "历元秒数应大于等于 0 且小于 60。")
        }
        // Compact DatePicker hides seconds and may preserve those from the initial Date.
        let epoch = Date(timeIntervalSince1970: floor(minute.timeIntervalSince1970 / 60) * 60 + seconds)
        guard let a = number(.a), a > 0 else { return invalid(.a, "请用千米填写正的半长轴。") }
        guard let e = number(.e), (0..<1).contains(e) else { return invalid(.e, "偏心率应大于等于 0 且小于 1。") }
        guard let i = number(.i), (0...180).contains(i) else { return invalid(.i, "轨道倾角范围为 0° 至 180°。") }
        guard let raan = number(.raan), (0...360).contains(raan) else { return invalid(.raan, "升交点赤经范围为 0° 至 360°。") }
        guard let argument = number(.argument), (0...360).contains(argument) else { return invalid(.argument, "近地点幅角范围为 0° 至 360°。") }
        guard let anomaly = number(.anomaly), (0...360).contains(anomaly) else { return invalid(.anomaly, "近点角范围为 0° 至 360°。") }
        let mean = meanAnomaly
        let worker = Task.detached(priority: .userInitiated) {
            try DutyClassicalOrbit.track(name: name, epoch: epoch, semiMajorKM: a, eccentricity: e,
                                         inclination: i, raan: raan, argument: argument, anomaly: anomaly, meanAnomaly: mean)
        }
        do {
            let track = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, request == id else { return }
            apply(.init(tracks: [track], stations: []))
            dismiss()
        } catch {
            if !Task.isCancelled, request == id { issue = error.localizedDescription }
        }
    }
}
