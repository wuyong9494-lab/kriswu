import SwiftUI
import UniformTypeIdentifiers

/// 备份与恢复：把设置、排班、全员排班导出成一个文件，存到「文件」App 或发给自己；换手机或重装后再导入。
struct BackupView: View {
    @EnvironmentObject private var store: AppStore
    @State private var backupURL: URL?
    @State private var backupError: String?
    @State private var backupAttempt = 0
    /// 选文件夹（自动备份）还是选备份文件（恢复）
    @State private var pickFolder = false
    @State private var verifying = false
    @State private var verifiedSummary: String?
    @State private var restoreRevision: Int?
    @State private var settingsBeforeRestore: AppSettings?
    @State private var recordsBeforeRestore: RecordsState?
    @State private var verifiedExport: String?
    @State private var showImporter = false
    @State private var confirmRestore: Data?
    @State private var restoreSummary = ""
    @State private var message: String?

    @State private var encryptedExport: Data?
    @State private var lockedBackup: Data?
    @State private var openedBackup: Data?

    var body: some View {
        Form {
            Section {
                if let backupURL {
                    if store.canEdit {
                        Button {
                            guard store.canEdit, !store.persistenceBlocked, !store.recordsBlocked,
                                  let bytes = try? store.backupData(), (try? BackupArchive(data: bytes)) != nil else {
                                message = "请重新打开备份页并核对管理员权限。"
                                return
                            }
                            encryptedExport = bytes
                        } label: { Label("导出加密备份", systemImage: "lock.doc") }
                        .accessibilityIdentifier("backup.encrypted")
                    }
                    if let verifiedExport {
                        Label(verifiedExport, systemImage: "checkmark.shield")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(DS.Palette.success)
                    }
                    ShareLink(item: backupURL) {
                        Label("导出备份文件", systemImage: "square.and.arrow.up")
                    }
                } else if let backupError {
                    AppErrorBannerCard(message: backupError, retryTitle: "重试") { backupAttempt += 1 }
                } else {
                    ProgressView("正在准备备份…")
                }
            } header: {
                Text("手动导出")
            } footer: {
                Text("包含设置、个人与全员排班、组别说明和收藏。请仅保存到获授权的位置。")
            }
            Section("换机前核对") {
                Button {
                    pickFolder = false
                    verifying = true
                    verifiedSummary = nil
                    showImporter = true
                } label: {
                    Label("试读已有备份", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(!store.canEdit)
                .accessibilityIdentifier("backup.verifyOnly")
                if let verifiedSummary {
                    Text(verifiedSummary).font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup("哪些资料要单独保管？") {
                    Text("排班备份不含网站密码和推送凭据。换机后请重新登录。")
                    if store.canEdit {
                        Text("工时任务结束后，在任务菜单保存加密归档。恢复码与归档分开保管，换机前先试读。")
                    }
                    Text("请单独核对作品与游戏存档。")
                }.font(.subheadline)
            }
            Section {
                Button {
                    verifying = false
                    pickFolder = true
                    showImporter = true
                } label: {
                    Label(store.settings.backupFolderBookmark == nil ? "选择自动备份的文件夹" : "换一个文件夹",
                          systemImage: "folder.badge.gearshape")
                }
                if store.settings.backupFolderBookmark != nil {
                    if let message = store.settings.autoBackupMessage {
                        Text(message).font(.footnote)
                    }
                    if let last = store.settings.lastAutoBackup {
                        LabeledContent("上次自动备份", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("现在备份一次") { store.autoBackupIfNeeded(force: true) }
                    Button("停止自动备份", role: .destructive) {
                        store.settings.backupFolderBookmark = nil
                        store.settings.backupFolderName = nil
                        store.settings.autoBackupMessage = nil
                    }
                }
            } header: {
                Text("自动备份")
            } footer: {
                Text("选择文件夹后，每天打开 App 或同步时会自动备份，保留最近 8 份。可选 iCloud 云盘以跨设备访问。")
            }
            Section {
                Button {
                    verifying = false
                    pickFolder = false
                    showImporter = true
                } label: {
                    Label("从备份文件恢复", systemImage: "square.and.arrow.down")
                }
                .disabled(!store.canEdit)
                ReadOnlyNotice()
            } header: {
                Text("恢复排班与设置")
            } footer: {
                Text("先核对日期与人数。完整写入并校验后才切换，失败时保留原排班。")
            }
            if let message {
                Section { Text(message) }
            }
        }
        .appList()
        .navigationTitle("备份与恢复")
        .task(id: "\(backupAttempt)/\(store.dataRevision)") {
            backupError = nil
            backupURL = nil
            verifiedExport = nil
            do {
                let file = try store.backupFileURL()
                let checked = try await Task.detached(priority: .utility) {
                    let archive = try BackupArchive(data: Data(contentsOf: file))
                    return (archive.schedule.count, archive.roster.count)
                }.value
                guard !Task.isCancelled else { return }
                verifiedExport = "已试读 · 个人排班 \(checked.0) 天 · 全员 \(checked.1) 人"
                backupURL = file
            } catch {
                guard !Task.isCancelled else { return }
                backupError = "备份未通过校验，请检查设备存储空间并重试。"
            }
        }
        // 一个页面只能有一个 fileImporter：选文件夹和选备份文件共用，看是哪个按钮打开的
        .fileImporter(isPresented: $showImporter, allowedContentTypes: pickFolder ? [.folder] : [.json, .data]) { result in
            if pickFolder {
                if case .success(let url) = result { store.setBackupFolder(url) }
                return
            }
            guard store.canEdit else {
                message = "请以管理员身份核对备份。"
                return
            }
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard meta.isRegularFile == true, let size = meta.fileSize, size <= 65 * 1024 * 1024 else {
                        message = "请选择已下载的备份文件，大小应在 65 MB 以内。"
                        return
                    }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    if data.starts(with: DutySealedFile.backup.header) {
                        lockedBackup = data
                    } else {
                        inspectBackup(data)
                    }
                } catch {
                    message = "读取文件失败：\(error.localizedDescription)"
                }
            case .failure(let error):
                message = "打开文件失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: Binding(get: { encryptedExport != nil }, set: { if !$0 { encryptedExport = nil } })) {
            if let encryptedExport, store.canEdit { DutySecureExport(kind: .backup, bytes: encryptedExport) }
        }
        .sheet(isPresented: Binding(get: { lockedBackup != nil }, set: { if !$0 { lockedBackup = nil } }), onDismiss: {
            if let data = openedBackup { openedBackup = nil; inspectBackup(data) }
        }) {
            if let lockedBackup, store.canEdit {
                DutySecureOpen(kind: .backup, bytes: lockedBackup) { openedBackup = $0 }
            }
        }
        .confirmationDialog("用这个备份替换现在的设置和排班吗？",
                            isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }),
                            titleVisibility: .visible) {
            Button("恢复", role: .destructive) {
                guard let data = confirmRestore else { return }
                guard restoreRevision == store.dataRevision, store.canEdit,
                      settingsBeforeRestore == store.settings, recordsBeforeRestore == store.records,
                      !store.recordsBlocked,
                      !store.isSyncing, !store.persistenceBlocked else {
                    confirmRestore = nil
                    message = "权限、存储状态或本机班表有变化。请先核对，再重新选取备份。"
                    return
                }
                do {
                    let days = try store.restore(from: data)
                    backupURL = nil
                    backupAttempt += 1
                    message = "已恢复 \(days) 天排班，正在重新同步。换机后请在「账号与同步」和「微信推送」核对登录状态。"
                } catch {
                    message = "未能恢复，请检查文件、可用空间和管理权限。原排班已保留。"
                }
                confirmRestore = nil
            }
        } message: {
            Text(restoreSummary)
        }
    }

    private func inspectBackup(_ data: Data) {
        guard store.canEdit else { message = "请以管理员身份核对备份。"; return }
        do {
            let archive = try BackupArchive(data: data)
            let dates = archive.schedule.keys.sorted()
            let range: String
            if let first = dates.first, let last = dates.last {
                range = "\(first) 至 \(last)"
            } else { range = "个人排班为空" }
            let summary = "\(range) · 个人排班 \(dates.count) 天 · 全员表 \(archive.roster.count) 人。"
            if verifying {
                verifiedSummary = "试读通过 · " + summary + "本机数据未改动。"
                message = nil
                return
            }
            restoreRevision = store.dataRevision
            settingsBeforeRestore = store.settings
            recordsBeforeRestore = store.records
            restoreSummary = summary + "将替换本机设置与排班。"
            confirmRestore = data
        } catch {
            message = "这份备份未通过校验，本机数据未改动。"
        }
    }
}
