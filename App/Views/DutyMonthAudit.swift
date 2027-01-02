import SwiftUI
import CryptoKit

/// Separate immutable files, outside the roster database and device backups.
/// The hashed scope is derived from the currently authorised roster identity.
private enum DutyVersionFiles {
    struct History: Sendable {
        var list = [DutyMonthVersion]()
        var unreadable = 0
    }

    private static func folder(_ month: DayKey, _ scope: String, create: Bool) throws -> URL {
        let fm = FileManager.default
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                              appropriateFor: nil, create: create)
        var path = base.appendingPathComponent("DutyMonthReview", isDirectory: true)
            .appendingPathComponent(scope, isDirectory: true)
            .appendingPathComponent(month.description, isDirectory: true)
        if create {
            try fm.createDirectory(at: path, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete])
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try path.setResourceValues(attributes)
        }
        return path
    }

    static func save(_ item: DutyMonthVersion, scope: String) throws {
        let path = try folder(item.month, scope, create: true).appendingPathComponent(item.id.uuidString + ".plist")
        let data = try PropertyListEncoder().encode(item)
        try data.write(to: path, options: [.withoutOverwriting, .completeFileProtection])
        guard try Data(contentsOf: path) == data else { throw CocoaError(.fileWriteUnknown) }
    }

    static func read(_ month: DayKey, scope: String) throws -> History {
        var history = History()
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: folder(month, scope, create: false), includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile { return history }
        for file in files where file.pathExtension == "plist" {
            try Task.checkCancellation()
            guard let data = try? Data(contentsOf: file),
                  let copy = try? PropertyListDecoder().decode(DutyMonthVersion.self, from: data),
                  copy.month == month, copy.id.uuidString == file.deletingPathExtension().lastPathComponent else {
                history.unreadable += 1
                continue
            }
            history.list.append(copy)
        }
        history.list.sort { $0.created > $1.created }
        return history
    }
}

struct DutyMonthAudit: View {
    let current: DutyMonthVersion
    let revision: Int
    let login: UUID
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase
    @State private var history = DutyVersionFiles.History()
    @State private var baseline: UUID?
    @State private var target: UUID?
    @State private var comparing = [DutyMonthVersion.Change]()
    @State private var query = ""
    @State private var busy = false
    @State private var failed = false
    @State private var confirm = false
    @State private var retry = 0
    @State private var loadedScope: String?

    private var scope: String? {
        guard !AppStore.isDemo, !account.isExternalRestricted, store.canEdit,
              store.dutyAdminLoginID == login, store.dataRevision == revision else { return nil }
        let keys = [store.settings.sourceURL, store.settings.sourceUsername, store.myRosterName ?? ""]
        let material = keys.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var active: DutyMonthVersion { history.list.first { $0.id == target } ?? current }
    private var previous: DutyMonthVersion? { history.list.first { $0.id == baseline } }
    private var title: String { DutyReportPeriod.month.title(current.month) }
    private var filtered: [DutyMonthVersion.Change] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return comparing.filter { row in
            return term.isEmpty || PinyinMatcher.matches(name: row.name, query: term) ||
                row.day.description.contains(term) || row.factors.contains { $0.contains(term) }
        }
    }

    var body: some View {
        let key = scope
        Group {
            if let key {
                List {
                    summary(key)
                    if loadedScope == key, !history.list.isEmpty { comparison }
                }
                .appList()
                .searchable(text: $query, prompt: "姓名、日期或变动项")
                .confirmationDialog("保存\(title)月结版本？", isPresented: $confirm, titleVisibility: .visible) {
                    Button("确认保存到本机") { save(key) }
                } message: {
                    Text("仅保存本机获准查看的班表、人员分类和工作量依据，不会覆盖历史版本或更改原始数据。")
                }
            } else {
                AppEmptyStateCard(icon: "lock", title: "身份或班表已变化", message: "请返回统计，使用管理员账号重新进入。")
            }
        }
        .navigationTitle("同月版本核对")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        .task(id: (key ?? "") + String(retry)) { await reload(key) }
        .onChange(of: baseline) { _ in compare() }
        .onChange(of: target) { _ in compare() }
    }

