import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// v3.15：用 App 里没有的币种买东西（USD 100.00，DBS 扣新币）。
@MainActor
@Suite(.serialized)
final class Release315CurrencyTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Outside-\(UUID().uuidString)", isDirectory: true)
    private var storeURL: URL { folder.appendingPathComponent("ledger.store") }
    private var store: ModelContainer!
    private var dbs: AccountGroupSnapshot!
    private var wechat: AccountGroupSnapshot!
    private var cash: AccountGroupSnapshot!

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
        dbs = try account("DBS", .bank, "SGD")
        wechat = try account("微信", .other, "CNY")
        cash = try account("现金", .cash, "SGD")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func account(_ name: String, _ type: SGDAccountType, _ currency: String) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currency)
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currency) }
        draft.setBalanceText("1000", for: draft.lines[0].id)
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func day(_ text: String) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return LedgerTransaction.transactionCalendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
    }

    @discardableResult
    private func spend(_ amount: String, _ currency: String = "USD", from group: AccountGroupSnapshot, charge: String = "",
                       on date: String = "2026-11-28", category: TransactionCategory = .subscriptions,
                       type: TransactionType = .personalExpense) throws -> UUID {
        var draft = ManualTransactionDraft()
        draft.type = type
        draft.date = day(date)
        draft.currency = currency
        draft.amountText = amount
        draft.description = "Claude"
        draft.category = category
        draft.selectPayment(draft.paymentSelection(for: group))
        draft.chargeCurrency = draft.chargeCard(in: try AccountStore.groups(in: store))?.currency
        draft.actualChargeText = charge
        return try #require(try ManualTransactionSaver().save(draft, in: store))
    }

    private func fill(_ id: UUID, _ charge: String) throws {
        var draft = try LedgerReader.loadDraft(id: id, in: store)
        draft.chargeCurrency = draft.chargeCard(in: try AccountStore.groups(in: store))?.currency
        draft.actualChargeText = charge
        #expect(try TransactionEditor().update(id: id, draft: draft, in: store))
    }

    private func month(_ text: String) -> DateInterval { FinancialSummaryCalendar.interval(for: .month, containing: day(text)) }
    private func totals(_ text: String) throws -> CurrencySummaries {
        try FinancialSummaryReader.loadAll(in: store, interval: month(text))
    }
    private func balance(_ group: AccountGroupSnapshot) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[group.lines[0].id]
    }
    private func records() throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        defer { withExtendedLifetime(context) {} }
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    // MARK: The list and its words

    @Test func onlyTheTableDecides() {
        #expect(OutsideCurrencyTable.all.count > 140)
        #expect(Set(OutsideCurrencyTable.all.map(\.code)).count == OutsideCurrencyTable.all.count)
        for currency in CurrencyTable.all { #expect(!OutsideCurrencyTable.contains(currency.code)) }
        #expect(OutsideCurrencyTable.all.allSatisfy { $0.code.count == 3 && !$0.chinese.isEmpty && !$0.english.isEmpty })
        #expect(Money.display(1_500, currency: "KRW") == "KRW 1,500" && Money.display(1_500, currency: "KWD") == "KWD 1.500")
        #expect(throws: (any Error).self) { try Money.parse("1500.5", currency: "KRW") }
    }

    @Test(arguments: [("Claude 100美元", "USD"), ("100 USD", "USD"), ("100usd", "USD"), ("美金100", "USD"), ("US$100", "USD"),
                      ("30澳元", "AUD"), ("30 AUD", "AUD"), ("80港币", "HKD"), ("HK$80", "HKD"), ("20 euros", "EUR"),
                      ("₩15000", "KRW"), ("8新币", "SGD"), ("NT$80", "TWD"), ("30 RM", "MYR"), ("50 TRY", "TRY")])
    func clearNamesAreRead(_ text: String, _ code: String) { #expect(CurrencyMentions.classify(text) == .currency(code)) }

    @Test func aBareDollarAndOrdinaryWordsNameNothing() {
        #expect(CurrencyMentions.classify("$100") == .ambiguous("$"))
        #expect(CurrencyMentions.scan("try all the pens on top, 2 cups, 100块").isEmpty)
        let decision = CandidateCurrencyDecision.decide(statedCurrency: nil, currencyText: "$", originalText: "Claude $100",
                                                        account: nil, location: "SG")
        #expect(decision == .init(currency: "SGD", doubt: nil))
    }

    // MARK: Pending, filled in, totals

    @Test func aPendingPurchaseIsInTheLedgerButInNoTotal() throws {
        let id = try spend("100", from: dbs)
        let record = try #require(try records().first)
        #expect(record.id == id && record.isAwaitingCharge && record.currencyCode == "USD")
        #expect(LedgerPresentation.amountText(for: record) == "-USD 100.00")
        let month = try totals("2026-11-01")
        #expect(month.entries.isEmpty && month.uncountedExpenses == 1)
        #expect(try balance(dbs) == 100_000)
        #expect(LedgerPresentation.dayExpenses(try records(), lines: try AccountStore.currencies(in: store)).isEmpty)
        // No USD line anywhere.
        #expect(try AccountStore.load(in: store).allSatisfy { CurrencyTable.currency($0.currency) != nil })
    }

    @Test func theChargeCountsOnThePurchaseDayInItsOwnCurrency() throws {
        let id = try spend("100", from: dbs, on: "2026-11-28")
        // Filled in during a later month: it is the purchase date that counts.
        try fill(id, "135")
        #expect(try totals("2026-11-01").entries.map(\.currency) == ["SGD"])
        #expect(try totals("2026-11-01").summary(for: "SGD")?.expenseCents == 13_500)
        #expect(try totals("2026-12-01").entries.isEmpty && totals("2027-01-01").entries.isEmpty)
        #expect(try balance(dbs) == 100_000 - 13_500)
        let record = try #require(try records().first)
        #expect(!record.isAwaitingAmount && record.currencyCode == "USD" && record.actualAmountCents == -10_000)
        #expect(LedgerPresentation.amountText(for: record) == "-USD 100.00")
        // WeChat is charged in CNY.
        try spend("20", "AUD", from: wechat, charge: "95.4")
        #expect(try totals("2026-11-01").summary(for: "CNY")?.expenseCents == 9_540)
        #expect(try totals("2026-11-01").currencies == ["SGD", "CNY"])
        #expect(try balance(wechat) == 100_000 - 9_540)
    }

    @Test func categoriesAndDaysAddUpToTheTotal() throws {
        try spend("100", from: dbs, charge: "135")
        try spend("50", "JPY", from: dbs, charge: "1")      // a table currency stays as it was
        try spend("12", "SGD", from: dbs)
        try spend("7", "EUR", from: dbs)                     // pending
        let month = try totals("2026-11-01")
        #expect(month.summary(for: "SGD")?.expenseCents == 14_700 && month.summary(for: "JPY")?.expenseCents == 5_000)
        func category(_ currency: String) throws -> CategoryDetailReader.Result {
            let route = CategoryRoute(income: false, category: .subscriptions, range: .custom, startDate: day("2026-11-01"),
                                      endDate: day("2026-11-30"), currency: currency)
            return try CategoryDetailReader.load(route: route, interval: self.month("2026-11-01"), in: ModelContext(store))
        }
        #expect(try category("SGD").totalCents == 14_700)
        #expect(try category("SGD").records.count == 2 && category("USD").records.isEmpty && category("EUR").records.isEmpty)
        let days = LedgerPresentation.dayExpenses(try records(), lines: try AccountStore.currencies(in: store))
        #expect(days.map(\.currency) == ["SGD", "JPY"] && days.map(\.cents) == [14_700, 5_000])
    }

    @Test func theFiveCurrenciesStayExactlyAsTheyWere() throws {
        for currency in CurrencyTable.all where currency.code != "SGD" {
            try spend("30", currency.code, from: dbs)
        }
        let month = try totals("2026-11-01")
        // Counted in the currency of the price, filled in or not.
        #expect(month.entries.map(\.summary.expenseCents) == [3_000, 3_000, 3_000, 3_000] && month.uncountedExpenses == 0)
        let id = try #require(try records().first { $0.currencyCode == "MYR" }).id
        try fill(id, "9")
        #expect(try totals("2026-11-01").summary(for: "MYR")?.expenseCents == 3_000)
        #expect(try totals("2026-11-01").summary(for: "SGD") == nil)
    }

    @Test func editingAndDeletingKeepEverythingRight() throws {
        let id = try spend("100", from: dbs, charge: "135")
        var draft = try LedgerReader.loadDraft(id: id, in: store)
        #expect(draft.currency == "USD" && draft.amountText == "100.00" && draft.actualChargeText == "135.00")
        draft.amountText = "110"
        draft.chargeCurrency = "SGD"
        draft.actualChargeText = "148.5"
        #expect(try TransactionEditor().update(id: id, draft: draft, in: store))
        #expect(try totals("2026-11-01").summary(for: "SGD")?.expenseCents == 14_850)
        #expect(try balance(dbs) == 100_000 - 14_850)
        // Emptied again: pending, in no total.
        try fill(id, "")
        #expect(try totals("2026-11-01").entries.isEmpty)
        #expect(try balance(dbs) == 100_000)
        #expect(try TransactionEditor().delete(id: id, in: store))
        #expect(try records().isEmpty)
        #expect(try totals("2026-11-01").uncountedExpenses == 0)
    }

    @Test func cashAndNoAccountAreRefused() throws {
        #expect(throws: ManualTransactionError.self) { try spend("100", from: cash) }
        #expect(throws: ManualTransactionError.self) { try spend("100", from: cash, category: .otherIncome, type: .personalIncome) }
        var draft = ManualTransactionDraft()
        draft.currency = "USD"
        draft.amountText = "100"
        draft.description = "Claude"
        #expect(throws: ManualTransactionError.self) { try ManualTransactionSaver().save(draft, in: store) }
        #expect(try records().isEmpty)
        #expect(try AccountStore.load(in: store).count == 3)
    }

    @Test func aRefundFollowsTheSameRule() throws {
        try spend("10", from: dbs, charge: "13", category: .otherRefund, type: .personalIncome)
        #expect(try totals("2026-11-01").summary(for: "SGD")?.incomeCents == 1_300)
        #expect(try balance(dbs) == 101_300)
    }

    // MARK: Transcription

    private func note(_ text: String) throws -> RawEntry {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: day("2026-11-28").addingTimeInterval(36_000))
        context.insert(entry)
        try context.save()
        return entry
    }

    private func importing(_ text: String, _ cells: [OtherAICSVColumn: String]) throws -> (OtherAIImport.Result, UUID) {
        let id = try note(text).id
        var cells = cells
        cells[.sourceID] = OtherAINoteID.make(for: id, text: text, among: [id])
        let row = OtherAICSVColumn.allCases.map { "\"\(cells[$0] ?? "")\"" }.joined(separator: ",")
        guard case .done(let result) = try OtherAIImport.run(OtherAICSVColumn.header + "\n" + row, in: store) else {
            Issue.record("not read")
            return (.init(), id)
        }
        return (result, id)
    }

    private func review(_ id: UUID) -> PendingReviewController {
        let review = PendingReviewController()
        review.load(sourceIDs: [id], in: store)
        return review
    }

    @Test func aPurchaseFromTheOtherAIWaitsForItsCharge() throws {
        let (result, id) = try importing("Claude 100美元 DBS", [.type: "expense", .amount: "100", .currency: "USD", .category: "订阅服务",
                                                               .account: "DBS", .content: "Claude"])
        #expect(result.addedRows == 1 && result.unsupportedCurrencyNotes == 0)
        let review = review(id), group = try #require(review.groups.first)
        #expect(ChatQuestions.all(for: review, unspecified: []).isEmpty)
        #expect(review.confirm(group, in: store))
        let record = try #require(try records().first)
        #expect(record.currencyCode == "USD" && record.isAwaitingCharge && record.actualAmountCents == -10_000)
        #expect(try totals("2026-11-01").entries.isEmpty)
    }

    @Test func aChargeInTheNoteIsSavedComplete() throws {
        let (_, id) = try importing("100美元，DBS扣了135新币", [.type: "expense", .amount: "100", .currency: "USD", .category: "订阅服务",
                                                           .account: "DBS", .toAmount: "135", .toCurrency: "SGD", .content: "Claude"])
        let review = review(id), group = try #require(review.groups.first)
        #expect(review.confirm(group, in: store))
        #expect(try #require(try records().first).isAwaitingAmount == false)
        #expect(try totals("2026-11-01").summary(for: "SGD")?.expenseCents == 13_500)
    }

    @Test(arguments: ["", "现金"]) func theChargedAccountIsAsked(_ account: String) throws {
        let (result, id) = try importing("Claude 100美元 \(account)", [.type: "expense", .amount: "100", .currency: "USD",
                                                                     .category: "订阅服务", .account: account, .content: "Claude"])
        #expect(result.addedRows == 1)
        let review = review(id)
        let questions = ChatQuestions.all(for: review, unspecified: [])
        #expect(questions.map(\.key.topic) == [.account])
        let options = try #require(questions.first).options.map(\.title)
        #expect(Set(options) == ["DBS", "微信"])
        #expect(!review.confirm(try #require(review.groups.first), in: store))
        let group = try #require(review.groups.first), candidate = try #require(group.snapshot.candidates.first)
        review.chooseAccount(wechat.id, candidateID: candidate.id, in: group, container: store)
        #expect(review.errorMessage == nil)
        review.load(sourceIDs: [id], in: store)
        #expect(ChatQuestions.all(for: review, unspecified: []).isEmpty)
        #expect(review.confirm(try #require(review.groups.first), in: store))
        #expect(try #require(try records().first).isAwaitingCharge)
        #expect(try AccountStore.load(in: store).count == 3)
    }

    @Test func aCurrencyWithoutDecimalsKeepsItsAmount() throws {
        let (_, id) = try importing("炸鸡 15000韩元 DBS", [.type: "expense", .amount: "15000", .currency: "KRW", .category: "正餐",
                                                        .account: "DBS", .content: "炸鸡"])
        let candidate = try #require(review(id).groups.first?.snapshot.candidates.first)
        #expect(candidate.currency == "KRW" && candidate.actualAmountCents == -15_000)
        #expect(CandidateEditDraft(candidate: candidate).actualAmountText == "-15000")
        #expect(try #require(ChatQuestions.read("USD", for: ChatQuestion(
            key: .init(sourceID: id, candidateID: nil, topic: .currency), text: ""))) == .option(
                .init(answer: .currency("USD"), title: CurrencyTable.localizedName("USD"))))
    }

    @Test(arguments: ["transfer", "fund_out"]) func onlyPurchasesMayUseThem(_ type: String) throws {
        let (result, _) = try importing("用DBS换了100美元", [.type: type, .amount: "100", .currency: "USD", .account: "DBS",
                                                        .toAccount: type == "transfer" ? "现金" : "", .content: "换汇"])
        #expect(result.addedRows == 0 && result.unsupportedCurrencyNotes == 1)
    }

    @Test func theAppsOwnAnswerShapeIsReadTheSameWay() throws {
        let text = "Claude 100美元，DBS扣了135新币"
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: text, createdAt: day("2026-11-28"))
        func decode(_ extra: [String: Any], delta: String) throws -> ParsedTransactionCandidate {
            var row: [String: Any] = ["transactionDate": "2026-11-28", "type": "personalExpense", "category": "subscriptions",
                "description": "Claude", "actualAmount": "-100", "amountBasis": "sgd", "paymentMethod": "sgdAccount",
                "movements": [["accountID": dbs.id.uuidString, "deltaAmount": delta]], "merchantOrLocation": NSNull(),
                "notes": NSNull(), "sourceExcerpt": text, "ambiguities": [String](), "currency": NSNull(),
                "currencyText": NSNull(), "toCurrency": NSNull(), "toCurrencyText": NSNull(), "unsupportedCurrencyText": "美元"]
            row.merge(extra) { $1 }
            let data = try JSONSerialization.data(withJSONObject: ["candidates": [row], "ambiguities": [String]()])
            return try #require(try ParsingCandidateValidator.decode(data, source: source, accounts: [ParsingAccount(dbs)],
                                                                     requiresCurrency: true).candidates.first)
        }
        let full = try decode(["toCurrency": "SGD", "toCurrencyText": "新币"], delta: "-135")
        #expect(full.currency == "USD" && full.secondCurrency == "SGD" && full.movements.first?.deltaCents == -13_500)
        #expect(full.ambiguities.isEmpty)
        let waiting = try decode([:], delta: "-100")
        #expect(waiting.movements == [ParsedAccountMovement(accountID: dbs.id, deltaCents: nil)] && waiting.ambiguities.isEmpty)
        #expect(ParsingContract.baseInstructions.contains("“100美元，DBS扣了135新币”"))
        #expect(OtherAIPrompt.text(notes: [], allNoteIDs: [], accounts: []).contains("ask which account was charged"))
    }

    // MARK: Search, CSV, backup

    @Test func searchFindsThePriceAndTheCharge() throws {
        try spend("100", from: dbs, charge: "135")
        try spend("15000", "KRW", from: dbs)
        let lines = try AccountStore.currencies(in: store)
        for word in ["100", "135", "15000", "Claude"] {
            #expect(LedgerSearch.find(word, in: try records(), currencies: lines).total >= 1, "\(word)")
        }
    }

    private func csv() throws -> String {
        let file = try LedgerCSVExporter.generate(in: store, startDate: day("2026-11-01"), endDate: day("2026-11-30"))
        return String(decoding: file.data, as: UTF8.self)
    }

    @Test func aCSVRoundTripKeepsPriceChargeAndTotals() throws {
        let id = try spend("100", from: dbs, charge: "135")
        let file = try csv()
        #expect(file.contains("-100.00,\"USD\"") && file.contains("-135.00") && file.contains("已补充"))
        #expect(try TransactionEditor().delete(id: id, in: store))
        let preview = try LedgerCSVImporter.preview(Data(file.utf8), in: store)
        #expect(preview.expenses.map(\.currency) == ["SGD"] && preview.expenses.map(\.cents) == [13_500])
        _ = try LedgerCSVImporter.commit(Data(file.utf8), expectedCount: 1, in: store)
        let record = try #require(try records().first)
        #expect(record.currencyCode == "USD" && record.actualAmountCents == -10_000 && !record.isAwaitingAmount)
        #expect(try totals("2026-11-01").summary(for: "SGD")?.expenseCents == 13_500)
        // History: no balance moves, and no USD line appears.
        #expect(try balance(dbs) == 100_000)
        #expect(try AccountStore.load(in: store).count == 3)
        #expect(try csv().contains("-100.00,\"USD\""))
    }

    @Test func aPendingRowIsNotImported() throws {
        try spend("100", from: dbs)
        let file = try csv()
        #expect(file.contains("待补充"))
        #expect(throws: LedgerCSVImportFailure.self) { try LedgerCSVImporter.preview(Data(file.utf8), in: store) }
        #expect(try records().count == 1)
    }

    @Test func aBackupBringsThemBack() throws {
        try spend("100", from: dbs, charge: "135")
        try spend("20", "AUD", from: wechat)
        let summaries = folder.appendingPathComponent("summaries.json")
        let backup = try StoreBackupMaker.make(from: store, summariesURL: summaries)
        let checked = try StoreRestore.check(backup)
        #expect(checked.summary.transactions == 2)
        for record in try records() { #expect(try TransactionEditor().delete(id: record.id, in: store)) }
        try StoreRestore.stage(checked, for: store)
        store = nil
        try StoreRestore.applyPending(to: storeURL, summariesURL: summaries)
        defer { StoreRestore.lastOutcome = nil }
        #expect(StoreRestore.lastOutcome == .restored)
        store = try StoreUpgrader.openContainer(StoreBackupMaker.configuration(storeURL))
        #expect(Set(try records().map(\.currencyCode)) == ["USD", "AUD"])
        #expect(try totals("2026-11-01").summary(for: "SGD")?.expenseCents == 13_500)
        #expect(try totals("2026-11-01").uncountedExpenses == 1)
    }
}
