import SwiftUI

extension WuMindWorkType {
    /// Return to the editor only. Retrying a paid job requires a new user action.
    var editorDestination: WuMindWorkspaceView.ToolboxDestination {
        switch self {
        case .image: return .image
        case .video: return .video
        case .ppt: return .ppt
        case .scene3d: return .spatial3d
        case .document: return .tender
        case .code: return .code
        }
    }
}

/// Unified WUMIND Workbench（「工作台」）:
/// Consolidates multi-step creative workflows (PPT, 3D, Image, Video, Tender, Code, Agent OS),
/// live background task tracking (queued / in_progress / completed / failed),
/// and direct shortcuts to Projects, Schedules, Plugins, and Wallet.
struct WuMindWorkbenchView: View {
    @ObservedObject var store: WuMindStore
    @ObservedObject private var worksStore = WuMindWorksStore.shared

    let elevatedSurface: Color
    let subtleBorder: Color
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenWallet: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenSettings: () -> Void
    let onSwitchToWorks: () -> Void
    let onStartDeepResearch: () -> Void
    var onOpenConversation: ((UUID) -> Void)? = nil
    var onSelectDrama: (() -> Void)? = nil

    fileprivate enum TaskStatusFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case active = "进行中"
        case completed = "已完成"
        case failed = "失败"
        var id: String { rawValue }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var toolIconSize: CGFloat = 23
    @Environment(\.openGamesWorkspace) private var openGamesWorkspace
    @State private var toolQuery = ""
    @FocusState private var searchFocused: Bool
    @State private var showPipelines = false
    @State private var showRecipes = false
    @State private var showQueue = false
    @State private var showManagement = false
    @State private var showingGlobalSearch = false
    @State private var statusFilter: TaskStatusFilter = .all
    @State private var selectedDetailWork: WuMindLocalWork? = nil
    @State private var pendingDeleteWork: WuMindLocalWork? = nil
    @State private var refreshingWorkID: String? = nil
    @State private var retryingUploadID: String? = nil

    private var filteredTasks: [WuMindLocalWork] {
        let all = worksStore.works
        switch statusFilter {
        case .all: return all
        case .active: return all.filter(\.isInProgress)
        case .completed: return all.filter(\.isCompleted)
        case .failed: return all.filter(\.isFailed)
        }
    }

