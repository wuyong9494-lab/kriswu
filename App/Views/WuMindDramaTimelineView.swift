import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// Kling-Grade Obsidian-Emerald **4-Track NLE Director Console (导演片场)** for Short-Drama Studio:
/// - Hero stage with subtitle preview & toggleable Douyin/Xiaohongshu safe-area overlay
/// - 4 color-coded magnetic tracks: Video filmstrip · Dialogue waveform · BGM (preset/custom + auto-ducking) · Subtitle/SFX
/// - Quick director bar (Reshoot / Motion Brush / 6-Axis Cam / Extend +5s / Lip-Sync / Reorder)
struct WuMindDramaTimelineView: View {
    @ObservedObject var dramaStore: WuMindShortDramaStore
    @ObservedObject private var progressStore = WuMindDramaProgressStore.shared
    @ObservedObject private var chatStore = WuMindStore.shared

    let onInspectShot: (UUID) -> Void
    let onOpenMotionBrush: (WuMindDramaShot) -> Void
    let onOpenCameraControl: (WuMindDramaShot) -> Void
    let onOpenExtend: (WuMindDramaShot) -> Void
    let onOpenLipSync: (WuMindDramaShot) -> Void
    let onUpgrade1080p: () -> Void

    @State private var selectedShotID: UUID?
    @State private var previewPlayer: AVPlayer?
    @State private var showingBGMImporter = false
    @State private var showingNLDirectorSheet = false
    @State private var showingAssetSearchSheet = false
    @State private var showingExportNLEShare = false

    private var shots: [WuMindDramaShot] {
        dramaStore.project.shots
    }

    private var activeShot: WuMindDramaShot? {
        if let id = selectedShotID, let hit = shots.first(where: { $0.id == id }) {
            return hit
        }
        return shots.first(where: { $0.isRendered }) ?? shots.first
    }

    private var draftCount: Int {
        shots.filter { $0.isRendered && ($0.preferredResolution ?? dramaStore.project.resolution) != .fhd1080 }.count
    }

