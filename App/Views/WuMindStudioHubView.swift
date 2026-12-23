import SwiftUI

/// Direct-access **创作 (Studio Hub)** tab replacing multi-level tool grids.
/// Gives 1-tap access to Cinema Darkroom Video, Short Drama Director Console, Image Studio,
/// plus a compact drawer/tab for PPT, 3D, Voice, Code, Tender & Agent OS.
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
            case .tools: return "square.grid.2x2.fill"
            case .video: return "film.stack.fill"
            case .drama: return "clapperboard.fill"
            case .image: return "photo.on.rectangle.angled"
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

    private var isDarkroom: Bool {
        selectedSection != .tools
    }

    var body: some View {
        VStack(spacing: 0) {
            // Lean single-row Cinema Studio switcher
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
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(
                            active
                                ? (isDarkroom ? Color.black : Color.white)
                                : (isDarkroom ? WuMindStudioTheme.cinemaTextSecondary : Color.secondary)
                        )
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    active
                                        ? (isDarkroom ? WuMindStudioTheme.cinemaTextPrimary : DS.Palette.accent)
                                        : (isDarkroom ? WuMindStudioTheme.cinemaSurface : Color.primary.opacity(0.06))
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wumind.studio.tab.\(sec.id)")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background(isDarkroom ? WuMindStudioTheme.cinemaBG : DS.Palette.background)

            if isDarkroom {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(WuMindStudioTheme.economyGreen)
                    Text("Yong · \(WuMindStudioTheme.brandTagline)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .background(WuMindStudioTheme.cinemaBG)
            }

            switch selectedSection {
            case .video:
                AIVideoToolView()
                    .preferredColorScheme(.dark)
            case .drama:
                ScrollView {
                    WuMindShortDramaView(showingAPIConfig: $showingDramaAPIConfig)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
                .preferredColorScheme(.dark)
            case .image:
                AIImageToolView()
                    .preferredColorScheme(.dark)
            case .tools:
                WuMindWorkbenchView(
                    store: store,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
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
        .background((isDarkroom ? WuMindStudioTheme.cinemaBG : DS.Palette.background).ignoresSafeArea())
        .sheet(isPresented: $showingDramaAPIConfig) {
            WuMindShortDramaAPISheet()
        }
    }
}
