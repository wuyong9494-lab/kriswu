import SwiftUI

@MainActor
struct DepartmentToolEditor: View {
    @ObservedObject var desk: DepartmentToolDesk
    @State var form: DepartmentToolForm
    var revising = false
    let save: @MainActor (DepartmentToolForm) async throws -> Void
    @State private var field: DepartmentToolField?
    @State private var failure: String?
    @State private var preview = false
    @State private var confirm = false

    var body: some View {
        let rehearsal = DepartmentToolProgress.recognizes(form)
        Form {
            Section {
                if rehearsal { Text(form.title).font(.headline) }
                else { TextField("应用名称", text: $form.title) }
                DatePicker("截止时间", selection: Binding(get: { form.end }, set: {
                    form.deadline = Int($0.timeIntervalSince1970)
                }))
            }
            if rehearsal {
                Section {
                    ForEach(form.fields) { field in
                        LabeledContent(field.label, value: "\(field.options.count) 个选项")
                    }
                } footer: {
                    Text("演练只允许使用固定选项。要调整模拟任务或成员数量，请新建演练。")
                }
            } else {
                Section {
                    ForEach(form.fields) { value in
                        Button {
                            field = value
                        } label: {
                            HStack {
                                Label(value.label, systemImage: value.kind.symbol).foregroundStyle(HoursInk.text)
                                Spacer()
                                Text(value.required ? value.kind.label : value.kind.label + " · 选填")
                                    .font(.subheadline).foregroundStyle(HoursInk.muted)
                                Image(systemName: "chevron.right").font(.caption)
                            }.contentShape(Rectangle())
                        }
                    }
                    .onMove { form.fields.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { form.fields.remove(atOffsets: $0) }
                    Button { field = DepartmentToolField("") } label: {
                        Label("添加字段", systemImage: "plus")
                    }.disabled(form.fields.count >= 20)
                } header: {
                    HStack {
                        Text("字段 · \(form.fields.count) / 20")
                        Spacer()
                        EditButton()
                    }
                } footer: {
                    Text("至少保留一个必填项。点击编辑可排序和删除。")
                }
            }
            Button {
                do { try prepare(); preview = true }
                catch { failure = error.localizedDescription }
            } label: { Label("预览填写页", systemImage: "eye") }
        }
        .departmentToolSurface()
        .navigationTitle(revising ? "新建版本" : "编辑草稿")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(revising ? "保存为新版本" : "保存到本机") {
                do {
                    try prepare()
                    if revising { confirm = true } else { commit() }
                } catch { failure = error.localizedDescription }
            }.buttonStyle(HoursPrimary()).disabled(desk.busy).hoursDock()
        }
        .confirmationDialog("当前版本将封存，记录和审批保留在原版本。", isPresented: $confirm, titleVisibility: .visible) {
            Button("封存并新建版本") { commit() }
        }
        .sheet(item: $field) { selected in
            DepartmentToolFieldEditor(field: selected) { edited in
                guard !form.fields.contains(where: { $0.id != edited.id && $0.label == edited.label })
                else { throw DepartmentToolError.field }
                if let index = form.fields.firstIndex(where: { $0.id == edited.id }) { form.fields[index] = edited }
                else { form.fields.append(edited) }
            }
        }
        .sheet(isPresented: $preview) {
            NavigationStack { DepartmentToolEntry(form: form, desk: desk, owner: nil) }
        }
        .departmentToolError($failure)
    }

    private func prepare() throws {
        form.title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try form.validate(openingAt: Int(Date().timeIntervalSince1970))
    }

    private func commit() {
        Task {
            do { try await save(form) } catch { failure = error.localizedDescription }
        }
    }
}

@MainActor
private struct DepartmentToolFieldEditor: View {
    @State var field: DepartmentToolField
    let apply: (DepartmentToolField) throws -> Void
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("字段名称", text: $field.label)
                Picker("类型", selection: $field.kind) {
                    ForEach(DepartmentToolField.Kind.allCases, id: \.self) { type in
                        Label(type.label, systemImage: type.symbol).tag(type)
                    }
                }
                Toggle("必填", isOn: $field.required)
                if field.kind == .choice {
                    let count = field.options.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                    Section("单选项 · 每行一个 · \(count) / 30") {
                        TextField("如现场、线上，请分行填写", text: Binding(
                            get: { field.options.joined(separator: "\n") },
                            set: { field.options = $0.components(separatedBy: "\n") }
                        ), axis: .vertical).lineLimit(3...10)
                    }
                }
            }
            .departmentToolSurface()
            .navigationTitle("编辑字段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        do {
                            var next = field
                            next.label = field.label.trimmingCharacters(in: .whitespacesAndNewlines)
                            next.options = next.kind == .choice
                                ? field.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                                : []
                            try next.validate()
                            try apply(next)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }
                }
            }
            .departmentToolError($failure)
        }
    }
}
