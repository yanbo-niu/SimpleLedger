import Foundation
import SwiftData

enum OldRecordsClearingError: LocalizedError, Equatable {
    case cannotCalculate
    case balancesChanged
    case persistenceFailed

    var errorDescription: String? {
        switch self {
        case .cannotCalculate: String(localized: "当前账户余额无法核算，没有清空任何记录。请先不要删除 App，联系开发者处理。")
        case .balancesChanged: String(localized: "清空前后的余额核对没有通过，没有清空任何记录。")
        case .persistenceFailed: String(localized: "清空没有完成，记录都还在。请重试。")
        }
    }
}

/// 3.0 starts from blank records (PROPOSAL 3.10, 用户 2026-11-21 选择):
/// after a 2.x store is upgraded, the user is asked once, in the app, to
/// clear every old formal transaction. Each account's current balance becomes
/// its opening amount, so no balance changes. Originals (RawEntry) and
/// unconfirmed candidates stay. Nothing is cleared until the user confirms.
enum OldRecordsClearing {
    /// Written next to the store when a 2.x store has just been upgraded;
    /// removed once the clearing is done. Its presence alone asks the user.
    static let markerName = "clear-old-records-pending"

    static func markerURL(for store: URL) -> URL {
        store.deletingLastPathComponent()
            .appendingPathComponent(StoreSnapshot.folderName, isDirectory: true)
            .appendingPathComponent(markerName)
    }

    static func markPending(for store: URL) throws {
        let url = markerURL(for: store)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("3.0".utf8).write(to: url, options: .atomic)
    }

    static func isPending(_ container: ModelContainer) -> Bool {
        guard let store = storeURL(container) else { return false }
        return FileManager.default.fileExists(atPath: markerURL(for: store).path)
    }

    /// Deletes every formal transaction in one save after moving each line's
    /// current balance into its opening amount, and checks before saving that
    /// every balance is unchanged. Any failure leaves the store untouched.
    @discardableResult
    static func clear(in container: ModelContainer,
                      persist: (ModelContext) throws -> Void = { try $0.save() }) throws -> Int {
        guard let before = try? FinancialLedgerReader.load(in: container) else {
            throw OldRecordsClearingError.cannotCalculate
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            var accountQuery = FetchDescriptor<SGDAccount>()
            accountQuery.includePendingChanges = false
            let rows = try context.fetch(accountQuery)
            for row in rows {
                row.initialBalanceCents = before.balances[row.id] ?? row.initialBalanceCents
            }
            let after = try FinancialEngine.calculate(
                accounts: rows.map { FinancialAccount(id: $0.id, initialBalanceCents: $0.initialBalanceCents) },
                transactions: [])
            guard rows.allSatisfy({ after.balances[$0.id] == before.balances[$0.id] }) else {
                throw OldRecordsClearingError.balancesChanged
            }
            let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
            for transaction in transactions { context.delete(transaction) }
            try persist(context)
            if let store = storeURL(container) {
                try? FileManager.default.removeItem(at: markerURL(for: store))
            }
            return transactions.count
        } catch {
            context.rollback()
            if let known = error as? OldRecordsClearingError { throw known }
            throw OldRecordsClearingError.persistenceFailed
        }
    }

    private static func storeURL(_ container: ModelContainer) -> URL? {
        container.configurations.first { !$0.isStoredInMemoryOnly }?.url
    }
}
