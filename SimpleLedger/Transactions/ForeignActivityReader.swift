import Foundation
import SwiftData

/// One record on the 外币往来 page: a bank-card spend in a foreign currency or
/// an exchange/transfer, with its cross-currency end (actual charge / the
/// other end) filled or still awaited.
struct ForeignActivityItem: Identifiable, Equatable {
    enum Kind: Equatable { case cardSpend, exchange }

    let id: UUID
    let kind: Kind
    let title: String
    let date: Date
    /// Card spends: the category name.
    let categoryName: String?
    /// The known amount: the spend's original amount, or the exchange end
    /// that is not the cross-currency end. Always a positive magnitude.
    let amountCents: Int64
    let currency: String
    /// The cross-currency end; nil amount while awaited (待补充).
    let chargeCents: Int64?
    let chargeCurrency: String
    let chargeAccountName: String
    /// Exchanges: the other account, and whether the awaited end is "from".
    let otherAccountName: String?
    let chargeIsFrom: Bool
    /// Section: the card account group, or every exchange together.
    let groupKey: String
    let groupTitle: String
    let filledAt: Date?
    /// Card spends: money received instead of paid.
    var isIncome = false

    var isAwaiting: Bool { chargeCents == nil }
}

/// Reads the 外币往来 records from committed, approved transactions.
enum ForeignActivityReader {
    static let exchangeGroupKey = "exchange"

    static func load(in container: ModelContainer) throws -> [ForeignActivityItem] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accountQuery = FetchDescriptor<SGDAccount>()
        accountQuery.includePendingChanges = false
        let rows = Dictionary(try context.fetch(accountQuery).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor).compactMap { record in
            guard record.crossCurrencySlot != nil, FinancialLedgerReader.isApproved(record),
                  let values = try? record.readFinancials(), let cross = values.crossCurrencyAccountID,
                  let crossRow = rows[cross] else { return nil }
            let charge = values.movements.first { $0.accountID == cross }?.deltaCents
            if record.type == .internalTransfer {
                guard let other = values.referencedAccountIDs.first(where: { $0 != cross }),
                      let otherRow = rows[other],
                      let known = values.movements.first(where: { $0.accountID == other }) else { return nil }
                let chargeIsFrom = record.sourceAccountID.map { $0 == cross } ?? (known.deltaCents > 0)
                return ForeignActivityItem(
                    id: record.id, kind: .exchange, title: record.transactionDescription,
                    date: record.transactionDate, categoryName: nil,
                    amountCents: magnitude(known.deltaCents), currency: otherRow.currencyCode,
                    chargeCents: charge.map { magnitude($0) }, chargeCurrency: crossRow.currencyCode,
                    chargeAccountName: crossRow.name, otherAccountName: otherRow.name,
                    chargeIsFrom: chargeIsFrom, groupKey: exchangeGroupKey, groupTitle: String(localized: "兑换 / 转账"),
                    filledAt: record.crossCurrencyFilledAt)
            }
            return ForeignActivityItem(
                id: record.id, kind: .cardSpend, title: record.transactionDescription,
                date: record.transactionDate, categoryName: record.category?.localizedName,
                amountCents: magnitude(values.actualAmountCents), currency: record.currencyCode,
                chargeCents: charge.map { magnitude($0) }, chargeCurrency: crossRow.currencyCode,
                chargeAccountName: crossRow.name, otherAccountName: nil, chargeIsFrom: true,
                groupKey: crossRow.groupID.uuidString,
                // 3.2: a transport card or "other" account has one currency, not a 主币种.
                groupTitle: crossRow.type.hasPrimaryCurrency
                    ? String(localized: "\(crossRow.name) · 主币种 \(crossRow.currencyCode)")
                    : "\(crossRow.name) · \(crossRow.currencyCode)",
                filledAt: record.crossCurrencyFilledAt, isIncome: record.type == .personalIncome)
        }
    }

    /// Records still awaiting their cross-currency amount.
    static func pendingCount(in container: ModelContainer) -> Int {
        ((try? load(in: container)) ?? []).filter(\.isAwaiting).count
    }

    /// Awaited card spends per bank-card account group (account page footer).
    static func pendingCardSpends(in container: ModelContainer) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for item in (try? load(in: container)) ?? [] where item.isAwaiting && item.kind == .cardSpend {
            if let group = UUID(uuidString: item.groupKey) { counts[group, default: 0] += 1 }
        }
        return counts
    }

    /// Positive magnitude; Int64.min (never a real amount) clamps to max.
    private static func magnitude(_ cents: Int64) -> Int64 {
        cents == .min ? .max : abs(cents)
    }
}
