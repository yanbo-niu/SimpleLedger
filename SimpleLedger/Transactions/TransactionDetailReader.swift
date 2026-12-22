import Foundation
import SwiftData

/// Read-only snapshot of one formal transaction for the detail page.
struct TransactionDetailSnapshot {
    let id: UUID
    let date: Date
    let type: TransactionType
    let category: TransactionCategory?
    let title: String
    let merchant: String?
    let notes: String?
    let financials: TransactionFinancials?
    /// Currency of the actual amount (3.0).
    let currency: String
    let paymentText: String
    let statusText: String?
    let sourceText: String?
    let originText: String
    let canEdit: Bool
}

enum TransactionDetailReader {
    /// Fresh, read-only fetch; never mutates or repairs storage.
    static func load(id: UUID, in container: ModelContainer) throws -> TransactionDetailSnapshot? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = false
        guard let transaction = try context.fetch(descriptor).first else { return nil }
        let approved = FinancialLedgerReader.isApproved(transaction)
        let financials = approved ? try? transaction.readFinancials() : nil

        var groups = FetchDescriptor<PendingCandidateGroup>()
        groups.includePendingChanges = false
        let approval = try context.fetch(groups).first {
            $0.hasValidCompletionReceipt && ($0.postedTransactionIDs ?? []).contains(id)
        }
        let origin: String
        if transaction.importBatchID != nil {
            origin = String(localized: "CSV 导入 · \(Self.format(LedgerClock.wall(transaction.createdAt), "M月d日 HH:mm")) 导入")
        // 3.5: 按原文记账 also leaves a completion receipt, but no AI was involved.
        } else if let approvedAt = approval?.approvedAt, transaction.aiProcessingStatus == .succeeded {
            origin = String(localized: "AI 转录 · \(Self.format(LedgerClock.wall(approvedAt), "M月d日 HH:mm")) 确认入账")
        } else {
            origin = String(localized: "手动记账 · \(Self.format(LedgerClock.wall(transaction.createdAt), "M月d日 HH:mm")) 记录")
        }
        let source = transaction.rawEntrySource?.originalText
            ?? (approval == nil ? nil : transaction.originalInput)
        return TransactionDetailSnapshot(
            id: transaction.id, date: transaction.transactionDate, type: transaction.type,
            category: transaction.category, title: transaction.transactionDescription,
            merchant: transaction.merchantOrLocation, notes: transaction.notes,
            financials: financials, currency: transaction.currencyCode,
            paymentText: accountPaymentText(transaction, financials: financials, in: container)
                ?? LedgerPresentation.paymentText(for: transaction) ?? String(localized: "未指定"),
            statusText: LedgerPresentation.financialStatusText(for: transaction),
            sourceText: source.flatMap { $0.isEmpty ? nil : $0 },
            originText: origin,
            canEdit: ManualTransactionDraft.canEditFinancials(transaction))
    }

    /// 3.3: a personal record paid from accounts names them (was "账户支付").
    private static func accountPaymentText(_ transaction: LedgerTransaction, financials: TransactionFinancials?,
                                           in container: ModelContainer) -> String? {
        guard transaction.paymentMethod == .sgdAccount, let financials, financials.actualAmountCents != 0,
              !financials.movements.isEmpty, let names = try? AccountStore.names(in: container) else { return nil }
        var shown: [String] = []
        for movement in financials.movements {
            let name = names[movement.accountID] ?? String(localized: "账户不可用")
            if !shown.contains(name) { shown.append(name) }
        }
        return shown.joined(separator: AppText.listComma)
    }

    /// The stored transfer as an exchange draft, for the 兑换／转账 sheet.
    static func exchangeDraft(id: UUID, in container: ModelContainer) throws -> ExchangeDraft? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = false
        guard let transaction = try context.fetch(descriptor).first else { return nil }
        return ExchangeDraft(transaction: transaction, rows: try context.fetch(FetchDescriptor<SGDAccount>()))
    }

    /// The pattern is the Chinese layout; other languages get the system's layout.
    static func format(_ date: Date, _ pattern: String) -> String {
        AppDateFormat.string(date, pattern)
    }
}
