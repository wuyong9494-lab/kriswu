import Foundation
import XCTest
@testable import ShiftCore

final class ShareCompletionGateTests: XCTestCase {
    func testCompletedLocalActionDoesNotMarkSentOrAdvanceTheQueue() {
        var gate = ShareCompletionGate()
        var sent: Set<String> = []
        var nextOperatorOpened = false
        if gate.finish(activity: .local, completed: true, hasError: false) == true {
            sent.insert("示例运营商")
            nextOperatorOpened = true
        }
        XCTAssertTrue(sent.isEmpty)
        XCTAssertFalse(nextOperatorOpened)
    }

    func testCompletedUnknownThirdPartyShareRemainsCompatible() {
        var gate = ShareCompletionGate()
        XCTAssertEqual(gate.finish(activity: .externalOrUnknown, completed: true, hasError: false), true)
    }

    func testErrorAndCancellationCannotMarkSent() {
        var error = ShareCompletionGate()
        XCTAssertEqual(error.finish(activity: .externalOrUnknown, completed: true, hasError: true), false)
        var cancellation = ShareCompletionGate()
        XCTAssertEqual(cancellation.finish(activity: .externalOrUnknown, completed: false, hasError: false), false)
        var noActivity = ShareCompletionGate()
        XCTAssertEqual(noActivity.finish(activity: .none, completed: true, hasError: false), false)
    }

    func testPresentationFailureThenLateSuccessOnlyCompletesOnce() {
        var gate = ShareCompletionGate()
        XCTAssertEqual(gate.finish(activity: .none, completed: false, hasError: false), false)
        XCTAssertNil(gate.finish(activity: .externalOrUnknown, completed: true, hasError: false))
    }

    func testRepeatedSuccessCannotAdvanceTwoOperators() {
        var gate = ShareCompletionGate()
        var completedCount = 0
        for _ in 0..<2 {
            if gate.finish(activity: .externalOrUnknown, completed: true, hasError: false) == true {
                completedCount += 1
            }
        }
        XCTAssertEqual(completedCount, 1)
    }

    func testNewPresentationHasAnIndependentCompletionGate() {
        var cancelled = ShareCompletionGate()
        XCTAssertEqual(cancelled.finish(activity: .externalOrUnknown, completed: false, hasError: false), false)
        var retry = ShareCompletionGate()
        XCTAssertEqual(retry.finish(activity: .externalOrUnknown, completed: true, hasError: false), true)
    }

    func testWeChatExternalAppSwitchMarksDispatchedEvenWhenExtensionReportsNotCompleted() {
        var gate = ShareCompletionGate()
        // 微信等三方扩展跳进主客户端时，系统常在切换瞬间返回 completed=false 或取消错误
        XCTAssertEqual(
            gate.resolve(activity: .externalOrUnknown, completed: false, hasError: true, handedOffToExternalApp: true),
            .dispatched
        )
        // 同一次分享面板绝不重复触发推进下一家
        XCTAssertNil(
            gate.resolve(activity: .externalOrUnknown, completed: true, hasError: false, handedOffToExternalApp: true)
        )
    }

    func testInSheetExternalFailureReturnsUnconfirmedWhileLocalOrNoneStaysCancelled() {
        var inSheet = ShareCompletionGate()
        XCTAssertEqual(
            inSheet.resolve(activity: .externalOrUnknown, completed: false, hasError: false, handedOffToExternalApp: false),
            .unconfirmedExternal
        )

        var localCopy = ShareCompletionGate()
        XCTAssertEqual(
            localCopy.resolve(activity: .local, completed: true, hasError: false, handedOffToExternalApp: true),
            .cancelled
        )

        var dismissed = ShareCompletionGate()
        XCTAssertEqual(
            dismissed.resolve(activity: .none, completed: false, hasError: false, handedOffToExternalApp: false),
            .cancelled
        )
    }

    func testWeChatInlineExtensionFlowWithoutErrorAdvancesWhileErrorRemainsUnconfirmed() {
        // 微信 8.x 在分享弹窗内完成发送后常返回 completed=false, error=nil 且不离开前台；
        // 只要用户确实与微信扩展交互并无错收起，应直接判定为已交接并推进到下一家。
        var inlineSent = ShareCompletionGate()
        XCTAssertEqual(
            inlineSent.resolve(
                activity: .externalOrUnknown,
                completed: false,
                hasError: false,
                handedOffToExternalApp: false,
                completedInlineExternalFlow: true
            ),
            .dispatched
        )

        // 若微信扩展明确报取消/错误（hasError == true）且未切走，则仍退回需确认状态，不误标已发。
        var inlineErrored = ShareCompletionGate()
        XCTAssertEqual(
            inlineErrored.resolve(
                activity: .externalOrUnknown,
                completed: false,
                hasError: true,
                handedOffToExternalApp: false,
                completedInlineExternalFlow: true
            ),
            .unconfirmedExternal
        )

        // 本机复制/存图无论如何都不推进队列。
        var localOnly = ShareCompletionGate()
        XCTAssertEqual(
            localOnly.resolve(
                activity: .local,
                completed: false,
                hasError: false,
                handedOffToExternalApp: false,
                completedInlineExternalFlow: true
            ),
            .cancelled
        )
    }

