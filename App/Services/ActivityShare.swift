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

    /// 当前前台状态映射到纯 Swift 状态机枚举，供会话与自动连发共用。
    @MainActor
    static var currentAppState: ShareSessionCoordinator.AppState {
        switch UIApplication.shared.applicationState {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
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
    private final class Session: NSObject {
        private var coordinator = ShareSessionCoordinator()
        private let callback: @MainActor (ShareCompletionGate.Outcome) -> Void
        let tracker = ActivityTracker()
        private(set) var isStartingPresentation = true
        private var resignObserver: NSObjectProtocol?
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        private var settleTask: Task<Void, Never>?
        private var foregroundCleanupTask: Task<Void, Never>?
        private var inactiveSafetyTask: Task<Void, Never>?
        weak var controller: UIActivityViewController?

        var isFinished: Bool { coordinator.isFinished }
        var shouldSettleOnForegroundReturn: Bool { coordinator.shouldSettleOnForegroundReturn }

        init(callback: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
            self.callback = callback
            super.init()
        }

        func attachPresentedController(_ controller: UIActivityViewController) {
            isStartingPresentation = false
            self.controller = controller
            // 绝不覆盖 UIActivityViewController 自身的 presentationController?.delegate（iOS 16–26 内部依赖其收口），
            // 统一由 completionWithItemsHandler + 前后台生命周期状态机可靠收口。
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

        /// 将后台线程可能刚刚写入 ActivityTracker 的渠道选择同步到状态机，彻底消除跨线程亚毫秒级竞态。
        private func syncTrackerIntoCoordinator() {
            let state = ActivityShare.currentAppState
            if tracker.hasExternalSelection && !coordinator.hasExternalSelection {
                let action = coordinator.recordActivitySelected(activityIdentifier: "external.selected", appState: state)
                apply(action)
            }
            if tracker.hasExplicitLocalModal && !coordinator.hasExplicitLocalModal {
                _ = coordinator.recordActivitySelected(
                    activityIdentifier: "com.apple.DocumentManagerUICore.SaveToFiles",
                    appState: state
                )
            }
        }

        func handleActivitySelected(_ rawValue: String) {
            guard !isFinished else { return }
            let action = coordinator.recordActivitySelected(
                activityIdentifier: rawValue,
                appState: ActivityShare.currentAppState
            )
            apply(action)
        }

        private func handleWillResignActive() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let action = coordinator.handleWillResignActive(
                hasPresentedExtensionModal: controller?.presentedViewController != nil,
                didSheetAlreadyDismiss: controller != nil && controller?.presentingViewController == nil
            )
            apply(action)
        }

        private func handleDidEnterBackground() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let action = coordinator.handleDidEnterBackground(
                hasPresentedExtensionModal: controller?.presentedViewController != nil,
                didSheetAlreadyDismiss: controller != nil && controller?.presentingViewController == nil
            )
            apply(action)
        }

        private func handleDidBecomeActive() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let action = coordinator.handleDidBecomeActive()
            apply(action)
        }

        func completeBackgroundHandoffNow() {
            guard !isFinished else { return }
            apply(coordinator.finalizeForegroundHandoff())
        }

        func forceCancelIfOrphaned() {
            guard !isFinished else { return }
            apply(coordinator.forceCancel())
        }

        func finish(activity: ShareCompletionGate.Activity = .none,
                    completed: Bool = false,
                    hasError: Bool = false) {
            guard !isFinished else { return }
            isStartingPresentation = false
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let action = coordinator.handleCompletion(
                activity: activity,
                completed: completed,
                hasError: hasError,
                appState: ActivityShare.currentAppState
            )
            apply(action)
        }

        private func apply(_ action: ShareSessionCoordinator.Action) {
            switch action {
            case .none:
                break
            case .suppressForegroundRefresh:
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            case .cancelInlineSettleTimerAndAwaitForeground:
                settleTask?.cancel()
                settleTask = nil
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            case .armInactiveReturnSafety:
                settleTask?.cancel()
                settleTask = nil
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                armInactiveReturnSafetyIfNeeded()
            case .armInlineSettleTimer:
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                armInlineSettleTimerIfNeeded()
            case .settleOnForegroundReturn(let needsDelay):
                settleOnForegroundReturn(needsDelayForLateCompletion: needsDelay)
            case .commit(let outcome):
                commitOutcome(outcome)
            }
        }

        private func armInlineSettleTimerIfNeeded() {
            guard settleTask == nil else { return }
            // 微信扩展在跳往微信主客户端前 50~700ms 常提前触发 completionWithItemsHandler（甚至 completed=true）；
            // 在 750ms 窗口内每 50ms 检查是否离开前台：一旦离屏立即转交 didBecomeActive，绝不在进微信前误弹下一家。
            settleTask = Task { @MainActor in
                defer { self.settleTask = nil }
                for _ in 0..<15 {
                    if self.isFinished || Task.isCancelled { return }
                    let state = ActivityShare.currentAppState
                    if state != .active {
                        self.apply(self.coordinator.handleInlineSettleElapsed(appState: state))
                        return
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                guard !self.isFinished, !Task.isCancelled else { return }
                self.apply(self.coordinator.handleInlineSettleElapsed(appState: ActivityShare.currentAppState))
            }
        }

        private func armInactiveReturnSafetyIfNeeded() {
            guard inactiveSafetyTask == nil else { return }
            inactiveSafetyTask = Task { @MainActor in
                defer { self.inactiveSafetyTask = nil }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !self.isFinished, !Task.isCancelled else { return }
                if ActivityShare.currentAppState == .active, self.shouldSettleOnForegroundReturn {
                    self.handleDidBecomeActive()
                }
            }
        }

        private func settleOnForegroundReturn(needsDelayForLateCompletion: Bool) {
            guard !isFinished, foregroundCleanupTask == nil else { return }
            settleTask?.cancel()
            settleTask = nil
            inactiveSafetyTask?.cancel()
            inactiveSafetyTask = nil
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)

            // 强引用 self：确保切回前台等待与收起残留面板期间会话绝不提前释放。
            foregroundCleanupTask = Task { @MainActor in
                defer { self.foregroundCleanupTask = nil }
                if needsDelayForLateCompletion {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !self.isFinished, !Task.isCancelled else { return }
                }

                guard let vc = self.controller else {
                    self.apply(self.coordinator.finalizeForegroundHandoff())
                    return
                }

                // 若系统正在自行收起面板，最多等待 600ms 落地后再结算。
                if vc.isBeingDismissed {
                    for _ in 0..<8 {
                        if self.isFinished || vc.presentingViewController == nil { break }
                        try? await Task.sleep(nanoseconds: 80_000_000)
                    }
                    guard !self.isFinished else { return }
                    self.apply(self.coordinator.finalizeForegroundHandoff())
                    return
                }

                // 若微信通过 URL Scheme 跳走后，系统把旧分享面板（或其扩展子控制器）留在了前台，
                // 在回到前台主线程后通过 presentingViewController 一次性干净收起，避免闪现旧站或留下不可点遮罩。
                if let presenter = vc.presentingViewController {
                    let watchdog = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard !self.isFinished else { return }
                        self.apply(self.coordinator.finalizeForegroundHandoff())
                    }
                    presenter.dismiss(animated: false) {
                        Task { @MainActor in
                            watchdog.cancel()
                            guard !self.isFinished else { return }
                            self.apply(self.coordinator.finalizeForegroundHandoff())
                        }
                    }
                } else {
                    self.apply(self.coordinator.finalizeForegroundHandoff())
                }
            }
        }

        private func commitOutcome(_ outcome: ShareCompletionGate.Outcome) {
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
            if outcome == .dispatched {
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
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

    /// 等待 App 处于前台活跃态、上一分享会话彻底收尾且无任何转场动画（调用方控制短等待，绝不在后台作废队列）。
    @MainActor
    static func waitUntilForegroundAndIdle(maxWaitMs: Int = 1500) async -> Bool {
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

    /// 弹出单次干净的系统分享面板：零后台强关、零竞态吞点击、瞬时转场自动重试一次确保连发必弹。
    @MainActor
    static func presentWithOutcome(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                                   completion: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
        if let existing = activeSession {
            if existing.isFinished {
                activeSession = nil
            } else if existing.shouldSettleOnForegroundReturn && UIApplication.shared.applicationState == .active {
                existing.completeBackgroundHandoffNow()
            } else if existing.isStartingPresentation || existing.controller?.presentingViewController != nil {
                completion(.cancelled)
                return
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
                let rawValue = type.rawValue
                Task { @MainActor in
                    session.handleActivitySelected(rawValue)
                }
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
            // 微信切回前台自动弹出下一家时，UIKit 偶发有 100~350ms 的隐式转场收尾；
            // 最多尝试 3 次平滑弹出（仅在前台活跃态下重试），彻底消除偶发「Attempt to present while dismissal in progress」。
            let retryDelaysNs: [UInt64] = [0, 220_000_000, 350_000_000]
            for (attempt, delayNs) in retryDelaysNs.enumerated() {
                if delayNs > 0 {
                    try? await Task.sleep(nanoseconds: delayNs)
                }
                guard !session.isFinished else { return }

                await waitUntilForegroundAndSettled(maxWaitMs: attempt == 0 ? 1200 : 600)
                if let stale = presentedActivityController() {
                    await dismissCleanly(stale)
                    await waitUntilForegroundAndSettled(maxWaitMs: 600)
                }

                guard !session.isFinished else { return }
                guard UIApplication.shared.applicationState == .active else {
                    session.finish(activity: .none, completed: false, hasError: false)
                    return
                }
                guard !isBusy,
                      let top = topController(),
                      top.view.window != nil,
                      top.presentedViewController == nil else {
                    continue
                }

                if let popover = controller.popoverPresentationController {
                    popover.sourceView = top.view
                    popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
                    popover.permittedArrowDirections = []
                }

                top.present(controller, animated: true)
                if controller.presentingViewController != nil {
                    session.attachPresentedController(controller)
                    return
                }
            }

            if !session.isFinished {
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
