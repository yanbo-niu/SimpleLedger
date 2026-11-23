import Foundation
import SwiftData

/// Which currency line of an account a record in a given currency uses
/// (3.0 PROPOSAL 3.3, 用户确认):
/// - the account holds the currency → that line;
/// - money coming in to a cash account → a new line;
/// - money going out of a cash account → refused (record an exchange first);
/// - a transport card or "other" account holds one currency only, so any
///   other currency is refused (2026-11-23);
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

    static func resolve(_ group: AccountGroupSnapshot, currency: String, incoming: Bool) -> AccountLineResolution {
        if let line = group.lines.first(where: { $0.currency == currency }) { return .line(line.id) }
        if group.type.hasPrimaryCurrency { return .bankWithoutCurrency }
        if group.type.isSingleCurrency { return .blockedNoCurrency }
        return incoming ? .newLine : .blockedNoCurrency
    }

    /// Adds the currency line to a cash account inside the caller's write;
    /// the caller saves or rolls back. Returns the new row's ID.
    static func addLine(currency: String, toGroup groupID: UUID, in context: ModelContext) throws -> UUID {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        let rows = try context.fetch(descriptor).filter { $0.groupID == groupID && !$0.isDeleted }
        guard let first = rows.first, CurrencyTable.currency(currency) != nil else {
            throw ManualTransactionError.accountNotFound
        }
        guard !first.type.hasPrimaryCurrency, !first.type.isSingleCurrency, !rows.contains(where: { $0.currencyCode == currency }) else {
            throw ManualTransactionError.currencyNotInAccount
        }
        let row = SGDAccount(name: first.name, type: first.type, aliases: first.aliases,
                             currencyCode: currency, groupID: groupID)
        context.insert(row)
        return row.id
    }
}
