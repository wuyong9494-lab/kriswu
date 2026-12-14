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

    /// 线程安全记录系统分享面板实际选中的渠道（UIKit 可能在后台扩展准备线程调用 itemForActivityType）。
    private final class ActivityTracker: @unchecked Sendable {
        private let lock = NSLock()
        private let localIdentifiers: Set<String>
        private var selected: ShareCompletionGate.Activity = .none

        init(localIdentifiers: Set<String>) {
            self.localIdentifiers = localIdentifiers
        }

        func classify(_ type: UIActivity.ActivityType?) -> ShareCompletionGate.Activity {
            guard let type else { return .none }
            return localIdentifiers.contains(type.rawValue) ? .local : .externalOrUnknown
        }

        func record(_ type: UIActivity.ActivityType) {
            let value = classify(type)
            lock.lock()
            selected = value
            lock.unlock()
        }

        var current: ShareCompletionGate.Activity {
            lock.lock()
            defer { lock.unlock() }
            return selected
        }
    }

    @MainActor
    private final class Session {
        private var gate = ShareCompletionGate()
        private let callback: @MainActor (ShareCompletionGate.Outcome) -> Void
        let tracker: ActivityTracker
        private(set) var didLeaveForeground = false
        private(set) var isFinished = false
        private var bgObserver: NSObjectProtocol?
        private var fgObserver: NSObjectProtocol?
        weak var controller: UIActivityViewController?

        init(localIdentifiers: Set<String>, callback: @escaping @MainActor (ShareCompletionGate.Outcome) -> Void) {
            self.tracker = ActivityTracker(localIdentifiers: localIdentifiers)
            self.callback = callback
        }

        func installLifecycleObservers() {
            guard bgObserver == nil else { return }
            bgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.didLeaveForeground = true
                }
            }
            fgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleReturnFromBackground()
                }
            }
        }

        private func handleReturnFromBackground() {
            guard !isFinished, didLeaveForeground else { return }
            // 从微信等外部 App 切回时，等待 450ms 看系统是否补发 completionWithItemsHandler；
            // 若扩展因跳转或内存回收丢弃回调，则自动兜底收口，绝不卡死队列与按钮。
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !self.isFinished else { return }
                let effective = self.tracker.current
                if let vc = self.controller, vc.presentingViewController != nil {
                    vc.dismiss(animated: false) { [weak self] in
                        Task { @MainActor [weak self] in
                            self?.finish(activity: effective, completed: false, hasError: false)
                        }
                    }
                } else {
                    self.finish(activity: effective, completed: false, hasError: false)
                }
            }
        }

        func finish(activity: ShareCompletionGate.Activity = .none,
                    completed: Bool = false, hasError: Bool = false) {
            // 若三方扩展被系统中断导致回调里 type=nil，沿用 itemForActivityType 已记录的真实渠道
            let effective: ShareCompletionGate.Activity = (activity == .none) ? tracker.current : activity
            let appSwitched = didLeaveForeground || UIApplication.shared.applicationState != .active
            if effective == .externalOrUnknown, (!completed || hasError), !appSwitched {
                // 微信等三方扩展跳进主客户端时，completionWithItemsHandler 常比 didEnterBackground 早 50~250ms 触发；
                // 等 350ms 确认是否确实切离了本 App，避免把正常跳微信发送误判为取消。
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard let self, !self.isFinished else { return }
                    let switchedAfterSettle = self.didLeaveForeground || UIApplication.shared.applicationState != .active
                    self.commitFinish(activity: effective, completed: completed, hasError: hasError,
                                      handedOffToExternalApp: switchedAfterSettle)
                }
                return
            }
            commitFinish(activity: effective, completed: completed, hasError: hasError,
                         handedOffToExternalApp: appSwitched)
        }

        private func commitFinish(activity: ShareCompletionGate.Activity,
                                  completed: Bool,
                                  hasError: Bool,
                                  handedOffToExternalApp: Bool) {
            guard let outcome = gate.resolve(
                activity: activity,
                completed: completed,
                hasError: hasError,
                handedOffToExternalApp: handedOffToExternalApp
            ) else { return }
            isFinished = true
            cleanupObservers()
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

    /// 兼容既有布尔回调接口：仅明确完成或成功跳转外部 App 交接时返回 true。
    @MainActor
    static func present(_ items: [Any], excluding excluded: [UIActivity.ActivityType] = [],
                        completion: @escaping @MainActor (Bool) -> Void) {
        presentWithOutcome(items, excluding: excluded) { outcome in
            completion(outcome == .dispatched)
        }
    }

    /// 连着发的时候，若用户刚跳进微信发上一家，先静静等用户切回本 App（applicationState == .active）
    /// 且上一个面板完全收起后再弹出下一家，避免在后台弹窗失败或被系统回收。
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
            await waitUntilActive()
            var waited = 0
            while isBusy, waited < 50 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            await waitUntilActive()
            guard !isBusy, let top = topController() else {
                session.finish()
                return
            }
            // iPad 上从屏幕中间弹出
            if let popover = controller.popoverPresentationController {
                popover.sourceView = top.view
                popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
                popover.permittedArrowDirections = []
            }
            session.installLifecycleObservers()
            top.present(controller, animated: true)
            if controller.presentingViewController == nil {
                session.finish()
            }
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
                    Task { @MainActor in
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
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
    }

    /// 最上面那一层（分享面板从它上面弹出来）
    @MainActor
    private static func topController() -> UIViewController? {
        guard var top = rootController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    /// 还有分享面板开着，或者有一层正在弹出、收起
    @MainActor
    private static var isBusy: Bool {
        var current = rootController
        while let controller = current {
            if controller is UIActivityViewController || controller.isBeingPresented || controller.isBeingDismissed { return true }
            current = controller.presentedViewController
        }
        return false
    }
}

/// 分享面板最上面显示的标题（「1/4 · 甲站数传计划」），连着发几家时一眼看出这次发给谁。
/// 分享面板在主线程问这些（@preconcurrency：按主线程的代码对待）
@MainActor
final class SharePayload: NSObject, @preconcurrency UIActivityItemSource {
    let item: Any
    let title: String
    let preview: UIImage?
    var onActivitySelected: (@Sendable (UIActivity.ActivityType) -> Void)?

    init(_ item: Any, title: String, preview: UIImage? = nil) {
        self.item = item
        self.title = title
        self.preview = preview
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { item }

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

    /// 仅给分享面板顶部标题栏提供 256px 缩略图，避免将高分辨率 @3x 表格位图在 LPLinkMetadata 中重复序列化导致微信扩展内存超限中断。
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
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
