/// 系统分享操作的完成判定，不代表收件人已经收到。
/// 本机操作、取消、错误都不能标记为已发；同一次面板最多回调一次。
public struct ShareCompletionGate: Sendable {
    public enum Activity: Equatable, Sendable {
        case local
        case externalOrUnknown
        case none
    }

    /// 明确属于本机保存、复制或系统内置非发送动作的标识，绝不能触发「已发」状态。
    /// Apple 系统自带活动仅保留邮件与信息（已由 chatOnly 排除）按外部通道计，其余 `com.apple.*`
    /// 系统预查询/存文件/备忘录/快捷指令/隔空投送一律归为 `.local`，避免系统预热污染微信发送判定。
    private static let explicitLocalIdentifiers: Set<String> = [
        "com.apple.UIKit.activity.CopyToPasteboard",
        "com.apple.UIKit.activity.SaveToCameraRoll",
        "com.apple.UIKit.activity.Print",
        "com.apple.UIKit.activity.AssignToContact",
        "com.apple.UIKit.activity.AddToReadingList",
        "com.apple.UIKit.activity.OpenInIBooks",
        "com.apple.UIKit.activity.MarkupAsPDF",
        "com.apple.UIKit.activity.AirDrop",
        "com.apple.UIKit.activity.SharePlay",
        "com.apple.UIKit.activity.CollaborationInviteWithLink",
        "com.apple.UIKit.activity.CollaborationCopyLink",
    ]

    private static let allowedAppleExternalIdentifiers: Set<String> = [
        "com.apple.UIKit.activity.Mail",
        "com.apple.UIKit.activity.Message",
    ]

    /// 会在分享面板之上弹子界面的 Apple 本机扩展（存文件、备忘录、提醒事项、快捷指令等），
    /// 与 UIKit 开屏预热的 Copy/SaveToCameraRoll/AirDrop 区分，防止预热污染微信外部跳转判定。
    private static let appleModalExtensionIdentifiers: Set<String> = [
        "com.apple.DocumentManagerUICore.SaveToFiles",
        "com.apple.mobilenotes.SharingExtension",
        "com.apple.reminders.sharingextension",
        "com.apple.shortcuts.Run-Workflow",
        "com.apple.freeform.SharingExtension",
    ]

    public static func classify(activityIdentifier rawValue: String?) -> Activity {
        guard let rawValue, !rawValue.isEmpty else { return .none }
        if explicitLocalIdentifiers.contains(rawValue) { return .local }
        if rawValue.hasPrefix("com.apple.") {
            return allowedAppleExternalIdentifiers.contains(rawValue) ? .externalOrUnknown : .local
        }
        return .externalOrUnknown
    }

    public static func isLocalModalExtension(activityIdentifier rawValue: String?) -> Bool {
        guard let rawValue, !rawValue.isEmpty else { return false }
        return appleModalExtensionIdentifiers.contains(rawValue)
    }

    /// 判定进入后台是否属于微信等外部 App 交接：
    /// - 一旦外部渠道已被点选或由系统回调确认，即便此前发生过 Apple 预热（Copy/SaveToCameraRoll）也必须认定为外部交接；
    /// - 若分享面板上挂着子扩展界面，或系统在跳外部 App 前已自动收起分享面板，且未点选本机文件/备忘录弹窗，同样按外部扩展交接处理。
    public static func shouldTreatBackgroundAsExternalHandoff(
        hasExternalSelection: Bool,
        externalConfirmedByCompletion: Bool,
        hasExplicitLocalModal: Bool,
        hasPresentedExtensionModal: Bool,
        didSheetAlreadyDismiss: Bool = false
    ) -> Bool {
        if hasExternalSelection || externalConfirmedByCompletion {
            return true
        }
        if hasExplicitLocalModal {
            return false
        }
        return hasPresentedExtensionModal || didSheetAlreadyDismiss
    }

    public enum Outcome: Equatable, Sendable {
        /// 明确完成外部 App 分享，或选择了外部 App 且已切离本 App 完成跳转交接（例如微信 Share Extension 跳进微信客户端）。
        case dispatched
        /// 用户在分享面板里点选了外部 App（如微信），但未离开本 App 且扩展回报未完成/中断；需由界面快速确认是否已发。
        case unconfirmedExternal
        /// 用户直接关闭面板，或仅执行了复制/保存相册等本机操作。
        case cancelled
    }

    private var didComplete = false

    public init() {}

    /// nil 表示这个面板已经完成过，调用方不应再次更新状态或推进队列。
    public mutating func resolve(
        activity: Activity,
        completed: Bool,
        hasError: Bool,
        handedOffToExternalApp: Bool = false,
        completedInlineExternalFlow: Bool = false
    ) -> Outcome? {
        guard !didComplete else { return nil }
        didComplete = true
        switch activity {
        case .local, .none:
            return .cancelled
        case .externalOrUnknown:
            if (completed && !hasError) || handedOffToExternalApp || (completedInlineExternalFlow && !hasError) {
                return .dispatched
            }
            return .unconfirmedExternal
        }
    }

    /// 兼容既有布尔接口：仅 `.dispatched` 返回 true，同一次面板最多回调一次。
    public mutating func finish(
        activity: Activity,
        completed: Bool,
        hasError: Bool,
        handedOffToExternalApp: Bool = false,
        completedInlineExternalFlow: Bool = false
    ) -> Bool? {
        guard let outcome = resolve(
            activity: activity,
            completed: completed,
            hasError: hasError,
            handedOffToExternalApp: handedOffToExternalApp,
            completedInlineExternalFlow: completedInlineExternalFlow
        ) else { return nil }
        return outcome == .dispatched
    }
}
