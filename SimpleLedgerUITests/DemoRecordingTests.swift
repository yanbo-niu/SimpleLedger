import XCTest

/// Demo video (2026-12-09, 用户要求): drives the app through the storyboard in
/// `Demo/config/demo_script.json` while `scripts/record_demo.sh` records the
/// simulator screen, and writes when each shot starts to `Demo/timeline.json`
/// for the captions. Not part of the normal test runs' purpose: it only works
/// with a captured AI response (`scripts/capture_demo_ai.sh`) and uses its own
/// isolated sample store (`-stage-demo-recording`), never the user's data.
final class DemoRecordingTests: XCTestCase {
    private struct Script: Decodable {
        struct Shot: Decodable {
            let id: String
            let caption: String
            let holdSeconds: Double
            let poster: Bool?
        }
        struct Manual: Decodable {
            let amount: String
            let description: String
            let category: String
            let account: String
        }
        let aiSentence: String
        let aiLoadingSeconds: Double
        let manualEntry: Manual
        let shots: [Shot]
    }

    private struct Mark: Encodable {
        let id: String
        let caption: String
        let start: Double
        let poster: Bool
        /// Going back home between blocks: cut from the video.
        var cut = false
    }

    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private var app: XCUIApplication!
    private var script: Script!
    private var marks: [Mark] = []
    private var step = "launch"

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testDemoFlow() throws {
        let env = ProcessInfo.processInfo.environment
        let configURL = env["DEMO_CONFIG"].map(URL.init(fileURLWithPath:))
            ?? Self.repo.appendingPathComponent("Demo/config/demo_script.json")
        let captureURL = env["DEMO_AI_CAPTURE"].map(URL.init(fileURLWithPath:))
            ?? Self.repo.appendingPathComponent("Demo/config/ai-capture.json")
        let timelineURL = env["DEMO_TIMELINE"].map(URL.init(fileURLWithPath:))
            ?? Self.repo.appendingPathComponent("Demo/timeline.json")
        script = try JSONDecoder().decode(Script.self, from: Data(contentsOf: configURL))
        guard let capture = try? Data(contentsOf: captureURL) else {
            return XCTFail("DEMO STEP launch: no captured AI response at \(captureURL.path). "
                           + "Run scripts/capture_demo_ai.sh once first.")
        }

        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
        app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(en)", "-AppleLocale", "en_SG",
                               "-stage14-account-test", "-stage-demo-recording"]
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launchEnvironment["DEMO_AI_CAPTURE_BASE64"] = capture.base64EncodedString()
        app.launchEnvironment["DEMO_AI_DELAY_SECONDS"] = String(script.aiLoadingSeconds)
        app.launch()
        require(app.descendants(matching: .any)["homeTitle"], "home screen did not appear")
        sleep(1)

        for (index, shot) in script.shots.enumerated() {
            step = shot.id
            marks.append(Mark(id: shot.id, caption: shot.caption, start: Date().timeIntervalSince1970,
                              poster: shot.poster ?? false))
            try perform(shot.id)
            pause(shot.holdSeconds)
            // The video ends here; going back home after the last shot is cut.
            if index == script.shots.count - 1 {
                marks.append(Mark(id: "end", caption: "", start: Date().timeIntervalSince1970, poster: false))
            } else {
                markReturn(shot.id)
            }
            try finish(shot.id)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(marks).write(to: timelineURL, options: .atomic)
        print("DEMO TIMELINE written: \(timelineURL.path)")
    }

    // MARK: Shots

    @MainActor
    private func perform(_ id: String) throws {
        switch id {
        case "ai-type":
            let input = app.descendants(matching: .any)["transactionInput"]
            require(input, "memo input missing")
            input.tap()
            pause(0.3)
            typeSlowly(script.aiSentence, into: input)
            pause(0.3)
            tap(app.buttons["rawEntrySave"], "Save button missing")
            require(app.descendants(matching: .any)["rawEntrySaveSuccess"], "memo was not saved")

        case "ai-convert":
            let notes = app.buttons["homeHistoryButton"]
            require(notes, "Notes row missing")
            for _ in 0..<3 where !notes.isHittable { app.scrollViews.firstMatch.swipeUp() }
            notes.tap()
            require(app.descendants(matching: .any)["rawEntryHistoryList"], "Notes page did not open")
            pause(0.6)
            tap(app.buttons["rawEntryTranscribeAll"], "Convert button missing")
            let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
            XCTAssertTrue(progress.waitForNonExistence(timeout: 30), "DEMO STEP ai-convert: conversion did not finish")

        case "ai-result":
            let approve = app.buttons["candidateApprove"].firstMatch
            if !approve.exists {
                // The page stays on "Not Converted"; switch to "To Review".
                let filter = app.segmentedControls["rawEntryHistoryFilter"]
                require(filter, "Notes filter missing")
                filter.buttons.element(boundBy: 1).tap()
            }
            require(approve, "AI result card did not appear (see the Notes page in the video)")

        case "ai-confirm":
            tap(app.buttons["candidateApprove"].firstMatch, "Confirm button missing")

        case "manual":
            tapVisible(app.buttons["homeManualEntryButton"], "+ button missing")
            let amount = app.textFields["manualAmount"]
            require(amount, "manual entry page did not open")
            amount.tap()
            typeSlowly(script.manualEntry.amount, into: amount)
            let category = app.buttons["manualCategory"]
            tap(category, "category picker missing")
            tap(app.buttons[script.manualEntry.category].firstMatch, "category \(script.manualEntry.category) missing")
            let description = app.textFields["manualDescription"]
            tap(description, "description field missing")
            typeSlowly(script.manualEntry.description, into: description)
            let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@",
                                                         script.manualEntry.account + " ·")).firstMatch
            if !chip.isHittable { app.swipeUp() }
            tap(chip, "payment \(script.manualEntry.account) missing")
            pause(0.4)
            tap(app.buttons["manualSave"], "Save button missing")
            require(app.descendants(matching: .any)["homeTitle"], "did not return home after saving")

