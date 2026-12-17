import Foundation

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

/// 纯 Swift 跨前后台系统分享会话状态机（与 UIKit 解耦，可完整覆盖真机微信交接时序单测）：
/// - 微信扩展在跳入微信主客户端前 50~500ms 常提前回调 `completionWithItemsHandler(completed: true/false)`，
///   此时 `applicationState` 仍为 `.active`；本状态机绝不在 `t=0` 提前结算，而是先进入短稳态窗口监听离屏跳转；
/// - 一旦监听到离屏（`willResignActive` / `didEnterBackground`），取消短定时器并无限期等待用户从微信切回前台
///   （无论用户在微信选群停留 3 秒还是 3 分钟），切回前台后统一清扫残留面板并结算 `.dispatched`；
/// - 若整个窗口期始终留在本 App 前台，则按内嵌扩展完成结算；点 × 取消或本机拷贝/存图立即结算 `.cancelled`。
public struct ShareSessionCoordinator: Sendable {
    public enum AppState: Equatable, Sendable {
        case active
        case inactive
        case background
    }

    public enum Action: Equatable, Sendable {
        case none
        case suppressForegroundRefresh
        case armInlineSettleTimer
        case armInactiveReturnSafety
        case cancelInlineSettleTimerAndAwaitForeground
        case settleOnForegroundReturn(needsDelayForLateCompletion: Bool)
        case commit(ShareCompletionGate.Outcome)
    }

    private var gate = ShareCompletionGate()
    public private(set) var hasExternalSelection = false
    public private(set) var hasExplicitLocalModal = false
    public private(set) var externalConfirmedByCompletion = false
    public private(set) var didResignActiveAfterExternalSelection = false
    public private(set) var didEnterBackgroundAfterExternalSelection = false
    public private(set) var isFinished = false
    private var pendingCompletion: (completed: Bool, hasError: Bool)?

    public init() {}

    public var shouldSettleOnForegroundReturn: Bool {
        guard !isFinished else { return false }
        return didEnterBackgroundAfterExternalSelection
            || (didResignActiveAfterExternalSelection && externalConfirmedByCompletion)
    }

    public mutating func recordActivitySelected(activityIdentifier: String?, appState: AppState) -> Action {
        guard !isFinished else { return .none }
        let activity = ShareCompletionGate.classify(activityIdentifier: activityIdentifier)
        if activity == .externalOrUnknown {
            hasExternalSelection = true
            switch appState {
            case .background:
                didResignActiveAfterExternalSelection = true
                didEnterBackgroundAfterExternalSelection = true
                return .cancelInlineSettleTimerAndAwaitForeground
            case .inactive:
                didResignActiveAfterExternalSelection = true
                return externalConfirmedByCompletion
                    ? .cancelInlineSettleTimerAndAwaitForeground
                    : .suppressForegroundRefresh
            case .active:
                return .none
            }
        } else if ShareCompletionGate.isLocalModalExtension(activityIdentifier: activityIdentifier) {
            hasExplicitLocalModal = true
        }
        return .none
    }

