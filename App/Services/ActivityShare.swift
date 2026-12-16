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
    private final class ActivityTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var selected: ShareCompletionGate.Activity = .none

        func classify(_ type: UIActivity.ActivityType?) -> ShareCompletionGate.Activity {
            ShareCompletionGate.classify(activityIdentifier: type?.rawValue)
        }

        func record(_ type: UIActivity.ActivityType) {
            let value = classify(type)
            lock.lock()
            // 仅在尚未选定外部渠道或当前确实选择了外部/明确本机动作时更新，防止系统内部预热覆盖真实选择。
            if value == .externalOrUnknown || selected == .none {
                selected = value
            }
            lock.unlock()
        }

        var current: ShareCompletionGate.Activity {
            lock.lock()
            defer { lock.unlock() }
            return selected
        }
    }

    @MainActor
    private final class Session: NSObject, UIAdaptivePresentationControllerDelegate {
        private var gate = ShareCompletionGate()
        private let callback: @MainActor (ShareCompletionGate.Outcome) -> Void
        let tracker = ActivityTracker()
        private(set) var isStartingPresentation = true
        private(set) var externalActivityConfirmedByCompletion = false
        private(set) var didEnterBackgroundAfterExternalSelection = false
        private(set) var isFinished = false
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        private var settleTask: Task<Void, Never>?
        private var foregroundCleanupTask: Task<Void, Never>?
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

        private func handleDidEnterBackground() {
            guard !isFinished else { return }
            // 仅当用户确实点选了微信等三方扩展（或扩展子界面正挂在分享面板上）并切到外部 App 时记录标记；
            // 绝不在后台调用 dismiss 或提前修改页面状态，避免中断微信扩展交接或损坏 UIKit 转场栈。
            guard tracker.current != .local else { return }
            let hasExternalIntent = tracker.current == .externalOrUnknown
                || externalActivityConfirmedByCompletion
                || (controller?.presentedViewController != nil)
            guard hasExternalIntent else { return }
            didEnterBackgroundAfterExternalSelection = true
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(3.0)
        }

        private func handleDidBecomeActive() {
            guard !isFinished, didEnterBackgroundAfterExternalSelection else { return }
            guard foregroundCleanupTask == nil else { return }
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(3.0)
            // 强引用 self：确保切回前台等待与收起残留面板期间会话绝不提前释放。
            foregroundCleanupTask = Task { @MainActor in
                defer { self.foregroundCleanupTask = nil }
                // 给系统 180ms 先派发原生 completionWithItemsHandler（若系统已自行收起分享面板）。
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !self.isFinished else { return }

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

            // 仅当已明确切往外部 App 时，才在回调 type == nil 的情况下回退为 .externalOrUnknown；
            // 未切后台且用户点 × 关闭面板（type == nil）一律视为取消，绝不误判为已选微信。
            let effective: ShareCompletionGate.Activity
            if activity != .none {
                effective = activity
                if activity == .externalOrUnknown {
                    externalActivityConfirmedByCompletion = true
                }
            } else if didEnterBackgroundAfterExternalSelection {
                effective = .externalOrUnknown
            } else {
                effective = .none
            }

            // 1) 取消或本机操作（拷贝、存相册、存文件等）：立即收口，零延迟。
            if effective != .externalOrUnknown {
                commitFinish(activity: effective, completed: completed, hasError: hasError, handedOffToExternalApp: false)
                return
            }

            // 2) 明确完成或已切到外部 App 返回：立即结算为 .dispatched。
            if (completed && !hasError) || didEnterBackgroundAfterExternalSelection {
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(3.0)
                commitFinish(
                    activity: .externalOrUnknown,
                    completed: completed,
                    hasError: hasError,
                    handedOffToExternalApp: didEnterBackgroundAfterExternalSelection
                )
                return
            }

            // 3) 回调明确指出了三方扩展（如微信），但回报 completed=false 且当前仍在前台：
            //    微信扩展跳转主客户端时，didEnterBackground 可能比 completionWithItemsHandler 晚 100~600ms；
            //    强引用 self 等待最多 650ms，若切到后台则交给 didBecomeActive 结算；若仍留在本 App 则交界面温和确认。
            guard settleTask == nil else { return }
            settleTask = Task { @MainActor in
                defer { self.settleTask = nil }
                for _ in 0..<7 {
                    if self.isFinished { return }
                    if self.didEnterBackgroundAfterExternalSelection || UIApplication.shared.applicationState == .background {
                        self.didEnterBackgroundAfterExternalSelection = true
                        ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(3.0)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                guard !self.isFinished else { return }
                if self.didEnterBackgroundAfterExternalSelection || UIApplication.shared.applicationState == .background {
                    self.didEnterBackgroundAfterExternalSelection = true
                    ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(3.0)
                    return
                }
                self.commitFinish(
                    activity: .externalOrUnknown,
                    completed: false,
                    hasError: hasError,
                    handedOffToExternalApp: false,
                    completedInlineExternalFlow: false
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
            cleanupObservers()
            if ActivityShare.activeSession === self {
                ActivityShare.activeSession = nil
            }
            callback(outcome)
        }

        private func cleanupObservers() {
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
            } else if existing.didEnterBackgroundAfterExternalSelection && UIApplication.shared.applicationState == .active {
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
            // 仅等待短促的页面转场落地（最多 ~1s），若发现孤立的旧 UIActivityViewController 立即从其父控制器干净收起。
            await waitForTransitionsToSettle(maxWaitMs: 1000)
            if let stale = presentedActivityController() {
                await dismissCleanly(stale)
                await waitForTransitionsToSettle(maxWaitMs: 600)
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
    private static func waitForTransitionsToSettle(maxWaitMs: Int) async {
        let maxSteps = max(1, maxWaitMs / 80)
        var waited = 0
        while isTransitioning, waited < maxSteps, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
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
            await waitForTransitionsToSettle(maxWaitMs: 600)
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
