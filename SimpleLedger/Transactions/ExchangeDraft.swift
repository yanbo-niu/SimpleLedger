import Foundation
import Observation
import SwiftData

/// One end of an exchange/transfer: an account, a currency and a typed amount.
struct ExchangeEnd: Equatable {
    var groupID: UUID?
    var currency: String
    var amountText = ""
}

/// 3.0 兑换／转账 (design 06): money moves from one of the user's own account
/// lines to another, possibly in another currency. Both amounts are typed by
/// hand — no rate, no fee field; the gap in one currency is the fee. Not
/// income or spending (actual 0). Stored as the existing internalTransfer type
/// with two movements, so pre-3.0 transfers open here unchanged.
struct ExchangeDraft: Equatable {
    var from: ExchangeEnd
    var to: ExchangeEnd
    var date = LedgerTransaction.transactionCalendar.startOfDay(for: .now)
    var notes = ""
    /// Same currency: the received amount follows the sent amount until the
    /// user types their own (the difference is the fee).
    var toFollowsFrom = true

    init(currency: String = LocationSettings().defaultCurrency) {
        from = ExchangeEnd(currency: currency)
        to = ExchangeEnd(currency: currency)
    }

    /// Opens a stored transfer: the negative movement is "from".
    init?(transaction: LedgerTransaction, rows: [SGDAccount]) {
        guard transaction.type == .internalTransfer,
              let values = try? transaction.readFinancials(), values.movements.count == 2,
              let out = values.movements.first(where: { $0.deltaCents < 0 }),
              let into = values.movements.first(where: { $0.deltaCents > 0 }),
              let outRow = rows.first(where: { $0.id == out.accountID }),
              let intoRow = rows.first(where: { $0.id == into.accountID }) else { return nil }
        from = ExchangeEnd(groupID: outRow.groupID, currency: outRow.currencyCode,
                           amountText: Money.unsignedFormatted(out.deltaCents, currency: outRow.currencyCode))
        to = ExchangeEnd(groupID: intoRow.groupID, currency: intoRow.currencyCode,
                         amountText: Money.formatted(into.deltaCents, currency: intoRow.currencyCode))
        date = transaction.transactionDate
        notes = transaction.notes ?? ""
        toFollowsFrom = false
    }

    mutating func setFromAmount(_ text: String) {
        from.amountText = text
        if toFollowsFrom && from.currency == to.currency { to.amountText = text }
    }

    mutating func setToAmount(_ text: String) {
        to.amountText = text
        toFollowsFrom = false
    }

    mutating func setFromCurrency(_ code: String) {
        from.currency = code
        if toFollowsFrom && from.currency == to.currency { to.amountText = from.amountText }
    }

    mutating func setToCurrency(_ code: String) {
        to.currency = code
        if toFollowsFrom && from.currency == to.currency { to.amountText = from.amountText }
    }

