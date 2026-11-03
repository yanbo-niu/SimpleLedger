#if DEBUG
import Foundation
import SwiftData

/// Fixtures and injected failures are restricted to an explicitly requested
/// in-memory UI test run; the normal on-disk store is never seeded or cleared.
enum Stage11UITestSupport {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-stage11-history-test")
    }

    static func seed(in container: ModelContainer) throws {
        guard isEnabled,
              container.configurations.allSatisfy(\.isStoredInMemoryOnly) else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let first = LedgerTransaction(
            transactionDate: .now, type: .personalExpense, category: .meal,
            transactionDescription: "Stage11 正式支出", amountCents: 580,
            originalInput: "Stage11 已转录 A", aiProcessingStatus: .succeeded
        )
        let second = LedgerTransaction(
            transactionDate: .now, type: .personalIncome, category: .partTimeIncome,
            transactionDescription: "Stage11 正式收入", amountCents: 1250,
            originalInput: "Stage11 已转录 A", aiProcessingStatus: .succeeded
        )
        context.insert(first)
        context.insert(second)
        for (index, suffix) in ["A", "B", "C"].enumerated() {
            let created = Date.now.addingTimeInterval(-TimeInterval(index))
            context.insert(RawEntry(originalText: "Stage11 未转录 \(suffix)", createdAt: created))
            context.insert(RawEntry(
                originalText: "Stage11 已转录 \(suffix)", createdAt: created, status: .succeeded,
                linkedTransactionIDs: suffix == "A" ? [first.id, second.id] : []
            ))
        }
        try context.save()
    }

    static func persistDeletion(_ context: ModelContext) throws {
        struct InjectedFailure: Error {}
        if isEnabled,
           context.container.configurations.allSatisfy(\.isStoredInMemoryOnly),
           ProcessInfo.processInfo.arguments.contains("-stage11-delete-failure-test") {
            throw InjectedFailure()
        }
        try context.save()
    }
}
#endif
