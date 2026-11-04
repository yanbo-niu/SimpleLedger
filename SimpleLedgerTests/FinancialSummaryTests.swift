import Foundation
import Testing
@testable import SimpleLedger

@MainActor
struct FinancialSummaryTests {
    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private var day: DateInterval {
        FinancialSummaryCalendar.interval(for: .day, containing: date("2026-11-04T12:00:00+08:00"))
    }

    private func record(
        _ actual: Int64, category: TransactionCategory? = .meal,
        at date: Date? = nil, movements: [AccountMovement] = [],
        payment: PaymentMethod? = nil, approved: Bool = true
    ) -> FinancialSummaryRecord {
        FinancialSummaryRecord(
            record: FinancialRecord(id: UUID(), financials: TransactionFinancials(
                actualAmountCents: actual, movements: movements, paymentMethod: payment
            ), isApproved: approved), date: date ?? day.start, category: category
        )
    }

    private func calculate(_ records: [FinancialSummaryRecord], accounts: Set<UUID> = []) throws -> FinancialSummary {
        try FinancialSummaryEngine.calculate(records: records, accountIDs: accounts, interval: day)
    }

    @Test func singaporeDayUsesMidnightRatherThanUTCOrReferenceTime() {
        let beforeMidnight = FinancialSummaryCalendar.interval(for: .day,
            containing: date("2026-11-03T15:59:59Z"))
        #expect(beforeMidnight.start == date("2026-11-02T16:00:00Z"))
        #expect(beforeMidnight.end == date("2026-11-03T16:00:00Z"))
        let atMidnight = FinancialSummaryCalendar.interval(for: .day,
            containing: date("2026-11-03T16:00:00Z"))
        #expect(atMidnight == day)
        #expect(day.end == date("2026-11-04T16:00:00Z"))
        // The same instant written in a travel time zone has the same result.
        #expect(FinancialSummaryCalendar.interval(for: .day,
            containing: date("2026-11-03T08:00:00-08:00")) == day)
    }

    @Test func monthBoundariesCoverLeapFebruaryAndDecember() {
        let leap = FinancialSummaryCalendar.interval(for: .month,
            containing: date("2024-02-29T23:59:59+08:00"))
        #expect(leap.start == date("2024-02-01T00:00:00+08:00"))
        #expect(leap.end == date("2024-03-01T00:00:00+08:00"))
        let ordinary = FinancialSummaryCalendar.interval(for: .month,
            containing: date("2025-02-28T15:00:00+08:00"))
        #expect(ordinary.end == date("2025-03-01T00:00:00+08:00"))
        let december = FinancialSummaryCalendar.interval(for: .month,
            containing: date("2026-12-31T23:59:59+08:00"))
        #expect(december.start == date("2026-12-01T00:00:00+08:00"))
        #expect(december.end == date("2027-01-01T00:00:00+08:00"))
    }

    @Test func previousDayIsRelativeToSuppliedSingaporeDayIncludingFutureTargets() {
        for (reference, start, end) in [
            ("2027-01-01T08:00:00+08:00", "2026-12-31T00:00:00+08:00", "2027-01-01T00:00:00+08:00"),
            ("2024-03-01T23:59:59+08:00", "2024-02-29T00:00:00+08:00", "2024-03-01T00:00:00+08:00"),
            ("2030-06-01T00:00:00+08:00", "2030-05-31T00:00:00+08:00", "2030-06-01T00:00:00+08:00")
        ] {
            let interval = FinancialSummaryCalendar.previousDay(relativeTo: date(reference))
            #expect(interval.start == date(start))
            #expect(interval.end == date(end))
        }
    }

    @Test func dateFilterIncludesStartAndExcludesEndExactly() throws {
        let result = try calculate([
            record(-100, at: day.start.addingTimeInterval(-0.001)),
            record(-200, at: day.start),
            record(-300, at: day.end.addingTimeInterval(-0.001)),
            record(-400, at: day.end)
        ])
        #expect(result.interval == day)
        #expect(result.expenseCents == 500)
        #expect(result.expenseTransactionCount == 2)
        #expect(result.netCents == -500)
    }

    @Test func emptyDatesHaveZeroAmountsCountsAndCategories() throws {
        let result = try calculate([record(-500, at: day.end)])
        #expect(result.incomeCents == 0)
        #expect(result.expenseCents == 0)
        #expect(result.netCents == 0)
        #expect(result.expenseTransactionCount == 0)
        #expect(result.expenseCategories.isEmpty)
        #expect(result.incomeCategories.isEmpty)
        #expect(result.excludedTransactionIDs.isEmpty)
        #expect(SGDAmount.formatted(result.expenseCents) == "0.00")
    }

    @Test func personalTotalsUseActualAmountsAcrossAllPaymentChannels() throws {
        let bank = UUID(), cash = UUID()
        let rows = [
            record(-580, movements: [.init(accountID: bank, deltaCents: -580)], payment: .sgdAccount),
            record(-800, payment: .rmb),
            record(-200, category: .drinksAndSnacks),
            record(-1_000, movements: [.init(accountID: bank, deltaCents: -2_000)]),
            record(-125, category: .transport, movements: [.init(accountID: cash, deltaCents: -125)]),
            record(50_000, category: .familyTransfer, movements: [.init(accountID: bank, deltaCents: 50_000)]),
            record(2_000, category: .otherIncome, movements: [.init(accountID: bank, deltaCents: 2_000)]),
            // Non-personal payment, receipt, reimbursement, transfer and adjustment.
            record(0, movements: [.init(accountID: bank, deltaCents: -1_200)]),
            record(0, movements: [.init(accountID: bank, deltaCents: 10_000)]),
            record(0, movements: [.init(accountID: bank, deltaCents: 1_000)]),
            record(0, movements: [.init(accountID: bank, deltaCents: -5_000), .init(accountID: cash, deltaCents: 5_000)]),
            record(0, movements: [.init(accountID: cash, deltaCents: 300)])
        ]
        let result = try calculate(rows, accounts: [bank, cash])
        #expect(result.expenseCents == 2_705)
        #expect(result.incomeCents == 52_000)
        #expect(result.netCents == 49_295)
        #expect(result.expenseTransactionCount == 5)
        #expect(result.expenseCategories.map(\.category) == [.meal, .drinksAndSnacks, .transport])
        #expect(result.expenseCategories.map(\.amountCents) == [2_380, 200, 125])
        #expect(result.incomeCategories.map(\.category) == [.familyTransfer, .otherIncome])
        #expect(result.incomeCategories.map(\.amountCents) == [50_000, 2_000])
        #expect(try calculate(Array(rows.reversed()), accounts: [bank, cash]) == result)
    }

    @Test func monthlyTotalsCountEachTransactionAcrossMultipleDates() throws {
        let month = FinancialSummaryCalendar.interval(for: .month, containing: day.start)
        let rows = [
            record(-580), record(-580),
            record(-900, category: .shopping, at: date("2026-11-30T23:00:00+08:00")),
            record(3_000, category: .partTimeIncome, at: month.start),
            record(-999, at: month.end),
            record(-999, at: month.start.addingTimeInterval(-1))
        ]
        let result = try FinancialSummaryEngine.calculate(records: rows, accountIDs: [], interval: month)
        #expect(result.expenseCents == 2_060)
        #expect(result.incomeCents == 3_000)
        #expect(result.netCents == 940)
        #expect(result.expenseTransactionCount == 3)
        #expect(try calculate(rows).expenseTransactionCount == 2)
    }

    @Test func categoryGroupingPreservesUnclassifiedAmountsWithoutGuessing() throws {
        let result = try calculate([
            record(-100, category: .transport), record(-200, category: .meal),
            record(-300, category: nil), record(-400, category: .familyTransfer),
            record(500, category: .otherIncome), record(600, category: nil),
            record(700, category: .meal), record(0, category: .shopping)
        ])
        #expect(result.expenseCategories.map(\.category) == [.meal, .transport, nil])
        #expect(result.expenseCategories.map(\.amountCents) == [200, 100, 700])
        #expect(result.incomeCategories.map(\.category) == [.otherIncome, nil])
        #expect(result.incomeCategories.map(\.amountCents) == [500, 1_300])
        #expect(try FinancialEngine.checkedSum(result.expenseCategories.map(\.amountCents)) == result.expenseCents)
        #expect(try FinancialEngine.checkedSum(result.incomeCategories.map(\.amountCents)) == result.incomeCents)
        #expect(result.expenseTransactionCount == 4)
    }

    @Test func unapprovedValuesAreExcludedBeforeValidationOrAggregation() throws {
        let pending = record(Int64.min, movements: [.init(accountID: UUID(), deltaCents: -1)], approved: false)
        let unknown = FinancialSummaryRecord(record: FinancialRecord(id: UUID(), financials: nil, isApproved: false),
                                            date: day.start, category: .meal)
        let otherDay = record(-500, at: day.end, approved: false)
        let result = try calculate([record(-580), pending, unknown, otherDay])
        #expect(result.expenseCents == 580)
        #expect(result.expenseTransactionCount == 1)
        #expect(result.excludedTransactionIDs == [pending.record.id, unknown.record.id])
    }

    @Test func invalidApprovedRecordsFailWithoutReturningPartialSummary() throws {
        let duplicate = record(-580)
        #expect(throws: FinancialError.duplicateIdentity) { try calculate([duplicate, duplicate]) }
        #expect(throws: FinancialError.accountNotFound) {
            try calculate([record(-580), record(-100, movements: [.init(accountID: UUID(), deltaCents: -100)])])
        }
        let missing = FinancialSummaryRecord(record: FinancialRecord(id: UUID(), financials: nil, isApproved: true),
                                            date: day.start, category: .meal)
        #expect(throws: FinancialError.incompleteRecord) { try calculate([record(-580), missing]) }
        #expect(throws: FinancialError.invalidPaymentMethod) { try calculate([record(100, payment: .rmb)]) }
    }

    @Test func overflowingIncomeExpenseAndUnrepresentableMagnitudeFail() throws {
        #expect(throws: FinancialError.overflow) { try calculate([record(Int64.min)]) }
        #expect(throws: FinancialError.overflow) { try calculate([record(-Int64.max), record(-1)]) }
        #expect(throws: FinancialError.overflow) { try calculate([record(Int64.max), record(1)]) }
        #expect(throws: FinancialError.overflow) {
            try calculate([record(-Int64.max, category: .meal), record(-1, category: .transport)])
        }
        #expect(throws: FinancialError.overflow) {
            try calculate([record(Int64.max, category: .familyTransfer), record(1, category: .otherIncome)])
        }
        // A representable net does not excuse an unrepresentable gross total.
        #expect(throws: FinancialError.overflow) { try calculate([record(Int64.max), record(1), record(-1)]) }
    }

    @Test func exactLargeIntegerTotalsAreIndependentOfInputOrder() throws {
        let large: Int64 = 9_007_199_254_740_993
        let rows = [record(-large), record(-(Int64.max - large)),
                    record(Int64.max, category: .familyTransfer)]
        let result = try calculate(rows)
        #expect(result.expenseCents == Int64.max)
        #expect(result.incomeCents == Int64.max)
        #expect(result.netCents == 0)
        #expect(result.expenseTransactionCount == 2)
        #expect(result.expenseCategories.first?.amountCents == Int64.max)
        #expect(try calculate([rows[2], rows[0], rows[1]]) == result)
        #expect(try calculate(Array(rows.reversed())) == result)
    }
}
