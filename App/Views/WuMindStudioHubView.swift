import SwiftUI

/// Direct-access **创作 (Studio Hub)** tab replacing multi-level tool grids.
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

    var body: some View {
        VStack(spacing: 0) {
            // Lean single-row pure-black Studio switcher
            HStack(spacing: 6) {
                ForEach(StudioSection.allCases) { sec in
                    let active = selectedSection == sec
                    Button {
                        Haptics.select()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedSection = sec
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: sec.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(sec.rawValue)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Color.black : WuMindStudioTheme.cinemaTextSecondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(active ? AnyShapeStyle(WuMindStudioTheme.klingLimeGradient) : AnyShapeStyle(WuMindStudioTheme.klingTileFill))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(active ? Color.clear : WuMindStudioTheme.klingRimBorder, lineWidth: 0.65)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wumind.studio.tab.\(sec.id)")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .background(Color.clear)

            if selectedSection != .tools {
                HStack(spacing: 6) {
                    Circle()
                        .fill(WuMindStudioTheme.klingLimeStart)
                        .frame(width: 5.5, height: 5.5)
                    Text("YONG · \(WuMindStudioTheme.brandTagline)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .background(Color.clear)
            }

            switch selectedSection {
            case .video:
                AIVideoToolView()
            case .drama:
                ScrollView {
                    WuMindShortDramaView(showingAPIConfig: $showingDramaAPIConfig)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Color.clear)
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
                    onOpenConversation: onOpenConversation
                )
            }
        }
        .background(YongAmbientCanvas())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingDramaAPIConfig) {
            WuMindShortDramaAPISheet()
                .preferredColorScheme(.dark)
        }
    }
}
