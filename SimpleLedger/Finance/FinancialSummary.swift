import Foundation

enum FinancialSummaryPeriod: CaseIterable {
    case day
    case month
    case year
}

enum FinancialSummaryDateError: LocalizedError, Equatable {
    case invalidRange
    case invalidDate

    var errorDescription: String? {
        switch self {
        case .invalidRange: String(localized: "结束日期不能早于开始日期。")
        case .invalidDate: String(localized: "无法读取所选日期，请重新选择。")
        }
    }
}

enum FinancialSummaryCalendar {
    static func interval(for period: FinancialSummaryPeriod, containing date: Date) -> DateInterval {
        let component: Calendar.Component
        switch period {
        case .day: component = .day
        case .month: component = .month
        case .year: component = .year
        }
        return LedgerTransaction.transactionCalendar.dateInterval(of: component, for: date)!
    }

    /// User-selected dates are inclusive, regardless of their time of day.
    /// Queries use the next calendar day's midnight as the exclusive end.
    static func customInterval(startDate: Date, endDate: Date) throws -> DateInterval {
        guard startDate.timeIntervalSinceReferenceDate.isFinite,
              endDate.timeIntervalSinceReferenceDate.isFinite else {
            throw FinancialSummaryDateError.invalidDate
        }
        let calendar = LedgerTransaction.transactionCalendar
        let start = calendar.startOfDay(for: startDate)
        let lastDay = calendar.startOfDay(for: endDate)
        guard start <= lastDay else { throw FinancialSummaryDateError.invalidRange }
        guard let end = calendar.date(byAdding: .day, value: 1, to: lastDay), end > lastDay else {
            throw FinancialSummaryDateError.invalidDate
        }
        return DateInterval(start: start, end: end)
    }

    /// Shared by formal-transaction queries and the unfinished-work query.
    /// DateInterval.contains includes its end; accounting periods must not.
    static func contains(_ date: Date, in interval: DateInterval) -> Bool {
        date >= interval.start && date < interval.end
    }

    /// The caller supplies the reference day (including a future notification's
    /// target day). Never substitute the scheduling time or a rolling 24 hours.
    static func previousDay(relativeTo date: Date) -> DateInterval {
        let calendar = LedgerTransaction.transactionCalendar
        let end = calendar.startOfDay(for: date)
        let start = calendar.date(byAdding: .day, value: -1, to: end)!
        return DateInterval(start: start, end: end)
    }
}

struct FinancialSummaryRecord: Equatable {
    let record: FinancialRecord
    let date: Date
    let category: TransactionCategory?
    /// Currency of the actual amount (3.0).
    var currency: String = CurrencyTable.legacyCode
    /// Where the user was when recording (3.0).
    var location: String = LocationTable.legacyCode
}

/// 3.0: one summary per currency that has personal income or expense in the
/// range, in currency-table order. Currencies never add up.
struct CurrencySummaries: Equatable {
    struct Entry: Equatable {
        let currency: String
        let summary: FinancialSummary
    }

    let interval: DateInterval
    let entries: [Entry]
    /// Unapproved records in the range, in any currency.
    let excludedTransactionIDs: Set<UUID>
    /// 3.15: purchases in an outside currency whose charge is not filled in
    /// yet; in no total, but they did happen that day.
    var uncountedExpenses = 0

    var currencies: [String] { entries.map(\.currency) }
    var expenseTransactionCount: Int { entries.reduce(0) { $0 + $1.summary.expenseTransactionCount } }
    var expenses: [Entry] { entries.filter { $0.summary.expenseTransactionCount > 0 } }
    var incomes: [Entry] { entries.filter { $0.summary.incomeTransactionCount > 0 } }

    func summary(for currency: String) -> FinancialSummary? {
        entries.first { $0.currency == currency }?.summary
    }
}

struct FinancialCategoryTotal: Equatable, Identifiable {
    let category: TransactionCategory?
    /// Positive magnitude within its income or expense section.
    let amountCents: Int64
    var id: String { category?.rawValue ?? "uncategorized" }
}

struct FinancialSummary: Equatable {
    let interval: DateInterval
    let incomeCents: Int64
    let expenseCents: Int64
    let netCents: Int64
    let expenseTransactionCount: Int
    let incomeTransactionCount: Int
    var personalTransactionCount: Int { expenseTransactionCount + incomeTransactionCount }
    let expenseCategories: [FinancialCategoryTotal]
    let incomeCategories: [FinancialCategoryTotal]
    let excludedTransactionIDs: Set<UUID>
}

