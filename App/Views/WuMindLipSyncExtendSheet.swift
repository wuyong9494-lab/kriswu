import AVFoundation
import SwiftUI
import UIKit

/// Unified sheet for **Video Extend (+5s / +10s)** and **Independent Lip-Sync (对口型)**.
/// - Video Extend works immediately out-of-the-box via lossless last-frame continuation, and automatically upgrades to native Kling `video-extend` when official keys are enabled.
/// - Independent Lip-Sync calls Kling Official `lip-sync` when `KLING_ACCESS_KEY` + `KLING_SECRET_KEY` are configured on the gateway, showing live status otherwise.
struct WuMindLipSyncExtendSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case extend = "无缝续写"
        case lipSync = "独立对口型"
        var id: String { rawValue }
    }

    @State var mode: Mode
    let sourceTitle: String
    let localVideoURL: URL?
    let sourceJobID: String?
    let defaultDialogue: String
    let defaultModelID: String
    let defaultResolution: String
    let defaultAspectRatio: String
    var sourceBilledSeconds: Int? = nil
    var extensionPricePerSecond: Double? = nil
    let onSubmitExtend: (String, Int, String?) async -> String?
    let onSubmitLipSync: (String, String, Double) async -> String?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var chatStore = WuMindStore.shared
    @State private var extendPrompt = "无缝延续上一镜的动作、神态、光影与镜头运动"
    @State private var extendSeconds = 5
    @State private var dialogueText = ""
    @State private var selectedVoiceID = "zh-female-1"
    @State private var voiceSpeed = 1.0
    @State private var lastFramePreview: UIImage?
    @State private var lastFrameDataURI: String?
    @State private var isExtracting = false
    @State private var isSubmitting = false
    @State private var confirmCharge = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private static let voices: [(id: String, name: String)] = [
        ("zh-female-1", "温柔女主音"),
        ("zh-female-2", "清亮少女音"),
        ("zh-male-1", "低沉男主音"),
        ("zh-male-2", "爽朗青年音"),
        ("zh-narrator-1", "电影旁白音"),
    ]

    private var hasKlingDirect: Bool {
        chatStore.officialCapabilities?.officialChannels.klingDirect == true
    }

    private var quote: String {
        if mode == .extend {
            guard let rate = extensionPricePerSecond, rate.isFinite, rate > 0 else {
                return "续写 \(extendSeconds) 秒，价格暂不可用。请在提交前核对模型计费。"
            }
            return "续写 \(extendSeconds) 秒，预计 ¥" + String(format: "%.2f", rate * Double(extendSeconds))
        }
        if let billed = sourceBilledSeconds, billed > 0 {
            return "按原片 \(max(5, billed)) 秒计费，预计 ¥" + String(format: "%.2f", 0.65 * Double(max(5, billed)))
        }
        return "按原片时长计费，预计每秒 ¥0.65，至少 5 秒。提交前会核实原片时长。"
    }

    private var submitDisabled: Bool {
        if isSubmitting || chatStore.channel != .managed { return true }
        if mode == .extend { return isExtracting }
        return !hasKlingDirect || sourceJobID?.isEmpty != false || dialogueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("操作类型", selection: $mode) {
                        ForEach(Mode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .studioChoiceStyle()

                    Text("源视频：\(sourceTitle)")
                        .font(.caption)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)

                    if mode == .extend {
                        extendContent
                    } else {
                        lipSyncContent
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(WuMindStudioTheme.economyGreen)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WuMindStudioTheme.economyGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(WuMindStudioTheme.dangerRed)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WuMindStudioTheme.dangerRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }

                    if chatStore.channel != .managed {
                        Text("请先选择内置通道。不会自动切换或提交。")
                            .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                    } else if mode == .lipSync && sourceJobID?.isEmpty != false {
                        Text("请先选择能在原网关查询的源视频。")
                    } else {
                        Text(quote).font(.callout.weight(.medium))
                    }
                    Button {
                        confirmCharge = true
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting { ProgressView() }
                            Text(isSubmitting ? "正在处理，请勿重复提交" : (mode == .extend ? "续写 \(extendSeconds) 秒" : "提交对口型"))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(submitDisabled)
                    .accessibilityIdentifier("wumind.shot.editReview")
                }
                .padding(16)
                .disabled(isSubmitting)
                .frame(maxWidth: DS.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .confirmationDialog("确认使用内置通道？", isPresented: $confirmCharge, titleVisibility: .visible) {
                Button("确认提交") { Task { await runAction() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("\(sourceTitle) · \(defaultResolution) · \(defaultAspectRatio)\n\(quote)\n将产生新任务，最终费用以实际结算为准。")
            }
            .onChange(of: chatStore.managedSessionID) { _ in confirmCharge = false; dismiss() }
            .onChange(of: chatStore.channel) { _ in confirmCharge = false }
            .onChange(of: mode) { _ in errorMessage = nil; statusMessage = nil }
            .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
            .studioEditorKeyboard()
            .navigationTitle(mode == .extend ? "一键续写" : "独立对口型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if dialogueText.isEmpty { dialogueText = defaultDialogue }
                await chatStore.refreshOfficialCapabilities()
                await extractLastFrameIfPossible()
            }
        }
    }

    private var extendContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))) {
                Group {
                    if let lastFramePreview {
                        Image(uiImage: lastFramePreview)
                            .resizable()
                            .scaledToFill()
                    } else if isExtracting {
                        ProgressView().tint(.primary)
                    } else {
                        Image(systemName: "film")
                            .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                    }
                }
                .frame(width: 72, height: 108)
                .background(WuMindStudioTheme.cinemaSurface)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    Text(lastFramePreview != nil ? "已读取尾帧" : (isExtracting ? "正在读取尾帧" : "未能读取本机尾帧"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(lastFramePreview != nil ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.flagshipAmber)
                    if localVideoURL != nil, !isExtracting, lastFramePreview == nil {
                        Button("重新读取尾帧") { Task { await extractLastFrameIfPossible() } }
                    }
                    Text("原生续写取决于原片通道。尾帧接续需要可用画面。")
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    Picker("续写时长", selection: $extendSeconds) {
                        Text("+5s").tag(5)
                        Text("+10s").tag(10)
                    }
                    .studioChoiceStyle()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("接下来发生什么？")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                TextField("描述接下来的动作、台词或运镜…", text: $extendPrompt, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.subheadline)
                    .padding(10)
                    .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1))
            }
        }
    }

    private var lipSyncContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !hasKlingDirect {
                VStack(alignment: .leading, spacing: 6) {
                    Label("待开通可灵官方直连", systemImage: "bolt.slash")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                    Text("请联系管理员开通可灵直连。当前没有提交任务。")
                        .font(.caption2)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WuMindStudioTheme.flagshipAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            } else {
                Label("可灵官方直连已激活 · 支持独立中文对口型", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(WuMindStudioTheme.economyGreen)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("要驱动口型的中文台词")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                TextField("输入要让角色清晰说出的中文台词…", text: $dialogueText, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.subheadline)
                    .padding(10)
                    .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1))
            }

            Picker("音色", selection: $selectedVoiceID) {
                ForEach(Self.voices, id: \.id) { v in
                    Text(v.name).tag(v.id)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("语速")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.2fx", voiceSpeed))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WuMindStudioTheme.officialCyan)
                }
                Slider(value: $voiceSpeed, in: 0.8...1.6, step: 0.05)
                    .tint(WuMindStudioTheme.officialCyan)
            }
        }
    }

    private func extractLastFrameIfPossible() async {
        guard let url = localVideoURL else { return }
        isExtracting = true
        defer { isExtracting = false }
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 0.2 else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1024, height: 1024)
        let target = CMTime(seconds: max(0.05, dur.seconds - 0.12), preferredTimescale: 600)
        if let cg = try? generator.copyCGImage(at: target, actualTime: nil) {
            let ui = UIImage(cgImage: cg)
            lastFramePreview = ui
            lastFrameDataURI = WuMindCharacterVaultStore.jpegDataURI(from: ui)
        }
    }

    private func runAction() async {
        guard !submitDisabled else { return }
        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmitting = false }
        if mode == .extend {
            let err = await onSubmitExtend(extendPrompt, extendSeconds, lastFrameDataURI)
            if let err {
                errorMessage = err
            } else {
                statusMessage = "已提交续写任务，完成后将自动添加到片场！"
                Haptics.success()
                try? await Task.sleep(nanoseconds: 700_000_000)
                dismiss()
            }
        } else {
            let err = await onSubmitLipSync(dialogueText.trimmingCharacters(in: .whitespacesAndNewlines), selectedVoiceID, voiceSpeed)
            if let err {
                errorMessage = err
            } else {
                statusMessage = "已提交独立对口型任务！"
                Haptics.success()
                try? await Task.sleep(nanoseconds: 700_000_000)
                dismiss()
            }
        }
    }
}
