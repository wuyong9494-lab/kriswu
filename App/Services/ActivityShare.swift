import LinkPresentation
import os
import UIKit
import UniformTypeIdentifiers

/// 系统分享面板（发到微信等）：
/// - 单一活跃会话强引用托管，彻底消除 `[weak self]` 提前释放导致的回调丢失与按钮永久卡死；
/// - 绝不盲目调用 `dismiss` 关闭仍在展示的面板：仅允许回收**明确完成后台外部交接后残留**的那一个旧面板实例；
/// - 绝不在 `top.present` 同步返回行因 `presentingViewController == nil` 立刻取消会话或重入销毁自身（iOS 26 上 UIKit 转场挂载可能异步完成）；
/// - 严格区分本机/Apple 系统预热活动与微信等三方扩展，关面板或本机操作绝不误标「已发」。
enum ActivityShare {
    @MainActor
    private static let logger = Logger(subsystem: "com.kriswu.shiftreminder", category: "ActivityShare")

    @MainActor
    private static var traceLines: [String] = []

    @MainActor
    private static let traceFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// 记录最近 40 条无隐私分享事件轨迹（仅含时间戳、事件名、应用前后台态与活动标识），便于排查真机微信交接时序。
    @MainActor
    static func recordTrace(_ message: String) {
        let stamp = traceFormatter.string(from: Date())
        let line = "[\(stamp)] \(message)"
        traceLines.append(line)
        if traceLines.count > 40 {
            traceLines.removeFirst(traceLines.count - 40)
        }
        logger.notice("\(line, privacy: .public)")
    }

    @MainActor
    static var recentTraceText: String {
        traceLines.joined(separator: "\n")
    }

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

    /// 唯一允许被兜底 `dismiss` 的残留面板：仅当该面板已经完成后台外部 App 交接（如跳进微信）且回到前台仍残留时才写入。
    /// 任何正在展示、尚未跳走或由用户正常操作的面板绝不会被写入或误杀。
    @MainActor
    private static weak var orphanedAfterBackgroundHandoff: UIActivityViewController?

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

    @MainActor
    static func stateLabel(_ state: ShareSessionCoordinator.AppState) -> String {
        switch state {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        }
    }

    static func outcomeLabel(_ outcome: ShareCompletionGate.Outcome) -> String {
        switch outcome {
        case .dispatched: return "dispatched"
        case .unconfirmedExternal: return "unconfirmedExternal"
        case .cancelled: return "cancelled"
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
        private(set) var didPresentationAccept = false
        private(set) var didPresentationComplete = false
        private var resignObserver: NSObjectProtocol?
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        private var settleTask: Task<Void, Never>?
        private var foregroundCleanupTask: Task<Void, Never>?
        private var inactiveSafetyTask: Task<Void, Never>?
        private var presentationWatchdogTask: Task<Void, Never>?
        /// 强引用直到 `commitOutcome` 清零，防止 iOS 26 异步转场期间控制器被提前释放；`commitOutcome` 会清空闭包断开环引用。
        var controller: UIActivityViewController?
        weak var hostController: UIViewController?

        var isFinished: Bool { coordinator.isFinished }
        var shouldSettleOnForegroundReturn: Bool { coordinator.shouldSettleOnForegroundReturn }

        var isCurrentlyAttachedToHierarchy: Bool {
            guard let vc = controller else { return false }
            return vc.presentingViewController != nil
                || vc.isBeingPresented
                || vc.viewIfLoaded?.window != nil
                || hostController?.presentedViewController === vc
                || ActivityShare.presentedActivityController() === vc
        }

        var isActivelyPresentedOrStarting: Bool {
            guard !isFinished else { return false }
            return isStartingPresentation || isCurrentlyAttachedToHierarchy
        }

        init(callback: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
            self.callback = callback
            super.init()
        }

        func attachControllerBeforePresent(_ controller: UIActivityViewController, host: UIViewController) {
            self.controller = controller
            self.hostController = host
            // 绝不覆盖 UIActivityViewController 自身的 presentationController?.delegate（iOS 16–26 内部依赖其收口），
            // 统一由 completionWithItemsHandler + 前后台生命周期状态机可靠收口。
            installLifecycleObservers()
        }

        func markPresentationAccepted() {
            didPresentationAccept = true
            isStartingPresentation = false
        }

        func markPresentationCompleted() {
            didPresentationAccept = true
            didPresentationComplete = true
            isStartingPresentation = false
            presentationWatchdogTask?.cancel()
            presentationWatchdogTask = nil
        }

        func armPresentationWatchdog() {
            guard !didPresentationComplete, !isFinished else { return }
            presentationWatchdogTask?.cancel()
            presentationWatchdogTask = Task { @MainActor in
                defer { self.presentationWatchdogTask = nil }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !self.isFinished, !Task.isCancelled else { return }
                if self.didPresentationComplete || self.isCurrentlyAttachedToHierarchy {
                    self.isStartingPresentation = false
                    return
                }
                ActivityShare.recordTrace("watchdog: controller never attached after 1.5s, cancelling")
                self.finish(activity: .none, completed: false, hasError: false)
            }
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
            let state = ActivityShare.currentAppState
            ActivityShare.recordTrace("itemForActivity=\(rawValue) state=\(ActivityShare.stateLabel(state))")
            let action = coordinator.recordActivitySelected(
                activityIdentifier: rawValue,
                appState: state
            )
            apply(action)
        }

        private func handleWillResignActive() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let hasExtModal = controller?.presentedViewController != nil
            let alreadyDismissed = didPresentationAccept && controller != nil && !isCurrentlyAttachedToHierarchy
            ActivityShare.recordTrace("willResignActive extSel=\(coordinator.hasExternalSelection) extModal=\(hasExtModal) dismissed=\(alreadyDismissed)")
            let action = coordinator.handleWillResignActive(
                hasPresentedExtensionModal: hasExtModal,
                didSheetAlreadyDismiss: alreadyDismissed
            )
            apply(action)
        }

        private func handleDidEnterBackground() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            let hasExtModal = controller?.presentedViewController != nil
            let alreadyDismissed = didPresentationAccept && controller != nil && !isCurrentlyAttachedToHierarchy
            ActivityShare.recordTrace("didEnterBackground extSel=\(coordinator.hasExternalSelection) extModal=\(hasExtModal) dismissed=\(alreadyDismissed)")
            let action = coordinator.handleDidEnterBackground(
                hasPresentedExtensionModal: hasExtModal,
                didSheetAlreadyDismiss: alreadyDismissed
            )
            apply(action)
        }

