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

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    /// Ledger section title, e.g. "11月12日 星期四".
    static func dayTitle(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// Display-only day total of approved personal expenses (positive cents).
    /// Unapproved or unreadable records are skipped; nil on overflow.
    /// Every currency's day total of approved personal expenses, in table
    /// order, leaving out currencies with none (3.0 day headers).
    static func dayExpenses(_ transactions: [LedgerTransaction]) -> [(currency: String, cents: Int64)] {
        Set(transactions.map(\.currencyCode))
            .sorted { CurrencyTable.order($0) < CurrencyTable.order($1) }
            .compactMap { code in
                guard let cents = dayExpenseCents(transactions, currency: code), cents > 0 else { return nil }
                return (code, cents)
            }
    }

    /// 3.0: one currency per total (SGD by default); currencies never add up.
    static func dayExpenseCents(_ transactions: [LedgerTransaction],
                                currency: String = CurrencyTable.legacyCode) -> Int64? {
        var total: Int64 = 0
        for transaction in transactions where FinancialLedgerReader.isApproved(transaction)
            && transaction.currencyCode == currency {
            guard let actual = try? transaction.readFinancials().actualAmountCents, actual < 0 else { continue }
            guard actual != .min else { return nil }
            let (next, overflow) = total.addingReportingOverflow(-actual)
            guard !overflow else { return nil }
            total = next
        }
        return total
    }

    static func typeName(_ type: TransactionType) -> String {
        switch type {
        case .personalExpense: String(localized: "个人支出")
        case .personalIncome: String(localized: "个人收入")
        case .nonPersonalPayment: String(localized: "非个人收付")
        case .internalTransfer: String(localized: "兑换／转账")
        case .balanceAdjustment: String(localized: "余额调整")
        }
    }

    static func amountText(for transaction: LedgerTransaction) -> String {
        if let actual = transaction.actualAmountCents {
            return Money.displaySigned(actual, currency: transaction.currencyCode)
        }
        // Strip the text sign without negating Int64.min or using floating point.
        let magnitude = transaction.currencyCode + " "
            + Money.unsignedGrouped(transaction.amountCents, currency: transaction.currencyCode)
        switch transaction.type {
        case .personalExpense: return "-" + magnitude
        case .personalIncome: return "+" + magnitude
        case .nonPersonalPayment, .internalTransfer: return magnitude
        case .balanceAdjustment:
            let sign = transaction.amountCents < 0 ? "-" : (transaction.amountCents > 0 ? "+" : "")
            return sign + magnitude
        }
    }

    static func financialStatusText(for transaction: LedgerTransaction) -> String? {
        guard !FinancialLedgerReader.isApproved(transaction)
            || (try? transaction.readFinancials()) == nil else { return nil }
        return String(localized: "待核对 · 未计入统计")
    }

    static func paymentText(for transaction: LedgerTransaction) -> String? {
        guard transaction.financialVersion == 1, transaction.actualAmountCents != nil else { return nil }
        switch transaction.paymentMethod {
        case .rmb: return String(localized: "人民币支付")
        case .sgdAccount: return transaction.actualAmountCents == 0 ? String(localized: "账户变动") : String(localized: "账户支付")
        case nil:
            return (try? transaction.readFinancials().movements.isEmpty) == false
                ? String(localized: "支付方式未指定") : String(localized: "未指定账户")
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
        guard ManualTransactionDraft.canEditFinancials(transaction) else {
            throw TransactionEditError.unsupportedType
        }
        return ManualTransactionDraft(transaction: transaction)
    }
}