    public mutating func handleWillResignActive(
        hasPresentedExtensionModal: Bool,
        didSheetAlreadyDismiss: Bool
    ) -> Action {
        guard !isFinished else { return .none }
        let hasExternalIntent = ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: hasExternalSelection,
            externalConfirmedByCompletion: externalConfirmedByCompletion,
            hasExplicitLocalModal: hasExplicitLocalModal,
            hasPresentedExtensionModal: hasPresentedExtensionModal,
            didSheetAlreadyDismiss: didSheetAlreadyDismiss
        )
        guard hasExternalIntent else { return .none }
        didResignActiveAfterExternalSelection = true
        if pendingCompletion != nil || externalConfirmedByCompletion {
            return .cancelInlineSettleTimerAndAwaitForeground
        }
        return .suppressForegroundRefresh
    }

    public mutating func handleDidEnterBackground(
        hasPresentedExtensionModal: Bool,
        didSheetAlreadyDismiss: Bool
    ) -> Action {
        guard !isFinished else { return .none }
        let hasExternalIntent = ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: hasExternalSelection,
            externalConfirmedByCompletion: externalConfirmedByCompletion,
            hasExplicitLocalModal: hasExplicitLocalModal,
            hasPresentedExtensionModal: hasPresentedExtensionModal,
            didSheetAlreadyDismiss: didSheetAlreadyDismiss
        )
        guard hasExternalIntent else { return .none }
        didResignActiveAfterExternalSelection = true
        didEnterBackgroundAfterExternalSelection = true
        return .cancelInlineSettleTimerAndAwaitForeground
    }

    public mutating func handleCompletion(
        activity: ShareCompletionGate.Activity,
        completed: Bool,
        hasError: Bool,
        appState: AppState
    ) -> Action {
        guard !isFinished else { return .none }

        let effective: ShareCompletionGate.Activity
        if activity != .none {
            effective = activity
            if activity == .externalOrUnknown {
                externalConfirmedByCompletion = true
                hasExternalSelection = true
            }
        } else if didEnterBackgroundAfterExternalSelection || didResignActiveAfterExternalSelection || hasExternalSelection {
            effective = .externalOrUnknown
            externalConfirmedByCompletion = true
        } else {
            effective = .none
        }

        // 1) 取消或本机操作（拷贝、存相册、存文件等）：立即收口，零延迟。
        if effective != .externalOrUnknown {
            return commit(
                activity: effective,
                completed: completed,
                hasError: hasError,
                handedOffToExternalApp: false
            )
        }

        // 2) 若当前在后台或切往/切回微信的 .inactive 过渡态：绝不提前结算，等切回前台清理后统一结算。
        if appState != .active {
            externalConfirmedByCompletion = true
            didResignActiveAfterExternalSelection = true
            if appState == .background {
                didEnterBackgroundAfterExternalSelection = true
            }
            pendingCompletion = (completed, hasError)
            return .armInactiveReturnSafety
        }

        // 3) 若已经完成过一次外部 App 后台往返并回到前台：立即结算 .dispatched。
        if didEnterBackgroundAfterExternalSelection {
            return commit(
                activity: .externalOrUnknown,
                completed: completed,
                hasError: hasError,
                handedOffToExternalApp: true
            )
        }

        // 4) 当前仍在前台且尚未离开本 App（无论 completed 为 true 还是 false）：
        //    微信扩展跳转主客户端时，completionWithItemsHandler 常比 willResignActive/didEnterBackground 早 50~700ms；
        //    进入短暂稳态窗口等待离屏跳转信号：
        //    - 若窗口内切到微信 -> 立即取消定时并无限期等待用户切回本 App；
        //    - 若窗口期全程留在本 App 前台 -> 按内嵌完成（无错）或未确认（有错）收口。
        pendingCompletion = (completed, hasError)
        return .armInlineSettleTimer
    }

    public mutating func handleInlineSettleElapsed(appState: AppState) -> Action {
        guard !isFinished else { return .none }
        if didEnterBackgroundAfterExternalSelection || didResignActiveAfterExternalSelection || appState != .active {
            externalConfirmedByCompletion = true
            didResignActiveAfterExternalSelection = true
            if appState == .background {
                didEnterBackgroundAfterExternalSelection = true
            }
            return .armInactiveReturnSafety
        }
        let completed = pendingCompletion?.completed ?? false
        let hasError = pendingCompletion?.hasError ?? false
        return commit(
            activity: .externalOrUnknown,
            completed: completed,
            hasError: hasError,
            handedOffToExternalApp: false,
            completedInlineExternalFlow: !hasError
        )
    }

    public mutating func handleDidBecomeActive() -> Action {
        guard !isFinished, shouldSettleOnForegroundReturn else { return .none }
        return .settleOnForegroundReturn(needsDelayForLateCompletion: !externalConfirmedByCompletion)
    }

    public mutating func finalizeForegroundHandoff() -> Action {
        guard !isFinished else { return .none }
        return commit(
            activity: .externalOrUnknown,
            completed: false,
            hasError: false,
            handedOffToExternalApp: true
        )
    }

    public mutating func forceCancel() -> Action {
        guard !isFinished else { return .none }
        return commit(
            activity: .none,
            completed: false,
            hasError: false,
            handedOffToExternalApp: false
        )
    }

    private mutating func commit(
        activity: ShareCompletionGate.Activity,
        completed: Bool,
        hasError: Bool,
        handedOffToExternalApp: Bool,
        completedInlineExternalFlow: Bool = false
    ) -> Action {
        guard let outcome = gate.resolve(
            activity: activity,
            completed: completed,
            hasError: hasError,
            handedOffToExternalApp: handedOffToExternalApp,
            completedInlineExternalFlow: completedInlineExternalFlow
        ) else { return .none }
        isFinished = true
        pendingCompletion = nil
        return .commit(outcome)
    }
}

