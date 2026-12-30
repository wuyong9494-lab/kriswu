import SwiftUI

/// Interactive touch Motion Brush sheet overlaid on a first-frame image.
/// Supports drawing up to 6 numbered motion trajectories and static-region lock rectangles.
/// On Kling Official Direct, sends native `dynamic_masks` / `static_mask`; on other models translates to precise spatial motion prompts.
struct WuMindMotionBrushSheet: View {
    let backgroundImage: UIImage?
    let modelID: String
    let officialCapabilities: WuMindOfficialChannelStatus?
    @Binding var payload: WuMindMotionBrushPayload

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingClear = false
    @State private var draftStrokes: [WuMindMotionBrushStroke] = []
    @State private var draftStaticBoxes: [WuMindNormalizedRect] = []
    @State private var activeStrokePoints: [WuMindBrushPoint] = []
    @State private var activeBoxOrigin: CGPoint?
    @State private var activeBoxCurrent: CGPoint?
    @State private var drawMode: DrawMode = .trajectory

    private enum DrawMode: String, CaseIterable, Identifiable {
        case trajectory = "画运动轨迹"
        case staticLock = "锁静止区域"
        var id: String { rawValue }
    }

    private var isNativeKlingDirect: Bool {
        modelID.lowercased().hasPrefix("kling-") && officialCapabilities?.officialChannels.klingDirect == true
    }

    private var livePayload: WuMindMotionBrushPayload {
        WuMindMotionBrushPayload(strokes: draftStrokes, staticRegionBoxes: draftStaticBoxes)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    WuMindChannelStatusBadge(modelID: modelID, capabilities: officialCapabilities)
                    Text(isNativeKlingDirect ? "使用可灵原生轨迹" : "转换为运镜提示词")
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    Spacer()
                }
                .padding(.horizontal, 16)

