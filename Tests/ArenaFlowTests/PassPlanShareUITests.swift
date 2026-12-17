import CoreGraphics
import UIKit
import XCTest

/// Verifies on a real iOS Simulator that PassPlan's system share sheet stays open
/// (does not immediately dismiss itself) from both the main sequential send button
/// and the overview preview sheet, and cleanly resets without falsely marking sent
/// when dismissed by the user.
final class PassPlanShareUITests: XCTestCase {
    private let shareActionLabels = [
        "Copy", "拷贝",
        "Save Image", "存储图像",
        "Save to Files", "存储到“文件”",
        "Edit Actions…", "编辑操作…",
        "More", "更多",
    ]

    private func ensurePortrait(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        if app.frame.width > app.frame.height {
            XCUIDevice.shared.orientation = .portrait
        }
        let portrait = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.height > app.frame.width },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed, file: file, line: line)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func attachHierarchy(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func shareSheetCloseButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(
                format: "label IN %@ AND identifier != %@",
                ["Close", "关闭"],
                "passplan.preview.close"
            )
        ).firstMatch
    }

    private func isShareSheetVisible(in app: XCUIApplication) -> Bool {
        if app.otherElements["ActivityListView"].exists { return true }
        if app.otherElements["ActivityContentView"].exists { return true }
        if app.cells.matching(identifier: "shareCell").firstMatch.exists { return true }
        let actionPredicate = NSPredicate(format: "label IN %@", shareActionLabels)
        if app.cells.matching(actionPredicate).firstMatch.exists { return true }
        if app.buttons.matching(actionPredicate).firstMatch.exists { return true }
        let close = shareSheetCloseButton(in: app)
        if close.exists && close.isHittable { return true }
        return false
    }

    private func waitForCondition(timeout: TimeInterval, pollSeconds: TimeInterval = 0.2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(pollSeconds))
        }
        return condition()
    }

    private func tapElement(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func dismissShareSheet(in app: XCUIApplication) {
        let close = shareSheetCloseButton(in: app)
        if close.exists {
            tapElement(close)
            if waitForCondition(timeout: 3) { !isShareSheetVisible(in: app) } {
                return
            }
        }
        // Fallback: drag sheet down toward the bottom edge.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94))
        top.press(forDuration: 0.05, thenDragTo: bottom)
        if waitForCondition(timeout: 3) { !isShareSheetVisible(in: app) } {
            return
        }
        // Final fallback: tap dimmed backdrop near the top edge.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        _ = waitForCondition(timeout: 3) { !isShareSheetVisible(in: app) }
    }

    func testShareSheetStaysOpenFromSequentialSendAndPreview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "passPlan"]
        app.launch()
        ensurePortrait(app)
        defer { app.terminate() }

        let sendBtn = app.buttons["passplan.sequential.send"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 15), "值班计划页缺少主发送按钮 passplan.sequential.send")
        XCTAssertTrue(
            waitForCondition(timeout: 15) { sendBtn.exists && sendBtn.isEnabled },
            "主发送按钮在 15 秒内未变为可点击状态（图片可能未渲染完成）"
        )
        let initialLabel = sendBtn.label
        XCTAssertFalse(initialLabel.isEmpty, "主发送按钮标题不应为空")
        XCTAssertFalse(isShareSheetVisible(in: app), "点击发送前不应误检测到系统分享面板")

        // 1) Main sequential send button
        tapElement(sendBtn)
        let openedMain = waitForCondition(timeout: 8) { isShareSheetVisible(in: app) }
        attachScreenshot(app, name: "passplan-share-opened")
        if !openedMain {
            attachHierarchy(app, name: "passplan-share-open-failed-tree")
        }
        XCTAssertTrue(openedMain, "点击主发送按钮后系统分享面板未弹出")

        // Verify the share sheet does not dismiss itself over 3 full seconds (Build 768 killed it at ~220ms).
        RunLoop.current.run(until: Date().addingTimeInterval(3.0))
        let stillOpenMain = isShareSheetVisible(in: app)
        attachScreenshot(app, name: "passplan-share-after-3s")
        if !stillOpenMain {
            attachHierarchy(app, name: "passplan-share-dismissed-early-tree")
        }
        XCTAssertTrue(stillOpenMain, "系统分享面板弹出后 3 秒内自行消失（Build 768 自杀回归）")

        // Dismiss cleanly and verify the button recovers without falsely marking the operator sent.
        dismissShareSheet(in: app)
        XCTAssertTrue(
            waitForCondition(timeout: 6) { !isShareSheetVisible(in: app) },
            "关闭系统分享面板后未能返回计划页"
        )
        XCTAssertTrue(
            waitForCondition(timeout: 8) { sendBtn.exists && sendBtn.isEnabled },
            "关闭系统分享面板后主发送按钮未恢复可点击"
        )
        XCTAssertEqual(sendBtn.label, initialLabel, "手动关闭分享面板后不应误标第一家为已发或推进到下一家")
        XCTAssertFalse(sendBtn.label.contains("已发"), "手动关闭分享面板后主按钮不应包含「已发」")

        // 2) Overview preview sheet share button
        let previewOpenBtn = app.buttons["passplan.preview.open"]
        XCTAssertTrue(previewOpenBtn.waitForExistence(timeout: 8), "缺少「总览预览」按钮 passplan.preview.open")
        tapElement(previewOpenBtn)
        XCTAssertTrue(app.navigationBars["发送前预览"].waitForExistence(timeout: 8), "点击「总览预览」后未打开预览 sheet")

        let previewShareBtn = app.buttons.matching(identifier: "passplan.preview.share").firstMatch
        if !previewShareBtn.waitForExistence(timeout: 5) || !previewShareBtn.isHittable {
            let list = app.tables.firstMatch.exists ? app.tables.firstMatch : app.collectionViews.firstMatch
            for _ in 0..<4 {
                if previewShareBtn.exists && previewShareBtn.isHittable { break }
                if list.exists {
                    list.swipeUp()
                    usleep(250_000)
                }
            }
        }
        XCTAssertTrue(previewShareBtn.waitForExistence(timeout: 8), "预览页缺少「打开分享面板」按钮 passplan.preview.share")
        XCTAssertTrue(
            waitForCondition(timeout: 10) { previewShareBtn.exists && previewShareBtn.isEnabled },
            "预览页「打开分享面板」按钮未变为可点击状态"
        )
        XCTAssertFalse(isShareSheetVisible(in: app), "预览页点击分享前不应误检测到系统分享面板")

        tapElement(previewShareBtn)
        let openedPreview = waitForCondition(timeout: 8) { isShareSheetVisible(in: app) }
        attachScreenshot(app, name: "passplan-preview-share-opened")
        if !openedPreview {
            attachHierarchy(app, name: "passplan-preview-share-open-failed-tree")
        }
        XCTAssertTrue(openedPreview, "预览页点击「打开分享面板」后系统分享面板未弹出")

        RunLoop.current.run(until: Date().addingTimeInterval(3.0))
        let stillOpenPreview = isShareSheetVisible(in: app)
        attachScreenshot(app, name: "passplan-preview-share-after-3s")
        if !stillOpenPreview {
            attachHierarchy(app, name: "passplan-preview-share-dismissed-early-tree")
        }
        XCTAssertTrue(stillOpenPreview, "预览页系统分享面板弹出后 3 秒内自行消失")

        dismissShareSheet(in: app)
        XCTAssertTrue(
            waitForCondition(timeout: 6) { !isShareSheetVisible(in: app) },
            "关闭预览页系统分享面板后未能返回预览 sheet"
        )
        XCTAssertTrue(
            waitForCondition(timeout: 8) { previewShareBtn.exists && previewShareBtn.isEnabled },
            "关闭预览页系统分享面板后「打开分享面板」按钮未恢复可点击"
        )
    }
}
