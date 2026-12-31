import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 首页的「工作留痕」：拍照、录音、记一笔，一点就开始
struct WorkLogCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = WorkLogStore.shared
    let day: DayKey
    @State private var camera = false
    @State private var recording = false
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            NavigationLink { WorkLogView() } label: {
                HStack {
                    Text("工作留痕").font(DS.Font.overline).kerning(0.6).foregroundStyle(DS.Palette.textSecondary)
                    Spacer()
                    let n = log.count(on: day)
                    Text(n == 0 ? "今天还没有记录" : "今天 \(n) 条").font(DS.Font.caption).foregroundStyle(DS.Palette.textSecondary)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.textMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.workLog.open")
            HStack(spacing: DS.Space.s) {
                action("拍照", "camera") { camera = true }
                action("录音", "mic") { recording = true }
                action("记一笔", "square.and.pencil") { writing = true }
            }
            // 交接班：把今天的清单、留痕整理成一段话，复制给接班的人
            Button {
                UIPasteboard.general.string = log.handoverSummary(for: day, store: store)
                Haptics.success()
                ToastCenter.shared.show("交接小结已复制，粘贴后补充几句就能发", style: .success)
            } label: {
                Label("生成交接小结", systemImage: "arrow.left.arrow.right.square")
                    .font(DS.Font.caption)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .card()
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { image in
                if WorkLogStore.shared.addPhoto(image) != nil {
                    ToastCenter.shared.show("照片已存进工作留痕", style: .success)
                } else {
                    ToastCenter.shared.show("照片未保存，请检查设备存储后重试", style: .error)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $recording) { RecorderSheet() }
        .sheet(isPresented: $writing) { NoteSheet() }
    }

    private func action(_ title: String, _ icon: String, run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            run()
        } label: {
            VStack(spacing: DS.Space.xxs + 2) {
                IconBadge(icon: icon, color: DS.Palette.textPrimary, size: 44, restrained: true)
                Text(title).font(DS.Font.caption).foregroundStyle(DS.Palette.textPrimary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableStyle())
    }
}

/// 全部记录：按天分组，可以拍照、从相册选、录音、记文字、导入通话录音
struct WorkLogView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = WorkLogStore.shared
    @State private var query = ""
    @State private var camera = false
    @State private var recording = false
    @State private var writing = false
    @State private var importing = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showGuide = false
    @State private var filter: WorkLogEntry.Kind?
    @State private var unfinishedOnly = false
    @State private var pendingDelete: [WorkLogEntry] = []
    @State private var sharing: ShareBundle?

    var body: some View {
        if store.settings.workLogLock && !log.unlocked {
            AppEmptyStateCard(icon: "lock", title: "工作留痕已上锁", message: "",
                              actionTitle: "解锁工作留痕") {
                Task { await log.unlock() }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appBackground()
            .navigationTitle("工作留痕")
            .navigationBarTitleDisplayMode(.inline)
            .task { _ = await log.unlock() }
        } else if let error = log.storageError {
            AppErrorBannerCard(message: "工作留痕暂时无法读取。\(error)", retryTitle: "重试读取") {
                log.reloadIfNeeded()
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appBackground()
            .navigationTitle("工作留痕")
        } else {
            content
        }
    }

    /// 一天的记录：这天的清单做了哪些，加上留痕；左滑删除先确认；标题右边一次分享这天的全部照片、录音和一份文字汇总（交材料用）
    private func daySection(_ day: DayKey, entries: [WorkLogEntry], tasks: TaskDayRecord?) -> some View {
        let title = day.dateText + ((entries.compactMap(\.shift).first ?? tasks?.shift).map { " · \($0)" } ?? "")
        return Section {
            if let tasks { TaskRecordRow(record: tasks) }
            ForEach(entries) { entry in
                NavigationLink { WorkLogDetailView(entry: entry) } label: { WorkLogRow(entry: entry) }
            }
            .onDelete { offsets in
                // 左滑删除也先确认（照片、录音删了就没了）
                pendingDelete = offsets.map { entries[$0] }
            }
        } header: {
            HStack(spacing: DS.Space.m) {
                Text(title)
                Spacer()
                if !AppAccountManager.shared.isExternalRestricted {
                    Button {
                        Haptics.tap()
                        let summary = log.handoverSummary(for: day, store: store)
                        let prompt = """
                        请根据以下本机值班留痕草稿，帮我整理成结构清晰的交接班摘要（保留时间节点、待跟进事项与风险提示，不要编造未提及的数据）：

                        \(summary)
                        """
                        WuMindStore.shared.handoffDutyDraftToWuMind(DutyHandoffView.redactedForShare(prompt))
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("交给 Yong 整理这天的留痕")
                    .accessibilityIdentifier("worklog.handoff.wumind")
                }
                // 点了才写文字汇总；照片、录音按原来的文件类型分享（微信、文件 App 都认得）
                Button {
                    sharing = ShareBundle(urls: exportItems(day: day, entries: entries, tasks: tasks))
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享当前记录及当天的清单")
                .accessibilityHint("会包含所选范围内的原始照片、录音和文件")
            }
        }
    }

    /// 这天的文件 + 一份文字汇总
    private func exportItems(day: DayKey, entries: [WorkLogEntry], tasks: TaskDayRecord?) -> [URL] {
        let sorted = entries.sorted { $0.date < $1.date }
        var lines = ["\(day.dateText) 工作留痕"]
        if let tasks { lines += [tasks.progress] + tasks.lines }
        for e in sorted {
            var line = e.date.formatted(date: .omitted, time: .shortened) + " " + e.kind.title
            if let shift = e.shift { line += "（\(shift)）" }
            if let file = e.file { line += " [\(file)]" }
            let text = [e.note, e.transcript ?? ""].filter { !$0.isEmpty }.joined(separator: "\n  ")
            if !text.isEmpty { line += "\n  " + text }
            lines.append(line)
        }
        var items: [URL] = []
        let summary = FileManager.default.temporaryDirectory.appendingPathComponent("\(day) 工作留痕.txt")
        let exportText = DutyHandoffView.redactedForShare(lines.joined(separator: "\n"))
        if (try? exportText.data(using: .utf8)?.write(to: summary, options: .atomic)) != nil {
            items.append(summary)
        }
        for e in sorted {
            if let url = log.url(for: e) { items.append(url) }
        }
        return items
    }

    private var content: some View {
        let matched = WuMindSearchIndexCoordinator.shared.searchWorkLogs(query: query, entries: log.entries)
        let shown = matched.filter { filter == nil || $0.kind == filter }
        let groups = Dictionary(grouping: shown) { DayKey(date: $0.date, calendar: .app) }
        // 勾过清单的日子：没有留痕也列出来（按类型筛选时不列；搜索时清单事项也能搜到）
        let history = store.records.taskHistory
        let taskDays: [DayKey] = filter != nil ? [] : history.compactMap { key, record -> DayKey? in
            query.isEmpty || record.matches(query) ? DayKey(string: key) : nil
        }
        let allDays = Set(groups.keys).union(taskDays)
        let days = allDays.filter { day in
            !unfinishedOnly || history[day.description]?.todo.isEmpty == false
        }.sorted(by: >)
        return List {
            if !history.isEmpty || unfinishedOnly {
                Section {
                    Toggle("仅看存档中有未完事项的日期", isOn: $unfinishedOnly)
                }
            }
            if filter != nil || !query.isEmpty || unfinishedOnly {
                Section {
                    let count = days.reduce(0) { $0 + (groups[$1]?.count ?? 0) }
                    LabeledContent(filter?.title ?? "全部类型", value: "\(count) 条留痕 · \(days.count) 天")
                    Button("清除搜索与筛选") { unfinishedOnly = false; filter = nil; query = "" }
                }
            }
            Section {
                DisclosureGroup(isExpanded: $showGuide) {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("iPhone 不允许别的 App 录通话。用系统自带的通话录音（iOS 18.1 起）：")
                        Text("1. 打电话时点屏幕左上角的录音按钮，对方会听到提示。")
                        Text("2. 挂断后录音自动存进「备忘录」。")
                        Text("3. 在备忘录里打开那条录音，点 ⋯ › 分享 › 选「值班提醒」；或者「存储到文件」后在这里点右上角 ＋ › 导入通话录音。")
                        Text("导入后会记上日期和当天的班次。")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, DS.Space.xxs)
                } label: {
                    Label("通话录音怎么存进来", systemImage: "phone.badge.waveform")
                }
            }
            if days.isEmpty {
                Section {
                    if !query.isEmpty || unfinishedOnly {
                        AppEmptyStateCard(icon: "magnifyingglass", title: "没有匹配的记录", message: "试试其他关键词或筛选条件。")
                    } else if let filter {
                        AppEmptyStateCard(icon: filter.symbol, title: "还没有\(filter.title)记录", message: "")
                    } else {
                        AppEmptyStateCard(icon: "tray", title: "还没有记录", message: "拍照、录音、记一笔，都会按日期和当天的班次存好。",
                                          actionTitle: "记一笔") { writing = true }
                    }
                }
            }
            ForEach(days, id: \.self) { day in
                daySection(day, entries: groups[day] ?? [], tasks: history[day.description])
            }
            Section {
                Toggle("录音自动转成文字", isOn: $store.settings.workLogAutoTranscribe)
                Toggle("只在手机上识别（不联网）", isOn: $store.settings.speechOnDeviceOnly)
                Toggle("打开工作留痕要面容 ID", isOn: Binding(
                    get: { store.settings.workLogLock },
                    set: { log.setLocked($0) }
                ))
                    // 演示时设置不保存，开关锁会把真实文件挪走：演示里不能改
                    .disabled(AppStore.isDemo)
            } header: {
                Text("设置")
            } footer: {
                Text(store.settings.workLogLock
                     ? "已上锁：文件挪到了 App 内部，「文件」App 里看不到，只能在这里看。所有文件都加密存储，手机锁屏时无法读取。"
                     : "文件只存在手机上并加密存储：「文件」App › 我的 iPhone › 值班提醒 › 工作留痕 也能看到，可以整个文件夹拷走备份。打开面容 ID 锁后会挪到 App 内部。")
            }
        }
        .confirmationDialog("删除这 \(pendingDelete.count) 条记录？照片、录音会一起删掉，不能恢复。",
                            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                pendingDelete.forEach(log.delete)
                pendingDelete = []
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, prompt: "搜说明、录音文字、班次、清单")
        .sheet(item: $sharing) { ActivityView(items: $0.urls) }
        .appList()
        .navigationTitle("工作留痕")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                NavigationLink {
                    IncidentKnowledgeView()
                } label: {
                    Label("故障知识库", systemImage: "wrench.and.screwdriver")
                }
                .accessibilityIdentifier("worklog.incidents")
                Menu {
                    Picker("记录类型", selection: $filter) {
                        Text("全部").tag(WorkLogEntry.Kind?.none)
                        ForEach([WorkLogEntry.Kind.photo, .audio, .call, .note, .file], id: \.self) { kind in
                            Label(kind.title, systemImage: kind.symbol).tag(Optional(kind))
                        }
                    }
                } label: {
                    Label("筛选记录", systemImage: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityIdentifier("worklog.filter")
                Menu {
                    Button { camera = true } label: { Label("拍照", systemImage: "camera") }
                    PhotosPicker(selection: $photoItems, matching: .images) { Label("从相册选", systemImage: "photo.on.rectangle") }
                    Button { recording = true } label: { Label("新建录音", systemImage: "mic") }
                        .accessibilityIdentifier("worklog.add.recording")
                    Button { writing = true } label: { Label("记一笔", systemImage: "square.and.pencil") }
                        .accessibilityIdentifier("worklog.add.note")
                    Button { importing = true } label: { Label("导入通话录音 / 文件", systemImage: "square.and.arrow.down") }
                } label: {
                    Label("添加记录", systemImage: "plus")
                }
                .accessibilityIdentifier("worklog.add")
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { image in
                let saved = log.addPhoto(image) != nil
                ToastCenter.shared.show(saved ? "照片已保存" : "照片未保存，请检查设备存储后重试", style: saved ? .success : .error)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $recording) { RecorderSheet() }
        .sheet(isPresented: $writing) { NoteSheet() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .image, .pdf, .item],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let n = urls.compactMap { log.importFile($0) }.count
            ToastCenter.shared.show(n > 0 ? "导入了 \(n) 个文件" : "没能导入", style: n > 0 ? .success : .error)
        }
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                var n = 0
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                       log.addPhoto(image) != nil { n += 1 }
                }
                photoItems = []
                if n == items.count {
                    ToastCenter.shared.show("已保存 \(n) 张照片", style: .success)
                } else {
                    ToastCenter.shared.show("已保存 \(n) 张，另有 \(items.count - n) 张未能保存", style: n == 0 ? .error : .warning)
                }
            }
        }
    }
}

/// 留痕里这天的清单：做了几件，点开看哪些做了、哪些没做
private struct TaskRecordRow: View {
    let record: TaskDayRecord

    var body: some View {
        DisclosureGroup {
            ForEach(Array(record.done.enumerated()), id: \.offset) { _, item in
                Label(item, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            }
            ForEach(Array(record.todo.enumerated()), id: \.offset) { _, item in
                Label(item, systemImage: "circle")
            }
        } label: {
            Label(record.progress, systemImage: record.isComplete ? "checkmark.seal.fill" : "checklist")
                .foregroundStyle(record.isComplete ? Color.green : Color.primary)
        }
        .font(DS.Font.body)
    }
}

extension TaskDayRecord {
    func matches(_ query: String) -> Bool {
        (done + todo + [shift ?? ""]).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// 列表里的小图：在后台按 44 点解码，解一次缓存起来（不整张解码相机原图）
enum WorkLogThumbnails {
    /// NSCache 自己是线程安全的（后台解码、界面读取同时用）
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url.path as NSString) }

    static func load(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        let scale = await MainActor.run { UIScreen.main.scale }
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            let side = 44 * scale
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: side * 2,
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let image { cache.setObject(image, forKey: url.path as NSString) }
        return image
    }
}

struct WorkLogRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let entry: WorkLogEntry
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if entry.kind == .photo, let image = thumbnail ?? WorkLogStore.shared.url(for: entry).flatMap(WorkLogThumbnails.cached) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                IconBadge(icon: entry.kind.symbol, size: 44)
                    .task(id: entry.id) {
                        guard entry.kind == .photo, let url = WorkLogStore.shared.url(for: entry) else { return }
                        thumbnail = await WorkLogThumbnails.load(url)
                    }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.note.isEmpty ? (entry.transcript ?? entry.kind.title) : entry.note)
                    .font(.subheadline)
                    .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                let meta = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: DS.Space.xs))
                meta {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                    Text(entry.kind.title)
                    if let d = entry.duration { Text(Self.time(d)) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    static func time(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// 一条记录：看照片、听录音、改说明、分享、删除
struct WorkLogDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = WorkLogStore.shared
    @StateObject private var player = AudioPlayerModel()
    @State var entry: WorkLogEntry
    @State private var confirmDelete = false
    @State private var transcribeError: String?
    @EnvironmentObject private var department: SatOpsAccount
    @State private var promotingToWeekly = false
    @State private var showingDepartment = false
    @State private var showingIncidentSheet = false
    /// 识别出的文字，可以手动改（关掉页面时保存）
    @State private var transcriptDraft: String?
    private enum Editing: Hashable { case transcript, note }
    @FocusState private var editing: Editing?

    private func promote(to workspace: WeeklyPlannerWorkspace) {
        guard !promotingToWeekly else { return }
        promotingToWeekly = true
        var current = entry
        if let transcriptDraft { current.transcript = transcriptDraft }
        Task {
            defer { promotingToWeekly = false }
            guard department.approvedWorkspace === workspace else {
                showingDepartment = true
                return
            }
            _ = await workspace.createWeeklyWorkFromWorkLog(current)
        }
    }

    var body: some View {
        let url = WorkLogStore.shared.url(for: entry)
        List {
            if entry.kind == .photo {
                Section {
                    if let url, FileManager.default.isReadableFile(atPath: url.path) {
                        WuMindAsyncThumbnailView(
                            source: .file(url: url),
                            maxPixelSize: 1600,
                            contentMode: .fit
                        ) {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 140)
                        }
                        .accessibilityLabel("记录照片")
                        .listRowInsets(EdgeInsets())
                    } else {
                        AppErrorBannerCard(message: "照片文件暂时无法读取。")
                    }
                }
            }
            if entry.isAudio && (url.map { FileManager.default.isReadableFile(atPath: $0.path) } ?? false) {
                Section {
                    HStack(spacing: DS.Space.m) {
                        Button { player.toggle() } label: {
                            Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(player.isPlaying ? "暂停录音" : "播放录音")
                        VStack(alignment: .leading, spacing: 4) {
                            Slider(value: Binding(get: { player.progress }, set: { player.seek($0) }),
                                   in: 0...max(player.duration, 0.1))
                                .accessibilityLabel("播放进度")
                            HStack {
                                Text(WorkLogRow.time(player.progress))
                                Spacer()
                                Text(WorkLogRow.time(player.duration))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, DS.Space.xxs)
                }
            } else if entry.isAudio {
                Section { AppErrorBannerCard(message: "录音文件暂时无法读取。") }
            }
            if entry.isAudio {
                let current = log.entries.first { $0.id == entry.id } ?? entry
                Section {
                    if log.transcribing.contains(entry.id) {
                        HStack(spacing: DS.Space.s) { ProgressView(); Text("正在转文字…").foregroundStyle(.secondary) }
                    } else if current.transcript != nil {
                        // 识别错的字直接改
                        TextField("识别出的文字", text: Binding(get: { transcriptDraft ?? current.transcript ?? "" },
                                                          set: { transcriptDraft = $0 }), axis: .vertical)
                            .lineLimit(3...20)
                            .focused($editing, equals: .transcript)
                        Button {
                            UIPasteboard.general.string = transcriptDraft ?? current.transcript
                            ToastCenter.shared.show("已复制", style: .success)
                        } label: {
                            Label("复制文字", systemImage: "doc.on.doc")
                        }
                        recognizeButtons(current)
                    } else {
                        recognizeButtons(current)
                    }
                    if let transcribeError {
                        Text(transcribeError).font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                } header: {
                    Text("录音文字")
                } footer: {
                    Text("默认只在手机上识别，录音不出手机，但准确度一般。「联网识别」用苹果的服务器识别，准很多，但这条录音会发给苹果。识别时会参考同事名字、组别、星名等常用词；错字可以直接改。")
                }
            }
            Section {
                TextField(entry.kind == .note ? "内容" : "说明（可选）", text: $entry.note, axis: .vertical)
                    .lineLimit(3...12)
                    .focused($editing, equals: .note)
                    .accessibilityIdentifier("worklog.detail.note")
            } header: {
                Text(entry.kind == .note ? "内容" : "说明")
            }
            Section {
                LabeledContent("时间", value: entry.date.formatted(date: .abbreviated, time: .shortened))
                if let shift = entry.shift { LabeledContent("当天班次", value: shift) }
                if let url {
                    ShareLink(item: url) { Label("分享 / 存到别处", systemImage: "square.and.arrow.up") }
                } else {
                    ShareLink(item: entry.note) { Label("分享文字", systemImage: "square.and.arrow.up") }
                }
                Menu {
                    if let workspace = department.approvedWorkspace {
                        Button("部门周工作台") { promote(to: workspace) }
                    } else {
                        Button(department.workspace == nil ? "登录部门周工作台" : "查看部门审批状态") { showingDepartment = true }
                    }
                } label: {
                    HStack {
                        Label(promotingToWeekly ? "正在转为本周周报…" : "转为本周周报", systemImage: "rectangle.3.group.bubble")
                        Spacer()
                        if promotingToWeekly { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(promotingToWeekly)
                Button {
                    showingIncidentSheet = true
                } label: {
                    Label("沉淀到故障知识库", systemImage: "wrench.and.screwdriver")
                }
                .accessibilityIdentifier("worklog.detail.promoteIncident")
                Button("删除这条", role: .destructive) { confirmDelete = true }
            }
        }
        .appList()
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $showingDepartment) { DepartmentPlannerView() }
        .navigationTitle(entry.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if let field = editing {
                    if field == .transcript { Button("下一项") { editing = .note } }
                    Spacer()
                    Button("收起键盘") { editing = nil }
                        .accessibilityIdentifier("worklog.detail.dismissKeyboard")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                AppSaveToolbarButton(isDisabled: log.entries.first { $0.id == entry.id }?.note == entry.note && transcriptDraft == nil,
                                     accessibilityID: "worklog.detail.save") {
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $showingIncidentSheet) {
            let combined = [entry.note, transcriptDraft ?? entry.transcript ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let parsed = IncidentKnowledgeMatcher.parseQuickDraft(from: combined)
            let photo = (entry.kind == .photo) ? url.flatMap { UIImage(contentsOfFile: $0.path) } : nil
            IncidentEditorSheet(
                initialDraft: DutyIncident(
                    satellite: parsed.satellite,
                    station: parsed.station,
                    category: parsed.category,
                    symptom: parsed.symptom.isEmpty ? combined : parsed.symptom,
                    resolution: parsed.resolution
                ),
                initialImage: photo
            )
        }
        .onAppear { if let url, entry.isAudio { player.load(url) } }
        .onDisappear {
            player.stop()
            WorkLogStore.shared.updateNote(entry.id, entry.note)
            if let transcriptDraft { WorkLogStore.shared.updateTranscript(entry.id, transcriptDraft) }
        }
        .confirmationDialog("删除后找不回来", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                WorkLogStore.shared.delete(entry)
                dismiss()
            }
        }
    }
}

extension WorkLogDetailView {
    @ViewBuilder
    func recognizeButtons(_ current: WorkLogEntry) -> some View {
        Button {
            transcriptDraft = nil
            Task { transcribeError = await WorkLogStore.shared.transcribe(current) }
        } label: {
            Label(current.transcript == nil ? "转成文字" : "重新识别",
                  systemImage: current.transcript == nil ? "text.bubble" : "arrow.clockwise")
        }
        if AppStore.shared.settings.speechOnDeviceOnly {
            Button {
                transcriptDraft = nil
                Task { transcribeError = await WorkLogStore.shared.transcribe(current, online: true) }
            } label: {
                Label("联网识别（更准，录音发给苹果）", systemImage: "icloud.and.arrow.up")
            }
        }
    }
}

/// 录音：大按钮开始 / 停止，停下来就存好
struct RecorderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = VoiceRecorder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = ""
    @State private var pending: (url: URL, duration: TimeInterval)?
    @State private var failure: String?
    @State private var starting = false
    @State private var discard = false

    private func save(_ clip: (url: URL, duration: TimeInterval), interrupted: Bool = false) {
        guard WorkLogStore.shared.addRecording(from: clip.url, duration: clip.duration, note: note) != nil else {
            pending = clip
            failure = "保存失败，录音还在。请解锁设备并检查可用空间，再点重新保存。"
            return
        }
        failure = nil
        pending = nil
        ToastCenter.shared.show(interrupted ? "录音被打断，已保存前面的部分" : "录音已保存", style: .success)
        if !interrupted { dismiss() }
    }

    private func start() async {
        guard !starting, pending == nil, !recorder.isRecording else { return }
        failure = nil
        starting = true
        defer { starting = false }
        await recorder.start()
    }

    /// 从控制中心、操作按钮打开时直接开始录
    var autoStart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Space.l) {
                    Label(pending != nil ? "录音待保存" : recorder.isRecording ? "正在录音" : starting ? "准备录音…" : "准备就绪",
                          systemImage: recorder.isRecording ? "waveform" : "mic")
                        .font(.headline)
                    Text(WorkLogRow.time(recorder.elapsed))
                        .font(.largeTitle.weight(.semibold).monospacedDigit())
                    // 跟着音量跳的波形
                    HStack(spacing: 4) {
                        ForEach(0..<24, id: \.self) { i in
                            Capsule()
                                .fill(DS.Palette.accent.opacity(recorder.isRecording ? 0.9 : 0.25))
                                .frame(width: 5, height: 8 + CGFloat(recorder.level) * 60 * CGFloat(abs(sin(Double(i) * 0.7 + recorder.elapsed * 6))))
                        }
                    }
                    .accessibilityHidden(true)
                    .frame(height: 70)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: recorder.level)
                    TextField("说明（可选）", text: $note)
                        .textFieldStyle(.roundedBorder).submitLabel(.done)
                    if let error = recorder.error {
                        AppErrorBannerCard(message: error)
                    }
                    if let failure { AppErrorBannerCard(message: failure) }
                }
                .padding(DS.Space.m)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                AppPrimaryCTA(title: pending != nil ? "重新保存" : (recorder.isRecording ? "停止并保存" : "开始录音"),
                              icon: pending != nil ? "arrow.clockwise" : (recorder.isRecording ? "stop.fill" : "mic.fill")) {
                    if let pending {
                        save(pending)
                    } else if recorder.isRecording {
                        if let recording = recorder.stop() { save(recording) }
                        else { failure = "录音过短，请重新录制至少半秒。" }
                    } else {
                        Task { await start() }
                    }
                }
                .disabled(starting)
                .accessibilityIdentifier("worklog.recording.primary")
                .padding(DS.Space.m)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .scrollDismissesKeyboard(.interactively)
            .appBackground()
            .navigationTitle("录音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if pending != nil || recorder.isRecording { discard = true }
                        else { dismiss() }
                    }
                    .disabled(starting)
                    .confirmationDialog("放弃这段录音？", isPresented: $discard, titleVisibility: .visible) {
                        Button("放弃录音", role: .destructive) {
                            recorder.cancel()
                            if let pending { try? FileManager.default.removeItem(at: pending.url) }
                            pending = nil
                            dismiss()
                        }
                        Button("取消", role: .cancel) {}
                    }
                }
            }
        }
        .interactiveDismissDisabled(recorder.isRecording || pending != nil || starting)
        .presentationDetents([.medium, .large])
        // 录着的时候页面被关掉（锁屏上锁、又按了一次快捷录音）：把录到的存下来，不丢
        .onDisappear {
            recorder.cancelPendingStart()
            recorder.onInterrupted = nil
            if recorder.isRecording, let r = recorder.stop() {
                if WorkLogStore.shared.addRecording(from: r.url, duration: r.duration, note: note) != nil {
                    ToastCenter.shared.show("录音已保存", style: .success)
                }
            }
        }
        .task {
            recorder.onInterrupted = { url, duration in
                save((url, duration), interrupted: true)
            }
            if autoStart { await start() }
        }
    }
}

/// 记一笔文字
struct NoteSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var dictation = WuMindDictationController()
    @State private var dictationPrefix = ""
    @State private var text = ""
    @State private var discard = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("输入工作记录", text: $text, axis: .vertical)
                    .lineLimit(5...20)
                    .focused($focused)
                    .accessibilityIdentifier("worklog.note.text")
                Section {
                    Button {
                        Haptics.tap()
                        if dictation.isListening {
                            dictation.stop()
                        } else {
                            dictationPrefix = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            dictation.start(vocabulary: store.speechVocabulary, onDeviceOnly: store.settings.speechOnDeviceOnly) { spoken in
                                text = dictationPrefix.isEmpty ? spoken : "\(dictationPrefix)\n\(spoken)"
                            }
                        }
                    } label: {
                        Label(dictation.isListening ? "停止语音听写" : "语音口述输入（自动匹配词库）",
                              systemImage: dictation.isListening ? "waveform.circle.fill" : "mic.circle.fill")
                            .foregroundStyle(dictation.isListening ? DS.Palette.danger : DS.Palette.accent)
                    }
                    if let msg = dictation.statusMessage {
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .appList()
            .navigationTitle("记一笔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if text.isEmpty && !dictation.isListening { dismiss() } else { discard = true }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { focused = false }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    AppSaveToolbarButton(isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                         accessibilityID: "worklog.note.save") {
                        // 没存进去就留着这页和写好的字，不丢
                        if WorkLogStore.shared.addNote(text) {
                            ToastCenter.shared.show("已记下", style: .success)
                            dismiss()
                        } else {
                            ToastCenter.shared.show("没存进去，解锁手机后再试一次", style: .error)
                        }
                    }
                }
            }
            .confirmationDialog("放弃这条尚未保存的记录？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃记录", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .onAppear { focused = true }
            .onDisappear { dictation.stop() }
        }
        .interactiveDismissDisabled(!text.isEmpty || dictation.isListening)
        .presentationDetents([.medium, .large])
    }
}

/// 打开相机拍照（没有相机的设备打开相册）
struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// 要分享的一组文件
struct ShareBundle: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// 系统分享面板（按文件扩展名认类型：jpg、m4a、txt）
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
