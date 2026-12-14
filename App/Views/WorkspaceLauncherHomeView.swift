import SwiftUI

/// Obsidian glassmorphic workspace launcher home featuring three equal-sized dark frosted
/// graphite glass cards (`On Duty` / `WuMind` / `Games`):
/// - Stacked vertically on portrait iPhone/iPad; arranged side-by-side in 3 columns on wide landscape (>= 760pt)
/// - Crisp high-contrast platinum-silver icons, subtle orbital hairline curves, frosted metallic rim sheen
/// - Optional ultra-subtle 1-line live status subtitle (suppressed in Demo mode and for Duty under external role)
struct WorkspaceLauncherHomeView: View {
    let onSelectDuty: () -> Void
    let onSelectWuMind: () -> Void
    let onSelectGames: () -> Void

    @EnvironmentObject private var appStore: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @AppStorage("launcher.showLiveStatus") private var showLiveStatus = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var wumindSnapshot: WuMindQuickWidgetSnapshot? = nil

    private var dutyMicroStatus: String? {
        guard showLiveStatus, !AppStore.isDemo, !account.isExternalRestricted else { return nil }
        let today = DayKey(date: Date(), calendar: .app)
        var parts: [String] = []
        if appStore.role == .manager {
            let count = appStore.roster.values.compactMap { $0[today] }.count
            if count > 0 { parts.append("今日在班 \(count) 人") }
        } else if let display = ShiftDisplay.resolved(raw: appStore.shift(on: today), covered: appStore.isCovered(today), matcher: appStore.matcher) {
            parts.append("今日 · \(display.name)")
        }
        let pendingTasks = appStore.taskEntries(on: today).filter { !appStore.isTaskDone($0, on: today) }.count
        let unreadNotices = appStore.unreadNewNotices.count
        if pendingTasks > 0 {
            parts.append("\(pendingTasks) 项待办")
        } else if unreadNotices > 0 {
            parts.append("\(unreadNotices) 条新公告")
        } else if appStore.role != .manager,
                  let tomorrow = ShiftDisplay.resolved(raw: appStore.shift(on: today.adding(days: 1)), covered: appStore.isCovered(today.adding(days: 1)), matcher: appStore.matcher) {
            parts.append("明日 \(tomorrow.name)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var wumindMicroStatus: String? {
        guard showLiveStatus, !AppStore.isDemo, let snap = wumindSnapshot else { return nil }
        if snap.activeJobCount > 0 { return "\(snap.activeJobCount) 项创作进行中" }
        if let latest = snap.latestWorkTitle, !latest.isEmpty {
            return "最近 · \(String(latest.prefix(16)))"
        }
        return nil
    }

    private var gamesMicroStatus: String? {
        guard showLiveStatus, !AppStore.isDemo else { return nil }
        return "是兄弟就来啃我 · 勇者乱斗 · 星了个星"
    }

    var body: some View {
        GeometryReader { geo in
            let safeW = geo.size.width
            let safeH = geo.size.height
            let isWide = safeW >= 760 && !typeSize.isAccessibilitySize

            ZStack {
                Color.black.ignoresSafeArea()

                if isWide {
                    let horizontalInset: CGFloat = min(40, max(20, safeW * 0.04))
                    let cardGap: CGFloat = 20
                    let cardW = min(330, max(210, (safeW - horizontalInset * 2 - cardGap * 2) / 3))
                    let cardH = min(226, max(172, cardW * 0.68))

                    HStack(spacing: cardGap) {
                        WorkspaceLauncherCard(
                            iconName: "WorkspaceOnDutyIcon",
                            title: "On Duty",
                            microStatus: dutyMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .upper,
                            accessibilityID: "workspace.home.onDuty",
                            accessibilityLabel: "On Duty 值班",
                            action: onSelectDuty
                        )

                        WorkspaceLauncherCard(
                            iconName: "WorkspaceWuMindIcon",
                            title: "WuMind",
                            microStatus: wumindMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .lower,
                            accessibilityID: "workspace.home.wumind",
                            accessibilityLabel: "WuMind",
                            action: onSelectWuMind
                        )

                        WorkspaceLauncherCard(
                            iconName: "WorkspaceGamesIcon",
                            title: "Games",
                            microStatus: gamesMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .third,
                            accessibilityID: "workspace.home.games",
                            accessibilityLabel: "Games 游戏",
                            action: onSelectGames
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    let isPad = safeW >= 600
                    let cardW = max(120, isPad ? min(safeW * 0.56, 468) : min(safeW - 36, 396))
                    let cardGap = isPad ? 22.0 : min(20.0, max(14.0, safeH * 0.022))
                    let maxAllowedCardH = max(132, (safeH - cardGap * 2 - 48) / 3)
                    let cardH = min(maxAllowedCardH, max(142, cardW * 0.48))

                    VStack(spacing: cardGap) {
                        WorkspaceLauncherCard(
                            iconName: "WorkspaceOnDutyIcon",
                            title: "On Duty",
                            microStatus: dutyMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .upper,
                            accessibilityID: "workspace.home.onDuty",
                            accessibilityLabel: "On Duty 值班",
                            action: onSelectDuty
                        )

                        WorkspaceLauncherCard(
                            iconName: "WorkspaceWuMindIcon",
                            title: "WuMind",
                            microStatus: wumindMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .lower,
                            accessibilityID: "workspace.home.wumind",
                            accessibilityLabel: "WuMind",
                            action: onSelectWuMind
                        )

                        WorkspaceLauncherCard(
                            iconName: "WorkspaceGamesIcon",
                            title: "Games",
                            microStatus: gamesMicroStatus,
                            cardWidth: cardW,
                            cardHeight: cardH,
                            orbitalVariant: .third,
                            accessibilityID: "workspace.home.games",
                            accessibilityLabel: "Games 游戏",
                            action: onSelectGames
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.home.root")
        .onAppear {
            if showLiveStatus && !AppStore.isDemo {
                wumindSnapshot = WuMindQuickWidgetStore.load()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && showLiveStatus && !AppStore.isDemo {
                wumindSnapshot = WuMindQuickWidgetStore.load()
            }
        }
    }
}

private struct WorkspaceLauncherCard: View {
    enum OrbitalVariant {
        case upper
        case lower
        case third
    }

    let iconName: String
    let title: String
    let microStatus: String?
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let orbitalVariant: OrbitalVariant
    let accessibilityID: String
    let accessibilityLabel: String
    let action: () -> Void

    private var cornerRadius: CGFloat { 26 }

    var body: some View {
        let iconSize = max(58, min(cardHeight * 0.50, cardWidth * 0.28, 108))
        let titleFontSize = max(19, min(cardWidth * 0.084, 32))
        let leadingInset = max(14, min(cardWidth * 0.064, 28))
        let trailingInset = max(14, min(cardWidth * 0.066, 28))
        let iconToTitleGap = max(10, min(cardWidth * 0.048, 22))

        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                // Graphite-black depth gradient with soft top/bottom frosted rim sheen (no loud glow)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.245, green: 0.248, blue: 0.268), location: 0.00),
                                .init(color: Color(red: 0.138, green: 0.140, blue: 0.156), location: 0.12),
                                .init(color: Color(red: 0.082, green: 0.084, blue: 0.098), location: 0.52),
                                .init(color: Color(red: 0.108, green: 0.110, blue: 0.126), location: 0.88),
                                .init(color: Color(red: 0.185, green: 0.188, blue: 0.208), location: 1.00),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Soft interior specular falloff near top-left & lower-right glass edge
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(0.075),
                                Color.clear,
                            ],
                            center: UnitPoint(x: 0.16, y: 0.06),
                            startRadius: 6,
                            endRadius: cardWidth * 0.58
                        )
                    )

                // Low-contrast silver orbital curves + micro star nodes on right half
                WorkspaceOrbitalOverlay(variant: orbitalVariant)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)

                // Crisp single-midline card content: Official Icon | Title (+ optional 1-line micro status) | Arrow
                HStack(spacing: 0) {
                    Image(iconName)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                        .shadow(color: Color.black.opacity(0.62), radius: 12, x: 0, y: 6)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: titleFontSize, weight: .regular, design: .default))
                            .tracking(0.25)
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)

                        if let microStatus, !microStatus.isEmpty {
                            Text(microStatus)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.48))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.leading, iconToTitleGap)

                    Spacer(minLength: 8)

                    Image(systemName: "arrow.right")
                        .font(.system(size: max(18, min(cardWidth * 0.06, 24)), weight: .light))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .accessibilityHidden(true)
                }
                .padding(.leading, leadingInset)
                .padding(.trailing, trailingInset)

                // Thin silver-white glass edge highlight
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.52), location: 0.0),
                                .init(color: Color.white.opacity(0.20), location: 0.24),
                                .init(color: Color.white.opacity(0.11), location: 0.74),
                                .init(color: Color.white.opacity(0.36), location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.1
                    )
            }
            .frame(width: cardWidth, height: cardHeight)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(WorkspaceLauncherCardPressStyle())
        .accessibilityIdentifier(accessibilityID)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct WorkspaceLauncherCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.982 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// Renders the exact subtle low-contrast orbital trajectories and star-dot intersections
