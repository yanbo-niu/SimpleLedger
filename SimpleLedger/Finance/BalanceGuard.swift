import Foundation
import SwiftData

/// 3.0: a currency line's balance may not become negative (reaching exactly 0
/// is fine). Judged on the current balance only, never by replaying history
/// (PROPOSAL 3.8). A line that is already negative (allowed before 3.0) only
/// blocks changes that make it more negative (用户确认). Deleted lines are
/// not checked.
struct BalanceGuardError: LocalizedError, Equatable {
    let action: String
    let accountName: String
    let currency: String
    let cents: Int64

    var errorDescription: String? {
        String(localized: "\(action)会让“\(accountName)”的 \(currency) 余额变成 \(Money.display(cents, currency: currency))。余额不能为负，请先记一笔兑换或转账。")
    }
}

enum BalanceGuard {
    /// Compares the committed ledger with the result of removing `removing`,
    /// adding `adding` and changing opening amounts (`openings`, which may
    /// introduce new lines with `newLines` describing them). When either side
    /// cannot be calculated this check stays silent: the existing ledger
    /// validation reports that case. Reads committed data in its own context,
    /// so the caller's unsaved edits never leak into the "before" side.
    static func check(_ container: ModelContainer, action: String,
                      removing: Set<UUID> = [], adding: [FinancialRecord] = [],
                      openings: [UUID: Int64] = [:],
                      newLines: [UUID: (name: String, currency: String)] = [:]) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var accountQuery = FetchDescriptor<SGDAccount>()
        accountQuery.includePendingChanges = false
        let rows = try context.fetch(accountQuery)
        let stored = try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
        guard let before = try? FinancialEngine.calculate(
            accounts: rows.map { FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents) },
            transactions: stored.map { try FinancialLedgerReader.record($0) }) else { return }

        var afterAccounts = rows.map {
            FinancialAccount(id: $0.id, initialBalanceCents: openings[$0.id] ?? $0.initialBalanceCents)
        }
        for id in openings.keys where !rows.contains(where: { $0.id == id }) {
            afterAccounts.append(FinancialAccount(id: id, initialBalanceCents: openings[id]!))
        }
        let addedIDs = Set(adding.map(\.id))
        let kept = try stored.filter { !removing.contains($0.id) && !addedIDs.contains($0.id) }
            .map { try FinancialLedgerReader.record($0) }
        guard let after = try? FinancialEngine.calculate(accounts: afterAccounts, transactions: kept + adding) else { return }

        var lines = Dictionary(uniqueKeysWithValues: rows.filter { !$0.isDeleted }
            .map { ($0.id, (name: $0.name, currency: $0.currencyCode)) })
        lines.merge(newLines) { old, _ in old }
        for id in lines.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let new = after.balances[id] ?? 0
            let old = before.balances[id] ?? 0
            if new < 0 && new < old, let line = lines[id] {
                throw BalanceGuardError(action: action, accountName: line.name, currency: line.currency, cents: new)
            }
        }
    }
}
