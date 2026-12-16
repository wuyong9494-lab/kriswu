import LinkPresentation
import UIKit

/// 系统分享面板（发到微信等）：
/// - 单一活跃会话强引用托管，彻底消除 `[weak self]` 提前释放导致的回调丢失与按钮永久卡死；
/// - 切入微信时绝不在后台调用 `dismiss` 破坏 UIKit 转场或中断扩展交接，仅在回到前台后清理残留面板；
/// - 严格区分本机/Apple 系统预热活动与微信等三方扩展，关面板或本机操作绝不误标「已发」。
enum ActivityShare {
    /// 只往微信这类聊天 App 发：面板里去掉用不上的（隔空投送、信息、邮件、打印……），微信就挪到 App 那一排前面
    @MainActor
    static var chatOnly: [UIActivity.ActivityType] {
        [.airDrop, .message, .mail, .print, .assignToContact, .addToReadingList, .openInIBooks, .markupAsPDF]
    }

    /// 微信等外部 App 交接切回后的短暂保护窗口：避免根视图立刻发起全量同步/磁盘写盘抢占主线程。
    @MainActor
    static var suppressForegroundRefreshUntil: Date = .distantPast

    /// 唯一活跃分享会话的强引用：确保在系统回调、后台切回与前景收尾完成前绝不会提前释放。
    @MainActor
    private static var activeSession: Session?

    /// 当前是否仍有未结束的系统分享会话（若面板已被系统静默销毁会自动回收，杜绝按钮永久置灰）。
    @MainActor
    static var hasActiveSession: Bool {
        guard let session = activeSession else { return false }
        if session.isFinished {
            activeSession = nil
            return false
        }
        return true
    }

    /// 线程安全记录用户在系统分享面板里实际点选的渠道（UIKit 可能在后台扩展准备线程回调 itemForActivityType）。
    /// 外部渠道选择与本机子弹窗分开记录，彻底杜绝 UIKit 开屏预热（Copy/SaveToCameraRoll/AirDrop）覆盖微信选择。
    private final class ActivityTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var externalSelected = false
        private var explicitLocalModal = false

        func classify(_ type: UIActivity.ActivityType?) -> ShareCompletionGate.Activity {
            ShareCompletionGate.classify(activityIdentifier: type?.rawValue)
        }

        func record(_ type: UIActivity.ActivityType) {
            let value = classify(type)
            let isLocalModal = ShareCompletionGate.isLocalModalExtension(activityIdentifier: type.rawValue)
            lock.lock()
            if value == .externalOrUnknown {
                externalSelected = true
            } else if isLocalModal {
                explicitLocalModal = true
            }
            lock.unlock()
        }

        func recordExternalConfirmed() {
            lock.lock()
            externalSelected = true
            lock.unlock()
        }

        var hasExternalSelection: Bool {
            lock.lock()
            defer { lock.unlock() }
            return externalSelected
        }

