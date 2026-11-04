import Foundation

enum FinancialSummaryPeriod: CaseIterable {
    case day
    case month
}

enum FinancialSummaryCalendar {
    static func interval(for period: FinancialSummaryPeriod, containing date: Date) -> DateInterval {
        let component: Calendar.Component = period == .day ? .day : .month
        return LedgerTransaction.transactionCalendar.dateInterval(of: component, for: date)!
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
    let expenseCategories: [FinancialCategoryTotal]
    let incomeCategories: [FinancialCategoryTotal]
    let excludedTransactionIDs: Set<UUID>
}

/// Pure calculations over approved formal-record snapshots. Neither RawEntry
/// nor a future candidate is a summary input. No balance or summary is stored.
enum FinancialSummaryEngine {
    static func calculate(records: [FinancialSummaryRecord], accountIDs: Set<UUID>,
                          interval: DateInterval) throws -> FinancialSummary {
        // DateInterval.contains includes its end; accounting periods do not.
        let selected = records.filter { $0.date >= interval.start && $0.date < interval.end }
        guard Set(selected.map { $0.record.id }).count == selected.count else {
            throw FinancialError.duplicateIdentity
        }
        var expenses: [TransactionCategory?: Int64] = [:]
        var incomes: [TransactionCategory?: Int64] = [:]
        var expenseCount = 0
        var excluded: Set<UUID> = []
        for entry in selected {
            guard entry.record.isApproved else {
                excluded.insert(entry.record.id)
                continue
            }
            guard let values = entry.record.financials else { throw FinancialError.incompleteRecord }
            try FinancialEngine.validate(values, accountIDs: accountIDs)
            let actual = values.actualAmountCents
            if actual < 0 {
                let (magnitude, overflow) = Int64.zero.subtractingReportingOverflow(actual)
                guard !overflow else { throw FinancialError.overflow }
                let category = entry.category.flatMap {
                    TransactionCategory.expenseCategories.contains($0) ? $0 : nil
                }
                expenses[category] = try FinancialEngine.checkedSum([expenses[category, default: 0], magnitude])
                expenseCount += 1
            } else if actual > 0 {
                let category = entry.category.flatMap {
                    TransactionCategory.incomeCategories.contains($0) ? $0 : nil
                }
                incomes[category] = try FinancialEngine.checkedSum([incomes[category, default: 0], actual])
            }
            // actual == 0 never contributes to personal totals, count or categories.
        }
        let expense = try FinancialEngine.checkedSum(Array(expenses.values))
        let income = try FinancialEngine.checkedSum(Array(incomes.values))
        return FinancialSummary(
            interval: interval, incomeCents: income, expenseCents: expense,
            netCents: try FinancialEngine.checkedSum([income, -expense]),
            expenseTransactionCount: expenseCount,
            expenseCategories: categoryTotals(expenses, order: TransactionCategory.expenseCategories),
            incomeCategories: categoryTotals(incomes, order: TransactionCategory.incomeCategories),
            excludedTransactionIDs: excluded
        )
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
