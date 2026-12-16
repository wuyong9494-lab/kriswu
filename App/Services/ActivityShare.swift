import LinkPresentation
import UIKit

/// 系统分享面板（发到微信等）：回报所选分享操作结果，并兼容微信等三方扩展跳离本 App 时的回调特性。
enum ActivityShare {
    /// 只往微信这类聊天 App 发：面板里去掉用不上的（隔空投送、信息、邮件、打印……），微信就挪到 App 那一排前面
    @MainActor
    static var chatOnly: [UIActivity.ActivityType] {
        [.airDrop, .message, .mail, .print, .assignToContact, .addToReadingList, .openInIBooks, .markupAsPDF]
    }

    /// 这些操作只在本机保存或处理内容，完成后不能给运营商记「已发」。
    /// 不对白名单外的第三方分享 App 作限制，保留微信等扩展的兼容性。
    @MainActor
    private static var localActivities: [UIActivity.ActivityType] {
        [.copyToPasteboard, .saveToCameraRoll, .print, .assignToContact,
         .addToReadingList, .openInIBooks, .markupAsPDF]
    }

    /// 线程安全记录系统分享面板实际选中的渠道与点选时间（UIKit 可能在后台扩展准备线程调用 itemForActivityType）。
    private final class ActivityTracker: @unchecked Sendable {
        private let lock = NSLock()
        private let localIdentifiers: Set<String>
        private var selected: ShareCompletionGate.Activity = .none
        private var selectedAt: Date?

        init(localIdentifiers: Set<String>) {
            self.localIdentifiers = localIdentifiers
        }

        func classify(_ type: UIActivity.ActivityType?) -> ShareCompletionGate.Activity {
            guard let type else { return .none }
            return localIdentifiers.contains(type.rawValue) ? .local : .externalOrUnknown
        }

        func record(_ type: UIActivity.ActivityType) {
            let value = classify(type)
            let now = Date()
            lock.lock()
            selected = value
            if selectedAt == nil || value == .externalOrUnknown {
                selectedAt = now
            }
            lock.unlock()
        }

        var current: ShareCompletionGate.Activity {
            lock.lock()
            defer { lock.unlock() }
            return selected
        }

        var elapsedSinceSelection: TimeInterval {
            lock.lock()
            let started = selectedAt
            lock.unlock()
            guard let started else { return 0 }
            return max(0, Date().timeIntervalSince(started))
        }
    }

    /// 微信等外部 App 交接切回后的短暂保护窗口：避免根视图立刻发起全量同步/磁盘写盘抢占主线程导致下一家弹窗卡顿。
    @MainActor
    static var suppressForegroundRefreshUntil: Date = .distantPast

    @MainActor
    private static weak var lingeringController: UIActivityViewController?

    @MainActor
    private static var foregroundCleanupInstalled = false