/// 逐家连发自动推进状态机（事件驱动，绝不因在微信停留时间长而后台超时作废）：
/// - 只要用户在微信里（`appState != .active`）或上一面板尚未彻底释放，待发目标一直保持挂载；
/// - 一旦用户切回本 App 前台并落稳，自动校验批次未变、无弹窗遮挡、图片就绪后立即弹出下一家。
public struct PassPlanAutoAdvanceState: Equatable, Sendable {
    public struct Pending: Equatable, Sendable {
        public var targetOperator: String
        public var useText: Bool
        public var sourceID: UUID
        public var revision: Int
        public var allNames: [String]

        public init(
            targetOperator: String,
            useText: Bool,
            sourceID: UUID,
            revision: Int,
            allNames: [String]
        ) {
            self.targetOperator = targetOperator
            self.useText = useText
            self.sourceID = sourceID
            self.revision = revision
            self.allNames = allNames
        }
    }

    public enum Decision: Equatable, Sendable {
        case idle
        case waitForForeground
        case cancel
        case present(targetOperator: String, step: Int, total: Int, useText: Bool)
    }

    public private(set) var pending: Pending?

    public init(pending: Pending? = nil) {
        self.pending = pending
    }

    public mutating func arm(_ next: Pending) {
        pending = next
    }

    public mutating func cancel() {
        pending = nil
    }

    /// 评估当前时刻是否应弹出待发下一家：
    /// - 后台/切换中/分享会话未释放/图片仍在离屏渲染 -> 返回 `.waitForForeground` 并保留挂载，等待下一次前台激活或渲染完成唤醒；
    /// - 批次变更/自动连发关闭/已有编辑或预览遮挡/该家已发出 -> 清除挂载并返回 `.cancel`；
    /// - 全部就绪 -> 消费挂载并返回 `.present`。
    public mutating func evaluate(
        appState: ShareSessionCoordinator.AppState,
        isViewVisible: Bool,
        autoAdvanceEnabled: Bool,
        hasActiveShareSession: Bool,
        isShareSheetBusy: Bool,
        isReading: Bool,
        hasBlockingModal: Bool,
        currentSourceID: UUID,
        currentRevision: Int,
        isTargetDispatched: Bool,
        imageReady: Bool,
        isRenderingImages: Bool
    ) -> Decision {
        guard let item = pending else { return .idle }

        if !autoAdvanceEnabled
            || isReading
            || hasBlockingModal
            || item.sourceID != currentSourceID
            || item.revision != currentRevision
            || isTargetDispatched {
            pending = nil
            return .cancel
        }

        // 在微信里（后台/.inactive）、上一分享会话刚结束或转场中、或页面正被系统分享短时遮挡时，绝不作废！
        if appState != .active || hasActiveShareSession || isShareSheetBusy {
            return .waitForForeground
        }

        if !isViewVisible {
            pending = nil
            return .cancel
        }

        if !item.useText && !imageReady {
            if isRenderingImages {
                return .waitForForeground
            }
            pending = nil
            return .cancel
        }

        let step = (item.allNames.firstIndex(of: item.targetOperator) ?? 0) + 1
        let total = max(1, item.allNames.count)
        pending = nil
        return .present(
            targetOperator: item.targetOperator,
            step: step,
            total: total,
            useText: item.useText
        )
    }
}
