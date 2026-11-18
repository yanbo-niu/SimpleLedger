import Foundation

/// Display text for the home "昨天" row, derived from a fresh dated report.
struct HomeYesterdaySummary: Equatable {
    let title: String
    let amount: String?
    let destination: AppDestination

    init(_ report: DailySpendingReport) {
        switch report.state {
        case .unfinished(let work):
            title = "昨天有 \(work.displayCount) 条记录待处理"
            amount = nil
            destination = .history
        case .needsReview(let count):
            title = "昨天有 \(count) 笔交易待核对"
            amount = nil
            destination = .yesterdayLedger
        case .complete(let count, let cents):
            title = count == 0 ? "昨天无支出" : "昨天 \(count) 笔支出"
            amount = "S$" + SGDAmount.grouped(cents)
            destination = .yesterdayLedger
        }
    }
}
