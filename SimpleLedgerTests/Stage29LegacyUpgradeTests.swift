import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Direct upgrades, not a chain of intermediate/current-model fixture saves.
/// Stage 07 (a44132b) and Stage 11 (44182f2) have identical stored transaction
/// fields; Stage11StoredModels freezes them, plus the Stage 08–11 RawEntry fields.
/// Item's persisted timestamp is unchanged from those historical commits.
@MainActor
struct Stage29LegacyUpgradeTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func currentContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    @Test(arguments: [7, 11])
    func earliestStoredSchemasUpgradeDirectlyToFinalSixEntitiesWithoutGuessingApproval(stage: Int) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage-\(stage)-direct-upgrade.store")
        let expenseID = UUID(), oldAIID = UUID(), missingAccountTransactionID = UUID()
        let missingAccountID = UUID(), rawID = UUID()
        let modified = created.addingTimeInterval(60.625)
        let original = "  旧记录原始文字，含中文、逗号和换行。\n必须保留  "
        let oldLargeAmount: Int64 = 9_007_199_254_740_993
        let ids = [expenseID, oldAIID, missingAccountTransactionID]
        let amounts: [Int64] = [580, oldLargeAmount, 850]
        let descriptions = ["旧手动午餐", "旧AI成功但没有批准凭据", "旧缺失账户消费"]

        try autoreleasepool {
            let schema = stage == 7
                ? Schema([Item.self, Stage11StoredModels.LedgerTransaction.self])
                : Schema([Item.self, Stage11StoredModels.LedgerTransaction.self, Stage11StoredModels.RawEntry.self])
            let legacy = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let context = ModelContext(legacy)
            context.autosaveEnabled = false
            context.insert(Item(timestamp: created))
            for index in ids.indices {
                context.insert(Stage11StoredModels.LedgerTransaction(
                    id: ids[index], transactionDate: created,
                    type: index == 1 ? .personalIncome : .personalExpense,
                    category: index == 1 ? .familyTransfer : .meal,
                    transactionDescription: descriptions[index], merchantOrLocation: "旧商家",
                    amountCents: amounts[index], sourceAccountID: index == 2 ? missingAccountID : nil,
                    destinationAccountID: nil, notes: "旧备注\n第二行", originalInput: original,
                    aiProcessingStatus: index == 1 ? .succeeded : .notRequested,
                    reviewStatus: index == 1 ? .approved : .notRequired,
                    settlementStatus: .partiallySettled, createdAt: created, modifiedAt: modified))
            }
            if stage == 11 {
                context.insert(Stage11StoredModels.RawEntry(id: rawID, originalText: original,
                    createdAt: created, status: .succeeded, linkedTransactionIDs: [oldAIID],
                    errorMessage: "保留旧处理备注", updatedAt: modified))
            }
            try context.save()
        }

        func verifyOriginalFields(in store: ModelContainer) throws {
            let context = ModelContext(store)
            context.autosaveEnabled = false
            let rows = try context.fetch(FetchDescriptor<LedgerTransaction>())
            #expect(Set(rows.map(\.id)) == Set(ids))
            for index in ids.indices {
                let row = try #require(rows.first { $0.id == ids[index] })
                #expect(row.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(row.type == (index == 1 ? .personalIncome : .personalExpense))
                #expect(row.category == (index == 1 ? .familyTransfer : .meal))
                #expect(row.transactionDescription == descriptions[index])
                #expect(row.merchantOrLocation == "旧商家" && row.notes == "旧备注\n第二行")
                #expect(row.amountCents == amounts[index] && row.originalInput == original)
                #expect(row.sourceAccountID == (index == 2 ? missingAccountID : nil))
                #expect(row.destinationAccountID == nil)
                #expect(row.aiProcessingStatus == (index == 1 ? .succeeded : .notRequested))
                #expect(row.reviewStatus == (index == 1 ? .approved : .notRequired))
                #expect(row.settlementStatus == .partiallySettled)
                #expect(row.createdAt == created && row.modifiedAt == modified)
                #expect(row.sourceRawEntryID == nil && row.sourceRawEntryText == nil && row.sourceRawEntryCreatedAt == nil)
            }
            #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
            #expect(try context.fetchCount(FetchDescriptor<SGDAccount>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
            #expect(try context.fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 0)
            let raw = try context.fetch(FetchDescriptor<RawEntry>())
            #expect(raw.count == (stage == 11 ? 1 : 0))
            if stage == 11 {
                let entry = try #require(raw.first)
                #expect(entry.id == rawID && entry.originalText == original && entry.createdAt == created)
                #expect(entry.status == .succeeded && entry.linkedTransactionIDs == [oldAIID])
                #expect(entry.errorMessage == "保留旧处理备注" && entry.updatedAt == modified)
                #expect(entry.transcriptionAttemptID == nil)
            }
        }

        try autoreleasepool {
            let upgraded = try currentContainer(at: url)
            try verifyOriginalFields(in: upgraded)
            let before = try ModelContext(upgraded).fetch(FetchDescriptor<LedgerTransaction>())
            #expect(before.allSatisfy { $0.financialVersion == nil && $0.actualAmountCents == nil })
            #expect(try LegacyFinancialMigration().migrate(in: upgraded) == 3)
            try verifyOriginalFields(in: upgraded)
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try currentContainer(at: url)
                var writes = 0
                let migration = LegacyFinancialMigration { context in writes += 1; try context.save() }
                #expect(try migration.migrate(in: reopened) == 0)
                #expect(writes == 0)
                try verifyOriginalFields(in: reopened)
                let rows = try ModelContext(reopened).fetch(FetchDescriptor<LedgerTransaction>())
                let expense = try #require(rows.first { $0.id == expenseID })
                #expect(FinancialLedgerReader.isApproved(expense))
                #expect(try expense.readFinancials() == TransactionFinancials(actualAmountCents: -580, movements: []))
                for id in [oldAIID, missingAccountTransactionID] {
                    let row = try #require(rows.first { $0.id == id })
                    #expect(row.actualAmountCents == nil && row.financialState == .needsReview)
                    #expect(!FinancialLedgerReader.isApproved(row))
                    #expect(row.financialReviewReason != nil)
                }
                let money = try FinancialLedgerReader.load(in: reopened)
                #expect(money.expenseCents == 580 && money.incomeCents == 0 && money.balances.isEmpty)
                #expect(money.excludedTransactionIDs == [oldAIID, missingAccountTransactionID])
                let export = try LedgerCSVExporter.generate(in: reopened, startDate: created, endDate: created)
                #expect(export.transactionIDs == [expenseID])
                #expect(export.excludedTransactionIDs == [oldAIID, missingAccountTransactionID])
                if stage == 11 {
                    // Local recovery preserves old success as history, not as
                    // permission to create a candidate group or post it again.
                    #expect(try WorkflowRecovery.recover(in: reopened).recoveredSourceIDs.isEmpty)
                    try verifyOriginalFields(in: reopened)
                    #expect(try PendingCandidateReader.load(sourceID: rawID, in: reopened) == nil)
                }
            }
        }
    }
}
