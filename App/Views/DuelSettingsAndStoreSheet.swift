import SwiftUI
import UIKit

/// Apple HIG translucent Control Ergonomics, 4-Tier Graphics/Thermal Governance,
/// ReplayKit Highlight Capture, and Zero-Pay-to-Win StoreKit 2 Cosmetic Storefront sheet.
struct DuelSettingsAndStoreSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case controls = "操控与画质"
        case store = "典藏外观"

        var id: String { rawValue }
    }

    @ObservedObject private var prefs = DuelControlPreferences.shared
    @ObservedObject private var perf = DuelPerformanceGovernor.shared
    @ObservedObject private var storeKit = DuelStoreKitService.shared
    @ObservedObject private var recorder = DuelHighlightRecorder.shared
    @ObservedObject private var gameCenter = DuelGameCenterService.shared

    @State private var selectedTab: Tab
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
                    if selectedTab == .controls {
                        controlsAndGraphicsBody
                    } else {
                        cosmeticStoreBody
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(18)
            .frame(maxWidth: 560)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
            .overlay(
                RoundedRectangle(cornerRadius: 22)
                    .stroke(Color(red: 0.90, green: 0.74, blue: 0.42).opacity(0.48), lineWidth: 1)
            )
            .accessibilityIdentifier("duel.settings.panel")
        }
        .task {
            await storeKit.loadCatalog()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)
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

            Button("完成") {
                DuelHapticsEngine.shared.play(.uiTick)
                onDismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.86, green: 0.66, blue: 0.30))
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

            HStack(spacing: 10) {
                Button {
                    let presenter = UIApplication.shared.connectedScenes
                        .compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows)
                        .first(where: \.isKeyWindow)?.rootViewController
                    recorder.toggleRecording(presenter: presenter)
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
                    DuelHapticsEngine.shared.play(.uiTick)
                }
                .font(.caption.bold())
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.75))
                .accessibilityIdentifier("duel.settings.reset")
            }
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
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}
