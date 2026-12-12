import Foundation
import Observation
import SwiftData

/// 3.1「按原文记账」一条原文记多笔 (design 05a–05d): one entry of the page.
struct NoteEntry: Identifiable {
    let id = UUID()
    var draft: ManualTransactionDraft
    var isExchange = false
    var exchange: ExchangeDraft
    /// 3.1 (用户确认): category and payment method start unchosen and must be
    /// picked (未指定 is still a choice). The home "+" form is unchanged.
    var choice = NoteEntryChoice()

    /// A new entry: expense, location currency, the note's day, nothing chosen.
    init(noteCreatedAt: Date) {
        var draft = ManualTransactionDraft()
        draft.date = LedgerTransaction.transactionCalendar.startOfDay(for: noteCreatedAt)
        var exchange = ExchangeDraft()
        exchange.date = draft.date
        self.draft = draft
        self.exchange = exchange
    }

    /// Fields still empty, in the order the page names them.
    var missing: [NoteEntryField] {
        if isExchange {
            var fields: [NoteEntryField] = []
            if !exchange.hasAnyAmount { fields.append(.amount) }
            if exchange.from.groupID == nil || exchange.to.groupID == nil { fields.append(.payment) }
            return fields
        }
        var fields: [NoteEntryField] = []
        let amount = draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if amount.isEmpty || (try? Money.parse(amount, currency: draft.currency)) == nil { fields.append(.amount) }
        if !choice.category || !draft.categories.contains(draft.category) { fields.append(.category) }
        if draft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fields.append(.description) }
        if !choice.payment { fields.append(.payment) }
        return fields
    }

    /// The collapsed row: "支出 SGD 6.50 · 正餐 · DBS" (05b); a missing part
    /// reads "未选分类" and the like.
    func summary(accountNames: [UUID: String], groups: [AccountGroupSnapshot]) -> String {
        if isExchange {
            let name = { (id: UUID?) in id.flatMap { id in groups.first { $0.id == id }?.name } }
            var parts = [String(localized: "兑换／转账")]
            if let from = name(exchange.from.groupID), let to = name(exchange.to.groupID) {
                parts.append("\(from) → \(to)")
            } else {
                parts.append(String(localized: "未选账户"))
            }
            return parts.joined(separator: " · ")
        }
        let typeName = draft.type == .personalIncome ? String(localized: "收入") : String(localized: "支出")
        let amount = (try? Money.parse(draft.amountText, currency: draft.currency))
            .map { Money.display($0, currency: draft.currency) } ?? String(localized: "未填金额")
        var parts = ["\(typeName) \(amount)"]
        parts.append(missing.contains(.category) ? String(localized: "未选分类") : draft.category.localizedName)
        if !choice.payment {
            parts.append(String(localized: "未选支付方式"))
        } else {
            switch draft.accountSelection {
            case let .account(id), let .cardCharge(id):
                if let name = accountNames[id] { parts.append(name) }
            case let .newCurrencyLine(groupID):
                if let name = groups.first(where: { $0.id == groupID })?.name { parts.append(name) }
            case .unspecified: parts.append(String(localized: "未指定"))
            default: break
            }
        }
        return parts.joined(separator: " · ")
    }
}

struct NoteEntryChoice: Equatable {
    var category = false
    var payment = false
}

enum NoteEntryField: CaseIterable {
    case amount, category, description, payment

    var name: String {
        switch self {
        case .amount: String(localized: "note.field.amount", defaultValue: "金额")
        case .category: String(localized: "note.field.category", defaultValue: "分类")
        case .description: String(localized: "note.field.description", defaultValue: "内容")
        case .payment: String(localized: "note.field.payment", defaultValue: "支付方式")
        }
    }

    /// "还差：分类、支付方式" (05c).
    static func stillNeeded(_ fields: [NoteEntryField]) -> String {
        let list = fields.map(\.name).joined(separator: String(localized: "note.listSeparator", defaultValue: "、"))
        return String(localized: "还差：\(list)")
    }
}

/// Saves every entry of the page in one write: each entry its own
/// transaction, the note moves to 已入账 with one receipt holding all of
/// them. Anything wrong → nothing is saved (用户 2026-12-12).
@MainActor
@Observable
final class NoteEntriesSaver {
    private(set) var isSaving = false
    private(set) var isCompleted = false
    private let persist: (ModelContext) throws -> Void

    init(persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.persist = persist
    }

    /// `entries` must already be complete (`missing` empty); the save still
    /// checks every amount, account and balance and throws the first problem.
    func save(_ entries: [NoteEntry], groups: [AccountGroupSnapshot], source: RawEntrySourceSnapshot,
              in container: ModelContainer) throws -> Bool {
        guard !isSaving, !isCompleted, !entries.isEmpty else { return false }
        isSaving = true
        defer { isSaving = false }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var added: [String: UUID] = [:]
            var newLines: [UUID: (name: String, currency: String)] = [:]
            var transactions: [LedgerTransaction] = []
            for entry in entries {
                if entry.isExchange {
                    transactions.append(try ExchangeSaver.makeTransfer(
                        entry.exchange, id: nil, newID: UUID(), in: context, added: &added, newLines: &newLines))
                    continue
                }
                var draft = entry.draft
                draft.chargeCurrency = draft.chargeCard(in: groups)?.currency
                if case let .newCurrencyLine(groupID) = draft.accountSelection {
                    let key = "\(groupID.uuidString)|\(draft.currency)"
                    if let line = added[key] {
                        draft.accountSelection = .account(line)
                    } else {
                        let (prepared, lines) = try ManualLinePreparation.prepare(draft, in: context)
                        draft = prepared
                        for (id, line) in lines {
                            newLines[id] = line
                            added[key] = id
                        }
                    }
                }
                let transaction = try draft.makeTransaction(id: UUID(), originalInput: source.originalText)
                try draft.validateAccountSelection(in: context, pendingAccountIDs: Set(newLines.keys))
                try draft.validateLineCurrencies(in: context, pending: newLines.mapValues { $0.currency })
                context.insert(transaction)
                transactions.append(transaction)
            }
            try BalanceGuard.check(container, action: String(localized: "保存这几笔记录"),
                                   adding: transactions.map { try FinancialLedgerReader.record($0) },
                                   openings: newLines.mapValues { _ in 0 }, newLines: newLines)
            try RawEntryManualPosting.attach(transactions, source: source, in: context)
            try persist(context)
            isCompleted = true
            return true
        } catch {
            context.rollback()
            if error is ManualTransactionError || error is ExchangeError || error is FinancialError
                || error is BalanceGuardError || error is RawEntryManualPostingError { throw error }
            throw ManualTransactionError.persistenceFailed
        }
    }
}
