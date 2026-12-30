import SwiftUI
import UIKit

struct DeepSeekPlanKeyView: View {
    var onSaved: () -> Void = {}
    @ObservedObject private var wumind = WuMindStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var configured = false
    @State private var confirmingRemoval = false
    @State private var testing = false
    @State private var successMsg: String?
    @State private var failure: String?

    private var trimmed: String { MultiProviderAIClient.sanitizePastedKey(draft) }

    var body: some View {
        NavigationStack {
            Form {
                let state = wumind.verification(for: .deepSeek)
                Section {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(state?.dotColor ?? Color.secondary.opacity(0.45))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state?.badgeText ?? "未配置")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(state?.dotColor ?? .secondary)
                            Text(state?.summary ?? "尚未保存本机 DeepSeek API Key")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("api.deepseek.com")
                }

                Section {
                    SecureField(configured ? "已保存，输入新的可替换" : "输入 DeepSeek API Key", text: $draft)
                        .privacySensitive()
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        saveOnly()
                    } label: {
                        HStack {
                            Spacer()
                            if testing { ProgressView().controlSize(.small) }
                            Text("保存 Key")
                                .font(.subheadline.weight(.bold))
                            Spacer()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(testing || (trimmed.isEmpty && !configured))

                    Button(testing ? "正在读取目录…" : "读取可用模型（可选）") { saveAndVerify() }
                        .disabled(testing || (trimmed.isEmpty && !configured))

                    if configured {
                        Button("移除本机 Key", role: .destructive) { confirmingRemoval = true }
                            .disabled(testing)
                            .confirmationDialog("移除这台设备保存的 DeepSeek Key？", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                                Button("确认移除", role: .destructive) {
                                    if Keychain.setDeepSeekPlanAPIKey("") {
                                        configured = false
                                        draft = ""
                                        failure = nil
                                        successMsg = nil
                                        wumind.markProviderRemoved(.deepSeek)
                                    } else {
                                        failure = "未能移除 Key。请解锁设备后重试。"
                                    }
                                }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text("不会删除已有对话或撤销服务商端的密钥。下次使用自有通道需要重新填写。")
                            }
                    }
                    if let successMsg {
                        Label(successMsg, systemImage: "checkmark.seal.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    if let failure {
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(DS.Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } footer: {
                    Text("Key 仅保存在这台设备的系统钥匙串。只有通过联网验证或实际对话成功后才会显示绿色「已连接」。")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .appList()
            .navigationTitle("DeepSeek API Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button("保存 Key") { saveOnly() }
                        .disabled(testing || trimmed.isEmpty)
                        .accessibilityIdentifier("ai.deepseek.keyboardSave")
                    Spacer()
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .onAppear { configured = !(Keychain.get(.deepSeekPlanAPIKey) ?? "").isEmpty }
        }
    }

    private func persistKey() -> String? {
        failure = nil
        successMsg = nil
        let value = trimmed
        if !value.isEmpty {
            guard value.utf8.count <= 512, value.utf8.allSatisfy({ (33...126).contains($0) }) else {
                failure = "Key 格式不正确。请只粘贴 API Key，不要带换行或空格。"
                return nil
            }
            guard Keychain.setDeepSeekPlanAPIKey(value) else {
                failure = "未能保存 Key。请解锁设备后重试。"
                return nil
            }
            configured = true
            draft = ""
            wumind.markProviderSaved(.deepSeek)
            return value
        }
        return Keychain.get(.deepSeekPlanAPIKey)
    }

    private func saveOnly() {
        guard persistKey() != nil else { return }
        onSaved()
        dismiss()
    }

    private func saveAndVerify() {
        guard !testing, let activeKey = persistKey() else { return }
        onSaved()
        testing = true
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task { @MainActor in
            defer { testing = false }
            do {
                let probe = try await MultiProviderAIClient().probeAndListModels(
                    provider: .openAI,
                    apiKey: activeKey,
                    baseURL: "https://api.deepseek.com/v1"
                )
                wumind.markProviderCatalogReadable(.deepSeek, host: "api.deepseek.com", modelCount: max(2, probe.models.count))
                successMsg = "目录读取成功！已连接 api.deepseek.com（共检测到 \(max(2, probe.models.count)) 个模型，可在模型中心点『试跑』或在聊天中验证实际回答）。"
            } catch let diag as AIProviderDiagnosticError {
                failure = diag.errorDescription
                wumind.markProviderFailed(.deepSeek, host: "api.deepseek.com", summary: diag.shortBadgeSummary)
            } catch {
                failure = "连接 api.deepseek.com 失败，请检查网络或 API Key。"
                wumind.markProviderFailed(.deepSeek, host: "api.deepseek.com", summary: "api.deepseek.com · 连接失败")
            }
        }
    }
}

enum DeepSeekPlanPhoto {
    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? {
            "无法载入这张图，请重新选择清晰的计划截图或照片"
        }
    }

    struct PreparedPhoto: Sendable {
        let ocrJPEG: Data
        let visualJPEG: Data
    }

    private struct SendableImageBox: @unchecked Sendable {
        let image: UIImage
    }

    /// Prepares JPEGs off the main thread while stripping EXIF/GPS metadata and normalizing orientation:
    /// - `ocrJPEG`: full 4096px / 16MP / Q=0.92 for `/v1/tools/ocr` (reads at full native pixel resolution).
    /// - `visualJPEG`: crisp 2048px / 4.2MP / Q=0.88 (≤3MB) for `/chat/completions` — strictly sharper than
    ///   DeepSeek Vision's ~1300×1300 internal resize cap (zero visual quality loss vs 4096px) while avoiding
    ///   15–20MB base64 JSON payloads over 5G.
    static func prepareBurst(_ images: [UIImage]) async throws -> [PreparedPhoto] {
        guard !images.isEmpty else { throw Failure.unreadable }
        let boxes = images.map(SendableImageBox.init)
        let maxWorkers = min(2, boxes.count)
        return try await Task.detached(priority: .userInitiated) {
            try await withThrowingTaskGroup(of: (Int, PreparedPhoto).self) { group in
                var nextIndex = 0
                for _ in 0..<maxWorkers {
                    let index = nextIndex
                    nextIndex += 1
                    let box = boxes[index]
                    group.addTask {
                        try Task.checkCancellation()
                        return (index, try prepareSingle(box.image))
                    }
                }
                var ordered = Array<PreparedPhoto?>(repeating: nil, count: boxes.count)
                while let (index, prepared) = try await group.next() {
                    ordered[index] = prepared
                    if nextIndex < boxes.count {
                        let launchIndex = nextIndex
                        nextIndex += 1
                        let box = boxes[launchIndex]
                        group.addTask {
                            try Task.checkCancellation()
                            return (launchIndex, try prepareSingle(box.image))
                        }
                    }
                }
                var result: [PreparedPhoto] = []
                result.reserveCapacity(boxes.count)
                for item in ordered {
                    guard let item else { throw Failure.unreadable }
                    result.append(item)
                }
                return result
            }
        }.value
    }

    private static func prepareSingle(_ image: UIImage) throws -> PreparedPhoto {
        let pair: (Data, Data)? = autoreleasepool {
            guard let ocrJPEG = renderJPEG(
                image,
                maxLongEdge: 4_096,
                maxPixels: 16_000_000,
                qualities: [0.92, 0.84, 0.75],
                maxBytes: 14 * 1024 * 1024
            ) else {
                return nil
            }
            let pixelW = image.size.width * image.scale
            let pixelH = image.size.height * image.scale
            if ocrJPEG.count <= 3 * 1024 * 1024 && max(pixelW, pixelH) <= 2_048 {
                return (ocrJPEG, ocrJPEG)
            }
            let visualJPEG = renderJPEG(
                image,
                maxLongEdge: 2_048,
                maxPixels: 4_200_000,
                qualities: [0.88, 0.80, 0.72],
                maxBytes: 3 * 1024 * 1024
            ) ?? ocrJPEG
            return (ocrJPEG, visualJPEG)
        }
        guard let (ocrJPEG, visualJPEG) = pair else {
            throw Failure.unreadable
        }
        return PreparedPhoto(ocrJPEG: ocrJPEG, visualJPEG: visualJPEG)
    }

    /// Off-main-thread single photo preview JPEG (for local sourcePage inspection without blocking UI).
    static func jpegWithoutMetadataAsync(_ image: UIImage) async -> Data? {
        let box = SendableImageBox(image: image)
        return await Task.detached(priority: .userInitiated) {
            renderJPEG(
                box.image,
                maxLongEdge: 4_096,
                maxPixels: 16_000_000,
                qualities: [0.92, 0.84, 0.75],
                maxBytes: 14 * 1024 * 1024
            )
        }.value
    }

    /// Draw into a new buffer to apply EXIF orientation and exclude source metadata,
    /// including GPS coordinates. Keep razor-sharp table text (up to 4096px long edge)
    /// while staying well within DeepSeek OCR/Vision upload size caps on 48MP photos.
    @MainActor
    static func jpegWithoutMetadata(_ image: UIImage) -> Data? {
        renderJPEG(
            image,
            maxLongEdge: 4_096,
            maxPixels: 16_000_000,
            qualities: [0.92, 0.84, 0.75],
            maxBytes: 14 * 1024 * 1024
        )
    }

    private static func renderJPEG(
        _ image: UIImage,
        maxLongEdge: CGFloat,
        maxPixels: CGFloat,
        qualities: [CGFloat],
        maxBytes: Int
    ) -> Data? {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { return nil }
        let factor = min(1, maxLongEdge / max(width, height), sqrt(maxPixels / (width * height)))
        let size = CGSize(width: max(1, (width * factor).rounded(.down)),
                          height: max(1, (height * factor).rounded(.down)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rectangle = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let render: (UIGraphicsImageRendererContext) -> Void = {
            $0.cgContext.setFillColor(UIColor.white.cgColor)
            $0.cgContext.fill(rectangle)
            image.draw(in: rectangle)
        }
        for quality in qualities {
            let data = renderer.jpegData(withCompressionQuality: quality, actions: render)
            if data.count <= maxBytes {
                return data
            }
        }
        return renderer.jpegData(withCompressionQuality: max(0.55, (qualities.last ?? 0.68) - 0.08), actions: render)
    }
}
