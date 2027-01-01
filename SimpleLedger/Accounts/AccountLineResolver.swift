import Foundation
import SwiftData

/// Which currency line of an account a record in a given currency uses
/// (3.0 PROPOSAL 3.3, 用户确认):
/// - the account holds the currency → that line;
/// - money coming in to a cash account → a new line;
/// - money going out of a cash account → refused (record an exchange first);
/// - a transport card or "other" account holds one currency only, so any
///   other currency is refused here (2026-11-23); 3.2: a personal expense or
///   income in another currency instead moves its one line by the amount in
///   that line's currency (`chargeLine`), like a bank card's actual charge;
/// - a bank card without the currency → its actual charge, in the card's
///   primary currency, is filled in later (待补充).
enum AccountLineResolution: Equatable {
    case line(UUID)
    case newLine
    case blockedNoCurrency
    case bankWithoutCurrency
}

enum AccountLineResolver {
    /// A bank card's primary-currency line (where its actual charge lands).
    static func primaryLine(of group: AccountGroupSnapshot) -> UUID? {
        guard let primary = group.primaryCurrency else { return nil }
        return group.lines.first { $0.currency == primary }?.id
    }

    /// 3.2: where a personal expense or income in a currency the account
    /// lacks lands, in the account's own currency: a bank card's primary
    /// line, or the one line of a transport card or "other" account. nil for
    /// cash (spending is refused, income adds a line).
    static func chargeLine(of group: AccountGroupSnapshot) -> AccountLineSnapshot? {
        if group.type.hasPrimaryCurrency {
            return group.lines.first { $0.currency == group.primaryCurrency }
        }
        return group.type.isSingleCurrency ? group.lines.first : nil
    }

    static func resolve(_ group: AccountGroupSnapshot, currency: String, incoming: Bool) -> AccountLineResolution {
        if let line = group.lines.first(where: { $0.currency == currency }) { return .line(line.id) }
        if group.type.hasPrimaryCurrency { return .bankWithoutCurrency }
        if group.type.isSingleCurrency { return .blockedNoCurrency }
        // 3.15: no account ever holds an outside currency.
        return incoming && !OutsideCurrencyTable.contains(currency) ? .newLine : .blockedNoCurrency
    }

    /// Adds the currency line to a cash account inside the caller's write;
    /// the caller saves or rolls back. Returns the new row's ID.
    /// 3.0 内部修正（2026-11-27，用户要求）：兑换／转账的转入方是银行卡时也自动加
    /// 这一行（`allowsBankCard`）；交通卡／其他仍只能有一个币种。
    static func addLine(currency: String, toGroup groupID: UUID, allowsBankCard: Bool = false,
                        in context: ModelContext) throws -> UUID {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        let rows = try context.fetch(descriptor).filter { $0.groupID == groupID && !$0.isDeleted }
        guard let first = rows.first, CurrencyTable.currency(currency) != nil else {
            throw ManualTransactionError.accountNotFound
        }
        guard allowsBankCard || !first.type.hasPrimaryCurrency, !first.type.isSingleCurrency,
              !rows.contains(where: { $0.currencyCode == currency }) else {
            throw ManualTransactionError.currencyNotInAccount
        }
        // A bank card's new line carries the card's primary currency, so the
        // group reads the same whichever row comes first.
        let row = SGDAccount(name: first.name, type: first.type, aliases: first.aliases,
                             currencyCode: currency, groupID: groupID,
                             primaryCurrencyCode: first.primaryCurrencyCode)
        context.insert(row)
        return row.id
    }
}
