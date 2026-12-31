import SwiftUI
import UIKit

/// 发数传计划这一次的状态：读到的计划、哪几家已经发了。只在内存里（离开这一页再回来还在，关掉 App 就没了）
struct PassPlanSession: Equatable {
    /// 每次读取都是一批新原图；发出状态不参与图片是否过期的判断。
    var sourceID = UUID()
    /// 每次修改行、表头或本批归属时递增，用于 O(1) 缓存命中判断（避免 200 行逐字段深比较拖慢主线程）。
    var revision: Int = 0
    var fromPhotos = false
    var fromDeepSeek = false
    var rows: [PassPlanRow] = [] {
        didSet { if rows != oldValue { revision &+= 1 } }
    }
    /// 读到的那张表的列（发出去的表照它）；补的、演示的是 nil，用默认的列
    var layout: PassPlan.Layout? {
        didSet { if layout != oldValue { revision &+= 1 } }
    }
    var delivery = PassPlan.DeliveryLedger()
    var confirmedReceipts: [String: Date] { delivery.confirmedReceipts }
    var changesRecordedAt: Date?
    // Set once at real import. Editing a clock or opening an archive does not renew it.
    var importedAt: Date?
    var executionOwner: String?
    var isHistory = false
    var batchRoutes: [String: String] = [:] {
        didSet { if batchRoutes != oldValue { revision &+= 1 } }
    }
    /// 已明确选择的整页照片，仅本批在内存留存；sourcePages 保存多图批次全部页面以便核对页自动定位并逐项裁剪。
    var sourcePage: Data?
    var sourcePages: [Data] = []
    /// 发原图用：表头那一条在照片里的位置，和每一条（表头、每一行）从照片上裁下来的图
    var header: PassPlan.Region?
    var strips: [PassPlan.Region: Data] = [:]
}

/// 发送内容决定检查范围，不能因页面开着「发原图」就放宽文字分享。
enum PassPlanShareItem {
    case originalImage(UIImage)
    case renderedImage(UIImage)
    case text(String)

    var format: PassPlan.DeliveryFormat {
        if case .originalImage = self { return .originalImage }
        return .recognizedContent
    }

    var value: Any {
        switch self {
        case .originalImage(let image), .renderedImage(let image): return image
        case .text(let text): return text
        }
    }
}
