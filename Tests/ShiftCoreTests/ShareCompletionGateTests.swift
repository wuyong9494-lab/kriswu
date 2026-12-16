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
}
