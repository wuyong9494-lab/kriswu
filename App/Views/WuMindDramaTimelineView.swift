import AVKit
import SwiftUI

/// Cinema Darkroom **Director Console (导演片场)** for Short-Drama Studio:
/// - Top 55%: live 9:16 stage with subtitle overlay
/// - Middle: magnetic horizontal filmstrip video track + dialogue waveform strip + subtitle track strip
/// - Bottom: active-shot quick director bar (Reshoot / Motion Brush / 6-Axis Cam / Extend +5s / Lip-Sync / 1080p Upgrade)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Hero Stage
            stageView

            // Magnetic Filmstrip Track + Audio Waveform + Subtitle Strip
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Label("磁吸时间线 · \(shots.count) 镜", systemImage: "film")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    Spacer()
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
                    if draftCount > 0 {
                        Button(action: onUpgrade1080p) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.circle.fill")
                                Text("升档 \(draftCount) 镜 1080P")
                            }
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(WuMindStudioTheme.economyGreen, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        // Video Filmstrip Track
                        HStack(spacing: 6) {
                            ForEach(Array(shots.enumerated()), id: \.element.id) { idx, shot in
                                filmstripTile(index: idx, shot: shot)
                                if idx < shots.count - 1 {
                                    Button {
                                        cycleTransition()
                                    } label: {
                                        Image(systemName: "arrow.left.arrow.right")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                            .frame(width: 18, height: 18)
                                            .background(WuMindStudioTheme.cinemaElevated, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // Dialogue / Audio Waveform Track
                        HStack(spacing: 6) {
                            ForEach(shots) { shot in
                                let width = max(68, CGFloat(shot.durationSeconds) * 14)
                                let hasDialogue = !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                HStack(spacing: 2) {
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
                                    (hasDialogue ? WuMindStudioTheme.officialCyan : Color.white).opacity(hasDialogue ? 0.14 : 0.05),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                if shot.id != shots.last?.id {
                                    Spacer().frame(width: 18)
                                }
                            }
                        }

                        // Subtitle Track
                        HStack(spacing: 6) {
                            ForEach(shots) { shot in
                                let width = max(68, CGFloat(shot.durationSeconds) * 14)
                                Text(shot.dialogue.isEmpty ? "—" : shot.dialogue)
                                    .font(.system(size: 9))
                                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .frame(width: width, height: 18, alignment: .leading)
                                    .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 5))
                                if shot.id != shots.last?.id {
                                    Spacer().frame(width: 18)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(10)
            .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1))

            // Quick Director Action Bar for active shot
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

    private var stageView: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black)

            if let player = previewPlayer {
                VideoPlayer(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else if let shot = activeShot,
                      let img = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64)
                        ?? WuMindCharacterVaultStore.decodeUIImage(from: dramaStore.project.character(for: shot)?.referenceImageBase64) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "clapperboard.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                    Text(shots.isEmpty ? "先生成剧本或加载示例分镜" : "点击下方时间线镜头预览或开始出片")
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
            }

            if let shot = activeShot {
                VStack {
                    HStack(spacing: 6) {
                        let res = (shot.preferredResolution ?? dramaStore.project.resolution).shortLabel
                        WuMindCinemaPill(res, tint: res.contains("480") ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.officialCyan)
                        WuMindCinemaPill("\(Int(shot.durationSeconds))s", icon: "clock")
                        WuMindCinemaPill(shot.cameraFraming.label)
                        Spacer(minLength: 0)
                    }
                    .padding(10)

                    Spacer(minLength: 0)

                    if !shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(shot.dialogue)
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
        .frame(height: 250)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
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
                if let take = shot.activeTake, let thumb = dramaStore.takeThumbnails[take.id] {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else if let kf = WuMindCharacterVaultStore.decodeUIImage(from: shot.keyframeImageBase64) {
                    Image(uiImage: kf)
                        .resizable()
                        .scaledToFill()
                } else {
                    WuMindStudioTheme.cinemaElevated
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 1) {
                    if let pct = progress?.percent {
                        Text("\(pct)%")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.officialCyan)
                    }
                    HStack(spacing: 4) {
                        Text("#\(index + 1)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                        Text(res)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(res.contains("480") ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.officialCyan)
                    }
                }
                .padding(5)
            }
            .frame(width: width, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? WuMindStudioTheme.cinemaTextPrimary : WuMindStudioTheme.cinemaBorder, lineWidth: isSelected ? 2 : 1)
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
