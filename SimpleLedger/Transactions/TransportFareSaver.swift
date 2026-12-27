import Foundation
import SwiftData

enum TransportFareError: LocalizedError, Equatable {
    case noAccount
    case accountUnavailable
    case alreadyRecorded
    case notReady

    var errorDescription: String? {
        switch self {
        case .noAccount: String(localized: "还没有选默认账户，请到设置的“交通费提醒”里选择。")
        case .accountUnavailable: String(localized: "默认账户已不能使用，请到设置的“交通费提醒”里重新选择。")
        case .alreadyRecorded: String(localized: "当天已有交通费记录。如需再记一笔，请轻点打开。")
        case .notReady: String(localized: "简记还没准备好，请打开简记后再填。")
        }
    }
}

/// 3.10: accounts whose currency is never in doubt: a bank card (its primary
/// currency), a transport card or "other" account (their only currency), and a
/// cash account while it holds just one.
enum TransportFareAccount {
    static func line(of group: AccountGroupSnapshot) -> AccountLineSnapshot? {
        AccountLineResolver.chargeLine(of: group) ?? (group.lines.count == 1 ? group.lines.first : nil)
    }

    static func eligible(_ groups: [AccountGroupSnapshot]) -> [AccountGroupSnapshot] {
        groups.filter { line(of: $0) != nil }
    }

    /// The preselected account: the only transport card, if there is just one.
    static func suggested(_ groups: [AccountGroupSnapshot]) -> UUID? {
        let cards = eligible(groups).filter { $0.type == .transportCard }
        return cards.count == 1 ? cards[0].id : nil
    }

    static func resolve(_ id: UUID?, in container: ModelContainer) throws
        -> (group: AccountGroupSnapshot, line: AccountLineSnapshot) {
        guard let id else { throw TransportFareError.noAccount }
        guard let group = try AccountStore.groups(in: container).first(where: { $0.id == id }),
              let line = line(of: group) else { throw TransportFareError.accountUnavailable }
        return (group, line)
    }
}

/// 3.10: saves one day's fare as an ordinary finished expense through the same
/// saver, checks and balance rule as the entry page. No AI and no raw note.
@MainActor
enum TransportFareSaver {
    static func draft(day: Date, amountText: String, line: AccountLineSnapshot?) -> ManualTransactionDraft {
        var draft = ManualTransactionDraft()
        draft.date = day
        draft.type = .personalExpense
        draft.category = .transport
        draft.amountText = amountText
        draft.description = String(localized: "交通费")
        if let line {
            draft.currency = line.currency
            draft.accountSelection = .account(line.id)
        }
        return draft
    }

    /// `id` is the record's own ID: a second call with the same one finds the
    /// saved record and changes nothing. `allowsAnother` is the user's explicit
    /// choice to add a fare to a day that already has one.
    static func save(id: UUID, day: Date, text: String, accountID: UUID?, allowsAnother: Bool = false,
                     in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard try context.fetchCount(FinancialLedgerReader.query(id)) == 0 else { return }
        if !allowsAnother, try TransportFareDays.recorded(from: day, in: container).contains(TransportFareDays.key(day)) {
            throw TransportFareError.alreadyRecorded
        }
        let line = try TransportFareAccount.resolve(accountID, in: container).line
        let cents = try TransportFareAmount.cents(from: text, currency: line.currency)
        let draft = draft(day: day, amountText: Money.formatted(cents, currency: line.currency), line: line)
        _ = try ManualTransactionSaver(transactionID: id).save(draft, in: container)
    }
}
