import XCTest

/// Uses a unique ledger and notification-test namespace. These tests exercise
/// app behavior with a controlled center; the explicitly named native test
/// separately verifies the real iOS notification center on a dedicated simulator.
final class DailyNotificationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// Run separately on a dedicated simulator. It uses the real native center,
    /// never submits an immediate/test notification, and cancels its reminders.
    @MainActor
    func testNativePermissionSchedulingAndCancellation() {
        let monitor = addUIInterruptionMonitor(withDescription: "Allow local notification permission") { alert in
            for title in ["允许", "Allow"] {
                let allow = alert.buttons[title]
                if allow.exists {
                    allow.tap()
                    return true
                }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(monitor) }
        let app = launchIsolatedApp(nativeCenter: true)
        defer { finishNativeTestWithRemindersOff(app) }
        openNotificationSettings(app)
        assertToggle(app, enabled: false)
        assertRow(app, id: "dailyNotificationPendingCount", contains: "0 次")
        let enable = app.switches["dailyNotificationEnabled"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: enable)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
        enable.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["允许", "Allow"])).firstMatch
            XCTAssertTrue(allow.waitForExistence(timeout: 3), alert.debugDescription)
            allow.tap()
        } else {
            // If authorization was already granted on this test-only simulator,
            // there is no dialog. This interaction also activates the monitor
            // on OS versions exposing the alert outside SpringBoard's tree.
            app.navigationBars["每日提醒"].tap()
        }
        assertToggle(app, enabled: true)
        assertRow(app, id: "dailyNotificationPermission", contains: "已允许")
        assertSchedule(app)
        assertRow(app, id: "dailyNotificationPendingCount", contains: "45 次")
        refreshNotificationState(app)
        assertSchedule(app)
        assertRow(app, id: "dailyNotificationPendingCount", contains: "45 次")
        attach(app, name: "Stage28 native permission and forty-five pending requests")

        setToggle(app, enabled: false)
        XCTAssertTrue(app.staticTexts["每日提醒已关闭"].waitForExistence(timeout: 5))
        refreshNotificationState(app)
        assertRow(app, id: "dailyNotificationPendingCount", contains: "0 次")
        XCTAssertFalse(app.staticTexts["dailyNotificationSchedule"].exists)
        app.terminate()
        app.launch()
        openNotificationSettings(app)
        assertToggle(app, enabled: false)
        assertRow(app, id: "dailyNotificationPendingCount", contains: "0 次")
        attach(app, name: "Stage28 native cancellation persists after relaunch")
    }

    @MainActor
    func testDefaultEnableChangeTimeDisableAndRelaunch() {
        let app = launchIsolatedApp()
        openNotificationSettings(app)
        assertToggle(app, enabled: false)
        assertRow(app, id: "dailyNotificationSavedTime", contains: "08:00")
        XCTAssertFalse(app.staticTexts["dailyNotificationSchedule"].exists)

        setToggle(app, enabled: true)
        assertRow(app, id: "dailyNotificationPermission", contains: "已允许")
        assertSchedule(app)
        changeTimeTo0915(app)
        app.buttons["dailyNotificationSaveTime"].tap()
        assertRow(app, id: "dailyNotificationSavedTime", contains: "09:15")
        assertSchedule(app)
        attach(app, name: "Stage28 configured daily reminders")

        app.terminate()
        app.launch()
        openNotificationSettings(app)
        assertToggle(app, enabled: true)
        assertRow(app, id: "dailyNotificationSavedTime", contains: "09:15")
        setToggle(app, enabled: false)
        XCTAssertTrue(app.staticTexts["每日提醒已关闭"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["dailyNotificationSchedule"].exists)
        app.terminate()
        app.launch()
        openNotificationSettings(app)
        assertToggle(app, enabled: false)
        assertRow(app, id: "dailyNotificationSavedTime", contains: "09:15")
        XCTAssertFalse(app.staticTexts["dailyNotificationSchedule"].exists)
    }

    @MainActor
    func testDeniedPermissionDoesNotScheduleOrBlockSavingOriginal() {
        let app = launchIsolatedApp(permission: "denied")
        openNotificationSettings(app)
        setToggle(app, enabled: true)
        assertRow(app, id: "dailyNotificationPermission", contains: "未授权")
        XCTAssertTrue(app.staticTexts["尚未安排提醒；本地记账不受影响。"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["dailyNotificationSchedule"].exists)
        attach(app, name: "Stage28 denied permission")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["简记"].waitForExistence(timeout: 5))
        let input = app.descendants(matching: .any).matching(identifier: "transactionInput").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("通知拒绝后仍可保存原文")
        let done = app.buttons["完成"]
        if done.exists && done.isHittable { done.tap() }
        app.buttons["rawEntrySave"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "rawEntrySaveSuccess").firstMatch
            .waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.tapHomeHistory()
        XCTAssertTrue(app.staticTexts["通知拒绝后仍可保存原文"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOpeningReminderShowsUnfinishedWorkWithoutPartialAmount() {
        let app = launchIsolatedApp(fixture: "unfinished", opensReport: true)
        XCTAssertTrue(app.navigationBars["昨天的记录"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["dailyReportDate"].label, yesterdayTitle())
        XCTAssertEqual(app.staticTexts["dailyReportStatus"].label, "有未完成记录，请转录或确认")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "dailyReportExpenseAmount").firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "dailyReportExpenseCount").firstMatch.exists)
        attach(app, name: "Stage28 unfinished yesterday")
        app.buttons["dailyReportHistory"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["昨天的记录"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["dailyReportStatus"].label, "有未完成记录，请转录或确认")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "dailyReportExpenseAmount").firstMatch.exists)
    }

    @MainActor
    func testOpeningReminderShowsApprovedRMBAndUnspecifiedSpendingAfterRelaunch() {
        let app = launchIsolatedApp(fixture: "complete", opensReport: true)
        for pass in 0..<2 {
            XCTAssertTrue(app.navigationBars["昨天的记录"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["dailyReportDate"].label, yesterdayTitle())
            XCTAssertEqual(app.staticTexts["dailyReportStatus"].label, "昨天已入账的个人支出")
            assertRow(app, id: "dailyReportExpenseCount", contains: "2 笔")
            assertRow(app, id: "dailyReportExpenseAmount", contains: "SGD 7.80")
            if pass == 0 {
                attach(app, name: "Stage28 fresh approved spending")
                app.terminate()
                app.launch()
            }
        }
    }

    @MainActor
    private func launchIsolatedApp(permission: String? = nil, fixture: String? = nil,
                                   opensReport: Bool = false, nativeCenter: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG",
                               "-stage14-account-test", "-stage28-notification-test"]
        if opensReport { app.launchArguments.append("-stage28-open-report") }
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["STAGE28_NOTIFICATION_ID"] = UUID().uuidString
        if let permission { app.launchEnvironment["STAGE28_PERMISSION"] = permission }
        if let fixture { app.launchEnvironment["STAGE28_REPORT_FIXTURE"] = fixture }
        if nativeCenter { app.launchEnvironment["STAGE28_NATIVE_CENTER"] = "1" }
        app.launch()
        return app
    }

    @MainActor
    private func openNotificationSettings(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars.buttons["设置"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["设置"].tap()
        let link = app.buttons["dailyNotificationSettingsLink"]
        // 3.0: the 所在地 section sits above, so the link may start below the fold.
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        for _ in 0..<3 where !(link.exists && link.isHittable) { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.navigationBars["每日提醒"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["dailyNotificationEnabled"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func setToggle(_ app: XCUIApplication, enabled: Bool) {
        let toggle = app.switches["dailyNotificationEnabled"]
        for _ in 0..<3 {
            if toggle.isHittable && toggle.frame.minY > app.navigationBars.firstMatch.frame.maxY { break }
            app.swipeDown()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        if (toggle.value as? String == "1") != enabled {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        assertToggle(app, enabled: enabled)
    }

    @MainActor
    private func assertToggle(_ app: XCUIApplication, enabled: Bool) {
        let toggle = app.switches["dailyNotificationEnabled"]
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }

    @MainActor
    private func assertSchedule(_ app: XCUIApplication) {
        let row = app.staticTexts["dailyNotificationSchedule"]
        for _ in 0..<3 {
            if row.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("已安排 45 次提醒"), row.label)
    }

    @MainActor
    private func refreshNotificationState(_ app: XCUIApplication) {
        let refresh = app.buttons["重新核对通知"]
        for _ in 0..<4 {
            if refresh.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        refresh.tap()
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: refresh)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 5), .completed)
    }

    @MainActor
    private func finishNativeTestWithRemindersOff(_ app: XCUIApplication) {
        guard app.state == .runningForeground, app.navigationBars["每日提醒"].exists else { return }
        let toggle = app.switches["dailyNotificationEnabled"]
        guard toggle.exists, toggle.value as? String == "1" else { return }
        for _ in 0..<4 {
            if toggle.isHittable && toggle.frame.minY > app.navigationBars.firstMatch.frame.maxY { break }
            app.swipeDown()
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: toggle)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, toggle.isHittable else { return }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let off = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '0'"), object: toggle)
        _ = XCTWaiter.wait(for: [off], timeout: 5)
    }

    @MainActor
    private func assertRow(_ app: XCUIApplication, id: String, contains text: String) {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<3 {
            if row.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }

    @MainActor
    private func changeTimeTo0915(_ app: XCUIApplication) {
        let picker = app.datePickers["dailyNotificationTime"]
        for _ in 0..<4 {
            if picker.isHittable && picker.frame.minY > app.navigationBars.firstMatch.frame.maxY { break }
            app.swipeDown()
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        let wheels = app.pickerWheels.allElementsBoundByIndex
        guard wheels.count >= 2 else {
            XCTFail("时间选择器未显示小时和分钟")
            return
        }
        adjust(wheels[0], number: 9)
        adjust(wheels[1], number: 15)
        app.navigationBars["每日提醒"].tap()
    }

    @MainActor
    private func adjust(_ wheel: XCUIElement, number: Int) {
        // The wheel's accessibility value includes a localized unit ("08点"),
        // but its selectable values are the plain two-digit strings "00"..."23".
        wheel.adjust(toPickerWheelValue: String(format: "%02d", number))
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func yesterdayTitle() -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter.string(from: day)
    }
}
