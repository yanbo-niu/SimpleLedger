import Foundation
import SwiftData

struct LedgerDateGroup: Identifiable {
    let date: Date
    let transactions: [LedgerTransaction]
    var id: Date { date }
}

/// Deterministic presentation only; no balances, totals or financial aggregation.
enum LedgerPresentation {
    static func groups(_ transactions: [LedgerTransaction]) -> [LedgerDateGroup] {
        let byDate = Dictionary(grouping: transactions) {
            LedgerTransaction.transactionCalendar.startOfDay(for: $0.transactionDate)
        }
        return byDate.keys.sorted(by: >).map { date in
            let sorted = byDate[date, default: []].sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            return LedgerDateGroup(date: date, transactions: sorted)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    static func dateTitle(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func typeName(_ type: TransactionType) -> String {
        switch type {
        case .personalExpense: "个人支出"
        case .personalIncome: "个人收入"
        case .nonPersonalPayment: "非本人付款"
        case .internalTransfer: "内部转账"
        case .balanceAdjustment: "余额调整"
        }
    }

    static func amountText(for transaction: LedgerTransaction) -> String {
        let formatted = SGDAmount.formatted(transaction.amountCents)
        // Strip the text sign without negating Int64.min or using floating point.
        let magnitude = transaction.amountCents < 0 ? String(formatted.dropFirst()) : formatted
        switch transaction.type {
        case .personalExpense: return "-S$\(magnitude)"
        case .personalIncome: return "+S$\(magnitude)"
        case .nonPersonalPayment, .internalTransfer: return "S$\(magnitude)"
        case .balanceAdjustment:
            let sign = transaction.amountCents < 0 ? "-" : (transaction.amountCents > 0 ? "+" : "")
            return "\(sign)S$\(magnitude)"
        }
    }
}

enum LedgerReader {
    /// Resolve the selected UUID again so an editor never opens a stale row snapshot.
    static func loadDraft(id: UUID, in container: ModelContainer) throws -> ManualTransactionDraft {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        descriptor.includePendingChanges = false
        guard let transaction = try context.fetch(descriptor).first else {
            throw TransactionEditError.notFound
        }
        guard transaction.type == .personalExpense || transaction.type == .personalIncome else {
            throw TransactionEditError.unsupportedType
        }
        return ManualTransactionDraft(transaction: transaction)
    }
}
