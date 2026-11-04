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

    private static func load(in container: ModelContainer, interval: DateInterval) throws -> FinancialSummary {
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
                let approved = FinancialLedgerReader.isApproved(transaction)
                return FinancialSummaryRecord(
                    record: FinancialRecord(id: transaction.id,
                        financials: approved ? try transaction.readFinancials() : nil,
                        isApproved: approved),
                    date: transaction.transactionDate, category: transaction.category
                )
            }
        return try FinancialSummaryEngine.calculate(records: records,
            accountIDs: Set(accountIDs), interval: interval)
    }
}
