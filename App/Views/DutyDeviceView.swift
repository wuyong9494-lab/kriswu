import SwiftUI
import UniformTypeIdentifiers
import UIKit

private struct DutyTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw DutySealedFile.Failure.invalid }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct DutySecureExport: View {
    let kind: DutySealedFile
    let bytes: Data
    @State private var document: DutyTransferDocument?
    @State private var code = ""
    @State private var copied = false
    @State private var saved = false
    @State private var writing = false
    @State private var error: String?
    @State private var reveal = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(kind == .backup ? "加密备份" : "加密清单", systemImage: "lock.doc.fill").font(.title3.bold())
                    Text("每份文件都有独立的恢复码。请先将恢复码单独保管，退出页面后无法再查看。").font(.callout)
                }
                if let error { Section { Text(error) } }
                if let document {
                    Section("1  保存恢复码") {
                        if reveal && scene == .active {
                            Text(code).font(.body.monospaced()).privacySensitive().fixedSize(horizontal: false, vertical: true)
                        }
                        Button(reveal ? "隐藏恢复码" : "显示恢复码") { reveal.toggle() }
                        Button {
                            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: code]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(90)])
                            copied = true
                        } label: { Label(copied ? "已复制到本机，90 秒后清除" : "复制恢复码", systemImage: "doc.on.doc") }
                        Toggle("已另行保存恢复码", isOn: $saved)
                    }
                    Section("2  选择文件夹") {
                        Button { writing = true } label: { Label("存入「文件」", systemImage: "folder.badge.plus") }
                            .disabled(!saved)
                        Text("可选个人 iCloud 云盘。请勿保存到公共文件夹。").font(.footnote).foregroundStyle(.secondary)
                    }
                    .fileExporter(isPresented: $writing, document: document, contentType: .data,
                                  defaultFilename: kind == .backup ? "值班备份.duty" : "本班清单.duty") { result in
                        switch result {
                        case .success: dismiss()
                        case .failure: error = "未能保存，请检查文件夹权限后重试。"
                        }
                    }
                } else if error == nil { ProgressView("正在加密与校验") }
            }
            .appList()
            .navigationTitle("安全导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .onChange(of: scene) { if $0 != .active { reveal = false } }
        .task {
            guard document == nil else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) { [kind, bytes] in
                    let protected = try kind.seal(bytes)
                    guard try kind.open(protected.bytes, code: protected.code) == bytes else { throw DutySealedFile.Failure.invalid }
                    return protected
                }.value
                guard !Task.isCancelled else { return }
                code = result.code
                document = DutyTransferDocument(bytes: result.bytes)
            } catch { self.error = "加密校验失败，请检查文件大小和存储空间。" }
        }
    }
}

struct DutySecureOpen: View {
    let kind: DutySealedFile
    let bytes: Data
    let receive: (Data) -> Void
    @State private var code = ""
    @State private var error = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("输入这份文件对应的恢复码") {
                    SecureField("恢复码", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if error { Text("恢复码不匹配或文件已损坏。本机数据未改动。").foregroundStyle(DS.Palette.danger) }
                    Button {
                        busy = true
                        Task {
                            let input = code
                            let data = await Task.detached(priority: .userInitiated) { [kind, bytes] in
                                try? kind.open(bytes, code: input)
                            }.value
                            busy = false
                            guard let data else { error = true; return }
                            code = ""
                            receive(data)
                            dismiss()
                        }
                    } label: { Label(busy ? "正在核验" : "解密并核对", systemImage: "lock.open") }
                        .disabled(busy || code.isEmpty)
                }
            }
            .appList()
            .navigationTitle(kind == .backup ? "试读加密备份" : "接收清单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
        }
    }
}

