import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 3.5（2026-12-22 全面检查）：每个修复一项测试，修复前失败、修复后通过。
@MainActor
struct Release35Tests {
    private let created = Date(timeIntervalSince1970: 1_797_000_000)
    private let curry = "吃咖喱饭花了8新币 但是是用微信付的款 付了41.33元人民币"

    private func container() throws -> ModelContainer {
        try StoreUpgrader.openContainer(ModelConfiguration(schema: SchemaV3.schema, isStoredInMemoryOnly: true,
                                                           cloudKitDatabase: .none))
    }

    /// `currencies`: the first is the primary (or only) currency; each starts at 500.00.
    private func account(_ name: String, _ type: SGDAccountType, _ currencies: [String],
                         in store: ModelContainer) throws -> AccountGroupSnapshot {
        var draft = AccountDraft(defaultCurrency: currencies[0])
        draft.name = name
        try draft.setType(type)
        if type == .bank { draft.setPrimary(currencies[0]) }
        for code in currencies.dropFirst() { draft.addLine(code) }
        for line in draft.lines { draft.setBalanceText("500", for: line.id) }
        let id = try #require(try AccountSaver().save(draft, in: store))
        return try #require(try AccountStore.groups(in: store).first { $0.id == id })
    }

    private func line(_ group: AccountGroupSnapshot, _ currency: String) throws -> UUID {
        try #require(group.lines.first { $0.currency == currency }?.id)
    }

    private func balance(_ line: UUID, in store: ModelContainer) throws -> Int64? {
        try FinancialLedgerReader.load(in: store).balances[line]
    }

    private func memo(_ text: String, in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let entry = RawEntry(originalText: text, createdAt: created)
        entry.locationCodeRaw = "SG"
        context.insert(entry)
        try context.save()
        return RawEntrySourceSnapshot(entry)
    }

    private func transactions(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
    }

    // MARK: 其他 AI, two amounts in two currencies

