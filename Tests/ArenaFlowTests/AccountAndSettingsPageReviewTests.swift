import XCTest

final class AccountAndSettingsPageReviewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testExternalAccountWalletAndRechargeGuideFromLauncher() {
        let app = XCUIApplication()
        app.launchArguments = ["-reviewDemo", "NO", "-app.accessRole.v1", "externalUser", "-wumind-wallet-offline-qa"]
        app.launch()
        defer { app.terminate() }

        tap(app.buttons["workspace.home.wumind"], in: app)
        tap(app.buttons["app.tab.我的"], in: app)
        expectPage("我的", in: app)
        XCTAssertFalse(app.buttons["app.tab.设置"].exists)
        tap(app.buttons["钱包与用量"], in: app)
        expectPage("WUMIND 钱包与计费", in: app)
        let balance = app.staticTexts["wumind.wallet.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5))
        XCTAssertEqual(balance.label, "未连接网关")
        let usage = app.staticTexts["wumind.wallet.usageGrid"]
        XCTAssertTrue(usage.exists)
        XCTAssertTrue(usage.label.contains("尚未获取账户用量与账单"))
        XCTAssertFalse(app.staticTexts["¥0.0000"].exists)
        XCTAssertFalse(app.buttons["wumind.admin.gatewayFromStatus"].exists)
        screenshot("account-wallet", in: app)
        let guide = app.buttons["wumind.wallet.guideToolbar"]
        tap(guide, in: app)
        reviewPage("充值与计费说明", name: "account-recharge-guide", in: app)
        closeSheet("充值与计费说明", button: "完成", returningTo: "WUMIND 钱包与计费", in: app)
        closeSheet("WUMIND 钱包与计费", button: "完成", returningTo: "我的", in: app)
        XCTAssertTrue(app.buttons["external.profile.bindAccount"].isHittable)
    }

    func testWorksFromLauncherReturnsToChat() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        defer { app.terminate() }

        tap(app.buttons["workspace.home.wumind"], in: app)
        tap(app.buttons["wumind.tab.works"], in: app)
        let search = app.textFields["搜索标题、提示词或模型"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        let emptyLibrary = app.staticTexts["暂无作品"]
        if emptyLibrary.exists {
            screenshot("account-works-empty", in: app)
        } else {
            // The same simulator can contain local projects saved by an earlier editing test.
            search.tap()
            search.typeText("no-matching-work-" + UUID().uuidString)
            XCTAssertTrue(app.staticTexts["未找到作品"].waitForExistence(timeout: 5))
            screenshot("account-works-empty-search", in: app)
            search.typeText("\n")
        }
        tap(app.buttons["wumind.tab.chat"], in: app)
        XCTAssertTrue(app.buttons["wumind.model.picker"].waitForExistence(timeout: 8))
    }

    func testAdministratorAndDutySettingsFromLauncher() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        defer { app.terminate() }

