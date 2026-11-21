import Foundation
import SwiftData

/// 3.0: turns an approved candidate with a currency into a ledger record by
/// the same rules as manual entry (PROPOSAL 3.3, 3.5):
/// - the account holds the currency → that line;
/// - a bank card without it → 待补充 on its primary line (no balance change
///   until the actual charge is filled);
/// - money coming in to a cash, transport or other account without it → a
///   new line, added once per approval and saved with the records;
/// - money going out of such an account → refused.
/// The caller inserts the records, checks balances and saves or rolls back.
final class CandidateTransactionBuilder {
    private let groups: [UUID: AccountGroupSnapshot]
    private let source: RawEntrySourceSnapshot
    /// Lines added during this approval, for the balance check.
    private(set) var newLines: [UUID: (name: String, currency: String)] = [:]
    private var added: [String: UUID] = [:]

    init(groups: [AccountGroupSnapshot], source: RawEntrySourceSnapshot) {
        self.groups = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.source = source
    }

    func transaction(for candidate: ParsedTransactionCandidate, in context: ModelContext) throws -> LedgerTransaction {
        guard candidate.ambiguities.isEmpty, let currency = candidate.currency,
              let date = candidate.transactionDate, let type = candidate.type,
              type == .personalExpense || type == .personalIncome,
              let actual = candidate.actualAmountCents, actual != 0, actual != .min,
              let category = candidate.category else { throw CandidateReviewError.unresolved }
        var draft = ManualTransactionDraft()
        draft.date = date
        draft.type = type
        draft.category = category
        draft.currency = currency
        draft.location = source.locationCode
        draft.amountText = Money.formatted(abs(actual), currency: currency)
        draft.description = candidate.transactionDescription
        draft.merchantOrLocation = candidate.merchantOrLocation ?? ""
        draft.notes = candidate.notes ?? ""

        let incoming = type == .personalIncome
        var pendingLines: [UUID: String] = [:]
        if candidate.movements.isEmpty {
            draft.accountSelection = .unspecified
        } else if candidate.movements.count == 1, let delta = candidate.movements[0].deltaCents, delta == actual {
            let movement = candidate.movements[0]
            switch try resolve(movement.accountID, currency: currency, incoming: incoming, in: context) {
            case let .line(id, isNew):
                draft.accountSelection = .account(id)
                if isNew { pendingLines[id] = currency }
            case let .cardCharge(id, primary):
                draft.accountSelection = .cardCharge(id)
                draft.chargeCurrency = primary
            }
        } else {
            // Independent account amounts (e.g. paid 20 by card, own share 10)
            // stay in the record's currency only.
            draft.selectPayment(.customAccounts)
            draft.movementDrafts = try candidate.movements.map { movement in
                guard let delta = movement.deltaCents else { throw CandidateReviewError.unresolved }
                guard case let .line(id, isNew) = try resolve(movement.accountID, currency: currency,
                                                              incoming: delta > 0, in: context) else {
                    throw ManualTransactionError.currencyNotInAccount
                }
                if isNew { pendingLines[id] = currency }
                return ManualMovementDraft(accountID: id, amountText: Money.formatted(delta, currency: currency))
            }
        }

        let transaction = try draft.makeTransaction(id: UUID(), originalInput: source.originalText)
        try draft.validateAccountSelection(in: context, pendingAccountIDs: Set(newLines.keys))
        try draft.validateLineCurrencies(in: context, pending: newLines.mapValues(\.currency).merging(pendingLines) { $1 })
        transaction.aiProcessingStatus = .succeeded
        transaction.reviewStatus = .approved
        transaction.preserveRawEntrySource(source)
        return transaction
    }

    private enum Resolution {
        case line(UUID, isNew: Bool)
        case cardCharge(UUID, primary: String?)
    }

    private func resolve(_ groupID: UUID?, currency: String, incoming: Bool,
                         in context: ModelContext) throws -> Resolution {
        guard let groupID, let group = groups[groupID] else { throw ManualTransactionError.accountNotFound }
        if let id = added["\(groupID.uuidString)|\(currency)"] { return .line(id, isNew: true) }
        switch AccountLineResolver.resolve(group, currency: currency, incoming: incoming) {
        case let .line(id):
            return .line(id, isNew: false)
        case .bankWithoutCurrency:
            guard let primary = AccountLineResolver.primaryLine(of: group) else {
                throw ManualTransactionError.accountNotFound
            }
            return .cardCharge(primary, primary: group.primaryCurrency)
        case .newLine:
            let id = try AccountLineResolver.addLine(currency: currency, toGroup: groupID, in: context)
            added["\(groupID.uuidString)|\(currency)"] = id
            newLines[id] = (name: group.name, currency: currency)
            return .line(id, isNew: true)
        case .blockedNoCurrency:
            throw ManualTransactionError.currencyNotInAccount
        }
    }
}