    private var completedCount: Int { worksStore.works.filter(\.isCompleted).count }
    private var failedCount: Int { worksStore.works.filter(\.isFailed).count }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let narrowCards = geometry.size.width < 340 || (geometry.size.width < 460 && dynamicTypeSize > .xLarge)
            let columns = dynamicTypeSize.isAccessibilitySize || narrowCards ? 1 : (geometry.size.width >= 940 ? 3 : 2)
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            // Let the header scroll away when large type or the keyboard leaves little room.
            let pinHeader = geometry.size.height >= 380 && !dynamicTypeSize.isAccessibilitySize
            // Keep the toolbar outside the scroll view's accessibility container.
            // In compact height the inline header remains reachable by scrolling.
            VStack(spacing: 0) {
                if pinHeader {
                    header
                        .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
                        .padding(.vertical, 8)
                        .frame(maxWidth: 1080)
                        .frame(maxWidth: .infinity)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: WuMindStudioTheme.Layout.space3) {
                        if !pinHeader { header }
                        WuMindWorkbenchSearchBarView(toolQuery: $toolQuery, searchFocused: $searchFocused)
                        let results = matchedDirectoryEntries
                        if !searchTerm.isEmpty && !results.isEmpty {
                            Text("找到 \(results.count) 项").font(.footnote).foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                        }
                        layout {
                            WuMindWorkbenchDirectoryView(
                                matches: results,
                                columns: columns,
                                toolIconSize: toolIconSize,
                                dynamicTypeSize: dynamicTypeSize,
                                elevatedSurface: WuMindStudioTheme.cinemaSurface,
                                subtleBorder: WuMindStudioTheme.cinemaBorder,
                                onDismissSearchFocus: { searchFocused = false }
                            )
                            if searchTerm.isEmpty {
                                recentActivity
                                    .frame(width: wide ? 260 : nil)
                            }
                        }
                    }
                    .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 1080)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await worksStore.syncFromCloud() }
                .accessibilityIdentifier("wumind.workbench.scroll")
            }
            .background(WuMindStudioTheme.cinemaBG)
        }
        .sheet(isPresented: $showingGlobalSearch) {
            WuMindGlobalSearchSheet(
                store: store,
                onOpenConversation: { id in
                    onOpenConversation?(id)
                },
                onOpenWork: { work in
                    selectedDetailWork = work
                },
                onOpenWorkLog: {
                    AppDelegate.pendingRoute = "workLog"
                    NotificationCenter.default.post(name: .openRoute, object: nil)
                }
            )
        }
        .sheet(item: $selectedDetailWork) { work in
            WuMindWorkDetailSheet(
                work: work,
                onReopenPPT: { deck, workID in
                    selectedDetailWork = nil
                    WuMindPPTWorkflowStore.shared.loadExternalDeck(deck, workID: workID)
                    onOpenTool(.ppt)
                },
                onReopenScene3D: { json, workID in
                    selectedDetailWork = nil
                    WuMindSpatial3DStore.shared.openProjectJSON(json, linkedWorkID: workID)
                    onOpenTool(.spatial3d)
                },
                onRetryWork: { failed in
                    selectedDetailWork = nil
                    onOpenTool(failed.workType.editorDestination)
                }
            )
        }
        .confirmationDialog(
            "删除「\((pendingDeleteWork?.title.isEmpty == false ? pendingDeleteWork?.title : pendingDeleteWork?.workType.title) ?? "此创作")」？",
            isPresented: Binding(
                get: { pendingDeleteWork != nil },
                set: { if !$0 { pendingDeleteWork = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除此创作", role: .destructive) {
                if let target = pendingDeleteWork {
                    worksStore.deleteWork(id: target.id)
                }
                pendingDeleteWork = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后本地文件将立即移除，并同步向云端提交删除请求。")
        }
        .task {
            worksStore.reloadForCurrentAccount()
            await worksStore.syncFromCloud()
        }
    }

    private var header: some View {
        WuMindWorkbenchHeaderRowView(
            games: matchingGame == nil ? gamesShortcut : nil,
            onDismissSearchFocus: { searchFocused = false },
            onOpenGlobalSearch: { searchFocused = false; showingGlobalSearch = true },
            onOpenSettings: { searchFocused = false; onOpenSettings() }
        )
    }

    private var recentActivity: some View {
        let running = worksStore.works.filter(\.isInProgress)
        return VStack(alignment: .leading, spacing: DS.Space.m) {
            if let latest = worksStore.works.first {
                WuMindWorkbenchLatestWorkRow(
                    latest: latest,
                    selectedDetailWork: $selectedDetailWork,
                    pendingDeleteWork: $pendingDeleteWork
                )
            } else {
                Button(action: onSwitchToWorks) {
                    Label("查看作品与历史版本", systemImage: "tray")
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.workbench.latest")
            }

            if !running.isEmpty {
                WuMindWorkbenchActiveJobsStripView(
                    running: running,
                    elevatedSurface: WuMindStudioTheme.cinemaSurface,
                    onSelectWork: { selectedDetailWork = $0 }
                )
            }

            WuMindWorkbenchActivityPanelView(
                store: store,
                worksStore: worksStore,
                elevatedSurface: WuMindStudioTheme.cinemaSurface,
                subtleBorder: WuMindStudioTheme.cinemaBorder,
                toolIconSize: toolIconSize,
                dynamicTypeSize: dynamicTypeSize,
                managementEntries: showManagement ? managementEntries : [],
                filteredTasks: showQueue ? filteredTasks : [],
                activeCount: running.count,
                completedCount: showQueue ? completedCount : 0,
                failedCount: showQueue ? failedCount : 0,
                showRecipes: $showRecipes,
                showPipelines: $showPipelines,
                showQueue: $showQueue,
                showManagement: $showManagement,
                statusFilter: $statusFilter,
                selectedDetailWork: $selectedDetailWork,
                pendingDeleteWork: $pendingDeleteWork,
                refreshingWorkID: $refreshingWorkID,
                retryingUploadID: $retryingUploadID,
                onOpenTool: onOpenTool,
                onSwitchToWorks: onSwitchToWorks,
                onDismissSearchFocus: { searchFocused = false }
            )
        }
    }

    private var searchTerm: String {
        toolQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchedDirectoryEntries: [StudioEntry] {
        guard !searchTerm.isEmpty else { return studioEntries }
        var matches = (studioEntries + managementEntries).filter { $0.matches(searchTerm) }
        if let matchingGame { matches.insert(matchingGame, at: 0) }
        return matches
    }

    fileprivate struct StudioEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let keywords: String
        let action: () -> Void

        func matches(_ term: String) -> Bool {
            (title + " " + subtitle + " " + keywords).localizedCaseInsensitiveContains(term)
        }
    }

    private var gamesShortcut: StudioEntry? {
        guard let openGamesWorkspace else { return nil }
        return .init(id: "wumind.quick.games", title: "游戏", subtitle: "", icon: "gamecontroller.fill",
                     tint: WuMindStudioTheme.accent, keywords: "小游戏 休闲 勇者乱斗 星了个星 games", action: openGamesWorkspace)
    }

    // If the query matches, move the shortcut into the first result instead of showing it twice.
    private var matchingGame: StudioEntry? {
        guard !searchTerm.isEmpty, let gamesShortcut, gamesShortcut.matches(searchTerm) else { return nil }
        return gamesShortcut
    }

    private var studioEntries: [StudioEntry] {
        // The directory owns all ten tool destinations. Shortcuts retain their
        // position beside the associated tool, including when searching.
        var entries: [StudioEntry] = []
        for link in WuMindStudioLink.all {
            entries.append(.init(id: link.workbenchID, title: link.compactTitle, subtitle: link.title,
                                 icon: link.icon, tint: WuMindStudioTheme.cinemaTextPrimary, keywords: link.keywords) {
                onOpenTool(link.destination)
            })
            if link.destination == .video, let onSelectDrama {
                entries.append(.init(id: "wumind.quick.drama", title: "短剧", subtitle: "", icon: "film",
                                     tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "短剧 分镜 剪辑", action: onSelectDrama))
            }
            if link.destination == .code {
                entries.append(.init(id: "wumind.quick.web", title: "网页", subtitle: "", icon: "globe",
                                     tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "网页 前端 应用") { onOpenTool(.code) })
            }
        }
        return entries
    }

    private var managementEntries: [StudioEntry] {
        [
            .init(id: "wumind.quick.research", title: "深度调研", subtitle: "联网检索并核验多源原文", icon: "globe", tint: .blue, keywords: "搜索 核验 联网", action: onStartDeepResearch),
            .init(id: "wumind.quick.plugins", title: "插件", subtitle: "GitHub 与对话内连接器", icon: "puzzlepiece.extension", tint: .purple, keywords: "连接器 GitHub", action: onOpenInChatConnectors),
            .init(id: "ai.providers.open", title: "全部工具", subtitle: "查看所有内置创作工坊", icon: "square.grid.2x2", tint: .indigo, keywords: "工坊 工具") { onOpenTool(.hub) },
            .init(id: "wumind.dock.projects", title: "项目空间", subtitle: "专属知识库与指令上下文", icon: "folder", tint: .orange, keywords: "知识库 项目", action: onOpenProjects),
            .init(id: "wumind.dock.schedules", title: "定时任务", subtitle: "锁屏云端定时巡检与简报", icon: "clock", tint: .teal, keywords: "提醒 日程", action: onOpenSchedules),
            .init(id: "wumind.dock.models", title: "模型与密钥", subtitle: "内置通道与自有 API Key", icon: "cpu", tint: .indigo, keywords: "API Key", action: onOpenModelHub),
            .init(id: "wumind.wallet.open", title: "钱包", subtitle: "余额明细、流量包与兑换码", icon: "wallet.bifold", tint: .green, keywords: "计费 充值 余额", action: onOpenWallet),
            .init(id: "wumind.dock.skills", title: "技能", subtitle: "自定义智能体角色模板", icon: "bolt", tint: .yellow, keywords: "智能体 自定义", action: onOpenSkills),
            .init(id: "wumind.dock.works", title: "作品", subtitle: "全部生成资产与版本历史", icon: "tray", tint: .pink, keywords: "历史 文件", action: onSwitchToWorks),
        ]
    }

}

private struct WuMindWorkbenchLatestWorkRow: View {
    let latest: WuMindLocalWork
    @Binding var selectedDetailWork: WuMindLocalWork?
    @Binding var pendingDeleteWork: WuMindLocalWork?

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                selectedDetailWork = latest
            } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(WuMindStudioTheme.cinemaElevated)
                        .frame(width: 44, height: 44)
                        .overlay(
                            Image(systemName: latest.workType.iconName)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("最近作品")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        Text(latest.title.isEmpty ? latest.workType.title : latest.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("wumind.workbench.latest")

            Menu {
                Button {
                    selectedDetailWork = latest
                } label: {
                    Label("查看详情", systemImage: "eye")
                }
                Button(role: .destructive) {
                    pendingDeleteWork = latest
                } label: {
                    Label("删除此创作", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    .frame(width: 44, height: 44)
                    .background(WuMindStudioTheme.cinemaElevated, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多操作")
        }
        .yongObsidianCard(cornerRadius: WuMindStudioTheme.Layout.cardRadius, padding: 14)
        .contextMenu {
            Button {
                selectedDetailWork = latest
            } label: {
                Label("查看详情", systemImage: "eye")
            }
            Button(role: .destructive) {
                pendingDeleteWork = latest
            } label: {
                Label("删除此创作", systemImage: "trash")
            }
        }
    }
}

private struct WuMindWorkbenchHeaderRowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let games: WuMindWorkbenchView.StudioEntry?
    let onDismissSearchFocus: () -> Void
    let onOpenGlobalSearch: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                heading
                Spacer(minLength: 0)
                actions
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                actions
            }
        }
    }

    private var heading: some View {
        Text("工作台")
            .font(.title2.weight(.semibold))
            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if let games {
                Button {
                    Haptics.tap()
                    onDismissSearchFocus()
                    games.action()
                } label: {
                    HStack(spacing: 6) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: games.icon).accessibilityHidden(true)
                        }
                        Text(games.title)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(games.tint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(games.tint.opacity(0.10), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(games.id)
            }
            Button(action: onOpenGlobalSearch) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全局检索")
            .accessibilityIdentifier("wumind.workbench.globalSearch")
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            .accessibilityIdentifier("wumind.workbench.settings")
        }
    }
}

private struct WuMindWorkbenchSearchBarView: View {
    @Binding var toolQuery: String
    var searchFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索工具", text: $toolQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused.wrappedValue = false }
                .accessibilityIdentifier("wumind.workbench.search")
            if !toolQuery.isEmpty {
                Button {
                    toolQuery = ""
                    searchFocused.wrappedValue = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .accessibilityIdentifier("wumind.workbench.clearSearch")
            }
        }
        .padding(.horizontal, DS.Space.s)
        .frame(minHeight: 44)
        .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
        )
    }
}