/// Pure calculations over approved formal-record snapshots. Neither RawEntry
/// nor a pending candidate is a summary input. No balance or summary is stored.
enum FinancialSummaryEngine {
    /// 3.0: totals one currency (SGD by default); records in other currencies
    /// are left out, never added in.
    static func calculate(records: [FinancialSummaryRecord], accountIDs: Set<UUID>,
                          interval: DateInterval,
                          currency: String = CurrencyTable.legacyCode,
                          location: String? = nil) throws -> FinancialSummary {
        let selected = records.filter {
            FinancialSummaryCalendar.contains($0.date, in: interval) && $0.currency == currency
                && (location == nil || $0.location == location)
        }
        guard Set(selected.map { $0.record.id }).count == selected.count else {
            throw FinancialError.duplicateIdentity
        }
        var expenses: [TransactionCategory?: Int64] = [:]
        var incomes: [TransactionCategory?: Int64] = [:]
        var expenseCount = 0
        var incomeCount = 0
        var excluded: Set<UUID> = []
        for entry in selected {
            guard entry.record.isApproved else {
                excluded.insert(entry.record.id)
                continue
            }
            guard let values = entry.record.financials else { throw FinancialError.incompleteRecord }
            try FinancialEngine.validate(values, accountIDs: accountIDs)
            let actual = values.actualAmountCents
            guard let key = categoryKey(actualAmountCents: actual, category: entry.category) else { continue }
            if !key.income {
                let (magnitude, overflow) = Int64.zero.subtractingReportingOverflow(actual)
                guard !overflow else { throw FinancialError.overflow }
                expenses[key.category] = try FinancialEngine.checkedSum([expenses[key.category, default: 0], magnitude])
                expenseCount += 1
            } else {
                incomes[key.category] = try FinancialEngine.checkedSum([incomes[key.category, default: 0], actual])
                incomeCount += 1
            }
            // actual == 0 never contributes to personal totals, count or categories.
        }
        let expense = try FinancialEngine.checkedSum(Array(expenses.values))
        let income = try FinancialEngine.checkedSum(Array(incomes.values))
        return FinancialSummary(
            interval: interval, incomeCents: income, expenseCents: expense,
            netCents: try FinancialEngine.checkedSum([income, -expense]),
            expenseTransactionCount: expenseCount,
            incomeTransactionCount: incomeCount,
            expenseCategories: categoryTotals(expenses, order: TransactionCategory.expenseCategories),
            incomeCategories: categoryTotals(incomes, order: TransactionCategory.incomeCategories),
            excludedTransactionIDs: excluded
        )
    }

    /// Every currency with personal income or expense in the range (and the
    /// location, when given), each summed on its own.
    static func calculateAll(records: [FinancialSummaryRecord], accountIDs: Set<UUID>,
                             interval: DateInterval, location: String? = nil) throws -> CurrencySummaries {
        let codes = Set(records.filter {
            FinancialSummaryCalendar.contains($0.date, in: interval) && (location == nil || $0.location == location)
        }.map(\.currency)).sorted {
            CurrencyTable.order($0) != CurrencyTable.order($1) ? CurrencyTable.order($0) < CurrencyTable.order($1) : $0 < $1
        }
        var entries: [CurrencySummaries.Entry] = []
        var excluded: Set<UUID> = []
        for code in codes {
            let summary = try calculate(records: records, accountIDs: accountIDs, interval: interval,
                                        currency: code, location: location)
            excluded.formUnion(summary.excludedTransactionIDs)
            if summary.personalTransactionCount > 0 { entries.append(.init(currency: code, summary: summary)) }
        }
        return CurrencySummaries(interval: interval, entries: entries, excludedTransactionIDs: excluded)
    }

    /// The one rule for which category row an approved actual amount belongs
    /// to; the category detail page uses the same rule. nil when actual == 0.
    static func categoryKey(actualAmountCents actual: Int64,
                            category: TransactionCategory?) -> (income: Bool, category: TransactionCategory?)? {
        if actual < 0 {
            return (false, category.flatMap { TransactionCategory.expenseCategories.contains($0) ? $0 : nil })
        }
        if actual > 0 {
            return (true, category.flatMap { TransactionCategory.incomeCategories.contains($0) ? $0 : nil })
        }
        return nil
    }

    private static func categoryTotals(_ totals: [TransactionCategory?: Int64],
                                       order: [TransactionCategory]) -> [FinancialCategoryTotal] {
        // An absent or incompatible category is visible, never guessed or dropped.
        let keys: [TransactionCategory?] = order.map { Optional($0) } + [nil]
        return keys.compactMap { category in
            totals[category].map { FinancialCategoryTotal(category: category, amountCents: $0) }
        }
    }
}
