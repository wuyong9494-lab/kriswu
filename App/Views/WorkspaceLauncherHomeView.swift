import SwiftUI

private struct OpenGamesWorkspaceKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var openGamesWorkspace: (() -> Void)? {
        get { self[OpenGamesWorkspaceKey.self] }
        set { self[OpenGamesWorkspaceKey.self] = newValue }
    }
}

/// Two direct workspace entrances. Optional status and the Games shortcut are in the context menu.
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

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760 && !typeSize.isAccessibilitySize
            let compact = geometry.size.height < 480
            let horizontal = wide || (compact && geometry.size.width > 560 && !typeSize.isAccessibilitySize)
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: DS.Space.l))
                                    : AnyLayout(VStackLayout(spacing: DS.Space.m))
            let height = min(320, max(152, geometry.size.height * (horizontal ? 0.62 : 0.30)))
            ScrollView {
                layout {
                    workspace("值班", symbol: "calendar.day.timeline.left", id: "onDuty",
                              tint: DS.Palette.accent, height: height, action: onSelectDuty)
                        .contextMenu {
                            if let status = dutyMicroStatus { Text(status) }
                            Button("进入值班", action: onSelectDuty)
                        }
                    workspace("WuMind", symbol: "waveform.path", id: "wumind",
                              tint: WuMindStudioTheme.accent, height: height, action: onSelectWuMind)
                        .contextMenu {
                            if let status = wumindMicroStatus { Text(status) }
                            Button("进入 WuMind", action: onSelectWuMind)
                            Button(action: onSelectGames) { Label("游戏", systemImage: "gamecontroller") }
                                .accessibilityIdentifier("workspace.home.games")
                        }
                        .accessibilityAction(named: Text("打开游戏")) { onSelectGames() }
                }
                .frame(maxWidth: horizontal ? 900 : 460)
                .padding(.horizontal, wide ? DS.Space.xl : DS.Space.l)
                .padding(.vertical, DS.Space.m)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
        }
        .background(AppBackground())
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

    private func workspace(_ title: String, symbol: String, id: String, tint: Color,
                           height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let isDuty = id == "onDuty"
            let ink = isDuty ? Color.white : DS.Palette.textPrimary
            let shape = RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
            VStack(alignment: .leading, spacing: DS.Space.l) {
                HStack {
                    Image(systemName: symbol)
                        .font(.title.weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.title3.weight(.medium))
                }
                .foregroundStyle(isDuty ? .white : tint)
                .accessibilityHidden(true)
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background {
                ZStack {
                    if isDuty {
                        LinearGradient(colors: [Color(light: 0x294C94, dark: 0x243E79),
                                                Color(light: 0x192D56, dark: 0x152747)],
                                       startPoint: .topTrailing, endPoint: .bottomLeading)
                    } else {
                        DS.Palette.cardSurface
                    }
                    YongOrbit(tint: isDuty ? Color(light: 0xFFDEA5, dark: 0xFFDEA5) : tint,
                              phase: isDuty ? 0.73 : 0.55)
                }.clipShape(shape)
            }
            .overlay(shape.strokeBorder(DS.Palette.hairline, lineWidth: 0.6))
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.xl))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("workspace.home.\(id)")
    }
}
