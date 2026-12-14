import GameController
import SwiftUI
import UIKit

/// Apple HIG translucent Control Ergonomics, Gamepad Remapping & TV Projection,
/// 4-Tier Graphics/Thermal Governance, ReplayKit Highlight Capture, and Cosmetic Storefront sheet.
struct DuelSettingsAndStoreSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case controls = "操控画质"
        case gamepadTV = "手柄与投屏"
        case store = "典藏外观"

        var id: String { rawValue }
    }

    @ObservedObject private var prefs = DuelControlPreferences.shared
    @ObservedObject private var perf = DuelPerformanceGovernor.shared
    @ObservedObject private var storeKit = DuelStoreKitService.shared
    @ObservedObject private var recorder = DuelHighlightRecorder.shared
    @ObservedObject private var gameCenter = DuelGameCenterService.shared
    @ObservedObject private var featured = DuelFeaturedCoordinator.shared

    @State private var selectedTab: Tab
    @State private var preferUnityRenderer: Bool = DuelUnityRuntime.shared.preferUnityRendererWhenBundled
    @State private var connectedPads: [String] = []
    @State private var externalScreenConnected: Bool = UIScreen.screens.count > 1
    @State private var screenCaptured: Bool = UIScreen.main.isCaptured
    let onDismiss: () -> Void

    init(initialTab: Tab = .controls, onDismiss: @escaping () -> Void) {
        _selectedTab = State(initialValue: initialTab)
        self.onDismiss = onDismiss
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.76).ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 12) {
                headerBar
                ScrollView {
                    switch selectedTab {
                    case .controls:
                        controlsAndGraphicsBody
                    case .gamepadTV:
                        gamepadAndTVBody
                    case .store:
                        cosmeticStoreBody
                    }
                }
                .frame(maxHeight: 300)
            }
            .padding(18)
            .frame(maxWidth: 590)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.11, green: 0.12, blue: 0.15, opacity: 0.97),
                             Color(red: 0.05, green: 0.06, blue: 0.08, opacity: 0.99)],
                    startPoint: .top, endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color(red: 0.94, green: 0.78, blue: 0.44).opacity(0.72),
                                     Color(red: 0.52, green: 0.42, blue: 0.24).opacity(0.32)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
            .shadow(color: Color.black.opacity(0.80), radius: 24, y: 10)
            .accessibilityIdentifier("duel.settings.panel")
        }
        .onAppear {
            refreshHardwareStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in
            refreshHardwareStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
            refreshHardwareStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.didConnectNotification)) { _ in
            refreshHardwareStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.didDisconnectNotification)) { _ in
            refreshHardwareStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            refreshHardwareStatus()
        }
        .task {
            await storeKit.loadCatalog()
        }
    }

    private func refreshHardwareStatus() {
        connectedPads = GCController.controllers()
            .filter { $0.extendedGamepad != nil || $0.microGamepad != nil }
            .map { $0.vendorName ?? "蓝牙游戏手柄" }
        externalScreenConnected = UIScreen.screens.count > 1
        screenCaptured = UIScreen.main.isCaptured
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 310)
            .accessibilityIdentifier("duel.settings.tabPicker")

            Spacer()

            if gameCenter.isAuthenticated, let name = gameCenter.playerDisplayName {
                HStack(spacing: 4) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(name)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color(red: 0.72, green: 0.94, blue: 1.0))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: Capsule())
            }

            Button {
                DuelHapticsEngine.shared.play(.uiTick)
                onDismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.10, green: 0.07, blue: 0.03))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.98, green: 0.86, blue: 0.50), Color(red: 0.84, green: 0.63, blue: 0.24)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("duel.settings.close")
        }
    }

    private var controlsAndGraphicsBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(title: "触控人体工学（实时生效 · 自动云同步）") {
                Toggle(isOn: $prefs.floatingJoystick) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("左半屏动态悬浮摇杆").font(.subheadline.bold()).foregroundStyle(.white)
                        Text("拇指落在左半屏任意位置自动锚定中心，激烈搓招不脱靶")
                            .font(.caption2).foregroundStyle(.white.opacity(0.70))
                    }
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.floatingJoystick")

                Divider().overlay(Color.white.opacity(0.12))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("操作流派").font(.subheadline.bold()).foregroundStyle(.white)
                        Spacer()
                        Picker("操作流派", selection: $prefs.controlStyle) {
                            ForEach(DuelControlPreferences.ControlStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                        .accessibilityIdentifier("duel.settings.controlStyle")
                    }
                    Text(prefs.controlStyle.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("动作按键缩放").font(.caption.bold()).foregroundStyle(.white.opacity(0.88))
                        Spacer()
                        Text("\(Int((prefs.buttonScale * 100).rounded()))%")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(Color(red: 0.96, green: 0.84, blue: 0.52))
                    }
                    Slider(value: $prefs.buttonScale, in: 0.85...1.25, step: 0.05)
                        .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                        .accessibilityIdentifier("duel.settings.buttonScale")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("触控键位透明度").font(.caption.bold()).foregroundStyle(.white.opacity(0.88))
                        Spacer()
                        Text("\(Int((prefs.hudOpacity * 100).rounded()))%")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(Color(red: 0.96, green: 0.84, blue: 0.52))
                    }
                    Slider(value: $prefs.hudOpacity, in: 0.45...1.0, step: 0.05)
                        .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                        .accessibilityIdentifier("duel.settings.hudOpacity")
                }

                Toggle("Core Haptics 兵刃精细震感", isOn: $prefs.hapticsEnabled)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                    .accessibilityIdentifier("duel.settings.haptics")

                Divider().overlay(Color.white.opacity(0.12))

                Toggle(isOn: $prefs.oneFingerMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一指武道（单指智能连招）").font(.subheadline.bold()).foregroundStyle(.white)
                        Text("无障碍简化：轻点连斩、长按蓄刃/对峙、左右划步、下滑防反")
                            .font(.caption2).foregroundStyle(.white.opacity(0.70))
                    }
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.oneFingerMode")

                Divider().overlay(Color.white.opacity(0.12))

                VStack(alignment: .leading, spacing: 6) {
                    Text("高对比色盲模式（同步叠加 ◆/▲/⬢ 几何战斗轮廓）")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.88))
                    HStack(spacing: 6) {
                        ForEach(DuelColorblindPalette.allCases, id: \.self) { palette in
                            let selected = featured.colorblindPalette == palette
                            Button {
                                featured.colorblindPalette = palette
                                DuelHapticsEngine.shared.play(.uiTick)
                            } label: {
                                Text(palette.displayNameZh)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(selected ? Color.black : Color.white.opacity(0.86))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        selected ? Color(red: 0.94, green: 0.78, blue: 0.42) : Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 7)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("高对比色盲模式：\(palette.displayNameZh)")
                            .accessibilityIdentifier("duel.settings.colorblind.\(palette.rawValue)")
                        }
                    }
                }
            }

            sectionCard(title: "东方战乐与兵刃声场") {
                Toggle(isOn: Binding(
                    get: { !prefs.bgmMuted },
                    set: { enabled in
                        prefs.bgmMuted = !enabled
                        DuelAdaptiveBGM.shared.refreshMuteState()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("原创东方器乐战乐 (BGM)").font(.subheadline.bold()).foregroundStyle(.white)
                        Text("44.1kHz 古筝 · 尺八 · 太鼓动态混音，大厅与实战同步静音")
                            .font(.caption2).foregroundStyle(.white.opacity(0.68))
                    }
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.bgm")

                Divider().overlay(Color.white.opacity(0.10))

                Toggle(isOn: Binding(
                    get: { !prefs.sfxMuted },
                    set: { enabled in prefs.sfxMuted = !enabled }
                )) {
                    Text("兵刃碰撞与拳脚音效 (SFX)").font(.subheadline.bold()).foregroundStyle(.white)
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.sfx")
            }

            sectionCard(title: "芯片与温控画质治理（当前：\(perf.profile.tier.displayName) · \(perf.profile.preferredFramesPerSecond) FPS）") {
                HStack(spacing: 6) {
                    ForEach(DuelControlPreferences.GraphicsTierPreference.allCases) { tier in
                        let selected = prefs.graphicsTier == tier
                        Button {
                            prefs.graphicsTier = tier
                            perf.refresh()
                            DuelHapticsEngine.shared.play(.uiTick)
                        } label: {
                            Text(tier.title)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.86))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(
                                    selected ? Color(red: 0.94, green: 0.78, blue: 0.42) : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                        }
                        .accessibilityIdentifier("duel.settings.tier.\(tier.rawValue)")
                    }
                }
            }

            sectionCard(title: "3D 战斗渲染引擎（路线一 · Unity URP）") {
                if DuelUnityRuntime.shared.isFrameworkAvailable {
                    Toggle(isOn: $preferUnityRenderer) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用 Unity URP 暗影格斗引擎").font(.subheadline.bold()).foregroundStyle(.white)
                            Text("真 HDR Bloom · 屏幕折射冲击波 · 3D 弧面刀光 · 64 帧序列特效")
                                .font(.caption2).foregroundStyle(.white.opacity(0.68))
                        }
                    }
                    .onChange(of: preferUnityRenderer) { newValue in
                        if DuelUnityRuntime.shared.preferUnityRendererWhenBundled != newValue {
                            DuelUnityRuntime.shared.preferUnityRendererWhenBundled = newValue
                        }
                    }
                    .tint(Color(red: 0.38, green: 0.88, blue: 1.0))
                    .accessibilityIdentifier("duel.settings.unityEngine")
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "cube.transparent.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(red: 0.42, green: 0.88, blue: 1.0))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前引擎：SceneKit Metal（Wave 12 优化版）")
                                .font(.caption.bold()).foregroundStyle(.white)
                            Text("Unity URP UAAL 桥接已内置，配置免费 UNITY_LICENSE 后云端构建将自动启用")
                                .font(.caption2).foregroundStyle(.white.opacity(0.68))
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    recorder.toggleRecording()
                } label: {
                    Label(recorder.isRecording ? "停止高光录屏" : "开启高光录屏", systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(recorder.isRecording ? .red : Color(red: 0.62, green: 0.92, blue: 1.0))
                .disabled(!recorder.isAvailable)
                .accessibilityIdentifier("duel.settings.replayKit")

                Button("恢复默认设置") {
                    prefs.resetDefaults()
                    perf.refresh()
                    DuelAdaptiveBGM.shared.refreshMuteState()
                    DuelHapticsEngine.shared.play(.uiTick)
                }
                .font(.caption.bold())
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.75))
                .accessibilityIdentifier("duel.settings.reset")
            }
        }
    }

    private var gamepadAndTVBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(title: "蓝牙手柄状态与预设方案（支持 PS5 / Xbox / Switch / MFi）") {
                HStack(spacing: 8) {
                    Image(systemName: connectedPads.isEmpty ? "gamecontroller" : "gamecontroller.fill")
                        .foregroundStyle(connectedPads.isEmpty ? Color.white.opacity(0.55) : Color(red: 0.45, green: 0.94, blue: 0.68))
                    if connectedPads.isEmpty {
                        Text("未检测到手柄 · 请在 iPhone「设置 › 蓝牙」配对后自动生效")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.74))
                    } else {
                        Text("已连接：\(connectedPads.joined(separator: "、"))")
                            .font(.caption.bold())
                            .foregroundStyle(Color(red: 0.56, green: 0.96, blue: 0.74))
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    ForEach(DuelControlPreferences.GamepadPreset.allCases) { preset in
                        Button {
                            prefs.applyGamepadPreset(preset)
                            DuelHapticsEngine.shared.play(.uiTick)
                        } label: {
                            Text(preset.title)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color(red: 0.92, green: 0.78, blue: 0.46).opacity(0.35), lineWidth: 0.8)
                                )
                        }
                        .accessibilityIdentifier("duel.settings.gamepad.preset.\(preset.rawValue)")
                    }
                }
            }

            sectionCard(title: "自定义按键映射（方向键/左摇杆移动 · 菜单键暂停 · 上+暗影触发二段大招）") {
                gamepadBindRow(title: "武器攻击（轻击 / 长按重斩）", icon: "bolt.horizontal.fill",
                               selection: $prefs.gamepadWeaponButton, id: "weapon")
                Divider().overlay(Color.white.opacity(0.10))
                gamepadBindRow(title: "格斗腿技（前/上/下/后+腿）", icon: "figure.kickboxing",
                               selection: $prefs.gamepadKickButton, id: "kick")
                Divider().overlay(Color.white.opacity(0.10))
                gamepadBindRow(title: "暗器 / 铁链 / 攀棍 / 死士", icon: "sparkles",
                               selection: $prefs.gamepadRangedButton, id: "ranged")
                Divider().overlay(Color.white.opacity(0.10))
                gamepadBindRow(title: "暗影技（上+此键放二段大招）", icon: "flame.fill",
                               selection: $prefs.gamepadShadowButton, id: "shadow")
                Divider().overlay(Color.white.opacity(0.10))
                gamepadBindRow(title: "精准防御 / 弹反（按住防御）", icon: "shield.lefthalf.filled",
                               selection: $prefs.gamepadGuardButton, id: "guard")
                Divider().overlay(Color.white.opacity(0.10))
                gamepadBindRow(title: "一键近身摔投 / 拆投", icon: "figure.martial.arts",
                               selection: $prefs.gamepadThrowButton, id: "throw")
            }

            sectionCard(title: "电视投屏与零卡顿设置") {
                HStack(spacing: 8) {
                    Image(systemName: (externalScreenConnected || screenCaptured) ? "tv.fill" : "tv")
                        .foregroundStyle((externalScreenConnected || screenCaptured)
                            ? Color(red: 0.44, green: 0.88, blue: 1.0)
                            : Color.white.opacity(0.58))
                    Text(externalScreenConnected
                        ? "已检测到外接大屏（已自动启用独立 1080p60 双屏渲染输出）"
                        : (screenCaptured ? "正在无线镜像投屏（建议开启下方稳帧模式）" : "未检测到外接电视 · 支持 HDMI 直连或隔空播放投屏"))
                        .font(.caption)
                        .foregroundStyle((externalScreenConnected || screenCaptured) ? Color(red: 0.62, green: 0.92, blue: 1.0) : .white.opacity(0.76))
                    Spacer(minLength: 0)
                }

                Divider().overlay(Color.white.opacity(0.10))

                Toggle(isOn: $prefs.tvProjectionBoost) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("投屏低延迟稳帧模式（推荐开启）").font(.subheadline.bold()).foregroundStyle(.white)
                        Text("投屏时自动锁定 60FPS 零超采样、关闭 MSAA、降低阴影贴图与粒子，给视频编码留足 GPU 算力")
                            .font(.caption2).foregroundStyle(.white.opacity(0.70))
                    }
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.tvBoost")

                Divider().overlay(Color.white.opacity(0.10))

                Toggle(isOn: $prefs.hideTouchControlsOnGamepad) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("手柄 / 投屏时自动隐身虚拟按键").font(.subheadline.bold()).foregroundStyle(.white)
                        Text("连上手柄或投屏后隐藏屏幕触控图标，呈现纯净主机画面（轻触屏幕仍可随时操作）")
                            .font(.caption2).foregroundStyle(.white.opacity(0.70))
                    }
                }
                .tint(Color(red: 0.90, green: 0.72, blue: 0.36))
                .accessibilityIdentifier("duel.settings.hideTouchOnGamepad")

                Divider().overlay(Color.white.opacity(0.10))

                VStack(alignment: .leading, spacing: 4) {
                    Text("电视彻底不卡推荐接法：")
                        .font(.caption.bold())
                        .foregroundStyle(Color(red: 0.96, green: 0.84, blue: 0.50))
                    Text("1. 最稳零卡顿：USB-C / Lightning 转 HDMI 2.0 线直连电视，并打开电视「游戏模式」（延迟 <10ms，本游戏已原生适配独立 HDMI 电视画面）。")
                        .font(.caption2).foregroundStyle(.white.opacity(0.80))
                    Text("2. 无线方案：Apple TV 4K 接千兆网线或 5GHz Wi-Fi + 开启上方「投屏低延迟稳帧模式」；普通电视自带无线镜像因实时 H.264 编解码天生存在 80-200ms 延迟与抖动。")
                        .font(.caption2).foregroundStyle(.white.opacity(0.72))
                }
                .padding(8)
                .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func gamepadBindRow(
        title: String,
        icon: String,
        selection: Binding<DuelControlPreferences.GamepadButtonSlot>,
        id: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.bold())
                .foregroundStyle(Color(red: 0.94, green: 0.78, blue: 0.44))
                .frame(width: 18)
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 6)
            Menu {
                ForEach(DuelControlPreferences.GamepadButtonSlot.allCases) { slot in
                    Button {
                        selection.wrappedValue = slot
                        DuelHapticsEngine.shared.play(.uiTick)
                    } label: {
                        HStack {
                            Text(slot.label)
                            if selection.wrappedValue == slot {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(selection.wrappedValue.label)
                        .font(.caption.weight(.heavy).monospaced())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Color(red: 0.10, green: 0.08, blue: 0.04))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.98, green: 0.86, blue: 0.50), Color(red: 0.86, green: 0.66, blue: 0.28)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    in: Capsule()
                )
            }
            .accessibilityIdentifier("duel.settings.gamepad.\(id)")
        }
    }

    private var cosmeticStoreBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(Color(red: 0.56, green: 0.94, blue: 0.72))
                Text("100% 公平竞技承诺：以下所有项目均为纯外观幻化或外观合集，绝不提供任何属性与战力加成。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.84))
            }
            .padding(10)
            .background(Color(red: 0.12, green: 0.28, blue: 0.20, opacity: 0.45), in: RoundedRectangle(cornerRadius: 10))

            ForEach(DuelStoreKitService.CosmeticProductID.allCases) { item in
                let liveProduct = storeKit.products.first(where: { $0.id == item.rawValue })
                let owned = storeKit.ownedProductIDs.contains(item.rawValue)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(liveProduct?.displayName ?? item.fallbackTitle)
                            .font(.subheadline.bold())
                            .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.60))
                        Text(liveProduct?.description ?? item.fallbackSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    Spacer()
                    if owned {
                        Text("已拥有")
                            .font(.caption.bold())
                            .foregroundStyle(Color(red: 0.54, green: 0.95, blue: 0.68))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    } else {
                        Button(liveProduct?.displayPrice ?? item.fallbackPrice) {
                            Task { await storeKit.purchase(item) }
                        }
                        .font(.caption.bold())
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.86, green: 0.66, blue: 0.30))
                        .accessibilityIdentifier("duel.store.buy.\(item.rawValue)")
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }

            if let msg = storeKit.statusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.52))
            }

            Button("恢复已购外观项目") {
                Task { await storeKit.restorePurchases() }
            }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.8))
            .accessibilityIdentifier("duel.store.restore")
        }
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.heavy))
                .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.48))
            content()
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(red: 0.84, green: 0.69, blue: 0.40).opacity(0.22), lineWidth: 0.8)
        )
    }
}
