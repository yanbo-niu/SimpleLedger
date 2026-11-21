#if DEBUG
import Foundation
import SwiftData

/// UI tests of the 3.0 old-records clearing: seeds one account and one old
/// transaction into the isolated Stage14 UI-test store and marks clearing as
/// pending, once. Never touches the user's normal store.
enum Stage30ClearTestSupport {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-stage30-clear-test")
    }

    static func seed(in container: ModelContainer) throws {
        guard isEnabled,
              let url = container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url,
              url.path.contains("Stage14UITests") else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard try context.fetchCount(FetchDescriptor<SGDAccount>()) == 0 else { return }
        let account = SGDAccount(name: "Old bank", type: .bank, initialBalanceCents: 10_000)
        context.insert(account)
        let old = LedgerTransaction(transactionDate: .now, type: .personalExpense, category: .meal,
                                    transactionDescription: "Old lunch", amountCents: 580,
                                    sourceAccountID: account.id, originalInput: "Old lunch")
        try old.setFinancials(TransactionFinancials(actualAmountCents: -580,
            movements: [AccountMovement(accountID: account.id, deltaCents: -580)], paymentMethod: .sgdAccount),
            state: .approved)
        context.insert(old)
        try context.save()
        try OldRecordsClearing.markPending(for: url)
    }
}
#endif
