import Foundation

/// Display text for the home "昨天" row, derived from a fresh dated report.
struct HomeYesterdaySummary: Equatable {
    let title: String
    let destination: AppDestination

    init(_ report: DailySpendingReport) {
        switch report.state {
        case .unfinished(let work):
            title = String(localized: "昨天有 \(work.displayCount) 条记录待处理")
            destination = .history
        case .needsReview(let count):
            title = String(localized: "昨天有 \(count) 笔交易待核对")
            destination = .yesterdayLedger
        case .complete(let count, _):
            // 3.0 design 01: the count only; amounts in several currencies do not fit.
            title = count == 0 ? String(localized: "昨天无支出") : String(localized: "昨天 \(count) 笔支出")
            destination = .yesterdayLedger
        }
    }
}
