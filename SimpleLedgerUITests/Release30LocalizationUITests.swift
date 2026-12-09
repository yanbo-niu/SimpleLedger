import XCTest

/// 英文本地化 阶段 5 (2026-12-07, 用户要求): the main pages with sample data
/// (`-stage31-l10n-sample`, isolated store) in English show no Chinese, and
/// every page is captured as a screenshot attachment in English light,
/// English dark and Chinese dark (exported to Design/Screenshots/Localization/).
final class Release30LocalizationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    @MainActor
    func testEnglishLightPagesShowNoChinese() throws {
        try visitPages(language: "en", locale: "en_SG", appearance: .light, prefix: "en-light")
    }

    @MainActor
    func testEnglishDarkPagesShowNoChinese() throws {
        try visitPages(language: "en", locale: "en_SG", appearance: .dark, prefix: "en-dark")
    }

    @MainActor
    func testChineseDarkPagesAreCaptured() throws {
        try visitPages(language: "zh-Hans", locale: "zh_Hans_SG", appearance: .dark, prefix: "zh-dark")
    }

    /// Double-Length Pseudolanguage: every string twice as long, to find
    /// text that is cut off or overlaps. Screenshots only (no text check).
    @MainActor
    func testDoubleLengthPseudolanguagePagesAreCaptured() throws {
        try visitPages(language: "en", locale: "en_SG", appearance: .light, prefix: "pseudo-double",
                       extraArguments: ["-NSDoubleLocalizedStrings", "YES"])
    }

    // MARK: Pages

    @MainActor
    private func visitPages(language: String, locale: String, appearance: XCUIDevice.Appearance,
                            prefix: String, extraArguments: [String] = []) throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = appearance
        let pseudo = !extraArguments.isEmpty
        let english = language == "en" && !pseudo
        let app = XCUIApplication()
        app.launchArguments = ["-skip-splash", "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
                               "-stage14-account-test", "-stage22-transcription-test", "-stage31-l10n-sample"] + extraArguments
        app.launchEnvironment["STAGE14_STORE_ID"] = UUID().uuidString
        app.launch()

        let title = app.descendants(matching: .any)["homeTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        if english { XCTAssertTrue(app.staticTexts["SimpleLedger"].exists) }
        try capture(app, "\(prefix)-01-home", english: english)

        // Ledger and one record's detail.
        open(app, "toolbar-ledger", until: app.staticTexts["summaryPeriodTitle"])
        try capture(app, "\(prefix)-02-ledger", english: english)
        let row = app.descendants(matching: .any).matching(identifier: "savedTransactionRow").firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["transactionDetail"].waitForExistence(timeout: 5))
        try capture(app, "\(prefix)-03-detail", english: english)
        back(app)
        back(app)

        // Accounts.
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountRow-")).firstMatch
        open(app, "toolbar-accounts", until: card)
        try capture(app, "\(prefix)-04-accounts", english: english)
        back(app)

        // Foreign currency: the card spend waiting for its charge.
        tapVisible(app.buttons["homeForeignRow"], in: app)
        XCTAssertTrue(app.segmentedControls["foreignSegment"].waitForExistence(timeout: 5))
        try capture(app, "\(prefix)-05-foreign", english: english)
        back(app)

        // Notes: not converted (one failed with a stored Chinese reason), then
        // converted by the test transcriber and shown for review.
        app.tapNotes(title: pseudo ? nil : english ? "Notes" : "历史记录")
        XCTAssertTrue(app.descendants(matching: .any)["rawEntryHistoryList"].waitForExistence(timeout: 5))
        try capture(app, "\(prefix)-06-notes", english: english)
        let all = app.buttons["rawEntryTranscribeAll"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        let progress = app.descendants(matching: .any).matching(identifier: "rawEntryTranscriptionProgress").firstMatch
        XCTAssertTrue(progress.waitForNonExistence(timeout: 20))
        let filter = app.segmentedControls["rawEntryHistoryFilter"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: filter)
        waitForExpectations(timeout: 10)
        let review = filter.buttons.element(boundBy: 1)
        for _ in 0..<10 where !(review.exists && review.isHittable) { app.swipeDown() }
        review.tap()
        XCTAssertTrue(app.buttons["candidateAdd"].firstMatch.waitForExistence(timeout: 5))
        try capture(app, "\(prefix)-07-review", english: english, allowing: ["Stage22 午饭候选", "Stage22 饮料候选"])
        back(app)

        // Manual entry.
        tapVisible(app.buttons["homeManualEntryButton"], in: app)
        XCTAssertTrue(app.textFields["manualAmount"].waitForExistence(timeout: 5))
        try capture(app, "\(prefix)-08-entry", english: english)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", language == "en" ? "Cancel" : "取消"))
            .firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))

        // Settings, top and bottom.
        open(app, "toolbar-settings", until: app.buttons["settingsLanguage"])
        // The language row is bilingual on purpose (阶段 2): "语言 / Language".
        try capture(app, "\(prefix)-09-settings", english: english, allowing: ["语言 / "])
        app.swipeUp()
        app.swipeUp()
        try capture(app, "\(prefix)-10-settings-bottom", english: english, allowing: ["语言 / "])
    }

    // MARK: Helpers

    /// Saves a screenshot and, in English, fails on any visible Chinese text
    /// except sample text the test transcriber writes on purpose.
    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String, english: Bool,
                         allowing allowed: [String] = []) throws {
        sleep(1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        guard english else { return }
        var found: [String] = []
        func walk(_ element: XCUIElementSnapshot) {
            for text in [element.label, element.value as? String ?? ""]
            where Self.hasChinese(allowed.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }) {
                found.append(text)
            }
            element.children.forEach(walk)
        }
        walk(try app.snapshot())
        XCTAssertTrue(found.isEmpty, "\(name) shows Chinese: \(Set(found))")
    }

    private static func hasChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3000...0x303F).contains($0.value)
            || (0xFF01...0xFF5E).contains($0.value) }
    }

    /// A toolbar tap right after launch or a pop can be dropped; retry once.
    @MainActor
    private func open(_ app: XCUIApplication, _ id: String, until marker: XCUIElement) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        if !marker.waitForExistence(timeout: 4), button.exists, button.isHittable { button.tap() }
        XCTAssertTrue(marker.waitForExistence(timeout: 5), "\(id) did not open")
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
    }

    @MainActor
    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        for _ in 0..<3 where !element.isHittable { app.swipeUp() }
        element.tap()
    }
}

private extension XCUIApplication {
    /// `tapHomeHistory` waits for the Chinese title; this works in either
    /// language (nil: the pseudolanguage, whose title is doubled).
    @MainActor
    func tapNotes(title text: String?) {
        let button = buttons["homeHistoryButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        for _ in 0..<3 where !button.isHittable { scrollViews.firstMatch.swipeUp() }
        button.tap()
        let title = text.map { navigationBars[$0] } ?? descendants(matching: .any)["rawEntryHistoryList"]
        if !title.waitForExistence(timeout: 3), button.exists, button.isHittable { button.tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 5))
    }
}
