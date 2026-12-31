import SwiftUI
import UniformTypeIdentifiers

struct DutyReportSession: Identifiable {
    let owner: String
    let revision: Int
    let includesActivity: Bool
    let draft: DutyReportDraft
    var id: UUID { draft.id }
}

struct DutyReportComposer: View {
    let report: DutyReport
    let member: DutyReport.Member
    let onCompose: (DutyReportSession) -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = WorkLogStore.shared
    @State private var includeActivity = false

    private var locked: Bool { store.settings.workLogLock && !log.unlocked }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if locked {
                Button {
                    Task { _ = await log.unlock() }
                } label: {
                    Label("解锁后可附本机清单与留痕数量", systemImage: "lock")
                        .font(.subheadline).frame(minHeight: 44)
                }
            } else if log.storageError != nil {
                Text("留痕暂不可读，本次只汇总班表。").font(.footnote).foregroundStyle(.secondary)
            } else {
                Toggle("附本机清单与留痕数量", isOn: $includeActivity)
                    .font(.subheadline)
                if includeActivity {
                    Text("仅统计本机纳入日期内的归档和留痕数量。请核对归属，缺少记录的项目将省略。")
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink {
                        WorkLogView()
                    } label: {
                        Label("核对本机留痕", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline).frame(minHeight: 44)
                    }
                }
            }
            Button(action: compose) {
                Label("生成" + report.period.rawValue + "草稿", systemImage: "square.and.pencil")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(DS.Palette.accentFill)
            .accessibilityIdentifier("duty.report.compose")
        }
        .card()
    }

    @MainActor private func compose() {
        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
              store.role != .manager, store.myRosterName == member.summary.name else { return }
        let activity = includeActivity && !locked && log.storageError == nil
        let dates = activity ? log.entries.map { DayKey(date: $0.date, calendar: .app) } : []
        var draft = report.draft(for: member, records: activity ? store.records.taskHistory : [:], logDates: dates)
        if store.syncLooksBroken || store.settings.syncState?.isFailure == true || store.pendingScheduleReview != nil {
            draft.text += "\n\n按本机保留的班表生成，最新同步状态待核对。"
        }
        onCompose(DutyReportSession(owner: member.summary.name, revision: store.dataRevision, includesActivity: activity, draft: draft))
    }
}

private extension DutyReportDraft.Format {
    var contentType: UTType { UTType(filenameExtension: rawValue) ?? .data }
}

private struct DutyReportFile: FileDocument {
    static var readableContentTypes: [UTType] { DutyReportDraft.Format.allCases.map(\.contentType) }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct DutyReportEditor: View {
    let session: DutyReportSession
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = WorkLogStore.shared
    @ObservedObject private var account = AppAccountManager.shared
    @State private var edited: DutyReportDraft
    @State private var savedText: String
    @State private var format: DutyReportDraft.Format = .word
    @State private var file: DutyReportFile?
    @State private var preparing = false
    @State private var exporting = false
    @State private var discard = false
    @State private var status: String?
    @FocusState private var typing: Bool

    init(session: DutyReportSession) {
        self.session = session
        _edited = State(initialValue: session.draft)
        _savedText = State(initialValue: session.draft.text)
    }

    private var permitted: Bool {
        !AppStore.isDemo && !account.isExternalRestricted && store.role != .manager && store.myRosterName == session.owner
    }
    private var locked: Bool { session.includesActivity && store.settings.workLogLock && !log.unlocked }
    private var dirty: Bool { edited.text != savedText }
    private var ready: Bool {
        permitted && !locked && !preparing && !exporting &&
            !edited.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && edited.text.utf16.count <= 8000
    }

    var body: some View {
        NavigationStack {
            Group {
                if !permitted {
                    AppEmptyStateCard(icon: "lock", title: "账号已变化", message: "返回后请重新生成个人报告。")
                } else if locked {
                    AppEmptyStateCard(icon: "lock", title: "草稿包含工作留痕统计", message: "请先解锁。",
                                      actionTitle: "解锁") { Task { _ = await log.unlock() } }
                } else {
                    editor
                }
            }
            .navigationTitle("编辑报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if dirty { discard = true } else { dismiss() }
                    }.disabled(preparing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if typing {
                        Button("完成") { typing = false }
                    } else if permitted && !locked {
                        Button("导出") { save() }.disabled(!ready)
                            .accessibilityIdentifier("duty.report.export")
                    }
                }
            }
            .confirmationDialog("放弃未导出的修改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(dirty || preparing)
        .fileExporter(isPresented: $exporting, document: file, contentType: format.contentType,
                      defaultFilename: "工作报告-" + edited.period) { result in
            file = nil
            switch result {
            case .success:
                savedText = edited.text
                status = "已保存到所选位置"
            case .failure:
                status = "未保存文件，请检查存储空间和保存位置。"
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if !typing {
                Text(edited.title).font(.headline)
                Picker("导出格式", selection: $format) {
                    ForEach(DutyReportDraft.Format.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }.pickerStyle(.segmented)
                if store.dataRevision != session.revision {
                    Text("班表已更新，本草稿仍保留生成时的数据。").font(.footnote).foregroundStyle(DS.Palette.warning)
                } else if format != .word {
                    Text("仅正文可编辑。附带的月度数据以生成时的班表为准。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            TextEditor(text: $edited.text).font(.body).lineSpacing(5).focused($typing)
                .accessibilityLabel("报告正文")
                .padding(DS.Space.xs)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).stroke(Color.secondary.opacity(0.3)))
                .onChange(of: edited.text) { _ in status = nil }
            if preparing { ProgressView("正在本机生成文件") }
            if edited.text.utf16.count > 8000 {
                Text("正文超过 8000 个字符，请精简后导出。").font(.footnote).foregroundStyle(DS.Palette.warning)
            } else if let status {
                Text(status).font(.footnote)
            } else if !typing {
                Text("关闭后不保留草稿，请先导出。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(DS.Space.m)
        .disabled(preparing || exporting)
    }

    @MainActor private func save() {
        guard ready else { return }
        preparing = true
        let (draft, choice) = (edited, format)
        Task {
            defer { preparing = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try draft.export(choice) }.value
                guard permitted, !locked else { return }
                file = DutyReportFile(data: result)
                exporting = true
            } catch {
                status = "生成失败，请缩短正文或改用其他格式。"
            }
        }
    }
}
