import Foundation
import SwiftData

/// Which category row was tapped and the ledger range it was tapped in.
struct CategoryRoute: Hashable {
    let income: Bool
    let category: TransactionCategory?
    let range: LedgerRange
    let startDate: Date
    let endDate: Date
    /// 3.0: the category lists show one currency (and optionally one location).
    var currency: String = CurrencyTable.legacyCode
    var location: String? = nil

    var name: String { category?.localizedName ?? String(localized: "未分类") }
}

/// Approved formal transactions of one personal category within a range.
/// Membership uses `FinancialSummaryEngine.categoryKey`, the same rule as the
/// ledger's category totals, so the header always equals the tapped row.
enum CategoryDetailReader {
    struct Result {
        let records: [LedgerTransaction]
        let totalCents: Int64
    }

    static func load(route: CategoryRoute, interval: DateInterval, in context: ModelContext) throws -> Result {
        let lines = Dictionary(try context.fetch(FetchDescriptor<SGDAccount>()).map { ($0.id, $0.currencyCode) },
                               uniquingKeysWith: { first, _ in first })
        let records = try context.fetch(LedgerTransaction.ledgerFetchDescriptor).filter { record in
            // 3.0: the same currency and location as the tapped category row.
            guard FinancialSummaryCalendar.contains(record.transactionDate, in: interval),
                  route.location == nil || record.locationCode == route.location,
                  FinancialLedgerReader.isApproved(record),
                  let counted = CountedAmount.of(record, lines: lines), counted.currency == route.currency,
                  let key = FinancialSummaryEngine.categoryKey(actualAmountCents: counted.cents,
                                                               category: record.category) else { return false }
            return key.income == route.income && key.category == route.category
        }
        return Result(records: records, totalCents: try magnitude(records, lines: lines))
    }

    static func magnitude(_ records: [LedgerTransaction], lines: [UUID: String]) throws -> Int64 {
        try FinancialEngine.checkedSum(records.map { record in
            guard let actual = CountedAmount.of(record, lines: lines)?.cents else { throw FinancialError.incompleteRecord }
            let (value, overflow) = Int64.zero.subtractingReportingOverflow(actual)
            guard !overflow else { throw FinancialError.overflow }
            return actual < 0 ? value : actual
        })
    }
}
