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

    /// Opens a stored transfer. "From" is the source account (the decreasing
    /// side); an end still awaiting its amount (待补充) opens empty.
    init?(transaction: LedgerTransaction, rows: [SGDAccount]) {
        guard transaction.type == .internalTransfer,
              let values = try? transaction.readFinancials(),
              values.referencedAccountIDs.count == 2 else { return nil }
        let ids = values.referencedAccountIDs
        let fromID = transaction.sourceAccountID.flatMap { ids.contains($0) ? $0 : nil }
            ?? values.movements.first(where: { $0.deltaCents < 0 })?.accountID
            ?? ids.first { id in !values.movements.contains { $0.accountID == id && $0.deltaCents > 0 } }
        guard let fromID, let toID = ids.first(where: { $0 != fromID }),
              let fromRow = rows.first(where: { $0.id == fromID }),
              let toRow = rows.first(where: { $0.id == toID }) else { return nil }
        let sent = values.movements.first { $0.accountID == fromID }
        let received = values.movements.first { $0.accountID == toID }
        from = ExchangeEnd(groupID: fromRow.groupID, currency: fromRow.currencyCode,
                           amountText: sent.map { Money.unsignedFormatted($0.deltaCents, currency: fromRow.currencyCode) } ?? "")
        to = ExchangeEnd(groupID: toRow.groupID, currency: toRow.currencyCode,
                         amountText: received.map { Money.unsignedFormatted($0.deltaCents, currency: toRow.currencyCode) } ?? "")
        date = transaction.transactionDate
        notes = transaction.notes ?? ""
        toFollowsFrom = false
    }

    /// The received side copies only the cleaned text: a character the
    /// amount field drops must not reach it, or cleaning it there would count
    /// as the user typing their own received amount.
    mutating func setFromAmount(_ text: String) {
        from.amountText = text
        if toFollowsFrom && from.currency == to.currency {
            to.amountText = AmountInputFilter.sanitize(text, decimals: CurrencyTable.decimals(to.currency))
        }
    }

    mutating func setToAmount(_ text: String) {
        to.amountText = text
        toFollowsFrom = false
    }

    mutating func setFromCurrency(_ code: String) {
        from.currency = code
        followCurrencies()
    }

    mutating func setToCurrency(_ code: String) {
        to.currency = code
        followCurrencies()
    }

    /// 3.5: an amount copied while both currencies were the same is dropped once
    /// they differ (SGD 100 is not JPY 100); one the user typed always stays.
    private mutating func followCurrencies() {
        guard toFollowsFrom else { return }
        to.amountText = from.currency == to.currency ? from.amountText : ""
    }

    var hasAnyAmount: Bool {
        !from.amountText.trimmingCharacters(in: .whitespaces).isEmpty
            || !to.amountText.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

enum ExchangeError: LocalizedError, Equatable {
    case missingAccount
    case missingAmount
    case invalidAmount
    case fromLacksCurrency(account: String, currency: String)
    case toSingleCurrency(account: String, currency: String)
    case sameLine

    var errorDescription: String? {
        switch self {
        case .missingAccount: String(localized: "请为“从”和“到”各选一个账户。")
        case .missingAmount: String(localized: "请至少填写一边的金额；空着的一边会放进「待补充」，之后再填。")
        case .invalidAmount: String(localized: "请输入有效的金额，最多保留两位小数。")
        case let .fromLacksCurrency(account, currency): String(localized: "\(account)里没有 \(currency)，不能从这里转出。")
        case let .toSingleCurrency(account, currency): String(localized: "\(account)只能有一个币种，不能转入 \(currency)。")
        case .sameLine: String(localized: "“从”和“到”是同一个账户的同一个币种，请换一个。")
        }
    }
}

/// A currency line the save added to the receiving account.
struct AddedCurrencyLine: Equatable {
    let account: String
    let currency: String
}

/// One save session per sheet; isolated write, balance check, explicit save.
/// An end left empty is stored as the awaited cross-currency end (待补充).
/// 3.0 内部修正（2026-11-27，用户要求）：转入方（现金或银行卡）没有所选币种时，
/// 保存时给它加上这一行（初始余额 0）；删除这笔记录时这一行保留。
@MainActor
@Observable
final class ExchangeSaver {
    private(set) var isSaving = false
    private(set) var isCompleted = false
    /// Set by a successful save that added a line; nil otherwise.
    private(set) var addedLine: AddedCurrencyLine?

    /// The short notice shown after such a save.
    static func notice(_ line: AddedCurrencyLine) -> String { String(localized: "已为 \(line.account) 添加 \(line.currency)") }
    private let newID = UUID()
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// Empty text is nil (awaited); anything else must be a valid amount.
    static func amount(_ end: ExchangeEnd) throws -> Int64? {
        let text = end.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let value = try? Money.parse(text, currency: end.currency) else { throw ExchangeError.invalidAmount }
        return value
    }

    /// Builds the transfer inside the caller's write: a new one is inserted,
    /// a stored one (`id`) is updated. `added` holds currency lines this write
    /// already added, so several entries saved together (3.1) never add the
    /// same line twice; a single save passes it empty.
    static func makeTransfer(_ draft: ExchangeDraft, id: UUID?, newID: UUID, in context: ModelContext,
                             added: inout [String: UUID],
                             newLines: inout [UUID: (name: String, currency: String)]) throws -> LedgerTransaction {
        var descriptor = FetchDescriptor<SGDAccount>()
        descriptor.includePendingChanges = false
        let rows = try context.fetch(descriptor)
        guard let fromGroup = draft.from.groupID.flatMap({ AccountStore.group($0, rows: rows) }),
              let toGroup = draft.to.groupID.flatMap({ AccountStore.group($0, rows: rows) }) else {
            throw ExchangeError.missingAccount
        }
        // One end may stay empty (待补充) but not both; a typed amount must be valid.
        let sent = try amount(draft.from)
        let received = try amount(draft.to)
        guard sent != nil || received != nil else { throw ExchangeError.missingAmount }
        let fromLine: UUID
        if let line = added["\(fromGroup.id.uuidString)|\(draft.from.currency)"] {
            fromLine = line
        } else if case let .line(line) = AccountLineResolver.resolve(fromGroup, currency: draft.from.currency,
                                                                     incoming: false) {
            fromLine = line
        } else {
            throw ExchangeError.fromLacksCurrency(account: fromGroup.name, currency: draft.from.currency)
        }
        let toLine: UUID
        if let line = added["\(toGroup.id.uuidString)|\(draft.to.currency)"] {
            toLine = line
        } else {
            switch AccountLineResolver.resolve(toGroup, currency: draft.to.currency, incoming: true) {
            case let .line(line): toLine = line
            case .newLine, .bankWithoutCurrency:
                toLine = try AccountLineResolver.addLine(currency: draft.to.currency, toGroup: toGroup.id,
                                                         allowsBankCard: true, in: context)
                added["\(toGroup.id.uuidString)|\(draft.to.currency)"] = toLine
                newLines[toLine] = (name: toGroup.name, currency: draft.to.currency)
            case .blockedNoCurrency:
                throw ExchangeError.toSingleCurrency(account: toGroup.name, currency: draft.to.currency)
            }
        }
        guard fromLine != toLine else { throw ExchangeError.sameLine }

        var movements: [AccountMovement] = []
        if let sent { movements.append(AccountMovement(accountID: fromLine, deltaCents: -sent)) }
        if let received { movements.append(AccountMovement(accountID: toLine, deltaCents: received)) }
        // The awaited end stays marked after it is filled, so the record
        // moves from 待补充 to 最近补充 instead of leaving 外币往来.
        var previousCross: UUID?
        if let id {
            var query = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
            query.fetchLimit = 1
            query.includePendingChanges = false
            previousCross = try context.fetch(query).first.flatMap { try? $0.readFinancials().crossCurrencyAccountID }
        }
        let kept = previousCross.flatMap { $0 == fromLine || $0 == toLine ? $0 : nil }
        let financials = TransactionFinancials(
            actualAmountCents: 0, movements: movements, paymentMethod: .sgdAccount,
            crossCurrencyAccountID: sent == nil ? fromLine : (received == nil ? toLine : kept))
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
            transaction.amountCents = sent ?? received ?? 0
            transaction.notes = notes.isEmpty ? nil : notes
            transaction.modifiedAt = .now
        } else {
            transaction = LedgerTransaction(
                id: newID, transactionDate: draft.date, type: .internalTransfer,
                transactionDescription: description, amountCents: sent ?? received ?? 0,
                notes: notes.isEmpty ? nil : notes, originalInput: description)
            transaction.setLocationCode(LocationSettings().current)
            context.insert(transaction)
        }
        transaction.sourceAccountID = fromLine
        transaction.destinationAccountID = toLine
        transaction.setCurrencyCode(draft.from.currency)
        try transaction.setFinancials(financials, state: .approved)
        return transaction
    }

    /// Creates (id nil) or updates a transfer; returns its ID.
    /// `source`: 3.0「按原文自己填」(new transfers only); the memo moves to 已入账 in the same save.
    func save(_ draft: ExchangeDraft, id: UUID? = nil, source: RawEntrySourceSnapshot? = nil,
              in container: ModelContainer) throws -> UUID? {
        guard !isSaving, !isCompleted else { return nil }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var newLines: [UUID: (name: String, currency: String)] = [:]
            var added: [String: UUID] = [:]
            let transaction = try Self.makeTransfer(draft, id: id, newID: newID, in: context,
                                                    added: &added, newLines: &newLines)
            let toGroupName = newLines.values.first?.name ?? ""
            try BalanceGuard.check(container, action: String(localized: "保存这笔兑换／转账"),
                                   removing: id.map { [$0] } ?? [],
                                   adding: [FinancialLedgerReader.record(transaction)],
                                   openings: newLines.mapValues { _ in 0 }, newLines: newLines)
            if let source, id == nil { try RawEntryManualPosting.attach(transaction, source: source, in: context) }
            try persist(context)
            isCompleted = true
            addedLine = newLines.isEmpty ? nil : AddedCurrencyLine(account: toGroupName, currency: draft.to.currency)
            return transaction.id
        } catch {
            context.rollback()
            if error is ExchangeError || error is BalanceGuardError || error is ManualTransactionError
                || error is FinancialError || error is TransactionEditError
                || error is RawEntryManualPostingError { throw error }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
