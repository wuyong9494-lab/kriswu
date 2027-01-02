import XCTest

/// Walks ordinary navigation links in the demo account. The screenshot name records the actual destination.
final class DutyPageReviewTests: XCTestCase {
    func testSiteTabOpensLoginAndShowsOfflineRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        defer { app.terminate() }
        let duty = app.buttons["workspace.home.onDuty"]
        XCTAssertTrue(duty.waitForExistence(timeout: 12))
        duty.tap()
        let site = app.buttons["today.toolbar.site"]
        XCTAssertTrue(site.waitForExistence(timeout: 10))
        site.tap()
        let open = app.buttons["打开网页登录"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        let address = app.textFields["值班系统网址"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["输入值班网站的网址"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["抓取本页"].isEnabled)

        let localURL = "http://127.0.0.1:1/"
        address.tap()
        address.typeText(localURL)
        XCTAssertEqual(address.value as? String, localURL)
        app.buttons["前往"].tap()
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertEqual(address.value as? String, localURL)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        XCTAssertFalse(app.buttons["设为同步地址"].isEnabled)
        retry.tap()
        XCTAssertTrue(app.staticTexts["请核对网址和网络。若需跳转到其他登录域名，请先确认值班系统的正式入口。"].waitForExistence(timeout: 12))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "duty-site-local-offline-retry"
        shot.lifetime = .keepAlways
        add(shot)
        let login = app.navigationBars["网页登录"]
        login.buttons["完成"].tap()
        // On iPad the full-screen browser can disappear from the accessibility
        // tree before the underlying site sheet has been restored. A hit test
        // during that transition blocks on a stale snapshot.
        let siteBar = app.navigationBars["值班网站"]
        XCTAssertTrue(siteBar.waitForExistence(timeout: 12), "返回后未恢复值班网站")
        let restored = app.buttons["打开网页登录"]
        XCTAssertTrue(restored.waitForExistence(timeout: 8), "未配置网址时必须仍能重新登录")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            restored.exists && restored.isHittable && !login.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let closeSite = siteBar.buttons["关闭"]
        XCTAssertTrue(closeSite.waitForExistence(timeout: 6))
        closeSite.tap()
        let today = app.buttons["app.tab.今天"]
        XCTAssertTrue(today.waitForExistence(timeout: 8) && today.isHittable)
        today.tap()
        XCTAssertTrue(app.buttons["today.toolbar.memberSearch"].waitForExistence(timeout: 8))
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        // An unattached simulator can report unknown until the app launches.
        // Do not send a rotation request while no app scene is available.
        if XCUIDevice.shared.orientation.isLandscape { XCUIDevice.shared.orientation = .portrait }
    }

    func testSwapAndRoleSpecificRulesFromSettingsDirectory() {
        review([("找人换班", "找人换班"), ("排班规律", "排班规律"),
                ("工作量规则", "工作量规则"), ("法定节假日", "法定节假日")])
    }

    func testSchedulePagesFromSettingsDirectory() {
        review([
            ("本周全员", "本周全员"), ("按日查看", "值班表"), ("搜索成员", "搜索成员"),
            ("下次遥测", "遥测轮转雷达"), ("节假日值班", "节假日值班"), ("排班预览", "排班预演"),
            ("排班变动记录", "排班变动历史"), ("换班记录", "全员换班记录"), ("换班账本", "换班账本"),
            ("请假规划", "请假规划"), ("待休变化", "待休账本")
        ])
    }

    func testTodayAtLargeTypeKeepsPrimaryActionsAndMetricsReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "today", "-rails.testDomain", UUID().uuidString,
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["today.toolbar.plan"].waitForExistence(timeout: 15))
        for id in ["today.games", "today.shift.current", "today.shift.tomorrow",
                   "today.mission.imaging", "today.monitor.preview", "weekly.report.home",
                   "today.metrics.work", "today.metrics.duty", "today.metrics.rest", "today.metrics.next"] {
            let button = app.buttons[id]
            scrollToDutyControl(button, in: app)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, id)
            XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX, id)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, id)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "today-accessibility-metrics"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["today.metrics.next"].tap()
        XCTAssertTrue(app.navigationBars["遥测轮转雷达"].waitForExistence(timeout: 8))
        let radar = app.descendants(matching: .any).matching(identifier: "duty.forecast.ready").firstMatch
        XCTAssertTrue(radar.waitForExistence(timeout: 10), "雷达列表仍停留在加载状态")
        XCTAssertFalse(app.buttons["app.tab.设置"].isHittable)
        let ready = XCTAttachment(screenshot: app.screenshot())
        ready.name = "today-accessibility-radar-loaded"
        ready.lifetime = .keepAlways
        add(ready)
    }

    func testAnnualRotationAndTelemetryOrdering() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "year", "-rails.testDomain", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.navigationBars["全年统计"].waitForExistence(timeout: 18))
        let first = app.buttons["year.rotation.row.0"]
        scrollToDutyControl(first, in: app)
        XCTAssertTrue(first.label.contains("遥测"))
        XCTAssertTrue(first.label.contains("其中节假日"))
        XCTAssertTrue(first.label.contains("没排岗位"))
        let group = XCTAttachment(screenshot: app.screenshot())
        group.name = "annual-rotation-metrics"
        group.lifetime = .keepAlways
        add(group)
        let collapse = app.buttons["year.rotation.toggle"]
        scrollToDutyControl(collapse, in: app)
        collapse.tap()
        let sort = app.buttons["year.all.sort"]
        scrollToDutyControl(sort, in: app)
        sort.tap()
        let metric = app.buttons["遥测"].firstMatch
        XCTAssertTrue(metric.waitForExistence(timeout: 8))
        metric.tap()
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "遥测"), object: sort)
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 8), .completed)
        let row = app.buttons["year.all.row.0"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("其中节假日"))
        let before = row.label
        let direction = app.buttons["year.all.direction"]
        XCTAssertEqual(direction.value as? String, "降序")
        direction.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "升序"), object: direction)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 8), .completed)
        XCTAssertNotEqual(row.label, before)
        let people = XCTAttachment(screenshot: app.screenshot())
        people.name = "annual-all-telemetry"
        people.lifetime = .keepAlways
        add(people)
        sort.tap()
        let holiday = app.buttons["节假日遥测"].firstMatch
        XCTAssertTrue(holiday.waitForExistence(timeout: 8))
        holiday.tap()
        let holidayApplied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "节假日遥测"), object: sort)
        XCTAssertEqual(XCTWaiter.wait(for: [holidayApplied], timeout: 8), .completed)
        XCTAssertEqual(direction.value as? String, "降序")
        scrollToDutyControl(row, in: app)
        XCTAssertTrue(row.label.contains("其中节假日"))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "手动改")).firstMatch.waitForExistence(timeout: 8))
    }

    func testTodayOperationsPreviewAndFiveDetails() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "duty-monitor-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let preview = app.buttons["today.monitor.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 12) && preview.isHittable)
        XCTAssertFalse(app.buttons["today.monitor.telemetry"].exists)
        XCTAssertTrue(app.buttons["today.mission.imaging"].isHittable)
        capture("overview")
        preview.tap()
        let status = app.staticTexts["today.monitor.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 12))
        XCTAssertEqual(status.label, "未接入")
        XCTAssertFalse(app.buttons["today.mission.plan"].exists)
        XCTAssertFalse(app.buttons["today.mission.handover"].exists)
        XCTAssertFalse(app.staticTexts["值班推演"].exists)
        XCTAssertFalse(app.staticTexts["交接稿"].exists)
        XCTAssertTrue(app.buttons["today.mission.globe"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["today.monitor.snapshot"].exists)
        let tabs = app.buttons["app.tab.今天"].firstMatch
        let lastTile = app.buttons["today.monitor.devices"].firstMatch
        XCTAssertTrue(lastTile.waitForExistence(timeout: 8))
        if app.frame.height >= 844 && tabs.exists && tabs.isHittable {
            XCTAssertLessThan(lastTile.frame.maxY, tabs.frame.minY, "设备异常不能落在底栏背后")
        }
        for (key, label) in [("telemetry", "遥测异常"), ("production", "生产异常"),
                             ("uplinks", "上注异常"), ("returns", "回传异常"), ("devices", "设备异常")] {
            let tile = app.buttons["today.monitor." + key]
            XCTAssertTrue(tile.waitForExistence(timeout: 10))
            scrollToDutyControl(tile, in: app)
            if tabs.exists && tabs.isHittable {
                XCTAssertLessThan(tile.frame.maxY, tabs.frame.minY)
            }
            XCTAssertTrue(tile.label.contains("模拟") && tile.label.contains("未接入"))
            XCTAssertTrue(tile.label.contains(label))
            if key == "uplinks" {
                XCTAssertTrue(tile.label.contains("1 次失败") && tile.label.contains("1 次待核对"))
            }
            if key == "devices" { XCTAssertTrue(tile.label.contains("2 台未恢复")) }
            if key == "telemetry" { capture("home") }
            tile.tap()
            XCTAssertTrue(app.staticTexts["today.monitor.demo"].waitForExistence(timeout: 10))
            let title = app.staticTexts["today.monitor.detail.title"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            XCTAssertEqual(title.label, label)
            capture(key)
            if key == "telemetry" {
                let first = app.buttons["today.monitor.pass.SIM-01"].firstMatch
                if !first.isHittable { app.buttons["today.monitor.passes"].tap() }
                XCTAssertTrue(first.waitForExistence(timeout: 10))
                first.tap()
                let pass = app.staticTexts["today.monitor.detail.pass"].firstMatch
                XCTAssertTrue(pass.waitForExistence(timeout: 10))
                XCTAssertTrue(pass.label.contains("模拟星 A"))
                capture("pass")
            } else if key == "devices" {
                let search = app.textFields["today.monitor.search"].firstMatch
                XCTAssertTrue(search.waitForExistence(timeout: 8))
                search.tap()
                search.typeText("SIM-POWER-B")
                let device = app.staticTexts["today.monitor.device.name"].firstMatch
                let filtered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "供电柜 B"), object: device)
                XCTAssertEqual(XCTWaiter.wait(for: [filtered], timeout: 8), .completed)
                XCTAssertTrue(app.staticTexts["today.monitor.independent"].firstMatch.waitForExistence(timeout: 8))
                capture("independent")
                app.buttons["today.monitor.search.clear"].firstMatch.tap()
                let linked = app.buttons["today.monitor.open.SIM-01"].firstMatch
                XCTAssertTrue(linked.waitForExistence(timeout: 8))
                if !linked.isHittable { scrollToDutyControl(linked, in: app) }
                linked.tap()
                let pass = app.staticTexts["today.monitor.detail.pass"].firstMatch
                XCTAssertTrue(pass.waitForExistence(timeout: 8))
                XCTAssertTrue(pass.label.contains("模拟星 A"))
                app.buttons["today.monitor.backToCategory"].tap()
                XCTAssertTrue(title.waitForExistence(timeout: 8))
                XCTAssertEqual(title.label, label)
            }
            app.buttons["today.monitor.close"].tap()
            XCTAssertTrue(status.waitForExistence(timeout: 10))
        }
        let settings = app.buttons["today.monitor.settings"].firstMatch
        if !settings.isHittable { scrollToDutyControl(settings, in: app) }
        settings.tap()
        XCTAssertTrue(app.navigationBars["遥测异常提醒"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.buttons["duty.monitor.connect"].exists)
    }

    private func recordOrbit(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDutyOrbitSelectionAndFlat() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let fleet = app.buttons["duty.fleet.open"].firstMatch
        XCTAssertTrue(fleet.waitForExistence(timeout: 15))
        let initial = fleet.label
        XCTAssertTrue(initial.contains("地图 3 颗"))
        for action in ["only", "all"] {
            fleet.tap()
            let button = app.buttons["duty.fleet." + action]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            if action == "only" { recordOrbit("orbit-fleet", app) }
            app.buttons["duty.fleet.done"].tap()
            let expected = action == "only" ? "地图 1 颗，计算 3 颗" : "地图 3 颗，计算 3 颗"
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", expected), object: fleet)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 8), .completed)
        }
        app.buttons["duty.globe.flat"].tap()
        let canvas = app.descendants(matching: .any).matching(identifier: "duty.globe.flat.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue((canvas.value as? String)?.contains("3 颗") == true)
        recordOrbit("orbit-flat", app)
        app.buttons["duty.globe.earth"].tap()
        XCTAssertEqual(fleet.label, initial)
    }

    func testDutyImagingOpportunity() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.imaging"].tap()
        XCTAssertTrue(app.buttons["duty.imaging.target"].waitForExistence(timeout: 15))
        let solve = app.buttons["duty.imaging.solve"]
        XCTAssertTrue(solve.isEnabled && solve.isHittable)
        recordOrbit("imaging-start", app)
        // Supply an explicit optical angle in the simulator only. The app
        // itself must never invent a field of view for a catalog entry.
        XCTAssertFalse(app.buttons["duty.study.open"].exists)
        let settings = app.buttons["duty.imaging.sensors"]
        scrollToDutyControl(settings, in:app)
        settings.tap()
        let shared = app.buttons["duty.imaging.profile.shared"]
        XCTAssertTrue(shared.waitForExistence(timeout:8))
        shared.tap()
        let field = app.textFields["duty.imaging.profile.field.0"]
        XCTAssertTrue(field.waitForExistence(timeout:8))
        field.tap()
        field.typeText("5")
        app.buttons["duty.imaging.profile.save"].tap()
        let done = app.buttons["duty.imaging.profiles.done"]
        XCTAssertTrue(done.waitForExistence(timeout:8))
        done.tap()
        solve.tap()
        let result = app.buttons.matching(identifier: "duty.imaging.result").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 18))
        recordOrbit("imaging-results", app)
        let revisit = app.buttons["duty.revisit.open"]
        XCTAssertTrue(revisit.waitForExistence(timeout:10))
        revisit.tap()
        XCTAssertTrue(app.descendants(matching:.any)["duty.revisit.mean"].firstMatch.waitForExistence(timeout:18))
        recordOrbit("imaging-revisit",app)
        app.buttons["duty.revisit.close"].tap()
        let rank = app.buttons["duty.imaging.rank"]
        XCTAssertTrue(rank.waitForExistence(timeout:10))
        rank.tap()
        let apply = app.buttons["duty.imaging.rank.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout:10))
        recordOrbit("imaging-rank",app)
        apply.tap()
        let comparison = app.buttons["duty.imaging.compare"]
        XCTAssertTrue(comparison.waitForExistence(timeout: 8))
        comparison.tap()
        let comparisonDone = app.buttons["duty.imaging.compare.done"]
        XCTAssertTrue(comparisonDone.waitForExistence(timeout: 10))
        let focus = app.segmentedControls["duty.imaging.compare.focus"]
        XCTAssertTrue(focus.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching:.any)["duty.imaging.compare.summary"].firstMatch.waitForExistence(timeout: 6))
        if focus.isHittable { focus.buttons.element(boundBy:0).tap() }
        recordOrbit("imaging-comparison", app)
        app.swipeUp()
        recordOrbit("imaging-tradeoffs", app)
        comparisonDone.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
        let angle = app.staticTexts["duty.imaging.roll"]
        XCTAssertTrue(angle.waitForExistence(timeout: 10))
        XCTAssertTrue(angle.label.contains("°") && (angle.label.contains("左摆") || angle.label.contains("右摆")), angle.label)
        let replay = app.buttons["duty.imaging.replay"]
        XCTAssertTrue(replay.isEnabled && replay.isHittable)
        recordOrbit("imaging-angles", app)
        let exposure = app.buttons["duty.exposure.expand"]
        XCTAssertTrue(exposure.waitForExistence(timeout:8))
        // iPad can report a hittable element underneath the fixed replay footer.
        // Scroll beside the time scrubber and verify the actual tap area first.
        let upper = app.frame.minY + 124
        let lower = replay.frame.minY - 20
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.64))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.34))
        for _ in 0..<6 {
            let rect = exposure.frame
            if !rect.isEmpty && rect.minY >= upper && rect.maxY <= lower && exposure.isHittable { break }
            if !rect.isEmpty && rect.minY < upper {
                to.press(forDuration: 0.05, thenDragTo: from, withVelocity: .slow, thenHoldForDuration: 0.2)
            } else {
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
        }
        XCTAssertTrue(exposure.isHittable && exposure.frame.minY >= upper && exposure.frame.maxY <= lower,
                      "约束按钮位置 \(exposure.frame)，回看按钮位置 \(replay.frame)")
        exposure.tap()
        let expanded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "收起"), object: exposure)
        XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 6), .completed)
        XCTAssertTrue(app.staticTexts["从点位云量页主动带回预报。"].waitForExistence(timeout: 6))
        if exposure.frame.midY > app.frame.midY {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        recordOrbit("imaging-timeline", app)
        replay.tap()
        let target = app.buttons["duty.orbit.fromPin"]
        XCTAssertTrue(target.waitForExistence(timeout: 12))
        XCTAssertTrue(target.label.contains("模拟站 A"))
        recordOrbit("imaging-replay", app)
        let payload = app.buttons["duty.world.payload"].firstMatch
        XCTAssertTrue(payload.waitForExistence(timeout: 10))
        if !payload.isHittable { scrollToDutyControl(payload, in: app) }
        let status = app.staticTexts["duty.world.payload.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        let original = status.label
        XCTAssertFalse(original.isEmpty)
        for action in ["隐藏成像投影", "显示成像投影"] {
            payload.tap()
            let item = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@",
                                                        action, "duty.world.payload.visibility")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 8))
            if action == "隐藏成像投影" { recordOrbit("imaging-payload", app) }
            item.tap()
            let expected = action == "隐藏成像投影" ? "成像投影已隐藏" : original
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 8), .completed)
        }
        if app.descendants(matching:.any)["duty.globe.earth.canvas"].firstMatch.exists {
            payload.tap()
            let side = app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@",
                                                         "duty.world.payload.payload","载荷侧视")).firstMatch
            XCTAssertTrue(side.waitForExistence(timeout:8))
            side.tap()
            recordOrbit("imaging-cone",app)
        } else {
            XCTAssertTrue(app.descendants(matching:.any)["duty.globe.flat.canvas"].firstMatch.exists)
            recordOrbit("imaging-flat-projection",app)
        }
    }

    func testDutySkyWindowAndReturnToSelectedStation() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let drawer = app.buttons["duty.globe.details"]
        XCTAssertTrue(drawer.waitForExistence(timeout:15))
        drawer.tap()
        let open = app.buttons["duty.orbit.skyview"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "orbit-overview"
        home.lifetime = .keepAlways
        add(home)
        open.tap()
        let next = app.buttons.matching(identifier: "duty.sky.window").firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 18))
        next.tap()
        let replay = app.buttons["duty.sky.replay"]
        XCTAssertTrue(replay.waitForExistence(timeout: 10))
        let sky = XCTAttachment(screenshot: app.screenshot())
        sky.name = "orbit-sky-peak"
        sky.lifetime = .keepAlways
        add(sky)
        replay.tap()
        let target = app.buttons["duty.orbit.fromPin"]
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertTrue(target.label.contains("模拟站 A"))
    }

    func testMissionGlobeShowsSimulationWithoutImport() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let globe = app.buttons["today.mission.globe"]
        XCTAssertTrue(globe.waitForExistence(timeout: 10) && globe.isHittable)
        globe.tap()
        let header = app.staticTexts["duty.globe.title"]
        XCTAssertTrue(header.waitForExistence(timeout:12))
        XCTAssertEqual(header.label,"三维地球")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "duty.globe.demo").firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["导入星历"].exists)
        XCTAssertFalse(app.buttons["app.tab.设置"].isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "duty-globe-simulation"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testGlobeBidirectionalAccessAndReplay() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let next = app.buttons["duty.orbit.forward"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        next.tap()
        XCTAssertTrue(app.navigationBars["过境分析"].waitForExistence(timeout:12))
        recordOrbit("orbit-pass",app)
        let run = app.buttons["duty.orbit.calculate"]
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        run.tap()
        let peak = app.buttons.matching(identifier: "duty.orbit.peak").firstMatch
        XCTAssertTrue(peak.waitForExistence(timeout: 15))
        let layout = app.segmentedControls["duty.pass.layout"].firstMatch
        XCTAssertTrue(layout.waitForExistence(timeout:10))
        for title in ["卫星","站点","甘特","时间"] {
            layout.buttons[title].tap()
            if title == "甘特" {
                XCTAssertTrue(app.descendants(matching:.any)["duty.pass.bar"].firstMatch.waitForExistence(timeout:10))
                recordOrbit("orbit-gantt",app)
            }
        }
        XCTAssertTrue(peak.waitForExistence(timeout:10))
        let forward = XCTAttachment(screenshot: app.screenshot())
        forward.name = "orbit-forward"
        forward.lifetime = .keepAlways
        add(forward)
        peak.tap()
        let target = app.buttons["duty.orbit.fromPin"]
        XCTAssertTrue(target.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["duty.orbit.last"].exists)
        let back = target
        XCTAssertTrue(back.waitForExistence(timeout: 12))
        back.tap()
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        let nadir = app.buttons["duty.orbit.nadir"]
        XCTAssertTrue(nadir.waitForExistence(timeout: 10))
        nadir.tap()
        let reverse = XCTAttachment(screenshot: app.screenshot())
        reverse.name = "orbit-reverse"
        reverse.lifetime = .keepAlways
        add(reverse)
        run.tap()
        XCTAssertTrue(peak.waitForExistence(timeout: 12))
        peak.tap()
        XCTAssertTrue(app.buttons["duty.orbit.last"].waitForExistence(timeout: 10))
    }

    func testDutyBatchAccessAndReviewSelection() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let globe = app.buttons["today.mission.globe"]
        XCTAssertTrue(globe.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["today.monitor.snapshot"].exists)
        XCTAssertFalse(app.buttons["today.workbench.pass"].exists)
        XCTAssertFalse(app.staticTexts["无有效导入"].exists)
        globe.tap()
        let search = app.buttons["duty.orbit.forward"]
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        let toggle = app.descendants(matching: .any).matching(identifier: "duty.orbit.batch").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let multi = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "全部卫星")).firstMatch
        XCTAssertTrue(multi.waitForExistence(timeout: 6))
        app.buttons["duty.orbit.calculate"].tap()
        let peak = app.buttons.matching(identifier: "duty.orbit.peak").firstMatch
        XCTAssertTrue(peak.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "orbit-batch"
        shot.lifetime = .keepAlways
        add(shot)
        peak.tap()
        XCTAssertTrue(app.buttons["duty.orbit.fromPin"].waitForExistence(timeout: 10))
        let last = app.buttons["duty.orbit.last"]
        XCTAssertTrue(last.exists)
        XCTAssertFalse(app.buttons["duty.orbit.cover"].exists)
        last.tap()
        let change = app.buttons["改条件"]
        XCTAssertTrue(change.waitForExistence(timeout: 8))
        change.tap()
        XCTAssertTrue(multi.waitForExistence(timeout: 10))
    }

    func testGlobeFullScreenAndLocalPlace() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let expand = app.buttons["duty.globe.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 15))
        expand.tap()
        let menu = app.buttons["duty.globe.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        let full = XCTAttachment(screenshot: app.screenshot())
        full.name = "orbit-full"
        full.lifetime = .keepAlways
        add(full)
        app.buttons["duty.orbit.places"].tap()
        let search = app.textFields["duty.places.query"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Beijing")
        let city = app.buttons["duty.places.local.1159151595"]
        XCTAssertTrue(city.waitForExistence(timeout: 10))
        city.tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 12))
        expand.tap()
        XCTAssertTrue(app.buttons["duty.orbit.fromPin"].waitForExistence(timeout: 12))
        app.buttons["duty.globe.details"].tap()
        let sky = app.buttons["duty.orbit.sky"]
        XCTAssertTrue(sky.waitForExistence(timeout: 8))
        if !sky.isHittable { app.swipeUp() }
        sky.tap()
        let no = app.alerts.buttons["取消"]
        XCTAssertTrue(no.waitForExistence(timeout: 10))
        no.tap()
    }

    func testGlobeNamedCityOnHybridMap() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let expand = app.buttons["duty.globe.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 15))
        expand.tap()
        let places = app.buttons["duty.orbit.places"]
        XCTAssertTrue(places.waitForExistence(timeout: 10))
        places.tap()
        let search = app.textFields["duty.places.query"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Paris")
        let city = app.buttons["duty.places.local.1159151613"]
        XCTAssertTrue(city.waitForExistence(timeout: 10))
        city.tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 12))
        expand.tap()
        let selected = app.buttons["duty.orbit.fromPin"]
        XCTAssertTrue(selected.waitForExistence(timeout: 12))
        XCTAssertTrue(selected.label.contains("巴黎"))
        app.buttons["duty.globe.map"].tap()
        let enable = app.buttons["开启实景地图"]
        XCTAssertTrue(enable.waitForExistence(timeout: 10))
        enable.tap()
        let detail = app.buttons["duty.globe.map.detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        let layer = app.buttons["duty.globe.map.layer"]
        XCTAssertTrue(layer.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "混合"), object: layer)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 18), .completed)
        recordOrbit("orbit-paris", app)
        detail.tap()
        XCTAssertTrue(app.buttons["duty.globe.map.layer"].waitForExistence(timeout: 8))
        XCTAssertTrue(selected.label.contains("巴黎"))
        // Keep the viewport alive past the old watchdog deadline. Rendering
        // coverage varies by runner, but no late tile can cover the user's map.
        let oldWarning = app.staticTexts["地图加载未完成"]
        let blocker = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: oldWarning)
        blocker.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [blocker], timeout: 13), .completed)
        XCTAssertEqual(layer.value as? String, "混合")
        XCTAssertFalse(app.staticTexts["加载底图"].exists)
        XCTAssertTrue(detail.isHittable)
        recordOrbit("orbit-paris-detail", app)
        app.buttons["duty.globe.map.layer"].tap()
        let retry = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                      "duty.globe.map.retry", "重试加载底图")).firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        recordOrbit("orbit-map-recovery", app)
        retry.tap()
        // This identifier is assigned only on a new map that received a saved
        // region. The previous instance alone must not satisfy this assertion.
        let canvas = app.descendants(matching: .any)["duty.globe.map.canvas.restored"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(selected.label.contains("巴黎"))
        XCTAssertFalse(oldWarning.exists)
        app.buttons["duty.imaging.open"].firstMatch.tap()
        let target = app.buttons["duty.imaging.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertTrue(target.label.contains("巴黎"))
    }

    func testGlobeManualElementsStart() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let details = app.buttons["duty.globe.details"]
        XCTAssertTrue(details.waitForExistence(timeout: 12))
        if (details.value as? String) != "已展开" { details.tap() }
        let entry = app.buttons["duty.orbit.elements"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        if !entry.isHittable { scrollToDutyControl(entry, in: app) }
        entry.tap()
        let a = app.textFields["duty.elements.a"]
        XCTAssertTrue(a.waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "orbit-six-elements"
        shot.lifetime = .keepAlways
        add(shot)
        for (id, value) in [("a","7000"),("e","0"),("i","52"),("raan","35"),("argument","40"),("anomaly","90")] {
            let field = app.textFields["duty.elements." + id]
            // The iPad form can be shorter than the distance of a full-screen fling.
            // Move a few rows at a time within the sheet, clear of its pinned footer.
            let submit = app.buttons["duty.elements.submit"]
            for _ in 0..<5 {
                if field.exists, field.isHittable, field.frame.midY < submit.frame.minY { break }
                let rect = submit.frame
                let start = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: rect.minX + 32, dy: rect.minY - 68))
                let end = start.withOffset(CGVector(dx: 0, dy: -154))
                start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            guard field.exists, field.isHittable else { return XCTFail("无法定位六根数输入框 " + id) }
            field.tap()
            field.typeText(value)
            if app.buttons["收起"].firstMatch.isHittable { app.buttons["收起"].firstMatch.tap() }
        }
        app.buttons["duty.elements.submit"].tap()
        let source = app.descendants(matching: .any).matching(identifier: "duty.globe.local").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 12))
        XCTAssertTrue(source.label.contains("六根数"))
        let precision = app.buttons["duty.precision.open"]
        if !precision.waitForExistence(timeout: 3), details.isHittable { details.tap() }
        XCTAssertTrue(precision.waitForExistence(timeout: 10))
        precision.tap()
        XCTAssertTrue(app.navigationBars["精度中心"].waitForExistence(timeout: 10))
        recordOrbit("orbit-initial-state", app)
        app.buttons["STK 对账"].firstMatch.tap()
        XCTAssertTrue(app.buttons["duty.precision.import"].waitForExistence(timeout: 8))
        recordOrbit("orbit-stk-import", app)
        let batch = app.buttons["duty.precision.batch"]
        XCTAssertTrue(batch.waitForExistence(timeout: 8))
        batch.tap()
        XCTAssertTrue(app.navigationBars["批量对账"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["duty.batch.history"].exists)
        recordOrbit("orbit-batch-guard", app)
    }

    func testDutyPrecisionAndLayers() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let details = app.buttons["duty.globe.details"]
        XCTAssertTrue(details.waitForExistence(timeout: 14))
        recordOrbit("orbit-overview",app)
        XCTAssertTrue(app.buttons["duty.orbit.forward"].isHittable)
        XCTAssertTrue(app.buttons["duty.imaging.open"].isHittable)
        XCTAssertFalse(app.buttons["duty.orbit.reverse"].exists)
        details.tap()
        let precision = app.buttons["duty.precision.open"]
        XCTAssertTrue(precision.waitForExistence(timeout: 14))
        let visible = XCTNSPredicateExpectation(predicate:NSPredicate(format:"isHittable == true"),object:precision)
        XCTAssertEqual(XCTWaiter.wait(for:[visible],timeout:10),.completed)
        recordOrbit("orbit-tools", app)
        precision.tap()
        XCTAssertTrue(app.navigationBars["精度中心"].waitForExistence(timeout:12))
        let all = app.descendants(matching: .any)
        XCTAssertTrue(all.matching(identifier: "duty.precision.quality").firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["duty.precision.audit"].exists)
        recordOrbit("orbit-precision", app)
        app.buttons["duty.precision.close"].tap()
        details.tap()
        let time = app.buttons["duty.orbit.time"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout: 10))
        if !time.isHittable { scrollToDutyControl(time, in: app) }
        time.tap()
        XCTAssertTrue(app.textFields["duty.world.utc"].waitForExistence(timeout: 10))
        recordOrbit("orbit-utc", app)
        app.buttons["duty.world.utc.apply"].tap()
        XCTAssertTrue(app.buttons["duty.globe.layers"].waitForExistence(timeout: 10))
        app.buttons["duty.globe.layers"].tap()
        let grid = app.switches["duty.globe.grid"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        let nadir = app.buttons["duty.world.camera.nadir"].firstMatch
        if nadir.exists && nadir.isEnabled {
            nadir.tap()
            let layers = app.buttons["duty.globe.layers"].firstMatch
            XCTAssertTrue(layers.waitForExistence(timeout: 10))
            recordOrbit("orbit-camera", app)
            layers.tap()
            XCTAssertTrue(grid.waitForExistence(timeout: 10))
        }
        grid.tap()
        recordOrbit("orbit-layers", app)
        app.buttons["duty.globe.layers.done"].tap()
        app.buttons["duty.globe.flat"].tap()
        let canvas = all.matching(identifier: "duty.globe.flat.canvas").firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        app.buttons["duty.globe.measure"].tap()
        let finish = app.buttons["duty.globe.measure.done"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        let summary = all.matching(identifier: "duty.globe.measure.summary").firstMatch
        for (x, y, word) in [(0.42, 0.48, "起点"), (0.59, 0.50, "距离")] {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: 1.2)
            let displayed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", word), object: summary)
            XCTAssertEqual(XCTWaiter.wait(for: [displayed], timeout: 8), .completed)
        }
        recordOrbit("orbit-measure", app)
        finish.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["duty.orbit.forward"].isHittable)
        XCTAssertTrue(app.buttons["duty.imaging.open"].isHittable)
        details.tap()
        XCTAssertTrue(precision.waitForExistence(timeout: 8))
        XCTAssertTrue(precision.isHittable)
    }

    func testMapHundredMountedTransitions() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo","-screen","today","-rails.testDomain",UUID().uuidString,"-orbitTransitionStress"]
        app.launch()
        defer { app.terminate() }
        let globe = app.buttons["today.mission.globe"]
        XCTAssertTrue(globe.waitForExistence(timeout:15))
        globe.tap()
        let map = app.buttons["duty.globe.map"]
        XCTAssertTrue(map.waitForExistence(timeout:15))
        map.tap()
        let consent = app.buttons["开启实景地图"]
        XCTAssertTrue(consent.waitForExistence(timeout:10))
        consent.tap()
        let finished = app.staticTexts["duty.globe.transitions"]
        XCTAssertTrue(finished.waitForExistence(timeout: 340))
        XCTAssertTrue(finished.label.contains("50 轮"))
        let memory = XCTAttachment(string: finished.label)
        memory.name = "map-transition-memory"
        memory.lifetime = .keepAlways
        add(memory)
        print("Map stress", finished.label)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["duty.globe.earth"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["duty.globe.earth"].isSelected)
        XCTAssertEqual(app.state,.runningForeground)
        recordOrbit("orbit-stress",app)
        app.buttons["duty.globe.close"].tap()
        XCTAssertTrue(globe.waitForExistence(timeout: 12))
    }

    func testRecommendedHomeAndAccountChecks() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "today", "-recommendedDutyHome",
                               "-rails.testDomain", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let tomorrow = weekDay(1, in: app)
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 20))
        let third = weekDay(3, in: app)
        scrollToDutyControl(tomorrow, in: app)
        XCTAssertTrue(third.isHittable)
        XCTAssertLessThanOrEqual(third.frame.maxX, app.frame.maxX)
        XCTAssertEqual(tomorrow.frame.width, third.frame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(third.frame.width, 88)
        recordOrbit("home-recommended", app)
        tomorrow.tap()
        let bar = app.navigationBars["值班表"]
        XCTAssertTrue(bar.waitForExistence(timeout: 12))
        bar.buttons.firstMatch.tap()
        let settings = app.buttons["app.tab.设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let status = app.buttons["settings.duty.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        recordOrbit("permissions-and-sync", app)
        status.tap()
        let header = app.navigationBars["权限与数据状态"]
        XCTAssertTrue(header.waitForExistence(timeout: 12))
        recordOrbit("permissions-detail", app)
        header.buttons.firstMatch.tap()
        let audit = app.buttons["settings.duty.audit"]
        scrollToDutyControl(audit, in: app)
        audit.tap()
        XCTAssertTrue(app.navigationBars["七天提醒核对"].waitForExistence(timeout: 12))
        recordOrbit("audit-week", app)
    }

    private func weekDay(_ offset: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["today.week.\(offset)"].firstMatch
    }

    func testDutyRosterHorizon() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        recordOrbit("duty-home-restored", app)
        let more = app.buttons["today.cards.more"]
        scrollToDutyControl(more, in: app)
        XCTAssertFalse(weekDay(1, in: app).exists, "默认顺序不应重复置顶七天卡")
        more.tap()
        let tomorrow = weekDay(1, in: app)
        scrollToDutyControl(tomorrow, in: app)
        let second = weekDay(2, in: app)
        XCTAssertTrue(second.isHittable)
        XCTAssertGreaterThanOrEqual(tomorrow.frame.width, 84)
        XCTAssertGreaterThanOrEqual(tomorrow.frame.height, 110)
        XCTAssertGreaterThanOrEqual(second.frame.minX - tomorrow.frame.maxX, 10)
        XCTAssertEqual(second.frame.minY, tomorrow.frame.minY, accuracy: 1)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "today.week.1").count, 1)
        recordOrbit("duty-week-expanded", app)
        let today = weekDay(0, in: app)
        scrollToDutyControl(today, in: app)
        today.tap()
        XCTAssertTrue(app.navigationBars["值班表"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["today.mission.globe"].isHittable)
    }

    func testDutyWeekReorderScrollAndEdit() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let customize = app.buttons["today.cards.customize"]
        scrollToDutyControl(customize, in: app)
        customize.tap()
        let bar = app.navigationBars["今天页的卡片"]
        XCTAssertTrue(bar.waitForExistence(timeout: 8))
        // Recreate a personal layout with the seven-day strip first, without
        // changing the device's real order or creating a shift.
        let move = app.buttons["上移接下来 7 天"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 8))
        move.tap()
        move.tap()
        bar.buttons.firstMatch.tap()
        let tomorrow = weekDay(1, in: app)
        scrollToDutyControl(tomorrow, in: app)
        XCTAssertTrue(app.buttons["today.week.edit"].exists)
        recordOrbit("duty-week-personal", app)
        tomorrow.press(forDuration: 1.1)
        let edit = app.buttons["查看与编辑当天班次"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        edit.tap()
        let close = app.navigationBars.containing(.button, identifier: "关闭").firstMatch.buttons["关闭"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        scrollToDutyControl(tomorrow, in: app)
        let last = weekDay(7, in: app)
        for _ in 0..<4 {
            if last.isHittable && last.frame.maxX <= app.frame.maxX { break }
            let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            let y = tomorrow.frame.midY - app.frame.minY
            let start = origin.withOffset(CGVector(dx: app.frame.width * 0.82, dy: y))
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.18, dy: y)))
        }
        XCTAssertTrue(last.isHittable)
        recordOrbit("duty-week-last", app)
        last.tap()
        XCTAssertTrue(app.navigationBars["值班表"].waitForExistence(timeout: 10))
    }

    func testDutyWeekManagerReadOnly() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "manager", "-rails.testDomain", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let today = weekDay(0, in: app)
        scrollToDutyControl(today, in: app)
        XCTAssertFalse(app.buttons["today.week.edit"].exists)
        XCTAssertGreaterThanOrEqual(today.frame.width, 84)
        recordOrbit("duty-week-manager", app)
        today.tap()
        XCTAssertTrue(app.navigationBars["值班表"].waitForExistence(timeout: 10))
    }

    func testGlobeMapConsentAndPointSelection() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        app.buttons["today.mission.globe"].tap()
        let change = app.buttons["duty.globe.map"]
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        let detail = app.buttons["duty.globe.map.detail"]
        XCTAssertFalse(detail.exists)
        change.tap()
        let no = app.buttons["继续使用离线地球"]
        XCTAssertTrue(no.waitForExistence(timeout: 8))
        no.tap()
        XCTAssertFalse(detail.exists)
        change.tap()
        let yes = app.buttons["开启实景地图"]
        XCTAssertTrue(yes.waitForExistence(timeout: 8))
        yes.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        let map = app.descendants(matching: .any).matching(identifier: "duty.globe.map.canvas").firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.45)).press(forDuration: 1)
        XCTAssertTrue(app.buttons["duty.orbit.fromPin"].waitForExistence(timeout: 10))
        detail.tap()
        // Give MapKit time to draw over the placeholder. Tile quality is also reviewed from the attachment.
        let pending = app.descendants(matching: .any).matching(identifier: "duty.globe.map.loading").firstMatch
        if pending.waitForExistence(timeout: 2) {
            let stopped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: pending)
            _ = XCTWaiter.wait(for: [stopped], timeout: 15)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "orbit-local-map"
        shot.lifetime = .keepAlways
        add(shot)
        let pin = app.buttons["duty.orbit.fromPin"]
        let original = pin.label
        let views = app.descendants(matching:.any)
        let globe = views.matching(identifier:"duty.globe.earth.canvas").firstMatch
        let plane = views.matching(identifier:"duty.globe.flat.canvas").firstMatch
        for cycle in 0..<5 {
            app.buttons["duty.globe.earth"].tap()
            XCTAssertTrue(globe.exists || plane.exists)
            XCTAssertTrue(pin.exists)
            XCTAssertEqual(pin.label,original)
            XCTAssertFalse(detail.exists)
            if cycle == 4 { break }
            if cycle.isMultiple(of:2) {
                app.buttons["duty.globe.flat"].tap()
                XCTAssertTrue(plane.waitForExistence(timeout:5))
            }
            change.tap()
            XCTAssertTrue(map.waitForExistence(timeout:8))
            XCTAssertTrue(detail.waitForExistence(timeout:5))
            XCTAssertFalse(yes.exists)
            if cycle == 2 {
                XCUIDevice.shared.press(.home)
                app.activate()
                XCTAssertTrue(map.waitForExistence(timeout:10))
            }
            XCTAssertTrue(app.buttons["duty.orbit.fromPin"].exists)
        }
        XCTAssertEqual(app.state,.runningForeground)
        recordOrbit("orbit-after-switches",app)
        app.buttons["duty.globe.close"].tap()
        let open = app.buttons["today.mission.globe"]
        XCTAssertTrue(open.waitForExistence(timeout:10))
        open.tap()
        XCTAssertTrue(app.staticTexts["duty.globe.title"].waitForExistence(timeout:10))
        XCTAssertFalse(detail.exists)
    }

    func testDutyMissionTimelineSwapAndLocalQuestion() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        openPlannerFromDirectory("值班推演", app)
        XCTAssertTrue(app.navigationBars["值班推演"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["时间线"].waitForExistence(timeout: 10) && app.buttons["时间线"].isSelected)
        app.buttons["换班推演"].tap()
        XCTAssertTrue(app.buttons["换班推演"].isSelected)
        app.buttons["问班表"].tap()
        let prompt = app.buttons["下一班谁值班？"]
        scrollToDutyControl(prompt, in: app)
        prompt.tap()
        let answer = app.buttons["duty.planner.repeat"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "duty-plan-question"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func expandFolder(for name: String, in app: XCUIApplication) {
        let group: String
        switch name {
        case "交接稿", "交接班报告": group = "handover"
        case "数传执行", "发数传计划", "数传历史与词库": group = "transfer"
        case "全年统计", "年度总结", "历年统计": group = "annual"
        default: return
        }
        let toggle = app.buttons["duty.group." + group]
        scrollToDutyControl(toggle, in: app)
        if toggle.value as? String != "已展开" { toggle.tap() }
    }

    private func openPlannerFromDirectory(_ name: String, _ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["today.mission.plan"].exists)
        XCTAssertFalse(app.buttons["today.mission.handover"].exists)
        app.buttons["app.tab.设置"].tap()
        let directory = app.buttons["settings.duty.directory"]
        scrollToDutyControl(directory, in: app)
        directory.tap()
        XCTAssertTrue(app.navigationBars["全部功能"].waitForExistence(timeout: 10))
        expandFolder(for: name, in: app)
        let row = app.buttons["duty.feature." + name]
        scrollToDutyControl(row, in: app)
        row.tap()
    }

    func testDutyHandoverDirectEntry() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        openPlannerFromDirectory("交接稿", app)
        XCTAssertTrue(app.navigationBars["值班推演"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["交接稿"].firstMatch.isSelected)
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testExecutionAndArchiveRespectSourceAvailability() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let execution = app.buttons["today.sources.execution"]
        scrollToDutyControl(execution, in: app)
        XCTAssertTrue(execution.isHittable)
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "duty-sources"
        home.lifetime = .keepAlways
        add(home)
        execution.tap()
        let page = app.navigationBars["数传执行"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["导入数传计划"].exists)
        XCTAssertFalse(app.buttons["执行记录"].exists)
        page.buttons.firstMatch.tap()
        let tab = app.buttons["app.tab.统计"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let reports = app.buttons["stats.toolbar.reports"]
        XCTAssertTrue(reports.waitForExistence(timeout: 8))
        reports.tap()
        XCTAssertTrue(app.navigationBars["工作档案"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["duty.report.compose"].exists)
        XCTAssertFalse(app.buttons["duty.report.export"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "duty-report-access"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCalendarAndWeekRosterSwitching() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let calendar = app.buttons["app.tab.日历"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.tap()
        XCTAssertTrue(app.navigationBars["排班日历"].waitForExistence(timeout: 10))
        let first = XCTAttachment(screenshot: app.screenshot())
        first.name = "duty-calendar"
        first.lifetime = .keepAlways
        add(first)
        let tab = app.buttons["app.tab.值班表"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        XCTAssertTrue(app.navigationBars["值班表"].waitForExistence(timeout: 10))
        let monday = app.buttons["duty.roster.week.0"]
        let friday = app.buttons["duty.roster.week.4"]
        XCTAssertTrue(monday.waitForExistence(timeout: 8))
        monday.tap()
        XCTAssertTrue(monday.isSelected)
        friday.tap()
        XCTAssertTrue(friday.isSelected)
        XCTAssertFalse(monday.isSelected)
        let second = XCTAttachment(screenshot: app.screenshot())
        second.name = "duty-roster-week"
        second.lifetime = .keepAlways
        add(second)
        let selected = String(friday.label.prefix(10))
        XCTAssertEqual(selected.count, 10)
        calendar.tap()
        let header = app.descendants(matching: .any)["calendar.selected." + selected].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(friday.waitForExistence(timeout: 12))
        XCTAssertTrue(friday.isSelected)
    }

    func testMonitorStartsDisconnectedWithoutApprovedAccess() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let settings = app.buttons["app.tab.设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        let reminders = app.buttons["settings.reminders"]
        scrollToDutyControl(reminders, in: app)
        reminders.tap()
        let push = app.buttons["settings.duty.push"]
        scrollToDutyControl(push, in: app)
        push.tap()
        let locked = app.descendants(matching: .any).matching(identifier: "duty.push.locked").firstMatch
        XCTAssertTrue(locked.waitForExistence(timeout: 8))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.buttons["duty.push.enroll"].exists)
        app.navigationBars["后台异常推送"].buttons.firstMatch.tap()
        let monitor = app.buttons["settings.monitor"]
        scrollToDutyControl(monitor, in: app)
        monitor.tap()
        XCTAssertTrue(app.navigationBars["遥测异常提醒"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["duty.monitor.state"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["duty.monitor.state"].label, "未接入")
        XCTAssertFalse(app.buttons["duty.monitor.connect"].exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "duty-monitor-locked"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDeviceAndRecoveryFromDirectory() {
        review([("跨设备清单", "跨设备清单"), ("备份与恢复", "备份与恢复")]) { feature, app in
            if feature == "跨设备清单" {
                XCTAssertFalse(app.buttons["发送本机清单"].exists)
                XCTAssertFalse(app.buttons["接收另一台设备的清单"].exists)
            } else {
                XCTAssertTrue(app.buttons["backup.verifyOnly"].waitForExistence(timeout: 10))
            }
        }
    }

    func testTodayGamesVisibleWithoutScrolling() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let games = app.buttons["today.games"]
        XCTAssertTrue(games.waitForExistence(timeout: 8) && games.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(games.frame))
        games.tap()
        XCTAssertTrue(app.navigationBars["小游戏"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["arena.enter"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["games.tiles"].exists)
        XCTAssertFalse(app.buttons["app.tab.设置"].isHittable)
    }

    func testDepartmentHoursHiddenInDemo() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let entry = app.buttons["weekly.report.home"]
        scrollToDutyControl(entry, in: app)
        entry.tap()
        XCTAssertTrue(app.buttons["weekly.addWork"].waitForExistence(timeout: 10))
        let hours = NSPredicate(format: "label CONTAINS %@", "工时填报")
        XCTAssertFalse(app.descendants(matching: .any).matching(hours).firstMatch.exists)
        XCTAssertFalse(app.buttons["weekly.tools"].exists)
        XCTAssertFalse(app.buttons["hours.import"].exists)
        XCTAssertFalse(app.buttons["hours.history"].exists)
        assertNoLegacyPlanner(app)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "demo-attendance-hidden"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testLocalWeeklyBriefRequiresReviewBeforeExport() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let entry = app.buttons["weekly.report.home"]
        scrollToDutyControl(entry, in: app)
        entry.tap()
        let menu = app.buttons["工作台更多选项"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.tap()
        let open = app.buttons["weekly.brief"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        open.tap()
        let row = app.buttons["weekly.brief.row.101"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let draft = app.buttons["weekly.brief.draft"]
        XCTAssertFalse(draft.isEnabled)
        row.tap()
        XCTAssertTrue(draft.isEnabled)
        draft.tap()
        let confirm = app.switches["weekly.brief.confirm"].firstMatch
        scrollToDutyControl(confirm, in: app)
        let export = app.buttons["weekly.brief.export"]
        scrollToDutyControl(export, in: app)
        XCTAssertFalse(export.isEnabled)
        scrollToDutyControl(confirm, in: app)
        confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        scrollToDutyControl(export, in: app)
        XCTAssertTrue(export.isEnabled)
        export.tap()
        XCTAssertTrue(app.buttons["weekly.brief.pdf"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testDepartmentReportFromTodayWithoutLegacyPlanner() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let entry = app.buttons["weekly.report.home"]
        scrollToDutyControl(entry, in: app)
        XCTAssertFalse(app.buttons["weekly.report.shortcut"].exists)
        assertNoLegacyPlanner(app)
        entry.tap()
        checkReportDestinationAndClose(app)
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        let more = app.buttons["today.cards.more"]
        let today = app.buttons["app.tab.今天"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 8) && today.isHittable)
        // Validate the resting position after scroll deceleration, not a transient
        // bounce frame or a tab bar coordinate captured in the pop transition.
        for _ in 0..<4 {
            if more.exists && more.isHittable && more.frame.maxY + 8 < today.frame.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(more.exists && more.isHittable)
        XCTAssertLessThan(more.frame.maxY + 8, today.frame.minY)
        XCTAssertLessThan(app.buttons["today.cards.customize"].frame.maxY + 8, today.frame.minY)
        recordOrbit("duty-today-bottom", app)
        for value in ["已展开", "已收起"] {
            more.tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: more)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 12), .completed)
        }
        XCTAssertTrue(app.buttons["app.tab.今天"].isHittable)
    }

    private func assertNoLegacyPlanner(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["weekly.workbuddy.home"].exists)
        let legacy = NSPredicate(format: "label CONTAINS[c] %@", "WorkBuddy")
        XCTAssertFalse(app.descendants(matching: .any).matching(legacy).firstMatch.exists)
    }

    func testDepartmentReportFromSettingsDirectory() {
        let app = launchDutyForEntryReview()
        defer { app.terminate() }
        let settings = app.buttons["app.tab.设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let all = app.buttons["settings.duty.directory"]
        scrollToDutyControl(all, in: app)
        assertNoLegacyPlanner(app)
        all.tap()
        XCTAssertTrue(app.navigationBars["全部功能"].waitForExistence(timeout: 8))
        assertNoLegacyPlanner(app)
        let entry = app.buttons["duty.feature.部门周工作台"]
        scrollToDutyControl(entry, in: app)
        entry.tap()
        checkReportDestinationAndClose(app)
        XCTAssertTrue(app.navigationBars["全部功能"].waitForExistence(timeout: 8))
    }

    func testDepartmentNativeSignInDoesNotAdoptWorkBuddySession() {
        let app = launchDutyForEntryReview(login: true)
        defer { app.terminate() }
        let weekly = app.buttons["weekly.report.home"]
        scrollToDutyControl(weekly, in: app)
        weekly.tap()
        XCTAssertTrue(app.textFields["department.username"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.secureTextFields["department.password"].exists)
        XCTAssertTrue(app.buttons["department.submit"].exists)
        XCTAssertFalse(app.buttons["department.submit"].isEnabled)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["weekly.addWork"].exists)
    }

    private func launchDutyForEntryReview(login: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-rails.testDomain", UUID().uuidString]
        if login { app.launchArguments.append("-departmentLoginReview") }
        app.launch()
        let duty = app.buttons["workspace.home.onDuty"]
        XCTAssertTrue(duty.waitForExistence(timeout: 12))
        duty.tap()
        XCTAssertTrue(app.buttons["today.toolbar.plan"].waitForExistence(timeout: 12))
        return app
    }

    private func checkReportDestinationAndClose(_ app: XCUIApplication) {
        let report = app.navigationBars["部门周工作台"]
        XCTAssertTrue(report.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["weekly.addWork"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.navigationBars["WorkBuddy 记录"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.otherElements["weekly.report.browser"].exists)
        let add = app.buttons["weekly.addWork"]
        add.tap()
        XCTAssertTrue(app.buttons["weekly.work.save"].waitForExistence(timeout: 6))
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        let back = report.buttons.matching(NSPredicate(
            format: "identifier == 'BackButton' OR label == '返回' OR label == 'Back' OR label CONTAINS '全部功能' OR label == '今天'"
        )).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8) && back.isHittable)
        back.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: report)
        wait(for: [closed], timeout: 18)
        XCTAssertFalse(app.buttons["weekly.addWork"].exists)
    }

    func testStatisticsAndWorkPagesFromSettingsDirectory() {
        review([
            ("工作量", "工作量统计"), ("全年统计", "全年统计"), ("年度总结", "年度总结"),
            ("历年统计", "历年统计"), ("均衡分析", "工作量均衡"), ("数据核对", "数据核对"),
            ("发数传计划", "发数传计划"), ("工作留痕", "工作留痕"), ("各组工作内容", "各组工作内容"), ("网站公告", "网站公告")
        ])
    }

    func testPreferencesAndHelpPagesFromSettingsDirectory() {
        review([
            ("小游戏", "小游戏"), ("规则说明", "规则说明"), ("自检与诊断", "自检与诊断"),
            ("自动同步设置向导", "自动同步设置"), ("身份", "身份"), ("备份与恢复", "备份与恢复"),
            ("今天页的卡片", "今天页的卡片")
        ])
    }

    func testMemberRowsAndHolidaySummaryFromDirectory() {
        review([("搜索成员", "搜索成员"), ("节假日值班", "节假日值班")]) { feature, app in
            if feature == "搜索成员" {
                let member = app.buttons.matching(identifier: "duty.member.row").firstMatch
                XCTAssertTrue(member.waitForExistence(timeout: 6))
                XCTAssertFalse(member.label.contains("点击查看排班与共同休息日"))
            } else {
                let empty = app.staticTexts["暂无节假日排班"]
                let row = app.descendants(matching: .any).matching(identifier: "duty.holiday.row").firstMatch
                XCTAssertTrue(empty.exists || row.exists, "应显示节假日排班或明确的空状态")
            }
        }
    }

    private func review(_ routes: [(String, String)], verify: ((String, XCUIApplication) -> Void)? = nil) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        defer { app.terminate() }
        let duty = app.buttons["workspace.home.onDuty"]
        XCTAssertTrue(duty.waitForExistence(timeout: 12))
        duty.tap()
        let settings = app.buttons["app.tab.设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let all = app.buttons["settings.duty.directory"]
        scrollToDutyControl(all, in: app)
        all.tap()
        let directory = app.navigationBars["全部功能"]
        XCTAssertTrue(directory.waitForExistence(timeout: 8))

        for (feature, destination) in routes {
            XCTContext.runActivity(named: "全部功能 › " + feature) { activity in
                expandFolder(for: feature, in: app)
                let row = app.buttons["duty.feature." + feature]
                scrollToDutyControl(row, in: app)
                row.tap()
                let page = app.navigationBars[destination]
                XCTAssertTrue(page.waitForExistence(timeout: 8), feature)
                verify?(feature, app)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "duty-page-" + feature
                shot.lifetime = .keepAlways
                activity.add(shot)
                XCTAssertFalse(settings.isHittable)
                let back = page.buttons.matching(NSPredicate(
                    format: "identifier == 'BackButton' OR label CONTAINS '全部功能' OR label == '返回' OR label == 'Back'"
                )).firstMatch
                XCTAssertTrue(back.waitForExistence(timeout: 4) && back.isHittable, "没有返回全部功能的导航按钮：\(feature)")
                back.tap()
                XCTAssertTrue(directory.waitForExistence(timeout: 8))
            }
        }
    }


}

/// Native hit testing includes partly visible rows. Bring their centers clear of navigation and search chrome.
func scrollToDutyControl(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let screen = app.frame
    // Unlike XCUIElement.isHittable, check the entire tap target against the
    // actual tab strip. It occupies two rows at accessibility text sizes.
    let tab = app.buttons["app.tab.今天"].firstMatch
    let tabTop = tab.exists && tab.isHittable ? tab.frame.minY - 8 : screen.maxY - 44
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    for _ in 0..<30 {
        if element.exists {
            let frame = element.frame
            if element.isHittable && frame.midY > screen.minY + 100 && frame.midY + min(frame.height / 2, 55) < tabTop {
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let searchOverRow = app.searchFields.allElementsBoundByIndex.contains {
                    $0.isHittable && $0.frame.contains(center)
                }
                if !searchOverRow { return }
            }
            if !frame.isEmpty && frame.midY < screen.minY + 100 {
                end.press(forDuration: 0.05, thenDragTo: start)
                continue
            }
        }
        start.press(forDuration: 0.05, thenDragTo: end)
    }
    XCTFail("无法把控件滚动到可见内容区：\(element.description)", file: file, line: line)
}
