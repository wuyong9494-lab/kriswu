import PhotosUI
import SwiftUI
import UIKit

/// 值班故障速记与可搜故障知识库：支持语音口述/拍屏沉淀、智能提取字段与相似历史处置方案参考。
struct IncidentKnowledgeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var incidents = IncidentKnowledgeStore.shared
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var statusFilter: DutyIncident.Status? = nil
    @State private var categoryFilter: DutyIncident.Category?
    @State private var editingTarget: EditorTarget?

    private struct EditorTarget: Identifiable {
        let id = UUID()
        let incident: DutyIncident?
        let initialDraft: DutyIncident?
        let initialImage: UIImage?
    }

    private var filtered: [DutyIncident] {
        let matches = IncidentKnowledgeMatcher.search(query, status: statusFilter, in: incidents.incidents)
        guard let categoryFilter else { return matches }
        return matches.filter { $0.category == categoryFilter }
    }

    var body: some View {
        List {
            Section {
                if !incidents.incidents.isEmpty {
                    Picker("记录类别", selection: $categoryFilter) {
                        Text("全部类别").tag(nil as DutyIncident.Category?)
                        ForEach(DutyIncident.Category.allCases) { category in
                            Text(category.title).tag(Optional(category))
                        }
                    }
                }
                let layout = textSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    statusChip(title: "全部 (\(incidents.incidents.count))", target: nil)
                    statusChip(title: "处理中 (\(incidents.openIncidents.count))", target: .open)
                    statusChip(title: "已闭环", target: .resolved)
                }
                .padding(.vertical, 2)
            } footer: {
                Text("状态来自本机手动登记。")
            }

            if filtered.isEmpty {
                Section {
                    AppEmptyStateCard(
                        icon: "wrench.and.screwdriver",
                        title: incidents.incidents.isEmpty ? "还没有故障速记" : "没有找到匹配记录",
                        message: incidents.incidents.isEmpty
                            ? "遇到设备告警或软件报错时点右上角「+」，支持语音口述、拍屏并自动沉淀为可搜知识库。"
                            : "试试其他关键词，或切换处理状态。"
                    )
                    if !incidents.incidents.isEmpty {
                        Button("清除筛选") { categoryFilter = nil; statusFilter = nil; query = "" }
                    }
                }
            } else {
                Section("记录列表（\(filtered.count)）") {
                    ForEach(filtered) { item in
                        Button {
                            editingTarget = EditorTarget(incident: item, initialDraft: nil, initialImage: nil)
                        } label: {
                            incidentRow(item)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                incidents.delete(id: item.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                Haptics.success()
                                incidents.toggleStatus(id: item.id)
                            } label: {
                                Label(item.status == .open ? "标为已闭环" : "重开", systemImage: item.status == .open ? "checkmark.circle" : "arrow.uturn.left")
                            }
                            .tint(item.status == .open ? DS.Palette.success : DS.Palette.warning)
                        }
                    }
                }
            }
        }
        .appList()
        .searchable(text: $query, prompt: "搜索卫星、地面站、现象或处置方式")
        .navigationTitle("故障速记与知识库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editingTarget = EditorTarget(incident: nil, initialDraft: nil, initialImage: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新增故障速记")
                .accessibilityIdentifier("incidents.add")
            }
        }
        .sheet(item: $editingTarget) { target in
            IncidentEditorSheet(
                existing: target.incident,
                initialDraft: target.initialDraft,
                initialImage: target.initialImage
            )
        }
    }

    private func statusChip(title: String, target: DutyIncident.Status?) -> some View {
        let active = statusFilter == target
        return Button {
            Haptics.select()
            statusFilter = target
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? DS.Palette.accentFill : DS.Palette.cardElevated, in: Capsule())
                .foregroundStyle(active ? Color.white : DS.Palette.textPrimary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func incidentRow(_ item: DutyIncident) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.status.title)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((item.status == .open ? DS.Palette.warning : DS.Palette.success).opacity(0.16), in: Capsule())
                    .foregroundStyle(item.status == .open ? DS.Palette.warning : DS.Palette.success)
                Text(item.category.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(DS.Palette.textSecondary)
                if !item.satellite.isEmpty {
                    Text(item.satellite)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                }
                if !item.station.isEmpty {
                    Text(item.station)
                        .font(.caption2)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                Spacer()
                Text(item.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(DS.Palette.textMuted)
            }
            Text(item.symptom.isEmpty ? "（未填写故障现象）" : item.symptom)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(2)
            if !item.resolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("处置：\(item.resolution)")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct IncidentEditorSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var incidents = IncidentKnowledgeStore.shared
    @Environment(\.dismiss) private var dismiss
    @StateObject private var dictation = WuMindDictationController()

    private let existing: DutyIncident?
    @State private var quickText = ""
    @State private var dictationPrefix = ""
    @State private var satellite = ""
    @State private var station = ""
    @State private var category: DutyIncident.Category = .telemetry
    @State private var status: DutyIncident.Status = .open
    @State private var symptom = ""
    @State private var resolution = ""
    @State private var attachedImage: UIImage?
    @State private var existingPhotoName: String?
    @State private var photoRemoved = false
    @State private var photoFailure = false
    @Environment(\.dynamicTypeSize) private var editorTextSize
    @State private var showingCamera = false
    @State private var pickedPhoto: PhotosPickerItem?

    init(existing: DutyIncident? = nil, initialDraft: DutyIncident? = nil, initialImage: UIImage? = nil) {
        self.existing = existing
        let seed = existing ?? initialDraft
        _satellite = State(initialValue: seed?.satellite ?? "")
        _station = State(initialValue: seed?.station ?? "")
        _category = State(initialValue: seed?.category ?? .telemetry)
        _status = State(initialValue: seed?.status ?? .open)
        _symptom = State(initialValue: seed?.symptom ?? "")
        _resolution = State(initialValue: seed?.resolution ?? "")
        _existingPhotoName = State(initialValue: existing?.photoFileName)
        _attachedImage = State(initialValue: initialImage)
    }

    private var knownSatellites: [String] {
        var set = Set<String>()
        for row in store.activeOrRecentPassPlanRows() {
            if !row.satellite.isEmpty { set.insert(row.satellite) }
            if !row.satelliteID.isEmpty { set.insert(row.satelliteID) }
        }
        for item in incidents.incidents where !item.satellite.isEmpty {
            set.insert(item.satellite)
        }
        return Array(set)
    }

    private var knownStations: [String] {
        var set = Set<String>()
        for row in store.activeOrRecentPassPlanRows() where !row.station.isEmpty {
            set.insert(row.station)
        }
        for item in incidents.incidents where !item.station.isEmpty {
            set.insert(item.station)
        }
        return Array(set)
    }

    private var similarMatches: [DutyIncident] {
        let q = [quickText, symptom].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty || !satellite.isEmpty || !station.isEmpty else { return [] }
        return IncidentKnowledgeMatcher.similarIncidents(
            query: q,
            satellite: satellite,
            station: station,
            in: incidents.incidents,
            excluding: existing?.id,
            limit: 3
        )
    }

    var body: some View {
        let matches = similarMatches
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 8) {
                        TextField("一句话速记或语音口述，如：试验一号 三亚站 遥测中断 重启解调器后恢复", text: $quickText, axis: .vertical)
                            .lineLimit(2...5)
                        Button {
                            Haptics.tap()
                            if dictation.isListening {
                                dictation.stop()
                            } else {
                                dictationPrefix = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
                                dictation.start(vocabulary: store.speechVocabulary, onDeviceOnly: store.settings.speechOnDeviceOnly) { spoken in
                                    quickText = dictationPrefix.isEmpty ? spoken : "\(dictationPrefix)\n\(spoken)"
                                }
                            }
                        } label: {
                            Image(systemName: dictation.isListening ? "waveform.circle.fill" : "mic.circle.fill")
                                .font(.title2)
                                .foregroundStyle(dictation.isListening ? DS.Palette.danger : DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("语音口述故障")
                    }
                    if let msg = dictation.statusMessage {
                        Text(msg).font(.caption).foregroundStyle(DS.Palette.accent)
                    }
                    Button {
                        applyQuickParse()
                    } label: {
                        Label("提取故障信息", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("语音 / 速记提取")
                }

                if !matches.isEmpty {
                    Section("历史相似故障参考（\(matches.count)）") {
                        ForEach(matches) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.satellite.isEmpty ? item.category.title : "\(item.satellite) · \(item.station)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DS.Palette.accent)
                                    Spacer()
                                    Text(item.status.title)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(item.status == .resolved ? DS.Palette.success : DS.Palette.warning)
                                }
                                Text(item.symptom).font(.caption).foregroundStyle(DS.Palette.textPrimary).lineLimit(2)
                                if !item.resolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text("处置：\(item.resolution)").font(.caption2).foregroundStyle(DS.Palette.textSecondary).lineLimit(2)
                                    Button("引用该处置方案") {
                                        resolution = item.resolution
                                        Haptics.success()
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("故障详情") {
                    TextField("卫星名称 / 代号", text: $satellite)
                    TextField("地面站", text: $station)
                    Picker("分类", selection: $category) {
                        ForEach(DutyIncident.Category.allCases) { c in
                            Text(c.title).tag(c)
                        }
                    }
                    Picker("状态", selection: $status) {
                        ForEach(DutyIncident.Status.allCases) { s in
                            Text(s.title).tag(s)
                        }
                    }
                    TextField("故障现象", text: $symptom, axis: .vertical).lineLimit(2...5)
                    TextField("处置方式与结论", text: $resolution, axis: .vertical).lineLimit(2...6)
                }

                Section("现场截图 / 告警照片") {
                    let displayImage = attachedImage ?? (!photoRemoved ? existingPhotoName.flatMap { incidents.loadPhoto($0) } : nil)
                    if let displayImage {
                        Image(uiImage: displayImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Button("移除照片", role: .destructive) {
                            attachedImage = nil
                            photoRemoved = true
                        }
                    }
                    if photoFailure { AppErrorBannerCard(message: "无法读取这张照片，请下载原图后重新选择。") }
                    let photos = editorTextSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                        : AnyLayout(HStackLayout(spacing: 14))
                    photos {
                        Button {
                            showingCamera = true
                        } label: {
                            Label("拍屏 / 拍照", systemImage: "camera")
                        }
                        PhotosPicker(selection: $pickedPhoto, matching: .images) {
                            Label("从相册选择", systemImage: "photo")
                        }
                    }
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "新增故障速记" : "编辑故障记录")
            .navigationBarTitleDisplayMode(.inline)
            .dutyEditorToolbar(
                id: "incident.editor.save",
                disabled: symptom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                cancel: { dismiss() }, save: save
            )
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker { image in
                    photoFailure = false
                    attachedImage = image
                    photoRemoved = false
                }
                .ignoresSafeArea()
            }
            .onChange(of: pickedPhoto) { item in
                guard let item else { return }
                pickedPhoto = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        attachedImage = img
                        photoRemoved = false
                        photoFailure = false
                    } else {
                        photoFailure = true
                    }
                }
            }
            .onDisappear { dictation.stop() }
        }
    }

    private func applyQuickParse() {
        let draft = IncidentKnowledgeMatcher.parseQuickDraft(
            from: quickText,
            knownSatellites: knownSatellites,
            knownStations: knownStations
        )
        if !draft.satellite.isEmpty { satellite = draft.satellite }
        if !draft.station.isEmpty { station = draft.station }
        if draft.category != .other { category = draft.category }
        if !draft.symptom.isEmpty { symptom = draft.symptom }
        if !draft.resolution.isEmpty { resolution = draft.resolution }
        Haptics.success()
        ToastCenter.shared.show("已自动提取故障字段，请核对后保存", style: .success)
    }

    private func save() {
        if symptom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyQuickParse()
        }
        var photoName = photoRemoved ? nil : existingPhotoName
        if let attachedImage {
            guard let savedName = incidents.savePhoto(attachedImage) else {
                ToastCenter.shared.show("照片保存失败，请检查存储空间或移除照片后重试。", style: .error)
                return
            }
            photoName = savedName
        }
        let item = DutyIncident(
            id: existing?.id ?? UUID(),
            createdAt: existing?.createdAt ?? Date(),
            updatedAt: Date(),
            satellite: satellite.trimmingCharacters(in: .whitespacesAndNewlines),
            station: station.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category,
            symptom: symptom.trimmingCharacters(in: .whitespacesAndNewlines),
            resolution: resolution.trimmingCharacters(in: .whitespacesAndNewlines),
            status: status,
            photoFileName: photoName,
            tags: existing?.tags ?? []
        )
        if existing != nil {
            incidents.update(item)
        } else {
            incidents.add(item)
        }
        Haptics.success()
        dismiss()
    }
}
