import Foundation
import SwiftData

/// 3.0: turns an approved candidate with a currency into a ledger record by
/// the same rules as manual entry (PROPOSAL 3.3, 3.5):
/// - the account holds the currency → that line;
/// - a bank card without it → 待补充 on its primary line (no balance change
///   until the actual charge is filled);
/// - money coming in to a cash, transport or other account without it → a
///   new line, added once per approval and saved with the records;
/// - money going out of such an account → refused;
/// - 3.2: a change entered in the account's own currency (`secondCurrency`)
///   → that line, as the actual charge (filled, or 待补充 when empty); this
///   is how a transport card or "other" account pays in another currency.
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
        // 提示词 1.0: AI 兑换／转账 and 资金往来 candidates.
        if candidate.type == .internalTransfer { return try transfer(candidate, in: context) }
        if candidate.type == .nonPersonalPayment { return try fundMovement(candidate, in: context) }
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
        } else if candidate.hasCrossCurrencyMovement, let chargeCurrency = candidate.secondCurrency {
            let movement = candidate.movements[0]
            guard let groupID = movement.accountID, let group = groups[groupID] else {
                throw ManualTransactionError.accountNotFound
            }
            guard let line = group.lines.first(where: { $0.currency == chargeCurrency }) else {
                throw ManualTransactionError.currencyNotInAccount
            }
            draft.selectPayment(.cardCharge(line.id))
            draft.chargeCurrency = chargeCurrency
            if let delta = movement.deltaCents {
                guard delta != .min, incoming ? delta > 0 : delta < 0 else { throw CandidateReviewError.unresolved }
                draft.actualChargeText = Money.formatted(abs(delta), currency: chargeCurrency)
            }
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

    /// 兑换／转账 by the rules of the 兑换／转账 page (`ExchangeSaver`): the
    /// sending account must hold its currency; the receiving account gets a
    /// new line when it lacks the currency (cash or bank card), a transport
    /// card or "other" account is refused; one empty amount waits (待补充).
    private func transfer(_ candidate: ParsedTransactionCandidate, in context: ModelContext) throws -> LedgerTransaction {
        guard candidate.ambiguities.isEmpty, let currency = candidate.currency,
              let date = candidate.transactionDate, candidate.movements.count == 2 else {
            throw CandidateReviewError.unresolved
        }
        guard let fromID = candidate.movements[0].accountID, let toID = candidate.movements[1].accountID,
              let fromGroup = groups[fromID], let toGroup = groups[toID] else { throw ExchangeError.missingAccount }
        let toCurrency = candidate.secondCurrency ?? currency
        let sent = candidate.movements[0].deltaCents.map { $0.magnitude }
        let received = candidate.movements[1].deltaCents.map { $0.magnitude }
        guard sent != nil || received != nil else { throw ExchangeError.missingAmount }
        guard (sent ?? 0) <= UInt64(Int64.max), (received ?? 0) <= UInt64(Int64.max) else {
            throw FinancialError.overflow
        }
        let fromLine: UUID
        if let id = added["\(fromID.uuidString)|\(currency)"] {
            fromLine = id
        } else if case let .line(id) = AccountLineResolver.resolve(fromGroup, currency: currency, incoming: false) {
            fromLine = id
        } else {
            throw ExchangeError.fromLacksCurrency(account: fromGroup.name, currency: currency)
        }
        let toLine: UUID
        if let id = added["\(toID.uuidString)|\(toCurrency)"] {
            toLine = id
        } else {
            switch AccountLineResolver.resolve(toGroup, currency: toCurrency, incoming: true) {
            case let .line(id): toLine = id
            case .newLine, .bankWithoutCurrency:
                toLine = try AccountLineResolver.addLine(currency: toCurrency, toGroup: toID, allowsBankCard: true,
                                                         in: context)
                added["\(toID.uuidString)|\(toCurrency)"] = toLine
                newLines[toLine] = (name: toGroup.name, currency: toCurrency)
            case .blockedNoCurrency:
                throw ExchangeError.toSingleCurrency(account: toGroup.name, currency: toCurrency)
            }
        }
        guard fromLine != toLine else { throw ExchangeError.sameLine }
        var movements: [AccountMovement] = []
        if let sent { movements.append(AccountMovement(accountID: fromLine, deltaCents: -Int64(sent))) }
        if let received { movements.append(AccountMovement(accountID: toLine, deltaCents: Int64(received))) }
        let financials = TransactionFinancials(
            actualAmountCents: 0, movements: movements, paymentMethod: .sgdAccount,
            crossCurrencyAccountID: sent == nil ? fromLine : (received == nil ? toLine : nil))
        try SpecialFinancialValidation.validate(financials, type: .internalTransfer)
        let transaction = LedgerTransaction(
            transactionDate: date, type: .internalTransfer,
            transactionDescription: "\(fromGroup.name) → \(toGroup.name)",
            amountCents: Int64(sent ?? received ?? 0), sourceAccountID: fromLine, destinationAccountID: toLine,
            notes: notes(candidate), originalInput: source.originalText,
            aiProcessingStatus: .succeeded, reviewStatus: .approved)
        transaction.setLocationCode(source.locationCode)
        transaction.setCurrencyCode(currency)
        try transaction.setFinancials(financials, state: .approved)
        transaction.preserveRawEntrySource(source)
        return transaction
    }

    /// 资金往来 (替人付钱、朋友还钱): no personal income or spending; one
    /// account line changes, or none when the account is 未指定.
    private func fundMovement(_ candidate: ParsedTransactionCandidate, in context: ModelContext) throws -> LedgerTransaction {
        guard candidate.ambiguities.isEmpty, let currency = candidate.currency,
              let date = candidate.transactionDate, candidate.movements.count <= 1 else {
            throw CandidateReviewError.unresolved
        }
        var movements: [AccountMovement] = []
        if let movement = candidate.movements.first {
            guard let delta = movement.deltaCents, delta != 0, delta != .min else { throw CandidateReviewError.unresolved }
            guard case let .line(id, _) = try resolve(movement.accountID, currency: currency, incoming: delta > 0,
                                                      in: context) else {
                throw ManualTransactionError.currencyNotInAccount
            }
            movements = [AccountMovement(accountID: id, deltaCents: delta)]
        }
        let financials = TransactionFinancials(actualAmountCents: 0, movements: movements,
                                               paymentMethod: movements.isEmpty ? nil : .sgdAccount)
        try SpecialFinancialValidation.validate(financials, type: .nonPersonalPayment, allowUnassignedNonPersonal: true)
        let delta = movements.first?.deltaCents ?? 0
        let transaction = LedgerTransaction(
            transactionDate: date, type: .nonPersonalPayment,
            transactionDescription: candidate.transactionDescription,
            merchantOrLocation: candidate.merchantOrLocation, amountCents: Int64(delta.magnitude),
            sourceAccountID: delta < 0 ? movements.first?.accountID : nil,
            destinationAccountID: delta > 0 ? movements.first?.accountID : nil,
            notes: candidate.notes, originalInput: source.originalText,
            aiProcessingStatus: .succeeded, reviewStatus: .approved)
        transaction.setLocationCode(source.locationCode)
        transaction.setCurrencyCode(currency)
        try transaction.setFinancials(financials, state: .approved)
        transaction.preserveRawEntrySource(source)
        return transaction
    }

    /// The AI's short title ("取现") is kept in the notes of a 兑换／转账,
    /// whose own title is "从 → 到" like a manual one.
    private func notes(_ candidate: ParsedTransactionCandidate) -> String? {
        let parts = [candidate.transactionDescription, candidate.notes ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "；")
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