    @ViewBuilder private func summary(_ key: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.title2.bold())
                Text(current.coverage + "  ·  \(current.people.count) 人").font(.headline.monospacedDigit())
                ProgressView(value: Double(current.published.count), total: Double(max(1, current.expected.count)))
                    .tint(DS.Palette.accent)
                Text("规则 " + current.ruleIDs).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                let gaps = current.expected.filter { !current.published.contains($0) }
                if !gaps.isEmpty {
                    Text("未发布 " + gaps.map { String($0.day) + " 日" }.joined(separator: "、"))
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
            }.padding(.vertical, 8)
            if busy { ProgressView("正在读取本机版本") }
            if failed {
                Button("本机版本读写失败，轻点重试") { retry += 1 }
            } else if loadedScope == key {
                let saved = history.list.first.map { current.matches($0) } == true ||
                    history.list.contains { $0.id == current.id }
                Button { confirm = true } label: {
                    Label(saved ? "已保存当前版本" : "保存当前月结版本", systemImage: saved ? "checkmark.circle" : "square.and.arrow.down")
                        .frame(minHeight: 44)
                }.disabled(saved || busy).accessibilityIdentifier("duty.month.save")
                if history.unreadable > 0 { Text("另有 \(history.unreadable) 份版本暂时无法读取，原件已保留。") }
            }
        } footer: {
            Text("只统计当时已发布且纳入的日期。版本保存在本机，按账号分开。保存后可在补录时回查差异。")
        }
    }

    @ViewBuilder private var comparison: some View {
        Section("比较范围") {
            Picker("对照", selection: $baseline) {
                ForEach(history.list) { item in
                    Text(item.created.formatted(date: .abbreviated, time: .standard)).tag(Optional(item.id))
                }
            }
            Picker("比较", selection: $target) {
                Text("当前班表").tag(UUID?.none)
                ForEach(history.list) { item in
                    Text(item.created.formatted(date: .abbreviated, time: .standard)).tag(Optional(item.id))
                }
            }
            if let previous {
                VStack(alignment: .leading, spacing: 6) {
                    Text("工作量合计  \(previous.work) → \(active.work) 人天").font(.headline.monospacedDigit())
                    Text(previous.coverage + "  →  " + active.coverage)
                    Text("规则 " + previous.ruleIDs + "  →  " + active.ruleIDs)
                }.font(.footnote).padding(.vertical, 6)
            }
        }
        let rows = filtered
        Section {
            if rows.isEmpty {
                Text(comparing.isEmpty ? "这两个版本没有逐日差异。" : "当前筛选没有匹配项。").foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 7) {
                    Text(row.day.description + "   " + row.name).font(.headline.monospacedDigit())
                    Text(row.factors.joined(separator: " · ") + "   工作量 " + String(format: "%+d 天", row.delta))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                    Text("原  " + row.before).foregroundStyle(.secondary)
                    Text("现  " + row.after)
                    if let reason = row.explanation { Text(reason).foregroundStyle(.secondary) }
                }.font(.footnote).padding(.vertical, 7)
            }
        } header: {
            Text("逐日变化 · \(rows.count) 项")
        } footer: {
            Text("只列两次记录中能核实的差异。多个输入同时变化时，不能据此单独归因。")
        }
    }

    private func compare() {
        comparing = previous.flatMap { active.differences(from: $0) } ?? []
    }

    private func reload(_ key: String?) async {
        history = .init()
        baseline = nil
        target = nil
        comparing = []
        query = ""
        failed = false
        loadedScope = nil
        guard let key else { return }
        busy = true
        let month = current.month
        do {
            let data = try await Task.detached { try DutyVersionFiles.read(month, scope: key) }.value
            guard !Task.isCancelled, scope == key else { return }
            history = data
            baseline = data.list.first?.id
            loadedScope = key
            compare()
        } catch {
            guard !Task.isCancelled, scope == key else { return }
            failed = true
        }
        busy = false
    }

    private func save(_ key: String) {
        guard key == scope, loadedScope == key, !busy else { return }
        do {
            try DutyVersionFiles.save(current, scope: key)
            history.list.insert(current, at: 0)
            if baseline == nil { baseline = current.id }
            compare()
        } catch { failed = true }
    }
}