    /// Pastes one answer row for one note and returns the 待确认 candidate.
    private func paste(_ row: String, note text: String, in store: ModelContainer) throws
        -> (source: RawEntrySourceSnapshot, candidate: ParsedTransactionCandidate) {
        let source = try memo(text, in: store)
        let csv = OtherAICSVColumn.header + "\n" + OtherAINoteID.make(for: source.id, among: [source.id]) + "," + row
        guard case let .done(result) = try OtherAIImport.run(csv, in: store) else {
            Issue.record("expected a readable CSV")
            throw CancellationError()
        }
        #expect(result.addedRows == 1)
        let group = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        return (source, try #require(group.candidates.first))
    }

    private func confirm(_ source: RawEntrySourceSnapshot, in store: ModelContainer) throws -> LedgerTransaction {
        let controller = PendingReviewController()
        controller.load(sourceIDs: [source.id], in: store)
        let group = try #require(controller.group(for: source.id))
        #expect(group.blockReason == nil)
        #expect(controller.confirm(group, in: store))
        return try #require(try transactions(store).first { $0.sourceRawEntryID == source.id })
    }

    @Test func otherAIFillsTheActualChargeWhenTheNoteStatesIt() throws {
        let store = try container()
        let wechat = try account("微信", .other, ["CNY"], in: store)
        let (source, candidate) = try paste("expense,8,SGD,正餐,微信,,41.33,CNY,,咖喱饭,,", note: curry, in: store)
        #expect(candidate.currency == "SGD" && candidate.actualAmountCents == -800)
        #expect(candidate.secondCurrency == "CNY" && candidate.ambiguities.isEmpty)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: wechat.id, deltaCents: -4_133)])
        let posted = try confirm(source, in: store)
        #expect(!posted.isAwaitingAmount && posted.currencyCode == "SGD")
        #expect(try balance(line(wechat, "CNY"), in: store) == 50_000 - 4_133)
        #expect(ForeignActivityReader.pendingCount(in: store) == 0)
    }

    @Test func otherAIWithoutTheChargeStillWaits() throws {
        let store = try container()
        let wechat = try account("微信", .other, ["CNY"], in: store)
        let (source, candidate) = try paste("expense,8,SGD,正餐,微信,,,,,咖喱饭,,", note: "咖喱饭8新币 微信付的", in: store)
        #expect(candidate.secondCurrency == "CNY" && candidate.movements.first?.deltaCents == nil)
        #expect(try confirm(source, in: store).isAwaitingAmount)
        #expect(try balance(line(wechat, "CNY"), in: store) == 50_000)
    }

    /// `to_*` repeated in the same currency must not turn into a charge or change the amount.
    @Test func otherAISameCurrencyChargeIsIgnored() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, ["SGD"], in: store)
        let (_, candidate) = try paste("expense,8,SGD,正餐,DBS,,7,SGD,,咖喱饭,,", note: "咖喱饭8新币 DBS", in: store)
        #expect(candidate.secondCurrency == nil && candidate.actualAmountCents == -800)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: dbs.id, deltaCents: -800)])
    }

    @Test func otherAIPromptSaysWhereTheActualChargeGoes() {
        let id = UUID()
        let note = OtherAIPrompt.Note(id: id, text: curry, createdAt: created, location: "SG")
        let text = OtherAIPrompt.text(notes: [note], allNoteIDs: [id], accounts: [])
        #expect(text.contains("to_amount and to_currency = what my account was actually charged"))
    }

    // MARK: 待确认 card, quick fixes

    /// A pending candidate whose amount or account is still missing.
    private func pending(currency: String, second: String?, amount: Int64?, account: UUID?,
                         ambiguities: [String], in store: ModelContainer) throws
        -> (controller: PendingReviewController, group: PendingReviewGroup, candidateID: UUID) {
        let source = try memo("微信买饭", in: store)
        let candidate = ParsedTransactionCandidate(
            id: UUID(), transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "买饭", actualAmountCents: amount, amountBasis: amount == nil ? .unknown : .sgd,
            paymentMethod: account == nil ? nil : .sgdAccount,
            movements: account.map { [ParsedAccountMovement(accountID: $0, deltaCents: nil)] } ?? [],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: ambiguities,
            currency: currency, secondCurrency: second)
        let context = ModelContext(store)
        let parsed = ParsedCandidateGroup(id: UUID(), source: source, candidates: [candidate], ambiguities: [])
        context.insert(PendingCandidateGroup(parsed: parsed))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                   sourceRawEntryID: source.id, position: 0))
        let entryID = source.id
        try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == entryID })).first?.status = .needsReview
        try context.save()
        let controller = PendingReviewController()
        controller.load(sourceIDs: [source.id], in: store)
        return (controller, try #require(controller.group(for: source.id)), candidate.id)
    }

    @Test func fillingTheAmountOnTheCardNeverBecomesTheChargeInAnotherCurrency() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, ["SGD"], in: store)
        let (controller, group, id) = try pending(currency: "JPY", second: "SGD", amount: nil, account: dbs.id,
                                                  ambiguities: [CandidateIssueText.needsAmount], in: store)
        controller.fillAmount("480", candidateID: id, in: group, container: store)
        #expect(controller.errorMessage == nil)
        // ¥480 must not take SGD 480 off the card: the charge waits.
        #expect(try confirm(group.snapshot.source, in: store).isAwaitingAmount)
        #expect(try balance(line(dbs, "SGD"), in: store) == 50_000)
    }

    @Test func choosingAnAccountInAnotherCurrencyOnTheCardWaitsForItsCharge() throws {
        let store = try container()
        let wechat = try account("微信", .other, ["CNY"], in: store)
        let (controller, group, id) = try pending(currency: "SGD", second: nil, amount: -930, account: nil,
                                                  ambiguities: [CandidateIssueText.needsAccountChoice], in: store)
        controller.chooseAccount(wechat.id, candidateID: id, in: group, container: store)
        #expect(controller.errorMessage == nil)
        #expect(try confirm(group.snapshot.source, in: store).isAwaitingAmount)
        #expect(try balance(line(wechat, "CNY"), in: store) == 50_000)
    }

    // MARK: 兑换／转账

    @Test func changingACurrencyDropsTheCopiedAmount() {
        var draft = ExchangeDraft(currency: "SGD")
        draft.setFromAmount("100")
        draft.setToCurrency("JPY")
        #expect(draft.to.amountText.isEmpty) // SGD 100 is not JPY 100
        draft.setToCurrency("SGD")
        #expect(draft.to.amountText == "100")
        draft.setFromCurrency("CNY")
        #expect(draft.to.amountText.isEmpty)
        // A figure the user typed stays.
        draft.setToAmount("88")
        draft.setToCurrency("JPY")
        #expect(draft.to.amountText == "88")
    }

    // MARK: Editing a saved record

    @Test func changingTheCurrencyOfASavedRecordKeepsItsAccount() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, ["SGD", "CNY"], in: store)
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "20"
        draft.description = "午饭"
        draft.accountSelection = .account(try line(dbs, "SGD"))
        let id = try #require(try ManualTransactionSaver().save(draft, in: store))

        var edit = try LedgerReader.loadDraft(id: id, in: store)
        let accounts = try AccountStore.load(in: store), groups = try AccountStore.groups(in: store)
        edit.remapAccount(accounts: accounts, groups: groups)
        #expect(edit.accountSelection == .keepExisting) // opening changes nothing
        edit.currency = "CNY"
        edit.remapAccount(accounts: accounts, groups: groups)
        #expect(try TransactionEditor().update(id: id, draft: edit, in: store))
        #expect(try balance(line(dbs, "SGD"), in: store) == 50_000)
        #expect(try balance(line(dbs, "CNY"), in: store) == 48_000)
    }

    // MARK: Payment habits

    @Test func habitsAreLearnedForACardsSecondCurrency() throws {
        let store = try container()
        let dbs = try account("DBS", .bank, ["SGD", "CNY"], in: store)
        let memory = PaymentPreferenceStore(settings: PaymentHabitSettings(
            defaults: try #require(UserDefaults(suiteName: "Release35.\(UUID().uuidString)"))))
        for currency in ["SGD", "CNY"] {
            let source = try memo("买饭 \(currency)", in: store)
            let candidate = ParsedTransactionCandidate(
                id: UUID(), transactionDate: created, type: .personalExpense,
                category: currency == "SGD" ? .meal : .transport, transactionDescription: "记录",
                actualAmountCents: -500, amountBasis: .sgd, paymentMethod: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: dbs.id, deltaCents: -500)],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [],
                currency: currency)
            let context = ModelContext(store)
            let parsed = ParsedCandidateGroup(id: UUID(), source: source, candidates: [candidate], ambiguities: [])
            context.insert(PendingCandidateGroup(parsed: parsed))
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: 0))
            let entryID = source.id
            try context.fetch(FetchDescriptor<RawEntry>(predicate: #Predicate { $0.id == entryID })).first?.status = .needsReview
            try context.save()
            let review = CandidateReviewStore(paymentMemory: memory)
            _ = try review.approve(review.prepareApproval(groupID: parsed.id, expectedRevision: 0, in: store), in: store)
        }
        let learned = try memory.summaries(in: store, accounts: AccountStore.groups(in: store).map(ParsingAccount.init))
        #expect(Set(learned.map(\.category)) == [.meal, .transport])
        #expect(learned.allSatisfy { $0.accountID == dbs.id })
    }

    // MARK: Where a record came from

    @Test func originTellsImportedAndManuallyFilledRecordsApart() throws {
        let store = try container()
        var draft = ManualTransactionDraft()
        draft.currency = "SGD"
        draft.amountText = "12"
        draft.description = "午饭"
        let source = try memo("午饭 12", in: store)
        let filled = try #require(try ManualTransactionSaver().save(draft, source: source, in: store))
        #expect(try #require(try TransactionDetailReader.load(id: filled, in: store)).originText.hasPrefix("手动记账"))

        let file = try LedgerCSVExporter.generate(in: store, startDate: .now, endDate: .now).data
        let target = try container()
        _ = try LedgerCSVImporter.commit(file, expectedCount: 1, in: target)
        let imported = try #require(try transactions(target).first)
        #expect(try #require(try TransactionDetailReader.load(id: imported.id, in: target)).originText.hasPrefix("CSV 导入"))
    }

    // MARK: Wording

    @Test func balanceErrorsDoNotCallEveryAccountAnSGDAccount() {
        for error in [FinancialError.invalidMovements, .accountNotFound] {
            #expect(error.localizedDescription.contains("SGD") == false)
        }
    }

    // MARK: Speed

    @Test func sixtyNotificationTextsReadTheRecordsOnce() throws {
        let store = try container()
        let context = ModelContext(store)
        for day in 0..<1_100 {
            for index in 0..<8 {
                let date = Date.now.addingTimeInterval(-Double(day) * 86_400)
                var draft = ManualTransactionDraft()
                draft.currency = "SGD"
                draft.date = LedgerTransaction.transactionCalendar.startOfDay(for: date)
                draft.amountText = "\(index + 1)"
                draft.description = "记录"
                context.insert(try draft.makeTransaction(id: UUID()))
            }
        }
        try context.save()
        let clock = ContinuousClock()
        let one = clock.measure { _ = DailyNotificationContentBuilder.make(in: store, fireDate: .now) }
        let days = (0..<60).map { Date.now.addingTimeInterval(Double($0 - 5) * 86_400) }
        var together: [DailyNotificationContent] = []
        let sixty = clock.measure { together = DailyNotificationContentBuilder.make(in: store, fireDates: days) }
        #expect(together[5].body.contains("8"))
        #expect(together[59] != together[5])
        // One read for all days: nowhere near sixty separate reads.
        #expect(sixty < one * 20)
        print("MEASURE sixty texts \(sixty)")
        let ledger = try clock.measure { _ = try FinancialLedgerReader.load(in: store) }
        print("MEASURE one text \(one); one full balance calculation \(ledger)")
    }
}
