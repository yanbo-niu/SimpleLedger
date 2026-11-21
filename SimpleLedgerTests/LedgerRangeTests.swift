import Foundation
import Testing
@testable import SimpleLedger

/// 2.1: the ledger's "昨天" range, the home yesterday entry and hidden empty categories.
@MainActor
struct LedgerRangeTests {
    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    @Test func yesterdayMatchesHomeIntervalAroundMidnightMonthAndYearStarts() throws {
        for (reference, start, end) in [
            // Just before and exactly at Singapore midnight.
            ("2026-11-13T23:59:59+08:00", "2026-11-12T00:00:00+08:00", "2026-11-13T00:00:00+08:00"),
            ("2026-11-14T00:00:00+08:00", "2026-11-13T00:00:00+08:00", "2026-11-14T00:00:00+08:00"),
            // UTC still on the previous date while Singapore is already on the 14th.
            ("2026-11-13T16:30:00Z", "2026-11-13T00:00:00+08:00", "2026-11-14T00:00:00+08:00"),
            // The 1st of a month and January 1st.
            ("2026-12-01T08:00:00+08:00", "2026-11-30T00:00:00+08:00", "2026-12-01T00:00:00+08:00"),
            ("2027-01-01T00:30:00+08:00", "2026-12-31T00:00:00+08:00", "2027-01-01T00:00:00+08:00")
        ] {
            let interval = try #require(LedgerRange.yesterday.interval(relativeTo: date(reference)))
            #expect(interval.start == date(start))
            #expect(interval.end == date(end))
            // Same interval as the home row / notification report.
            #expect(interval == FinancialSummaryCalendar.previousDay(relativeTo: date(reference)))
            // The ledger reads the summary with an inclusive end one second before the boundary.
            let read = try FinancialSummaryCalendar.customInterval(
                startDate: interval.start, endDate: interval.end.addingTimeInterval(-1))
            #expect(read == interval)
        }
    }

    @Test func todayIsTheDayAfterYesterday() throws {
        let now = date("2027-01-01T00:30:00+08:00")
        let today = try #require(LedgerRange.today.interval(relativeTo: now))
        let yesterday = try #require(LedgerRange.yesterday.interval(relativeTo: now))
        #expect(yesterday.end == today.start)
        #expect(LedgerRange.custom.interval(relativeTo: now) == nil)
    }

    @Test func rangeOrderStartsWithYesterday() {
        #expect(LedgerRange.allCases.map(\.rawValue) == ["昨天", "今天", "本月", "今年", "自定义"])
    }

    @Test func homeYesterdayRowOpensYesterdayLedger() {
        let interval = FinancialSummaryCalendar.previousDay(relativeTo: .now)
        let complete = HomeYesterdaySummary(DailySpendingReport(
            interval: interval, calculatedAt: .now,
            state: .complete(expenseTransactionCount: 3, expenseByCurrency: ["SGD": 1440])))
        #expect(complete.destination == .yesterdayLedger)
        #expect(complete.title == "昨天 3 笔支出")
        // 3.0 design 01: the home row shows the count only.
        let review = HomeYesterdaySummary(DailySpendingReport(
            interval: interval, calculatedAt: .now, state: .needsReview(transactionCount: 1)))
        #expect(review.destination == .yesterdayLedger)
        #expect(!AppDestination.toolbarItems.contains(.yesterdayLedger))
    }

    @Test func categoryTotalsListOnlyCategoriesWithRecordsInFixedOrder() throws {
        let day = FinancialSummaryCalendar.interval(for: .day, containing: date("2026-11-04T12:00:00+08:00"))
        func record(_ actual: Int64, _ category: TransactionCategory?) -> FinancialSummaryRecord {
            FinancialSummaryRecord(record: FinancialRecord(id: UUID(), financials: TransactionFinancials(
                actualAmountCents: actual, movements: [], paymentMethod: nil), isApproved: true),
                                   date: day.start, category: category)
        }
        let summary = try FinancialSummaryEngine.calculate(records: [
            record(-300, .transport), record(-100, .meal), record(-50, nil), record(2000, .scholarshipOrGrant)
        ], accountIDs: [], interval: day)
        #expect(summary.expenseCategories.map(\.id) == ["meal", "transport", "uncategorized"])
        #expect(summary.incomeCategories.map(\.id) == ["scholarshipOrGrant"])

        let empty = try FinancialSummaryEngine.calculate(records: [record(0, nil)], accountIDs: [], interval: day)
        #expect(empty.expenseCategories.isEmpty)
        #expect(empty.incomeCategories.isEmpty)
    }
}
