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
        private let lines: [UUID: String]

        init(in container: ModelContainer) throws {
            context = ModelContext(container)
            context.autosaveEnabled = false
            var accounts = FetchDescriptor<SGDAccount>()
            accounts.includePendingChanges = false
            let found = try context.fetch(accounts)
            let ids = found.map(\.id)
            guard Set(ids).count == ids.count else { throw FinancialError.duplicateIdentity }
            lines = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.currencyCode) })
            accountIDs = Set(ids)
            rows = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).map { ($0.transactionDate, $0) }
        }

        /// Filter before decoding financial values. An unrelated month's invalid
        /// financial structure or overflowing totals cannot contaminate this period.
        func records(in interval: DateInterval) throws -> [FinancialSummaryRecord] {
            try rows.filter { FinancialSummaryCalendar.contains($0.date, in: interval) }.compactMap { row in
                var record = try FinancialLedgerReader.record(row.transaction)
                var currency = row.transaction.currencyCode
                if let values = record.financials, OutsideCurrencyTable.contains(currency) {
                    guard let counted = CountedAmount.of(row.transaction, lines: lines) else { return nil }
                    currency = counted.currency
                    record = FinancialRecord(id: record.id, financials: TransactionFinancials(
                        actualAmountCents: counted.cents, movements: values.movements, paymentMethod: values.paymentMethod,
                        crossCurrencyAccountID: values.crossCurrencyAccountID), isApproved: true)
                }
                return FinancialSummaryRecord(record: record, date: row.date, category: row.transaction.category,
                                              currency: currency, location: row.transaction.locationCode)
            }
        }

        func summaries(interval: DateInterval, location: String? = nil) throws -> CurrencySummaries {
            var result = try FinancialSummaryEngine.calculateAll(records: records(in: interval), accountIDs: accountIDs,
                                                                 interval: interval, location: location)
            result.uncountedExpenses = rows.count { row in
                FinancialSummaryCalendar.contains(row.date, in: interval) && row.transaction.type == .personalExpense
                    && OutsideCurrencyTable.contains(row.transaction.currencyCode)
                    && (location == nil || row.transaction.locationCode == location)
                    && FinancialLedgerReader.isApproved(row.transaction)
                    && CountedAmount.of(row.transaction, lines: lines) == nil
            }
            return result
        }
    }
}