        tap(app.buttons["workspace.home.onDuty"], in: app)
        tap(app.buttons["app.tab.设置"], in: app)
        expectPage("设置", in: app)
        tapSettingsRow("settings.wumindAdmin", in: app)
        expectPage("商业计费管理", in: app)
        let gatewayShortcut = app.buttons["wumind.admin.gatewayFromStatus"]
        XCTAssertTrue(gatewayShortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(gatewayShortcut.isHittable)
        screenshot("admin-gateway-shortcut", in: app)
        gatewayShortcut.tap()
        reviewPage("网关与诊断", name: "admin-gateway-from-status", in: app)
        pop("网关与诊断", to: "商业计费管理", in: app)

        for (id, name) in [
            ("wumind.admin.userDirectory", "admin-users-gateway-required"),
            ("wumind.admin.modelCatalog", "admin-pricing-gateway-required")
        ] {
            tap(app.buttons[id], in: app)
            reviewPage("需要配置网关", name: name, in: app)
            XCTAssertTrue(app.staticTexts["尚未配置计费网关连接"].exists)
            pop("需要配置网关", to: "商业计费管理", in: app)
        }
        tap(app.buttons["wumind.admin.payments"], in: app)
        expectPage("充值与支付", in: app)
        checkPaymentDraftAcrossModes(in: app)
        pop("充值与支付", to: "商业计费管理", in: app)
        tap(app.buttons["wumind.admin.gateway"], in: app)
        expectPage("网关与诊断", in: app)
        tap(app.buttons["wumind.admin.guide"], in: app)
        reviewPage("管理员配置教程", name: "admin-setup-guide", in: app)
        closeSheet("管理员配置教程", button: "关闭", returningTo: "网关与诊断", in: app)
        pop("网关与诊断", to: "商业计费管理", in: app)
        pop("商业计费管理", to: "设置", in: app)

        tapSettingsRow("settings.wumindPreferences", in: app)
        reviewPage("WuMind 设置", name: "settings-wumind-account", in: app)
        for (title, name) in [
            ("个性化与记忆", "settings-wumind-memory"),
            ("上下文与智能体", "settings-wumind-context"),
            ("数据与诊断", "settings-wumind-data")
        ] {
            tap(app.buttons[title], in: app)
            reviewPage(title, name: name, in: app)
            pop(title, to: "WuMind 设置", in: app)
        }
        closeSheet("WuMind 设置", button: "完成", returningTo: "设置", in: app)

        tapSettingsRow("settings.reminders", in: app)
        reviewPage("提醒", name: "settings-reminders", in: app)
        pop("提醒", to: "设置", in: app)
        tapSettingsRow("settings.appearance", in: app, capture: "settings-appearance-row-visible")
        reviewPage("外观与显示", name: "settings-appearance", in: app)
        tap(app.buttons["今天页的卡片"], in: app)
        reviewPage("今天页的卡片", name: "settings-today-layout", in: app)
        pop("今天页的卡片", to: "外观与显示", in: app)
        tap(app.buttons["班次类型与颜色"], in: app)
        reviewPage("班次类型", name: "settings-shift-types", in: app)
        tap(app.buttons["settings.shiftType.day"], in: app)
        reviewPage("白班", name: "settings-shift-editor", in: app)
        XCTAssertTrue(app.textFields.firstMatch.exists)
        pop("白班", to: "班次类型", in: app)
        pop("班次类型", to: "外观与显示", in: app)
        pop("外观与显示", to: "设置", in: app)
        tapSettingsRow("settings.dutySpecific", in: app)
        reviewPage("值班专用设置", name: "settings-duty", in: app)
        tap(app.buttons["settings.rosterAccount"], in: app)
        reviewPage("账号与同步", name: "settings-roster-account", in: app)
        tap(app.buttons["从全员名单里选我是谁"], in: app)
        reviewPage("我是谁", name: "settings-roster-identity", in: app)
        pop("我是谁", to: "账号与同步", in: app)
        pop("账号与同步", to: "值班专用设置", in: app)
        pop("值班专用设置", to: "设置", in: app)
        tapSettingsRow("settings.diagnostics", in: app, capture: "settings-last-row-visible")
        reviewPage("自检与诊断", name: "settings-last-row-diagnostics", in: app)
        pop("自检与诊断", to: "设置", in: app)
        tap(app.buttons["app.tab.今天"], in: app)
        XCTAssertTrue(app.buttons["workspace.backToHome"].waitForExistence(timeout: 8))
        tap(app.buttons["app.tab.设置"], in: app)
        expectPage("设置", in: app)
        XCTAssertTrue(app.buttons["app.tab.设置"].isSelected)
    }

