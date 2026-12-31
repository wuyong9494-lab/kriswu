import PhotosUI
import SwiftUI
import UIKit

/// Unified **资产 (Asset Vault)** tab combining:
/// 1) Generated Works Gallery (`WuMindWorksView(isEmbedded: true)`)
/// 2) Cross-Project Character Asset Vault (3-view turnaround face lock + fixed voice preset)
struct WuMindAssetVaultView: View {
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    enum VaultTab: String, CaseIterable, Identifiable {
        case works = "作品库"
        case characters = "角色资产库"
        case viewpoints = "3D 视角"
        var id: String { rawValue }
    }

    @ObservedObject private var vault = WuMindCharacterVaultStore.shared
    @ObservedObject private var dramaStore = WuMindShortDramaStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var characterSearch = ""
    @State private var selectedTab: VaultTab = .works
    @State private var showingCreateCharacter = false
    @State private var pendingDeleteCharacter: WuMindCharacterAsset?
    @State private var pendingTurnaround: WuMindCharacterVaultStore.TurnaroundPlan?
    @State private var toastText: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Text("资产")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()
                    if selectedTab == .characters && !vault.assets.isEmpty {
                        Button {
                            showingCreateCharacter = true
                        } label: {
                            Label("新建角色", systemImage: "plus")
                        }
                        .buttonStyle(YongPrimaryButtonStyle(compact: true))
                    }
                }
                HStack(spacing: 4) {
                    ForEach(VaultTab.allCases) { tab in
                        let active = selectedTab == tab
                        Button {
                            Haptics.select()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextSecondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(active ? WuMindStudioTheme.klingLimeStart : Color.clear, in: Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(WuMindStudioTheme.cinemaSurface, in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
            }
            .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
            .padding(.top, 12)
            .padding(.bottom, 12)
            .background(WuMindStudioTheme.cinemaBG)

            if selectedTab == .works {
                WuMindWorksView(
                    isEmbedded: true,
                    onReopenPPT: { deck, workID in
                        WuMindPPTWorkflowStore.shared.loadExternalDeck(deck, workID: workID)
                        onOpenTool(.ppt)
                    },
                    onReopenScene3D: { json, workID in
                        WuMindSpatial3DStore.shared.openProjectJSON(json, linkedWorkID: workID)
                        onOpenTool(.spatial3d)
                    },
                    onRetryWork: { work in onOpenTool(work.workType.editorDestination) }
                )
            } else if selectedTab == .viewpoints {
                YongViewpointLibrary { onOpenTool(.spatial3d) }
            } else {
                characterVaultContent
            }
        }
        .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
        .fontDesign(.default)
        .sheet(isPresented: $showingCreateCharacter) {
            WuMindNewCharacterAssetSheet()
        }
        .alert("确认补齐三视图", isPresented: Binding(
            get: { pendingTurnaround != nil },
            set: { if !$0 { pendingTurnaround = nil } }
        ), presenting: pendingTurnaround) { plan in
            Button("生成 \(plan.count) 张") { vault.generateTurnaroundViews(plan) }
            Button("取消", role: .cancel) {}
        } message: { plan in
            Text("角色「\(plan.asset.name)」将通过内置通道的 \(plan.model.id) 生成 \(plan.count) 张缺图。\n\(plan.estimate)")
        }
        .confirmationDialog(
            "删除角色「\(pendingDeleteCharacter?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDeleteCharacter != nil },
                set: { if !$0 { pendingDeleteCharacter = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除角色", role: .destructive) {
                if let asset = pendingDeleteCharacter {
                    vault.deleteAsset(id: asset.id)
                }
                pendingDeleteCharacter = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后该角色资产将从跨剧角色库移除，不影响已导入短剧的快照。")
        }
    }

    private var characterVaultContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let notice = vault.lastNotice ?? toastText {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.economyGreen)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WuMindStudioTheme.economyGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                if let err = vault.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.dangerRed)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WuMindStudioTheme.dangerRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }

                if vault.assets.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.rectangle.stack.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                        Text("还没有跨剧角色资产")
                            .font(.headline)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        Text("保存角色正面 / 侧面 / 全身三视图与专属音色后，\n所有短剧和单镜头视频都能一键复用同一张脸。")
                            .font(.caption)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            .multilineTextAlignment(.center)
                        Button {
                            showingCreateCharacter = true
                        } label: {
                            Text("创建第一位主角")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(WuMindStudioTheme.klingLimeStart, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                } else {
                    let query = characterSearch.trimmingCharacters(in: .whitespacesAndNewlines)
                    let results = vault.assets.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.roleSummary.localizedCaseInsensitiveContains(query) }
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索角色名或身份", text: $characterSearch)
                            .autocorrectionDisabled()
                            .privacySensitive()
                        if !characterSearch.isEmpty {
                            Button { characterSearch = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel("清除角色筛选")
                        }
                    }
                    .frame(minHeight: 44)
                    if results.isEmpty {
                        Text("没有匹配的角色，请试试其他关键词。").foregroundStyle(.secondary)
                    }
                    let columns = typeSize >= .xxLarge ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 212), spacing: 12)]
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(results) { asset in
                            characterCard(asset)
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func characterCard(_ asset: WuMindCharacterAsset) -> some View {
        let isGen = vault.generatingAssetIDs.contains(asset.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                viewThumb(asset.frontPortraitBase64, label: "正")
                viewThumb(asset.sidePortraitBase64, label: "侧")
                viewThumb(asset.fullBodyPortraitBase64, label: "身")
            }
            .privacySensitive()

            HStack(spacing: 6) {
                Text(asset.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Text("\(asset.turnaroundCount)/3")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(asset.turnaroundCount == 3 ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                Button {
                    pendingDeleteCharacter = asset
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(WuMindStudioTheme.dangerRed.opacity(0.9))
                        .frame(width: 44, height: 44)
                        .background(WuMindStudioTheme.dangerRed.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除角色 \(asset.name)")
                .disabled(isGen)
            }

            Text(asset.roleSummary.isEmpty ? asset.appearancePrompt : asset.roleSummary)
                .font(.caption2)
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                .lineLimit(2)

            AppActionRow {
                Button {
                    pendingTurnaround = vault.prepareTurnaround(for: asset.id)
                } label: {
                    HStack(spacing: 3) {
                        if isGen { ProgressView().controlSize(.mini).tint(WuMindStudioTheme.officialCyan) }
                        Text(isGen ? "生成中" : (asset.turnaroundCount == 3 ? "已补齐" : "补齐三视图"))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.officialCyan)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(WuMindStudioTheme.officialCyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(isGen || asset.turnaroundCount == 3)
                .accessibilityIdentifier("wumind.assets.generateViews")

                Button {
                    dramaStore.importCharacterFromVault(asset)
                    toastText = "已将「\(asset.name)」导入当前短剧片场！"
                    Haptics.success()
                } label: {
                    Text("进短剧")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 44)
                        .background(WuMindStudioTheme.klingLimeStart, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
        )
        .contextMenu {
            Button(role: .destructive) {
                pendingDeleteCharacter = asset
            } label: {
                Label("删除角色", systemImage: "trash")
            }
        }
    }

    private func viewThumb(_ base64: String?, label: String) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if let img = WuMindCharacterVaultStore.decodeUIImage(from: base64) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                WuMindStudioTheme.cinemaElevated
                    .overlay(
                        Text(label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                    )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct WuMindNewCharacterAssetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vault = WuMindCharacterVaultStore.shared

    @State private var name = ""
    @State private var roleSummary = ""
    @State private var wardrobeNotes = ""
    @State private var appearancePrompt = ""
    @State private var voicePreset: WuMindDramaVoicePreset = .warmFemale
    @State private var pickedItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var importRunning = false
    @State private var saveError: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let saveError {
                    Section { Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                Section("角色基本信息") {
                    TextField("角色姓名（如：林晚）", text: $name)
                    TextField("人设定位（如：女主 · 冷静侦探）", text: $roleSummary)
                    TextField("固定服装与配饰", text: $wardrobeNotes)
                    TextField("五官/气质外貌描述（供三视图生成）", text: $appearancePrompt, axis: .vertical)
                        .lineLimit(2...5)
                    Picker("固定音色", selection: $voicePreset) {
                        ForEach(WuMindDramaVoicePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                }
                Section("正面定妆照（可选，保存后可生成三视图）") {
                    if importRunning { ProgressView("正在读取照片") }
                    let currentPickedImage = pickedImage
                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        HStack {
                            if let currentPickedImage {
                                Image(uiImage: currentPickedImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            } else {
                                Image(systemName: "photo.badge.plus")
                                    .font(.title3)
                            }
                            Text(currentPickedImage == nil ? "从相册选择参考照片" : "已选择，点击更换")
                        }
                    }
                }
            }
            .appList()
            .studioEditorKeyboard()
            .navigationTitle("新建角色资产")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !saving, !importRunning else { return }
                        let dataURI = pickedImage.flatMap { WuMindCharacterVaultStore.jpegDataURI(from: $0) }
                        guard pickedImage == nil || dataURI != nil else {
                            saveError = "参考照片无法处理，请重新选择。"
                            return
                        }
                        saving = true
                        let asset = WuMindCharacterAsset(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名角色" : name.trimmingCharacters(in: .whitespacesAndNewlines),
                            roleSummary: roleSummary.trimmingCharacters(in: .whitespacesAndNewlines),
                            wardrobeNotes: wardrobeNotes.trimmingCharacters(in: .whitespacesAndNewlines),
                            appearancePrompt: appearancePrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            voicePreset: voicePreset,
                            frontPortraitBase64: dataURI
                        )
                        guard vault.addAsset(asset) else {
                            saving = false
                            saveError = vault.lastError ?? "角色未保存，请检查可用空间。"
                            return
                        }
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(saving || importRunning)
                    .accessibilityIdentifier("ai.vault.character.save")
                }
            }
            .task(id: pickedItem) {
                guard let item = pickedItem else { return }
                importRunning = true
                saveError = nil
                let data = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled, pickedItem == item else { return }
                importRunning = false
                guard let data, let image = UIImage(data: data) else {
                    saveError = "未能读取所选照片，请重选。原来的照片没有改变。"
                    pickedItem = nil
                    return
                }
                pickedImage = image
            }
        }
    }
}


/// A flat reference image remains usable after its optional local project is removed.
@MainActor
private struct YongViewpointLibrary: View {
    let openStudio: () -> Void
    @ObservedObject private var works = WuMindWorksStore.shared
    @State private var problem: String?

    private var entries: [WuMindLocalWork] {
        let owner = works.currentOwnerID
        guard owner == works.activeOwnerID, owner == WuMindAccountScopeRegistry.shared.activeOwnerID else { return [] }
        return works.works.filter {
            $0.ownerID == owner && $0.modelID == "wumind-local-viewpoint" && $0.isCompleted && $0.workType == .image
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Space.m) {
                if entries.isEmpty {
                    Text("在空间工坊保存视角后，可以在这里回到源工程，也可以在分镜或幻灯片中选择图片。")
                        .font(.body).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    Button("打开空间工坊", action: openStudio).buttonStyle(YongPrimaryButtonStyle(compact: true))
                }
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                ForEach(entries) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        if let path = works.localThumbnailURL(for: item)?.path, let image = UIImage(contentsOfFile: path) {
                            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                        }
                        Text(item.title).font(.headline)
                        let tags = ["sourceFrame","sourcePose","sourceLight"].compactMap { item.params[$0] }
                        Text(([item.createdAt.formatted()] + tags).joined(separator: " · "))
                            .font(.footnote).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        Button("打开本机最新源工程") { reopen(item) }
                            .buttonStyle(YongSecondaryButtonStyle(compact: true))
                    }
                    .privacySensitive()
                    .padding(DS.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            .padding(DS.Space.m)
        }
        .onChange(of: works.activeOwnerID) { _ in problem = nil }
    }

    private func reopen(_ item: WuMindLocalWork) {
        guard item.ownerID == works.activeOwnerID, item.ownerID == works.currentOwnerID,
              item.ownerID == WuMindAccountScopeRegistry.shared.activeOwnerID,
              let raw = item.params["sourceSceneID"], let id = UUID(uuidString: raw),
              WuMindSpatial3DStore.shared.openSavedProject(id: id) else {
            problem = "当前账号的本机源工程无法读取，已保存的视角图片仍保留。"
            return
        }
        problem = nil
        openStudio()
    }
}
