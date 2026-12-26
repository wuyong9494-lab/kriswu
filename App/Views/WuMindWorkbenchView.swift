import SwiftUI

/// Unified WUMIND Workbench（「工作台」）:
/// Consolidates multi-step creative workflows (PPT, 3D, Image, Video, Tender, Code, Agent OS),
/// live background task tracking (queued / in_progress / completed / failed),
/// and direct shortcuts to Projects, Schedules, Plugins, and Wallet.
struct WuMindWorkbenchView: View {
    @ObservedObject var store: WuMindStore
    @ObservedObject private var worksStore = WuMindWorksStore.shared
    @ObservedObject private var pptStore = WuMindPPTWorkflowStore.shared
    @ObservedObject private var spatial3DStore = WuMindSpatial3DStore.shared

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
    @State private var toolQuery = ""
    @FocusState private var searchFocused: Bool
    @State private var showPipelines = false
    @State private var showRecipes = false
    @State private var showQueue = false
    @State private var showManagement = false
    @State private var showingGlobalSearch = false
    @State private var statusFilter: TaskStatusFilter = .all
    @State private var selectedDetailWork: WuMindLocalWork? = nil
    @State private var pendingDeleteLatestWork: WuMindLocalWork? = nil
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

    private var activeCount: Int { worksStore.works.filter(\.isInProgress).count }
    private var completedCount: Int { worksStore.works.filter(\.isCompleted).count }
    private var failedCount: Int { worksStore.works.filter(\.isFailed).count }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            let columns = dynamicTypeSize.isAccessibilitySize || geometry.size.width < 340 ? 1 : (geometry.size.width >= 940 ? 3 : 2)
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            ScrollView {
                VStack(alignment: .leading, spacing: WuMindStudioTheme.Layout.space3) {
                    WuMindWorkbenchHeaderRowView(
                        onOpenGlobalSearch: { searchFocused = false; showingGlobalSearch = true },
                        onOpenSettings: { searchFocused = false; onOpenSettings() }
                    )
                    WuMindWorkbenchSearchBarView(toolQuery: $toolQuery, searchFocused: $searchFocused)
                    layout {
                        WuMindWorkbenchDirectoryView(
                            matches: matchedDirectoryEntries,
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
            .background(WuMindStudioTheme.cinemaBG)
            .refreshable { await worksStore.syncFromCloud() }
            .accessibilityIdentifier("wumind.workbench.scroll")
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
                    switch failed.workType {
                    case .image: onOpenTool(.image)
                    case .video: onOpenTool(.video)
                    case .ppt: onOpenTool(.ppt)
                    case .scene3d: onOpenTool(.spatial3d)
                    case .document: onOpenTool(.tender)
                    case .code: onOpenTool(.code)
                    }
                }
            )
        }
        .confirmationDialog(
            "删除「\((pendingDeleteLatestWork?.title.isEmpty == false ? pendingDeleteLatestWork?.title : pendingDeleteLatestWork?.workType.title) ?? "此创作")」？",
            isPresented: Binding(
                get: { pendingDeleteLatestWork != nil },
                set: { if !$0 { pendingDeleteLatestWork = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除此创作", role: .destructive) {
                if let target = pendingDeleteLatestWork {
                    worksStore.deleteWork(id: target.id)
                }
                pendingDeleteLatestWork = nil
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

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let latest = worksStore.works.first {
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
                                Text("继续创作")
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
                    .accessibilityIdentifier("wumind.workbench.continue")

                    Menu {
                        Button {
                            selectedDetailWork = latest
                        } label: {
                            Label("查看详情", systemImage: "eye")
                        }
                        Button(role: .destructive) {
                            pendingDeleteLatestWork = latest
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
                        pendingDeleteLatestWork = latest
                    } label: {
                        Label("删除此创作", systemImage: "trash")
                    }
                }
            } else {
                Button(action: onSwitchToWorks) {
                    Label("查看作品与历史版本", systemImage: "tray")
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.workbench.continue")
            }

            if activeCount > 0 {
                WuMindWorkbenchActiveJobsStripView(
                    running: worksStore.works.filter(\.isInProgress),
                    elevatedSurface: WuMindStudioTheme.cinemaSurface,
                    onSelectWork: { selectedDetailWork = $0 }
                )
            }
        }
    }

    private var searchTerm: String {
        toolQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchedDirectoryEntries: [StudioEntry] {
        searchTerm.isEmpty ? studioEntries : (studioEntries + managementEntries).filter {
            ($0.title + " " + $0.subtitle + " " + $0.keywords).localizedCaseInsensitiveContains(searchTerm)
        }
    }

    fileprivate struct StudioEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let keywords: String
        let action: () -> Void
    }

    private static func studioStyle(for destination: WuMindWorkspaceView.ToolboxDestination) -> (subtitle: String, tint: Color) {
        switch destination {
        case .image: return ("文生图 · 参考重绘", .pink)
        case .video: return ("分镜成片 · 后台追踪", .purple)
        case .ppt: return ("大纲到可编辑幻灯片", .orange)
        case .spatial3d: return ("户型与交互 3D 场景", .cyan)
        case .tender: return ("招标解析 · 应标编写", .teal)
        case .code: return ("可运行单文件小应用", .blue)
        case .live: return ("低延迟实时语音通话", .green)
        case .speech: return ("语音合成与高精度转写", .mint)
        case .work: return ("公文润色与办公辅助", .indigo)
        case .agentOS: return ("多步自主工具执行", .indigo)
        case .hub: return ("全部工具目录", .indigo)
        }
    }

    private var studioEntries: [StudioEntry] {
        [
            .init(id: "wumind.quick.image", title: "图片", subtitle: "", icon: "photo", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "图片 生图 画室") { onOpenTool(.image) },
            .init(id: "wumind.quick.video", title: "视频", subtitle: "", icon: "film", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "视频 生成") { onOpenTool(.video) },
            .init(id: "wumind.quick.drama", title: "短剧", subtitle: "", icon: "clapperboard", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "短剧 分镜 剪辑") {
                if let onSelectDrama { onSelectDrama() } else { onOpenTool(.video) }
            },
            .init(id: "wumind.quick.ppt", title: "PPT", subtitle: "", icon: "rectangle.on.rectangle.angled", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "PPT 演示 幻灯片") { onOpenTool(.ppt) },
            .init(id: "wumind.quick.work", title: "文档", subtitle: "", icon: "doc.richtext", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "文档 办公 公文") { onOpenTool(.work) },
            .init(id: "deepSeek.chat.tender", title: "标书", subtitle: "", icon: "doc.text", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "标书 投标 招标") { onOpenTool(.tender) },
            .init(id: "wumind.quick.spatial3d", title: "3D", subtitle: "", icon: "cube", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "3D 空间 建模") { onOpenTool(.spatial3d) },
            .init(id: "wumind.quick.code", title: "编程", subtitle: "", icon: "chevron.left.forwardslash.chevron.right", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "编程 代码 工程") { onOpenTool(.code) },
            .init(id: "wumind.quick.web", title: "网页", subtitle: "", icon: "globe", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "网页 前端 应用") { onOpenTool(.code) },
            .init(id: "wumind.quick.agentOS", title: "智能体", subtitle: "", icon: "sparkles", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "智能体 工作流") { onOpenTool(.agentOS) },
            .init(id: "wumind.quick.live", title: "实时语音", subtitle: "", icon: "waveform.circle", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "实时语音 通话") { onOpenTool(.live) },
            .init(id: "wumind.quick.speech", title: "音频", subtitle: "", icon: "waveform", tint: WuMindStudioTheme.cinemaTextPrimary, keywords: "音频 语音合成 转写") { onOpenTool(.speech) },
        ]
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

private struct WuMindWorkbenchHeaderRowView: View {
    let onOpenGlobalSearch: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text("工作台")
                .font(.title2.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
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
        .background(Color(red: 0.071, green: 0.071, blue: 0.082), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            Text("没有匹配的工具")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 88)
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
                    HStack(spacing: 12) {
                        Image(systemName: entry.icon)
                            .font(.system(size: min(toolIconSize, 29), weight: .medium))
                            .foregroundStyle(WuMindStudioTheme.klingLimeStart)
                            .frame(width: 34, height: 44)
                            .accessibilityHidden(true)
                        Text(entry.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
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
    @ObservedObject var pptStore: WuMindPPTWorkflowStore
    @ObservedObject var spatial3DStore: WuMindSpatial3DStore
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
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSwitchToWorks: () -> Void
    let onDismissSearchFocus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WuMindWorkbenchExpandableRowView(
                title: "一键组合流",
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
                    pptStore: pptStore,
                    spatial3DStore: spatial3DStore,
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
                        elevatedSurface: elevatedSurface,
                        subtleBorder: subtleBorder,
                        filteredTasks: filteredTasks,
                        activeCount: activeCount,
                        completedCount: completedCount,
                        failedCount: failedCount,
                        statusFilter: $statusFilter,
                        selectedDetailWork: $selectedDetailWork,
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
                subtitle: "提炼核心结论、风险清单与可执行 Next Steps",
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
    let elevatedSurface: Color
    let subtleBorder: Color
    let filteredTasks: [WuMindLocalWork]
    let activeCount: Int
    let completedCount: Int
    let failedCount: Int
    @Binding var statusFilter: WuMindWorkbenchView.TaskStatusFilter
    @Binding var selectedDetailWork: WuMindLocalWork?
    @Binding var refreshingWorkID: String?
    @Binding var retryingUploadID: String?
    let onSwitchToWorks: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("任务与产物队列")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Haptics.tap()
                    onSwitchToWorks()
                } label: {
                    Text("查看全部作品")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.indigo)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                statusFilterChip(.all, count: worksStore.works.count)
                statusFilterChip(.active, count: activeCount)
                statusFilterChip(.completed, count: completedCount)
                statusFilterChip(.failed, count: failedCount)
            }

            if filteredTasks.isEmpty {
                AppEmptyStateCard(icon: "tray", title: "暂无符合条件的任务", message: "在工具里创建作品后，可在这里查看进度。")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredTasks.prefix(12)) { work in
                        taskRow(work)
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
                .padding(.vertical, 6)
                .background(selected ? Color.indigo : elevatedSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.indigo : subtleBorder, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
    }

    private func taskRow(_ work: WuMindLocalWork) -> some View {
        Button {
            selectedDetailWork = work
        } label: {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.secondary.opacity(0.11))
                        .frame(width: 50, height: 50)
                    Image(systemName: work.workType.iconName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(DS.Palette.iconPrimary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(work.workType.title)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.indigo)
                        if work.versionNumber > 1 {
                            Text("v\(work.versionNumber)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        let color: Color = work.isCompleted ? .green : (work.isFailed ? .red : .orange)
                        Text(work.statusLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.14), in: Capsule())
                    }

                    Text(work.title.isEmpty ? "未命名任务" : work.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if work.isFailed, let err = work.errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    } else {
                        HStack(spacing: 6) {
                            Text(work.resolvedAssetSyncState.badgeTitle)
                                .font(.caption2)
                                .foregroundStyle(work.resolvedAssetSyncState == .synced ? .blue : (work.resolvedAssetSyncState == .failed ? .red : .secondary))
                            if let sz = work.formattedAssetSize {
                                Text("· \(sz)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if work.isCompleted,
                               (work.resolvedAssetSyncState == .failed || work.resolvedAssetSyncState == .pendingUpload),
                               worksStore.localAssetURL(for: work) != nil {
                                Button {
                                    retryingUploadID = work.id
                                    Task {
                                        await worksStore.retryAssetUpload(id: work.id)
                                        retryingUploadID = nil
                                    }
                                } label: {
                                    if retryingUploadID == work.id {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Text(work.resolvedAssetSyncState == .pendingUpload ? "继续同步" : "重试同步")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .buttonStyle(.plain)
                            } else if work.isInProgress && work.workType == .video && work.upstreamJobID != nil {
                                Button {
                                    refreshingWorkID = work.id
                                    Task {
                                        _ = await worksStore.refreshInProgressVideoWork(work)
                                        refreshingWorkID = nil
                                    }
                                } label: {
                                    if refreshingWorkID == work.id {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Text(work.isStatusUnknown ? "恢复查询" : "查询进度")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.blue)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(11)
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
