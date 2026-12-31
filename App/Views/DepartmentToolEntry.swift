import SwiftUI

@MainActor
struct DepartmentToolEntry: View {
    let form: DepartmentToolForm
    @ObservedObject var desk: DepartmentToolDesk
    let owner: UUID?
    @State private var values: [String:String] = [:]
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let required = form.fields.filter(\.required)
        let filled = required.filter { (try? $0.checked(values[$0.id])) != nil }.count
        Form {
            Section {
                Text(form.title).font(.title3.bold())
                if !required.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已填必填项 \(filled) / \(required.count)").font(.subheadline.monospacedDigit())
                        ProgressView(value: Double(filled), total: Double(required.count))
                            .tint(filled == required.count ? HoursInk.success : HoursInk.accent)
                    }
                }
                Text(owner == nil ? "预览不会保存任何内容。" : "保存到本机，等待管理员审批。")
                    .foregroundStyle(HoursInk.muted)
            }
            ForEach(form.fields) { field in
                Section {
                    DepartmentToolInput(field: field, value: Binding(get: { values[field.id] ?? "" },
                                                                    set: { values[field.id] = $0 }))
                } header: {
                    Text(field.label + (field.required ? "" : " · 选填"))
                        .foregroundStyle(HoursInk.text).font(.subheadline.bold())
                }
            }
        }
        .departmentToolSurface()
        .navigationTitle(owner == nil ? "填写预览" : "本机登记")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(owner == nil ? "结束预览" : "提交登记") {
                guard let owner else { dismiss(); return }
                submit(owner)
            }.buttonStyle(HoursPrimary()).disabled(desk.busy).hoursDock()
        }
        .departmentToolError($failure)
    }

    private func submit(_ id: UUID) {
        for field in form.fields {
            do { _ = try field.checked(values[field.id]) }
            catch { failure = "「\(field.label)」\(error.localizedDescription)"; return }
        }
        let submission = values
        Task {
            do {
                try await desk.update(id) { tool in
                    try tool.change(form.id) { try $0.enter(values: submission) }
                }
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct DepartmentToolInput: View {
    let field: DepartmentToolField
    @Binding var value: String

    private static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = .dayMath
        formatter.timeZone = Calendar.dayMath.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        switch field.kind {
        case .text:
            TextField("请填写", text: $value).accessibilityLabel(field.label)
        case .number:
            TextField("最多两位小数", text: $value).keyboardType(.decimalPad)
                .accessibilityLabel(field.label)
        case .choice:
            Picker(field.label, selection: $value) {
                Text("请选择").tag("")
                ForEach(field.options, id: \.self) { option in Text(option).tag(option) }
            }.labelsHidden().accessibilityLabel(field.label)
        case .date:
            if value.isEmpty {
                Button("选择日期") { value = Self.date.string(from: Date()) }
                    .accessibilityLabel("选择\(field.label)")
            } else {
                DatePicker(field.label, selection: Binding(
                    get: { Self.date.date(from: value) ?? Date() },
                    set: { value = Self.date.string(from: $0) }
                ), displayedComponents: .date)
                .labelsHidden().accessibilityLabel(field.label)
                .environment(\.calendar, Calendar.dayMath)
                .environment(\.timeZone, Calendar.dayMath.timeZone)
                if !field.required { Button("清除日期") { value = "" } }
            }
        }
    }
}

private struct DepartmentToolAnswers: View {
    let form: DepartmentToolForm
    let values: [String:String]
    var body: some View {
        ForEach(form.fields) { field in
            let value = values[field.id] ?? ""
            LabeledContent(field.label, value: value.isEmpty ? "—" : value)
        }
    }
}

@MainActor
struct DepartmentToolReturn: View {
    @ObservedObject var desk: DepartmentToolDesk
    let id: UUID
    let form: DepartmentToolForm
    @State private var code = ""
    @State private var receipt: DepartmentToolExchange.Receipt?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let receipt {
                Section(form.title) { DepartmentToolAnswers(form: form, values: receipt.values) }
                Button("换一份回执") { self.receipt = nil; code = "" }
            } else {
                Section("请粘贴同事私发的完整回执") {
                    TextField("DT1.…", text: $code, axis: .vertical)
                        .lineLimit(3...6).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .privacySensitive()
                        .accessibilityLabel("完整回执")
                    if !code.isEmpty { Button("清空重新粘贴") { code = "" } }
                }
            }
            Label("回执无法验证提交人身份，请先核对。相同回执只能导入一次。", systemImage: "person.badge.shield.checkmark")
                .foregroundStyle(HoursInk.warning)
        }
        .departmentToolSurface()
        .navigationTitle("导入回执")
        .safeAreaInset(edge: .bottom) {
            Button(receipt == nil ? "核对回执" : "确认登记") {
                do {
                    if let receipt { submit(receipt) }
                    else { receipt = try DepartmentToolExchange.read(code, for: form) }
                } catch { failure = error.localizedDescription }
            }.buttonStyle(HoursPrimary()).disabled(desk.busy || code.isEmpty).hoursDock()
        }
        .departmentToolError($failure)
    }

    private func submit(_ item: DepartmentToolExchange.Receipt) {
        Task {
            do {
                try await desk.update(id) { tool in
                    try tool.change(form.id) { try $0.enter(values: item.values, channel: .returned, id: item.id) }
                }
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

@MainActor
struct DepartmentToolReview: View {
    @ObservedObject var desk: DepartmentToolDesk
    let id: UUID
    let form: DepartmentToolForm
    let row: DepartmentToolRecord
    @State private var comment = ""
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section(form.title) {
                LabeledContent("来源", value: row.channel.rawValue)
                LabeledContent("登记于", value: Date(timeIntervalSince1970: Double(row.entry.createdAt))
                    .formatted(date: .abbreviated, time: .standard))
                Label("请核对提交来源与内容，代号或姓名不能验证身份。", systemImage: "person.badge.shield.checkmark")
                    .font(.footnote).foregroundStyle(HoursInk.warning)
                DepartmentToolAnswers(form: form, values: row.entry.values)
            }
            if !row.decisions.isEmpty {
                Section("审批记录") {
                    ForEach(row.decisions.indices.reversed(), id: \.self) { index in
                        let decision = row.decisions[index]
                        VStack(alignment: .leading, spacing: 5) {
                            Text(decision.status.rawValue).font(.headline)
                            if !decision.comment.isEmpty { Text(decision.comment) }
                            Text(decision.at.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(HoursInk.muted)
                        }
                    }
                }
            }
            Section {
                TextField("意见（选填，240 字以内）", text: $comment)
                ForEach(DepartmentToolRecord.Status.allCases, id: \.self) { status in
                    if status != row.status {
                        Button(actionTitle(status), role: status == .declined ? .destructive : nil) { decide(status) }
                    }
                }
            } header: { Text("当前为\(row.status.rawValue)") }
            footer: { Text("审批仅保存在本机，不会通知填表人。") }
        }
        .departmentToolSurface()
        .navigationTitle("审批登记")
        .disabled(desk.busy)
        .departmentToolError($failure)
    }

    private func actionTitle(_ status: DepartmentToolRecord.Status) -> String {
        switch status {
        case .pending: return "恢复待审批"
        case .approved: return "通过"
        case .declined: return "不通过"
        }
    }

    private func decide(_ status: DepartmentToolRecord.Status) {
        Task {
            do {
                try await desk.update(id) { tool in
                    try tool.change(form.id) { try $0.review(row, status: status, comment: comment) }
                }
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
