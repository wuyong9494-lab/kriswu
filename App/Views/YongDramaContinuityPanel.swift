import SwiftUI

struct YongDramaEditRail: View {
    let beats: [WuMindShortDramaProject.EditBeat]
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: "粗剪 %.1f 秒 · 不含转场重叠", beats.last?.end ?? 0))
                .font(.footnote).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(beats) { beat in
                        Button { open(beat.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("第 \(beat.number) 镜 · \(beat.status)").font(.footnote.weight(.semibold))
                                Text(String(format: "%.1f – %.1f 秒", beat.start, beat.end))
                                    .monospacedDigit().font(.caption)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .frame(minWidth: CGFloat(min(224, max(114, (beat.end - beat.start) * 18))), alignment: .leading)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("yong.drama.beat.\(beat.number)")
                    }
                }
            }
        }
    }
}

@MainActor
struct YongDramaContinuityPanel: View {
    let shot: WuMindDramaShot
    let busy: Bool
    let commitDraft: () -> Void
    @ObservedObject private var store = WuMindShortDramaStore.shared

    private func summary(_ check: WuMindDramaContinuity) -> String {
        let cast = check.cast.map { $0.name + ($0.wardrobe.isEmpty ? "" : " · " + $0.wardrobe) }
        return ([check.group, check.props] + cast).filter { !$0.isEmpty }.joined(separator: " / ")
    }

    var body: some View {
        let issue = shot.continuityIssue(in: store.project)
        let active = WuMindDramaContinuity(shot: shot, project: store.project)
        VStack(alignment: .leading, spacing: 8) {
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
                if let old = shot.continuity {
                    Text("原定妆　" + summary(old)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("当前　" + summary(active)).font(.footnote)
            if let take = shot.activeTake {
                Text("版本 \(take.takeNumber) · \(take.modelID)")
                    .font(.footnote.weight(.semibold))
                if take.hasVideoBillingReceipt == true, let amount = take.actualCostYuan {
                    Text(String(format: "内置视频结算 ¥%.4f", amount)).font(.footnote)
                } else if take.estimatedCostYuan > 0 {
                    Text(String(format: "视频估价 ¥%.4f · 实付以通道账单为准", take.estimatedCostYuan)).font(.footnote)
                }
            }
            Button {
                commitDraft()
                store.setContinuity(shot.continuity == nil || issue != nil, for: shot.id)
            } label: {
                Label(shot.continuity == nil ? "保存脚本并锁定定妆与场景" : (issue == nil ? "解除定妆与场景锁定" : "接受本镜变更并重新锁定"),
                      systemImage: shot.continuity == nil ? "pin" : "pin.fill")
                    .frame(minHeight: 44)
            }
            .disabled(busy || shot.hasPendingVideo || shot.isLocked)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("yong.drama.continuity")
            Text("锁定后，角色、服装、场景描述或道具变化会暂停拍摄，需在此核对。此检查不会发起生成。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
