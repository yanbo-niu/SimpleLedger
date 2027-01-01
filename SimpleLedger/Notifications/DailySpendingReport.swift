import Foundation
import SwiftData

/// A freshly read, dated result for the app. It is never persisted or copied
/// into a future notification, where its amounts could already be stale.
struct DailySpendingReport: Equatable {
    enum State: Equatable {
        case unfinished(UnfinishedWorkSummary)
        case needsReview(transactionCount: Int)
        /// 3.0: one total per currency (only currencies spent); never added up.
        case complete(expenseTransactionCount: Int, expenseByCurrency: [String: Int64])
    }

    let interval: DateInterval
    let calculatedAt: Date
    let state: State

    var dateText: String { AppDateFormat.string(interval.start, "yyyy年M月d日") }
    var calculationTimeText: String { Self.format(calculatedAt, pattern: "yyyy-MM-dd HH:mm:ss") }

    private static func format(_ date: Date, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

@MainActor
enum DailySpendingReportReader {
    /// Both reads are synchronous on the app's write actor. An unfinished or
    /// excluded record never produces a partial amount presented as complete.
    /// A generic notification always supplies the opening time, not its old
    /// scheduling or delivery time, as this reference.
    static func load(in container: ModelContainer, relativeTo date: Date) throws -> DailySpendingReport {
        let work = try UnfinishedWorkReader.previousDay(in: container, relativeTo: date)
        if work.hasUnfinishedWork {
            return DailySpendingReport(interval: work.interval, calculatedAt: date, state: .unfinished(work))
        }
        let summary = try FinancialSummaryReader.previousDayAll(in: container, relativeTo: date)
        let state: DailySpendingReport.State
        if !summary.excludedTransactionIDs.isEmpty {
            state = .needsReview(transactionCount: summary.excludedTransactionIDs.count)
        } else {
            state = .complete(expenseTransactionCount: summary.expenseTransactionCount + summary.uncountedExpenses,
                              expenseByCurrency: Dictionary(uniqueKeysWithValues: summary.expenses.map {
                                  ($0.currency, $0.summary.expenseCents) }))
        }
        return DailySpendingReport(interval: summary.interval, calculatedAt: date, state: state)
    }
}
