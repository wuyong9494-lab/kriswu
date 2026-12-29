#if HOURS_HARNESS
import XCTest

final class HoursActionTests: XCTestCase {
    private let nonce = "com.example.hours.preview." + UUID().uuidString

    @MainActor private func launch(_ options: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + options
        app.launchEnvironment["HOURS_SHARE_CHECK"] = nonce
        app.launch()
        let row = app.buttons["hours.task." + String(repeating:"0",count:32)].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        if options.contains("--overview") { shot(app, "10-tasks") }
        row.tap()
        XCTAssertTrue(app.buttons["hours.table"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = name
        proof.lifetime = .keepAlways
        add(proof)
    }

    // Verify the actual UIKit controller, onscreen geometry and activity
    // item in the host process. Avoid cross-process, recursive accessibility
    // queries after a system extension has replaced the SwiftUI hierarchy.
    @MainActor private func present(_ action: XCUIElement, name: String, type: String = "text") {
        let presented = XCTestExpectation(description: "Visible system activity and matching \(type) payload")
        let token = Unmanaged.passRetained(presented)
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let signal = CFNotificationName(rawValue: "\(nonce).\(type)" as CFString)
        CFNotificationCenterAddObserver(center, token.toOpaque(), { _, observer, _, _, _ in
            guard let observer else { return }
            Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill()
        }, signal.rawValue, nil, .deliverImmediately)
        defer {
            CFNotificationCenterRemoveObserver(center, token.toOpaque(), signal, nil)
            token.release()
        }
        action.tap()
        let outcome = XCTWaiter.wait(for: [presented], timeout: 16)
        // A screen capture is independent of the system extension's AX tree.
        let proof = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        proof.name = name
        proof.lifetime = .keepAlways
        add(proof)
        XCTAssertEqual(outcome, .completed, "Share controller never appeared with the expected content")
    }

    @MainActor func testNormalButtonsAndDirectShare() {
        let app = launch(["--dark"])
        let export = app.buttons["hours.export"]
        let share = app.buttons["hours.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 4))
        shot(app, "01-regular-dark")
        XCTAssertTrue(export.label.contains("导出 Excel"))
        XCTAssertTrue(share.label.contains("分享群链接"))
        XCTAssertTrue(export.isHittable && share.isHittable)
        print("Hours frames",export.frame,share.frame)
        for button in [export,share] {
            XCTAssertGreaterThanOrEqual(button.frame.height, 43)
            XCTAssertLessThanOrEqual(button.frame.height, 55)
            XCTAssertGreaterThan(button.frame.width, 94)
        }
        XCTAssertEqual(export.frame.midY,share.frame.midY,accuracy:2)
        XCTAssertLessThan(export.frame.maxX,share.frame.minX)
        present(share, name: "02-direct-share")
    }

    @MainActor func testNarrowLargeText() {
        let app = launch(["--narrow","--large","--light"])
        let share = app.buttons["hours.share"]
        let export = app.buttons["hours.export"]
        for _ in 0..<4 where !share.isHittable { app.swipeUp(velocity: .slow) }
        shot(app, "03-narrow-large-text")
        print("Hours large frames",export.frame,share.frame)
        XCTAssertTrue(share.isHittable)
        XCTAssertTrue(export.label.contains("导出 Excel"))
        XCTAssertTrue(share.label.contains("分享群链接"))
        XCTAssertLessThan(export.frame.maxY,share.frame.minY)
        XCTAssertGreaterThan(share.frame.width,190)
        XCTAssertLessThan(share.frame.height,100)
    }

    @MainActor func testMenuSharesAndCopiesIndependently() {
        let app = launch()
        let menu = app.buttons["管理工时任务"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 4))
        menu.tap()
        let copy = app.buttons["复制群链接"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label == %@ AND identifier != %@", "分享群链接","hours.share")).firstMatch.exists)
        shot(app, "04-actions-menu")
        copy.tap()
        XCTAssertTrue(app.staticTexts["已核对复制"].waitForExistence(timeout: 4))
        menu.tap()
        let action = app.buttons.matching(NSPredicate(format:"label == %@ AND identifier != %@", "分享群链接","hours.share")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 4))
        present(action, name: "05-menu-share")
    }

    @MainActor func testInvitationSample() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "--sample"]
        app.launch()
        let card = app.descendants(matching: .any)["local.poster"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let image = XCTAttachment(screenshot: card.screenshot())
        image.name = "08-qr-card"
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor func testInvitationAction() {
        let app = launch()
        app.buttons["管理工时任务"].firstMatch.tap()
        let invite = app.buttons["分享邀请卡"]
        XCTAssertTrue(invite.waitForExistence(timeout: 4))
        present(invite, name: "09-qr-sheet", type: "card")
    }

    @MainActor private func expose(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 {
            if element.exists && element.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor func testLightSummaryAndWorkbook() {
        let app = launch(["--light","--overview"])
        XCTAssertTrue(app.buttons["hours.remind"].waitForExistence(timeout: 5))
        shot(app, "11-light-desk")
        app.buttons["hours.info"].tap()
        XCTAssertTrue(app.navigationBars["汇总与原表"].waitForExistence(timeout: 5))
        shot(app, "12-summary")
        app.buttons["完成"].firstMatch.tap()
        let table = app.buttons["hours.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        table.tap()
        XCTAssertTrue(app.navigationBars["填报表"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["原表预览"].exists)
        shot(app, "13-workbook")
    }

    @MainActor func testPendingAndReviewedMember() {
        let app = launch()
        let member = app.buttons["hours.member.2"]
        expose(member, in: app)
        member.tap()
        XCTAssertTrue(app.navigationBars["成员填报"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["hours.person.review"].exists)
        XCTAssertFalse(app.buttons["hours.person.return"].exists)
        shot(app, "14-pending")
        app.buttons["完成"].firstMatch.tap()
        let review = app.buttons["hours.count.需核对"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        let start = app.buttons["hours.startReview"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        shot(app, "15-review-list")
        start.tap()
        let approve = app.buttons["hours.person.review"]
        XCTAssertTrue(approve.waitForExistence(timeout: 5))
        XCTAssertTrue(approve.isHittable && app.buttons["hours.person.return"].isHittable)
        shot(app, "16-review-detail")
        approve.tap()
        let remaining = app.buttons["hours.filter"]
        let reduced = NSPredicate(format:"label CONTAINS %@", "需核对 2")
        let ok = app.buttons.matching(reduced).firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 6))
        XCTAssertTrue(remaining.exists)
        XCTAssertFalse(app.buttons["hours.member.9"].exists)
        shot(app, "17-reviewed")
    }

    @MainActor func testPersonalProjectsFromSheet() {
        let app = launch(["--dark"])
        shot(app, "20-dark-list")
        app.buttons["hours.count.需核对"].tap()
        let first = app.buttons["hours.member.9"]
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        first.tap()
        let detail = app.buttons["hours.person.detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 6))
        let sendBack = app.buttons["hours.person.return"]
        XCTAssertTrue(sendBack.waitForExistence(timeout: 4))
        XCTAssertTrue(detail.isHittable && sendBack.isHittable)
        XCTAssertLessThan(detail.frame.maxY + 12, sendBack.frame.minY)
        shot(app, "19-member-dark")
        detail.tap()
        XCTAssertFalse(app.buttons["确认退回"].exists)
        XCTAssertTrue(app.navigationBars["林晓 · 项目明细"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.buttons["原表预览"].exists)
        shot(app, "18-personal-projects")
    }

    @MainActor func testClosedTaskKeepsExportOnly() {
        let app = launch(["--closed"])
        XCTAssertTrue(app.buttons["hours.export"].exists)
        XCTAssertFalse(app.buttons["hours.share"].exists)
        app.buttons["hours.export"].tap()
        XCTAssertTrue(app.buttons["生成 Excel"].waitForExistence(timeout: 4))
        shot(app, "06-export-dialog")
    }

    @MainActor func testMissingLinkShowsMessage() {
        let app = launch(["--missing"])
        app.buttons["hours.share"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        shot(app, "07-unavailable")
    }
}
#endif
