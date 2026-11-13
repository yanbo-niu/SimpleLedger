import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 2.4 review of the 2.3 changes: category detail must equal the ledger's
/// category totals and follow edits/deletions; one-tap confirm and undo must
/// keep balances exact and never offer an undo that cannot work.
@MainActor
struct Release24ReviewTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func controller() -> PendingReviewController {
        PendingReviewController(store: CandidateReviewStore(
            paymentMemory: PaymentPreferenceStore(settings: PaymentHabitSettings(
                defaults: UserDefaults(suiteName: "release24-\(UUID())")!)),
            summaries: CandidateSummaryStore(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("release24-\(UUID()).json"))))
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func draft(_ amount: String, _ when: String, category: TransactionCategory = .meal,
                       income: Bool = false, payment: ManualAccountSelection = .unspecified) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.date = date(when)
        draft.amountText = amount
        draft.description = "分类明细核对"
        draft.type = income ? .personalIncome : .personalExpense
        draft.category = category
        draft.accountSelection = payment
        return draft
    }

    private func detail(_ category: TransactionCategory?, income: Bool, interval: DateInterval,
                        in store: ModelContainer) throws -> CategoryDetailReader.Result {
        let route = CategoryRoute(income: income, category: category, range: .custom,
                                  startDate: interval.start, endDate: interval.end)
        return try CategoryDetailReader.load(route: route, interval: interval, in: ModelContext(store))
    }

    private func ledgerTotal(_ category: TransactionCategory?, income: Bool, interval: DateInterval,
                             in store: ModelContainer) throws -> Int64? {
        let summary = try FinancialSummaryReader.load(in: store, startDate: interval.start,
                                                      endDate: interval.end.addingTimeInterval(-1))
        return (income ? summary.incomeCategories : summary.expenseCategories)
            .first { $0.category == category }?.amountCents
    }

    // MARK: Category detail vs ledger

    @Test func categoryDetailMatchesLedgerTotalsAcrossSingaporeMonthBoundary() throws {
        let store = try container()
        // 2026-10-31 23:59 SGT belongs to October, 2026-11-01 00:00 SGT to November.
        _ = try ManualTransactionSaver().save(draft("100.00", "2026-10-31T23:59:00+08:00"), in: store)
        _ = try ManualTransactionSaver().save(draft("5.80", "2026-11-01T00:00:00+08:00"), in: store)
        _ = try ManualTransactionSaver().save(draft("2.20", "2026-11-30T23:59:00+08:00", payment: .rmb), in: store)
        _ = try ManualTransactionSaver().save(draft("7.00", "2026-12-01T00:00:00+08:00"), in: store)
        _ = try ManualTransactionSaver().save(draft("3.00", "2026-11-05T12:00:00+08:00", category: .transport), in: store)
        _ = try ManualTransactionSaver().save(draft("500.00", "2026-11-05T12:00:00+08:00", category: .familyTransfer, income: true), in: store)
        // An unapproved record in range is excluded on both pages.
        let pendingID = try #require(try ManualTransactionSaver().save(draft("9.00", "2026-11-06T12:00:00+08:00"), in: store))
        let context = ModelContext(store)
        let pending = try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).first { $0.id == pendingID })
        pending.reviewStatus = .needsReview
        try context.save()

        let november = LedgerTransaction.transactionCalendar.dateInterval(of: .month, for: date("2026-11-15T12:00:00+08:00"))!
        let meals = try detail(.meal, income: false, interval: november, in: store)
        #expect(meals.records.count == 2)
        #expect(meals.totalCents == 800)
        #expect(try ledgerTotal(.meal, income: false, interval: november, in: store) == meals.totalCents)

        let transport = try detail(.transport, income: false, interval: november, in: store)
        #expect(transport.totalCents == 300)
        #expect(try ledgerTotal(.transport, income: false, interval: november, in: store) == 300)

        // Income and expense stay separate even for the same day.
        let family = try detail(.familyTransfer, income: true, interval: november, in: store)
        #expect(family.records.count == 1)
        #expect(family.totalCents == 50_000)
        #expect(try detail(.familyTransfer, income: false, interval: november, in: store).records.isEmpty)
    }

    @Test func editAndDeleteMoveRecordsBetweenCategoriesInDetailAndLedgerAlike() throws {
        let store = try container()
        let firstID = try #require(try ManualTransactionSaver().save(draft("5.80", "2026-11-03T12:00:00+08:00"), in: store))
        let secondID = try #require(try ManualTransactionSaver().save(draft("4.00", "2026-11-03T13:00:00+08:00"), in: store))
        let day = LedgerTransaction.transactionCalendar.dateInterval(of: .day, for: date("2026-11-03T12:00:00+08:00"))!

        // Editing from the category page uses the same TransactionEditor as the ledger.
        var edit = try LedgerReader.loadDraft(id: firstID, in: store)
        edit.category = .transport
        edit.amountText = "6.00"
        #expect(try TransactionEditor().update(id: firstID, draft: edit, in: store))
        #expect(try detail(.meal, income: false, interval: day, in: store).totalCents == 400)
        #expect(try detail(.transport, income: false, interval: day, in: store).totalCents == 600)
        #expect(try ledgerTotal(.meal, income: false, interval: day, in: store) == 400)
        #expect(try ledgerTotal(.transport, income: false, interval: day, in: store) == 600)

        #expect(try TransactionEditor().delete(id: secondID, in: store))
        #expect(try detail(.meal, income: false, interval: day, in: store).records.isEmpty)
        #expect(try ledgerTotal(.meal, income: false, interval: day, in: store) == nil)
    }

    // MARK: Confirm and undo

    private func seed(actuals: [Int64], accountID: UUID?, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "午饭", createdAt: created, status: .needsReview)
        let candidates = actuals.map { actual in
            ParsedTransactionCandidate(
                id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
                type: .personalExpense, category: .meal, transactionDescription: "午饭",
                actualAmountCents: actual, amountBasis: .sgd,
                paymentMethod: accountID == nil ? nil : .sgdAccount,
                movements: accountID.map { [ParsedAccountMovement(accountID: $0, deltaCents: actual)] } ?? [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: "午饭", ambiguities: [])
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(source),
                                          candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        for (index, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                                                       sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return source.id
    }

    @Test func confirmingAGroupWithNothingToPostOffersNoUndo() throws {
        let store = try container()
        let id = try seed(actuals: [], accountID: nil, in: store)
        let review = controller()
        review.load(sourceIDs: [id], in: store)
        #expect(review.confirm(try #require(review.group(for: id)), in: store))
        #expect(review.lastApproval == nil)
        let done = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        #expect(done.isCompleted)
        #expect(done.postedTransactionIDs.isEmpty)
    }

    @Test func undoRestoresTheAccountBalanceExactly() throws {
        let store = try container()
        let context = ModelContext(store)
        let bank = SGDAccount(name: "银行卡1", type: .bank, initialBalanceCents: 10_000)
        context.insert(bank)
        try context.save()
        let id = try seed(actuals: [-580], accountID: bank.id, in: store)

        let review = controller()
        review.load(sourceIDs: [id], in: store)
        #expect(review.confirm(try #require(review.group(for: id)), in: store))
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 9_420)

        review.undoLastApproval(in: store)
        #expect(review.errorMessage == nil)
        let restored = try FinancialLedgerReader.load(in: store)
        #expect(restored.balances[bank.id] ?? 10_000 == 10_000)
        #expect(restored.expenseCents == 0)
    }
}