        case "accounts":
            open("toolbar-accounts",
                 until: app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch)

        case "stats":
            open("toolbar-ledger", until: app.staticTexts["summaryPeriodTitle"])
            let month = app.segmentedControls["summaryPeriod"].buttons.element(boundBy: 2)
            tap(month, "Month range missing")

        case "stats-category":
            let row = app.buttons.matching(NSPredicate(format: "label == %@", "Meals")).firstMatch
            for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
            tap(row, "Meals category missing")
            require(app.descendants(matching: .any)["categoryDetailList"], "category page did not open")

        case "export":
            open("toolbar-settings", until: app.buttons["settingsLanguage"])
            let export = app.buttons["settingsExportCSV"]
            for _ in 0..<5 where !(export.exists && export.isHittable) { app.swipeUp() }
            tap(export, "Export CSV row missing")
            require(app.descendants(matching: .any)["csvPreviewCount"], "export page did not open")

        default:
            XCTFail("DEMO STEP \(id): unknown shot id in demo_script.json")
        }
    }

    /// Leaves each block on the home screen, so blocks can be reordered.
    @MainActor
    private func finish(_ id: String) throws {
        switch id {
        case "ai-confirm", "accounts":
            back()
        case "stats-category":
            back()
            back()
        case "export":
            let close = app.buttons["csvClose"]
            if close.exists { close.tap() } else { back() }
            pause(0.4)
            if !app.descendants(matching: .any)["homeTitle"].exists { back() }
        default:
            break
        }
        if ["ai-confirm", "manual", "accounts", "stats-category", "export"].contains(id) {
            require(app.descendants(matching: .any)["homeTitle"], "did not return home")
            pause(0.3)
        }
    }

    /// Marks the start of going back home, so post-production cuts it out.
    @MainActor
    private func markReturn(_ id: String) {
        guard ["ai-confirm", "manual", "accounts", "stats-category", "export"].contains(id) else { return }
        var mark = Mark(id: id + "-back", caption: "", start: Date().timeIntervalSince1970, poster: false)
        mark.cut = true
        marks.append(mark)
    }

    // MARK: Helpers

    private func pause(_ seconds: Double) {
        if seconds > 0 { Thread.sleep(forTimeInterval: seconds) }
    }

    /// Types word by word: each call types its keys quickly, and the short
    /// gap between words reads like a person typing (one key per call costs
    /// about 0.4 s and would be far too slow).
    @MainActor
    private func typeSlowly(_ text: String, into element: XCUIElement) {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        for (index, word) in words.enumerated() {
            element.typeText(String(word) + (index < words.count - 1 ? " " : ""))
        }
    }

    /// Polls `exists` (cheap) instead of `waitForExistence`, which always
    /// costs at least a second and would leave dead time in the video.
    @MainActor
    @discardableResult
    private func appears(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if element.exists { return true }
            pause(0.1)
        } while Date() < end
        return element.exists
    }

    @MainActor
    private func require(_ element: XCUIElement, _ problem: String, timeout: TimeInterval = 8) {
        if !appears(element, timeout: timeout) {
            XCTFail("DEMO STEP \(step): \(problem)")
        }
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ problem: String) {
        require(element, problem)
        element.tap()
    }

    @MainActor
    private func tapVisible(_ element: XCUIElement, _ problem: String) {
        require(element, problem)
        for _ in 0..<3 where !element.isHittable { app.swipeUp() }
        element.tap()
    }

    /// A toolbar tap right after a pop can be dropped; retry once.
    @MainActor
    private func open(_ id: String, until marker: XCUIElement) {
        let button = app.buttons[id]
        require(button, "\(id) missing")
        button.tap()
        if !appears(marker, timeout: 3), button.exists, button.isHittable { button.tap() }
        require(marker, "\(id) did not open")
    }

    @MainActor
    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        pause(0.5)
    }
}