    var hasAnyAmount: Bool {
        !from.amountText.trimmingCharacters(in: .whitespaces).isEmpty
            || !to.amountText.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

enum ExchangeError: LocalizedError, Equatable {
    case missingAccount
    case missingAmount
    case fromLacksCurrency(account: String, currency: String)
    case toCannotHoldCurrency(account: String, currency: String)
    case sameLine

    var errorDescription: String? {
        switch self {
        case .missingAccount: "请为“从”和“到”各选一个账户。"
        case .missingAmount: "请填写转出和转入的金额。"
        case let .fromLacksCurrency(account, currency): "\(account)里没有 \(currency)，不能从这里转出。"
        case let .toCannotHoldCurrency(account, currency): "\(account)里没有 \(currency)，银行卡不能自动添加币种，请先在账户里添加。"
        case .sameLine: "“从”和“到”是同一个账户的同一个币种，请换一个。"
        }
    }
}

/// One save session per sheet; isolated write, balance check, explicit save.
@MainActor
@Observable
final class ExchangeSaver {
    private(set) var isSaving = false
    private(set) var isCompleted = false
    private let newID = UUID()
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// Creates (id nil) or updates a transfer; returns its ID.
    func save(_ draft: ExchangeDraft, id: UUID? = nil, in container: ModelContainer) throws -> UUID? {
        guard !isSaving, !isCompleted else { return nil }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var descriptor = FetchDescriptor<SGDAccount>()
            descriptor.includePendingChanges = false
            let rows = try context.fetch(descriptor)
            guard let fromGroup = draft.from.groupID.flatMap({ AccountStore.group($0, rows: rows) }),
                  let toGroup = draft.to.groupID.flatMap({ AccountStore.group($0, rows: rows) }) else {
                throw ExchangeError.missingAccount
            }
            guard let sent = try? Money.parse(draft.from.amountText, currency: draft.from.currency),
                  let received = try? Money.parse(draft.to.amountText, currency: draft.to.currency) else {
                throw ExchangeError.missingAmount
            }
            guard case let .line(fromLine) = AccountLineResolver.resolve(fromGroup, currency: draft.from.currency,
                                                                         incoming: false) else {
                throw ExchangeError.fromLacksCurrency(account: fromGroup.name, currency: draft.from.currency)
            }
            var newLines: [UUID: (name: String, currency: String)] = [:]
            let toLine: UUID
            switch AccountLineResolver.resolve(toGroup, currency: draft.to.currency, incoming: true) {
            case let .line(line): toLine = line
            case .newLine:
                toLine = try AccountLineResolver.addLine(currency: draft.to.currency, toGroup: toGroup.id, in: context)
                newLines[toLine] = (name: toGroup.name, currency: draft.to.currency)
            case .blockedNoCurrency, .bankWithoutCurrency:
                throw ExchangeError.toCannotHoldCurrency(account: toGroup.name, currency: draft.to.currency)
            }
            guard fromLine != toLine else { throw ExchangeError.sameLine }

            let financials = TransactionFinancials(
                actualAmountCents: 0,
                movements: [AccountMovement(accountID: fromLine, deltaCents: -sent),
                            AccountMovement(accountID: toLine, deltaCents: received)],
                paymentMethod: .sgdAccount)
            try SpecialFinancialValidation.validate(financials, type: .internalTransfer)
            let description = "\(fromGroup.name) → \(toGroup.name)"
            let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let transaction: LedgerTransaction
            if let id {
                var query = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
                query.fetchLimit = 1
                guard let existing = try context.fetch(query).first, existing.type == .internalTransfer else {
                    throw TransactionEditError.notFound
                }
                transaction = existing
                transaction.transactionDate = draft.date
                transaction.transactionDescription = description
                transaction.amountCents = sent
                transaction.notes = notes.isEmpty ? nil : notes
                transaction.modifiedAt = .now
            } else {
                transaction = LedgerTransaction(
                    id: newID, transactionDate: draft.date, type: .internalTransfer,
                    transactionDescription: description, amountCents: sent,
                    notes: notes.isEmpty ? nil : notes, originalInput: description)
                transaction.setLocationCode(LocationSettings().current)
                context.insert(transaction)
            }
            transaction.sourceAccountID = fromLine
            transaction.destinationAccountID = toLine
            transaction.setCurrencyCode(draft.from.currency)
            try transaction.setFinancials(financials, state: .approved)
            try BalanceGuard.check(container, action: "保存这笔兑换／转账",
                                   removing: id.map { [$0] } ?? [],
                                   adding: [FinancialLedgerReader.record(transaction)],
                                   openings: newLines.mapValues { _ in 0 }, newLines: newLines)
            try persist(context)
            isCompleted = true
            return transaction.id
        } catch {
            context.rollback()
            if error is ExchangeError || error is BalanceGuardError || error is ManualTransactionError
                || error is FinancialError || error is TransactionEditError { throw error }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
