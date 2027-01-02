import SwiftUI

@MainActor
struct DutyOrbitElements: View {
    @Binding var orientation: DutyPrecision.Table?
    let apply: (DutyGlobe.Dataset) -> Void

    init(orientation: Binding<DutyPrecision.Table?> = .constant(nil), apply: @escaping (DutyGlobe.Dataset) -> Void) {
        _orientation = orientation
        self.apply = apply
    }

    private enum Field: String, CaseIterable {
        case name, seconds, a, e, i, raan, argument, anomaly, x, y, z, vx, vy, vz
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var focus: Field?
    @State private var values: [Field: String] = [:]
    @State private var minute = Date()
    @State private var meanAnomaly = false
    @State private var cartesian = false
    @State private var frame = DutyPrecision.Frame.teme
    @State private var model = DutyPrecision.Model.kepler
    @State private var gravity: DutyPrecision.Gravity?
    @State private var externalData: DutyDynamicsInput?
    @State private var solver: DutyPrecision.Solver = .dormandPrince
    @State private var tolerance: DutyPrecision.LocalTolerance = .standard
    @State private var hours = 24

    private var lastField: Field { cartesian ? .vz : .anomaly }
    private var order: [Field] {
        cartesian ? [.name, .seconds, .x, .y, .z, .vx, .vy, .vz] :
                    [.name, .seconds, .a, .e, .i, .raan, .argument, .anomaly]
    }
    @State private var request: UUID?
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("初始状态", selection: $cartesian) {
                        Text("六根数").tag(false)
                        Text("位置与速度").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("duty.elements.input")
                }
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
                if cartesian { cartesianFields } else { elementFields }
                propagation
                if model != .kepler || cartesian { accuracy }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .disabled(request != nil)
            .safeAreaInset(edge: .bottom) { submitBar }
            .navigationTitle(cartesian ? "轨道状态向量" : "轨道六根数")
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
                        Button(focus == lastField ? "推演" : "下一项") { advance(from: focus) }
                    }
                }
            }
            .task(id: request) { if let request { await generate(request) } }
            .onChange(of: values) { _ in issue = nil }
            .onChange(of: minute) { _ in issue = nil }
            .onChange(of: meanAnomaly) { _ in issue = nil }
            .onChange(of: cartesian) { _ in focus = nil; issue = nil }
            .onChange(of: frame) { _ in issue = nil }
            .onChange(of: model) { _ in issue = nil }
            .onChange(of: hours) { _ in issue = nil }
            .onChange(of: orientation?.label) { _ in issue = nil }
            .onChange(of: gravity?.summary) { _ in issue = nil }
            .onChange(of: solver) { _ in issue = nil }
            .onChange(of: tolerance) { _ in issue = nil }
            .onChange(of: externalData?.title) { _ in issue = nil }
        }
        .privacySensitive()
    }

    @ViewBuilder private var elementFields: some View {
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
            Text("请填惯性系瞬时根数。TLE 平根数请通过目录导入。")
        }
    }

    @ViewBuilder private var cartesianFields: some View {
        Section("地心惯性系位置") {
            field(.x, "X", unit: "km")
            field(.y, "Y", unit: "km")
            field(.z, "Z", unit: "km")
        }
        Section {
            field(.vx, "VX", unit: "km/s")
            field(.vy, "VY", unit: "km/s")
            field(.vz, "VZ", unit: "km/s")
        } header: {
            Text("同历元速度")
        } footer: {
            Text("请核对参考坐标系。地固系状态请通过 OEM 导入。")
        }
    }

    private var propagation: some View {
        Section {
            Picker("参考系", selection: $frame) {
                ForEach(DutyPrecision.Frame.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
            }.accessibilityIdentifier("duty.precision.frame")
            DutyPrecisionButton(table: $orientation)
            Picker("力模型", selection: $model) {
                ForEach(DutyPrecision.Model.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
            }.accessibilityIdentifier("duty.precision.model")
            if model == .harmonics { DutyPrecisionGravityButton(field: $gravity) }
            if model != .kepler { DutyDynamicsButton(input:$externalData) }
            Picker("时长", selection: $hours) {
                ForEach([1,3,6,12,24], id: \.self) { h in Text("\(h) 小时").tag(h) }
            }
        } header: {
            Text("推演设置")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if frame == .teme && model == .harmonics {
                    Text("静态重力场需要 GCRF 或 EME2000。").foregroundStyle(DS.Palette.warning)
                } else if frame != .teme && orientation == nil {
                    Text("请先导入覆盖整个时段的地球定向表。").foregroundStyle(DS.Palette.warning)
                } else {
                    Text(frame.description(orientation))
                }
                if let orientation, let epoch {
                    Text("历元 \(orientation.status(at:epoch)) · 终点 \(orientation.status(at:epoch.addingTimeInterval(Double(hours * 3600))))")
                }
                if model == .kepler {
                    Text(cartesian ? "数值推演，仅考虑地心引力。" : "二体解析解，仅考虑地心引力。")
                    if externalData != nil { Text("二体模式不使用已导入的外力。") }
                } else if let externalData {
                    Text("外力只使用 \(externalData.object) 的 \(externalData.title)，不含潮汐与机动。")
                } else {
                    Text("未计日月引力、太阳光压、大气阻力、潮汐与机动。")
                }
            }
        }
    }

    private var accuracy: some View {
        Section {
            Picker("积分方法",selection:$solver) {
                ForEach(DutyPrecision.Solver.allCases,id:\.self) { method in
                    Text(method.rawValue).tag(method)
                }
            }.accessibilityIdentifier("duty.precision.solver")
            Picker("局部容限",selection:$tolerance) {
                ForEach(DutyPrecision.LocalTolerance.allCases,id:\.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }.accessibilityIdentifier("duty.precision.tolerance")
        } header: {
            Text("数值精度")
        } footer: {
            VStack(alignment:.leading,spacing:3) {
                Text(tolerance.label).monospacedDigit()
                Text("仅约束单步估计误差。真实精度还取决于初始星历、力模型和观测资料。")
            }
        }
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
                    .submitLabel(key == lastField ? .done : .next)
                    .onSubmit { advance(from: key) }
                    .accessibilityLabel(label + unit)
                    .accessibilityIdentifier("duty.elements." + key.rawValue)
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary).accessibilityHidden(true) }
            }
        }
    }

    private func advance(from key: Field) {
        if key == lastField { submit() }
        else { focus = order.drop(while: { $0 != key }).dropFirst().first }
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
                    Text(request == nil ? "从历元推演 \(hours) 小时" : "正在推演")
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

    private var epoch: Date? {
        guard let seconds = number(.seconds), (0..<60).contains(seconds) else { return nil }
        // Compact DatePicker hides seconds and may preserve those from the initial Date.
        return Date(timeIntervalSince1970: floor(minute.timeIntervalSince1970 / 60) * 60 + seconds)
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
        guard let epoch else {
            return invalid(.seconds, "历元秒数应大于等于 0 且小于 60。")
        }
        let plan = DutyPrecision.Plan(model: model, frame: frame, orientation: orientation,
                                      gravity: model == .harmonics ? gravity : nil, hours: hours,
                                      environment:model == .kepler ? nil : externalData,
                                      solver:solver,tolerance:tolerance)
        if cartesian {
            let keys: [Field] = [.x,.y,.z,.vx,.vy,.vz]
            let data = keys.compactMap { number($0) }
            guard data.count == 6 else {
                let missing = keys.first(where: { number($0) == nil }) ?? .x
                return invalid(missing, "请完整输入三个位置分量和三个速度分量。")
            }
            let p = SIMD3(data[0], data[1], data[2]), v = SIMD3(data[3], data[4], data[5])
            return await run(id) {
                try DutyClassicalOrbit.track(name: name, epoch: epoch, positionKM: p, velocityKMPS: v, plan: plan)
            }
        }
        guard let a = number(.a), a > 0 else { return invalid(.a, "请用千米填写正的半长轴。") }
        guard let e = number(.e), (0..<1).contains(e) else { return invalid(.e, "偏心率应大于等于 0 且小于 1。") }
        guard let i = number(.i), (0...180).contains(i) else { return invalid(.i, "轨道倾角范围为 0° 至 180°。") }
        guard let raan = number(.raan), (0...360).contains(raan) else { return invalid(.raan, "升交点赤经范围为 0° 至 360°。") }
        guard let argument = number(.argument), (0...360).contains(argument) else { return invalid(.argument, "近地点幅角范围为 0° 至 360°。") }
        guard let anomaly = number(.anomaly), (0...360).contains(anomaly) else { return invalid(.anomaly, "近点角范围为 0° 至 360°。") }
        let mean = meanAnomaly
        await run(id) {
            try DutyClassicalOrbit.track(name: name, epoch: epoch, semiMajorKM: a, eccentricity: e,
                                         inclination: i, raan: raan, argument: argument, anomaly: anomaly,
                                         meanAnomaly: mean, plan: plan)
        }
    }

    private func run(_ id: UUID, operation: @escaping @Sendable () throws -> DutyGlobe.Track) async {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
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