private struct WuMindWorkbenchActiveJobsStripView: View {
    let running: [WuMindLocalWork]
    let elevatedSurface: Color
    let onSelectWork: (WuMindLocalWork) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.indigo)
                    .frame(width: 7, height: 7)
                Text("正在生成（\(running.count)）")
                    .font(DS.Font.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(running.prefix(6)) { work in
                        Button {
                            Haptics.tap()
                            onSelectWork(work)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: work.workType.iconName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.indigo)
                                    Text(work.title.isEmpty ? work.workType.title : work.title)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(max(5, work.progress))%")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(.indigo)
                                }
                                ProgressView(value: Double(max(5, min(100, work.progress))), total: 100)
                                    .tint(.indigo)
                                Text(work.statusLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(12)
                            .frame(width: 210, alignment: .leading)
                            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.indigo.opacity(0.28), lineWidth: 1)
                            )
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        }
        .accessibilityIdentifier("wumind.workbench.activeJobs")
    }
}

private struct WuMindWorkbenchDirectoryView: View {
    let matches: [WuMindWorkbenchView.StudioEntry]
    let columns: Int
    let toolIconSize: CGFloat
    let dynamicTypeSize: DynamicTypeSize
    let elevatedSurface: Color
    let subtleBorder: Color
    let onDismissSearchFocus: () -> Void