    private func checkPaymentDraftAcrossModes(in app: XCUIApplication) {
        let mode = app.buttons["wumind.admin.billingMode"]
        let appleOnly = "仅 Apple 应用内购（App Store 审核合规）"
        let mixed = "混合模式（Apple 内购 + 免费兑换码/站外）"
        let fold = app.buttons["wumind.admin.inactiveQR"]
        let note = app.descendants(matching: .any).matching(identifier: "wumind.admin.rechargeNote").firstMatch
        let publish = app.navigationBars["充值与支付"].buttons["wumind.admin.publish"]

        func selectMode(_ title: String) {
            let navBottom = app.navigationBars["充值与支付"].frame.maxY
            for _ in 0..<4 where !mode.isHittable || mode.frame.minY < navBottom + 8 {
                app.swipeDown()
            }
            tap(mode, in: app)
            let choice = app.buttons[title]
            XCTAssertTrue(choice.waitForExistence(timeout: 5), title)
            choice.tap()
        }

        XCTAssertTrue(publish.waitForExistence(timeout: 6))
        XCTAssertEqual(publish.label, "保存到本机")
        XCTAssertTrue(fold.waitForExistence(timeout: 5), "默认仅 Apple 内购时应显示折叠入口")
        XCTAssertFalse(note.exists)
        screenshot("admin-payments", in: app)
        tap(fold, in: app)
        tap(note, in: app)
        let marker = "731904"
        note.typeText(marker)
        XCTAssertTrue((note.value as? String)?.contains(marker) == true)
        for _ in 0..<3 where app.keyboards.firstMatch.exists || !mode.isHittable {
            app.swipeDown()
        }
        selectMode(mixed)
        XCTAssertFalse(fold.exists)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue((note.value as? String)?.contains(marker) == true)
        screenshot("admin-payments-mixed-draft", in: app)

        selectMode(appleOnly)
        XCTAssertTrue(fold.waitForExistence(timeout: 5))
        if !note.exists { tap(fold, in: app) }
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue((note.value as? String)?.contains(marker) == true)
        screenshot("admin-payments-apple-draft", in: app)
    }

    private func expectPage(_ title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), "未到达" + title)
    }

    private func screenshot(_ name: String, in app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func reviewPage(_ title: String, name: String, in app: XCUIApplication) {
        expectPage(title, in: app)
        screenshot(name, in: app)
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        if !element.waitForExistence(timeout: 3) || !element.isHittable {
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))
            for _ in 0..<5 where !element.isHittable {
                lower.press(forDuration: 0.05, thenDragTo: upper)
            }
            for _ in 0..<8 where !element.isHittable {
                upper.press(forDuration: 0.05, thenDragTo: lower)
            }
        }
        XCTAssertTrue(element.isHittable, element.description)
        element.tap()
    }

    private func closeSheet(_ title: String, button: String, returningTo parent: String, in app: XCUIApplication) {
        app.navigationBars[title].buttons[button].tap()
        expectPage(parent, in: app)
    }

    private func pop(_ title: String, to parent: String, in app: XCUIApplication) {
        let back = app.navigationBars[title].buttons.matching(NSPredicate(
            format: "identifier == 'BackButton' OR label CONTAINS %@ OR label == '返回' OR label == 'Back'", parent
        )).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable, "缺少返回" + parent + "的按钮")
        back.tap()
        expectPage(parent, in: app)
    }
}

extension XCTestCase {
    func tapSettingsRow(_ id: String, in app: XCUIApplication, capture: String? = nil) {
        let row = app.buttons[id]
        let tab = app.buttons["app.tab.设置"]
        let navigation = app.navigationBars["设置"]
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))
        XCTAssertTrue(tab.waitForExistence(timeout: 5) && tab.isSelected)

        // UIKit can report a partly exposed row as hittable even though the tab bar receives the tap.
        for _ in 0..<12 {
            if row.exists {
                let frame = row.frame
                if row.isHittable && frame.minY >= navigation.frame.maxY && frame.maxY <= tab.frame.minY {
                    if let capture {
                        let image = XCTAttachment(screenshot: app.screenshot())
                        image.name = capture
                        image.lifetime = .keepAlways
                        add(image)
                    }
                    row.tap()
                    return
                }
                if !frame.isEmpty && frame.midY < navigation.frame.maxY {
                    upper.press(forDuration: 0.08, thenDragTo: lower)
                    continue
                }
            }
            lower.press(forDuration: 0.08, thenDragTo: upper)
        }
        XCTFail("正常滚动后设置行仍未完整露出：\(id)，行 \(row.frame)，底栏 \(tab.frame)")
    }
}
