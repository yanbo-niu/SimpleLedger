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
        // Typed before the keyboard is up, the first character can get lost.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input(app).typeText(text)
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
    }

    /// 「转录 N 条」, then 用 API 转录.
    @MainActor
    private func transcribeWithAPI(_ app: XCUIApplication) {
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 5))
        app.buttons["chatWay-api"].tap()
    }

    /// 删掉 in the card asks in the middle of the screen, once cancelled.
    @MainActor
    func testRemovingARecordAsksInTheMiddle() {
        let app = launch()
        send("鸡饭 5.8", in: app)
        transcribeWithAPI(app)
        XCTAssertTrue(app.buttons["chatDisagree"].waitForExistence(timeout: 10))
        app.buttons["chatDisagree"].tap()
        let records = app.buttons.matching(identifier: "chatCandidate")
        let count = records.count
        records.firstMatch.tap()
        app.buttons["chatFixRemove"].tap()
        let alert = app.alerts["删掉这一笔？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertEqual(alert.frame.midX, app.frame.midX, accuracy: 2)
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, "remove asked")
        alert.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(records.count, count)
        app.buttons["chatFixRemove"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["删掉"].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(records.count, count - 1)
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
        XCTAssertTrue(app.tabBars.buttons["设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["设置"].isSelected)
        XCTAssertTrue(beta.isSelected)
        attach(app, "settings beta")
        classic.tap()
        XCTAssertTrue(app.tabBars.buttons["设置"].waitForNonExistence(timeout: 5))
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
        XCTAssertFalse(app.tabBars.buttons["账本"].isHittable, "The keyboard covers the entries.")
        attach(app, "2 typing")
        transcribeWithAPI(app)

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

        app.tabBars.buttons["账本"].tap()
        let rows = app.descendants(matching: .any).matching(identifier: "savedTransactionRow")
        if !rows.firstMatch.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        attach(app, "7 ledger")
        XCTAssertEqual(rows.count, 2)
        app.tabBars.buttons["账户"].tap()
        attach(app, "8 accounts")
        app.tabBars.buttons["记录"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testFailureStaysSolidAndANewNoteLeavesBlueToAgree() {
        let app = launch(environment: ["STAGE22_DELAY_SECONDS": "3"])
        send("Stage22 网络失败", in: app)
        send("超市 23.4", in: app)
        transcribeWithAPI(app)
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
        // 更早的记录 is gone once everything is read.
        XCTAssertFalse(app.descendants(matching: .any)["chatOlder"].exists)
        // Sending returns to the end.
        send("奶茶 4.5", in: app)
        XCTAssertTrue(app.staticTexts["奶茶 4.5"].isHittable)
    }

    /// What is on screen follows the finger while an older page is added above.
    @MainActor
    func testAddingOlderNotesDoesNotMoveTheScreen() {
        // The page before 21 is read while dragging through the notes above it.
        let app = launch(environment: ["STAGE_CHAT_OLD_NOTES": "60"])
        XCTAssertTrue(app.staticTexts["旧记录 60"].waitForExistence(timeout: 30))
        let window = app.windows.firstMatch
        func topNote() -> XCUIElement? {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '旧记录 '")).allElementsBoundByIndex
                .first { $0.frame.minY > 130 && $0.frame.minY < 330 }
        }
        func number(_ label: String) -> Int { Int(label.split(separator: " ").last ?? "") ?? 0 }
        for _ in 0..<12 where (topNote().map { number($0.label) } ?? 60) > 36 { app.swipeDown() }
        XCTAssertFalse(app.staticTexts["旧记录 20"].exists)

        var usual: CGFloat?, last = 60
        for _ in 0..<20 where last > 17 {
            guard let row = topNote() else { return XCTFail("No note near the top.") }
            let label = row.label, before = row.frame.minY
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.65)),
                       withVelocity: 250, thenHoldForDuration: 1) // Held still, so it does not glide on.
            let moved = app.staticTexts[label].frame.minY - before
            XCTAssertEqual(moved, usual ?? moved, accuracy: 10, label)
            usual = usual ?? moved
            last = number(label)
        }
        XCTAssertLessThanOrEqual(last, 17)
    }

    /// The system bar: a held finger slides from entry to entry, and a page
    /// is where it was left.
    @MainActor
    func testSlidingAlongTheEntriesAndComingBack() {
        let app = launch(environment: ["STAGE_CHAT_OLD_NOTES": "60"])
        XCTAssertTrue(app.staticTexts["旧记录 60"].waitForExistence(timeout: 30))
        app.swipeDown()
        app.swipeDown()
        Thread.sleep(forTimeInterval: 2)
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '旧记录 '")).allElementsBoundByIndex
            .first { $0.frame.minY > 200 && $0.frame.minY < 500 }
        guard let row else { return XCTFail("No note on screen.") }
        let label = row.label, place = row.frame.minY
        XCTAssertNotEqual(label, "旧记录 60")

        let entries = app.tabBars.buttons
        entries["记录"].press(forDuration: 0.3, thenDragTo: entries["账户"], withVelocity: 200, thenHoldForDuration: 0.3)
        XCTAssertTrue(entries["账户"].isSelected)
        entries["账户"].press(forDuration: 0.3, thenDragTo: entries["记录"], withVelocity: 200, thenHoldForDuration: 0.3)
        XCTAssertTrue(entries["记录"].isSelected)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.staticTexts[label].frame.minY, place, accuracy: 2)
    }

    /// Accounts to choose from, in English and at the largest text size.
    @MainActor
    func testAccountChoicesEnglishAndLargestText() {
        for large in [false, true] {
            let app = launch(extra: ["-stage-demo-recording", "-stage-no-timecode"]
                             + (large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
                             english: true)
            send("Chicken rice 5.8", in: app)
            attach(app, large ? "large typing" : "english typing")
            transcribeWithAPI(app)
            // The stand-in result names no account: asked once per record.
            for _ in 0..<2 {
                XCTAssertTrue(app.staticTexts["chatQuestion"].waitForExistence(timeout: 10))
                attach(app, large ? "large question" : "english question")
                let question = app.staticTexts["chatQuestion"].label
                app.buttons["DBS Debit"].tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'chatQuestion' AND label == %@", question))
                    .firstMatch.waitForNonExistence(timeout: 5))
            }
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

    /// Amount typed, account typed, an account chosen; closed and opened
    /// again in between; a record made with 「＋」 stays in the chat.
    @MainActor
    func testQuestionsOneByOneSurviveARestart() {
        let app = launch(extra: ["-stage-demo-recording", "-stage-no-timecode"])
        send("Stage22 缺金额", in: app)
        transcribeWithAPI(app)
        let question = app.staticTexts["chatQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        XCTAssertTrue(question.label.hasSuffix("花了多少？"), question.label)
        XCTAssertFalse(app.staticTexts["chatCardTitle"].exists)
        attach(app, "ask amount")
        input(app).tap()
        input(app).typeText("0")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts["chatQuestionHint"].waitForExistence(timeout: 5))
        attach(app, "ask unclear")
        input(app).typeText(XCUIKeyboardKey.delete.rawValue + "48")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'chatQuestion' AND label ENDSWITH '用什么付的？'"))
            .firstMatch.waitForExistence(timeout: 5))
        attach(app, "ask account")

        app.terminate()
        app.launch()
        XCTAssertTrue(question.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["48"].exists)
        app.buttons["DBS Debit"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'chatQuestion' AND label CONTAINS '饮料'"))
            .firstMatch.waitForExistence(timeout: 5))
        app.buttons["未指定"].tap()
        let title = app.staticTexts["chatCardTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "一共 2 笔，对吗？")
        Thread.sleep(forTimeInterval: 1)
        attach(app, "answered card")
        app.buttons["chatAgree"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))

        app.buttons["chatManualEntry"].tap()
        let amount = app.textFields["manualAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("3.3")
        let name = app.descendants(matching: .any)["manualDescription"].firstMatch
        name.tap()
        name.typeText("Bus")
        app.buttons["manualSave"].tap()
        XCTAssertTrue(app.staticTexts["已记 1 笔"].waitForExistence(timeout: 5)
            || app.descendants(matching: .any).matching(identifier: "chatPosted").count == 2)
        Thread.sleep(forTimeInterval: 1)
        attach(app, "posted and by hand")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["chatPosted"].waitForExistence(timeout: 15)
            || app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chatPosted").count, 2)
        XCTAssertFalse(question.exists)
    }

    /// 用外部 AI 转录: copy, paste the answer, agree. The stand-in clipboard
    /// "gets" the answer a second after the prompt was copied.
    @MainActor
    func testAnswerOfAnotherAIBecomesTheCard() {
        let app = launch(extra: ["-stage32-clipboard-return",
                                 "Here:\\nsource_id,type,amount,content\\n{NOTE},expense,9.5,鸡饭"])
        send("中午鸡饭 9.5", in: app)
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.staticTexts["这 1 条怎么转录？"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        attach(app, "ask")
        XCTAssertFalse(app.buttons["chatTranscribe"].exists)
        app.buttons["chatWay-later"].tap()
        XCTAssertTrue(app.buttons["chatTranscribe"].waitForExistence(timeout: 5))
        app.buttons["chatTranscribe"].tap()
        XCTAssertTrue(app.buttons["chatWay-otherAI"].waitForExistence(timeout: 5))
        app.buttons["chatWay-otherAI"].tap()
        XCTAssertTrue(app.staticTexts["提示词已经复制好了。"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chatTranscribe"].exists)
        Thread.sleep(forTimeInterval: 1.5)
        attach(app, "copied")
        app.buttons["chatPaste"].tap()
        XCTAssertTrue(app.staticTexts["chatCardTitle"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'source_id'")).firstMatch.exists)
        Thread.sleep(forTimeInterval: 1)
        attach(app, "answer card")
        app.buttons["chatAgree"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
        attach(app, "answer posted")
    }

    /// The system's own paste button and the real (simulator) clipboard.
    @MainActor
    func testSystemPasteButtonAndAnUnreadableAnswer() {
        let app = launch()
        send("中午鸡饭 9.5", in: app)
        app.buttons["chatTranscribe"].tap()
        app.buttons["chatWay-otherAI"].tap()
        XCTAssertTrue(app.staticTexts["提示词已经复制好了。"].waitForExistence(timeout: 5))
        let paste = app.buttons["粘贴"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        attach(app, "system paste")
        paste.tap()
        XCTAssertTrue(app.staticTexts["这还是提示词，什么都没记。"].waitForExistence(timeout: 5))
        UIPasteboard.general.string = "好的，这是你要的账目整理，请问还需要别的吗"
        app.buttons["粘贴"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["这段里找不到账目，什么都没记。"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        attach(app, "unreadable")
        UIPasteboard.general.string = "source_id,type,amount,content\nN000000,expense,9.5,鸡饭"
        app.buttons["粘贴"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["没有加入任何记录"].waitForExistence(timeout: 5))
        attach(app, "nothing added")
        XCTAssertEqual(app.buttons["chatTranscribe"].label, "转录 1 条")
    }

    @MainActor
    func testWithoutAKeyTheChatLeadsToSettings() {
        let app = launch(extra: ["-stage-chat-no-key"])
        send("中午鸡饭 9.5", in: app)
        transcribeWithAPI(app)
        XCTAssertTrue(app.buttons["chatOpenSettings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["chatFailure"].exists)
        attach(app, "no key")
        app.buttons["chatOpenSettings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAskingInEnglishAndLargestText() {
        for large in [false, true] {
            let app = launch(extra: ["-stage32-clipboard-return", "x"]
                             + (large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []),
                             english: true)
            send("Chicken rice 5.8", in: app)
            app.buttons["chatTranscribe"].tap()
            XCTAssertTrue(app.buttons["chatWay-otherAI"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1)
            attach(app, large ? "large ask" : "english ask")
            app.buttons["chatWay-otherAI"].tap()
            XCTAssertTrue(app.buttons["chatPaste"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.5)
            attach(app, large ? "large copied" : "english copied")
            app.buttons["chatPaste"].tap()
            Thread.sleep(forTimeInterval: 1)
            attach(app, large ? "large unreadable" : "english unreadable")
            app.terminate()
        }
    }

    // MARK: Long press

    @MainActor
    private func longPress(_ text: String, _ action: String, in app: XCUIApplication, shot: String? = nil) {
        let bubble = app.staticTexts.matching(NSPredicate(format: "identifier == 'chatBubble' AND label == %@", text)).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
        bubble.press(forDuration: 0.9)
        let button = app.buttons["chatMenu-\(action)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), action)
        if let shot {
            Thread.sleep(forTimeInterval: 1)
            attach(app, shot)
        }
        button.tap()
    }

    /// The input sits on the keyboard, which covers the four entries.
    @MainActor
    private func assertKeyboardIsUp(_ app: XCUIApplication) {
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.tabBars.buttons["账本"].isHittable)
        XCTAssertLessThan(input(app).frame.maxY, app.windows.firstMatch.frame.height * 0.75)
    }

    /// Before transcribing: edit, reply, delete. Afterwards: reply only.
    @MainActor
    func testLongPressBeforeAndAfterTranscribing() {
        let app = launch()
        send("中午鸡饭 5.8，饮料 2", in: app)
        longPress("中午鸡饭 5.8，饮料 2", "edit", in: app, shot: "menu before")
        XCTAssertTrue(app.descendants(matching: .any)["chatComposing"].firstMatch.waitForExistence(timeout: 5))
        assertKeyboardIsUp(app)
        // The keys on screen, unlike typeText, never hide the keyboard themselves.
        app.keyboards.keys["q"].tap()
        assertKeyboardIsUp(app)
        attach(app, "editing")
        app.buttons["chatSend"].tap()
        let edited = app.staticTexts.matching(NSPredicate(format: "identifier == 'chatBubble' AND label CONTAINS 'q'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
        let text = edited.label

        longPress(text, "reply", in: app)
        assertKeyboardIsUp(app)
        input(app).typeText("at school")
        attach(app, "replying")
        app.buttons["chatSend"].tap()
        XCTAssertTrue(app.staticTexts["chatQuote"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        attach(app, "replied")

        longPress("at school", "delete", in: app)
        let alert = app.alerts["删除这句话？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["删除后找不回来。"].exists)
        XCTAssertEqual(alert.frame.midX, app.frame.midX, accuracy: 2)
        XCTAssertEqual(alert.frame.midY, app.frame.midY, accuracy: 160)
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, "confirm delete")
        alert.buttons["删除"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["at school"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["chatTranscribe"].label, "转录 1 条")

        transcribeWithAPI(app)
        XCTAssertTrue(app.buttons["chatAgree"].waitForExistence(timeout: 10))
        app.buttons["chatAgree"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].firstMatch.waitForExistence(timeout: 5))
        edited.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["chatMenu-reply"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chatMenu-edit"].exists)
        XCTAssertFalse(app.buttons["chatMenu-delete"].exists)
        XCTAssertFalse(app.buttons["chatMenu-select"].exists)
        Thread.sleep(forTimeInterval: 1)
        attach(app, "menu after")
    }

    @MainActor
    func testLongPressInEnglishAtTheLargestText() {
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], english: true)
        send("Chicken 5", in: app)
        longPress("Chicken 5", "reply", in: app, shot: "large menu")
        XCTAssertTrue(app.descendants(matching: .any)["chatComposing"].firstMatch.waitForExistence(timeout: 5))
        attach(app, "large replying")
        app.buttons["chatStopComposing"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chatComposing"].firstMatch.waitForNonExistence(timeout: 5))
    }
}

/// Beta 版 阶段 4：交通费、选择多条、「更多」菜单、没转成时自己填。
final class ReleaseChatAsksUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ environment: [String: String] = [:], extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-stage14-account-test", "-stage22-transcription-test", "-stage-beta-interface",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_Hans_SG"] + extra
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
    private func send(_ text: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["chatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText(text)
        app.buttons["chatSend"].tap()
    }

    @MainActor
    func testFaresAreAskedDayByDay() {
        let app = launch(["STAGE310_DAYS_ON": "2"])
        let questions = app.descendants(matching: .any).matching(identifier: "chatQuestion")
        XCTAssertTrue(questions.firstMatch.waitForExistence(timeout: 15))
        attach(app, "fare asked")
        send("3.2", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["chatPosted"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["没坐车"].waitForExistence(timeout: 5))
        attach(app, "fare next day")
        app.buttons["没坐车"].tap()
        XCTAssertTrue(app.buttons["没坐车"].waitForNonExistence(timeout: 5))
        attach(app, "fares settled")
    }

    @MainActor
    func testSelectingTranscribesOnlyTheTickedNotes() {
        let app = launch()
        for text in ["鸡饭 5", "Stage22 网络失败", "水果 3"] { send(text, in: app) }
        app.buttons["chatMore"].tap()
        XCTAssertTrue(app.buttons["chatGuide"].waitForExistence(timeout: 5))
        attach(app, "more menu")
        app.buttons["chatSelect"].tap()
        let ticks = app.buttons.matching(identifier: "chatTick")
        XCTAssertTrue(ticks.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chatTranscribeSelected"].isEnabled)
        XCTAssertFalse(app.tabBars.firstMatch.isHittable)
        ticks.element(boundBy: 0).tap()
        ticks.element(boundBy: 1).tap()
        XCTAssertEqual(app.staticTexts["chatSelected"].label, "选了 2 条")
        attach(app, "selecting")
        app.buttons["chatTranscribeSelected"].tap()
        XCTAssertTrue(app.buttons["chatWay-api"].waitForExistence(timeout: 5))
        app.buttons["chatWay-api"].tap()
        XCTAssertTrue(app.staticTexts["chatFailure"].waitForExistence(timeout: 20))
        attach(app, "one failed, one not asked")
        app.buttons["chatFill"].tap()
        XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 5))
        attach(app, "fill it in")
        app.buttons["取消"].firstMatch.tap()
        app.buttons["chatMore"].tap()
        app.buttons["chatGuide"].tap()
        attach(app, "guide")
    }

    /// Long press → 选择多条 → tick another → 删除 2 条, cancelled once.
    @MainActor
    func testLongPressSelectsAndDeletesSeveral() {
        select(shots: "zh")
    }

    @MainActor
    func testSelectingInEnglishLight() {
        select(shots: "en light", extra: ["-AppleLanguages", "(en)", "-AppleLocale", "en_SG"], isEnglish: true)
    }

    @MainActor
    func testSelectingAtTheLargestText() {
        select(shots: "largest", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    @MainActor
    private func select(shots: String, extra: [String] = [], isEnglish: Bool = false) {
        XCUIDevice.shared.appearance = isEnglish ? .light : .dark
        defer { XCUIDevice.shared.appearance = .light }
        let app = launch(extra: extra)
        for text in ["one 5", "two 6", "three 7"] { send(text, in: app) }
        let input = app.descendants(matching: .any)["chatInput"].firstMatch
        XCTAssertNotEqual(input.value as? String, "three 7")
        let bubble = app.staticTexts.matching(NSPredicate(format: "identifier == 'chatBubble' AND label == 'three 7'")).firstMatch
        // The simulator's keyboard may still be coming up and move the sentence.
        var last = CGRect.null
        for _ in 0..<20 where bubble.frame != last {
            last = bubble.frame
            Thread.sleep(forTimeInterval: 0.7)
        }
        bubble.press(forDuration: 0.9)
        let menu = ["reply", "edit", "select", "delete"].map { app.buttons["chatMenu-\($0)"] }
        XCTAssertTrue(menu[2].waitForExistence(timeout: 5))
        XCTAssertEqual(menu.map(\.frame.minY), menu.map(\.frame.minY).sorted())
        Thread.sleep(forTimeInterval: 0.7)
        attach(app, "\(shots) menu")
        menu[2].tap()
        let ticks = app.buttons.matching(identifier: "chatTick")
        XCTAssertTrue(ticks.firstMatch.waitForExistence(timeout: 5))
        let delete = app.buttons["chatDeleteSelected"], transcribe = app.buttons["chatTranscribeSelected"]
        XCTAssertEqual(delete.label, isEnglish ? "Delete 1" : "删除 1 条")
        XCTAssertTrue(ticks.element(boundBy: ticks.count - 1).isSelected)
        Thread.sleep(forTimeInterval: 0.7)
        // Ticking moves nothing.
        let before = bubble.frame
        ticks.element(boundBy: ticks.count - 1).tap()
        XCTAssertFalse(delete.isEnabled)
        XCTAssertFalse(transcribe.isEnabled)
        XCTAssertEqual(bubble.frame, before)
        attach(app, "\(shots) none ticked")
        ticks.element(boundBy: ticks.count - 1).tap()
        ticks.element(boundBy: ticks.count - 2).tap()
        XCTAssertEqual(delete.label, isEnglish ? "Delete 2" : "删除 2 条")
        XCTAssertEqual(bubble.frame, before)
        attach(app, "\(shots) ticked")
        delete.tap()
        let alert = app.alerts[isEnglish ? "Delete these 2 messages?" : "删除这 2 条？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 1)
        Thread.sleep(forTimeInterval: 0.5)
        attach(app, "\(shots) alert")
        alert.buttons[isEnglish ? "Cancel" : "取消"].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(delete.label, isEnglish ? "Delete 2" : "删除 2 条")
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons[isEnglish ? "Delete" : "删除"].firstMatch.tap()
        XCTAssertTrue(bubble.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chatTranscribe"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["chatTranscribe"].label, isEnglish ? "Transcribe 1" : "转录 1 条")
        attach(app, "\(shots) deleted")
    }

    @MainActor
    func testFarePageAtTheLargestText() {
        let app = launch(["STAGE310_DAYS_ON": "1"],
                         extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.descendants(matching: .any)["chatQuestion"].firstMatch.waitForExistence(timeout: 15))
        attach(app, "fare largest")
        // More than the card holds: refused, then the whole page.
        send("99", in: app)
        XCTAssertTrue(app.buttons["自己填"].waitForExistence(timeout: 5))
        attach(app, "fare refused")
        app.buttons["自己填"].tap()
        let date = app.descendants(matching: .any)["transportFareDate"].firstMatch
        for _ in 0..<4 where !date.isHittable { app.swipeUp() }
        attach(app, "fare page largest")
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(date.frame.minX, 0)
        XCTAssertLessThanOrEqual(date.frame.maxX, app.frame.maxX)
    }
}
