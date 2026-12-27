import XCTest

/// Beta 版聊天界面 阶段 1：切换界面、发送、转录、改一笔、同意、撤销、四个入口。
final class ReleaseChatUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(beta: Bool = true, extra: [String] = [], english: Bool = false,
                        environment: [String: String] = [:]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage22-transcription-test"]
            + (english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"]
                       : ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"])
            + extra + (beta ? ["-stage-beta-interface"] : [])
        app.launchEnvironment = environment
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func input(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["chatInput"].firstMatch
    }

    @MainActor
    private func send(_ text: String, in app: XCUIApplication) {
        XCTAssertTrue(input(app).waitForExistence(timeout: 10))
        input(app).tap()
        input(app).typeText(text)
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwitchingStaysInSettingsBothWays() {
        let app = launch(beta: false)
        XCTAssertTrue(app.buttons["toolbar-settings"].waitForExistence(timeout: 15))
        app.buttons["toolbar-settings"].tap()
        let beta = app.buttons["interface-beta"], classic = app.buttons["interface-classic"]
        XCTAssertTrue(beta.waitForExistence(timeout: 5))
        XCTAssertTrue(classic.isSelected)
        attach(app, "settings classic")
        beta.tap()
        XCTAssertTrue(app.buttons["chatTab-settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chatTab-settings"].isSelected)
        XCTAssertTrue(beta.isSelected)
        attach(app, "settings beta")
        classic.tap()
        XCTAssertTrue(app.buttons["chatTab-settings"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["设置"].exists)
        XCTAssertTrue(classic.isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["homeTitle"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSendTranscribeCorrectAgreeAndUndo() {
        let app = launch()
        XCTAssertTrue(input(app).waitForExistence(timeout: 15))
        attach(app, "1 empty")
        send("中午鸡饭 5.8，饮料 2", in: app)
        XCTAssertFalse(app.buttons["chatTab-ledger"].exists, "The entries fold away while typing.")
        attach(app, "2 typing")
        app.buttons["chatTranscribe"].tap()

        let title = app.staticTexts["chatCardTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "一共 2 笔，对吗？")
        attach(app, "3 card")

        app.buttons["chatDisagree"].tap()
        XCTAssertEqual(title.label, "哪一笔不对？点它")
        app.buttons.matching(identifier: "chatCandidate").firstMatch.tap()
        XCTAssertEqual(title.label, "改哪里？")
        app.buttons["chatFix-category"].tap()
        XCTAssertTrue(app.buttons["食材"].waitForExistence(timeout: 3))
        attach(app, "4 fix category")
        app.buttons["食材"].tap()
        app.buttons["chatFix-amount"].tap()
        input(app).typeText("9.5")
        attach(app, "5 fix amount")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'chatCandidate' AND label CONTAINS '9.50' AND label CONTAINS '食材'"))
            .firstMatch.waitForExistence(timeout: 5))
        app.buttons["chatFixDone"].tap()

        app.buttons["chatAgree"].tap()
        XCTAssertTrue(app.staticTexts["已记 2 笔"].waitForExistence(timeout: 5)
            || app.descendants(matching: .any)["chatPosted"].exists)
        attach(app, "6 posted")
        app.buttons["chatUndo"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.buttons["chatAgree"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))

        app.buttons["chatTab-ledger"].tap()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        if !rows.firstMatch.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        attach(app, "7 ledger")
        XCTAssertEqual(rows.count, 2)
        app.buttons["chatTab-accounts"].tap()
        attach(app, "8 accounts")
        app.buttons["chatTab-record"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testFailureStaysSolidAndANewNoteLeavesBlueToAgree() {
        let app = launch(environment: ["STAGE22_DELAY_SECONDS": "3"])
        send("Stage22 网络失败", in: app)
        send("超市 23.4", in: app)
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatTranscribing"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["chatStop"].exists)
        attach(app, "transcribing")
        XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["chatFailure"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["chatTranscribe"].label, "转录 1 条")
        attach(app, "failure and card")
    }

    /// Old notes come in pages while scrolling up; the newest is shown first.
    @MainActor
    func testOldNotesLoadWhileScrollingUp() {
        let app = launch(environment: ["STAGE_CHAT_OLD_NOTES": "100"])
        XCTAssertTrue(app.staticTexts["旧记录 100"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["旧记录 100"].isHittable)
        attach(app, "old newest")
        for _ in 0..<40 where !app.staticTexts["旧记录 1"].exists { app.swipeDown(velocity: 4000) }
        XCTAssertTrue(app.staticTexts["旧记录 1"].waitForExistence(timeout: 5))
        attach(app, "old oldest")
        // Sending returns to the end.
        send("奶茶 4.5", in: app)
        XCTAssertTrue(app.staticTexts["奶茶 4.5"].isHittable)
    }

    /// Accounts to choose from, in English and at the largest text size.
    @MainActor
    func testAccountChoicesEnglishAndLargestText() {
        for large in [false, true] {
            let app = launch(extra: ["-stage-demo-recording"]
                             + (large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
                             english: true)
            send("Chicken rice 5.8", in: app)
            attach(app, large ? "large typing" : "english typing")
            app.buttons["chatTranscribe"].tap()
            XCTAssertTrue(app.buttons["chatDisagree"].waitForExistence(timeout: 10))
            app.swipeUp()
            attach(app, large ? "large card" : "english card")
            if !large {
                app.buttons["chatDisagree"].tap()
                app.buttons.matching(identifier: "chatCandidate").firstMatch.tap()
                app.buttons["chatFix-account"].tap()
                app.buttons["DBS Debit"].tap()
                app.buttons["chatFix-account"].tap()
                XCTAssertTrue(app.buttons["DBS Debit"].isSelected)
                attach(app, "english account")
                app.buttons["chatFixDone"].tap()
            }
            app.buttons["chatAgree"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
            attach(app, large ? "large posted" : "english posted")
            app.terminate()
        }
    }

    @MainActor
    func testDailyReportLeadsToTheChat() {
        let app = launch(extra: ["-stage28-notification-test", "-stage28-open-report"],
                         environment: ["STAGE28_REPORT_FIXTURE": "complete",
                                       "STAGE28_NOTIFICATION_ID": UUID().uuidString])
        let open = app.buttons["dailyReportChat"]
        for _ in 0..<3 where !open.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertFalse(app.buttons["dailyReportHistory"].exists)
        open.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout: 5))
        XCTAssertTrue(input(app).isHittable)
    }
}
