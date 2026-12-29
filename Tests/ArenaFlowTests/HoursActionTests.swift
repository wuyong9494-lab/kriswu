#if HOURS_HARNESS
import XCTest

final class HoursActionTests: XCTestCase {
    @MainActor private func launch(_ options: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + options
        app.launch()
        let row = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "示例部门.xlsx")).firstMatch
        if row.waitForExistence(timeout: 5) { row.tap() }
        else { app.staticTexts["示例部门.xlsx"].firstMatch.tap() }
        XCTAssertTrue(app.buttons["hours.table"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = name
        proof.lifetime = .keepAlways
        add(proof)
    }

    @MainActor private func checkShareSheet(_ app: XCUIApplication, _ name: String) {
        let control = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'ActivityListView' OR identifier == 'com.apple.UIKit.activity.CopyToPasteboard' OR label IN %@",
                        ["拷贝","复制","Copy","隔空投送","AirDrop","更多","More"])).firstMatch
        let opened = control.waitForExistence(timeout: 7)
        shot(app, name)
        XCTAssertTrue(opened, "System activity controls should be present")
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
        XCTAssertEqual(export.frame.width,share.frame.width,accuracy:2)
        XCTAssertEqual(export.frame.midY,share.frame.midY,accuracy:2)
        XCTAssertLessThan(export.frame.maxX,share.frame.minX)
        share.tap()
        checkShareSheet(app, "02-direct-share")
    }

    @MainActor func testNarrowLargeText() {
        let app = launch(["--narrow","--large"])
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
        XCTAssertTrue(app.buttons["分享群链接"].exists)
        shot(app, "04-actions-menu")
        copy.tap()
        XCTAssertTrue(app.staticTexts["已核对复制"].waitForExistence(timeout: 4))
        menu.tap()
        let action = app.buttons.matching(NSPredicate(format:"label == %@ AND identifier != %@", "分享群链接","hours.share")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 4))
        action.tap()
        checkShareSheet(app, "05-menu-share")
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
        invite.tap()
        checkShareSheet(app, "09-qr-sheet")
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
