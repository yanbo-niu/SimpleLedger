import Foundation

/// How a draft's payment choice maps to the user's accounts in the draft's
/// currency. 3.1: moved here from the entry page unchanged, so the home "+"
/// form, editing and 按原文记账 (several entries) share it.
extension ManualTransactionDraft {
    /// The chip for an account maps to its line in the record's currency, or
    /// marks the account as lacking that currency.
    func paymentSelection(for group: AccountGroupSnapshot) -> ManualAccountSelection {
        switch AccountLineResolver.resolve(group, currency: currency, incoming: type == .personalIncome) {
        case let .line(id): .account(id)
        case .newLine: .newCurrencyLine(group.id)
        case .bankWithoutCurrency, .blockedNoCurrency:
            // 3.2: a transport card or "other" account also takes the amount
            // in its own currency (实际扣款), like a bank card; cash has none.
            AccountLineResolver.chargeLine(of: group).map { .cardCharge($0.id) } ?? .newCurrencyLine(group.id)
        }
    }

    /// After the currency or direction changes, keep the same account chosen.
    mutating func remapAccount(accounts: [AccountSnapshot], groups: [AccountGroupSnapshot]) {
        let groupID: UUID?
        switch accountSelection {
        case let .account(id), let .cardCharge(id): groupID = accounts.first { $0.id == id }?.groupID
        case let .newCurrencyLine(id): groupID = id
        case .keepExisting:
            // 3.5: editing a saved record into another currency moves it to the
            // same account's line in that currency; until then nothing changes.
            guard isPersonal, !preservesIndependentMovements, let movements = originalFinancials?.movements,
                  movements.count == 1, let line = accounts.first(where: { $0.id == movements[0].accountID }),
                  line.currency != currency else { return }
            groupID = line.groupID
        default: groupID = nil
        }
        guard let groupID, let group = groups.first(where: { $0.id == groupID }) else { return }
        let updated = paymentSelection(for: group)
        if updated != accountSelection { selectPayment(updated) }
    }

    /// The selected account when it lacks the record's currency.
    func accountLackingCurrency(in groups: [AccountGroupSnapshot]) -> AccountGroupSnapshot? {
        guard case let .newCurrencyLine(groupID) = accountSelection else { return nil }
        return groups.first { $0.id == groupID }
    }

    /// Spending from a cash account without the currency, or any record in
    /// another currency on a single-currency account (2026-11-23).
    func isBlockedByCurrency(in groups: [AccountGroupSnapshot]) -> Bool {
        guard let group = accountLackingCurrency(in: groups) else { return false }
        return group.type.isSingleCurrency || type != .personalIncome || hasOutsideCurrency
    }

    /// The account (a bank card, or 3.2 a transport card or "other" account)
    /// and its charge line's currency when this record waits for, or holds,
    /// the actual charge in that currency.
    func chargeCard(in groups: [AccountGroupSnapshot]) -> (group: AccountGroupSnapshot, currency: String)? {
        guard case let .cardCharge(line) = accountSelection,
              let group = groups.first(where: { $0.lines.contains { $0.id == line } }),
              let currency = group.lines.first(where: { $0.id == line })?.currency else { return nil }
        return (group, currency)
    }
}
