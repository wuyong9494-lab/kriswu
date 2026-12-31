import SwiftUI
import AVKit

/// Unified private 「我的作品」 gallery and per-studio 「历史」 sheet across
/// Image, Video, PPT, and 3D studios.
/// - Reopening / refreshing queries status read-only (never resubmits or double-charges).
/// - Displays thumbnail first and downloads full original on demand.
/// - Preserves full version lineage (`v1`, `v2`, ...) and failed task params for manual retry.
struct WuMindWorksView: View {
    let initialFilter: WuMindWorkType?
    var initialWorkID: String? = nil
    var isEmbedded: Bool = false
    var onReopenPPT: ((WuMindPPTDeck, String) -> Void)? = nil
    var onReopenScene3D: ((String, String) -> Void)? = nil
    var onRetryWork: ((WuMindLocalWork) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @ObservedObject private var wmStore = WuMindStore.shared
    @AppStorage("wumind.works.gridMode") private var isGridMode = true
    @Namespace private var galleryNamespace
    @State private var selectedFilter: WuMindWorkType?
    @State private var searchText: String = ""
    @State private var activeWork: WuMindLocalWork? = nil
    @State private var handledInitialWorkID: String? = nil
    @State private var refreshingWorkID: String? = nil
    @State private var retryingUploadID: String? = nil
    @State private var isSelecting = false
    @State private var selectedWorkIDs: Set<String> = []
    @State private var confirmingBatchDelete = false
    @State private var pendingSingleDeleteWork: WuMindLocalWork? = nil

    init(
        initialFilter: WuMindWorkType? = nil,
        initialWorkID: String? = nil,
        isEmbedded: Bool = false,
        onReopenPPT: ((WuMindPPTDeck, String) -> Void)? = nil,
        onReopenScene3D: ((String, String) -> Void)? = nil,
        onRetryWork: ((WuMindLocalWork) -> Void)? = nil
    ) {
        self.initialFilter = initialFilter
        self.initialWorkID = initialWorkID
        self.isEmbedded = isEmbedded
        self.onReopenPPT = onReopenPPT
        self.onReopenScene3D = onReopenScene3D
        self.onRetryWork = onRetryWork
        _selectedFilter = State(initialValue: initialFilter)
    }

    private var filteredWorks: [WuMindLocalWork] {
        let base = worksStore.works(of: selectedFilter)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.lowercased().contains(q)
                || $0.prompt.lowercased().contains(q)
                || $0.modelID.lowercased().contains(q)
                || $0.workType.title.lowercased().contains(q)
        }
    }