    private var totalTimelineWidth: CGFloat {
        let clips = shots.reduce(CGFloat(0)) { $0 + max(68, CGFloat($1.durationSeconds) * 14) }
        let gaps = CGFloat(max(0, shots.count - 1)) * 24
        return max(260, clips + gaps)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            stageView

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("4轨磁吸时间线 · \(shots.count) 镜", systemImage: "film.stack")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()

                    Button {
                        dramaStore.setShowSafeAreaGuides(!dramaStore.project.showSafeAreaGuides)
                    } label: {
                        WuMindCinemaPill("安全区", icon: "viewfinder", isActive: dramaStore.project.showSafeAreaGuides)
                    }
                    .buttonStyle(.plain)

                    Button {
                        dramaStore.setKenBurnsEnabled(!dramaStore.project.kenBurnsEnabled)
                    } label: {
                        WuMindCinemaPill("微推镜", icon: "arrow.up.left.and.arrow.down.right", isActive: dramaStore.project.kenBurnsEnabled)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 6) {
                    Button {
                        cycleTransition()
                    } label: {
                        WuMindCinemaPill(
                            dramaStore.project.transitionStyle.displayName.components(separatedBy: "（").first ?? dramaStore.project.transitionStyle.displayName,
                            icon: "arrow.left.arrow.right",
                            tint: WuMindStudioTheme.officialCyan
                        )
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(WuMindDramaBGMPreset.allCases.filter { $0 != .customAudio }) { preset in
                            Button {
                                dramaStore.setBGMPreset(preset)
                            } label: {
                                Label(preset.displayName, systemImage: dramaStore.project.bgmTrackPreset == preset ? "checkmark" : "music.note")
                            }
                        }
                        Divider()
                        Button {
                            showingBGMImporter = true
                        } label: {
                            Label("导入本地音频 (.mp3/.m4a/.wav)", systemImage: "folder.badge.plus")
                        }
                        if dramaStore.project.bgmTrackPreset != .none {
                            Toggle("对白自动闪避", isOn: Binding(
                                get: { dramaStore.project.bgmAutoDucking },
                                set: { dramaStore.setBGMAutoDucking($0) }
                            ))
                        }
                    } label: {
                        WuMindCinemaPill(
                            dramaStore.project.bgmTrackPreset == .none
                                ? "配乐"
                                : "\(dramaStore.project.bgmTrackPreset.displayName)\(dramaStore.project.bgmAutoDucking ? "·闪避" : "")",
                            icon: "music.note",
                            tint: dramaStore.project.bgmTrackPreset == .none ? WuMindStudioTheme.cinemaTextSecondary : WuMindStudioTheme.klingLimeStart
                        )
                    }
                    .tint(WuMindStudioTheme.accent)

                    Spacer()

                    if draftCount > 0 {
                        Button(action: onUpgrade1080p) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.circle.fill")
                                Text("升档 \(draftCount) 镜 1080P")
                            }
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        // Track 1: Video Filmstrip with per-cut smart/custom transition pills
                        LazyHStack(spacing: 6) {
                            ForEach(Array(shots.enumerated()), id: \.element.id) { idx, shot in
                                filmstripTile(index: idx, shot: shot)
                                if idx < shots.count - 1 {
                                    let nextShot = shots[idx + 1]
                                    let resolved = WuMindShortDramaEngine.resolvedTransition(
                                        from: shot,
                                        to: nextShot,
                                        projectDefault: dramaStore.project.transitionStyle
                                    )
                                    let isCustom = (shot.transitionToNext != nil && shot.transitionToNext != .smartAuto)
                                    Menu {
                                        Button {
                                            dramaStore.setShotTransition(shotID: shot.id, transition: nil)
                                        } label: {
                                            HStack {
                                                Text("智能场次（自动：\(WuMindShortDramaEngine.resolvedTransition(from: shot, to: nextShot, projectDefault: .smartAuto).shortBadge)）")
                                                if shot.transitionToNext == nil || shot.transitionToNext == .smartAuto {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                        Divider()
                                        ForEach(WuMindDramaTransitionStyle.allCases.filter { $0 != .smartAuto }) { style in
                                            Button {
                                                dramaStore.setShotTransition(shotID: shot.id, transition: style)
                                            } label: {
                                                HStack {
                                                    Text(style.displayName)
                                                    if shot.transitionToNext == style { Image(systemName: "checkmark") }
                                                }
                                            }
                                        }
                                    } label: {
                                        Text(resolved.shortBadge)
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(isCustom ? Color.black : WuMindStudioTheme.officialCyan)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 4)
                                            .background(
                                                isCustom ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.klingTileFill,
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().stroke(
                                                    isCustom ? Color.clear : WuMindStudioTheme.officialCyan.opacity(0.45),
                                                    lineWidth: 0.6
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // Track 2: Dialogue Waveform (Cyan)
                        HStack(spacing: 6) {
                            ForEach(shots) { shot in
                                let width = max(68, CGFloat(shot.durationSeconds) * 14)
                                let hasDialogue = !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                HStack(spacing: 3) {
                                    Image(systemName: hasDialogue ? "waveform" : "speaker.slash")
                                        .font(.system(size: 9))
                                        .foregroundStyle(hasDialogue ? WuMindStudioTheme.officialCyan : WuMindStudioTheme.cinemaTextTertiary)
                                    Text(hasDialogue ? "对白" : "空镜")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(hasDialogue ? WuMindStudioTheme.cinemaTextPrimary : WuMindStudioTheme.cinemaTextTertiary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 6)
                                .frame(width: width, height: 22)
                                .background(
                                    (hasDialogue ? WuMindStudioTheme.officialCyan : Color.white).opacity(hasDialogue ? 0.16 : 0.04),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                if shot.id != shots.last?.id {
                                    Spacer().frame(width: 18)
                                }
                            }
                        }

                        // Track 3: BGM Track (Electric-Lime)
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(dramaStore.project.bgmTrackPreset == .none ? WuMindStudioTheme.cinemaTextTertiary : WuMindStudioTheme.accent)
                            Text(
                                dramaStore.project.bgmTrackPreset == .none
                                    ? "BGM 轨 · 点击上方「配乐」添加情绪音乐或导入音频"
                                    : "BGM · \(dramaStore.project.bgmTrackPreset.displayName) · 音量 \(Int((dramaStore.project.bgmVolume * 100).rounded()))%\(dramaStore.project.bgmAutoDucking ? " · 自动闪避" : "")"
                            )
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(dramaStore.project.bgmTrackPreset == .none ? WuMindStudioTheme.cinemaTextTertiary : WuMindStudioTheme.accent)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(width: totalTimelineWidth, height: 22, alignment: .leading)
                        .background(
                            (dramaStore.project.bgmTrackPreset == .none ? Color.white : WuMindStudioTheme.klingLimeStart)
                                .opacity(dramaStore.project.bgmTrackPreset == .none ? 0.04 : 0.14),
                            in: RoundedRectangle(cornerRadius: 6)
                        )

                        // Track 4: Subtitles & SFX Cue
                        HStack(spacing: 6) {
                            ForEach(shots) { shot in
                                let width = max(68, CGFloat(shot.durationSeconds) * 14)
                                let hasSFX = !shot.sfxCue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                HStack(spacing: 3) {
                                    if hasSFX {
                                        Circle()
                                            .fill(WuMindStudioTheme.flagshipAmber)
                                            .frame(width: 4.5, height: 4.5)
                                    }
                                    Text(shot.dialogue.isEmpty ? (hasSFX ? "音效:\(shot.sfxCue)" : "—") : shot.dialogue)
                                        .font(.system(size: 9))
                                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 6)
                                .frame(width: width, height: 18, alignment: .leading)
                                .background(WuMindStudioTheme.klingTileFill.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
                                if shot.id != shots.last?.id {
                                    Spacer().frame(width: 18)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .yongObsidianCard(cornerRadius: 18, padding: 11)

            if let shot = activeShot {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        actionPill("详情/重拍", icon: "slider.horizontal.3") { onInspectShot(shot.id) }
                        actionPill("运动笔刷", icon: "scribble.variable") { onOpenMotionBrush(shot) }
                        actionPill("6轴运镜", icon: "camera.aperture") { onOpenCameraControl(shot) }
                        actionPill("续写+5s", icon: "plus.rectangle.on.rectangle") { onOpenExtend(shot) }
                        actionPill("对口型", icon: "mouth") { onOpenLipSync(shot) }
                        actionPill("左移", icon: "chevron.left") { moveActiveShot(offset: -1) }
                        actionPill("右移", icon: "chevron.right") { moveActiveShot(offset: 1) }
                    }
                }
            }

            let qaSummary = WuMindShortDramaEngine.buildEpisodeQASummary(for: dramaStore.project)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: qaSummary.durationMeetsTarget && qaSummary.failedShots == 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(qaSummary.durationMeetsTarget && qaSummary.failedShots == 0 ? WuMindStudioTheme.economyGreen : Color.orange)
                        Text(String(format: "时长 %.1fs / 目标 %ds · 出片 %d/%d · 锁定 %d", qaSummary.actualDurationSeconds, qaSummary.targetDurationSeconds, qaSummary.renderedShots, qaSummary.totalShots, qaSummary.lockedShots))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    }
                    Text(dramaStore.isRunningQA ? dramaStore.qaProgressText : "质检：通过 \(qaSummary.passedShots) · 复核 \(qaSummary.warningShots) · 未过 \(qaSummary.failedShots) · 待检 \(qaSummary.uncheckedShots)")
                        .font(.system(size: 10))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    dramaStore.runEpisodeAutoQA(includeVisionAudit: false, using: chatStore)
                } label: {
                    HStack(spacing: 4) {
                        if dramaStore.isRunningQA { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "waveform.and.magnifyingglass") }
                        Text(dramaStore.isRunningQA ? "质检中" : "一键全片质检")
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(WuMindStudioTheme.klingLimeGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(dramaStore.isRunningQA || qaSummary.renderedShots == 0)
            }
            .yongObsidianCard(cornerRadius: 14, padding: 10)

            directorPostStrip
        }
        .sheet(isPresented: $showingNLDirectorSheet) {
            WuMindNLDirectorConsoleSheet(dramaStore: dramaStore, chatStore: chatStore)
        }
        .sheet(isPresented: $showingAssetSearchSheet) {
            WuMindAssetSearchSheet(dramaStore: dramaStore)
        }
        .sheet(isPresented: $showingExportNLEShare, onDismiss: { dramaStore.clearEditingPackage() }) {
            WuMindDramaShareSheet(url: dramaStore.exportedNLEPackageURL)
        }
        .onChange(of: dramaStore.exportedNLEPackageURL) { url in
            if url == nil { showingExportNLEShare = false }
        }
        .fileImporter(
            isPresented: $showingBGMImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                dramaStore.importCustomBGM(from: first)
            }
        }
        .onAppear {
            if selectedShotID == nil {
                selectedShotID = shots.first?.id
            }
            syncPlayer()
        }
        .onChange(of: selectedShotID) { _ in syncPlayer() }
        .onChange(of: activeShot?.activeTake?.videoFilename) { _ in syncPlayer() }
        .onChange(of: dramaStore.project.id) { _ in
            selectedShotID = shots.first?.id
            syncPlayer()
        }
        .onChange(of: dramaStore.project.shots.count) { _ in
            if selectedShotID == nil { selectedShotID = shots.first?.id }
            syncPlayer()
        }
        .onDisappear {
            previewPlayer?.pause()
        }
    }

    private var directorPostStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(WuMindDirectorCutStyle.allCases) { style in
                        Button {
                            dramaStore.applyDirectorCut(style)
                        } label: {
                            Label(style.rawValue, systemImage: dramaStore.project.activeDirectorCutStyle == style ? "checkmark" : "scissors")
                        }
                    }
                } label: {
                    WuMindCinemaPill("风格:\(dramaStore.project.activeDirectorCutStyle.rawValue)", icon: "scissors", isActive: dramaStore.project.activeDirectorCutStyle != .original)
                }

                Menu {
                    ForEach(WuMindPostGradePreset.allCases) { preset in
                        Button {
                            dramaStore.setPostGradePreset(preset)
                        } label: {
                            Label(preset.rawValue, systemImage: dramaStore.project.postGradePreset == preset ? "checkmark" : "camera.filters")
                        }
                    }
                } label: {
                    WuMindCinemaPill("调色:\(dramaStore.project.postGradePreset.rawValue)", icon: "camera.filters", tint: WuMindStudioTheme.officialCyan)
                }

                Button { showingNLDirectorSheet = true } label: {
                    WuMindCinemaPill("一句话改片", icon: "text.bubble", tint: WuMindStudioTheme.accent)
                }
                .buttonStyle(.plain)

                Button { showingAssetSearchSheet = true } label: {
                    WuMindCinemaPill("素材检索", icon: "magnifyingglass")
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        if await dramaStore.exportProNLEPackage() { showingExportNLEShare = true }
                    }
                } label: {
                    if dramaStore.mediaTransferID != nil {
                        ProgressView("整理素材").font(.caption)
                    } else {
                        WuMindCinemaPill("导出工程", icon: "square.and.arrow.up")
                    }
                }
                .frame(minHeight: 44)
                .buttonStyle(.plain)
                .disabled(dramaStore.mediaTransferID != nil)
                .accessibilityHint("打包剪辑文件、字幕和本地视频，未拍镜头保留为空位")
                .accessibilityIdentifier("wumind.drama.timeline.package")
            }
        }
    }

    private var stageView: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black)

            if let player = previewPlayer {
                VideoPlayer(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if let shot = activeShot,
                      let img = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64)
                        ?? WuMindCharacterVaultStore.decodeUIImage(from: dramaStore.project.character(for: shot)?.referenceImageBase64) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "clapperboard.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                    Text(shots.isEmpty ? "先生成剧本或导入脚本" : "点击下方时间线镜头预览或开始出片")
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
            }

            if dramaStore.project.showSafeAreaGuides {
                ZStack {
                    HStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(WuMindStudioTheme.klingLimeStart.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .frame(width: 48, height: 150)
                            .overlay(
                                Text("右侧\n互动区")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(WuMindStudioTheme.klingLimeStart.opacity(0.85))
                                    .multilineTextAlignment(.center)
                            )
                            .padding(.trailing, 8)
                    }
                    VStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(WuMindStudioTheme.flagshipAmber.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .frame(height: 52)
                            .overlay(
                                Text("底部文案 / 字幕避让安全区")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(WuMindStudioTheme.flagshipAmber.opacity(0.9))
                            )
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                    }
                }
                .allowsHitTesting(false)
            }

            if let shot = activeShot {
                VStack {
                    HStack(spacing: 6) {
                        let res = (shot.preferredResolution ?? dramaStore.project.resolution).shortLabel
                        WuMindCinemaPill(res, tint: res.contains("480") ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.officialCyan)
                        WuMindCinemaPill("\(Int(shot.durationSeconds))s", icon: "clock")
                        WuMindCinemaPill(shot.cameraFraming.label)
                        Spacer(minLength: 0)
                    }
                    .padding(10)

                    Spacer(minLength: 0)

                    if dramaStore.project.globalSubtitlesEnabled && shot.subtitleEnabled &&
                        !shot.subtitleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(shot.subtitleText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
                            .lineLimit(2)
                            .padding(.horizontal, 12)
                            .padding(.bottom, previewPlayer != nil ? 46 : 12)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: 256)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.8)
        )
    }

    private func filmstripTile(index: Int, shot: WuMindDramaShot) -> some View {
        let isSelected = activeShot?.id == shot.id
        let width = max(68, CGFloat(shot.durationSeconds) * 14)
        let res = (shot.preferredResolution ?? dramaStore.project.resolution).shortLabel
        let progress = progressStore.activeShotProgressByID[shot.id]
            ?? dramaStore.activeShotProgressByID[shot.id]

        return Button {
            selectedShotID = shot.id
            Haptics.select()
        } label: {
            ZStack(alignment: .bottomLeading) {
                WuMindClipThumbnail(store: dramaStore, take: shot.activeTake) { thumb in
                    if let thumb {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                    } else if shot.keyframeImageBase64 != nil {
                        WuMindAsyncBase64ThumbnailView(base64: shot.keyframeImageBase64, maxPixelSize: 300) { WuMindStudioTheme.klingTileFill }
                    } else {
                        WuMindStudioTheme.klingTileFill
                    }
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.78)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 1) {
                    if let pct = progress?.percent {
                        Text("\(pct)%")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.klingLimeStart)
                    }
                    HStack(spacing: 4) {
                        Text("#\(index + 1)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                        Text(res)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(res.contains("480") ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.officialCyan)
                    }
                }
                .padding(5)

                VStack {
                    HStack(spacing: 3) {
                        Spacer()
                        if shot.isLocked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(3)
                                .background(WuMindStudioTheme.klingLimeStart, in: Circle())
                        }
                        if let qa = shot.qaReport {
                            Circle()
                                .fill(qa.status == .passed ? WuMindStudioTheme.economyGreen : (qa.status == .failed ? Color.red : Color.orange))
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                        }
                    }
                    Spacer()
                }
                .padding(4)
            }
            .frame(width: width, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? WuMindStudioTheme.klingLimeStart : WuMindStudioTheme.klingRimBorder, lineWidth: isSelected ? 2 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func actionPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            WuMindCinemaPill(title, icon: icon)
        }
        .buttonStyle(.plain)
    }

    private func syncPlayer() {
        guard let shot = activeShot,
              let take = shot.activeTake,
              let url = dramaStore.mediaURL(for: take) else {
            previewPlayer?.pause()
            previewPlayer = nil
            return
        }
        previewPlayer?.pause()
        WuMindShortDramaAudioSession.activatePlayback()
        previewPlayer = AVPlayer(url: url)
    }

    private func cycleTransition() {
        let all = WuMindDramaTransitionStyle.allCases
        if let idx = all.firstIndex(of: dramaStore.project.transitionStyle) {
            let next = all[(idx + 1) % all.count]
            dramaStore.setTransitionStyle(next)
            Haptics.select()
        }
    }

    private func moveActiveShot(offset: Int) {
        guard let shot = activeShot,
              let idx = shots.firstIndex(where: { $0.id == shot.id }) else { return }
        let target = idx + offset
        guard target >= 0, target < shots.count else { return }
        dramaStore.moveShot(fromIndex: idx, toIndex: target)
        Haptics.tap()
    }
}
