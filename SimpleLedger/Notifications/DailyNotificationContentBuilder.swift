import Foundation
import SwiftData

/// Builds the text of the notification firing at `fireDate`, describing the
/// Singapore day before it from the records currently saved on this device.
/// The scheduler rebuilds every pending text on each refresh (launch, foreground,
/// background), so edits made in the app replace any older numbers.
@MainActor
enum DailyNotificationContentBuilder {
    static func make(in container: ModelContainer, fireDate: Date) -> DailyNotificationContent {
        do {
            return DailyNotificationContent(title: DailyNotificationPlan.title,
                                            body: try body(in: container, fireDate: fireDate))
        } catch {
            return .generic
        }
    }

    private static func body(in container: ModelContainer, fireDate: Date) throws -> String {
        let work = try UnfinishedWorkReader.previousDay(in: container, relativeTo: fireDate)
        if work.hasUnfinishedWork {
            return String(localized: "昨天有 \(work.displayCount) 条记录尚未转录或确认，请及时处理，以确保统计准确。")
        }
        let summary = try FinancialSummaryReader.previousDayAll(in: container, relativeTo: fireDate)
        if !summary.excludedTransactionIDs.isEmpty {
            return String(localized: "昨天有 \(summary.excludedTransactionIDs.count) 笔交易待核对，请及时处理，以确保统计准确。")
        }
        // Same wording as the home "昨天" row — approved personal expenses
        // only. 3.0: the count only, since amounts may be in several currencies.
        let count = summary.expenseTransactionCount
        guard count > 0 else { return String(localized: "昨天无支出。如有遗漏，可现在补记。") }
        return String(localized: "昨天 \(count) 笔支出。轻点查看明细。")
    }
}
