import SwiftUI

/// Interactive 6-Axis Cinema Camera Control sheet with live wireframe perspective preview and 1-tap presets.
struct WuMindCameraControlSheet: View {
    let modelID: String
    let officialCapabilities: WuMindOfficialChannelStatus?
    @Binding var control: WuMindCameraControl6Axis

    @Environment(\.dismiss) private var dismiss
    @State private var draft = WuMindCameraControl6Axis.neutral

    private var isNativeKlingDirect: Bool {
        modelID.lowercased().hasPrefix("kling-") && officialCapabilities?.officialChannels.klingDirect == true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack(spacing: 8) {
                        WuMindChannelStatusBadge(modelID: modelID, capabilities: officialCapabilities)
                        Text(isNativeKlingDirect ? "将下发可灵原生 6 轴 camera_control" : "自动转译为专业电影运镜指令")
                            .font(.caption2)
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        Spacer()
                    }

                    // Live 3D wireframe camera stage preview
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(WuMindStudioTheme.cinemaSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
                            )

                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(WuMindStudioTheme.officialCyan.opacity(0.85), lineWidth: 2)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(WuMindStudioTheme.officialCyan.opacity(0.08))
                            )
                            .overlay(
                                VStack(spacing: 4) {
                                    Image(systemName: "viewfinder")
                                        .font(.title2.weight(.semibold))
                                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                                    Text(draft.isNeutral ? "固定机位" : "预览取景框")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                                }
                            )
                            .frame(width: 112, height: 148)
                            .scaleEffect(max(0.55, min(1.45, 1.0 + draft.zoom * 0.045)))
                            .offset(x: draft.horizontal * 5.0, y: -draft.vertical * 3.5)
                            .rotationEffect(.degrees(draft.roll * 2.5))
                            .rotation3DEffect(.degrees(-draft.pan * 3.5), axis: (x: 0, y: 1, z: 0))
                            .rotation3DEffect(.degrees(draft.tilt * 3.5), axis: (x: 1, y: 0, z: 0))
                            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: draft)
                    }
                    .frame(height: 185)
                    .clipped()

                    // 1-tap cinema presets
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(WuMindCameraControl6Axis.cinemaPresets, id: \.title) { preset in
                                Button {
                                    draft = preset.control
                                    Haptics.select()
                                } label: {
                                    WuMindCinemaPill(
                                        preset.title,
                                        icon: preset.icon,
                                        isActive: draft == preset.control
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // 6 sliders
                    VStack(spacing: 14) {
                        axisSlider("水平平移 (H)", subtitle: "左移 / 右移", value: $draft.horizontal)
                        axisSlider("垂直升降 (V)", subtitle: "下降 / 升镜", value: $draft.vertical)
                        axisSlider("推拉变焦 (Z)", subtitle: "拉远 / 推近", value: $draft.zoom)
                        axisSlider("水平摇镜 (Pan)", subtitle: "左摇 / 右摇", value: $draft.pan)
                        axisSlider("俯仰仰拍 (Tilt)", subtitle: "俯拍 / 仰拍", value: $draft.tilt)
                        axisSlider("旋转倾斜 (Roll)", subtitle: "逆时针 / 顺时针", value: $draft.roll)
                    }
                    .padding(14)
                    .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
                    )

                    if let hint = draft.promptFallbackDirective {
                        Text(hint)
                            .font(.caption2)
                            .foregroundStyle(WuMindStudioTheme.officialCyan)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
            .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
            .navigationTitle("6 轴电影运镜")
            .navigationBarTitleDisplayMode(.inline)
            .preferredColorScheme(.dark)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        control = draft
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                draft = control
            }
        }
    }

    private func axisSlider(_ title: String, subtitle: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                Spacer()
                Text(String(format: "%+.0f", value.wrappedValue))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(abs(value.wrappedValue) > 0.05 ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.cinemaTextSecondary)
            }
            Slider(value: value, in: -10...10, step: 1)
                .tint(WuMindStudioTheme.officialCyan)
        }
    }
}
