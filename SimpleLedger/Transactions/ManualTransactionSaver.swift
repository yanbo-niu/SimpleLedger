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

    var errorDescription: String? {
        switch self {
        case .invalidAmount: "请输入大于 0 的 SGD 金额，最多保留两位小数。"
        case .amountOutOfRange: "金额超出可保存范围，请输入较小的金额。"
        case .missingDescription: "请填写交易内容。"
        case .invalidCategory: "请选择与个人支出或个人收入对应的分类。"
        case .persistenceFailed: "保存失败，输入内容已保留，请重试。"
        case .accountNotFound: "所选账户已不存在，请重新选择账户或改为未指定。"
        case .invalidPaymentMethod: "人民币支付用于个人消费；记录收入时请选择 SGD 账户或未指定账户。"
        case .invalidMovementAmount: "请输入有效的 SGD 账户变化，最多保留两位小数；负数表示减少，正数表示增加。"
        case .missingMovementAccount: "请为每条账户变化选择一个现有 SGD 账户。"
        case .invalidSpecialMovement: "非个人收付和余额调整需要一个 SGD 账户及非零变动，实际个人收支为 0。"
        case .invalidTransfer: "账户间转账需要两个不同的 SGD 账户，一减一增且金额相等，实际个人收支为 0。"
        case .unresolvedFinancials: "该旧交易的收支性质尚未确定，暂不支持在此修改金额或账户，请保留原交易。"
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
    private let transactionID = UUID()
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    func save(_ draft: ManualTransactionDraft, in container: ModelContainer) throws -> UUID? {
        guard !isSaving, savedID == nil else { return nil }
        isSaving = true
        defer { isSaving = false }
        let transaction = try draft.makeTransaction(id: transactionID)

        // Reuse the application's container, but isolate this write so a failed
        // save cannot be autosaved later or roll back unrelated context changes.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            try draft.validateAccountSelection(in: context)
            context.insert(transaction)
            try persist(context)
            savedID = transactionID
            return transactionID
        } catch {
            context.rollback()
            if let validation = error as? ManualTransactionError { throw validation }
            if let financialError = error as? FinancialError { throw financialError }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
