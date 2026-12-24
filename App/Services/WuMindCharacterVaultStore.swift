import Foundation
import UIKit

/// Persistent cross-project Character Asset Vault (3-view turnaround face lock + fixed voice preset).
/// Stored atomically under Application Support/WuMindCharacterVault/assets_v1.json (keeps internal path stable).
@MainActor
final class WuMindCharacterVaultStore: ObservableObject {
    static let shared = WuMindCharacterVaultStore()

    @Published private(set) var assets: [WuMindCharacterAsset] = []
    @Published var generatingAssetIDs: Set<UUID> = []
    @Published var lastError: String?
    @Published var lastNotice: String?

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("WuMindCharacterVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("assets_v1.json")
        loadFromDisk()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([WuMindCharacterAsset].self, from: data) else {
            assets = []
            return
        }
        assets = decoded
    }

    private func persist() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(assets)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            lastError = "保存角色资产库失败：\(error.localizedDescription)"
        }
    }

    func addAsset(_ asset: WuMindCharacterAsset) {
        var copy = asset
        copy.updatedAt = Date()
        assets.insert(copy, at: 0)
        persist()
        lastNotice = "已将「\(copy.name)」存入角色资产库，跨剧可永久复用。"
    }

    func updateAsset(_ asset: WuMindCharacterAsset) {
        guard let idx = assets.firstIndex(where: { $0.id == asset.id }) else { return }
        var copy = asset
        copy.updatedAt = Date()
        assets[idx] = copy
        persist()
    }

    func deleteAsset(id: UUID) {
        assets.removeAll { $0.id == id }
        persist()
    }

    @discardableResult
    func saveImageAsAsset(name: String, image: UIImage, appearancePrompt: String = "", voicePreset: WuMindDramaVoicePreset = .warmFemale) -> WuMindCharacterAsset? {
        guard let dataURI = Self.jpegDataURI(from: image) else { return nil }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let asset = WuMindCharacterAsset(
            name: cleanName.isEmpty ? "新角色 \(assets.count + 1)" : cleanName,
            appearancePrompt: appearancePrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            voicePreset: voicePreset,
            frontPortraitBase64: dataURI
        )
        addAsset(asset)
        return asset
    }

    @discardableResult
    func importFromDramaCharacter(_ character: WuMindDramaCharacter) -> WuMindCharacterAsset {
        if let existingIdx = assets.firstIndex(where: { $0.name == character.name }) {
            var updated = assets[existingIdx]
            if let ref = character.referenceImageBase64, !ref.isEmpty {
                updated.frontPortraitBase64 = ref
            }
            if !character.appearanceTag.isEmpty {
                updated.appearancePrompt = character.appearanceTag
            }
            if !character.roleSummary.isEmpty {
                updated.roleSummary = character.roleSummary
            }
            updated.voicePreset = character.voicePreset
            updated.updatedAt = Date()
            assets[existingIdx] = updated
            persist()
            lastNotice = "已更新资产库角色「\(updated.name)」。"
            return updated
        }
        let fresh = WuMindCharacterAsset.from(character)
        addAsset(fresh)
        return fresh
    }

    /// Generates missing turnaround views (front, side profile, full body) via the active managed image model.
    func generateTurnaroundViews(for assetID: UUID) {
        guard !generatingAssetIDs.contains(assetID),
              let idx = assets.firstIndex(where: { $0.id == assetID }) else { return }
        let target = assets[idx]
        let chatStore = WuMindStore.shared
        guard chatStore.channel == .managed, chatStore.hasGatewayURL else {
            lastError = "生成三视图定妆包需要开启 Yong 内置通道。"
            return
        }
        let imageModels = chatStore.enabledManagedImageModels
        guard let model = imageModels.first(where: { $0.id.lowercased().contains("gemini-3.1-flash-image") })
            ?? imageModels.first(where: { $0.id.lowercased().contains("gemini-2.5-flash-image") })
            ?? imageModels.first(where: { $0.id.lowercased().contains("gpt-image-1") })
            ?? imageModels.first else {
            lastError = "当前未启用可用生图模型，无法自动生成三视图。"
            return
        }

        generatingAssetIDs.insert(assetID)
        lastError = nil
        lastNotice = "正在为「\(target.name)」生成正面 / 侧面 / 全身三视图锁脸包…"
        let gateway = chatStore.gatewayBaseURL
        let baseDesc = [target.appearancePrompt, target.wardrobeNotes].filter { !$0.isEmpty }.joined(separator: "，")
        let effectiveDesc = baseDesc.isEmpty ? target.name : baseDesc
        let hasFront = !(target.frontPortraitBase64 ?? "").isEmpty
        let hasSide = !(target.sidePortraitBase64 ?? "").isEmpty
        let hasFull = !(target.fullBodyPortraitBase64 ?? "").isEmpty
        let modelID = model.id

        Task { @MainActor [weak self] in
            defer { self?.generatingAssetIDs.remove(assetID) }
            guard let self else { return }
            do {
                let token = try await chatStore.ensureManagedAccount()
                let client = WuMindGatewayClient()
                var updated = target

                if !hasFront {
                    let prompt = "电影级角色正面定妆照，\(effectiveDesc)，纯深灰影棚背景，柔光，五官清晰对称，无文字无水印，写实摄影"
                    let res = try await client.generateManagedImages(
                        gatewayURL: gateway,
                        userToken: token,
                        modelID: modelID,
                        prompt: prompt,
                        size: "1024x1024",
                        aspectRatio: "3:4"
                    )
                    if let first = res.data.first, let img = Self.decodeUIImage(from: first.b64_json) {
                        updated.frontPortraitBase64 = Self.jpegDataURI(from: img)
                    }
                }
                if !hasSide {
                    let prompt = "电影级角色45度侧面肖像定妆照，保持与正面同一人同一张脸与发型服装，\(effectiveDesc)，纯深灰影棚背景，无文字无水印"
                    let res = try await client.generateManagedImages(
                        gatewayURL: gateway,
                        userToken: token,
                        modelID: modelID,
                        prompt: prompt,
                        size: "1024x1024",
                        aspectRatio: "3:4"
                    )
                    if let first = res.data.first, let img = Self.decodeUIImage(from: first.b64_json) {
                        updated.sidePortraitBase64 = Self.jpegDataURI(from: img)
                    }
                }
                if !hasFull {
                    let prompt = "电影级角色全身立绘定妆照，头到脚完整入画，保持同一张脸与服装鞋履一致，\(effectiveDesc)，纯深灰影棚背景，无文字无水印"
                    let res = try await client.generateManagedImages(
                        gatewayURL: gateway,
                        userToken: token,
                        modelID: modelID,
                        prompt: prompt,
                        size: "1024x1536",
                        aspectRatio: "9:16"
                    )
                    if let first = res.data.first, let img = Self.decodeUIImage(from: first.b64_json) {
                        updated.fullBodyPortraitBase64 = Self.jpegDataURI(from: img)
                    }
                }
                self.updateAsset(updated)
                self.lastNotice = "「\(updated.name)」三视图锁脸包已就绪（\(updated.turnaroundCount)/3 角度），多图参考模型将自动调用。"
                Haptics.success()
            } catch {
                self.lastError = "生成三视图失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                Haptics.warning()
            }
        }
    }

    static func jpegDataURI(from image: UIImage, maxDimension: CGFloat = 1024, quality: CGFloat = 0.84) -> String? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = resized.jpegData(compressionQuality: quality) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }

    private final class DecodedImageCache: @unchecked Sendable {
        let cache: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 80
            return c
        }()
    }

    private static let imageCache = DecodedImageCache()

    static func decodeUIImage(from base64OrURI: String?) -> UIImage? {
        guard let raw = base64OrURI?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let clean = raw.components(separatedBy: ",").last ?? raw
        let key = "\(clean.count)_\(clean.prefix(48))_\(clean.suffix(48))" as NSString
        if let cached = imageCache.cache.object(forKey: key) {
            return cached
        }
        guard let data = Data(base64Encoded: clean, options: .ignoreUnknownCharacters),
              let image = UIImage(data: data) else { return nil }
        imageCache.cache.setObject(image, forKey: key)
        return image
    }
}