    @MainActor
    private static func installGlobalForegroundCleanupIfNeeded() {
        guard !foregroundCleanupInstalled else { return }
        foregroundCleanupInstalled = true
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                dismissLingeringActivityControllers()
            }
        }
    }

    /// 兜底清理任何已交接外部 App 但被系统挂起延后关闭的旧分享面板，确保切回 App 瞬间绝不闪现上一站。
    @MainActor
    static func dismissLingeringActivityControllers() {
        guard let vc = lingeringController else { return }
        lingeringController = nil
        if vc.presentingViewController != nil, !vc.isBeingDismissed {
            vc.dismiss(animated: false, completion: nil)
        }
    }

    @MainActor
    private static func dismissAnyPresentedActivityController() {
        var current = rootController
        while let presented = current?.presentedViewController {
            if let activity = presented as? UIActivityViewController {
                if !activity.isBeingDismissed {
                    activity.dismiss(animated: false, completion: nil)
                }
                return
            }
            current = presented
        }
    }

    @MainActor
    private final class Session {
        private var gate = ShareCompletionGate()
        private let callback: @MainActor (ShareCompletionGate.Outcome) -> Void
        let tracker: ActivityTracker
        private(set) var didLeaveForeground = false
        private(set) var externalActivityDetected = false
        private(set) var isFinished = false
        private var resignObserver: NSObjectProtocol?
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        weak var controller: UIActivityViewController?

        init(localIdentifiers: Set<String>, callback: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
            self.tracker = ActivityTracker(localIdentifiers: localIdentifiers)
            self.callback = callback
        }

        private func hasExternalSelectionOrExtensionActive() -> Bool {
            if tracker.current == .local { return false }
            if tracker.current == .externalOrUnknown { return true }
            if let vc = controller {
                if vc.presentingViewController == nil { return true }
                if vc.presentedViewController != nil { return true }
            }
            return false
        }

        func installLifecycleObservers() {
            guard bgObserver == nil else { return }
            ActivityShare.installGlobalForegroundCleanupIfNeeded()
            resignObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isFinished else { return }
                    if self.hasExternalSelectionOrExtensionActive() {
                        self.externalActivityDetected = true
                        self.didLeaveForeground = true
                    }
                }
            }
            bgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isFinished else { return }
                    guard self.tracker.current != .local else { return }
                    if self.externalActivityDetected || self.hasExternalSelectionOrExtensionActive() {
                        self.externalActivityDetected = true
                        self.didLeaveForeground = true
                        ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                        // 立即在切后台时无动画关闭当前站的分享面板并记为已交接，
                        // 彻底杜绝切回 App 时旧站分享面板再次弹出来！
                        if let vc = self.controller {
                            ActivityShare.lingeringController = vc
                            if vc.presentingViewController != nil, !vc.isBeingDismissed {
                                vc.dismiss(animated: false, completion: nil)
                            }
                        }
                        self.commitFinish(
                            activity: .externalOrUnknown,
                            completed: false,
                            hasError: false,
                            handedOffToExternalApp: true
                        )
                    }
                }
            }
            fgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleReturnFromBackground()
                }
            }
        }

        private func handleReturnFromBackground() {
            guard !isFinished, didLeaveForeground else { return }
            // 仅当确实已选择外部 App（如微信）或扩展已接管时才收口；
            // 避免用户只是切后台看一眼群名、分享面板仍处于未选渠道状态时被误关。
            let effective: ShareCompletionGate.Activity = tracker.current == .none
                ? (externalActivityDetected || hasExternalSelectionOrExtensionActive() ? .externalOrUnknown : .none)
                : tracker.current
            guard effective == .externalOrUnknown else { return }
            ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            if let vc = controller, vc.presentingViewController != nil, !vc.isBeingDismissed {
                ActivityShare.lingeringController = vc
                vc.dismiss(animated: false) { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.commitFinish(
                            activity: .externalOrUnknown,
                            completed: false,
                            hasError: false,
                            handedOffToExternalApp: true
                        )
                    }
                }
            } else {
                commitFinish(
                    activity: .externalOrUnknown,
                    completed: false,
                    hasError: false,
                    handedOffToExternalApp: true
                )
            }
        }

        func finish(activity: ShareCompletionGate.Activity = .none,
                    completed: Bool = false, hasError: Bool = false) {
            guard !isFinished else { return }
            // 若三方扩展被系统中断导致回调里 type=nil，沿用 itemForActivityType 已记录的真实渠道；
            // 若已跳转至外部 App 且面板已自动收起，同样视为外部渠道交接。
            var effective: ShareCompletionGate.Activity = (activity == .none) ? tracker.current : activity
            let appSwitchedNow = didLeaveForeground || UIApplication.shared.applicationState != .active
            if effective == .none && (appSwitchedNow || externalActivityDetected)
                && (externalActivityDetected || controller?.presentingViewController == nil || controller?.presentedViewController != nil) {
                effective = .externalOrUnknown
            }

            if effective == .externalOrUnknown, (!completed || hasError), !appSwitchedNow {
                // 微信等三方扩展跳进主客户端时，completionWithItemsHandler 常比 willResignActive/didEnterBackground 早 100~800ms；
                // 轮询最多 0.9s，一旦检测到切离本 App 立刻判定为已交接；
                // 若未切离（微信 8.x 分享弹窗内直接发送后常报 completed=false, error=nil），且用户在微信扩展内停留 >=0.5s 无错返回，同样判定已发送推进下一家。
                Task { @MainActor [weak self] in
                    for _ in 0..<9 {
                        guard let self, !self.isFinished else { return }
                        if self.didLeaveForeground || UIApplication.shared.applicationState != .active {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    guard let self, !self.isFinished else { return }
                    let switchedAfterSettle = self.didLeaveForeground || UIApplication.shared.applicationState != .active
                    let inlineCompleted = !switchedAfterSettle && !hasError && self.tracker.elapsedSinceSelection >= 0.5
                    if switchedAfterSettle || inlineCompleted {
                        ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
                    }
                    self.commitFinish(
                        activity: effective,
                        completed: completed,
                        hasError: hasError,
                        handedOffToExternalApp: switchedAfterSettle,
                        completedInlineExternalFlow: inlineCompleted
                    )
                }
                return
            }

            let inlineCompleted = !appSwitchedNow && effective == .externalOrUnknown && !hasError && tracker.elapsedSinceSelection >= 0.5
            if effective == .externalOrUnknown && (completed || appSwitchedNow || inlineCompleted) {
                ActivityShare.suppressForegroundRefreshUntil = Date().addingTimeInterval(4.0)
            }
            commitFinish(
                activity: effective,
                completed: completed,
                hasError: hasError,
                handedOffToExternalApp: appSwitchedNow,
                completedInlineExternalFlow: inlineCompleted
            )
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
            cleanupObservers()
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

    /// 兼容既有布尔接口：仅明确完成或成功跳转外部 App 交接时返回 true。
    @MainActor
    static func present(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                        completion: @escaping @MainActor (Bool) -> Void) {
        presentWithOutcome(items, excluding: excluded) { outcome in
            completion(outcome == .dispatched)
        }
    }

    /// 连着发的时候，若用户刚跳进微信发上一家，先静静等用户切回本 App（applicationState == .active）
    /// 并确保任何残留的旧面板彻底关闭后再弹出下一家，过渡动画期间自动重试最多 5 次。
    @MainActor
    static func presentWithOutcome(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                                   completion: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
        let localIdentifiers = Set(localActivities.map(\.rawValue))
        let session = Session(localIdentifiers: localIdentifiers, callback: completion)
        let tracker = session.tracker
        for case let payload as SharePayload in items {
            payload.onActivitySelected = { type in
                tracker.record(type)
            }
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        session.controller = controller
        controller.completionWithItemsHandler = { type, completed, _, error in
            let activity = tracker.classify(type)
            let hasError = error != nil
            Task { @MainActor in
                session.finish(activity: activity, completed: completed, hasError: hasError)
            }
        }
        Task { @MainActor in
            session.installLifecycleObservers()
            for attempt in 0..<6 {
                await waitUntilActive()
                dismissLingeringActivityControllers()
                if attempt >= 1 {
                    dismissAnyPresentedActivityController()
                }
                await waitUntilIdle(maxWaitMs: 3000)
                await waitUntilActive()
                guard !isBusy, let top = topController(), top.view.window != nil else {
                    if attempt < 5 {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        continue
                    }
                    session.finish()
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
                    return
                }
                // 若刚从微信切回时 UIKit 转场尚未完全落地，间隔 200ms 自动重试
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if controller.presentingViewController == nil {
                session.finish()
            }
        }
    }

    /// 等待上一个系统分享面板或过渡动画彻底收起，再弹出下一个分享面板或提示，避免 UIKit 静默丢弃弹窗。
    @MainActor
    static func waitUntilIdle(maxWaitMs: Int = 5000) async {
        let maxSteps = max(1, maxWaitMs / 80)
        var waited = 0
        while isBusy, waited < maxSteps, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
            waited += 1
        }
    }

    @MainActor
    private final class ActiveWaitBox {
        var observer: NSObjectProtocol?
        var continuation: CheckedContinuation<Void, Never>?

        func resumeOnce() {
            if let obs = observer {
                NotificationCenter.default.removeObserver(obs)
                observer = nil
            }
            if let cont = continuation {
                continuation = nil
                cont.resume()
            }
        }
    }

    /// 若当前处于后台/过渡态（例如用户在微信里选群发送），挂起等待回到前台后再继续弹出下一家；支持任务取消即时释放。
    @MainActor
    static func waitUntilActive() async {
        guard UIApplication.shared.applicationState != .active, !Task.isCancelled else { return }
        let box = ActiveWaitBox()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                box.continuation = continuation
                box.observer = NotificationCenter.default.addObserver(
                    forName: UIApplication.didBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    MainActor.assumeIsolated {
                        box.resumeOnce()
                    }
                }
                if UIApplication.shared.applicationState == .active || Task.isCancelled {
                    box.resumeOnce()
                }
            }
        } onCancel: {
            Task { @MainActor in
                box.resumeOnce()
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

    /// 最上面那一层（分享面板从它上面弹出来）
    @MainActor
    private static func topController() -> UIViewController? {
        guard var top = rootController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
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
/// 使用线程安全设计 + 轻量占位对象：
/// 1) 占位只给 1×1 图 / 轻量文本，弹出分享面板瞬间零拷贝不卡顿；
/// 2) 强制 UIKit 在用户点选微信等渠道时一定回调 `itemForActivityType:`，精准捕获所选渠道。
final class SharePayload: NSObject, UIActivityItemSource, @unchecked Sendable {
    let item: Any
    let title: String
    let preview: UIImage?
    private let callbackLock = NSLock()
    private var _onActivitySelected: (@Sendable (UIActivity.ActivityType) -> Void)?

    private static let placeholderImage: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }()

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
        if item is UIImage { return Self.placeholderImage }
        if item is String { return " " }
        return item
    }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        if let type {
            onActivitySelected?(type)
        }
        return item
    }

    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        title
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
