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
        if let approvedAt = approval?.approvedAt {
            origin = String(localized: "AI 转录 · \(Self.format(approvedAt, "M月d日 HH:mm")) 确认入账")
        } else {
            origin = String(localized: "手动记账 · \(Self.format(transaction.createdAt, "M月d日 HH:mm")) 记录")
        }
        let source = transaction.rawEntrySource?.originalText
            ?? (approval == nil ? nil : transaction.originalInput)
        return TransactionDetailSnapshot(
            id: transaction.id, date: transaction.transactionDate, type: transaction.type,
            category: transaction.category, title: transaction.transactionDescription,
            merchant: transaction.merchantOrLocation, notes: transaction.notes,
            financials: financials, currency: transaction.currencyCode,
            paymentText: LedgerPresentation.paymentText(for: transaction) ?? String(localized: "未指定"),
            statusText: LedgerPresentation.financialStatusText(for: transaction),
            sourceText: source.flatMap { $0.isEmpty ? nil : $0 },
            originText: origin,
            canEdit: ManualTransactionDraft.canEditFinancials(transaction))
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

    static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
