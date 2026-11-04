import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialSummaryRangeTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func range(_ start: String, _ end: String) throws -> DateInterval {
        try FinancialSummaryCalendar.customInterval(startDate: date(start), endDate: date(end))
    }

    private func snapshot(_ actual: Int64, at text: String, category: TransactionCategory? = .meal,
                          movements: [AccountMovement] = [], approved: Bool = true) -> FinancialSummaryRecord {
        FinancialSummaryRecord(record: FinancialRecord(id: UUID(), financials: TransactionFinancials(
            actualAmountCents: actual, movements: movements), isApproved: approved),
            date: date(text), category: category)
    }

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

    private func draft(_ amount: String, at text: String, income: Bool = false) -> ManualTransactionDraft {
        var value = ManualTransactionDraft()
        value.date = date(text)
        value.amountText = amount
        value.description = "年度与自定义范围验证"
        value.type = income ? .personalIncome : .personalExpense
        value.category = income ? .familyTransfer : .meal
        return value
    }

    private func year(_ store: ModelContainer, _ year: Int) throws -> FinancialSummary {
        try FinancialSummaryReader.load(in: store, period: .year,
            containing: date("\(year)-06-15T12:00:00+08:00"))
    }

    private func custom(_ store: ModelContainer, _ start: String, _ end: String) throws -> FinancialSummary {
        try FinancialSummaryReader.load(in: store, startDate: date(start), endDate: date(end))
    }

    @Test func annualBoundariesCoverLeapAndOrdinaryYearsInSingapore() {
        for (year, days) in [(2024, 366), (2025, 365)] {
            let interval = FinancialSummaryCalendar.interval(for: .year,
                containing: date("\(year)-12-31T23:59:59+08:00"))
            #expect(interval.start == date("\(year)-01-01T00:00:00+08:00"))
            #expect(interval.end == date("\(year + 1)-01-01T00:00:00+08:00"))
            #expect(LedgerTransaction.transactionCalendar.dateComponents([.day],
                from: interval.start, to: interval.end).day == days)
        }
        let singaporeNewYear = FinancialSummaryCalendar.interval(for: .year,
            containing: date("2023-12-31T16:00:00Z"))
        #expect(singaporeNewYear.start == date("2024-01-01T00:00:00+08:00"))
        #expect(FinancialSummaryCalendar.interval(for: .year,
            containing: date("2023-12-31T08:00:00-08:00")) == singaporeNewYear)
    }

    @Test func sameDayRangeIncludesTheWholeDayEvenWithReversedTimes() throws {
        let interval = try range("2024-02-29T23:59:59+08:00", "2024-02-29T00:00:00+08:00")
        #expect(interval.start == date("2024-02-29T00:00:00+08:00"))
        #expect(interval.end == date("2024-03-01T00:00:00+08:00"))
        #expect(!FinancialSummaryCalendar.contains(interval.start.addingTimeInterval(-0.001), in: interval))
        #expect(FinancialSummaryCalendar.contains(interval.start, in: interval))
        #expect(FinancialSummaryCalendar.contains(interval.end.addingTimeInterval(-0.001), in: interval))
        #expect(!FinancialSummaryCalendar.contains(interval.end, in: interval))
        let rows = [snapshot(-100, at: "2024-02-29T00:00:00+08:00"),
                    snapshot(300, at: "2024-02-29T23:59:59+08:00", category: .familyTransfer),
                    snapshot(-999, at: "2024-03-01T00:00:00+08:00")]
        let result = try FinancialSummaryEngine.calculate(records: rows, accountIDs: [], interval: interval)
        #expect(result.expenseCents == 100)
        #expect(result.incomeCents == 300)
        #expect(result.netCents == 200)
        #expect(result.expenseTransactionCount == 1)
        #expect(result.incomeTransactionCount == 1)
        #expect(result.personalTransactionCount == 2)
    }

    @Test func customRangesIncludeBothDatesAcrossMonthsLeapDaysAndYears() throws {
        for (start, last, end, days) in [
            ("2024-02-28", "2024-03-01", "2024-03-02", 3),
            ("2025-02-28", "2025-03-01", "2025-03-02", 2),
            ("2024-12-31", "2025-01-01", "2025-01-02", 2),
            ("2023-12-31", "2025-01-01", "2025-01-02", 368)
        ] {
            let interval = try range("\(start)T18:00:00+08:00", "\(last)T03:00:00+08:00")
            #expect(interval.start == date("\(start)T00:00:00+08:00"))
            #expect(interval.end == date("\(end)T00:00:00+08:00"))
            #expect(LedgerTransaction.transactionCalendar.dateComponents([.day],
                from: interval.start, to: interval.end).day == days)
        }
        let utc = try range("2024-12-30T16:00:00Z", "2025-01-01T15:59:59Z")
        let travel = try range("2024-12-30T08:00:00-08:00", "2025-01-01T07:59:59-08:00")
        #expect(utc == travel)
        #expect(utc.start == date("2024-12-31T00:00:00+08:00"))
        #expect(utc.end == date("2025-01-02T00:00:00+08:00"))
    }

    @Test func reversedDatesAndNonfiniteDatesAreRejected() throws {
        #expect(throws: FinancialSummaryDateError.invalidRange) {
            try range("2025-01-01T00:00:00+08:00", "2024-12-31T23:59:59+08:00")
        }
        let valid = date("2024-02-29T00:00:00+08:00")
        for invalid in [Date(timeIntervalSinceReferenceDate: .infinity),
                        Date(timeIntervalSinceReferenceDate: -.infinity),
                        Date(timeIntervalSinceReferenceDate: .nan)] {
            #expect(throws: FinancialSummaryDateError.invalidDate) {
                try FinancialSummaryCalendar.customInterval(startDate: invalid, endDate: valid)
            }
            #expect(throws: FinancialSummaryDateError.invalidDate) {
                try FinancialSummaryCalendar.customInterval(startDate: valid, endDate: invalid)
            }
        }
    }

    @Test func previousDayAndCustomQueriesShareHalfOpenBoundariesForSourceTimestamps() throws {
        for (reference, previous) in [("2025-01-01T23:00:00+08:00", "2024-12-31"),
                                      ("2024-03-01T08:00:00+08:00", "2024-02-29")] {
            let yesterday = FinancialSummaryCalendar.previousDay(relativeTo: date(reference))
            let custom = try range("\(previous)T23:59:59+08:00", "\(previous)T00:00:00+08:00")
            #expect(yesterday == custom)
            // The future unfinished-source reader can use these same instant
            // boundaries for RawEntry.createdAt without deriving approval here.
            let timestamps = [yesterday.start.addingTimeInterval(-1), yesterday.start,
                              yesterday.end.addingTimeInterval(-0.001), yesterday.end]
            #expect(timestamps.map { FinancialSummaryCalendar.contains($0, in: custom) }
                == [false, true, true, false])
            #expect(yesterday.end != date(reference))
        }
    }

    @Test func yearlyTotalsAndCountsUseActualAcrossDatesAndIgnoreZeroAndUnapproved() throws {
        let bank = UUID()
        let interval = FinancialSummaryCalendar.interval(for: .year, containing: date("2024-02-29T12:00:00+08:00"))
        let unapproved = snapshot(-99_999, at: "2024-02-29T12:00:00+08:00", approved: false)
        let rows = [snapshot(-580, at: "2024-01-01T00:00:00+08:00"),
                    snapshot(-1_000, at: "2024-02-29T23:59:59+08:00", category: .transport,
                        movements: [.init(accountID: bank, deltaCents: -2_000)]),
                    snapshot(5_000, at: "2024-06-01T00:00:00+08:00", category: .familyTransfer),
                    snapshot(200, at: "2024-12-31T23:59:59+08:00", category: .otherIncome),
                    snapshot(0, at: "2024-03-01T00:00:00+08:00",
                        movements: [.init(accountID: bank, deltaCents: 10_000)]), unapproved,
                    snapshot(-999, at: "2023-12-31T23:59:59+08:00"),
                    snapshot(999, at: "2025-01-01T00:00:00+08:00")]
        let result = try FinancialSummaryEngine.calculate(records: rows, accountIDs: [bank], interval: interval)
        #expect(result.expenseCents == 1_580)
        #expect(result.incomeCents == 5_200)
        #expect(result.netCents == 3_620)
        #expect(result.expenseTransactionCount == 2)
        #expect(result.incomeTransactionCount == 2)
        #expect(result.personalTransactionCount == 4)
        #expect(result.expenseCategories.map(\.category) == [.meal, .transport])
        #expect(result.expenseCategories.map(\.amountCents) == [580, 1_000])
        #expect(result.incomeCategories.map(\.category) == [.familyTransfer, .otherIncome])
        #expect(result.incomeCategories.map(\.amountCents) == [5_000, 200])
        #expect(result.excludedTransactionIDs == [unapproved.record.id])
        #expect(try FinancialSummaryEngine.calculate(records: Array(rows.reversed()),
            accountIDs: [bank], interval: interval) == result)
    }

    @Test func multiYearRangesPreserveIntegerPrecisionAndRejectGrossOverflow() throws {
        let interval = try range("2023-12-31T00:00:00+08:00", "2025-01-01T00:00:00+08:00")
        let large: Int64 = 9_007_199_254_740_993
        let rows = [snapshot(-large, at: "2023-12-31T00:00:00+08:00"),
                    snapshot(large + 1, at: "2025-01-01T00:00:00+08:00", category: .familyTransfer)]
        let result = try FinancialSummaryEngine.calculate(records: rows, accountIDs: [], interval: interval)
        #expect(result.expenseCents == large)
        #expect(result.incomeCents == large + 1)
        #expect(result.netCents == 1)
        #expect(result.personalTransactionCount == 2)
        for amounts in [[Int64.max, 1], [-Int64.max, -1], [Int64.min, 0]] {
            let overflowing = [snapshot(amounts[0], at: "2023-12-31T00:00:00+08:00"),
                               snapshot(amounts[1], at: "2025-01-01T00:00:00+08:00")]
            #expect(throws: FinancialError.overflow) {
                try FinancialSummaryEngine.calculate(records: overflowing, accountIDs: [], interval: interval)
            }
        }
    }

    @Test func annualAndCustomReadersMatchCommittedFormalTransactionsWithoutChangingAccounts() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let bank = SGDAccount(name: "年度银行", type: .bank, initialBalanceCents: 100_000)
        let cash = SGDAccount(name: "年度现金", type: .cash, initialBalanceCents: 2_000)
        context.insert(bank)
        context.insert(cash)
        func insert(_ actual: Int64, _ day: String, _ category: TransactionCategory? = .meal,
                    _ movements: [AccountMovement] = [], _ payment: PaymentMethod? = nil,
                    _ state: FinancialState = .approved) throws -> LedgerTransaction {
            let transaction = LedgerTransaction(transactionDate: date("\(day)T12:00:00+08:00"),
                type: actual > 0 ? .personalIncome : (actual < 0 ? .personalExpense : .nonPersonalPayment),
                category: category, transactionDescription: "正式范围测试", amountCents: actual.magnitude == 0 ? 1 : Int64(actual.magnitude),
                originalInput: "保留正式记录")
            try transaction.setFinancials(.init(actualAmountCents: actual, movements: movements,
                paymentMethod: payment), state: state)
            context.insert(transaction)
            return transaction
        }
        _ = try insert(-125, "2023-12-31")
        _ = try insert(-580, "2024-01-01", .meal, [.init(accountID: bank.id, deltaCents: -580)], .sgdAccount)
        _ = try insert(-800, "2024-02-29", .meal, [], .rmb)
        _ = try insert(-200, "2024-03-01", .transport)
        _ = try insert(-1_000, "2024-07-15", .meal, [.init(accountID: bank.id, deltaCents: -2_000)], .sgdAccount)
        _ = try insert(50_000, "2024-06-01", .familyTransfer, [.init(accountID: bank.id, deltaCents: 50_000)])
        _ = try insert(2_000, "2024-12-31", .otherIncome, [.init(accountID: bank.id, deltaCents: 2_000)])
        _ = try insert(-400, "2025-01-01", .groceries)
        _ = try insert(9_999, "2025-01-02", .otherIncome)
        _ = try insert(0, "2024-04-01", nil, [.init(accountID: bank.id, deltaCents: -1_200)])
        _ = try insert(0, "2024-04-02", nil, [.init(accountID: bank.id, deltaCents: 10_000)])
        _ = try insert(0, "2024-04-03", nil, [.init(accountID: bank.id, deltaCents: -5_000), .init(accountID: cash.id, deltaCents: 5_000)])
        _ = try insert(0, "2024-04-04", nil, [.init(accountID: cash.id, deltaCents: 300)])
        let pending = try insert(-99_999, "2024-02-29", .meal, [], nil, .needsReview)
        let rejected = try insert(99_999, "2024-06-01", .familyTransfer)
        rejected.reviewStatus = .rejected
        let processing = try insert(-99_999, "2024-07-15")
        processing.aiProcessingStatus = .processing
        for status in RawEntryStatus.allCases {
            context.insert(RawEntry(originalText: "原文金额 99999 不计汇总", createdAt: date("2024-02-29T12:00:00+08:00"), status: status))
        }
        try context.save()
        let before = try FinancialLedgerReader.load(in: store)
        #expect(before.balances == [bank.id: 153_220, cash.id: 7_300])
        let annual = try year(store, 2024)
        #expect(annual.expenseCents == 2_580)
        #expect(annual.incomeCents == 52_000)
        #expect(annual.netCents == 49_420)
        #expect(annual.expenseTransactionCount == 4)
        #expect(annual.incomeTransactionCount == 2)
        #expect(annual.personalTransactionCount == 6)
        #expect(annual.expenseCategories.map(\.category) == [.meal, .transport])
        #expect(annual.expenseCategories.map(\.amountCents) == [2_380, 200])
        #expect(annual.incomeCategories.map(\.amountCents) == [50_000, 2_000])
        #expect(annual.excludedTransactionIDs == [pending.id, rejected.id, processing.id])
        let selected = try custom(store, "2023-12-31T23:59:59+08:00", "2025-01-01T00:00:00+08:00")
        #expect(selected.expenseCents == 3_105)
        #expect(selected.incomeCents == 52_000)
        #expect(selected.netCents == 48_895)
        #expect(selected.expenseTransactionCount == 6)
        #expect(selected.incomeTransactionCount == 2)
        #expect(selected.personalTransactionCount == 8)
        // Independently inspect only the fixture's known approved formal IDs.
        let excluded = Set([pending.id, rejected.id, processing.id])
        let formal = try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { !excluded.contains($0.id) && $0.transactionDate >= date("2023-12-31T00:00:00+08:00")
                && $0.transactionDate < date("2025-01-02T00:00:00+08:00") }
        let actuals = try formal.map { try #require($0.actualAmountCents) }
        #expect(actuals.filter { $0 < 0 }.reduce(Int64(0)) { $0 - $1 } == selected.expenseCents)
        #expect(actuals.filter { $0 > 0 }.reduce(Int64(0), +) == selected.incomeCents)
        #expect(actuals.reduce(Int64(0), +) == selected.netCents)
        #expect(actuals.filter { $0 != 0 }.count == selected.personalTransactionCount)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(bank.initialBalanceCents == 100_000)
        #expect(cash.initialBalanceCents == 2_000)
        #expect(!context.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 16)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == RawEntryStatus.allCases.count)
    }

    @Test func crossYearEditsAndDeletionRefreshBothRangesAfterDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("annual-history.store")
        var firstID: UUID!, secondID: UUID!, incomeID: UUID!
        try autoreleasepool {
            let store = try container(at: url)
            firstID = try ManualTransactionSaver().save(draft("1.00", at: "2024-12-31T12:00:00+08:00"), in: store)
            secondID = try ManualTransactionSaver().save(draft("2.50", at: "2025-01-01T12:00:00+08:00"), in: store)
            incomeID = try ManualTransactionSaver().save(draft("9.00", at: "2024-12-31T12:00:00+08:00", income: true), in: store)
            #expect(try year(store, 2024).netCents == 800)
            #expect(try year(store, 2025).expenseCents == 250)
        }
        try autoreleasepool {
            let store = try container(at: url)
            var edit = try LedgerReader.loadDraft(id: firstID, in: store)
            edit.date = date("2025-01-01T23:00:00+08:00")
            edit.amountText = "2.00"
            edit.category = .transport
            #expect(try TransactionEditor().update(id: firstID, draft: edit, in: store))
            #expect(try year(store, 2024).expenseCents == 0)
            #expect(try year(store, 2024).incomeCents == 900)
            #expect(try year(store, 2025).expenseCents == 450)
            let selected = try custom(store, "2024-12-31T12:00:00+08:00", "2025-01-01T12:00:00+08:00")
            #expect(selected.expenseCents == 450)
            #expect(selected.incomeCents == 900)
            #expect(selected.netCents == 450)
            #expect(selected.personalTransactionCount == 3)
        }
        try autoreleasepool {
            let store = try container(at: url)
            var edit = try LedgerReader.loadDraft(id: secondID, in: store)
            edit.type = .personalIncome
            edit.category = .familyTransfer
            edit.amountText = "4.00"
            #expect(try TransactionEditor().update(id: secondID, draft: edit, in: store))
            let selected = try custom(store, "2024-12-31T00:00:00+08:00", "2025-01-01T23:59:59+08:00")
            #expect(selected.expenseCents == 200)
            #expect(selected.incomeCents == 1_300)
            #expect(selected.netCents == 1_100)
            #expect(selected.expenseTransactionCount == 1)
            #expect(selected.incomeTransactionCount == 2)
            #expect(try TransactionEditor().delete(id: firstID, in: store))
            #expect(try TransactionEditor().delete(id: incomeID, in: store))
        }
        try autoreleasepool {
            let store = try container(at: url)
            #expect(try year(store, 2024).personalTransactionCount == 0)
            let final = try year(store, 2025)
            #expect(final.expenseCents == 0)
            #expect(final.incomeCents == 400)
            #expect(final.netCents == 400)
            #expect(final.incomeTransactionCount == 1)
            #expect(final.personalTransactionCount == 1)
            #expect(try custom(store, "2024-12-31T00:00:00+08:00", "2025-01-01T00:00:00+08:00").incomeCents == 400)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        }
    }

    @Test func annualAndCustomReadsIgnoreUnsavedInsertEditAndDelete() throws {
        let store = try container()
        let firstID = try #require(try ManualTransactionSaver().save(draft("5.80", at: "2024-12-31T12:00:00+08:00"), in: store))
        let secondID = try #require(try ManualTransactionSaver().save(draft("2.00", at: "2024-12-31T12:00:00+08:00"), in: store))
        let baseline = try year(store, 2024)
        let rangeBaseline = try custom(store, "2024-12-31T00:00:00+08:00", "2025-01-01T00:00:00+08:00")
        let dirty = ModelContext(store)
        dirty.autosaveEnabled = false
        let rows = try dirty.fetch(LedgerTransaction.ledgerFetchDescriptor)
        let edited = try #require(rows.first { $0.id == firstID })
        edited.transactionDate = date("2025-01-02T12:00:00+08:00")
        try edited.setFinancials(.init(actualAmountCents: -10_000, movements: []), state: .approved)
        dirty.delete(try #require(rows.first { $0.id == secondID }))
        dirty.insert(try draft("99.00", at: "2024-12-31T12:00:00+08:00").makeTransaction(id: UUID()))
        dirty.insert(RawEntry(originalText: "尚未保存", createdAt: date("2024-12-31T12:00:00+08:00")))
        for _ in 0..<3 {
            #expect(try year(store, 2024) == baseline)
            #expect(try year(store, 2025).personalTransactionCount == 0)
            #expect(try custom(store, "2024-12-31T23:59:59+08:00", "2025-01-01T12:00:00+08:00") == rangeBaseline)
        }
        #expect(dirty.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        dirty.rollback()
        #expect(try year(store, 2024) == baseline)
    }

    @Test func emptyAndZeroOnlyRangesReturnZeroWhileReversedReaderRangeFails() throws {
        let store = try container()
        _ = try ManualTransactionSaver().save(draft("5.80", at: "2023-12-31T12:00:00+08:00"), in: store)
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let bank = SGDAccount(name: "只含往来", type: .bank, initialBalanceCents: 1_000)
        let movement = LedgerTransaction(transactionDate: date("2024-02-29T12:00:00+08:00"),
            type: .balanceAdjustment, transactionDescription: "仅账户调整", amountCents: 50, originalInput: "明确调整")
        try movement.setFinancials(.init(actualAmountCents: 0,
            movements: [.init(accountID: bank.id, deltaCents: 50)]), state: .approved)
        context.insert(bank)
        context.insert(movement)
        try context.save()
        for result in [try year(store, 2024), try year(store, 2025),
                       try custom(store, "2024-02-29T00:00:00+08:00", "2024-02-29T23:59:59+08:00"),
                       try custom(store, "2024-03-01T00:00:00+08:00", "2024-12-31T23:59:59+08:00")] {
            #expect(result.expenseCents == 0)
            #expect(result.incomeCents == 0)
            #expect(result.netCents == 0)
            #expect(result.expenseTransactionCount == 0)
            #expect(result.incomeTransactionCount == 0)
            #expect(result.personalTransactionCount == 0)
            #expect(result.expenseCategories.isEmpty)
            #expect(result.incomeCategories.isEmpty)
        }
        #expect(throws: FinancialSummaryDateError.invalidRange) {
            try custom(store, "2025-01-01T00:00:00+08:00", "2024-12-31T00:00:00+08:00")
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == 1_050)
    }
}