/// on the right half of each launcher glass card (native vector Canvas, zero bitmap bloat).
private struct WorkspaceOrbitalOverlay: View {
    let variant: WorkspaceLauncherCard.OrbitalVariant

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let strokeThin = Color.white.opacity(0.11)
            let strokeFaint = Color.white.opacity(0.065)

            let upperYOffset: CGFloat = switch variant {
            case .upper: -h * 0.28
            case .lower: -h * 0.22
            case .third: -h * 0.16
            }

            // Upper-right orbital ellipse
            var upperArc = Path()
            let upperRect = CGRect(
                x: w * 0.48,
                y: upperYOffset,
                width: w * 0.62,
                height: h * 0.76
            )
            upperArc.addEllipse(in: upperRect)
            ctx.stroke(upperArc, with: .color(strokeThin), lineWidth: 0.85)

            // Secondary sweeping orbital trajectory across right corner
            var sweepArc = Path()
            let sweepRect = CGRect(
                x: w * (variant == .third ? 0.54 : 0.58),
                y: -h * 0.12,
                width: w * 0.60,
                height: h * 0.64
            )
            sweepArc.addEllipse(in: sweepRect)
            ctx.stroke(sweepArc, with: .color(strokeFaint), lineWidth: 0.75)

            // Lower-right constellation arc
            var lowerArc = Path()
            let lowerRect = CGRect(
                x: w * 0.44,
                y: h * (variant == .third ? 0.68 : 0.72),
                width: w * 0.66,
                height: h * 0.62
            )
            lowerArc.addEllipse(in: lowerRect)
            ctx.stroke(lowerArc, with: .color(strokeThin), lineWidth: 0.85)

            // Subtle cross-trajectory curve on lower right
            var wave = Path()
            wave.move(to: CGPoint(x: w * 0.52, y: h * 1.04))
            wave.addQuadCurve(
                to: CGPoint(x: w * 1.04, y: h * 0.62),
                control: CGPoint(x: w * 0.78, y: h * 0.74)
            )
            ctx.stroke(wave, with: .color(strokeFaint), lineWidth: 0.75)

            // Tiny low-contrast star nodes along orbital intersections
            let starPoints: [(CGFloat, CGFloat, CGFloat)] = [
                (0.61, 0.23, 2.0),
                (0.75, 0.08, 1.5),
                (0.84, 0.34, 1.4),
                (0.76, 0.82, 2.1),
                (0.68, 0.90, 1.4),
                (0.89, 0.75, 1.5),
            ]
            for (rx, ry, r) in starPoints {
                let pt = CGPoint(x: w * rx, y: h * ry)
                let dotRect = CGRect(x: pt.x - r / 2, y: pt.y - r / 2, width: r, height: r)
                ctx.fill(Path(ellipseIn: dotRect), with: .color(Color.white.opacity(0.32)))
            }
        }
    }
}