    var body: some View {
        if matches.isEmpty {
            VStack(spacing: DS.Space.xs) {
                Image(systemName: "magnifyingglass").font(.title2).accessibilityHidden(true)
                Text("没有匹配的工具").font(.headline)
                Text("试试图片、视频或文档").font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 116)
        } else {
            WuMindWorkbenchStudioGridView(
                entries: matches,
                columns: columns,
                toolIconSize: toolIconSize,
                dynamicTypeSize: dynamicTypeSize,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                onDismissSearchFocus: onDismissSearchFocus
            )
        }
    }
}

private struct WuMindWorkbenchStudioGridView: View {
    let entries: [WuMindWorkbenchView.StudioEntry]
    let columns: Int
    let toolIconSize: CGFloat
    let dynamicTypeSize: DynamicTypeSize
    let elevatedSurface: Color
    let subtleBorder: Color
    let onDismissSearchFocus: () -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns),
                  alignment: .leading, spacing: 12) {
            ForEach(entries) { entry in
                Button {
                    Haptics.tap()
                    onDismissSearchFocus()
                    entry.action()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: entry.icon)
                            .font(.system(size: min(toolIconSize, 29), weight: .medium))
                            .foregroundStyle(WuMindStudioTheme.accent)
                            .frame(width: 36, height: 38)
                            .background(WuMindStudioTheme.accent.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .accessibilityHidden(true)
                        Text(entry.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .background(
                        WuMindStudioTheme.cinemaSurface,
                        in: RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.cardRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.cardRadius, style: .continuous)
                            .strokeBorder(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.cardRadius, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier(entry.id)
            }
        }
    }
}

private struct WuMindWorkbenchActivityPanelView: View {
    @ObservedObject var store: WuMindStore
    @ObservedObject var worksStore: WuMindWorksStore
    let elevatedSurface: Color
    let subtleBorder: Color
    let toolIconSize: CGFloat
    let dynamicTypeSize: DynamicTypeSize
    let managementEntries: [WuMindWorkbenchView.StudioEntry]
    let filteredTasks: [WuMindLocalWork]
    let activeCount: Int
    let completedCount: Int
    let failedCount: Int
    @Binding var showRecipes: Bool
    @Binding var showPipelines: Bool
    @Binding var showQueue: Bool
    @Binding var showManagement: Bool
    @Binding var statusFilter: WuMindWorkbenchView.TaskStatusFilter
    @Binding var selectedDetailWork: WuMindLocalWork?
    @Binding var pendingDeleteWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSwitchToWorks: () -> Void
    let onDismissSearchFocus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WuMindWorkbenchExpandableRowView(
                title: "创作模板",
                icon: "wand.and.stars",
                id: "wumind.workbench.recipes",
                expanded: $showRecipes
            )
            if showRecipes {
                WuMindWorkbenchRecipesSectionView(
                    store: store,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder
                )
            }
            Divider()
            WuMindWorkbenchExpandableRowView(
                title: "继续编辑",
                icon: "clock.arrow.circlepath",
                id: "wumind.workbench.continue",
                expanded: $showPipelines
            )
            if showPipelines {
                WuMindWorkbenchPipelinesSectionView(
                    pptStore: .shared,
                    spatial3DStore: .shared,
                    onOpenTool: onOpenTool
                )
            }
            Divider()
            if !worksStore.works.isEmpty {
                WuMindWorkbenchExpandableRowView(
                    title: activeCount > 0 ? "任务 · \(activeCount) 项进行中" : "任务记录",
                    icon: "tray",
                    id: "wumind.workbench.queue",
                    expanded: $showQueue
                )
                if showQueue {
                    WuMindWorkbenchTaskQueueSectionView(
                        worksStore: worksStore,
                        store: store,
                        elevatedSurface: elevatedSurface,
                        filteredTasks: filteredTasks,
                        activeCount: activeCount,
                        completedCount: completedCount,
                        failedCount: failedCount,
                        statusFilter: $statusFilter,
                        selectedDetailWork: $selectedDetailWork,
                        pendingDeleteWork: $pendingDeleteWork,
                        refreshingWorkID: $refreshingWorkID,
                        retryingUploadID: $retryingUploadID,
                        onSwitchToWorks: onSwitchToWorks
                    )
                }
                Divider()
            }
            WuMindWorkbenchExpandableRowView(
                title: "空间与账户",
                icon: "slider.horizontal.3",
                id: "wumind.workbench.manage",
                expanded: $showManagement
            )
            if showManagement {
                WuMindWorkbenchStudioGridView(
                    entries: managementEntries,
                    columns: 1,
                    toolIconSize: toolIconSize,
                    dynamicTypeSize: dynamicTypeSize,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onDismissSearchFocus: onDismissSearchFocus
                )
            }
        }
    }
}