    var body: some View {
        Group {
            if isEmbedded {
                WuMindWorksEmbeddedContentView(
                    worksStore: worksStore,
                    wmStore: wmStore,
                    filteredWorks: filteredWorks,
                    isGridMode: $isGridMode,
                    selectedFilter: $selectedFilter,
                    searchText: $searchText,
                    activeWork: $activeWork,
                    refreshingWorkID: $refreshingWorkID,
                    retryingUploadID: $retryingUploadID,
                    isSelecting: $isSelecting,
                    selectedWorkIDs: $selectedWorkIDs,
                    confirmingBatchDelete: $confirmingBatchDelete,
                    galleryNamespace: galleryNamespace,
                    onRefresh: { Task { await refreshWorks() } },
                    onContinueInChat: continueWorkInChat,
                    onRequestDelete: { pendingSingleDeleteWork = $0 }
                )
            } else {
                WuMindWorksNavigationContentView(
                    worksStore: worksStore,
                    wmStore: wmStore,
                    filteredWorks: filteredWorks,
                    isGridMode: $isGridMode,
                    selectedFilter: $selectedFilter,
                    searchText: $searchText,
                    activeWork: $activeWork,
                    refreshingWorkID: $refreshingWorkID,
                    retryingUploadID: $retryingUploadID,
                    isSelecting: $isSelecting,
                    selectedWorkIDs: $selectedWorkIDs,
                    confirmingBatchDelete: $confirmingBatchDelete,
                    galleryNamespace: galleryNamespace,
                    onDismiss: { dismiss() },
                    onRefresh: { Task { await refreshWorks() } },
                    onContinueInChat: continueWorkInChat,
                    onRequestDelete: { pendingSingleDeleteWork = $0 }
                )
            }
        }
        .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
        .fontDesign(.default)
        .sheet(item: $activeWork) { work in
            WuMindWorkDetailSheetHostView(
                work: work,
                galleryNamespace: galleryNamespace,
                canRetry: initialFilter == nil || initialFilter == work.workType,
                onCloseForAction: closeForAction,
                onReopenPPT: onReopenPPT,
                onReopenScene3D: onReopenScene3D,
                onRetryWork: onRetryWork
            )
        }
        .confirmationDialog(
            "删除选中的 \(selectedWorkIDs.count) 项作品？",
            isPresented: $confirmingBatchDelete,
            titleVisibility: .visible
        ) {
            Button("删除 \(selectedWorkIDs.count) 项作品", role: .destructive) {
                for id in selectedWorkIDs {
                    worksStore.deleteWork(id: id)
                }
                selectedWorkIDs.removeAll()
                isSelecting = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后本地文件将立即移除，并同步向云端提交删除请求。")
        }
        .confirmationDialog(
            "删除「\((pendingSingleDeleteWork?.title.isEmpty == false ? pendingSingleDeleteWork?.title : pendingSingleDeleteWork?.workType.title) ?? "此作品")」？",
            isPresented: Binding(
                get: { pendingSingleDeleteWork != nil },
                set: { if !$0 { pendingSingleDeleteWork = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除作品", role: .destructive) {
                if let target = pendingSingleDeleteWork {
                    worksStore.deleteWork(id: target.id)
                }
                pendingSingleDeleteWork = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后本地文件将立即移除，并同步向云端提交删除请求。")
        }
        .onAppear {
            openInitialWorkIfNeeded()
        }
        .onChange(of: worksStore.activeOwnerID) { _ in
            selectedWorkIDs.removeAll()
            isSelecting = false
            confirmingBatchDelete = false
            pendingSingleDeleteWork = nil
            activeWork = nil
        }
        .onChange(of: selectedFilter) { _ in resetBatchSelection() }
        .onChange(of: searchText) { _ in resetBatchSelection() }
        .onChange(of: initialWorkID) { _ in
            openInitialWorkIfNeeded()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await refreshWorks()
            openInitialWorkIfNeeded()
        }
    }

    // 切换筛选或搜索时，不能让当前看不到的作品参与下一次批量删除。
    private func resetBatchSelection() {
        guard isSelecting || !selectedWorkIDs.isEmpty else { return }
        confirmingBatchDelete = false
        selectedWorkIDs.removeAll()
    }

    private func openInitialWorkIfNeeded() {
        guard let targetID = initialWorkID,
              !targetID.isEmpty,
              handledInitialWorkID != targetID,
              let match = worksStore.works.first(where: { $0.id == targetID }) else {
            return
        }
        handledInitialWorkID = targetID
        activeWork = match
    }

    private func closeForAction() {
        activeWork = nil
        if !isEmbedded { dismiss() }
    }

    private func refreshWorks() async {
        await worksStore.syncFromCloud(type: selectedFilter)
        guard !Task.isCancelled else { return }
        if selectedFilter == nil || selectedFilter == .video {
            await worksStore.reconcileBackgroundVideos()
        }
    }


    private func continueWorkInChat(_ work: WuMindLocalWork) {
        let promptBody = work.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = work.title.isEmpty ? work.workType.title : work.title
        let draft = "请基于我之前的\(work.workType.title)作品「\(title)」继续优化迭代：\n原提示词：\(promptBody.isEmpty ? "（无）" : promptBody)\n\n本轮修改需求："
        WuMindStore.shared.handoffPromptToWuMind(draft)
        if !isEmbedded { dismiss() }
    }
}

private struct WuMindWorkDetailSheetHostView: View {
    let work: WuMindLocalWork
    let galleryNamespace: Namespace.ID
    let canRetry: Bool
    let onCloseForAction: () -> Void
    let onReopenPPT: ((WuMindPPTDeck, String) -> Void)?
    let onReopenScene3D: ((String, String) -> Void)?
    let onRetryWork: ((WuMindLocalWork) -> Void)?

    var body: some View {
        let retry = canRetry ? onRetryWork : nil
        let detail = WuMindWorkDetailSheet(
            work: work,
            onReopenPPT: onReopenPPT.map { open in
                { deck, workID in
                    onCloseForAction()
                    open(deck, workID)
                }
            },
            onReopenScene3D: onReopenScene3D.map { open in
                { json, workID in
                    onCloseForAction()
                    open(json, workID)
                }
            },
            onRetryWork: retry.map { run in
                { failed in
                    onCloseForAction()
                    run(failed)
                }
            }
        )
        if #available(iOS 18.0, *) {
            detail.navigationTransition(.zoom(sourceID: work.id, in: galleryNamespace))
        } else {
            detail
        }
    }
}

private struct WuMindWorksEmbeddedContentView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var wmStore: WuMindStore
    let filteredWorks: [WuMindLocalWork]
    @Binding var isGridMode: Bool
    @Binding var selectedFilter: WuMindWorkType?
    @Binding var searchText: String
    @Binding var activeWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    @Binding var isSelecting: Bool
    @Binding var selectedWorkIDs: Set<String>
    @Binding var confirmingBatchDelete: Bool
    let galleryNamespace: Namespace.ID
    let onRefresh: () -> Void
    let onContinueInChat: (WuMindLocalWork) -> Void
    let onRequestDelete: (WuMindLocalWork) -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var search: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索标题、提示词或模型", text: $searchText)
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(minHeight: 46)
        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m))
    }

    private var actions: some View {
        HStack(spacing: DS.Space.xs) {
            WuMindWorksFilterMenuView(worksStore: worksStore, selectedFilter: $selectedFilter)
            Spacer(minLength: 0)
            if isSelecting || !filteredWorks.isEmpty {
                WuMindWorksSelectToggleButton(isSelecting: $isSelecting, selectedWorkIDs: $selectedWorkIDs)
                WuMindWorksLayoutToggleButton(isGridMode: $isGridMode)
            }
            WuMindWorksRefreshButton(isSyncing: worksStore.isSyncing, onRefresh: onRefresh)
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    var body: some View {
        let wide = sizeClass == .regular && !typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(HStackLayout(spacing: DS.Space.m))
                          : AnyLayout(VStackLayout(spacing: DS.Space.xxs))
        VStack(alignment: .leading, spacing: DS.Space.s) {
            layout {
                search
                actions.fixedSize(horizontal: wide, vertical: false)
            }
            if !worksStore.works.isEmpty {
                WuMindWorksFilterPillStripView(worksStore: worksStore, selectedFilter: $selectedFilter)
            }
            WuMindWorksMainListContentView(
                worksStore: worksStore,
                wmStore: wmStore,
                isEmbedded: true,
                filteredWorks: filteredWorks,
                searchText: searchText,
                isGridMode: isGridMode,
                selectedFilter: $selectedFilter,
                activeWork: $activeWork,
                refreshingWorkID: $refreshingWorkID,
                retryingUploadID: $retryingUploadID,
                isSelecting: isSelecting,
                selectedWorkIDs: $selectedWorkIDs,
                confirmingBatchDelete: $confirmingBatchDelete,
                galleryNamespace: galleryNamespace,
                onContinueInChat: onContinueInChat,
                onRequestDelete: onRequestDelete
            )
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.m)
        .frame(maxWidth: 1120)
        .frame(maxWidth: .infinity)
    }
}

private struct WuMindWorksNavigationContentView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var wmStore: WuMindStore
    let filteredWorks: [WuMindLocalWork]
    @Binding var isGridMode: Bool
    @Binding var selectedFilter: WuMindWorkType?
    @Binding var searchText: String
    @Binding var activeWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    @Binding var isSelecting: Bool
    @Binding var selectedWorkIDs: Set<String>
    @Binding var confirmingBatchDelete: Bool
    let galleryNamespace: Namespace.ID
    let onDismiss: () -> Void
    let onRefresh: () -> Void
    let onContinueInChat: (WuMindLocalWork) -> Void
    let onRequestDelete: (WuMindLocalWork) -> Void

    var body: some View {
        NavigationStack {
            WuMindWorksMainListContentView(
                worksStore: worksStore,
                wmStore: wmStore,
                isEmbedded: false,
                filteredWorks: filteredWorks,
                searchText: searchText,
                isGridMode: isGridMode,
                selectedFilter: $selectedFilter,
                activeWork: $activeWork,
                refreshingWorkID: $refreshingWorkID,
                retryingUploadID: $retryingUploadID,
                isSelecting: isSelecting,
                selectedWorkIDs: $selectedWorkIDs,
                confirmingBatchDelete: $confirmingBatchDelete,
                galleryNamespace: galleryNamespace,
                onContinueInChat: onContinueInChat,
                onRequestDelete: onRequestDelete
            )
            .navigationTitle(isSelecting ? "已选 \(selectedWorkIDs.count) 项" : (selectedFilter.map { "\($0.title)历史" } ?? "我的作品"))
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .searchable(text: $searchText, prompt: "按标题、提示词或模型检索")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭", action: onDismiss)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isSelecting || !filteredWorks.isEmpty {
                        WuMindWorksSelectToggleButton(isSelecting: $isSelecting, selectedWorkIDs: $selectedWorkIDs)
                        WuMindWorksLayoutToggleButton(isGridMode: $isGridMode)
                    }
                    WuMindWorksRefreshButton(isSyncing: worksStore.isSyncing, onRefresh: onRefresh)
                }
            }
        }
    }
}

