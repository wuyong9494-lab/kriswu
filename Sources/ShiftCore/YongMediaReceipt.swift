import Foundation

/// Local-only projection. Never persist a bearer, provider response or wallet balance in work metadata.
struct YongMediaReceipt: Codable, Equatable, Sendable {
    private(set) var estimate: Double?
    private(set) var reserved: Double?
    private(set) var settled: Double?
    private(set) var released: Double?
    private(set) var exempt: Bool?

    mutating func merge(estimate: Double? = nil, reserved: Double? = nil, final: WuMindBillingReceipt? = nil) {
        func valid(_ n: Double?) -> Double? {
            guard let n, n.isFinite, n >= 0 else { return nil }
            return n
        }
        if self.estimate == nil, let value = valid(estimate), value > 0 { self.estimate = value }
        self.reserved = valid(final?.reservedYuan) ?? valid(reserved) ?? self.reserved
        guard let final, let charge = valid(final.costYuan) else { return }
        settled = charge
        released = valid(final.releasedYuan) ?? released
        exempt = final.adminExempt == true && charge == 0
    }
}

enum YongVideoPolicy {
    /// Never send the first advertised resolution if the requested orientation is missing.
    static func size(aspect: AIVideoTool.AspectRatio, resolution: AIVideoTool.Resolution, advertised: [String]?) -> String? {
        let choices: [String]
        switch (aspect, resolution) {
        case (.landscape16x9, .sd480): choices = ["854x480"]
        case (.portrait9x16, .sd480): choices = ["480x854"]
        case (.square1x1, .sd480): choices = ["480x480"]
        case (.landscape16x9, .hd720): choices = ["1280x720"]
        case (.portrait9x16, .hd720): choices = ["720x1280"]
        case (.square1x1, .hd720): choices = ["720x720", "1024x1024"]
        case (.landscape16x9, .fhd1080): choices = ["1920x1080","1792x1024"]
        case (.portrait9x16, .fhd1080): choices = ["1080x1920","1024x1792"]
        case (.square1x1, .fhd1080): choices = ["1440x1440","1080x1080"]
        }
        guard let advertised, !advertised.isEmpty else { return choices.first }
        return choices.first { advertised.contains($0) }
    }

    static func issue(model: WuMindCatalogModel, first: Bool, last: Bool, references: Int) -> String? {
        let parameters = model.supportedParams
        if first && parameters?.supportsInputReference == false {
            return "该型号不支持首帧，请更换型号或移除首帧。"
        }
        if !first && (last || model.id.lowercased().hasSuffix("-i2v")) {
            return "请先选择首帧图片。"
        }
        if last && parameters?.supportsFirstLastFrame != true {
            return "该型号未声明支持首尾帧，请换用支持首尾帧的型号。"
        }
        if references > 0 && parameters?.supportsSubjectReference != true {
            return "该型号未声明支持角色参考图，请更换型号或取消角色。"
        }
        let count = (first ? 1 : 0) + (last ? 1 : 0) + references
        if let limit = parameters?.maxRefImages, limit >= 0 && count > limit {
            return "已选 \(count) 张参考图，当前型号最多支持 \(limit) 张。请减少素材或更换型号。"
        }
        return nil
    }
}
