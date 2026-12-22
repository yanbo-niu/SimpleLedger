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
        try Ledger(in: container).summaries(interval: interval, location: location)
    }

    static func previousDayAll(in container: ModelContainer, relativeTo date: Date) throws -> CurrencySummaries {
        try loadAll(in: container, interval: FinancialSummaryCalendar.previousDay(relativeTo: date))
    }

    /// One currency (SGD unless given).
    private static func load(in container: ModelContainer, interval: DateInterval) throws -> FinancialSummary {
        let ledger = try Ledger(in: container)
        let (records, accountIDs) = (try ledger.records(in: interval), ledger.accountIDs)
        return try FinancialSummaryEngine.calculate(records: records, accountIDs: accountIDs, interval: interval)
    }

    /// The committed ledger read once. 3.5: the notification texts of up to 60
    /// days come from one read instead of reading everything again per day.
    struct Ledger {
        let accountIDs: Set<UUID>
        /// Keeps the fetched rows readable. Use within one synchronous call only.
        private let context: ModelContext
        private let rows: [(date: Date, transaction: LedgerTransaction)]

        init(in container: ModelContainer) throws {
            context = ModelContext(container)
            context.autosaveEnabled = false
            var accounts = FetchDescriptor<SGDAccount>()
            accounts.includePendingChanges = false
            let ids = try context.fetch(accounts).map(\.id)
            guard Set(ids).count == ids.count else { throw FinancialError.duplicateIdentity }
            accountIDs = Set(ids)
            rows = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).map { ($0.transactionDate, $0) }
        }

        /// Filter before decoding financial values. An unrelated month's invalid
        /// financial structure or overflowing totals cannot contaminate this period.
        func records(in interval: DateInterval) throws -> [FinancialSummaryRecord] {
            try rows.filter { FinancialSummaryCalendar.contains($0.date, in: interval) }.map { row in
                FinancialSummaryRecord(record: try FinancialLedgerReader.record(row.transaction),
                                       date: row.date, category: row.transaction.category,
                                       currency: row.transaction.currencyCode, location: row.transaction.locationCode)
            }
        }

        func summaries(interval: DateInterval, location: String? = nil) throws -> CurrencySummaries {
            try FinancialSummaryEngine.calculateAll(records: records(in: interval), accountIDs: accountIDs,
                                                    interval: interval, location: location)
        }
    }
}
