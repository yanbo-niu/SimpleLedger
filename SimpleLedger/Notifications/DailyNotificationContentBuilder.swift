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
            let sources = work.sourceIDs.union(work.undatedSourceIDs).count
            let count = sources > 0 ? sources : work.candidateIDs.union(work.undatedCandidateIDs).count
            return "昨天有 \(count) 条记录尚未转录或确认，请及时处理，以确保统计准确。"
        }
        let summary = try FinancialSummaryReader.previousDay(in: container, relativeTo: fireDate)
        if !summary.excludedTransactionIDs.isEmpty {
            return "昨天有 \(summary.excludedTransactionIDs.count) 笔交易待核对，请及时处理，以确保统计准确。"
        }
        let count = summary.personalTransactionCount
        guard count > 0 else { return "昨天暂无收支记录。如有遗漏，可现在补记。" }
        let formatted = SGDAmount.formatted(summary.netCents)
        let magnitude = summary.netCents < 0 ? String(formatted.dropFirst()) : formatted
        let net = summary.netCents < 0 ? "净支出 S$\(magnitude)"
            : (summary.netCents > 0 ? "净收入 S$\(magnitude)" : "收支相抵 S$0.00")
        return "昨天共 \(count) 笔收支，\(net)。轻点查看明细。"
    }
}
