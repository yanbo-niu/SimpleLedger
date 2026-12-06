import Foundation

/// Range options shown above the ledger; the summary and list share one interval.
enum LedgerRange: String, CaseIterable, Identifiable {
    case yesterday = "昨天", today = "今天", month = "本月", year = "今年", custom = "自定义"
    var id: Self { self }

    /// On-screen name; the raw value stays the Chinese name.
    var title: String {
        switch self {
        case .yesterday: String(localized: "昨天")
        case .today: String(localized: "今天")
        case .month: String(localized: "range.month", defaultValue: "本月")
        case .year: String(localized: "range.year", defaultValue: "今年")
        case .custom: String(localized: "自定义")
        }
    }

    /// Singapore-calendar interval for the fixed ranges; nil for custom.
    /// "昨天" is the same previous-day interval the home row and notification use.
    func interval(relativeTo date: Date) -> DateInterval? {
        let calendar = LedgerTransaction.transactionCalendar
        switch self {
        case .yesterday: return FinancialSummaryCalendar.previousDay(relativeTo: date)
        case .today: return calendar.dateInterval(of: .day, for: date)
        case .month: return calendar.dateInterval(of: .month, for: date)
        case .year: return calendar.dateInterval(of: .year, for: date)
        case .custom: return nil
        }
    }
}
