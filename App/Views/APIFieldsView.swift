import SwiftUI

/// 设置 › 接口字段查看：网站数据接口返回了哪些字段，看有没有排班顺序号、轮次这类字段。
/// 人名只留姓、长数字只留前三位，截图前仍需核对隐私。
struct APIFieldsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var syncing = false
    @State private var filter = ""

    private func matches(_ path: String, _ name: String) -> Bool {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || path.localizedCaseInsensitiveContains(query) || name.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        List {
            Section {
                Text("★ 表示可能与排班顺序有关的字段。示例已做部分遮挡，复制或分享前请核对隐私。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !filter.isEmpty {
                    Text("右上角会复制全部字段，包括未显示的内容。").font(.footnote)
                    Button("清除筛选") { filter = "" }
                }
            }
            if store.apiFields.isEmpty {
                Section {
                    EmptyState(icon: "tablecells", title: "还没有接口数据",
                               message: "同步一次后再来看。网站要是没有数据接口（只能读网页），这里会一直是空的。")
                    Button {
                        syncing = true
                        Task { @MainActor in
                            _ = await store.sync(userInitiated: true, source: "接口字段查看")
                            syncing = false
                        }
                    } label: {
                        Label(syncing ? "正在同步…" : "现在同步", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(syncing || !store.canSync)
                }
            } else {
                let suspects = store.apiFields.flatMap { t in t.fields.filter { $0.looksLikeOrder && matches(t.path, $0.name) }.map { (t.path, $0) } }
                Section {
                    if suspects.isEmpty {
                        Label(filter.isEmpty ? "未识别出排班顺序字段。" : "筛选结果中没有顺序字段。", systemImage: "info.circle")
                    } else {
                        ForEach(Array(suspects.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("★ \(item.1.name)").font(.subheadline.weight(.semibold))
                                Text("例：\(item.1.samples.joined(separator: " / "))（\(item.1.distinct) 种）")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(item.0).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    Text("可能是顺序的字段")
                }
                ForEach(Array(store.apiFields.enumerated()), id: \.offset) { _, table in
                    let visible = table.fields.filter { matches(table.path, $0.name) }
                    if !visible.isEmpty || filter.isEmpty {
                        Section {
                            ForEach(visible, id: \.name) { field in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((field.looksLikeOrder ? "★ " : "") + field.name)
                                        .font(.subheadline.monospaced())
                                        .foregroundStyle(field.looksLikeOrder ? DS.Palette.accent : Color.primary)
                                    Text(field.samples.isEmpty ? "（都是空的）" : field.samples.joined(separator: " / ") + "（\(field.distinct) 种）")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } header: {
                            Text("\(table.path) · \(table.rows) 条")
                        }
                    }
                }
                if let date = store.apiFieldsDate {
                    Section {
                        Text("来自 \(date.formatted(date: .abbreviated, time: .shortened)) 的同步")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .appList()
        .searchable(text: $filter, prompt: "查找接口路径或字段名")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("接口字段查看")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = APIFieldInspector.text(store.apiFields)
                    ToastCenter.shared.show("已复制", style: .success)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(store.apiFields.isEmpty)
                .accessibilityLabel("复制全部字段")
            }
        }
    }
}
