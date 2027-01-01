import Foundation

/// What one record counts as in totals, categories and day sums.
/// - A currency of `CurrencyTable`: its own amount and currency, as always.
/// - 3.15, an outside currency (USD 100.00): what the account was really
///   charged, in the account's currency, on the day of the purchase. nil while
///   the charge is not filled in: it is in no total, and never converted.
enum CountedAmount {
    struct Value: Equatable {
        let currency: String
        let cents: Int64
    }

    /// `lines`: the currency of every account line.
    static func of(_ record: LedgerTransaction, lines: [UUID: String]) -> Value? {
        guard let values = try? record.readFinancials() else { return nil }
        guard OutsideCurrencyTable.contains(record.currencyCode) else {
            return Value(currency: record.currencyCode, cents: values.actualAmountCents)
        }
        guard let account = values.crossCurrencyAccountID, let currency = lines[account],
              let charge = values.movements.first(where: { $0.accountID == account })?.deltaCents else { return nil }
        return Value(currency: currency, cents: charge)
    }
}