private struct WuMindWorkbenchExpandableRowView: View {
    let title: String
    let icon: String
    let id: String
    @Binding var expanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                Label {
                    Text(title).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: icon)
                }
                .font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(expanded ? "已展开" : "已收起")
    }
}

private struct WuMindWorkbenchRecipesSectionView: View {
    @ObservedObject var store: WuMindStore
    let elevatedSurface: Color
    let subtleBorder: Color

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            recipeCard(
                title: "深度调研 → 商业 PPT 大纲",
                subtitle: "自动开启联网搜索，产出带来源的结构化 8 页演示大纲",
                icon: "globe.badge.chevron.backward",
                tint: .orange,
                id: "wumind.recipe.researchToPPT"
            ) {
                store.handoffPromptToWuMind(
                    "请先联网调研最新公开数据并标注来源，再整理一份可直接导入 PPT 工坊的 8 页高管汇报大纲（每页含标题、3 条要点、核心数据指标）：\n主题：",
                    enableWebSearch: true
                )
            }
            recipeCard(
                title: "笔记 / 纪要 → 决策汇报稿",
                subtitle: "提炼结论、风险和行动清单",
                icon: "doc.text.magnifyingglass",
                tint: .indigo,
                id: "wumind.recipe.notesToBrief"
            ) {
                store.handoffPromptToWuMind(
                    "请将以下原始笔记/纪要整理为结构化汇报稿（一页结论、关键事实、待决策风险、下周行动项与责任人）：\n\n"
                )
            }
            recipeCard(
                title: "一句话创意 → 短剧分镜脚本",
                subtitle: "输出 6 镜头竖屏短剧分镜、台词与画面提示词",
                icon: "film.stack",
                tint: .purple,
                id: "wumind.recipe.ideaToDrama"
            ) {
                store.handoffPromptToWuMind(
                    "请把下面的一句话创意扩展成 6 镜头竖屏短剧分镜脚本（含景别、画面英文生成词、人物台词、时长与节奏转场）：\n创意："
                )
            }
        }
        .padding(.bottom, DS.Space.s)
    }

    private func recipeCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.8))
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier(id)
    }
}