    func testBackgroundImmediateDismissIgnoresLateCompletionCallback() {
        // 跳微信切后台时立即无动画关闭当前站面板并结算 .dispatched；
        // 随后系统/扩展迟到的 completionWithItemsHandler（无论 completed=false/error 或 completed=true）必须返回 nil，绝不重弹或跳两家。
        var gate = ShareCompletionGate()
        XCTAssertEqual(
            gate.resolve(
                activity: .externalOrUnknown,
                completed: false,
                hasError: false,
                handedOffToExternalApp: true
            ),
            .dispatched
        )
        XCTAssertNil(
            gate.resolve(
                activity: .externalOrUnknown,
                completed: false,
                hasError: true,
                handedOffToExternalApp: false
            )
        )
        XCTAssertNil(
            gate.resolve(
                activity: .none,
                completed: false,
                hasError: false,
                handedOffToExternalApp: false
            )
        )
    }

    func testActivityIdentifierClassificationPreflightSafety() {
        // 微信、企业微信、QQ、钉钉、飞书等三方扩展均应识别为外部渠道
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.tencent.xin.sharetimeline"), .externalOrUnknown)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.tencent.ww.ShareExtension"), .externalOrUnknown)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.tencent.mqq.ShareExtension"), .externalOrUnknown)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.laiwang.DingTalk.ShareExtension"), .externalOrUnknown)

        // 本机操作与 iOS 内部预热/存文件/备忘录/SharePlay/隔空投送必须归为 .local，绝不能误判为已选微信
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.CopyToPasteboard"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.SaveToCameraRoll"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.AirDrop"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.SharePlay"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.DocumentManagerUICore.SaveToFiles"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.mobilenotes.SharingExtension"), .local)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.shortcuts.Run-Workflow"), .local)

        // 邮件与信息保持外部兼容（chatOnly 已排除），空值归 .none
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.Mail"), .externalOrUnknown)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: "com.apple.UIKit.activity.Message"), .externalOrUnknown)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: nil), .none)
        XCTAssertEqual(ShareCompletionGate.classify(activityIdentifier: ""), .none)
    }

    func testBackgroundHandoffDetectionResistsApplePreflightAndBlocksLocalModalExtensions() {
        // Apple 预热 Copy / SaveToCameraRoll 不是本机扩展子弹窗
        XCTAssertFalse(ShareCompletionGate.isLocalModalExtension(activityIdentifier: "com.apple.UIKit.activity.CopyToPasteboard"))
        XCTAssertFalse(ShareCompletionGate.isLocalModalExtension(activityIdentifier: "com.apple.UIKit.activity.SaveToCameraRoll"))
        XCTAssertTrue(ShareCompletionGate.isLocalModalExtension(activityIdentifier: "com.apple.DocumentManagerUICore.SaveToFiles"))
        XCTAssertTrue(ShareCompletionGate.isLocalModalExtension(activityIdentifier: "com.apple.mobilenotes.SharingExtension"))

        // 1) 即使发生过 Apple 预热，只要微信被点选或被系统回调确认，进后台一律认定为外部交接
        XCTAssertTrue(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: true,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: false,
            hasPresentedExtensionModal: false
        ))
        XCTAssertTrue(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: true,
            hasExplicitLocalModal: true,
            hasPresentedExtensionModal: false
        ))
        // 2) 微信扩展子弹窗已挂在分享面板上，未触发本机文件/备忘录弹窗 -> 认定为外部交接
        XCTAssertTrue(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: false,
            hasPresentedExtensionModal: true
        ))
        // 3) 仅打开「存到文件」弹窗时切回桌面 -> 绝不误标微信已发
        XCTAssertFalse(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: true,
            hasPresentedExtensionModal: true
        ))
        // 4) 仅打开分享面板未点任何渠道就直接锁屏/回桌面 -> 绝不误标微信已发
        XCTAssertFalse(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: false,
            hasPresentedExtensionModal: false
        ))
        // 5) 微信跳主客户端前系统已先行收起分享面板（didSheetAlreadyDismiss == true）-> 认定外部交接；
        //    但若此前点选的是本机「存到文件/备忘录」扩展 -> 绝不误判为微信已发。
        XCTAssertTrue(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: false,
            hasPresentedExtensionModal: false,
            didSheetAlreadyDismiss: true
        ))
        XCTAssertFalse(ShareCompletionGate.shouldTreatBackgroundAsExternalHandoff(
            hasExternalSelection: false,
            externalConfirmedByCompletion: false,
            hasExplicitLocalModal: true,
            hasPresentedExtensionModal: false,
            didSheetAlreadyDismiss: true
        ))
    }

    func testConsecutiveFourOperatorWeChatCycleAdvancesExactlyOncePerOperator() {
        let operators = ["航天驭星", "中科星图", "寰宇卫星", "天链测控"]
        var dispatched: [String] = []
        for (index, name) in operators.enumerated() {
            var gate = ShareCompletionGate()
            // 模拟连发中每家的典型微信回调：有的跳微信主客户端（completed=false + handedOff=true），有的内嵌完成（completed=true）
            let isBackgroundSwitch = (index % 2 == 0)
            let first = gate.resolve(
                activity: .externalOrUnknown,
                completed: !isBackgroundSwitch,
                hasError: false,
                handedOffToExternalApp: isBackgroundSwitch
            )
            XCTAssertEqual(first, .dispatched, "Operator \(name) must resolve cleanly as dispatched")
            if first == .dispatched {
                dispatched.append(name)
            }
            // 同一家若随后再收到迟到的系统回调，必须返回 nil，绝不连跳两家
            XCTAssertNil(gate.resolve(activity: .externalOrUnknown, completed: true, hasError: false, handedOffToExternalApp: true))
        }
        XCTAssertEqual(dispatched, operators)
    }

    func testWeChatCompletedTrueBeforeAppSwitchWaitsForForegroundReturnThenAutoAdvances() {
        // 真实微信 8.x 关键时序：
        // t=0ms 用户点微信 -> itemForActivityType("com.tencent.xin.sharetimeline")
        // t=80ms 微信扩展先触发 completionWithItemsHandler(completed: true, error: nil)，此时 appState 仍为 .active！
        // t=200ms iOS 切往微信主客户端（willResignActive -> didEnterBackground），用户在微信里选群发图停留 15 秒
        // t=15200ms 用户点左上角返回本 App（didBecomeActive）-> 必须立刻结算 .dispatched 并自动弹出第 2 家！
        var session = ShareSessionCoordinator()
        XCTAssertEqual(
            session.recordActivitySelected(activityIdentifier: "com.tencent.xin.sharetimeline", appState: .active),
            .none
        )
        XCTAssertEqual(
            session.handleCompletion(activity: .externalOrUnknown, completed: true, hasError: false, appState: .active),
            .armInlineSettleTimer,
            "completed=true 在仍为 .active 时绝不能提前结算，必须先等短暂离屏窗口避免在跳微信前作废自动连发"
        )
        XCTAssertFalse(session.isFinished)

        // 120ms 后 App 切入微信，必须取消内嵌定时器并无限期挂起等待回到前台
        XCTAssertEqual(
            session.handleWillResignActive(hasPresentedExtensionModal: false, didSheetAlreadyDismiss: true),
            .cancelInlineSettleTimerAndAwaitForeground
        )
        XCTAssertEqual(
            session.handleDidEnterBackground(hasPresentedExtensionModal: false, didSheetAlreadyDismiss: true),
            .cancelInlineSettleTimerAndAwaitForeground
        )
        XCTAssertFalse(session.isFinished)
        XCTAssertTrue(session.shouldSettleOnForegroundReturn)

        // 15 秒后用户从微信切回本 App
        XCTAssertEqual(
            session.handleDidBecomeActive(),
            .settleOnForegroundReturn(needsDelayForLateCompletion: false)
        )
        XCTAssertEqual(session.finalizeForegroundHandoff(), .commit(.dispatched))
        XCTAssertTrue(session.isFinished)

        // 自动连发状态机推进到第 2 家
        let sourceID = UUID()
        let allNames = ["航天驭星", "中科星图", "寰宇卫星", "天链测控"]
        var auto = PassPlanAutoAdvanceState()
        auto.arm(.init(targetOperator: "中科星图", useText: false, sourceID: sourceID, revision: 1, allNames: allNames))
        let decision = auto.evaluate(
            appState: .active,
            isViewVisible: true,
            autoAdvanceEnabled: true,
            hasActiveShareSession: false,
            isShareSheetBusy: false,
            isReading: false,
            hasBlockingModal: false,
            currentSourceID: sourceID,
            currentRevision: 1,
            isTargetDispatched: false,
            imageReady: true,
            isRenderingImages: false
        )
        XCTAssertEqual(decision, .present(targetOperator: "中科星图", step: 2, total: 4, useText: false))
        XCTAssertNil(auto.pending)
    }

    func testSlowWeChatLaunchAfterInlineSettleNeverTimesOutInBackgroundAndResumesOnForegroundReturn() {
        // 极端慢冷启：微信在 inlineSettle 完成后才跳走进入后台并停留 30 秒，
        // PassPlanAutoAdvanceState 在后台/.inactive 期间必须返回 .waitForForeground 且保留 pending，绝不能作废！
        let sourceID = UUID()
        let allNames = ["航天驭星", "中科星图", "寰宇卫星"]
        var auto = PassPlanAutoAdvanceState()
        auto.arm(.init(targetOperator: "中科星图", useText: false, sourceID: sourceID, revision: 3, allNames: allNames))

        // 多次在后台/过渡态/旧面板忙碌态评估均不得清除 pending
        for (state, activeShare, busy) in [
            (ShareSessionCoordinator.AppState.inactive, false, false),
            (.background, false, false),
            (.active, true, false),
            (.active, false, true),
        ] {
            let decision = auto.evaluate(
                appState: state,
                isViewVisible: true,
                autoAdvanceEnabled: true,
                hasActiveShareSession: activeShare,
                isShareSheetBusy: busy,
                isReading: false,
                hasBlockingModal: false,
                currentSourceID: sourceID,
                currentRevision: 3,
                isTargetDispatched: false,
                imageReady: true,
                isRenderingImages: false
            )
            XCTAssertEqual(decision, .waitForForeground)
            XCTAssertEqual(auto.pending?.targetOperator, "中科星图", "后台或转场期间绝不能清除待发下一家")
        }

        // 图片尚在后台渲染中也保留挂载，待渲染完成即刻弹出
        XCTAssertEqual(
            auto.evaluate(
                appState: .active,
                isViewVisible: true,
                autoAdvanceEnabled: true,
                hasActiveShareSession: false,
                isShareSheetBusy: false,
                isReading: false,
                hasBlockingModal: false,
                currentSourceID: sourceID,
                currentRevision: 3,
                isTargetDispatched: false,
                imageReady: false,
                isRenderingImages: true
            ),
            .waitForForeground
        )
        XCTAssertNotNil(auto.pending)

        // 30 秒后切回前台且图片就绪 -> 立刻弹出第 2 家
        XCTAssertEqual(
            auto.evaluate(
                appState: .active,
                isViewVisible: true,
                autoAdvanceEnabled: true,
                hasActiveShareSession: false,
                isShareSheetBusy: false,
                isReading: false,
                hasBlockingModal: false,
                currentSourceID: sourceID,
                currentRevision: 3,
                isTargetDispatched: false,
                imageReady: true,
                isRenderingImages: false
            ),
            .present(targetOperator: "中科星图", step: 2, total: 3, useText: false)
        )
    }

    func testOutOfOrderBackgroundItemSelectionAndFullFourOperatorMixedWeChatChain() {
        let sourceID = UUID()
        let allNames = ["航天驭星", "中科星图", "寰宇卫星", "天链测控"]
        var dispatched: [String] = []
        var auto = PassPlanAutoAdvanceState()
        var currentTarget: String? = allNames[0]

        for round in 0..<allNames.count {
            let op = currentTarget!
            var session = ShareSessionCoordinator()
            let outcome: ShareCompletionGate.Outcome
            switch round {
            case 0:
                // 第 1 家：completed=true 抢在切后台之前到达
                _ = session.recordActivitySelected(activityIdentifier: "com.tencent.xin.sharetimeline", appState: .active)
                XCTAssertEqual(session.handleCompletion(activity: .externalOrUnknown, completed: true, hasError: false, appState: .active), .armInlineSettleTimer)
                XCTAssertEqual(session.handleDidEnterBackground(hasPresentedExtensionModal: false, didSheetAlreadyDismiss: true), .cancelInlineSettleTimerAndAwaitForeground)
                XCTAssertEqual(session.handleDidBecomeActive(), .settleOnForegroundReturn(needsDelayForLateCompletion: false))
                guard case .commit(let o) = session.finalizeForegroundHandoff() else { return XCTFail("Expected commit") }
                outcome = o
            case 1:
                // 第 2 家：itemForActivityType 在后台线程晚于 willResignActive 到达
                XCTAssertEqual(session.handleWillResignActive(hasPresentedExtensionModal: false, didSheetAlreadyDismiss: false), .none)
                XCTAssertEqual(session.recordActivitySelected(activityIdentifier: "com.tencent.xin.sharetimeline", appState: .background), .cancelInlineSettleTimerAndAwaitForeground)
                XCTAssertEqual(session.handleDidBecomeActive(), .settleOnForegroundReturn(needsDelayForLateCompletion: true))
                guard case .commit(let o) = session.finalizeForegroundHandoff() else { return XCTFail("Expected commit") }
                outcome = o
            case 2:
                // 第 3 家：微信内嵌直接发完，全程留在本 App 前台
                _ = session.recordActivitySelected(activityIdentifier: "com.tencent.xin.sharetimeline", appState: .active)
                XCTAssertEqual(session.handleCompletion(activity: .externalOrUnknown, completed: false, hasError: false, appState: .active), .armInlineSettleTimer)
                guard case .commit(let o) = session.handleInlineSettleElapsed(appState: .active) else { return XCTFail("Expected commit") }
                outcome = o
            default:
                // 第 4 家：先退后台再收到后台回调，最后回到前台收口
                _ = session.recordActivitySelected(activityIdentifier: "com.tencent.xin.sharetimeline", appState: .active)
                XCTAssertEqual(session.handleDidEnterBackground(hasPresentedExtensionModal: true, didSheetAlreadyDismiss: false), .cancelInlineSettleTimerAndAwaitForeground)
                XCTAssertEqual(session.handleCompletion(activity: .none, completed: false, hasError: true, appState: .background), .armInactiveReturnSafety)
                XCTAssertEqual(session.handleDidBecomeActive(), .settleOnForegroundReturn(needsDelayForLateCompletion: false))
                guard case .commit(let o) = session.finalizeForegroundHandoff() else { return XCTFail("Expected commit") }
                outcome = o
            }

            XCTAssertEqual(outcome, .dispatched)
            dispatched.append(op)
            if let next = allNames.first(where: { !dispatched.contains($0) }) {
                auto.arm(.init(targetOperator: next, useText: false, sourceID: sourceID, revision: 1, allNames: allNames))
                let decision = auto.evaluate(
                    appState: .active,
                    isViewVisible: true,
                    autoAdvanceEnabled: true,
                    hasActiveShareSession: false,
                    isShareSheetBusy: false,
                    isReading: false,
                    hasBlockingModal: false,
                    currentSourceID: sourceID,
                    currentRevision: 1,
                    isTargetDispatched: false,
                    imageReady: true,
                    isRenderingImages: false
                )
                guard case .present(let presentedOp, let step, let total, _) = decision else {
                    return XCTFail("Expected auto-advance to \(next)")
                }
                XCTAssertEqual(presentedOp, next)
                XCTAssertEqual(step, round + 2)
                XCTAssertEqual(total, 4)
                currentTarget = presentedOp
            } else {
                currentTarget = nil
            }
        }
        XCTAssertEqual(dispatched, allNames)
    }

    func testCancelAndLocalActionImmediatelyCancelWithoutAutoAdvance() {
        var cancelSession = ShareSessionCoordinator()
        XCTAssertEqual(
            cancelSession.handleCompletion(activity: .none, completed: false, hasError: false, appState: .active),
            .commit(.cancelled)
        )

        var localCopySession = ShareSessionCoordinator()
        XCTAssertEqual(
            localCopySession.recordActivitySelected(activityIdentifier: "com.apple.UIKit.activity.CopyToPasteboard", appState: .active),
            .none
        )
        XCTAssertEqual(
            localCopySession.handleCompletion(activity: .local, completed: true, hasError: false, appState: .active),
            .commit(.cancelled)
        )

        let sourceID = UUID()
        var auto = PassPlanAutoAdvanceState()
        auto.arm(.init(targetOperator: "中科星图", useText: false, sourceID: sourceID, revision: 1, allNames: ["航天驭星", "中科星图"]))
        // 切换成手动模式或弹出编辑页时立即取消自动连发
        XCTAssertEqual(
            auto.evaluate(
                appState: .active,
                isViewVisible: true,
                autoAdvanceEnabled: false,
                hasActiveShareSession: false,
                isShareSheetBusy: false,
                isReading: false,
                hasBlockingModal: false,
                currentSourceID: sourceID,
                currentRevision: 1,
                isTargetDispatched: false,
                imageReady: true,
                isRenderingImages: false
            ),
            .cancel
        )
        XCTAssertNil(auto.pending)
    }
}
