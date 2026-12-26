import SwiftUI

/// 工作台的工具目录和常用创作页面。
/// Pure-black (`#000000`) obsidian canvas across ALL 4 tabs with monochrome white active pills.
/// Defaults to `.tools` (`全部`) so `wumind.quick.*` UI tests remain immediately accessible.
struct WuMindStudioHubView: View {
    enum StudioSection: String, CaseIterable, Identifiable {
        case tools = "全部"
        case video = "视频"
        case drama = "短剧"
        case image = "图片"
        var id: String {
            switch self {
            case .tools: return "tools"
            case .video: return "video"
            case .drama: return "drama"
            case .image: return "image"
            }
        }

        var icon: String {
            switch self {
            case .tools: return "square.grid.2x2"
            case .video: return "film"
            case .drama: return "clapperboard"
            case .image: return "photo"
            }
        }
    }

    @ObservedObject var store: WuMindStore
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

    @State private var selectedSection: StudioSection = .tools
    @State private var showingDramaAPIConfig = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 6) {
                ForEach(StudioSection.allCases) { sec in
                    let active = selectedSection == sec
                    Button {
                        Haptics.select()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedSection = sec
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if !dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: sec.icon)
                                    .font(.footnote.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            Text(sec.rawValue)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(active ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.cinemaSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(active ? Color.clear : WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("wumind.studio.tab.\(sec.id)")
                }
            }
            .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
            .padding(.top, 8)
            .padding(.bottom, 10)

            switch selectedSection {
            case .video:
                AIVideoToolView()
            case .drama:
                ScrollView {
                    WuMindShortDramaView(showingAPIConfig: $showingDramaAPIConfig)
                        .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
                        .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
            case .image:
                AIImageToolView()
            case .tools:
                WuMindWorkbenchView(
                    store: store,
                    elevatedSurface: WuMindStudioTheme.cinemaSurface,
                    subtleBorder: WuMindStudioTheme.cinemaBorder,
                    onOpenTool: onOpenTool,
                    onOpenProjects: onOpenProjects,
                    onOpenSchedules: onOpenSchedules,
                    onOpenSkills: onOpenSkills,
                    onOpenInChatConnectors: onOpenInChatConnectors,
                    onOpenWallet: onOpenWallet,
                    onOpenModelHub: onOpenModelHub,
                    onOpenSettings: onOpenSettings,
                    onSwitchToWorks: onSwitchToWorks,
                    onStartDeepResearch: onStartDeepResearch,
                    onOpenConversation: onOpenConversation,
                    onSelectDrama: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedSection = .drama
                        }
                    }
                )
            }
        }
        .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fontDesign(.default)
        .sheet(isPresented: $showingDramaAPIConfig) {
            WuMindShortDramaAPISheet()
                .preferredColorScheme(.dark)
        }
    }
}