        var hasExplicitLocalModal: Bool {
            lock.lock()
            defer { lock.unlock() }
            return explicitLocalModal
        }
    }

    @MainActor
    private final class Session: NSObject, UIAdaptivePresentationControllerDelegate {
        private var gate = ShareCompletionGate()
        private let callback: @MainActor (ShareCompletionGate.Outcome) -> Void
        let tracker = ActivityTracker()
        private(set) var isStartingPresentation = true
        private(set) var externalActivityConfirmedByCompletion = false
        private(set) var didResignActiveAfterExternalSelection = false
        private(set) var didEnterBackgroundAfterExternalSelection = false
        private(set) var isFinished = false
        private var resignObserver: NSObjectProtocol?
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        private var settleTask: Task<Void, Never>?
        private var foregroundCleanupTask: Task<Void, Never>?
        private var inactiveSafetyTask: Task<Void, Never>?
        weak var controller: UIActivityViewController?

        init(callback: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
            self.callback = callback
            super.init()
        }

        func attachPresentedController(_ controller: UIActivityViewController) {
            isStartingPresentation = false
            self.controller = controller
            controller.presentationController?.delegate = self
            installLifecycleObservers()
        }

        private func installLifecycleObservers() {
            guard bgObserver == nil else { return }
            resignObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleWillResignActive()
                }
            }
            bgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDidEnterBackground()
                }
            }
            fgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDidBecomeActive()
                }
            }
        }

        private func handleWillResignActive() {
            guard !isFinished else { return }
            let hasExternalIntent = ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
                hasExternalSelection: tracker.hasExternalSelection,
                externalConfirmedByCompletion: externalActivityConfirmedByCompletion,
                hasExplicitLocalModal: tracker.hasExplicitLocalModal,
                hasPresentedExtensionModal: controller?.presentedViewController != nil,
                didSheetAlreadyDismiss: controller != nil && controller?.presentingViewController == nil
            )
            guard hasExternalIntent else { return }
            didResignActiveAfterExternalSelection = true
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
        }

        private func handleDidEnterBackground() {
            guard !isFinished else { return }
            // 仅当用户确实点选了微信等三方扩展（或非本机扩展子界面正挂在分享面板上，或系统已收起分享面板跳走）并切到外部 App 时记录标记；
            // 绝不在后台调用 dismiss 或提前修改页面状态，避免中断微信扩展交接或损坏 UIKit 转场栈。
            let hasExternalIntent = ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
                hasExternalSelection: tracker.hasExternalSelection,
                externalConfirmedByCompletion: externalActivityConfirmedByCompletion,
                hasExplicitLocalModal: tracker.hasExplicitLocalModal,
                hasPresentedExtensionModal: controller?.presentedViewController != nil,
                didSheetAlreadyDismiss: controller != nil && controller?.presentingViewController == nil
            )
            guard hasExternalIntent else { return }
            didResignActiveAfterExternalSelection = true
            didEnterBackgroundAfterExternalSelection = true
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
        }

        var shouldSettleOnForegroundReturn: Bool {
            didEnterBackgroundAfterExternalSelection
                || (didResignActiveAfterExternalSelection && externalActivityConfirmedByCompletion)
        }

        private func handleDidBecomeActive() {
            guard !isFinished, shouldSettleOnForegroundReturn else { return }
            guard foregroundCleanupTask == nil else { return }
            inactiveSafetyTask?.cancel()
            inactiveSafetyTask = nil
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            // 强引用 self：确保切回前台等待与收起残留面板期间会话绝不提前释放。
            foregroundCleanupTask = Task { @MainActor in
                defer { self.foregroundCleanupTask = nil }
                // 若系统尚未在后台回调完成，给 150ms 让原生 completionWithItemsHandler 先落地；
                // 若已确认回调且面板已收起则零延迟结算，连发下一家更干脆。
                if !self.externalActivityConfirmedByCompletion {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !self.isFinished else { return }
                }

                guard let vc = self.controller else {
                    self.commitFinish(
                        activity: .externalOrUnknown,
                        completed: false,
                        hasError: false,
                        handedOffToExternalApp: true
                    )
                    return
                }

                // 若系统正在自行收起面板，最多等待 600ms 落地后再结算。
                if vc.isBeingDismissed {
                    for _ in 0..<8 {
                        if self.isFinished || vc.presentingViewController == nil { break }
                        try? await Task.sleep(nanoseconds: 80_000_000)
                    }
                    guard !self.isFinished else { return }
                    self.commitFinish(
                        activity: .externalOrUnknown,
                        completed: false,
                        hasError: false,
                        handedOffToExternalApp: true
                    )
                    return
                }

                // 若微信通过 URL Scheme 跳走后，系统把旧分享面板（或其扩展子控制器）留在了前台，
                // 在回到前台主线程后通过 presentingViewController 一次性干净收起，避免闪现旧站或留下不可点遮罩。
                if let presenter = vc.presentingViewController {
                    // 兜底看门狗：即使 UIKit 极端情况下未触发 dismiss completion，500ms 后依然保证解锁按钮。
                    let watchdog = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard !self.isFinished else { return }
                        self.commitFinish(
                            activity: .externalOrUnknown,
                            completed: false,
                            hasError: false,
                            handedOffToExternalApp: true
                        )
                    }
                    presenter.dismiss(animated: false) {
                        Task { @MainActor in
                            watchdog.cancel()
                            guard !self.isFinished else { return }
                            self.commitFinish(
                                activity: .externalOrUnknown,
                                completed: false,
                                hasError: false,
                                handedOffToExternalApp: true
                            )
                        }
                    }
                } else {
                    self.commitFinish(
                        activity: .externalOrUnknown,
                        completed: false,
                        hasError: false,
                        handedOffToExternalApp: true
                    )
                }
            }
        }

        private func armInactiveReturnSafetyIfNeeded() {
            guard inactiveSafetyTask == nil else { return }
            inactiveSafetyTask = Task { @MainActor in
                defer { self.inactiveSafetyTask = nil }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !self.isFinished else { return }
                if UIApplication.shared.applicationState == .active, self.shouldSettleOnForegroundReturn {
                    self.handleDidBecomeActive()
                }
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            // 用户下拉关闭分享面板时的兜底收口（正常情况下 completionWithItemsHandler 会先到）。
            finish(activity: .none, completed: false, hasError: false)
        }

        func completeBackgroundHandoffNow() {
            commitFinish(activity: .externalOrUnknown, completed: false, hasError: false, handedOffToExternalApp: true)
        }

        func forceCancelIfOrphaned() {
            commitFinish(activity: .none, completed: false, hasError: false, handedOffToExternalApp: false)
        }

        func finish(activity: ShareCompletionGate.Activity = .none,
                    completed: Bool = false,
                    hasError: Bool = false) {
            guard !isFinished else { return }
            isStartingPresentation = false

            // 当回调明确指出渠道时以回调为准；若回调 type == nil（例如微信扩展跳转或内嵌收起时 iOS 未回传具体 ID），
            // 只要已进入后台交接或用户确实点选过微信等外部渠道，仍认定为外部交接；未点外部渠道直接点 × 关闭则一律视为取消。
            let effective: ShareCompletionGate.Activity
            if activity != .none {
                effective = activity
                if activity == .externalOrUnknown {
                    externalActivityConfirmedByCompletion = true
                    tracker.recordExternalConfirmed()
                }
            } else if didEnterBackgroundAfterExternalSelection || didResignActiveAfterExternalSelection || tracker.hasExternalSelection {
                effective = .externalOrUnknown
                externalActivityConfirmedByCompletion = true
            } else {
                effective = .none
            }

            // 1) 取消或本机操作（拷贝、存相册、存文件等）：立即收口，零延迟。
            if effective != .externalOrUnknown {
                commitFinish(activity: effective, completed: completed, hasError: hasError, handedOffToExternalApp: false)
                return
            }

            // 2) 若当前在后台或正处于切往/切回微信的 .inactive 过渡态：
            //    绝不提前结算或提前卸载前台监听，统一留到用户切回前台（handleDidBecomeActive）
            //    清理完任何残留面板后再结算 .dispatched，确保回到页面即可稳稳自动衔接下一家。
            let state = UIApplication.shared.applicationState
            if state != .active {
                externalActivityConfirmedByCompletion = true
                didResignActiveAfterExternalSelection = true
                if state == .background {
                    didEnterBackgroundAfterExternalSelection = true
                }
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                armInactiveReturnSafetyIfNeeded()
                return
            }

            // 3) 当前已在前台且明确完成或已从外部 App 返回：立即结算为 .dispatched。
            if (completed && !hasError) || didEnterBackgroundAfterExternalSelection {
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                commitFinish(
                    activity: .externalOrUnknown,
                    completed: completed,
                    hasError: hasError,
                    handedOffToExternalApp: didEnterBackgroundAfterExternalSelection
                )
                return
            }

            // 4) 回调明确指出了三方扩展（或已确认点选过微信），但回报 completed=false 且当前仍在前台：
            //    微信扩展跳转主客户端时，willResignActive/didEnterBackground 可能比 completionWithItemsHandler 晚 100~1000ms；
            //    强引用 self 等待最多 1000ms：
            //    - 若期间离开前台（.inactive / .background）-> 交给 didBecomeActive 清理残留面板并结算 .dispatched；
            //    - 若始终留在前台且无错误 -> 微信 8.x 内嵌发完常返回 completed=false, error=nil，按内嵌完成结算 .dispatched
            //      立即推进到下一家（若实际没发，底部「没发出？撤回」一键可回退）；
            //    - 若有错误 -> 交界面底部栏直接提供「已发完，发下一家 / 重发」快速确认（.unconfirmedExternal）。
            guard settleTask == nil else { return }
            settleTask = Task { @MainActor in
                defer { self.settleTask = nil }
                for _ in 0..<10 {
                    if self.isFinished { return }
                    let currentState = UIApplication.shared.applicationState
                    if self.didEnterBackgroundAfterExternalSelection || currentState != .active {
                        self.externalActivityConfirmedByCompletion = true
                        self.didResignActiveAfterExternalSelection = true
                        if currentState == .background {
                            self.didEnterBackgroundAfterExternalSelection = true
                        }
                        ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                        self.armInactiveReturnSafetyIfNeeded()
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                guard !self.isFinished else { return }
                let finalState = UIApplication.shared.applicationState
                if self.didEnterBackgroundAfterExternalSelection || finalState != .active {
                    self.externalActivityConfirmedByCompletion = true
                    self.didResignActiveAfterExternalSelection = true
                    if finalState == .background {
                        self.didEnterBackgroundAfterExternalSelection = true
                    }
                    ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                    self.armInactiveReturnSafetyIfNeeded()
                    return
                }
                self.commitFinish(
                    activity: .externalOrUnknown,
                    completed: false,
                    hasError: hasError,
                    handedOffToExternalApp: false,
                    completedInlineExternalFlow: !hasError
                )
            }
        }

        private func commitFinish(activity: ShareCompletionGate.Activity,
                                  completed: Bool,
                                  hasError: Bool,
                                  handedOffToExternalApp: Bool,
                                  completedInlineExternalFlow: Bool = false) {
            guard let outcome = gate.resolve(
                activity: activity,
                completed: completed,
                hasError: hasError,
                handedOffToExternalApp: handedOffToExternalApp,
                completedInlineExternalFlow: completedInlineExternalFlow
            ) else { return }
            isFinished = true
            settleTask?.cancel()
            settleTask = nil
            foregroundCleanupTask?.cancel()
            foregroundCleanupTask = nil
            inactiveSafetyTask?.cancel()
            inactiveSafetyTask = nil
            cleanupObservers()
            if ActivityShare.activeSession === self {
                ActivityShare.activeSession = nil
            }
            callback(outcome)
        }

        private func cleanupObservers() {
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
                self.resignObserver = nil
            }
            if let bgObserver {
                NotificationCenter.default.removeObserver(bgObserver)
                self.bgObserver = nil
            }
            if let fgObserver {
                NotificationCenter.default.removeObserver(fgObserver)
                self.fgObserver = nil
            }
        }
    }

    /// 回到前台且当前已无活跃分享会话时，兜底清扫任何系统遗留的孤立分享面板，防止遮挡下一次连续发送。
    @MainActor
    static func dismissStaleShareSheetIfIdle() {
        guard !hasActiveSession,
              UIApplication.shared.applicationState == .active,
              let stale = presentedActivityController(),
              !stale.isBeingPresented,
              !stale.isBeingDismissed,
              let presenter = stale.presentingViewController else { return }
        presenter.dismiss(animated: false)
    }

    /// 等待 App 回到前台活跃态、上一分享会话彻底收尾且无任何转场动画后再自动弹出下一家。
    @MainActor
    static func waitUntilForegroundAndIdle(maxWaitMs: Int = 2500) async -> Bool {
        let maxSteps = max(1, maxWaitMs / 50)
        var waited = 0
        while waited < maxSteps, !Task.isCancelled {
            if UIApplication.shared.applicationState == .active, !hasActiveSession {
                if let stale = presentedActivityController(), !stale.isBeingPresented {
                    await dismissCleanly(stale)
                }
                if !isBusy {
                    return true
                }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        return UIApplication.shared.applicationState == .active && !hasActiveSession && !isBusy
    }

    /// 兼容既有布尔接口：仅明确完成或成功跳转外部 App 交接时返回 true。
    @MainActor
    static func present(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                        completion: @escaping @MainActor (Bool) -> Void) {
        presentWithOutcome(items, excluding: excluded) { outcome in
            completion(outcome == .dispatched)
        }
    }

    /// 弹出单次干净的系统分享面板：不做后台强关、不自动连弹，确保每次弹出与返回都完全可控可点。
    @MainActor
    static func presentWithOutcome(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                                   completion: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
        // 先检查是否已有活跃会话：
        // - 正在弹出过程中或面板确实显示在屏幕上：忽略重复点击；
        // - 已从微信切回且旧面板已收起：立刻完成上一会话结算再继续；
        // - 已失联（面板不在层级中）：自动回收，绝不阻塞新分享。
        if let existing = activeSession {
            if existing.isFinished {
                activeSession = nil
            } else if existing.isStartingPresentation || existing.controller?.presentingViewController != nil {
                completion(.cancelled)
                return
            } else if existing.shouldSettleOnForegroundReturn && UIApplication.shared.applicationState == .active {
                existing.completeBackgroundHandoffNow()
            } else {
                existing.forceCancelIfOrphaned()
            }
        }

        let session = Session(callback: completion)
        activeSession = session
        let tracker = session.tracker
        for case let payload as SharePayload in items {
            payload.onActivitySelected = { type in
                tracker.record(type)
            }
        }

        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        controller.completionWithItemsHandler = { type, completed, _, error in
            let activity = tracker.classify(type)
            let hasError = error != nil
            Task { @MainActor in
                session.finish(activity: activity, completed: completed, hasError: hasError)
            }
        }

        Task { @MainActor in
            // 微信切回瞬间立即点「发下一家」时，iOS 应用切换过渡可能有 100~300ms 处于 .inactive 或上一面板收尾；
            // 短暂等待前台激活与转场落地，避免连发时吞掉第一次点击。
            await waitUntilForegroundAndSettled(maxWaitMs: 1200)
            if let stale = presentedActivityController() {
                await dismissCleanly(stale)
                await waitUntilForegroundAndSettled(maxWaitMs: 600)
            }

            guard !session.isFinished else { return }
            guard UIApplication.shared.applicationState == .active,
                  !isBusy,
                  let top = topController(),
                  top.view.window != nil else {
                session.finish(activity: .none, completed: false, hasError: false)
                return
            }

            // iPad 上从屏幕中间弹出
            if let popover = controller.popoverPresentationController {
                popover.sourceView = top.view
                popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
                popover.permittedArrowDirections = []
            }

            top.present(controller, animated: true)
            if controller.presentingViewController != nil {
                session.attachPresentedController(controller)
            } else {
                session.finish(activity: .none, completed: false, hasError: false)
            }
        }
    }

    @MainActor
    private static func waitUntilForegroundAndSettled(maxWaitMs: Int) async {
        let maxSteps = max(1, maxWaitMs / 50)
        var waited = 0
        while (UIApplication.shared.applicationState != .active || isTransitioning),
              waited < maxSteps,
              !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
    }

    @MainActor
    private final class ContinuationResumeBox {
        private var continuation: CheckedContinuation<Void, Never>?

        init(_ continuation: CheckedContinuation<Void, Never>) {
            self.continuation = continuation
        }

        func resumeOnce() {
            guard let cont = continuation else { return }
            continuation = nil
            cont.resume()
        }
    }

    @MainActor
    private static func dismissCleanly(_ activity: UIActivityViewController) async {
        guard let presenter = activity.presentingViewController else { return }
        if activity.isBeingDismissed {
            await waitUntilForegroundAndSettled(maxWaitMs: 600)
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let box = ContinuationResumeBox(continuation)
            let watchdog = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                box.resumeOnce()
            }
            presenter.dismiss(animated: false) {
                Task { @MainActor in
                    watchdog.cancel()
                    box.resumeOnce()
                }
            }
        }
    }

    @MainActor
    private static var rootController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive })?
            .windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
    }

    @MainActor
    private static func presentedActivityController() -> UIActivityViewController? {
        var current = rootController
        while let presented = current?.presentedViewController {
            if let activity = presented as? UIActivityViewController {
                return activity
            }
            current = presented
        }
        return nil
    }

    /// 最上面那一层（分享面板从它上面弹出来）
    @MainActor
    private static func topController() -> UIViewController? {
        guard var top = rootController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    @MainActor
    private static var isTransitioning: Bool {
        var current = rootController
        while let controller = current {
            if controller.isBeingPresented || controller.isBeingDismissed { return true }
            current = controller.presentedViewController
        }
        return false
    }

    /// 还有分享面板开着，或者有一层正在弹出、收起
    @MainActor
    static var isBusy: Bool {
        var current = rootController
        while let controller = current {
            if controller is UIActivityViewController || controller.isBeingPresented || controller.isBeingDismissed { return true }
            current = controller.presentedViewController
        }
        return false
    }
}