struct DutyDeviceView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @ObservedObject private var log = WorkLogStore.shared
    @State private var send: Data?
    @State private var locked: Data?
    @State private var importing = false
    @State private var remote: DutyDeviceTransfer.Snapshot?
    @State private var changes: [DutyDeviceTransfer.Change] = []
    @State private var selected = Set<String>()
    @State private var message: String?
    private var isLocked: Bool { store.settings.workLogLock && !log.unlocked }
    private var scope: String? { isLocked ? nil : DutyPlannerDrafts.scope(store) }

    var body: some View {
        Form {
            Section {
                DutySecondaryBanner(title: "两台设备，共用一份清单", subtitle: "手动交换今天和前 14 天的自建事项与完成状态。两端须使用同一排班账号和姓名。", icon: "ipad.and.iphone", color: DS.Palette.accent)
            }
            if scope != nil {
                Section {
                    Button {
                        do {
                            let snapshot = try store.transferSnapshot(now: Date())
                            guard !snapshot.items.isEmpty else { message = "近 15 天没有自建事项可发送。"; return }
                            send = try JSONEncoder().encode(snapshot)
                            message = nil
                        } catch { show(error) }
                    } label: { Label("发送本机清单", systemImage: "arrow.up.doc") }
                    Button { importing = true } label: { Label("接收另一台设备的清单", systemImage: "arrow.down.doc") }
                } footer: { Text("先在一台设备上保存加密文件，再在另一台设备上选取。只应用你勾选的变化，不删除本地事项。") }
                if let remote, remote.scope == scope {
                    Section("待核对 · \(remote.created.formatted(date: .numeric, time: .shortened))") {
                        ForEach(changes) { change in
                            Toggle(isOn: Binding(get: { selected.contains(change.id) }, set: { include in
                                if include { selected.insert(change.id) } else { selected.remove(change.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(change.incoming.text)
                                    Text("\(change.incoming.day.description) · \(change.previous.map { $0 ? "已完成" : "待办" } ?? "新增") → \(change.incoming.done ? "已完成" : "待办")")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("应用已选 \(selected.count) 项") {
                            do {
                                try store.receiveTasks(remote, reviewed: changes, selected: selected)
                                message = "已合并 \(selected.count) 项。"
                                clear()
                            } catch { show(error); clear() }
                        }.disabled(selected.isEmpty)
                        Button("放弃本次合并", role: .cancel) { clear() }
                    }
                }
            } else if isLocked && DutyPlannerDrafts.scope(store) != nil {
                Section {
                    Button { Task { _ = await log.unlock() } } label: {
                        Label("解锁本机记录后核对", systemImage: "lock")
                    }
                }
            } else {
                Section { Label("请在个人值班身份下关联排班姓名。演示和管理者模式不交换个人清单。", systemImage: "person.crop.circle.badge.exclamationmark") }
            }
            if let message { Section { Text(message) } }
            if store.canEdit && !account.isExternalRestricted {
                Section { NavigationLink { BackupView() } label: { Label("排班备份与恢复", systemImage: "externaldrive") } }
            }
        }
        .appList()
        .navigationTitle("跨设备清单")
        .privacySensitive()
        .onChange(of: scope) { _ in clear(); message = nil; send = nil; locked = nil }
        .sheet(isPresented: Binding(get: { send != nil }, set: { if !$0 { send = nil } })) {
            if let send { DutySecureExport(kind: .checklist, bytes: send) }
        }
        .sheet(isPresented: Binding(get: { locked != nil }, set: { if !$0 { locked = nil } })) {
            if let locked { DutySecureOpen(kind: .checklist, bytes: locked, receive: review) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            clear()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let meta = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard meta.isRegularFile == true, let size = meta.fileSize, size <= 8 * 1024 * 1024 else { throw DutySealedFile.Failure.size }
                let data = try Data(contentsOf: url)
                guard data.starts(with: DutySealedFile.checklist.header) else { throw DutySealedFile.Failure.invalid }
                locked = data
                message = nil
            } catch { message = "请选择已下载的加密清单文件，排班备份请到「备份与恢复」打开。" }
        }
    }

    private func review(_ data: Data) {
        do {
            let incoming = try JSONDecoder().decode(DutyDeviceTransfer.Snapshot.self, from: data)
            let now = Date()
            let diff = try DutyDeviceTransfer.preview(local: store.transferSnapshot(now: now), remote: incoming, now: now)
            changes = diff
            remote = diff.isEmpty ? nil : incoming
            message = diff.isEmpty ? "没有需要合并的变化。" : nil
        } catch { show(error) }
    }

    private func clear() { remote = nil; changes = []; selected = [] }
    private func show(_ error: Error) {
        switch error {
        case DutyDeviceTransfer.Problem.account: message = "请核对两端的值班账号、姓名和本机存储状态。"
        case DutyDeviceTransfer.Problem.outdated: message = "清单已超出同步日期范围，请重新发送。"
        case DutyDeviceTransfer.Problem.changed: message = "本机清单已变化，请重新接收并核对。"
        case DutyDeviceTransfer.Problem.ambiguous: message = "存在同名或仅空格不同的事项，请先区分名称。"
        default: message = "无法核对清单，本机内容未变。"
        }
    }
}
