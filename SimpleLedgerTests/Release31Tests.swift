import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.1 阶段 1：「其他 AI」提示词、粘贴 CSV 的读法、存成待确认、防重复、整次原子保存。
@MainActor
struct Release31Tests {
    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    private let savedAt = Date(timeIntervalSince1970: 1_795_000_000)

    private func memo(_ text: String, status: RawEntryStatus = .notTranscribed,
                      in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: savedAt, status: status)
        context.insert(entry)
        try context.save()
        return RawEntrySourceSnapshot(entry)
    }

    @discardableResult
    private func account(_ name: String, _ type: SGDAccountType, balance: String = "100",
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft()
        draft.name = name
        try draft.setType(type)
        draft.setBalanceText(balance, for: draft.lines[0].id)
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func entry(_ id: UUID, in store: ModelContainer) throws -> RawEntry {
        try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func id(_ source: RawEntrySourceSnapshot, in store: ModelContainer) throws -> String {
        let all = try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).map(\.id)
        return OtherAINoteID.make(for: source.id, among: all)
    }

    private func result(_ outcome: OtherAIImport.Outcome) throws -> OtherAIImport.Result {
        guard case let .done(value) = outcome else { Issue.record("expected a readable CSV"); throw CancellationError() }
        return value
    }

    // MARK: Prompt

    @Test func promptListsWhatTheAINeedsAndNoBalances() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, balance: "1234.56", in: store)
        let source = try memo("午饭 6.5 刷卡，顺便买了瓶水 1.2 现金", in: store)
        let note = OtherAIPrompt.Note(id: source.id, text: source.originalText, createdAt: savedAt, location: "JP")
        let prompt = OtherAIPrompt.text(notes: [note], allNoteIDs: [source.id], accounts: [dbs], location: "SG",
                                        now: savedAt)
        #expect(!prompt.contains("1234.56") && !prompt.contains("1,234.56") && !prompt.contains("123456"))
        #expect(prompt.contains(OtherAIPrompt.askFirstRule))
        #expect(prompt.contains(OtherAICSVColumn.header))
        #expect(prompt.contains(BookkeepingConventions.paidAmount))
        #expect(prompt.contains(BookkeepingConventions.noInferredDiscount))
        #expect(prompt.contains("- DBS 卡 |"))
        #expect(prompt.contains(OtherAINoteID.make(for: source.id, among: [source.id])))
        #expect(prompt.contains(source.originalText))
        for category in TransactionCategory.expenseCategories + TransactionCategory.incomeCategories {
            #expect(prompt.contains(category.displayName))
        }
        for currency in CurrencyTable.all { #expect(prompt.contains(currency.code)) }
        for type in OtherAIRowType.allCases { #expect(prompt.contains(type.rawValue)) }
    }

    @Test func inAppPromptKeepsTheSharedRulesWordForWord() {
        #expect(ParsingContract.promptVersion == "1.4")
        #expect(ParsingContract.baseInstructions.contains("\nR1 " + BookkeepingConventions.paidAmount + "\n"))
        #expect(ParsingContract.baseInstructions.contains("\nR2 " + BookkeepingConventions.noInferredDiscount + "\n"))
    }

    @Test func noteIDsAreShortStableAndUnique() {
        let a = UUID(uuidString: "3F9A2C11-0000-0000-0000-000000000001")!
        let b = UUID(uuidString: "3F9A2C22-0000-0000-0000-000000000002")!
        let c = UUID(uuidString: "77777777-0000-0000-0000-000000000003")!
        #expect(OtherAINoteID.make(for: c, among: [a, b, c]) == "N777777")
        // A shared start makes both ids longer, never ambiguous.
        let idA = OtherAINoteID.make(for: a, among: [a, b, c])
        #expect(idA == "N3F9A2C1")
        #expect(OtherAINoteID.code(in: " [n3f9a2c1] ") == "3F9A2C1")
        #expect(OtherAINoteID.resolve("3F9A2C1", among: [a, b, c]) == a)
        #expect(OtherAINoteID.resolve("3F9A2C", among: [a, b, c]) == nil)
        #expect(OtherAINoteID.code(in: "R1") == nil)
    }

    // MARK: Reader

    @Test func readerStripsFencesAndProseAndAcceptsFewerColumns() throws {
        let text = """
        Thanks! Here is your CSV:

        ```csv
        Type,Source_ID,amount,content
        expense,N3F9A2C,6.5,"Lunch, rice"

        income,N3F9A2C,"1,200.00",Pay
        ```
        Let me know if anything else is needed, thanks.
        """
        let rows = try #require(OtherAICSVReader.read(text))
        #expect(rows.count == 2)
        #expect(rows[0].sourceID == "N3F9A2C" && rows[0].value(.content) == "Lunch, rice")
        #expect(rows[0].value(.type) == "expense" && rows[0].value(.account) == nil)
        #expect(rows[1].value(.amount) == "1,200.00")
    }

    @Test func readerRefusesTextThatIsNotTheCSV() throws {
        #expect(OtherAICSVReader.read("") == nil)
        #expect(OtherAICSVReader.read("Which account did you use for lunch?") == nil)
        #expect(OtherAICSVReader.read("source_id,type,amount") == nil) // header only
        #expect(OtherAICSVReader.read("id,kind,value\nN3F9A2C,expense,5") == nil) // wrong header
        let store = try container()
        let source = try memo("奶茶 5.2 现金", in: store)
        let prompt = OtherAIPrompt.text(
            notes: [.init(id: source.id, text: source.originalText, createdAt: savedAt, location: nil)],
            allNoteIDs: [source.id], accounts: [], location: "SG")
        #expect(OtherAICSVReader.read(prompt) == nil) // the clipboard still holds our prompt
    }

    // MARK: Import

    @Test func validPasteGoesToReviewAndMarksOnlyThoseNotes() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, in: store)
        try account("现金", .cash, in: store)
        let lunch = try memo("午饭 6.5 刷卡，顺便买了瓶水 1.2 现金", in: store)
        let other = try memo("奶茶 5.2 现金", in: store)
        let code = try id(lunch, in: store)
        let csv = """
        source_id,type,amount,currency,category,account,date,content,merchant,note
        \(code),expense,6.50,SGD,正餐 (Meals),DBS 卡,2026-11-18 12:31,午饭,,
        \(code),expense,1.2,,Drinks & Snacks,现金,,水,,
        """
        let outcome = try result(OtherAIImport.run(csv, in: store))
        #expect(outcome == OtherAIImport.Result(addedRows: 2, transcribedNotes: 1))
        #expect(try entry(lunch.id, in: store).status == .needsReview)
        #expect(try entry(other.id, in: store).status == .notTranscribed)
        // Candidates only: nothing posted, so no balance changed.
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        let group = try #require(try PendingCandidateReader.load(sourceID: lunch.id, in: store))
        #expect(!group.isCompleted)
        #expect(group.candidates.map(\.actualAmountCents) == [-650, -120])
        #expect(group.candidates[0].category == .meal)
        #expect(group.candidates[0].movements.first?.accountID == dbs.id)
        #expect(group.candidates.allSatisfy { $0.currency == "SGD" })
    }

    @Test func rowsWithProblemsStillGoToReviewWithReminders() throws {
        let store = try container()
        try account("DBS 卡", .bank, in: store)
        let source = try memo("周末买了两本书 45.9 刷的 OCBC，还有一笔忘了多少", in: store)
        let code = try id(source, in: store)
        let csv = """
        source_id,type,amount,category,account,date,content
        \(code),expense,45.9,Books,OCBC,next weekend,书
        \(code),expense,,日常购物,,,不记得
        """
        #expect(try result(OtherAIImport.run(csv, in: store)).addedRows == 2)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        let first = group.candidates[0]
        #expect(first.actualAmountCents == -4_590 && first.movements.isEmpty && first.category == .otherExpense)
        #expect(first.ambiguities.contains(CandidateIssueText.otherAIAccountNotFound))
        #expect(first.ambiguities.contains(CandidateIssueText.otherAICategoryNotFound))
        #expect(first.ambiguities.contains(CandidateIssueText.otherAIDateUnreadable))
        #expect(first.transactionDate == ParsingContract.calendar.startOfDay(for: savedAt))
        #expect(group.candidates[1].actualAmountCents == nil)
        #expect(group.candidates[1].ambiguities.contains(CandidateIssueText.needsAmount))
    }

    @Test func transferAndFundRowsUseTheInAppShapes() throws {
        let store = try container()
        let dbs = try account("DBS 卡", .bank, in: store)
        let cash = try account("现金", .cash, in: store)
        let source = try memo("DBS 取了 50 现金，帮舍友付了 10", in: store)
        let code = try id(source, in: store)
        let csv = """
        source_id,type,amount,account,to_account,content
        \(code),transfer,50,DBS 卡,现金,取现
        \(code),fund_out,10,DBS 卡,,替舍友付
        """
        #expect(try result(OtherAIImport.run(csv, in: store)).addedRows == 2)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        let transfer = group.candidates[0], fund = group.candidates[1]
        #expect(transfer.type == .internalTransfer && transfer.actualAmountCents == 0)
        #expect(transfer.movements == [ParsedAccountMovement(accountID: dbs.id, deltaCents: -5_000),
                                       ParsedAccountMovement(accountID: cash.id, deltaCents: 5_000)])
        #expect(fund.type == .nonPersonalPayment && fund.actualAmountCents == 0)
        #expect(fund.movements == [ParsedAccountMovement(accountID: dbs.id, deltaCents: -1_000)])
    }

    @Test func currencyIsStillDecidedByTheApp() throws {
        let store = try container()
        let named = try memo("拉面 1200 日元", in: store)
        let unnamed = try memo("拉面 1200", in: store)
        let csv = """
        source_id,type,amount,currency,content
        \(try id(named, in: store)),expense,1200,JPY,拉面
        \(try id(unnamed, in: store)),expense,1200,JPY,拉面
        """
        #expect(try result(OtherAIImport.run(csv, in: store)).addedRows == 2)
        let withWord = try #require(try PendingCandidateReader.load(sourceID: named.id, in: store)).candidates[0]
        #expect(withWord.currency == "JPY" && !withWord.ambiguities.contains(CandidateIssueText.currencyUnverified))
        // Not in the note: the saved location's currency, and the user is asked.
        let without = try #require(try PendingCandidateReader.load(sourceID: unnamed.id, in: store)).candidates[0]
        #expect(without.currency == "SGD" && without.ambiguities.contains(CandidateIssueText.currencyUnverified))
    }

    @Test func unsupportedCurrencyLeavesThatNoteUntranscribed() throws {
        let store = try container()
        let hk = try memo("在香港吃饭 80 港币", in: store)
        let ok = try memo("奶茶 5.2", in: store)
        let csv = """
        source_id,type,amount,currency,content
        \(try id(hk, in: store)),expense,80,HKD,吃饭
        \(try id(ok, in: store)),expense,5.2,,奶茶
        """
        let outcome = try result(OtherAIImport.run(csv, in: store))
        #expect(outcome.unsupportedCurrencyNotes == 1 && outcome.addedRows == 1)
        #expect(try entry(hk.id, in: store).status == .notTranscribed)
        #expect(try PendingCandidateReader.load(sourceID: hk.id, in: store) == nil)
    }

    @Test func invalidPasteAddsNothing() throws {
        let store = try container()
        let source = try memo("奶茶 5.2", in: store)
        #expect(try OtherAIImport.run("Sure! Which account did you pay with?", in: store) == .invalid)
        #expect(try entry(source.id, in: store).status == .notTranscribed)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
    }

    @Test func pastingTwiceOrUnknownNotesSkipsThoseRows() throws {
        let store = try container()
        let source = try memo("奶茶 5.2", in: store)
        let busy = try memo("午饭 8", status: .processing, in: store)
        let csv = """
        source_id,type,amount,content
        \(try id(source, in: store)),expense,5.2,奶茶
        NFFFFFF,expense,3,不存在
        \(try id(busy, in: store)),expense,8,午饭
        """
        let first = try result(OtherAIImport.run(csv, in: store))
        #expect(first == OtherAIImport.Result(addedRows: 1, transcribedNotes: 1, skippedRows: 2))
        let again = try result(OtherAIImport.run(csv, in: store))
        #expect(again == OtherAIImport.Result(addedRows: 0, transcribedNotes: 0, skippedRows: 3))
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 1)
    }

    @Test func aFailedSaveKeepsEveryNoteAsItWas() throws {
        let store = try container()
        let a = try memo("奶茶 5.2", in: store)
        let b = try memo("午饭 8", in: store)
        let csv = """
        source_id,type,amount,content
        \(try id(a, in: store)),expense,5.2,奶茶
        \(try id(b, in: store)),expense,8,午饭
        """
        struct Broken: Error {}
        #expect(throws: TranscriptionError.persistenceFailed) {
            try OtherAIImport.run(csv, in: store, persist: { _ in throw Broken() })
        }
        #expect(try entry(a.id, in: store).status == .notTranscribed)
        #expect(try entry(b.id, in: store).status == .notTranscribed)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
    }

    // MARK: Stage 2: waiting window and the whole flow

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "Release31Tests.\(UUID().uuidString)")!
    }

    @Test func waitingReadsOncePerChangeAndOnlyFor30Minutes() {
        let waiting = OtherAIWaiting(defaults: defaults())
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!waiting.claim(changeCount: 5, now: start)) // never started: never read
        waiting.start(changeCount: 5, now: start)
        #expect(!waiting.claim(changeCount: 5, now: start + 60)) // still our own prompt
        #expect(waiting.claim(changeCount: 6, now: start + 60))
        #expect(!waiting.claim(changeCount: 6, now: start + 120)) // same change: once only
        #expect(waiting.claim(changeCount: 7, now: start + 29 * 60))
        #expect(!waiting.claim(changeCount: 8, now: start + 30 * 60)) // window over
        #expect(!waiting.isWaiting(now: start + 30 * 60))
        waiting.start(changeCount: 9, now: start)
        waiting.end()
        #expect(!waiting.claim(changeCount: 10, now: start + 1))
    }

    @Test func waitingSurvivesARelaunch() {
        let store = defaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        OtherAIWaiting(defaults: store).start(changeCount: 1, now: start)
        #expect(OtherAIWaiting(defaults: store).claim(changeCount: 2, now: start + 600))
    }

    @MainActor
    final class TestClipboard: OtherAIClipboard {
        var changeCount = 0
        var text: String?
        var reads = 0
        var hasStrings: Bool { text != nil }
        func string() -> String? { reads += 1; return text }
        func write(_ text: String) { self.text = text; changeCount += 1 }
        func userCopies(_ text: String) { self.text = text; changeCount += 1 }
    }

    @Test func copyingStartsWaitingAndAValidAnswerGoesToReview() throws {
        let store = try container()
        let source = try memo("奶茶 5.2 现金", in: store)
        let clipboard = TestClipboard()
        let flow = OtherAITranscription(clipboard: clipboard, waiting: OtherAIWaiting(defaults: defaults()))
        let now = Date.now
        #expect(flow.copyPrompt(noteIDs: [source.id], in: store, now: now))
        let prompt = try #require(clipboard.text)
        #expect(prompt.contains(source.originalText))
        // Coming back with the prompt still on the clipboard reads nothing.
        flow.checkClipboard(in: store, now: now + 5)
        #expect(clipboard.reads == 0 && flow.toast == nil)

        clipboard.userCopies("```\nsource_id,type,amount,content\n\(try id(source, in: store)),expense,5.2,奶茶\n```")
        flow.checkClipboard(in: store, now: now + 60)
        #expect(flow.opensReview)
        #expect(flow.toast?.isWarning == false)
        #expect(flow.toast?.message == OtherAITranscription.message(.init(addedRows: 1, transcribedNotes: 1)))
        #expect(try entry(source.id, in: store).status == .needsReview)
        // Waiting ended: a later change is not read.
        clipboard.userCopies("anything")
        flow.checkClipboard(in: store, now: now + 120)
        #expect(clipboard.reads == 1)
    }

    @Test func anInvalidAnswerAddsNothingAndKeepsWaiting() throws {
        let store = try container()
        let source = try memo("奶茶 5.2 现金", in: store)
        let clipboard = TestClipboard()
        let flow = OtherAITranscription(clipboard: clipboard, waiting: OtherAIWaiting(defaults: defaults()))
        let now = Date.now
        flow.copyPrompt(noteIDs: [source.id], in: store, now: now)
        clipboard.userCopies("Which account did you pay with?")
        flow.checkClipboard(in: store, now: now + 30)
        #expect(flow.toast?.isWarning == true && flow.toast?.message == OtherAITranscription.invalidMessage)
        #expect(!flow.opensReview)
        #expect(try entry(source.id, in: store).status == .notTranscribed)
        clipboard.userCopies("source_id,type,amount\n\(try id(source, in: store)),expense,5.2")
        flow.checkClipboard(in: store, now: now + 60)
        #expect(flow.opensReview)
        // After 30 minutes nothing is read any more.
        let later = try memo("午饭 8", in: store)
        flow.copyPrompt(noteIDs: [later.id], in: store, now: now)
        clipboard.userCopies("source_id,type,amount\n\(try id(later, in: store)),expense,8")
        let reads = clipboard.reads
        flow.checkClipboard(in: store, now: now + 31 * 60)
        #expect(clipboard.reads == reads)
        #expect(try entry(later.id, in: store).status == .notTranscribed)
    }

    @Test func settingsPasteWorksWithoutWaiting() throws {
        let store = try container()
        let source = try memo("奶茶 5.2 现金", in: store)
        let clipboard = TestClipboard()
        let flow = OtherAITranscription(clipboard: clipboard, waiting: OtherAIWaiting(defaults: defaults()))
        clipboard.userCopies("source_id,type,amount\n\(try id(source, in: store)),expense,5.2")
        flow.pasteNow(in: store)
        #expect(flow.opensReview)
        #expect(try entry(source.id, in: store).status == .needsReview)
    }

    @Test func toastMentionsWhatWasLeftOut() {
        let text = OtherAITranscription.message(.init(addedRows: 3, transcribedNotes: 2, skippedRows: 1,
                                                      unsupportedCurrencyNotes: 1))
        // Whatever the language: added, skipped and unsupported, in that order.
        #expect(text == [String(localized: "已加入待确认 \(3) 笔，原文已转录"),
                         String(localized: "\(1) 笔跳过（原文已处理或找不到）"),
                         String(localized: "\(1) 条原文没加入（币种不支持）")].joined(separator: AppText.comma))
        #expect(OtherAITranscription.message(.init(skippedRows: 2)).hasPrefix(String(localized: "没有加入任何记录")))
    }

    // MARK: Stage 3: one note, several entries

    private func expense(_ amount: String, _ category: TransactionCategory, _ text: String,
                         paidWith selection: ManualAccountSelection) -> NoteEntry {
        var entry = NoteEntry(noteCreatedAt: savedAt)
        entry.draft.currency = "SGD"
        entry.draft.amountText = amount
        entry.draft.category = category
        entry.draft.description = text
        entry.draft.selectPayment(selection)
        entry.choice = NoteEntryChoice(category: true, payment: true)
        return entry
    }

    private func line(_ group: AccountGroupSnapshot, _ currency: String = "SGD") throws -> UUID {
        try #require(group.lines.first { $0.currency == currency }?.id)
    }

    @Test func aNewEntryNeedsAmountCategoryContentAndPayment() {
        var entry = NoteEntry(noteCreatedAt: savedAt)
        #expect(entry.missing == [.amount, .category, .description, .payment])
        #expect(entry.draft.date == LedgerTransaction.transactionCalendar.startOfDay(for: savedAt))
        entry.draft.amountText = "6.5"
        entry.draft.description = "午饭"
        entry.choice.category = true
        #expect(entry.missing == [.payment])
        entry.choice.payment = true // 未指定 is a real choice
        #expect(entry.missing.isEmpty)
        entry.draft.amountText = "0"
        #expect(entry.missing == [.amount])
        entry.isExchange = true
        #expect(entry.missing == [.amount, .payment])
    }

    @Test func severalEntriesSaveTogetherAndTheNoteMovesToApproved() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, in: store)
        let source = try memo("午饭 6.5 刷卡，顺便买了瓶水 1.2 现金", in: store)
        let entries = [expense("6.5", .meal, "午饭", paidWith: .account(try line(dbs))),
                       expense("1.2", .drinksAndSnacks, "水", paidWith: .unspecified)]
        #expect(try NoteEntriesSaver().save(entries, groups: [dbs], source: source, in: store))

        let posted = try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
        #expect(posted.count == 2)
        #expect(Set(posted.map(\.transactionDescription)) == ["午饭", "水"])
        #expect(posted.allSatisfy { $0.rawEntrySource == source && $0.originalInput == source.originalText })
        let row = try #require(try RawEntryHistoryReader.load(in: store).first { $0.id == source.id })
        #expect(row.filter == .approved && row.postedTransactionCount == 2)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        #expect(group.isCompleted && Set(group.postedTransactionIDs) == Set(posted.map(\.id)))
        #expect(group.candidates.map(\.actualAmountCents) == [-650, -120])
        #expect(Set(try entry(source.id, in: store).linkedTransactionIDs) == Set(posted.map(\.id)))
    }

    @Test func oneBadEntrySavesNothing() throws {
        let store = try container()
        let source = try memo("午饭 6.5，工资 3000", in: store)
        var bad = expense("3000", .meal, "工资", paidWith: .unspecified)
        bad.draft.type = .personalIncome // 正餐 is not an income category
        let saver = NoteEntriesSaver()
        #expect(throws: ManualTransactionError.self) {
            try saver.save([expense("6.5", .meal, "午饭", paidWith: .unspecified), bad],
                           groups: [], source: source, in: store)
        }
        #expect(try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor).isEmpty)
        #expect(try entry(source.id, in: store).status == .notTranscribed)
        #expect(try PendingCandidateReader.load(sourceID: source.id, in: store) == nil)
    }

    @Test func aNoteHandledElsewhereMeanwhileSavesNothing() throws {
        let store = try container()
        let source = try memo("奶茶 5.2", in: store)
        let context = ModelContext(store)
        try #require(try context.fetch(FetchDescriptor<RawEntry>()).first).status = .processing
        try context.save()
        #expect(throws: RawEntryManualPostingError.self) {
            try NoteEntriesSaver().save([expense("5.2", .drinksAndSnacks, "奶茶", paidWith: .unspecified)],
                                        groups: [], source: source, in: store)
        }
        #expect(try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor).isEmpty)
    }

    @Test func twoEntriesIntoANewCurrencyAddTheLineOnce() throws {
        let store = try container()
        let cash = try account("现金", .cash, in: store)
        let dbs = try account("DBS", .bank, balance: "500", in: store)
        let source = try memo("朋友还我 1000 日元现金，又换了 5000 日元，卡扣 45", in: store)
        var income = NoteEntry(noteCreatedAt: savedAt)
        income.draft.type = .personalIncome
        income.draft.currency = "JPY"
        income.draft.amountText = "1000"
        income.draft.category = TransactionCategory.incomeCategories[0]
        income.draft.description = "朋友还钱"
        income.draft.selectPayment(income.draft.paymentSelection(for: cash))
        income.choice = NoteEntryChoice(category: true, payment: true)
        #expect(income.draft.accountSelection == .newCurrencyLine(cash.id))
        var exchange = NoteEntry(noteCreatedAt: savedAt)
        exchange.isExchange = true
        exchange.exchange = ExchangeDraft(currency: "SGD")
        exchange.exchange.from.groupID = dbs.id
        exchange.exchange.to.groupID = cash.id
        exchange.exchange.setToCurrency("JPY")
        exchange.exchange.setFromAmount("45")
        exchange.exchange.setToAmount("5000")
        let second = income
        #expect(try NoteEntriesSaver().save([income, exchange, second], groups: [cash, dbs],
                                            source: source, in: store))
        let lines = try AccountStore.groups(in: store).first { $0.id == cash.id }?.lines ?? []
        #expect(lines.filter { $0.currency == "JPY" }.count == 1)
        let posted = try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
        #expect(posted.count == 3)
    }

    @Test func collapsedRowSummarySaysWhatIsMissing() {
        var entry = NoteEntry(noteCreatedAt: savedAt)
        entry.draft.currency = "SGD"
        let empty = entry.summary(accountNames: [:], groups: [])
        #expect(empty.contains(String(localized: "未填金额")) && empty.contains(String(localized: "未选分类")))
        entry.draft.amountText = "6.5"
        entry.choice = NoteEntryChoice(category: true, payment: true)
        entry.draft.selectPayment(.unspecified)
        let filled = entry.summary(accountNames: [:], groups: [])
        #expect(filled == [String(localized: "支出") + " " + Money.display(650, currency: "SGD"),
                           entry.draft.category.localizedName, String(localized: "未指定")].joined(separator: " · "))
    }
}