        private func handleDidBecomeActive() {
            guard !isFinished else { return }
            syncTrackerIntoCoordinator()
            guard !isFinished else { return }
            ActivityShare.recordTrace("didBecomeActive shouldSettle=\(shouldSettleOnForegroundReturn)")
            let action = coordinator.handleDidBecomeActive()
            apply(action)
        }

        func completeBackgroundHandoffNow() {
            guard !isFinished else { return }
            if let vc = controller, vc.presentingViewController != nil {
                ActivityShare.orphanedAfterBackgroundHandoff = vc
            }
            apply(coordinator.finalizeForegroundHandoff())
        }

        func forceCancelIfOrphaned() {
            guard !isFinished else { return }
            ActivityShare.recordTrace("forceCancelIfOrphaned")
            apply(coordinator.forceCancel())
        }

        func finish(activity: ShareCompletionGate.Activity = .none,
                    completed: Bool = false,
                    hasError: Bool = false) {
            guard !isFinished else { return }
            isStartingPresentation = false
            presentationWatchdogTask?.cancel()
            presentationWatchdogTask = nil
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
            // 先在 750ms 窗口内每 50ms 检查是否离开前台；若 750ms 后面板或内嵌微信弹窗仍可见，绝不强行关闭或提前结算，
            // 继续等待用户跳离前台或面板自行收起。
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
                // 若面板仍在屏幕上展示（例如微信内嵌发送弹窗尚未关掉），耐心等待其离开前台或自然收起，绝不强关！
                var extraWaits = 0
                while !self.isFinished, !Task.isCancelled, extraWaits < 480 {
                    let state = ActivityShare.currentAppState
                    if state != .active {
                        self.apply(self.coordinator.handleInlineSettleElapsed(appState: state))
                        return
                    }
                    guard let vc = self.controller,
                          vc.presentingViewController != nil,
                          !vc.isBeingDismissed else {
                        break
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    extraWaits += 1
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

                // 若该面板仍在初次弹出动画中，绝不误关。
                if vc.isBeingPresented {
                    ActivityShare.recordTrace("settleOnForegroundReturn skipped: vc.isBeingPresented")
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

                // 仅当该面板确实完成了外部 App 跳转且 presenter 当前呈现的正是它时，才在回到前台后收起残留面板。
                if self.coordinator.shouldSettleOnForegroundReturn,
                   let presenter = vc.presentingViewController,
                   presenter.presentedViewController === vc {
                    ActivityShare.orphanedAfterBackgroundHandoff = vc
                    ActivityShare.recordTrace("dismissing orphaned post-handoff sheet")
                    let watchdog = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard !self.isFinished else { return }
                        self.apply(self.coordinator.finalizeForegroundHandoff())
                    }
                    presenter.dismiss(animated: false) {
                        Task { @MainActor in
                            watchdog.cancel()
                            if ActivityShare.orphanedAfterBackgroundHandoff === vc {
                                ActivityShare.orphanedAfterBackgroundHandoff = nil
                            }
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
            presentationWatchdogTask?.cancel()
            presentationWatchdogTask = nil
            cleanupObservers()
            if outcome == .dispatched,
               coordinator.didEnterBackgroundAfterExternalSelection,
               let vc = controller,
               vc.presentingViewController != nil,
               !vc.isBeingPresented {
                ActivityShare.orphanedAfterBackgroundHandoff = vc
            }
            controller?.completionWithItemsHandler = nil
            controller = nil
            hostController = nil
            if ActivityShare.activeSession === self {
                ActivityShare.activeSession = nil
            }
            if outcome == .dispatched {
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            }
            ActivityShare.recordTrace("commit outcome=\(ActivityShare.outcomeLabel(outcome))")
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

    /// 回到前台且当前已无活跃分享会话时，仅回收此前明确完成后台交接后残留的那一个旧面板，绝不误关任何活跃分享面板。
    @MainActor
    static func dismissStaleShareSheetIfIdle() {
        guard !hasActiveSession,
              UIApplication.shared.applicationState == .active,
              let orphan = orphanedAfterBackgroundHandoff,
              !orphan.isBeingPresented,
              !orphan.isBeingDismissed,
              let presenter = orphan.presentingViewController,
              presenter.presentedViewController === orphan else { return }
        orphanedAfterBackgroundHandoff = nil
        recordTrace("dismissStaleShareSheetIfIdle: dismissing tracked orphan")
        presenter.dismiss(animated: false)
    }

    /// 等待 App 处于前台活跃态、上一分享会话彻底收尾且无任何转场动画（绝不关闭未标记为后台残留的活跃面板）。
    @MainActor
    static func waitUntilForegroundAndIdle(maxWaitMs: Int = 1500) async -> Bool {
        let maxSteps = max(1, maxWaitMs / 50)
        var waited = 0
        while waited < maxSteps, !Task.isCancelled {
            if UIApplication.shared.applicationState == .active, !hasActiveSession {
                await dismissOrphanedBackgroundControllerIfNeeded(excluding: nil)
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

    /// 弹出单次干净的系统分享面板：
    /// - 仅在 `present` 之前清理已登记的后台残留旧面板；
    /// - `top.present` 调用前即挂载并强引用 `controller`，使用 UIKit `completion` 与 1.5s 看门狗校验，
    ///   彻底杜绝 iOS 26 下同步读取 `presentingViewController == nil` 导致的自杀或提前结算。
    @MainActor
    static func presentWithOutcome(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                                   completion: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
        recordTrace("presentWithOutcome items=\(items.count) state=\(stateLabel(currentAppState)) hasActive=\(activeSession != nil)")
        if let existing = activeSession {
            if existing.isFinished {
                activeSession = nil
            } else if existing.shouldSettleOnForegroundReturn && UIApplication.shared.applicationState == .active {
                existing.completeBackgroundHandoffNow()
            } else if existing.isActivelyPresentedOrStarting {
                recordTrace("presentWithOutcome ignored: existing session still active")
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
            payload.onActivitySelected = { [weak session] type in
                tracker.record(type)
                let rawValue = type.rawValue
                Task { @MainActor in
                    session?.handleActivitySelected(rawValue)
                }
            }
        }

        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        controller.completionWithItemsHandler = { type, completed, _, error in
            let raw = type?.rawValue ?? "nil"
            let activity = tracker.classify(type)
            let hasError = error != nil
            let errDesc = error?.localizedDescription ?? ""
            Task { @MainActor in
                ActivityShare.recordTrace("completion type=\(raw) completed=\(completed) err=\(errDesc) state=\(ActivityShare.stateLabel(ActivityShare.currentAppState))")
                session.finish(activity: activity, completed: completed, hasError: hasError)
            }
        }

        Task { @MainActor in
            // 1) 让出 1 帧（~30ms），确保 SwiftUI 按钮点击引发的状态更新（如置灰按钮、requestShare）先提交完毕，
            //    避免 SwiftUI 同帧重绘与 UIKit 弹出发生竞争。
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard !session.isFinished else { return }

            // 2) 仅在调用 present 之前清理可能残留的后台交接旧面板，并等待前台活跃态与转场结束。
            await dismissOrphanedBackgroundControllerIfNeeded(excluding: controller)
            await waitUntilForegroundAndSettled(maxWaitMs: 1800)
            await dismissOrphanedBackgroundControllerIfNeeded(excluding: controller)
            guard !session.isFinished else { return }

            var busyWait = 0
            while (isBusy || topController()?.presentedViewController != nil), busyWait < 24, !session.isFinished {
                try? await Task.sleep(nanoseconds: 50_000_000)
                busyWait += 1
            }
            guard !session.isFinished else { return }

            guard UIApplication.shared.applicationState == .active else {
                recordTrace("present aborted: appState=\(stateLabel(currentAppState))")
                session.finish(activity: .none, completed: false, hasError: false)
                return
            }

            guard !isBusy,
                  let top = topController(),
                  top.view.window != nil,
                  top.presentedViewController == nil else {
                let topName = topController().map { String(describing: type(of: $0)) } ?? "nil"
                let presentedName = topController()?.presentedViewController.map { String(describing: type(of: $0)) } ?? "nil"
                recordTrace("present aborted: busy=\(isBusy) top=\(topName) presented=\(presentedName)")
                session.finish(activity: .none, completed: false, hasError: false)
                return
            }

            if let popover = controller.popoverPresentationController {
                popover.sourceView = top.view
                popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
                popover.permittedArrowDirections = []
            }

            // 3) 调用 present 前先挂好强引用与生命周期监听；调用后绝不重入或自行 dismiss。
            session.attachControllerBeforePresent(controller, host: top)
            recordTrace("calling top.present on \(type(of: top))")
            top.present(controller, animated: true) {
                Task { @MainActor in
                    ActivityShare.recordTrace("present completion fired presentingVC=\(controller.presentingViewController != nil)")
                    session.markPresentationCompleted()
                }
            }

            let syncPresenting = controller.presentingViewController != nil
            let syncTopMatches = top.presentedViewController === controller
            let syncBeingPresented = controller.isBeingPresented
            recordTrace("after present sync presentingVC=\(syncPresenting) topMatches=\(syncTopMatches) beingPresented=\(syncBeingPresented)")
            if syncPresenting || syncTopMatches || syncBeingPresented {
                session.markPresentationAccepted()
            }
            session.armPresentationWatchdog()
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
    private static func dismissOrphanedBackgroundControllerIfNeeded(excluding: UIActivityViewController?) async {
        guard UIApplication.shared.applicationState == .active,
              let orphan = orphanedAfterBackgroundHandoff else { return }
        guard orphan !== excluding else { return }
        if orphan.isBeingPresented { return }
        guard let presenter = orphan.presentingViewController,
              presenter.presentedViewController === orphan else {
            orphanedAfterBackgroundHandoff = nil
            return
        }
        if orphan.isBeingDismissed {
            await waitUntilForegroundAndSettled(maxWaitMs: 600)
            if orphan.presentingViewController == nil {
                orphanedAfterBackgroundHandoff = nil
            }
            return
        }
        recordTrace("dismissOrphaned: cleaning up post-handoff sheet")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let box = ContinuationResumeBox(continuation)
            let watchdog = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                box.resumeOnce()
            }
            presenter.dismiss(animated: false) {
                Task { @MainActor in
                    watchdog.cancel()
                    if ActivityShare.orphanedAfterBackgroundHandoff === orphan {
                        ActivityShare.orphanedAfterBackgroundHandoff = nil
                    }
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
    private let isJPEGBacked: Bool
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
        if let image = item as? UIImage {
            let normalized = Self.normalizedImageForShare(image)
            self.item = normalized.image
            self.isJPEGBacked = normalized.isJPEG
        } else {
            self.item = item
            self.isJPEGBacked = false
        }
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

    func activityViewController(_ controller: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
        if item is UIImage {
            return isJPEGBacked ? UTType.jpeg.identifier : UTType.png.identifier
        }
        if item is String {
            return UTType.plainText.identifier
        }
        return UTType.data.identifier
    }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        if let preview, let thumb = Self.thumbnailForShareMetadata(preview) {
            metadata.iconProvider = NSItemProvider(object: thumb)
        }
        return metadata
    }

    /// 将离屏渲染的内存态 UIImage 转为标准 PNG/JPEG 编码后再重建位图，避免 iOS 26 微信分享扩展跨进程序列化失败。
    private static func normalizedImageForShare(_ image: UIImage) -> (image: UIImage, isJPEG: Bool) {
        if let pngData = image.pngData(),
           pngData.count <= 4_500_000,
           let decoded = UIImage(data: pngData) {
            return (decoded, false)
        }
        if let jpegData = image.jpegData(compressionQuality: 0.88),
           let decoded = UIImage(data: jpegData) {
            return (decoded, true)
        }
        return (image, false)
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