private struct WuMindWorkbenchPipelinesSectionView: View {
    @ObservedObject var pptStore: WuMindPPTWorkflowStore
    @ObservedObject var spatial3DStore: WuMindSpatial3DStore
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let deck = pptStore.deck
            documentRow(title: deck?.title ?? "新建幻灯片",
                        detail: pptStore.generating ? pptStore.stageLabel : deck.map { "\($0.slides.count) 页" },
                        icon: "rectangle.on.rectangle.angled",
                        busy: pptStore.generating,
                        action: { onOpenTool(.ppt) })
                .accessibilityIdentifier("wumind.workbench.pipeline.ppt")
            let scene = spatial3DStore.scene
            documentRow(title: scene.title.isEmpty ? "3D 空间" : scene.title,
                        detail: spatial3DStore.isGenerating ? spatial3DStore.generationStatus : "\(scene.nodes.count) 个构件",
                        icon: "cube",
                        busy: spatial3DStore.isGenerating,
                        action: { onOpenTool(.spatial3d) })
                .accessibilityIdentifier("wumind.workbench.pipeline.3d")
        }
        .padding(.bottom, DS.Space.s)
    }

    private func documentRow(title: String, detail: String?, icon: String, busy: Bool,
                             action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: icon).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if busy { ProgressView() }
            }
            .padding(.vertical, DS.Space.xs)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct WuMindWorkbenchTaskQueueSectionView: View {
    @ObservedObject var worksStore: WuMindWorksStore
    @ObservedObject var store: WuMindStore
    let elevatedSurface: Color
    let filteredTasks: [WuMindLocalWork]
    let activeCount: Int
    let completedCount: Int
    let failedCount: Int
    @Binding var statusFilter: WuMindWorkbenchView.TaskStatusFilter
    @Binding var selectedDetailWork: WuMindLocalWork?
    @Binding var pendingDeleteWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let onSwitchToWorks: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("查看全部作品", action: onSwitchToWorks)
                .frame(minHeight: 44)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.xs) {
                    statusFilterChip(.all, count: worksStore.works.count)
                    statusFilterChip(.active, count: activeCount)
                    statusFilterChip(.completed, count: completedCount)
                    statusFilterChip(.failed, count: failedCount)
                }
            }

            if filteredTasks.isEmpty {
                AppEmptyStateCard(icon: "tray", title: "暂无符合条件的任务", message: "在工具里创建作品后，可在这里查看进度。")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredTasks.prefix(12)) { work in
                        WuMindWorkListCardView(
                            work: work, worksStore: worksStore, wmStore: store,
                            isSelecting: false, selected: false,
                            refreshingWorkID: $refreshingWorkID, retryingUploadID: $retryingUploadID,
                            onTap: { selectedDetailWork = work },
                            onRequestDelete: { pendingDeleteWork = work },
                            compact: true
                        )
                    }
                }
            }
        }
    }

    private func statusFilterChip(_ filter: WuMindWorkbenchView.TaskStatusFilter, count: Int) -> some View {
        let selected = statusFilter == filter
        return Button {
            Haptics.select()
            statusFilter = filter
        } label: {
            Text("\(filter.rawValue) \(count)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(selected ? Color.indigo : elevatedSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.indigo : WuMindStudioTheme.cinemaBorder, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
    }
}