private struct WuMindWorksLayoutToggleButton: View {
    @Binding var isGridMode: Bool

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.2)) {
                isGridMode.toggle()
            }
        } label: {
            Image(systemName: isGridMode ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 15, weight: .medium))
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isGridMode ? "切换为列表视图" : "切换为画廊视图")
        .accessibilityIdentifier("wumind.works.layoutToggle")
    }
}

private struct WuMindWorksSelectToggleButton: View {
    @Binding var isSelecting: Bool
    @Binding var selectedWorkIDs: Set<String>

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.18)) {
                isSelecting.toggle()
                if !isSelecting { selectedWorkIDs.removeAll() }
            }
        } label: {
            Text(isSelecting ? "完成" : "选择")
                .font(.subheadline.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wumind.works.selectToggle")
    }
}

private struct WuMindWorksRefreshButton: View {
    let isSyncing: Bool
    let onRefresh: () -> Void

    var body: some View {
        Button(action: onRefresh) {
            if isSyncing {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(isSyncing)
        .accessibilityLabel(isSyncing ? "正在刷新作品" : "刷新作品")
        .accessibilityIdentifier("wumind.works.refresh")
    }
}

private struct WuMindWorksFilterPillStripView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @Binding var selectedFilter: WuMindWorkType?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "全部", count: worksStore.works.count, type: nil)
                ForEach(WuMindWorkType.allCases) { type in
                    let count = worksStore.works(of: type).count
                    if count > 0 || selectedFilter == type {
                        filterPill(title: type.title, count: count, type: type)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterPill(title: String, count: Int, type: WuMindWorkType?) -> some View {
        let active = selectedFilter == type
        return Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedFilter = type
            }
        } label: {
            HStack(spacing: 4) {
                if let type {
                    Image(systemName: type.iconName)
                        .font(.caption2.weight(.semibold))
                }
                Text("\(title) \(count)")
                    .font(.caption.weight(active ? .semibold : .medium))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                active ? DS.Palette.accent : DS.Palette.surfaceSunken,
                in: Capsule()
            )
            .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct WuMindWorksFilterMenuView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @Binding var selectedFilter: WuMindWorkType?

    var body: some View {
        Menu {
            Picker("作品类型", selection: $selectedFilter) {
                Text("全部 (\(worksStore.works.count))").tag(nil as WuMindWorkType?)
                ForEach(WuMindWorkType.allCases) { type in
                    Text("\(type.title) (\(worksStore.works(of: type).count))").tag(Optional(type))
                }
            }
        } label: {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(selectedFilter?.title ?? "全部")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.medium))
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("筛选作品，\(selectedFilter?.title ?? "全部")")
        .accessibilityIdentifier("wumind.works.filter")
    }
}

private struct WuMindWorksMainListContentView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var wmStore: WuMindStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let isEmbedded: Bool
    let filteredWorks: [WuMindLocalWork]
    let searchText: String
    let isGridMode: Bool
    @Binding var selectedFilter: WuMindWorkType?
    @Binding var activeWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let isSelecting: Bool
    @Binding var selectedWorkIDs: Set<String>
    @Binding var confirmingBatchDelete: Bool
    let galleryNamespace: Namespace.ID
    let onContinueInChat: (WuMindLocalWork) -> Void
    let onRequestDelete: (WuMindLocalWork) -> Void

    private func toggleSelection(for id: String) {
        Haptics.tap()
        if selectedWorkIDs.contains(id) {
            selectedWorkIDs.remove(id)
        } else {
            selectedWorkIDs.insert(id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isEmbedded {
                HStack(spacing: DS.Space.xs) {
                    if !worksStore.works.isEmpty {
                        WuMindWorksFilterPillStripView(worksStore: worksStore, selectedFilter: $selectedFilter)
                    } else {
                        Spacer()
                    }
                    WuMindWorksFilterMenuView(worksStore: worksStore, selectedFilter: $selectedFilter)
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, 4)
            }
            if worksStore.pendingDeleteCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.slash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(worksStore.pendingDeleteError ?? "有 \(worksStore.pendingDeleteCount) 项已删作品待同步到云端，恢复联网将自动补发。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("补发删除") {
                        Task { await worksStore.flushPendingDeletes() }
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))
            }

            if let err = worksStore.lastSyncError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("云端同步提示：\(err)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("重试") {
                        Task { await worksStore.syncFromCloud(type: selectedFilter) }
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(worksStore.isSyncing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))
            }

            if filteredWorks.isEmpty {
                AppEmptyStateCard(
                    icon: selectedFilter?.iconName ?? "square.stack.3d.up",
                    title: searchText.isEmpty ? "暂无\(selectedFilter?.title ?? "")作品" : "未找到作品",
                    message: searchText.isEmpty ? "已保存的作品会显示在这里。" : "试试其他标题、提示词或模型名称。"
                )
                .padding(DS.Space.m)
                .frame(maxWidth: DS.readableWidth, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let gridCols = dynamicTypeSize.isAccessibilitySize ? 1 : (geo.size.width >= 760 ? 3 : 2)
                    ScrollView {
                        if isGridMode && !dynamicTypeSize.isAccessibilitySize {
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.s), count: gridCols),
                                spacing: DS.Space.s
                            ) {
                                ForEach(filteredWorks) { work in
                                    WuMindWorkGridCardView(
                                        work: work,
                                        worksStore: worksStore,
                                        isSelecting: isSelecting,
                                        selected: selectedWorkIDs.contains(work.id),
                                        galleryNamespace: galleryNamespace,
                                        onTap: {
                                            if isSelecting {
                                                toggleSelection(for: work.id)
                                            } else {
                                                activeWork = work
                                            }
                                        },
                                        onOpenDetail: { activeWork = work },
                                        onContinueInChat: { onContinueInChat(work) },
                                        onRequestDelete: { onRequestDelete(work) }
                                    )
                                }
                            }
                            .padding(.horizontal, isEmbedded ? 0 : DS.Space.m)
                            .padding(.vertical, DS.Space.s)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(filteredWorks) { work in
                                    WuMindWorkListCardView(
                                        work: work,
                                        worksStore: worksStore,
                                        wmStore: wmStore,
                                        isSelecting: isSelecting,
                                        selected: selectedWorkIDs.contains(work.id),
                                        refreshingWorkID: $refreshingWorkID,
                                        retryingUploadID: $retryingUploadID,
                                        onTap: {
                                            if isSelecting {
                                                toggleSelection(for: work.id)
                                            } else {
                                                activeWork = work
                                            }
                                        },
                                        onRequestDelete: { onRequestDelete(work) }
                                    )
                                }
                            }
                            .padding(.horizontal, isEmbedded ? 0 : DS.Space.m)
                            .padding(.vertical, DS.Space.s)
                            .frame(maxWidth: DS.readableWidth)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .refreshable {
                        await worksStore.syncFromCloud(type: selectedFilter)
                    }
                }
            }

            if isSelecting {
                WuMindWorksBatchSelectionBarView(
                    worksStore: worksStore,
                    wmStore: wmStore,
                    selectedWorkIDs: selectedWorkIDs,
                    onConfirmDelete: { confirmingBatchDelete = true }
                )
            }
        }
        .appBackground()
    }
}

