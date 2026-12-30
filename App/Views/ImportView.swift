import SwiftUI
import UniformTypeIdentifiers

/// 粘贴或选择文件导入排班表，先预览识别结果，确认后再写入。
struct ImportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingText: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var text: String
    @State private var showingFilePicker = false
    @State private var fileError: String?
    var onImported: (() -> Void)?

    init(initialText: String = "", onImported: (() -> Void)? = nil) {
        _text = State(initialValue: initialText)
        self.onImported = onImported
    }

    private var preview: Result<ParseResult, Error>? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Result { try store.parser.parse(text) }
    }

    var body: some View {
        Form {
            Group {
                Section {
                    TextEditor(text: $text)
                        .focused($editingText)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: textSize.isAccessibilitySize ? 190 : 132)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("排班内容")
                        .accessibilityIdentifier("duty.import.text")
                    let stacked = textSize >= .xxLarge
                    let actions = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                    actions {
                        Button {
                            guard let value = UIPasteboard.general.string,
                                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                fileError = "未读取到排班文字，已保留当前内容。"
                                return
                            }
                            fileError = nil
                            text = value
                            editingText = false
                        } label: { Label("粘贴", systemImage: "doc.on.clipboard") }
                        if !stacked { Spacer() }
                        Button { editingText = false; showingFilePicker = true } label: { Label("选择文件", systemImage: "folder") }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.large)
                    if let fileError {
                        AppErrorBannerCard(message: fileError)
                    }
                } header: {
                    Text("排班内容")
                } footer: {
                    Text("""
                    支持 Excel/WPS 粘贴、CSV、ICS、JSON，也可以逐行输入，例如「10/9 白班」。
                    多人排班表会自动找出「\(store.settings.aliases.joined(separator: " / "))」那一行或那一列。
                    """)
                }

                if let preview {
                    switch preview {
                    case .success(let result):
                        Section("导入预览") {
                            LabeledContent(result.format.rawValue, value: "\(result.entries.count) 天")
                            if let range = result.range {
                                Label("将替换 \(range.lowerBound.dateText) 至 \(range.upperBound.dateText) 的旧排班",
                                      systemImage: "arrow.triangle.2.circlepath")
                                    .font(DS.Font.body).foregroundStyle(DS.Palette.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            AppPrimaryCTA(title: "导入这 \(result.entries.count) 天排班", icon: "square.and.arrow.down") {
                                store.apply(result)
                                onImported?()
                                dismiss()
                            }
                            .accessibilityIdentifier("duty.import.confirm")
                        }
                        Section(result.entries.count > 62 ? "逐日预览（前 62 天）" : "逐日预览") {
                            ForEach(result.entries.sorted { $0.key < $1.key }.prefix(62), id: \.key) { entry in
                                LabeledContent {
                                    let display = ShiftDisplay(raw: entry.value, matcher: store.matcher)
                                    ShiftLabel(display: display, fallback: entry.value)
                                } label: {
                                    Text(entry.key.dateText)
                                }
                            }
                        }
                    case .failure(let error):
                        Section("识别结果") {
                            AppErrorBannerCard(message: error.localizedDescription)
                        }
                    }
                }
            }
            // 只读时按钮、输入框不能用，但页面照样能滚动（整个列表 disabled 会连滚动都禁掉）
            .disabled(!store.canEdit)
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .adminOnly()
        .navigationTitle("导入排班")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { editingText = false }
                    .accessibilityIdentifier("duty.import.dismissKeyboard")
            }
        }
        .fileImporter(isPresented: $showingFilePicker,
                      allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .json, .calendarEvent, .html, .data]) { result in
            fileError = nil
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let s = SyncService.decode(data) else {
                    fileError = "无法读取这个文件。Excel 文件请先另存为 CSV，或直接复制表格粘贴。"
                    return
                }
                text = HTMLText.looksLikeHTML(s) ? HTMLText.toText(s) : s
            case .failure(let error):
                fileError = error.localizedDescription
            }
        }
    }
}