/// 分享面板最上面显示的标题（「1/4 · 甲站数传计划」），连着发几家时一眼看出这次发给谁。
/// 直接返回已就绪对象引用（零拷贝），并在顶部元数据中仅附带 256px 缩略图，避免微信扩展内存超限。
final class SharePayload: NSObject, UIActivityItemSource, @unchecked Sendable {
    let item: Any
    let title: String
    let preview: UIImage?
    private let callbackLock = NSLock()
    private var _onActivitySelected: (@Sendable (UIActivity.ActivityType) -> Void)?

    var onActivitySelected: (@Sendable (UIActivity.ActivityType) -> Void)? {
        get {
            callbackLock.lock()
            defer { callbackLock.unlock() }
            return _onActivitySelected
        }
        set {
            callbackLock.lock()
            _onActivitySelected = newValue
            callbackLock.unlock()
        }
    }

    init(_ item: Any, title: String, preview: UIImage? = nil) {
        self.item = item
        self.title = title
        self.preview = preview
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        item
    }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        if let type {
            onActivitySelected?(type)
        }
        return item
    }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        if let preview, let thumb = Self.thumbnailForShareMetadata(preview) {
            metadata.iconProvider = NSItemProvider(object: thumb)
        }
        return metadata
    }

    /// 仅给分享面板顶部标题栏提供 256px 缩略图，避免将高分辨率表格位图在 LPLinkMetadata 中重复序列化导致微信扩展内存超限中断。
    private static func thumbnailForShareMetadata(_ image: UIImage) -> UIImage? {
        let maxEdge: CGFloat = 256
        let w = image.size.width
        let h = image.size.height
        guard w > 0, h > 0 else { return image }
        let longest = max(w, h)
        if longest <= maxEdge && image.scale <= 1.5 { return image }
        let scale = min(1, maxEdge / longest)
        let target = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
