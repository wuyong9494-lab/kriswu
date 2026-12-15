/// 系统分享操作的完成判定，不代表收件人已经收到。
/// 本机操作、取消、错误都不能标记为已发；同一次面板最多回调一次。
public struct ShareCompletionGate: Sendable {
    public enum Activity: Sendable {
        case local
        case externalOrUnknown
        case none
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
