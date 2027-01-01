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

    static func dateTitle(_ date: Date) -> String {
        AppDateFormat.string(date, "yyyy年M月d日")
    }

    /// Ledger section title, e.g. "11月12日 星期四" (English: "Thursday, 12 November").
    static func dayTitle(_ date: Date) -> String {
        AppDateFormat.string(date, "M月d日 EEEE")
    }

    /// "12月27日", "12月1日 至 31日", "1月1日 至 12月31日".
    static func rangeText(_ interval: DateInterval) -> String {
        let calendar = LedgerTransaction.transactionCalendar
        let first = interval.start, last = interval.end.addingTimeInterval(-1)
        if calendar.isDate(first, inSameDayAs: last) { return AppDateFormat.string(first, "M月d日") }
        let isSameYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
        guard AppDateFormat.usesChinese else {
            let formatter = DateIntervalFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateTemplate = isSameYear ? "MMMd" : "yMMMd"
            return formatter.string(from: first, to: last).replacing(/\s*–\s*/, with: " to ")
        }
        let end = !isSameYear ? "yyyy年M月d日" : (calendar.isDate(first, equalTo: last, toGranularity: .month) ? "d日" : "M月d日")
        return AppDateFormat.string(first, isSameYear ? "M月d日" : "yyyy年M月d日") + " 至 " + AppDateFormat.string(last, end)
    }

    /// Display-only day total of approved personal expenses (positive cents).
    /// Unapproved or unreadable records are skipped; nil on overflow.
    /// Every currency's day total of approved personal expenses, in table
    /// order, leaving out currencies with none (3.0 day headers).
    static func dayExpenses(_ transactions: [LedgerTransaction], lines: [UUID: String] = [:]) -> [(currency: String, cents: Int64)] {
        Set(transactions.compactMap { CountedAmount.of($0, lines: lines)?.currency })
            .sorted { CurrencyTable.order($0) < CurrencyTable.order($1) }
            .compactMap { code in
                guard let cents = dayExpenseCents(transactions, currency: code, lines: lines), cents > 0 else { return nil }
                return (code, cents)
            }
    }

    /// 3.0: one currency per total (SGD by default); currencies never add up.
    static func dayExpenseCents(_ transactions: [LedgerTransaction],
                                currency: String = CurrencyTable.legacyCode,
                                lines: [UUID: String] = [:]) -> Int64? {
        var total: Int64 = 0
        for transaction in transactions where FinancialLedgerReader.isApproved(transaction) {
            guard let counted = CountedAmount.of(transaction, lines: lines), counted.currency == currency,
                  counted.cents < 0 else { continue }
            let actual = counted.cents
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

    /// Category (or 资金往来), merchant and payment under a record's title;
    /// the ledger row and the chat join them in their own way.
    static func detailParts(for record: LedgerTransaction, accountNames: [UUID: String],
                            showsCategory: Bool = true) -> [String] {
        var parts: [String] = []
        if showsCategory {
            parts.append(record.actualAmountCents == 0 || !(record.type == .personalExpense || record.type == .personalIncome)
                         ? String(localized: "资金往来") : record.category?.localizedName ?? String(localized: "未分类"))
        }
        if let merchant = record.merchantOrLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            parts.append(merchant)
        }
        if let values = try? record.readFinancials(), values.movements.count == 1,
           values.actualAmountCents != 0, values.movements[0].deltaCents == values.actualAmountCents {
            parts.append(accountNames[values.movements[0].accountID] ?? String(localized: "账户不可用"))
        } else if let payment = paymentText(for: record),
                  (try? record.readFinancials().movements.isEmpty) != false {
            parts.append(payment)
        }
        return parts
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
