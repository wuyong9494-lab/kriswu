import Foundation
import ImageIO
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

    @discardableResult
    private func persist() -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(assets)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            lastError = "角色资产未写入本机，请检查存储空间。已停止后续生成。"
            return false
        }
    }

    @discardableResult
    func addAsset(_ asset: WuMindCharacterAsset) -> Bool {
        var copy = asset
        copy.updatedAt = Date()
        guard !assets.contains(where: { $0.id == copy.id }) else { return false }
        lastNotice = nil
        assets.insert(copy, at: 0)
        guard persist() else { assets.removeFirst(); return false }
        lastError = nil
        lastNotice = "已保存角色「\(copy.name)」。"
        return true
    }

    func updateAsset(_ asset: WuMindCharacterAsset) {
        guard let idx = assets.firstIndex(where: { $0.id == asset.id }) else { return }
        var copy = asset
        copy.updatedAt = Date()
        let previous = assets[idx]
        assets[idx] = copy
        if !persist() { assets[idx] = previous }
    }

    func deleteAsset(id: UUID) {
        let previous = assets
        assets.removeAll { $0.id == id }
        if !persist() { assets = previous }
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
        return addAsset(asset) ? assets.first : nil
    }

    @discardableResult
    func importFromDramaCharacter(_ character: WuMindDramaCharacter) -> WuMindCharacterAsset? {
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
            lastNotice = nil
            let previous = assets[existingIdx]
            assets[existingIdx] = updated
            guard persist() else { assets[existingIdx] = previous; return nil }
            lastError = nil
            lastNotice = "已更新资产库角色「\(updated.name)」。"
            return updated
        }
        let fresh = WuMindCharacterAsset.from(character)
        return addAsset(fresh) ? assets.first : nil
    }

    struct TurnaroundPlan {
        let asset: WuMindCharacterAsset
        let model: WuMindCatalogModel
        let gateway: String
        let owner: String
        let session: UUID
        let role: AppUserAccessRole
        let registeredRole: String
        var count: Int { max(0, 3 - asset.turnaroundCount) }

        var estimate: String {
            guard model.pricingMode == "per_image", model.unitPriceYuan.isFinite, model.unitPriceYuan > 0 else {
                return "费用暂无法估算，可能产生扣费。"
            }
            return String(format: "按当前单价预计 ¥%.4f，以实际账单为准。", model.unitPriceYuan * Double(count))
        }
    }

    func prepareTurnaround(for assetID: UUID) -> TurnaroundPlan? {
        lastNotice = nil
        guard !generatingAssetIDs.contains(assetID),
              let asset = assets.first(where: { $0.id == assetID }), asset.turnaroundCount < 3 else { return nil }
        let chatStore = WuMindStore.shared
        guard chatStore.channel == .managed, chatStore.hasGatewayURL, !chatStore.managedAccountID.isEmpty else {
            lastError = "请登录并选择内置通道后生成三视图。网关不可用时请联系管理员。"
            return nil
        }
        let imageModels = chatStore.enabledManagedImageModels
        guard let model = imageModels.first(where: { $0.id.lowercased().contains("gemini-3.1-flash-image") })
            ?? imageModels.first(where: { $0.id.lowercased().contains("gemini-2.5-flash-image") })
            ?? imageModels.first(where: { $0.id.lowercased().contains("gpt-image-1") })
            ?? imageModels.first else {
            lastError = "当前未启用可用生图模型，无法自动生成三视图。"
            return nil
        }

        return TurnaroundPlan(
            asset: asset, model: model, gateway: chatStore.gatewayBaseURL,
            owner: chatStore.managedAccountID, session: chatStore.managedSessionID,
            role: AppAccountManager.shared.accessRole, registeredRole: chatStore.registeredRole
        )
    }

    // Recheck on both sides of every await. Never continue on a different
    // account/model or overwrite a newer version of the asset.
    private func stillAuthorized(_ plan: TurnaroundPlan, asset: WuMindCharacterAsset) -> Bool {
        let store = WuMindStore.shared
        guard !Task.isCancelled, store.channel == .managed, store.hasGatewayURL,
              store.gatewayBaseURL == plan.gateway, store.managedSessionID == plan.session,
              store.managedAccountID == plan.owner, store.registeredRole == plan.registeredRole,
              AppAccountManager.shared.accessRole == plan.role,
              let active = store.enabledManagedImageModels.first(where: { $0.id == plan.model.id }),
              active.enabled, active.upstreamProvider == plan.model.upstreamProvider,
              active.provider == plan.model.provider, active.pricingMode == plan.model.pricingMode,
              active.unitPriceYuan == plan.model.unitPriceYuan, active.priceVersion == plan.model.priceVersion,
              assets.first(where: { $0.id == asset.id }) == asset else {
            lastNotice = nil
            lastError = "账号、通道、模型或角色已更改，已停止后续生成。请核对账单与已有图片后再试。"
            return false
        }
        return true
    }

    func generateTurnaroundViews(_ plan: TurnaroundPlan) {
        let target = plan.asset
        let assetID = target.id
        guard plan.count > 0, !generatingAssetIDs.contains(assetID), stillAuthorized(plan, asset: target) else { return }
        generatingAssetIDs.insert(assetID)
        lastError = nil
        lastNotice = "正在为「\(target.name)」补齐 \(plan.count) 张定妆照…"
        let chatStore = WuMindStore.shared
        let gateway = plan.gateway
        let baseDesc = [target.appearancePrompt, target.wardrobeNotes].filter { !$0.isEmpty }.joined(separator: "，")
        let effectiveDesc = baseDesc.isEmpty ? target.name : baseDesc
        let modelID = plan.model.id

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.generatingAssetIDs.remove(assetID) }
            guard self.stillAuthorized(plan, asset: target) else { return }
            do {
                let token = try await chatStore.ensureManagedAccount()
                let client = WuMindGatewayClient()
                var updated = target
                let shots: [(WritableKeyPath<WuMindCharacterAsset, String?>, String, String, String)] = [
                    (\.frontPortraitBase64, "电影级角色正面定妆照，\(effectiveDesc)，纯深灰影棚背景，柔光，五官清晰对称，无文字无水印，写实摄影", "1024x1024", "3:4"),
                    (\.sidePortraitBase64, "电影级角色45度侧面肖像定妆照，保持与正面同一人同一张脸与发型服装，\(effectiveDesc)，纯深灰影棚背景，无文字无水印", "1024x1024", "3:4"),
                    (\.fullBodyPortraitBase64, "电影级角色全身立绘定妆照，头到脚完整入画，保持同一张脸与服装鞋履一致，\(effectiveDesc)，纯深灰影棚背景，无文字无水印", "1024x1536", "9:16"),
                ]
                for (key, prompt, size, ratio) in shots {
                    guard (updated[keyPath: key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    guard self.stillAuthorized(plan, asset: updated) else { return }
                    let result = try await client.generateManagedImages(
                        gatewayURL: gateway,
                        userToken: token,
                        modelID: modelID,
                        prompt: prompt,
                        size: size,
                        aspectRatio: ratio
                    )
                    guard self.stillAuthorized(plan, asset: updated) else { return }
                    guard let first = result.data.first, let image = Self.decodeUIImage(from: first.b64_json),
                          let uri = Self.jpegDataURI(from: image),
                          let index = self.assets.firstIndex(where: { $0.id == assetID }) else {
                        self.lastNotice = nil
                        self.lastError = "未收到可用图片，已停止后续生成。请核对账单和已有图片。"
                        return
                    }
                    updated[keyPath: key] = uri
                    updated.updatedAt = Date()
                    self.assets[index] = updated
                    guard self.persist() else {
                        self.lastNotice = nil
                        return
                    }
                }
                self.lastNotice = "「\(updated.name)」三视图已保存。"
                Haptics.success()
            } catch {
                self.lastNotice = nil
                self.lastError = "三视图生成中断，已保留完成的图片。请先核对账单和网络，再手动补齐缺图。"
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
        let thumbnailCache: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 120
            c.totalCostLimit = 32 * 1024 * 1024
            return c
        }()
    }

    nonisolated private static let imageCache = DecodedImageCache()

    /// O(1) cache key avoiding full-string trimming/splitting/counting on multi-hundred-KB base64 URIs.
    nonisolated static func fastCacheKey(for base64OrURI: String?) -> String? {
        guard let raw = base64OrURI, !raw.isEmpty else { return nil }
        let utf8 = raw.utf8
        let totalCount = utf8.count
        let prefixScanLimit = min(totalCount, 64)
        var startIdx = utf8.startIndex
        let scanEnd = utf8.index(startIdx, offsetBy: prefixScanLimit)

        // Skip leading ASCII whitespace in O(1)
        while startIdx < scanEnd {
            let b = utf8[startIdx]
            if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                startIdx = utf8.index(after: startIdx)
            } else {
                break
            }
        }
        guard startIdx < utf8.endIndex else { return nil }

        // If a data URI comma appears within the first 64 bytes, advance past it.
        var commaIdx: String.UTF8View.Index?
        var cur = startIdx
        while cur < scanEnd {
            if utf8[cur] == 0x2C { // ','
                commaIdx = cur
                break
            }
            cur = utf8.index(after: cur)
        }
        let payloadStart = commaIdx.map { utf8.index(after: $0) } ?? startIdx
        guard payloadStart < utf8.endIndex else { return nil }

        let payloadLen = utf8.distance(from: payloadStart, to: utf8.endIndex)
        let headLen = min(32, payloadLen)
        let headEnd = utf8.index(payloadStart, offsetBy: headLen)
        let head = String(decoding: utf8[payloadStart..<headEnd], as: UTF8.self)

        // Skip trailing ASCII whitespace in O(1) (at most 16 bytes)
        var endIdx = utf8.endIndex
        var trailingChecked = 0
        while endIdx > payloadStart && trailingChecked < 16 {
            let prev = utf8.index(before: endIdx)
            let b = utf8[prev]
            if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                endIdx = prev
                trailingChecked += 1
            } else {
                break
            }
        }
        let trimmedLen = utf8.distance(from: payloadStart, to: endIdx)
        guard trimmedLen > 0 else { return nil }
        let tailLen = min(32, trimmedLen)
        let tailStart = utf8.index(endIdx, offsetBy: -tailLen)
        let tail = String(decoding: utf8[tailStart..<endIdx], as: UTF8.self)
        return "\(trimmedLen)_\(head)_\(tail)"
    }

    nonisolated private static func payloadData(from base64OrURI: String) -> Data? {
        let utf8 = base64OrURI.utf8
        let scanLimit = min(utf8.count, 64)
        var cur = utf8.startIndex
        let scanEnd = utf8.index(cur, offsetBy: scanLimit)
        var payloadStart = utf8.startIndex
        while cur < scanEnd {
            if utf8[cur] == 0x2C { // ','
                payloadStart = utf8.index(after: cur)
                break
            }
            cur = utf8.index(after: cur)
        }
        let slice = (payloadStart > utf8.startIndex) ? base64OrURI[payloadStart...] : base64OrURI[...]
        return Data(base64Encoded: String(slice), options: .ignoreUnknownCharacters)
    }

    static func decodeUIImage(from base64OrURI: String?) -> UIImage? {
        guard let raw = base64OrURI, let key = fastCacheKey(for: raw) else { return nil }
        let nsKey = key as NSString
        if let cached = imageCache.cache.object(forKey: nsKey) {
            return cached
        }
        guard let data = payloadData(from: raw),
              let image = UIImage(data: data) else { return nil }
        imageCache.cache.setObject(image, forKey: nsKey)
        return image
    }

    /// Synchronous O(1) cache lookup for pre-downsampled thumbnails (zero flicker on SwiftUI reuse).
    nonisolated static func cachedThumbnail(from base64OrURI: String?, maxPixelSize: Int) -> UIImage? {
        guard let key = fastCacheKey(for: base64OrURI) else { return nil }
        let thumbKey = "\(key)@\(maxPixelSize)" as NSString
        return imageCache.thumbnailCache.object(forKey: thumbKey)
    }

    /// Decodes base64 and downsamples off the main thread using ImageIO, caching the resulting bitmap.
    nonisolated static func decodeThumbnailOffMain(from base64OrURI: String?, maxPixelSize: Int) async -> UIImage? {
        guard let raw = base64OrURI, let key = fastCacheKey(for: raw) else { return nil }
        let thumbKey = "\(key)@\(maxPixelSize)"
        if let cached = imageCache.thumbnailCache.object(forKey: thumbKey as NSString) {
            return cached
        }
        if let fullCached = imageCache.cache.object(forKey: key as NSString) {
            return fullCached
        }
        let targetMax = max(32, maxPixelSize)
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = payloadData(from: raw) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
                return nil
            }
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: targetMax
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                return nil
            }
            let image = UIImage(cgImage: cgImage)
            let cost = cgImage.bytesPerRow * cgImage.height
            imageCache.thumbnailCache.setObject(image, forKey: thumbKey as NSString, cost: cost)
            return image
        }.value
    }
}
