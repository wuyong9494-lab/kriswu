import CoreGraphics
import UIKit
import XCTest

/// Verifies on a real iOS Simulator that PassPlan's system share sheet stays open
/// (does not immediately dismiss itself) from both the main sequential send button
/// and the overview preview sheet, and cleanly resets without falsely marking sent
/// when dismissed by the user.
final class PassPlanShareUITests: XCTestCase {
    private let shareActionCellLabels = [
        "Copy", "拷贝",
        "Save Image", "存储图像",
        "Save to Files", "存储到“文件”",
        "Edit Actions…", "编辑操作…",
    ]

    private let strictShareButtonLabels = [
        "Save Image", "存储图像",
        "Save to Files", "存储到“文件”",
        "Edit Actions…", "编辑操作…",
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

    private func shareSheetIndicator(in app: XCUIApplication) -> String? {
        if app.otherElements["ActivityListView"].exists { return "ActivityListView" }
        if app.otherElements["ActivityContentView"].exists { return "ActivityContentView" }
        let shareCell = app.cells.matching(identifier: "shareCell").firstMatch
        if shareCell.exists { return "shareCell(\(shareCell.label))" }
        let actionCell = app.cells.matching(NSPredicate(format: "label IN %@", shareActionCellLabels)).firstMatch
        if actionCell.exists { return "actionCell(\(actionCell.label))" }
        let actionBtn = app.buttons.matching(NSPredicate(format: "label IN %@", strictShareButtonLabels)).firstMatch
        if actionBtn.exists && actionBtn.isHittable { return "actionButton(\(actionBtn.label))" }
        let close = shareSheetCloseButton(in: app)
        if close.exists && close.isHittable { return "closeButton(\(close.label))" }
        return nil
    }

    private func isShareSheetVisible(in app: XCUIApplication) -> Bool {
        shareSheetIndicator(in: app) != nil
    }

    private func assertShareSheetAbsent(in app: XCUIApplication, name: String, message: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        if let indicator = shareSheetIndicator(in: app) {
            attachScreenshot(app, name: name)
            attachHierarchy(app, name: "\(name)-tree")
            XCTFail("\(message)（命中：\(indicator)）", file: file, line: line)
        }
    }

    private func waitForCondition(timeout: TimeInterval, pollSeconds: TimeInterval = 0.2,
                                  condition: () -> Bool) -> Bool {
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
            if waitForCondition(timeout: 3, condition: { !isShareSheetVisible(in: app) }) {
                return
            }
        }
        // Fallback: drag sheet down toward the bottom edge.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94))
        top.press(forDuration: 0.05, thenDragTo: bottom)
        if waitForCondition(timeout: 3, condition: { !isShareSheetVisible(in: app) }) {
            return
        }
        // Final fallback: tap dimmed backdrop near the top edge.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        _ = waitForCondition(timeout: 3, condition: { !isShareSheetVisible(in: app) })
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
            waitForCondition(timeout: 15, condition: { sendBtn.exists && sendBtn.isEnabled }),
            "主发送按钮在 15 秒内未变为可点击状态（图片可能未渲染完成）"
        )
        let initialLabel = sendBtn.label
        XCTAssertFalse(initialLabel.isEmpty, "主发送按钮标题不应为空")
        assertShareSheetAbsent(in: app, name: "passplan-unexpected-before-main", message: "点击发送前不应误检测到系统分享面板")

        // 1) Main sequential send button
        tapElement(sendBtn)
        let openedMain = waitForCondition(timeout: 8, condition: { isShareSheetVisible(in: app) })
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
            waitForCondition(timeout: 6, condition: { !isShareSheetVisible(in: app) }),
            "关闭系统分享面板后未能返回计划页"
        )
        XCTAssertTrue(
            waitForCondition(timeout: 8, condition: { sendBtn.exists && sendBtn.isEnabled }),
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
            waitForCondition(timeout: 10, condition: { previewShareBtn.exists && previewShareBtn.isEnabled }),
            "预览页「打开分享面板」按钮未变为可点击状态"
        )
        assertShareSheetAbsent(in: app, name: "passplan-unexpected-before-preview", message: "预览页点击分享前不应误检测到系统分享面板")

        tapElement(previewShareBtn)
        let openedPreview = waitForCondition(timeout: 8, condition: { isShareSheetVisible(in: app) })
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
            waitForCondition(timeout: 6, condition: { !isShareSheetVisible(in: app) }),
            "关闭预览页系统分享面板后未能返回预览 sheet"
        )
        XCTAssertTrue(
            waitForCondition(timeout: 8, condition: { previewShareBtn.exists && previewShareBtn.isEnabled }),
            "关闭预览页系统分享面板后「打开分享面板」按钮未恢复可点击"
        )
    }
}