private struct WuMindWorksBatchSelectionBarView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var wmStore: WuMindStore
    let selectedWorkIDs: Set<String>
    let onConfirmDelete: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Text("已选 \(selectedWorkIDs.count) 项")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if wmStore.hasGatewayURL {
                Button {
                    let ids = Array(selectedWorkIDs)
                    Task {
                        for id in ids {
                            await worksStore.retryAssetUpload(id: id)
                        }
                        ToastCenter.shared.show("已完成批量云端同步尝试", style: .success)
                    }
                } label: {
                    Label("同步云端", systemImage: "icloud.and.arrow.up")
                        .font(.footnote.weight(.semibold))
                }
                .disabled(selectedWorkIDs.isEmpty)
            }
            Button {
                let ids = Array(selectedWorkIDs)
                var saved = 0
                for id in ids {
                    guard let work = worksStore.works.first(where: { $0.id == id }),
                          work.workType == .image,
                          let url = worksStore.localAssetURL(for: work),
                          let data = try? Data(contentsOf: url),
                          let img = UIImage(data: data) else { continue }
                    UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                    saved += 1
                }
                ToastCenter.shared.show(saved > 0 ? "已保存 \(saved) 张图片到相册" : "所选项目中没有已下载的本机图片", style: saved > 0 ? .success : .info)
            } label: {
                Label("存相册", systemImage: "square.and.arrow.down")
                    .font(.footnote.weight(.semibold))
            }
            .disabled(selectedWorkIDs.isEmpty)
            Button(role: .destructive, action: onConfirmDelete) {
                Label("删除", systemImage: "trash")
                    .font(.footnote.weight(.semibold))
            }
            .disabled(selectedWorkIDs.isEmpty)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct WuMindWorkGridCardView: View {
    let work: WuMindLocalWork
    @ObservedObject var worksStore: WuMindWorksStore
    let isSelecting: Bool
    let selected: Bool
    let galleryNamespace: Namespace.ID
    let onTap: () -> Void
    let onOpenDetail: () -> Void
    let onContinueInChat: () -> Void
    let onRequestDelete: () -> Void

    var body: some View {
        let card = ZStack(alignment: .topTrailing) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(WuMindWorkVisualStyle.color(for: work.workType).opacity(0.12))
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                            .overlay {
                                if let img = worksStore.loadThumbnailImage(for: work) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    VStack(spacing: 6) {
                                        Image(systemName: work.workType.iconName)
                                            .font(.system(size: 28, weight: .semibold))
                                            .foregroundStyle(WuMindWorkVisualStyle.color(for: work.workType))
                                        if work.isInProgress {
                                            ProgressView(value: Double(max(5, work.progress)), total: 100)
                                                .tint(WuMindWorkVisualStyle.color(for: work.workType))
                                                .frame(width: 72)
                                        }
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        HStack(spacing: 4) {
                            Text(work.workType.title)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                            if work.versionNumber > 1 {
                                Text("v\(work.versionNumber)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color.indigo.opacity(0.85), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            Spacer(minLength: 4)
                            if isSelecting {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selected ? DS.Palette.accent : Color.white.opacity(0.85))
                                    .shadow(radius: 2)
                            }
                        }
                        .padding(8)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(work.title.isEmpty ? "未命名作品" : work.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            WuMindWorkStatusBadgeView(work: work)
                            Spacer(minLength: 2)
                            Text(work.updatedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                }
                .padding(6)
                .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(selected ? DS.Palette.accent : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 0.8)
                )
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("wumind.works.open.\(work.id)")

            if !isSelecting {
                Menu {
                    Button(action: onOpenDetail) {
                        Label("查看详情", systemImage: "eye")
                    }
                    Button(action: onContinueInChat) {
                        Label("带入对话继续改", systemImage: "sparkles")
                    }
                    if work.isCompleted, worksStore.localAssetURL(for: work) != nil {
                        Button {
                            Task { await worksStore.retryAssetUpload(id: work.id) }
                        } label: {
                            Label("重新同步原文件到云端", systemImage: "icloud.and.arrow.up")
                        }
                    }
                    Button(role: .destructive, action: onRequestDelete) {
                        Label("删除作品", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.62), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel("更多操作")
            }
        }
        .contextMenu {
            Button(action: onOpenDetail) {
                Label("查看详情", systemImage: "eye")
            }
            Button(action: onContinueInChat) {
                Label("带入对话继续改", systemImage: "sparkles")
            }
            if work.isCompleted, worksStore.localAssetURL(for: work) != nil {
                Button {
                    Task { await worksStore.retryAssetUpload(id: work.id) }
                } label: {
                    Label("重新同步原文件到云端", systemImage: "icloud.and.arrow.up")
                }
            }
            Button(role: .destructive, action: onRequestDelete) {
                Label("删除作品", systemImage: "trash")
            }
        }

        if #available(iOS 18.0, *) {
            card.matchedTransitionSource(id: work.id, in: galleryNamespace)
        } else {
            card
        }
    }
}

/// The queue and history share a row. Retry and query are siblings of the detail
/// button so touching either can never also open the detail sheet.
struct WuMindWorkListCardView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let work: WuMindLocalWork
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var wmStore: WuMindStore
    let isSelecting: Bool
    let selected: Bool
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let onTap: () -> Void
    let onRequestDelete: () -> Void

    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: DS.Space.xs) {
                Button(action: onTap) {
                    HStack(alignment: .top, spacing: DS.Space.s) {
                        if isSelecting {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected ? DS.Palette.accent : .secondary)
                        }
                        if !compact && !typeSize.isAccessibilitySize {
                            thumbnailBox.accessibilityHidden(true)
                        }
                        metadata
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.works.open.\(work.id)")

                if !isSelecting {
                    Menu {
                        Button(action: onTap) { Label("查看详情", systemImage: "eye") }
                        contextActions
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("更多操作")
                }
            }
            if !isSelecting { taskAction }
        }
        .padding(.vertical, DS.Space.s)
        .overlay(alignment: .bottom) { Divider() }
        .contextMenu { contextActions }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(work.title.isEmpty ? "未命名作品" : work.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            AppActionRow {
                Text(work.workType.title)
                if work.versionNumber > 1 { Text("v\(work.versionNumber)") }
                if let size = work.formattedAssetSize { Text(size) }
                WuMindWorkStatusBadgeView(work: work)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            if !work.modelID.isEmpty {
                Text("模型：\(work.modelID)").font(.caption).foregroundStyle(.secondary)
            }
            if let timing = work.timing, let summary = WuMindWorkVisualStyle.formatTimingSummary(timing) {
                Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.teal)
            }
            if work.isFailed || work.isStatusUnknown, let error = work.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(work.isStatusUnknown ? Color.orange : Color.red)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            }
            AppActionRow {
                Text(work.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                assetSyncBadge
            }
        }
    }

    @ViewBuilder
    private var contextActions: some View {
        if work.isCompleted, worksStore.localAssetURL(for: work) != nil {
            Button(action: retryUpload) {
                Label("重新同步原文件到云端", systemImage: "icloud.and.arrow.up")
            }
            .disabled(retryingUploadID != nil || !wmStore.hasGatewayURL)
        }
        Button(role: .destructive, action: onRequestDelete) {
            Label("删除作品", systemImage: "trash")
        }
    }

    private func retryUpload() {
        guard retryingUploadID == nil, wmStore.hasGatewayURL else { return }
        retryingUploadID = work.id
        Task {
            defer { retryingUploadID = nil }
            await worksStore.retryAssetUpload(id: work.id)
        }
    }

    @ViewBuilder
    private var taskAction: some View {
        if work.isCompleted,
           (work.resolvedAssetSyncState == .failed || work.resolvedAssetSyncState == .localOnly || work.resolvedAssetSyncState == .pendingUpload),
           worksStore.localAssetURL(for: work) != nil,
           wmStore.hasGatewayURL {
            Button(action: retryUpload) {
                Label(retryingUploadID == work.id ? "同步中…" :
                        (work.resolvedAssetSyncState == .pendingUpload ? "继续同步" : "重试同步"),
                      systemImage: "icloud.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .disabled(retryingUploadID != nil)
            .accessibilityIdentifier("wumind.works.retryUpload.\(work.id)")
        } else if work.isInProgress && work.canQueryVideo {
            Button {
                guard refreshingWorkID == nil else { return }
                refreshingWorkID = work.id
                Task {
                    defer { refreshingWorkID = nil }
                    _ = await worksStore.refreshInProgressVideoWork(work)
                }
            } label: {
                Label(refreshingWorkID == work.id ? "查询中…" : (work.isStatusUnknown ? "恢复查询" : "查询进度"),
                      systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .disabled(refreshingWorkID != nil)
            .accessibilityIdentifier("wumind.works.query.\(work.id)")
        }
    }

    @ViewBuilder
    private var assetSyncBadge: some View {
        let state = work.resolvedAssetSyncState
        switch state {
        case .synced:
            Label(state.badgeTitle, systemImage: "icloud.fill")
                .font(.caption2)
                .foregroundStyle(.blue)
        case .pendingUpload:
            Label(state.badgeTitle, systemImage: "icloud.and.arrow.up")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .uploading:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(state.badgeTitle)
                    .font(.caption2)
                    .foregroundStyle(.indigo)
            }
        case .failed:
            Label(state.badgeTitle, systemImage: "exclamationmark.icloud.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        case .storageUnconfigured:
            Label(state.badgeTitle, systemImage: "externaldrive.badge.exclamationmark")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .localOnly:
            Label(state.badgeTitle, systemImage: "internaldrive")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var thumbnailBox: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.tertiarySystemFill))
                .frame(width: 72, height: 72)
            if let img = worksStore.loadThumbnailImage(for: work) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Image(systemName: work.workType.iconName)
                    .font(.title2)
                    .foregroundStyle(WuMindWorkVisualStyle.color(for: work.workType))
            }
        }
    }
}

private struct WuMindWorkStatusBadgeView: View {
    let work: WuMindLocalWork

    var body: some View {
        let color: Color = work.isCompleted ? .green : (work.isFailed ? .red : .orange)
        Text(work.statusLabel)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

private enum WuMindWorkVisualStyle {
    static func color(for type: WuMindWorkType) -> Color {
        switch type {
        case .image: return .pink
        case .video: return .purple
        case .ppt: return .blue
        case .scene3d: return .teal
        case .document: return .orange
        case .code: return .mint
        }
    }

    static func formatTimingSummary(_ t: WuMindCloudWorkTiming) -> String? {
        var parts: [String] = []
        if let u = t.uploadPrepareMs, u > 0 { parts.append(String(format: "准备 %.1fs", Double(u) / 1000)) }
        if let g = t.gatewaySubmitMs, g > 0 { parts.append(String(format: "网关 %.1fs", Double(g) / 1000)) }
        if let s = t.upstreamGenerateMs, s > 0 { parts.append(String(format: "出图 %.1fs", Double(s) / 1000)) }
        if let d = t.displayRenderMs, d > 0 { parts.append(String(format: "显示 %.1fs", Double(d) / 1000)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Detail viewer for one saved work: shows thumbnail immediately, downloads full original on demand,
/// lists version history (`v1`, `v2`, ...), supports ShareLink export, reopen-to-edit, and manual Retry.
struct WuMindWorkDetailSheet: View {
    let work: WuMindLocalWork
    var onReopenPPT: ((WuMindPPTDeck, String) -> Void)? = nil
    var onReopenScene3D: ((String, String) -> Void)? = nil
    var onRetryWork: ((WuMindLocalWork) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @State private var currentWork: WuMindLocalWork
    @State private var loadedAssetURL: URL? = nil
    @State private var loadedProjectJSON: String? = nil
    @State private var previewImage: UIImage?
    @State private var previewPlayer: AVPlayer?
    @State private var loadedDeck: WuMindPPTDeck?
    @State private var pending: VersionRequest?
    @State private var loadError: String?
    @State private var showsAllVersions = false
    @State private var showingVersionCompare = false
    @State private var dramaTarget: ShotRoute?
    @State private var showingShotConfig = false

    private struct ShotRoute: Identifiable {
        let id: UUID
        let jobID: String?
    }
    @State private var confirmingDeleteWork = false
    @ScaledMetric(relativeTo: .body) private var versionWidth: CGFloat = 92

    private struct VersionRequest {
        enum Operation { case download, query }
        let id = UUID()
        let work: WuMindLocalWork
        let operation: Operation
    }

    init(
        work: WuMindLocalWork,
        onReopenPPT: ((WuMindPPTDeck, String) -> Void)? = nil,
        onReopenScene3D: ((String, String) -> Void)? = nil,
        onRetryWork: ((WuMindLocalWork) -> Void)? = nil
    ) {
        self.work = work
        self.onReopenPPT = onReopenPPT
        self.onReopenScene3D = onReopenScene3D
        self.onRetryWork = onRetryWork
        _currentWork = State(initialValue: work)
    }

    private var lineage: [WuMindLocalWork] {
        worksStore.versions(for: currentWork)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    workHeaderCard
                    if lineage.count > 1 { versionPicker }
                    previewArea
                    actionButtons
                    if let loadError {
                        Text(loadError).font(DS.Font.body).foregroundStyle(DS.Palette.danger)
                    }
                    if !currentWork.prompt.isEmpty {
                        AppSectionCard(title: "提示词") {
                            Text(currentWork.prompt)
                                .font(DS.Font.body)
                                .foregroundStyle(.primary.opacity(0.92))
                                .textSelection(.enabled)
                        }
                    }
                    if currentWork.localMediaReceipt != nil || currentWork.ownClipReceipt != nil {
                        YongWorkCostView(work: currentWork)
                    }
                    AppSectionCard(title: "文件信息") {
                        LabeledContent("同步状态", value: currentWork.resolvedAssetSyncState.badgeTitle)
                        if let size = currentWork.formattedAssetSize {
                            LabeledContent("文件大小", value: size)
                        }
                        if !currentWork.modelID.isEmpty {
                            LabeledContent("模型", value: currentWork.modelID)
                        }
                        LabeledContent("账号", value: currentWork.ownerID)
                        if let error = currentWork.lastAssetUploadError, !error.isEmpty {
                            Text("同步说明：\(error)").font(DS.Font.caption).foregroundStyle(.secondary)
                        }
                        if !currentWork.params.isEmpty {
                            DisclosureGroup("生成参数") {
                                VStack(alignment: .leading, spacing: DS.Space.xs) {
                                    ForEach(currentWork.params.keys.sorted(), id: \.self) { key in
                                        LabeledContent(key, value: currentWork.params[key] ?? "")
                                    }
                                }
                                .font(DS.Font.caption)
                                .textSelection(.enabled)
                            }
                        }
                    }

                    Button(role: .destructive) {
                        confirmingDeleteWork = true
                    } label: {
                        Label("删除此作品", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                            .background(WuMindStudioTheme.dangerSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(WuMindStudioTheme.dangerBorder, lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .accessibilityIdentifier("wumind.works.detail.delete")
                }
                .frame(maxWidth: DS.readableWidth)
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity)
            }
            .appBackground()
            .hidesFloatingTabBar()
            .navigationTitle("作品详情 v\(currentWork.versionNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        confirmingDeleteWork = true
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                    }
                    .accessibilityLabel("删除此作品")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog(
                "删除此作品？",
                isPresented: $confirmingDeleteWork,
                titleVisibility: .visible
            ) {
                Button("删除当前版本 v\(currentWork.versionNumber)", role: .destructive) {
                    worksStore.deleteWork(id: currentWork.id)
                    dismiss()
                }
                if lineage.count > 1 {
                    Button("删除全部 \(lineage.count) 个版本", role: .destructive) {
                        for item in lineage {
                            worksStore.deleteWork(id: item.id)
                        }
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后本地文件将立即移除，并同步向云端提交删除请求。")
            }
            .sheet(item: $dramaTarget) { route in
                WuMindShotDetailStudioSheet(initialShotID: route.id, showingAPIConfig: $showingShotConfig,
                                           initialJobID: route.jobID)
            }
            .sheet(isPresented: $showingVersionCompare) {
                WuMindWorkVersionCompareSheet(versions: lineage, initialRightID: currentWork.id)
            }
            .onAppear {
                if let live = worksStore.works.first(where: { $0.id == currentWork.id }) {
                    selectVersion(live)
                } else {
                    selectVersion(currentWork)
                }
            }
            .onDisappear {
                pending = nil
                previewPlayer?.pause()
            }
            .onChange(of: worksStore.works) { updatedWorks in
                if let live = updatedWorks.first(where: { $0.id == currentWork.id }),
                   live != currentWork {
                    currentWork = live
                }
            }
            .onChange(of: worksStore.activeOwnerID) { owner in
                if owner != currentWork.ownerID {
                    dramaTarget = nil
                    pending = nil
                    dismiss()
                }
            }
            .task(id: pending?.id) { [pending] in
                if let pending { await perform(pending) }
            }
        }
    }

    private var workHeaderCard: some View {
        let accent = WuMindWorkVisualStyle.color(for: currentWork.workType)
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top, spacing: DS.Space.s) {
                IconBadge(icon: currentWork.workType.iconName, color: accent, size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text(currentWork.title.isEmpty ? "未命名作品" : currentWork.title)
                        .font(DS.Font.title)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("wumind.work.title")
                    HStack(spacing: 6) {
                        Text(currentWork.workType.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(DS.Palette.glass, in: Capsule())
                        WuMindWorkStatusBadgeView(work: currentWork)
                        if let size = currentWork.formattedAssetSize {
                            Text(size)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if currentWork.params["shotID"] != nil, currentWork.videoSubmission != nil, !currentWork.isFailed {
                Text("打开原分镜后可查询这一镜。恢复时保留已剪辑版本。")
                    .font(DS.Font.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = currentWork.errorMessage, !error.isEmpty {
                Text(error)
                    .font(DS.Font.caption)
                    .foregroundStyle(currentWork.isFailed ? DS.Palette.danger : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: DS.Space.m)
    }

    private var versionPicker: some View {
        let versions = lineage
        var visible = Array(versions.prefix(3))
        if !visible.contains(where: { $0.id == currentWork.id }), !visible.isEmpty {
            visible[visible.count - 1] = currentWork
        }
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Text("版本").font(DS.Font.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    Haptics.tap()
                    showingVersionCompare = true
                } label: {
                    Label("对比版本", systemImage: "rectangle.split.2x1")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("wumind.work.compareVersions")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: versionWidth), spacing: DS.Space.xs)],
                      alignment: .leading, spacing: DS.Space.xs) {
                ForEach(showsAllVersions ? versions : visible) { version in
                    let selected = version.id == currentWork.id
                    let time = version.updatedAt.formatted(date: .omitted, time: .shortened)
                    Button { if !selected { selectVersion(version) } } label: {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            HStack {
                                Text("v\(version.versionNumber)").font(DS.Font.headline)
                                if selected { Image(systemName: "checkmark") }
                            }
                            Text(time).font(DS.Font.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, DS.Space.s)
                        .padding(.vertical, DS.Space.xs)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(selected ? DS.Palette.accentSoft : WuMindStudioTheme.cinemaSurface,
                                    in: RoundedRectangle(cornerRadius: DS.Radius.m))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("v\(version.versionNumber) · \(time)")
                    .accessibilityIdentifier("wumind.work.version.\(version.versionNumber)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if versions.count > 3 {
                Button(showsAllVersions ? "收起版本" : "查看全部 \(versions.count) 个版本") {
                    showsAllVersions.toggle()
                }
                .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        if let previewPlayer {
            VideoPlayer(player: previewPlayer)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [DS.Palette.rimTop, DS.Palette.rimBottom], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.85
                        )
                )
        } else if let previewImage {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: currentWork.workType == .image ? nil : 200)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [DS.Palette.rimTop, DS.Palette.rimBottom], startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.85
                            )
                    )
                    .shadow(color: Color.black.opacity(0.24), radius: 12, y: 4)
                    .accessibilityLabel("\(currentWork.title)，版本 \(currentWork.versionNumber) 预览")
                if currentWork.workType == .image && currentWork.hasRemoteAsset && loadedAssetURL == nil {
                    Text("正在显示缩略图").font(DS.Font.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var actionButtons: some View {
        let workID = currentWork.id
        let canRetry = currentWork.isFailed && onRetryWork != nil
        let canQuery = currentWork.isInProgress && currentWork.canQueryVideo
        let canEdit = (loadedDeck != nil && onReopenPPT != nil)
            || (currentWork.workType == .scene3d && loadedProjectJSON != nil && onReopenScene3D != nil)
        let needsDownload = (currentWork.hasRemoteAsset && loadedAssetURL == nil)
            || (currentWork.hasRemoteProject && loadedProjectJSON == nil)
        let ready = !canRetry && !canQuery
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            if currentWork.workType == .video, currentWork.params["shotID"] != nil, currentWork.params["dramaProjectID"] != nil {
                detailButton("打开短剧原分镜", icon: "film", primary: !canQuery && !canRetry) {
                    do {
                        let id = try WuMindShortDramaStore.shared.openSourceShot(for: currentWork)
                        previewPlayer?.pause()
                        loadError = nil
                        dramaTarget = ShotRoute(id: id, jobID: currentWork.upstreamJobID)
                    } catch { loadError = error.localizedDescription }
                }
                .disabled(pending != nil)
                .accessibilityIdentifier("wumind.works.detail.openSourceShot")
            }
            if canQuery {
                detailButton("查询原任务进度", icon: "arrow.triangle.2.circlepath", primary: true,
                             loading: pending?.operation == .query) { begin(.query) }
                    .disabled(pending != nil)
            }
            if canRetry, let onRetryWork {
                detailButton("返回工具重试", icon: "arrow.clockwise", primary: true) {
                    onRetryWork(currentWork)
                }
            }
            if let deck = loadedDeck, let onReopenPPT {
                detailButton("在 PPT 工坊继续编辑（将存为新版本）", icon: "pencil", primary: ready) {
                    if currentWork.id == workID { onReopenPPT(deck, workID) }
                }
            }
            if currentWork.workType == .scene3d, let json = loadedProjectJSON, let onReopenScene3D {
                detailButton("在 3D 工坊继续编辑（将存为新版本）", icon: "cube", primary: ready) {
                    if currentWork.id == workID { onReopenScene3D(json, workID) }
                }
            }
            if needsDownload {
                detailButton("下载原文件与工程", icon: "icloud.and.arrow.down", primary: ready && !canEdit,
                             loading: pending?.operation == .download) { begin(.download) }
                    .disabled(pending != nil)
            }
            if let url = loadedAssetURL {
                ShareLink(item: url) { Label("导出 / 分享原文件", systemImage: "square.and.arrow.up") }
                    .buttonStyle(DSButtonStyle(kind: ready && !canEdit && !needsDownload ? .primary : .secondary,
                                               fullWidth: true))
            }
            detailButton("带入对话继续改", icon: "sparkles", primary: false) {
                let promptBody = currentWork.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = currentWork.title.isEmpty ? currentWork.workType.title : currentWork.title
                let draft = "请基于我之前的\(currentWork.workType.title)作品「\(title)」（v\(currentWork.versionNumber)）继续优化迭代：\n原提示词：\(promptBody.isEmpty ? "（无）" : promptBody)\n\n本轮修改需求："
                WuMindStore.shared.handoffPromptToWuMind(draft)
                dismiss()
            }
            .accessibilityIdentifier("wumind.work.continueInChat")
        }
    }

    private func detailButton(_ title: String, icon: String, primary: Bool,
                              loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Space.xs) {
                if loading { ProgressView().controlSize(.small) }
                else { Image(systemName: icon) }
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(DSButtonStyle(kind: primary ? .primary : .secondary, fullWidth: true))
        .accessibilityLabel(title)
    }

    private func selectVersion(_ version: WuMindLocalWork) {
        pending = nil
        loadError = nil
        currentWork = version
        showFiles(asset: worksStore.localAssetURL(for: version),
                  project: worksStore.loadLocalProjectJSON(for: version))
    }

    private func showFiles(asset: URL?, project: String?) {
        if currentWork.workType == .video, let asset {
            if loadedAssetURL != asset || previewPlayer == nil {
                previewPlayer?.pause()
                previewPlayer = AVPlayer(url: asset)
            }
            previewImage = nil
        } else {
            previewPlayer?.pause()
            previewPlayer = nil
            if currentWork.workType == .image, let asset, let original = UIImage(contentsOfFile: asset.path) {
                previewImage = original
            } else {
                previewImage = worksStore.loadThumbnailImage(for: currentWork)
            }
        }
        loadedAssetURL = asset
        loadedProjectJSON = project
        if currentWork.workType == .ppt, let project {
            loadedDeck = try? JSONDecoder().decode(WuMindPPTDeck.self, from: Data(project.utf8))
        } else {
            loadedDeck = nil
        }
    }

    private func begin(_ operation: VersionRequest.Operation) {
        guard pending == nil else { return }
        loadError = nil
        pending = VersionRequest(work: currentWork, operation: operation)
    }

    private func isCurrent(_ request: VersionRequest) -> Bool {
        !Task.isCancelled && pending?.id == request.id && currentWork.id == request.work.id
            && currentWork.ownerID == request.work.ownerID && worksStore.currentOwnerID == request.work.ownerID
    }

    @MainActor
    private func perform(_ request: VersionRequest) async {
        defer { if pending?.id == request.id { pending = nil } }
        guard isCurrent(request) else { return }
        switch request.operation {
        case .download:
            do {
                let files = try await worksStore.fetchFullOriginalIfNeeded(for: request.work)
                guard isCurrent(request) else { return }
                if let saved = worksStore.works.first(where: { $0.id == request.work.id && $0.ownerID == request.work.ownerID }) {
                    currentWork = saved
                }
                showFiles(asset: files.assetURL, project: files.projectJSON)
                if (request.work.hasRemoteAsset && files.assetURL == nil)
                    || (request.work.hasRemoteProject && files.projectJSON == nil) {
                    loadError = "未能取回此版本的全部文件，请检查连接后重试。"
                }
            } catch {
                guard isCurrent(request) else { return }
                loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        case .query:
            let updated = await worksStore.refreshInProgressVideoWork(request.work)
            guard isCurrent(request) else { return }
            guard let updated, updated.ownerID == request.work.ownerID,
                  updated.id == request.work.id || (request.work.videoSubmission != nil && updated.videoSubmission == request.work.videoSubmission) else {
                loadError = "未能取得此版本的任务进度，请稍后再次查询。"
                return
            }
            selectVersion(updated)
        }
    }
}

/// Interactive side-by-side & split-slider version comparator for saved work lineages (`v1` vs `v2`, ...).
struct WuMindWorkVersionCompareSheet: View {
    let versions: [WuMindLocalWork]
    let initialRightID: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @State private var leftID: String
    @State private var rightID: String
    @Environment(\.dynamicTypeSize) private var compareTextSize
    @State private var splitRatio: Double = 0.5

    init(versions: [WuMindLocalWork], initialRightID: String) {
        self.versions = versions
        self.initialRightID = initialRightID
        let sorted = versions.sorted { $0.versionNumber < $1.versionNumber }
        let right = sorted.first(where: { $0.id == initialRightID }) ?? sorted.last
        let left = sorted.last(where: { $0.id != right?.id && $0.versionNumber < (right?.versionNumber ?? Int.max) })
            ?? sorted.first(where: { $0.id != right?.id })
            ?? sorted.first
        _leftID = State(initialValue: left?.id ?? initialRightID)
        _rightID = State(initialValue: right?.id ?? initialRightID)
    }

    private var sortedVersions: [WuMindLocalWork] {
        versions.sorted { $0.versionNumber < $1.versionNumber }
    }

    private var leftWork: WuMindLocalWork? {
        sortedVersions.first(where: { $0.id == leftID }) ?? sortedVersions.first
    }

    private var rightWork: WuMindLocalWork? {
        sortedVersions.first(where: { $0.id == rightID }) ?? sortedVersions.last
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    selectorRow
                    if let left = leftWork, let right = rightWork {
                        if left.id == right.id {
                            Label("当前是同一版本，请在上方切换其中一项。", systemImage: "info.circle")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        visualCompareCard(left: left, right: right)
                        metadataCompareCard(left: left, right: right)
                    }
                }
                .frame(maxWidth: DS.readableWidth)
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity)
            }
            .appBackground()
            .navigationTitle("版本对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var selectorRow: some View {
        let stack = compareTextSize > .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        return stack {
            versionMenu(title: "基准版本", selection: $leftID, idPrefix: "left")
            Image(systemName: compareTextSize > .xLarge ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            versionMenu(title: "对比版本", selection: $rightID, idPrefix: "right")
        }
    }

    private func versionMenu(title: String, selection: Binding<String>, idPrefix: String) -> some View {
        let current = sortedVersions.first(where: { $0.id == selection.wrappedValue })
        return Menu {
            ForEach(sortedVersions) { ver in
                Button {
                    selection.wrappedValue = ver.id
                } label: {
                    let label = "v\(ver.versionNumber) · \(ver.updatedAt.formatted(date: .abbreviated, time: .shortened))"
                    if ver.id == selection.wrappedValue {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text("v\(current?.versionNumber ?? 1)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, DS.Space.s)
            .padding(.vertical, DS.Space.xs)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
        }
        .accessibilityLabel("\(title)，当前 v\(current?.versionNumber ?? 1)")
        .accessibilityIdentifier("wumind.work.compare.\(idPrefix)")
    }

    @ViewBuilder
    private func visualCompareCard(left: WuMindLocalWork, right: WuMindLocalWork) -> some View {
        let leftImg = bestPreviewImage(for: left)
        let rightImg = bestPreviewImage(for: right)
        if let leftImg, let rightImg {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let cutX = max(8, min(w - 8, w * splitRatio))
                    ZStack(alignment: .leading) {
                        Image(uiImage: rightImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()

                        Image(uiImage: leftImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: cutX)
                            }

                        Rectangle()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 2, height: geo.size.height)
                            .shadow(color: .black.opacity(0.35), radius: 2)
                            .offset(x: cutX - 1)

                        Circle()
                            .fill(Color.white)
                            .frame(width: 28, height: 28)
                            .overlay(
                                Image(systemName: "chevron.left.chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.black)
                            )
                            .shadow(color: .black.opacity(0.28), radius: 4, y: 1)
                            .offset(x: cutX - 14)

                        VStack {
                            HStack {
                                versionPill("v\(left.versionNumber)")
                                Spacer()
                                versionPill("v\(right.versionNumber)")
                            }
                            .padding(DS.Space.s)
                            Spacer()
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                splitRatio = min(max(0.05, value.location.x / w), 0.95)
                            }
                    )
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                .accessibilityElement(children: .ignore)
                .privacySensitive()
                .accessibilityLabel("版本对比预览，左 v\(left.versionNumber)，右 v\(right.versionNumber)")

                HStack(spacing: DS.Space.s) {
                    Text("v\(left.versionNumber)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Slider(value: $splitRatio, in: 0.05...0.95)
                        .accessibilityLabel("拖动对比滑块")
                        .accessibilityValue("基准画面占 \(Int((splitRatio * 100).rounded()))%")
                    Text("v\(right.versionNumber)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func versionPill(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.62), in: Capsule())
    }

    private func metadataCompareCard(left: WuMindLocalWork, right: WuMindLocalWork) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            AppSectionCard(title: "v\(left.versionNumber) · 基准") {
                versionDetailBlock(left)
            }
            AppSectionCard(title: "v\(right.versionNumber) · 对比") {
                versionDetailBlock(right)
            }
        }
    }

    @ViewBuilder
    private func versionDetailBlock(_ work: WuMindLocalWork) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                Text(work.statusLabel).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                Spacer()
                Text(work.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !work.modelID.isEmpty {
                LabeledContent("模型", value: work.modelID)
                    .font(.caption)
            }
            if let size = work.formattedAssetSize {
                LabeledContent("大小", value: size)
                    .font(.caption)
            }
            if !work.prompt.isEmpty {
                Text(work.prompt)
                    .privacySensitive()
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private func bestPreviewImage(for work: WuMindLocalWork) -> UIImage? {
        if work.workType == .image,
           let url = worksStore.localAssetURL(for: work),
           let full = UIImage(contentsOfFile: url.path) {
            return full
        }
        return worksStore.loadThumbnailImage(for: work)
    }
}

private struct YongWorkCostView: View {
    let work: WuMindLocalWork
    private func currency(_ value: Double) -> String {
        String(format: "¥%.4f", value)
    }

    var body: some View {
        AppSectionCard(title: "任务与费用") {
            if let route = work.ownClipReceipt {
                LabeledContent("自有通道", value: route.provider)
                Text("由服务商直接结算，请按原任务号核对账单。").font(.footnote).foregroundStyle(.secondary)
            } else if let receipt = work.localMediaReceipt {
                LabeledContent("通道", value: "Yong 内置")
                if let est = receipt.estimate { LabeledContent("提交估价", value: currency(est)) }
                if let amount = receipt.reserved { LabeledContent("预留金额", value: currency(amount)) }
                if let amount = receipt.released { LabeledContent("释放金额", value: currency(amount)) }
                if let fee = receipt.settled {
                    LabeledContent("网关结算", value: receipt.exempt == true ? "免扣费" : currency(fee))
                } else {
                    Text("尚无结算回执，请以账单为准。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            LabeledContent("原任务", value: work.upstreamJobID ?? work.id).textSelection(.enabled)
        }
    }
}