                Picker("笔刷模式", selection: $drawMode) {
                    ForEach(DrawMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .studioChoiceStyle()
                .padding(.horizontal, 16)

                GeometryReader { geo in
                    let size = geo.size
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(WuMindStudioTheme.cinemaSurface)

                        if let backgroundImage {
                            Image(uiImage: backgroundImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: size.width, height: size.height)
                                .clipped()
                                .opacity(0.88)
                        } else {
                            // Subtle director rule-of-thirds grid when no frame uploaded yet
                            Canvas { ctx, sz in
                                let stepX = sz.width / 3
                                let stepY = sz.height / 3
                                var path = Path()
                                for i in 1...2 {
                                    path.move(to: CGPoint(x: stepX * CGFloat(i), y: 0))
                                    path.addLine(to: CGPoint(x: stepX * CGFloat(i), y: sz.height))
                                    path.move(to: CGPoint(x: 0, y: stepY * CGFloat(i)))
                                    path.addLine(to: CGPoint(x: sz.width, y: stepY * CGFloat(i)))
                                }
                                ctx.stroke(path, with: .color(.white.opacity(0.08)), lineWidth: 1)
                            }
                            Text("在画布上用手指滑动绘制主体运动方向")
                                .font(.caption)
                                .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                        }

                        // Drawn static lock zones & motion arrows
                        Canvas { ctx, sz in
                            for box in draftStaticBoxes {
                                let rect = CGRect(
                                    x: box.x * sz.width,
                                    y: box.y * sz.height,
                                    width: box.width * sz.width,
                                    height: box.height * sz.height
                                )
                                ctx.fill(Path(rect), with: .color(WuMindStudioTheme.dangerRed.opacity(0.24)))
                                ctx.stroke(Path(rect), with: .color(WuMindStudioTheme.dangerRed), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            }
                            if let origin = activeBoxOrigin, let current = activeBoxCurrent {
                                let rect = CGRect(
                                    x: min(origin.x, current.x),
                                    y: min(origin.y, current.y),
                                    width: abs(current.x - origin.x),
                                    height: abs(current.y - origin.y)
                                )
                                ctx.fill(Path(rect), with: .color(WuMindStudioTheme.dangerRed.opacity(0.20)))
                                ctx.stroke(Path(rect), with: .color(WuMindStudioTheme.dangerRed), lineWidth: 2)
                            }
                            for (idx, stroke) in draftStrokes.enumerated() {
                                drawTrajectory(stroke.points, number: idx + 1, size: sz, in: &ctx, color: WuMindStudioTheme.officialCyan)
                            }
                            if activeStrokePoints.count >= 2 {
                                drawTrajectory(activeStrokePoints, number: draftStrokes.count + 1, size: sz, in: &ctx, color: WuMindStudioTheme.economyGreen)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                guard size.width > 1, size.height > 1 else { return }
                                let x = max(0, min(1, value.location.x / size.width))
                                let y = max(0, min(1, value.location.y / size.height))
                                if drawMode == .trajectory {
                                    if draftStrokes.count < 6 {
                                        activeStrokePoints.append(WuMindBrushPoint(x: x, y: y))
                                    }
                                } else {
                                    if activeBoxOrigin == nil {
                                        activeBoxOrigin = CGPoint(x: x * size.width, y: y * size.height)
                                    }
                                    activeBoxCurrent = CGPoint(x: x * size.width, y: y * size.height)
                                }
                            }
                            .onEnded { _ in
                                if drawMode == .trajectory {
                                    if activeStrokePoints.count >= 2, draftStrokes.count < 6 {
                                        // Downsample to <= 40 evenly spaced points
                                        let sampled = downsample(activeStrokePoints, maxCount: 40)
                                        draftStrokes.append(WuMindMotionBrushStroke(points: sampled))
                                        Haptics.tap()
                                    }
                                    activeStrokePoints = []
                                } else if let o = activeBoxOrigin, let c = activeBoxCurrent, size.width > 1, size.height > 1 {
                                    let minX = min(o.x, c.x) / size.width
                                    let minY = min(o.y, c.y) / size.height
                                    let w = abs(c.x - o.x) / size.width
                                    let h = abs(c.y - o.y) / size.height
                                    if w > 0.04, h > 0.04, draftStaticBoxes.count < 6 {
                                        draftStaticBoxes.append(WuMindNormalizedRect(x: minX, y: minY, width: w, height: h))
                                        Haptics.tap()
                                    }
                                    activeBoxOrigin = nil
                                    activeBoxCurrent = nil
                                }
                            }
                    )
                }
                .padding(.horizontal, 16)

                if let summary = livePayload.promptFallbackDirective {
                    Text(summary)
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                }

                HStack(spacing: 10) {
                    Button {
                        if drawMode == .trajectory {
                            _ = draftStrokes.popLast()
                        } else {
                            _ = draftStaticBoxes.popLast()
                        }
                    } label: {
                        WuMindCinemaPill("撤销", icon: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain)
                    .disabled(drawMode == .trajectory ? draftStrokes.isEmpty : draftStaticBoxes.isEmpty)
                    Button {
                        confirmingClear = true
                    } label: {
                        WuMindCinemaPill("清空", icon: "trash", tint: WuMindStudioTheme.dangerRed)
                    }
                    .buttonStyle(.plain)
                    .disabled(draftStrokes.isEmpty && draftStaticBoxes.isEmpty)
                    .confirmationDialog("清空全部轨迹和静止区？", isPresented: $confirmingClear, titleVisibility: .visible) {
                        Button("清空", role: .destructive) {
                            draftStrokes.removeAll()
                            draftStaticBoxes.removeAll()
                        }
                        Button("取消", role: .cancel) {}
                    }
                    Spacer()
                    Text("轨迹 \(draftStrokes.count)/6 · 静止区 \(draftStaticBoxes.count)/6")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .padding(.top, 8)
            .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
            .navigationTitle("手指运动笔刷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        payload = livePayload
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                draftStrokes = payload.strokes
                draftStaticBoxes = payload.staticRegionBoxes
            }
        }
    }

    private func drawTrajectory(
        _ points: [WuMindBrushPoint],
        number: Int,
        size: CGSize,
        in ctx: inout GraphicsContext,
        color: Color
    ) {
        guard points.count >= 2 else { return }
        var path = Path()
        let first = CGPoint(x: points[0].x * size.width, y: points[0].y * size.height)
        path.move(to: first)
        for p in points.dropFirst() {
            path.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height))
        }
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))

        // Start dot badge
        let dotRect = CGRect(x: first.x - 10, y: first.y - 10, width: 20, height: 20)
        ctx.fill(Path(ellipseIn: dotRect), with: .color(color))
        ctx.draw(
            Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundColor(.black),
            at: first
        )

        // Arrow head at end
        let prev = points[points.count - 2]
        let last = points[points.count - 1]
        let end = CGPoint(x: last.x * size.width, y: last.y * size.height)
        let angle = atan2((last.y - prev.y) * size.height, (last.x - prev.x) * size.width)
        var arrow = Path()
        let len: CGFloat = 14
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(x: end.x - len * cos(angle - 0.5), y: end.y - len * sin(angle - 0.5)))
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(x: end.x - len * cos(angle + 0.5), y: end.y - len * sin(angle + 0.5)))
        ctx.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
    }

    private func downsample(_ pts: [WuMindBrushPoint], maxCount: Int) -> [WuMindBrushPoint] {
        guard pts.count > maxCount else { return pts }
        let step = Double(pts.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { pts[min(pts.count - 1, Int((Double($0) * step).rounded()))] }
    }
}
