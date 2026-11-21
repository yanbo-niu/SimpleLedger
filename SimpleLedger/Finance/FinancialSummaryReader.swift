import Foundation
import SwiftData

enum FinancialSummaryReader {
    static func load(in container: ModelContainer, period: FinancialSummaryPeriod,
                     containing date: Date) throws -> FinancialSummary {
        try load(in: container, interval: FinancialSummaryCalendar.interval(for: period, containing: date))
    }

    static func previousDay(in container: ModelContainer, relativeTo date: Date) throws -> FinancialSummary {
        try load(in: container, interval: FinancialSummaryCalendar.previousDay(relativeTo: date))
    }

    static func load(in container: ModelContainer, startDate: Date,
                     endDate: Date) throws -> FinancialSummary {
        try load(in: container, interval: FinancialSummaryCalendar.customInterval(
            startDate: startDate, endDate: endDate))
    }

    /// 3.0: every currency of the range, optionally one location only.
    static func loadAll(in container: ModelContainer, interval: DateInterval,
                        location: String? = nil) throws -> CurrencySummaries {
        let (records, accountIDs) = try inputs(in: container, interval: interval)
        return try FinancialSummaryEngine.calculateAll(records: records, accountIDs: accountIDs,
                                                       interval: interval, location: location)
    }

    static func previousDayAll(in container: ModelContainer, relativeTo date: Date) throws -> CurrencySummaries {
        try loadAll(in: container, interval: FinancialSummaryCalendar.previousDay(relativeTo: date))
    }

    /// One currency (SGD unless given).
    private static func load(in container: ModelContainer, interval: DateInterval) throws -> FinancialSummary {
        let (records, accountIDs) = try inputs(in: container, interval: interval)
        return try FinancialSummaryEngine.calculate(records: records, accountIDs: accountIDs, interval: interval)
    }

    private static func inputs(in container: ModelContainer,
                               interval: DateInterval) throws -> ([FinancialSummaryRecord], Set<UUID>) {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accounts = FetchDescriptor<SGDAccount>()
        accounts.includePendingChanges = false
        let accountIDs = try context.fetch(accounts).map(\.id)
        guard Set(accountIDs).count == accountIDs.count else { throw FinancialError.duplicateIdentity }

        // Filter before decoding financial values. An unrelated month's invalid
        // financial structure or overflowing totals cannot contaminate this period.
        let records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .filter { FinancialSummaryCalendar.contains($0.transactionDate, in: interval) }
            .map { transaction in
                FinancialSummaryRecord(record: try FinancialLedgerReader.record(transaction),
                                       date: transaction.transactionDate, category: transaction.category,
                                       currency: transaction.currencyCode, location: transaction.locationCode)
            }
        return (records, Set(accountIDs))
    }
}
