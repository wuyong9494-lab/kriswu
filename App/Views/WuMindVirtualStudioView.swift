import SwiftUI

/// Obsidian-Lime 3-in-1 Director Studio Sheet:
/// 1) 虚拟摄影棚 (2.5D draggable stage blocking + 180° axis guard + angle presets)
/// 2) 人物表演控制器 (per-actor expression/gaze/posture timeline + silent listener auto-fill)
/// 3) 剧情状态账本 (Story Bible: life status, secrets, prop ownership, foreshadows, lore audit)
struct WuMindVirtualStudioSheet: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject var chatStore: WuMindStore
    @Environment(\.dismiss) private var dismiss

    enum StudioTab: String, CaseIterable, Identifiable {
        case stage = "虚拟摄影棚"
        case performance = "表演时间轴"
        case bible = "剧情账本"
        var id: String { rawValue }
    }

    @State private var activeTab: StudioTab = .stage
    @State private var selectedShotID: UUID?
    @State private var selectedSceneID: UUID?
    @State private var loreConflicts: [WuMindLoreConflict] = []
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var newForeshadowTitle = ""

    private var activeShot: WuMindDramaShot? {
        if let id = selectedShotID, let hit = dramaStore.project.shots.first(where: { $0.id == id }) {
            return hit
        }
        return dramaStore.project.shots.first
    }

    private var activeScene: WuMindDramaSceneAsset? {
        if let id = selectedSceneID, let hit = dramaStore.project.sceneLibrary.first(where: { $0.id == id }) {
            return hit
        }
        if let shot = activeShot, let matched = dramaStore.project.sceneAsset(for: shot) {
            return matched
        }
        return dramaStore.project.sceneLibrary.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WuMindStudioTheme.klingCanvas.ignoresSafeArea()
                VStack(spacing: 12) {
                    Picker("模块", selection: $activeTab) {
                        ForEach(StudioTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .studioChoiceStyle()
                    .padding(.horizontal, 14)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            switch activeTab {
                            case .stage: stageTabContent
                            case .performance: performanceTabContent
                            case .bible: bibleTabContent
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .studioEditorKeyboard()
            .navigationTitle("智能导演工作室")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(WuMindStudioTheme.accent)
                }
            }
            .onAppear {
                if selectedShotID == nil { selectedShotID = dramaStore.project.shots.first?.id }
                if let scene = activeScene {
                    selectedSceneID = scene.id
                    dramaStore.ensureStageMap(forSceneID: scene.id)
                }
                loreConflicts = dramaStore.auditLoreConflicts()
            }
        }
    }

    // MARK: - Tab 1: 虚拟摄影棚

    @ViewBuilder
    private var stageTabContent: some View {
        shotSelectorBar
        if let scene = activeScene, let stageMap = scene.stageMap, let shot = activeShot {
            let axis = dramaStore.auditActiveSceneAxis(sceneID: scene.id, shotID: shot.id)
            axisBanner(axis, shot: shot)
            stageCanvas(sceneID: scene.id, map: stageMap, shot: shot)
            cameraPresetStrip(sceneID: scene.id, shot: shot)
            let blockingPreview = WuMindProductionIntelligence.compileStageBlockingPrompt(
                stageMap: stageMap,
                cameraRig: shot.cameraRig,
                appearingActorNames: WuMindShortDramaEngine.appearingCharacters(in: shot, project: dramaStore.project).map(\.name)
            )
            infoCard(title: "编译给视频模型的精确调度指令", body: blockingPreview)
        } else {
            emptyStateCard(text: "请先生成或导入分镜剧本并建立至少一个场景，系统会自动初始化 2.5D 舞台与机位。")
        }
    }

    private func axisBanner(_ axis: WuMindAxisAuditResult, shot: WuMindDramaShot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: axis.didCross180Axis ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                .foregroundStyle(axis.didCross180Axis ? WuMindStudioTheme.dangerRed : WuMindStudioTheme.economyGreen)
            Text(axis.didCross180Axis ? (axis.warning ?? "已越过180°轴线") : "180° 轴线检测通过：正反打站位连贯")
                .font(.caption.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            Spacer()
            if axis.didCross180Axis, let mx = axis.suggestedMirroredX, let my = axis.suggestedMirroredY, var rig = shot.cameraRig {
                Button("一键镜像修正") {
                    rig.x = mx
                    rig.y = my
                    dramaStore.updateShotCameraRig(shotID: shot.id, rig: rig)
                    Haptics.select()
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
            }
        }
        .padding(10)
        .background(
            (axis.didCross180Axis ? WuMindStudioTheme.dangerSurface : WuMindStudioTheme.klingComposerFill),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(axis.didCross180Axis ? WuMindStudioTheme.dangerBorder : WuMindStudioTheme.klingRimBorder, lineWidth: 0.8)
        )
    }

    private func stageCanvas(sceneID: UUID, map: WuMindSceneStageMap, shot: WuMindDramaShot) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(WuMindStudioTheme.klingComposerFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.8)
                    )

                // Grid lines
                Path { p in
                    for i in 1...3 {
                        let gx = w * CGFloat(i) / 4
                        p.move(to: CGPoint(x: gx, y: 0))
                        p.addLine(to: CGPoint(x: gx, y: h))
                        let gy = h * CGFloat(i) / 4
                        p.move(to: CGPoint(x: 0, y: gy))
                        p.addLine(to: CGPoint(x: w, y: gy))
                    }
                }
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.8)

                // 180-degree axis line between primary 2 actors
                if map.actors.count >= 2 {
                    let a = map.actors[0]
                    let b = map.actors[1]
                    Path { p in
                        p.move(to: CGPoint(x: a.x * w, y: a.y * h))
                        p.addLine(to: CGPoint(x: b.x * w, y: b.y * h))
                    }
                    .stroke(WuMindStudioTheme.officialCyan.opacity(0.55), style: StrokeStyle(lineWidth: 1.4, dash: [5, 4]))
                }

                // Draggable actor pins
                ForEach(map.actors) { actor in
                    VStack(spacing: 2) {
                        Circle()
                            .fill(WuMindStudioTheme.klingLimeStart)
                            .frame(width: 24, height: 24)
                            .overlay(Text(String(actor.actorName.prefix(1))).font(.system(size: 11, weight: .bold)).foregroundStyle(.black))
                        Text(actor.actorName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    }
                    .position(x: actor.x * w, y: actor.y * h)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                let nx = Double(value.location.x / max(1, w))
                                let ny = Double(value.location.y / max(1, h))
                                dramaStore.updateStageActor(sceneID: sceneID, actorID: actor.id, x: nx, y: ny)
                            }
                    )
                }

                // Camera Rig marker
                let cam = shot.cameraRig ?? map.cameraRigs.first ?? WuMindStageCameraRig()
                VStack(spacing: 2) {
                    Image(systemName: "video.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(6)
                        .background(Color.cyan, in: Circle())
                    Text("\(cam.lensMM)mm \(cam.anglePreset.rawValue)")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                }
                .position(x: cam.x * w, y: cam.y * h)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            var updated = cam
                            updated.x = max(0.04, min(0.96, Double(value.location.x / max(1, w))))
                            updated.y = max(0.04, min(0.96, Double(value.location.y / max(1, h))))
                            dramaStore.updateShotCameraRig(shotID: shot.id, rig: updated)
                        }
                )
            }
        }
        .frame(height: 240)
    }

    private func cameraPresetStrip(sceneID: UUID, shot: WuMindDramaShot) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(WuMindCameraAnglePreset.allCases) { preset in
                    Button {
                        dramaStore.applyStageCameraPreset(shotID: shot.id, sceneID: sceneID, preset: preset)
                        Haptics.select()
                    } label: {
                        WuMindCinemaPill(
                            preset.rawValue,
                            icon: "camera.aperture",
                            isActive: shot.cameraRig?.anglePreset == preset
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Tab 2: 人物表演控制器

    @ViewBuilder
    private var performanceTabContent: some View {
        shotSelectorBar
        if let shot = activeShot {
            HStack {
                Text("第 \(shotIndex(shot) + 1) 镜 · \(shot.title)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                Spacer()
                Button {
                    dramaStore.autoFillPerformanceCues(shotID: shot.id)
                } label: {
                    Label("自动补齐配角反应", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if shot.performanceCues.isEmpty {
                emptyStateCard(text: "点击上方「自动补齐配角反应」，系统将为说话人与同框听话配角生成独立表情、眼神、姿态节拍，杜绝木头人与串嘴。")
            } else {
                ForEach(shot.performanceCues) { cue in
                    performanceCueRow(shotID: shot.id, cue: cue)
                }
            }
        } else {
            emptyStateCard(text: "暂无分镜")
        }
    }

    private func performanceCueRow(shotID: UUID, cue: WuMindPerformanceCue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(cue.actorName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(cue.isSpeaking ? WuMindStudioTheme.klingLimeStart : Color.cyan, in: Capsule())
                Text(String(format: "%.1f–%.1fs", cue.startSeconds, cue.endSeconds))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                Text(cue.isSpeaking ? "开口" : "闭口倾听")
                    .font(.caption2)
                    .foregroundStyle(cue.isSpeaking ? WuMindStudioTheme.accent : WuMindStudioTheme.officialCyan)
                Spacer()
                Button(role: .destructive) {
                    dramaStore.removePerformanceCue(shotID: shotID, cueID: cue.id)
                } label: {
                    Image(systemName: "trash").font(.caption).foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                Menu(cue.expression.rawValue) {
                    ForEach(WuMindFacialExpression.allCases) { e in
                        Button(e.rawValue) {
                            var copy = cue; copy.expression = e
                            dramaStore.upsertPerformanceCue(shotID: shotID, cue: copy)
                        }
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(WuMindStudioTheme.klingTileFill, in: Capsule())

                Menu(cue.gaze.rawValue) {
                    ForEach(WuMindGazeDirection.allCases) { g in
                        Button(g.rawValue) {
                            var copy = cue; copy.gaze = g
                            dramaStore.upsertPerformanceCue(shotID: shotID, cue: copy)
                        }
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(WuMindStudioTheme.klingTileFill, in: Capsule())

                Menu(cue.posture.rawValue) {
                    ForEach(WuMindBodyPosture.allCases) { p in
                        Button(p.rawValue) {
                            var copy = cue; copy.posture = p
                            dramaStore.upsertPerformanceCue(shotID: shotID, cue: copy)
                        }
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(WuMindStudioTheme.klingTileFill, in: Capsule())
            }
            if !cue.actionNote.isEmpty {
                Text(cue.actionNote)
                    .font(.caption2)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
        }
        .padding(10)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.7))
    }

    // MARK: - Tab 3: 剧情状态账本 (Story Bible)

    @ViewBuilder
    private var bibleTabContent: some View {
        HStack(spacing: 8) {
            Button {
                Task {
                    await dramaStore.extractStoryBibleWithAI(using: chatStore)
                    loreConflicts = dramaStore.auditLoreConflicts()
                }
            } label: {
                Label(dramaStore.isRunningIntelligenceTask ? "提炼中…" : "AI 提取账本", systemImage: "brain.head.profile")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
            }
            .disabled(dramaStore.isRunningIntelligenceTask)
            .buttonStyle(.plain)

            Button {
                loreConflicts = dramaStore.auditLoreConflicts()
                Haptics.select()
            } label: {
                WuMindCinemaPill("穿帮体检 (\(loreConflicts.count))", icon: "checkmark.seal", tint: loreConflicts.isEmpty ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
            }
            .buttonStyle(.plain)
            Spacer()
        }

        if !loreConflicts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("发现 \(loreConflicts.count) 处剧情逻辑风险")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                ForEach(loreConflicts) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("[\(c.severity == .error ? "严重穿帮" : "提醒")] \(c.title)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(c.severity == .error ? WuMindStudioTheme.dangerRed : WuMindStudioTheme.flagshipAmber)
                        Text(c.detail).font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WuMindStudioTheme.cinemaElevated, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(10)
            .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
        }

        infoCard(title: "时间线", body: dramaStore.project.storyBible.timelineSummary.isEmpty ? "尚未提取，点击「AI 提取账本」自动建立跨集连续剧记忆。" : dramaStore.project.storyBible.timelineSummary)

        if !dramaStore.project.storyBible.characters.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("角色状态与秘密").font(.caption.weight(.bold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                ForEach(dramaStore.project.storyBible.characters) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(c.actorName) · \(c.location.isEmpty ? "位置未定" : c.location)")
                                .font(.caption.weight(.semibold)).foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            if !c.hiddenSecrets.isEmpty {
                                Text("秘密：\(c.hiddenSecrets.joined(separator: "、"))")
                                    .font(.caption2).foregroundStyle(WuMindStudioTheme.officialCyan)
                            }
                        }
                        Spacer()
                        Menu(c.status.rawValue) {
                            ForEach(WuMindCharacterLifeStatus.allCases) { st in
                                Button(st.rawValue) {
                                    var copy = c; copy.status = st
                                    dramaStore.upsertCharacterLore(copy)
                                    loreConflicts = dramaStore.auditLoreConflicts()
                                }
                            }
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(c.status == .dead ? WuMindStudioTheme.dangerRed : WuMindStudioTheme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(WuMindStudioTheme.klingTileFill, in: Capsule())
                    }
                }
            }
            .padding(10)
            .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
        }

        (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))) {
            TextField("新增跨集伏笔", text: $newForeshadowTitle, axis: .vertical)
                .lineLimit(1...4)
                .font(.body)
                .padding(10)
                .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 10))
            Button("添加") {
                dramaStore.addForeshadow(title: newForeshadowTitle)
                newForeshadowTitle = ""
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)
            .disabled(newForeshadowTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        ForEach(dramaStore.project.storyBible.foreshadows) { f in
            HStack {
                Image(systemName: f.isResolved ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(f.isResolved ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                Text("第\(f.introducedEpisode)集 · \(f.title)")
                    .font(.caption)
                    .foregroundStyle(f.isResolved ? WuMindStudioTheme.cinemaTextTertiary : WuMindStudioTheme.cinemaTextPrimary)
                Spacer()
            }
            .contentShape(Rectangle())
            .onTapGesture { dramaStore.toggleForeshadowResolved(id: f.id) }
            .padding(8)
            .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Helpers

    private var shotSelectorBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(dramaStore.project.shots.enumerated()), id: \.element.id) { idx, shot in
                    Button {
                        selectedShotID = shot.id
                        if let scene = dramaStore.project.sceneAsset(for: shot) {
                            selectedSceneID = scene.id
                            dramaStore.ensureStageMap(forSceneID: scene.id)
                        }
                    } label: {
                        Text("#\(idx + 1) \(shot.title)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(activeShot?.id == shot.id ? .black : WuMindStudioTheme.cinemaTextPrimary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(activeShot?.id == shot.id ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.klingTileFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func shotIndex(_ shot: WuMindDramaShot) -> Int {
        dramaStore.project.shots.firstIndex(where: { $0.id == shot.id }) ?? 0
    }

    private func infoCard(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2.weight(.bold)).foregroundStyle(WuMindStudioTheme.officialCyan)
            Text(body).font(.caption2).foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
    }

    private func emptyStateCard(text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(WuMindStudioTheme.klingComposerFill, in: RoundedRectangle(cornerRadius: 12))
    }
}
