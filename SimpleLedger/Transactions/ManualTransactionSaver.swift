import Foundation
import Observation
import SwiftData

enum ManualTransactionError: LocalizedError {
    case invalidAmount
    case amountOutOfRange
    case missingDescription
    case invalidCategory
    case persistenceFailed
    case accountNotFound
    case invalidPaymentMethod
    case invalidMovementAmount
    case missingMovementAccount
    case invalidSpecialMovement
    case invalidTransfer
    case unresolvedFinancials
    case currencyNotInAccount
    case currencyMismatch
    case invalidCharge
    case needsChargedAccount

    var errorDescription: String? {
        switch self {
        case .invalidAmount: String(localized: "请输入大于 0 的金额，最多保留两位小数。")
        case .amountOutOfRange: String(localized: "金额超出可保存范围，请输入较小的金额。")
        case .missingDescription: String(localized: "请填写交易内容。")
        case .invalidCategory: String(localized: "请选择与个人支出或个人收入对应的分类。")
        case .persistenceFailed: String(localized: "保存失败，输入内容已保留，请重试。")
        case .accountNotFound: String(localized: "所选账户已不存在，请重新选择账户或改为未指定。")
        case .invalidPaymentMethod: String(localized: "人民币支付只用于以前的个人消费记录；记录收入时请选择账户或未指定账户。")
        case .invalidMovementAmount: String(localized: "请输入有效的账户变化，最多保留两位小数；负数表示减少，正数表示增加。")
        case .missingMovementAccount: String(localized: "请为每条账户变化选择一个现有账户。")
        case .invalidSpecialMovement: String(localized: "资金往来和余额调整需要选一个账户并填写非零的变化，实际个人收支为 0。")
        case .invalidTransfer: String(localized: "兑换／转账需要两个不同的账户币种，一边转出、一边转入，不算收入也不算支出。")
        case .unresolvedFinancials: String(localized: "该旧交易的收支性质尚未确定，暂不支持在此修改金额或账户，请保留原交易。")
        case .currencyNotInAccount: String(localized: "所选账户里没有这个币种，不能这样记。请换一个账户，或把这笔的币种改成该账户的币种；也可以先记一笔兑换。")
        case .currencyMismatch: String(localized: "账户变化的币种与这笔交易的币种不同，请重新选择账户。")
        case .invalidCharge: String(localized: "请输入有效的实际扣款，最多两位小数；也可以先空着，之后再补。")
        case .needsChargedAccount: String(localized: "账户里没有这个币种，请选实际扣款的账户（不能是现金或未指定），实际扣了多少可以之后再补。")
        }
    }
}

/// One instance per entry form. Synchronous main-actor writes plus a completion
/// guard prevent queued button taps from inserting the same draft twice.
@MainActor
@Observable
final class ManualTransactionSaver {
    private(set) var isSaving = false
    private(set) var savedID: UUID?
    private let transactionID: UUID
    private let persist: (ModelContext) throws -> Void

    /// 3.10: a caller that may be asked twice for the same record passes its ID.
    init(transactionID: UUID = UUID(), persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.transactionID = transactionID
        self.persist = persist
    }

    /// `source`: 3.0「按原文自己填」—— the untranscribed memo this record is
    /// filled from; it moves to 已入账 in the same save.
    func save(_ draft: ManualTransactionDraft, source: RawEntrySourceSnapshot? = nil,
              in container: ModelContainer) throws -> UUID? {
        guard !isSaving, savedID == nil else { return nil }
        isSaving = true
        defer { isSaving = false }
        // Reuse the application's container, but isolate this write so a failed
        // save cannot be autosaved later or roll back unrelated context changes.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            let (draft, newLines) = try ManualLinePreparation.prepare(draft, in: context)
            let transaction = try draft.makeTransaction(id: transactionID, originalInput: source?.originalText)
            try draft.validateAccountSelection(in: context, pendingAccountIDs: Set(newLines.keys))
            try draft.validateLineCurrencies(in: context, pending: newLines.mapValues { $0.currency })
            try BalanceGuard.check(container, action: String(localized: "保存这笔记录"), adding: [FinancialLedgerReader.record(transaction)],
                                   openings: newLines.mapValues { _ in 0 }, newLines: newLines)
            context.insert(transaction)
            if let source { try RawEntryManualPosting.attach(transaction, source: source, in: context) }
            try persist(context)
            savedID = transactionID
            return transactionID
        } catch {
            context.rollback()
            if let validation = error as? ManualTransactionError { throw validation }
            if let financialError = error as? FinancialError { throw financialError }
            if let balance = error as? BalanceGuardError { throw balance }
            if let posting = error as? RawEntryManualPostingError { throw posting }
            throw ManualTransactionError.persistenceFailed
        }
    }
}

/// 3.0: before resolving a draft, add the currency line it needs (money coming
/// in to a cash account) inside the caller's write.
enum ManualLinePreparation {
    static func prepare(_ draft: ManualTransactionDraft, in context: ModelContext) throws
        -> (ManualTransactionDraft, [UUID: (name: String, currency: String)]) {
        guard case let .newCurrencyLine(groupID) = draft.accountSelection else { return (draft, [:]) }
        guard !draft.hasOutsideCurrency else { throw ManualTransactionError.needsChargedAccount }
        guard draft.type == .personalIncome else { throw ManualTransactionError.currencyNotInAccount }
        let id = try AccountLineResolver.addLine(currency: draft.currency, toGroup: groupID, in: context)
        var draft = draft
        draft.accountSelection = .account(id)
        let name = try AccountStore.names(in: context.container)[groupID] ?? ""
        return (draft, [id: (name: name, currency: draft.currency)])
    }
}
