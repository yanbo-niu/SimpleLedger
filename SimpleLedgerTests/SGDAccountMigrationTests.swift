import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct SGDAccountMigrationTests {
    private func container(at url: URL, includesAccounts: Bool) throws -> ModelContainer {
        // Stage 13 leaves all three existing entity definitions unchanged. The
        // old entity list therefore creates a real Stage 12 schema, not merely
        // an empty current-schema store. Only the new account entity is added.
        let schema = includesAccounts
            ? Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
            : Schema([Item.self, LedgerTransaction.self, RawEntry.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    @Test func stage12StoreAddsAccountsWithoutChangingAnyExistingRecordAndReopens() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage12-account-upgrade.store")
        let fixture = LegacyRecords()
        let bankID = UUID(), cashID = UUID()
        let initialBalance: Int64 = 9_007_199_254_740_993

        try autoreleasepool {
            let store = try container(at: url, includesAccounts: false)
            let context = ModelContext(store)
            context.autosaveEnabled = false
            fixture.insert(into: context)
            try context.save()
            try fixture.verify(in: context)
        }

        try autoreleasepool {
            let upgraded = try container(at: url, includesAccounts: true)
            let context = ModelContext(upgraded)
            context.autosaveEnabled = false
            try fixture.verify(in: context)
            // Legacy UUID references must not synthesize financial accounts or
            // force account assignment for previously accountless transactions.
            #expect(try context.fetchCount(FetchDescriptor<SGDAccount>()) == 0)
            context.insert(SGDAccount(
                id: bankID, name: "银行卡一", type: .bank,
                aliases: ["工资卡", "Bank 1"], initialBalanceCents: initialBalance
            ))
            context.insert(SGDAccount(
                id: cashID, name: "现金", type: .cash, initialBalanceCents: -125
            ))
            try context.save()
            try fixture.verify(in: ModelContext(upgraded))
        }

        // Reopen twice to check persisted values, not objects retained by the
        // writing context or one successful migration in memory.
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url, includesAccounts: true)
                let context = ModelContext(reopened)
                context.autosaveEnabled = false
                try fixture.verify(in: context)
                let accounts = try context.fetch(FetchDescriptor<SGDAccount>())
                #expect(accounts.count == 2)
                #expect(Set(accounts.map(\.id)) == Set([bankID, cashID]))
                let bank = try #require(accounts.first { $0.id == bankID })
                #expect(bank.name == "银行卡一")
                #expect(bank.type == .bank)
                #expect(bank.aliases == ["工资卡", "Bank 1"])
                #expect(bank.initialBalanceCents == initialBalance)
                let cash = try #require(accounts.first { $0.id == cashID })
                #expect(cash.name == "现金")
                #expect(cash.type == .cash)
                #expect(cash.aliases.isEmpty)
                #expect(cash.initialBalanceCents == -125)
            }
        }
    }

    /// Covers every Stage 12 persisted ledger/raw field, all legacy transaction
    /// types and raw processing states, optional account IDs, missing references,
    /// and both absent and retained provenance snapshots.
    @MainActor
    private struct LegacyRecords {
        let transactionIDs = (0..<5).map { _ in UUID() }
        let rawIDs = (0..<5).map { _ in UUID() }
        let missingTransactionID = UUID()
        let missingRawID = UUID()
        let source = UUID(), destination = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let modified = Date(timeIntervalSince1970: 1_793_562_140.625)
        let amount: Int64 = 9_007_199_254_740_993
        let types: [TransactionType] = [.personalExpense, .personalIncome, .nonPersonalPayment,
                                       .internalTransfer, .balanceAdjustment]
        let categories: [TransactionCategory?] = [.meal, .familyTransfer, .otherExpense, nil, nil]
        let aiStates: [AIProcessingStatus] = [.notRequested, .pending, .processing, .succeeded, .failed]
        let reviews: [ReviewStatus] = [.notRequired, .needsReview, .approved, .rejected, .notRequired]
        let settlements: [SettlementStatus?] = [nil, .unsettled, .partiallySettled, .settled, nil]
        let rawStates: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]

        func linkedIDs(at index: Int) -> [UUID] {
            index == 3 ? [transactionIDs[2], transactionIDs[3], missingTransactionID] : []
        }

        func sourceSnapshot(at index: Int) -> RawEntrySourceSnapshot? {
            switch index {
            case 2, 3:
                RawEntrySourceSnapshot(id: rawIDs[3], originalText: "  原文 3\n保留 🥤  ", createdAt: created)
            case 4:
                RawEntrySourceSnapshot(id: missingRawID, originalText: "已删除原文的安全快照", createdAt: created)
            default:
                nil
            }
        }

        func insert(into context: ModelContext) {
            context.insert(Item(timestamp: created))
            for index in transactionIDs.indices {
                let transaction = LedgerTransaction(
                    id: transactionIDs[index], transactionDate: created, type: types[index],
                    category: categories[index], transactionDescription: "旧交易 \(index)",
                    merchantOrLocation: index == 0 ? nil : "商家 \(index)",
                    amountCents: index == 4 ? -amount : amount,
                    sourceAccountID: index == 0 ? nil : source,
                    destinationAccountID: index < 2 ? nil : destination,
                    notes: index == 0 ? nil : "旧备注 \(index)",
                    originalInput: "  原始表单 \(index)\n保留  ",
                    aiProcessingStatus: aiStates[index], reviewStatus: reviews[index],
                    settlementStatus: settlements[index], createdAt: created, modifiedAt: modified
                )
                if let snapshot = sourceSnapshot(at: index) {
                    transaction.preserveRawEntrySource(snapshot)
                }
                context.insert(transaction)
                context.insert(RawEntry(
                    id: rawIDs[index], originalText: "  原文 \(index)\n保留 🥤  ", createdAt: created,
                    status: rawStates[index], linkedTransactionIDs: linkedIDs(at: index),
                    errorMessage: index == 4 ? "可恢复错误" : nil, updatedAt: modified
                ))
            }
        }

        func verify(in context: ModelContext) throws {
            let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
            let originals = try context.fetch(FetchDescriptor<RawEntry>())
            #expect(transactions.count == transactionIDs.count)
            #expect(originals.count == rawIDs.count)
            #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
            for index in transactionIDs.indices {
                let transaction = try #require(transactions.first { $0.id == transactionIDs[index] })
                #expect(transaction.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(transaction.type == types[index])
                #expect(transaction.category == categories[index])
                #expect(transaction.transactionDescription == "旧交易 \(index)")
                #expect(transaction.merchantOrLocation == (index == 0 ? nil : "商家 \(index)"))
                #expect(transaction.amountCents == (index == 4 ? -amount : amount))
                #expect(transaction.sourceAccountID == (index == 0 ? nil : source))
                #expect(transaction.destinationAccountID == (index < 2 ? nil : destination))
                #expect(transaction.notes == (index == 0 ? nil : "旧备注 \(index)"))
                #expect(transaction.originalInput == "  原始表单 \(index)\n保留  ")
                #expect(transaction.aiProcessingStatus == aiStates[index])
                #expect(transaction.reviewStatus == reviews[index])
                #expect(transaction.settlementStatus == settlements[index])
                #expect(transaction.createdAt == created)
                #expect(transaction.modifiedAt == modified)
                let snapshot = sourceSnapshot(at: index)
                #expect(transaction.sourceRawEntryID == snapshot?.id)
                #expect(transaction.sourceRawEntryText == snapshot?.originalText)
                #expect(transaction.sourceRawEntryCreatedAt == snapshot?.createdAt)

                let raw = try #require(originals.first { $0.id == rawIDs[index] })
                #expect(raw.originalText == "  原文 \(index)\n保留 🥤  ")
                #expect(raw.createdAt == created)
                #expect(raw.status == rawStates[index])
                #expect(raw.linkedTransactionIDs == linkedIDs(at: index))
                #expect(raw.errorMessage == (index == 4 ? "可恢复错误" : nil))
                #expect(raw.updatedAt == modified)
            }
        }
    }
}
