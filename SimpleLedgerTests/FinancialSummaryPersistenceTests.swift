import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialSummaryPersistenceTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func draft(_ amount: String, date: Date, category: TransactionCategory = .meal,
                       income: Bool = false, payment: ManualAccountSelection = .unspecified) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.date = date
        draft.amountText = amount
        draft.description = "历史日期汇总验证"
        draft.type = income ? .personalIncome : .personalExpense
        draft.category = category
        draft.accountSelection = payment
        return draft
    }

    private func summary(_ store: ModelContainer, date: Date, period: FinancialSummaryPeriod = .day) throws -> FinancialSummary {
        try FinancialSummaryReader.load(in: store, period: period, containing: date)
    }

    @Test func historicalAddEditMoveCategoryDirectionAndDeleteRecalculateAfterReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("summary-history.store")
        let january = date("2024-01-31T12:00:00+08:00")
        let february = date("2024-02-01T12:00:00+08:00")
        var firstID: UUID!, secondID: UUID!, incomeID: UUID!

        try autoreleasepool {
            let store = try container(at: url)
            #expect(try summary(store, date: january).expenseCents == 0)
            firstID = try ManualTransactionSaver().save(draft("1.00", date: january, payment: .rmb), in: store)
            secondID = try ManualTransactionSaver().save(draft("2.50", date: january), in: store)
            incomeID = try ManualTransactionSaver().save(draft("9.00", date: january,
                category: .partTimeIncome, income: true), in: store)
            let result = try summary(store, date: january)
            #expect(result.expenseCents == 350)
            #expect(result.incomeCents == 900)
            #expect(result.netCents == 550)
            #expect(result.expenseTransactionCount == 2)
            #expect(try summary(store, date: january, period: .month).expenseCents == 350)
            #expect(try FinancialSummaryReader.previousDay(in: store, relativeTo: february) == result)
        }
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try summary(store, date: january).expenseCents == 350)
            var edit = try LedgerReader.loadDraft(id: firstID, in: store)
            edit.date = february
            edit.category = .transport
            edit.amountText = "2.00"
            #expect(try TransactionEditor().update(id: firstID, draft: edit, in: store))
            let januaryResult = try summary(store, date: january, period: .month)
            let februaryResult = try summary(store, date: february, period: .month)
            #expect(januaryResult.expenseCents == 250)
            #expect(januaryResult.expenseTransactionCount == 1)
            #expect(januaryResult.incomeCents == 900)
            #expect(februaryResult.expenseCents == 200)
            #expect(februaryResult.expenseCategories.map(\.category) == [.transport])
            #expect(februaryResult.expenseCategories.map(\.amountCents) == [200])
        }
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try summary(store, date: february).expenseCents == 200)
            var edit = try LedgerReader.loadDraft(id: secondID, in: store)
            edit.type = .personalIncome
            edit.category = .familyTransfer
            edit.amountText = "4.00"
            #expect(try TransactionEditor().update(id: secondID, draft: edit, in: store))
            let januaryResult = try summary(store, date: january)
            #expect(januaryResult.expenseCents == 0)
            #expect(januaryResult.expenseTransactionCount == 0)
            #expect(januaryResult.incomeCents == 1_300)
            #expect(januaryResult.incomeCategories.map(\.category) == [.familyTransfer, .partTimeIncome])
            #expect(try TransactionEditor().delete(id: incomeID, in: store))
            #expect(try TransactionEditor().delete(id: firstID, in: store))
            #expect(try summary(store, date: january).incomeCents == 400)
            #expect(try summary(store, date: february).expenseCents == 0)
        }
        try autoreleasepool {
            let store = try container(at: url)
            let januaryResult = try summary(store, date: january, period: .month)
            #expect(januaryResult.incomeCents == 400)
            #expect(januaryResult.netCents == 400)
            #expect(januaryResult.expenseCategories.isEmpty)
            #expect(try summary(store, date: february, period: .month).expenseTransactionCount == 0)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        }
    }

    @Test func committedReaderExcludesRawEntriesAndEveryUnapprovedState() throws {
        let store = try container()
        let selectedDate = date("2026-11-04T00:00:00+08:00")
        _ = try ManualTransactionSaver().save(draft("5.80", date: selectedDate, payment: .rmb), in: store)
        let context = ModelContext(store)
        context.autosaveEnabled = false
        for status in RawEntryStatus.allCases {
            context.insert(RawEntry(originalText: "未批准原文 999.99", createdAt: selectedDate, status: status))
        }
        let states: [(AIProcessingStatus, ReviewStatus, FinancialState)] = [
            (.notRequested, .notRequired, .needsReview),
            (.succeeded, .notRequired, .needsReview),
            (.notRequested, .needsReview, .approved),
            (.notRequested, .rejected, .approved),
            (.pending, .approved, .approved),
            (.processing, .approved, .approved),
            (.failed, .approved, .approved)
        ]
        var excluded: Set<UUID> = []
        for (ai, review, financial) in states {
            let record = LedgerTransaction(transactionDate: selectedDate, type: .personalExpense,
                category: .meal, transactionDescription: "尚未有效批准", amountCents: 99_999,
                originalInput: "只验证排除", aiProcessingStatus: ai, reviewStatus: review)
            try record.setFinancials(.init(actualAmountCents: -99_999, movements: []), state: financial)
            context.insert(record)
            excluded.insert(record.id)
        }
        // A legacy successful transcription without financial approval is not sufficient.
        let legacy = LedgerTransaction(transactionDate: selectedDate, type: .personalExpense,
            category: .meal, transactionDescription: "旧成功状态", amountCents: 99_999,
            originalInput: "未经财务确认", aiProcessingStatus: .succeeded, reviewStatus: .approved)
        context.insert(legacy)
        excluded.insert(legacy.id)
        try context.save()
        let result = try summary(store, date: selectedDate)
        #expect(result.expenseCents == 580)
        #expect(result.incomeCents == 0)
        #expect(result.netCents == -580)
        #expect(result.expenseTransactionCount == 1)
        #expect(result.excludedTransactionIDs == excluded)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == RawEntryStatus.allCases.count)
        #expect(legacy.financialVersion == nil)
    }

    @Test func freshReadsIgnoreUnsavedInsertEditAndDeleteWithoutSavingOtherContexts() throws {
        let store = try container()
        let selectedDate = date("2026-11-04T12:00:00+08:00")
        let firstID = try #require(try ManualTransactionSaver().save(draft("5.80", date: selectedDate), in: store))
        let secondID = try #require(try ManualTransactionSaver().save(draft("2.00", date: selectedDate), in: store))
        let baseline = try summary(store, date: selectedDate)
        let dirty = ModelContext(store)
        dirty.autosaveEnabled = false
        let rows = try dirty.fetch(LedgerTransaction.ledgerFetchDescriptor)
        let edited = try #require(rows.first { $0.id == firstID })
        let deleted = try #require(rows.first { $0.id == secondID })
        let originalModified = edited.modifiedAt
        edited.transactionDate = date("2026-12-01T12:00:00+08:00")
        edited.category = .transport
        try edited.setFinancials(.init(actualAmountCents: -10_000, movements: []), state: .approved)
        dirty.delete(deleted)
        dirty.insert(try draft("99.00", date: selectedDate).makeTransaction(id: UUID()))
        dirty.insert(RawEntry(originalText: "仍是草稿", createdAt: selectedDate))
        for _ in 0..<3 {
            #expect(try summary(store, date: selectedDate) == baseline)
            #expect(try summary(store, date: edited.transactionDate).expenseCents == 0)
        }
        #expect(dirty.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        dirty.rollback()
        let check = ModelContext(store)
        let saved = try #require(try check.fetch(LedgerTransaction.ledgerFetchDescriptor).first { $0.id == firstID })
        #expect(saved.modifiedAt == originalModified)
        #expect(saved.category == .meal)
        #expect(saved.actualAmountCents == -580)
        #expect(try summary(store, date: selectedDate) == baseline)
    }

    @Test func selectedPeriodDoesNotDependOnAccountBalanceOverflowOrInvalidOtherDates() throws {
        let store = try container()
        let selectedDate = date("2026-11-04T12:00:00+08:00")
        let otherDate = date("2026-12-01T12:00:00+08:00")
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let bank = SGDAccount(name: "极值账户", type: .bank, initialBalanceCents: Int64.max)
        context.insert(bank)
        try context.save()
        _ = try ManualTransactionSaver().save(draft("0.01", date: selectedDate,
            category: .familyTransfer, income: true, payment: .account(bank.id)), in: store)
        #expect(throws: FinancialError.overflow) { try FinancialLedgerReader.load(in: store) }
        let baseline = try summary(store, date: selectedDate)
        #expect(baseline.incomeCents == 1)
        #expect(baseline.expenseCents == 0)
        #expect(baseline.netCents == 1)

        let missingAccount = LedgerTransaction(transactionDate: otherDate, type: .personalExpense,
            category: .meal, transactionDescription: "其他日期引用缺失", amountCents: 100,
            originalInput: "保留异常值")
        try missingAccount.setFinancials(.init(actualAmountCents: -100,
            movements: [.init(accountID: UUID(), deltaCents: -100)], paymentMethod: .sgdAccount), state: .approved)
        context.insert(missingAccount)
        try context.save()
        #expect(try summary(store, date: selectedDate) == baseline)
        #expect(throws: FinancialError.accountNotFound) { try summary(store, date: otherDate) }
        #expect(try summary(store, date: selectedDate, period: .month).incomeCents == 1)
        #expect(bank.initialBalanceCents == Int64.max)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
    }
}
