import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryRelationshipMigrationTests {
    private func container(at url: URL, legacy: Bool = false) throws -> ModelContainer {
        let schema = legacy
            ? Schema([Item.self, Stage11StoredModels.LedgerTransaction.self, Stage11StoredModels.RawEntry.self])
            : Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    @Test func stage11StoreUpgradesWithoutLosingFieldsAndRelationshipsSurviveReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage11-upgrade.store")
        let transactionIDs = (0..<5).map { _ in UUID() }
        let rawIDs = (0..<5).map { _ in UUID() }
        let missingTransactionID = UUID()
        let source = UUID(), destination = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let modified = created.addingTimeInterval(17.5)
        let amount: Int64 = 9_007_199_254_740_993
        let types: [TransactionType] = [.personalExpense, .personalIncome, .nonPersonalPayment,
                                        .internalTransfer, .balanceAdjustment]
        let categories: [TransactionCategory?] = [.meal, .familyTransfer, .otherExpense, nil, nil]
        let aiStates: [AIProcessingStatus] = [.notRequested, .pending, .processing, .succeeded, .failed]
        let reviews: [ReviewStatus] = [.notRequired, .needsReview, .approved, .rejected, .notRequired]
        let settlements: [SettlementStatus?] = [nil, .unsettled, .partiallySettled, .settled, nil]
        let rawStates: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]
        let linkedIDs = [transactionIDs[0], transactionIDs[1]]

        // These frozen models have no Stage 12 source attributes. Using the current
        // LedgerTransaction here would only test reopening, not schema upgrading.
        try autoreleasepool {
            let store = try container(at: url, legacy: true)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            writer.insert(Item(timestamp: created))
            for index in transactionIDs.indices {
                writer.insert(Stage11StoredModels.LedgerTransaction(
                    id: transactionIDs[index], transactionDate: created, type: types[index],
                    category: categories[index], transactionDescription: "旧交易 \(index)",
                    merchantOrLocation: index == 0 ? nil : "商家 \(index)",
                    amountCents: index == 4 ? -amount : amount,
                    sourceAccountID: index == 0 ? nil : source,
                    destinationAccountID: index == 1 ? nil : destination,
                    notes: index == 0 ? nil : "旧备注 \(index)",
                    originalInput: "  旧表单快照 \(index)\n保留  ",
                    aiProcessingStatus: aiStates[index], reviewStatus: reviews[index],
                    settlementStatus: settlements[index], createdAt: created, modifiedAt: modified
                ))
                writer.insert(Stage11StoredModels.RawEntry(
                    id: rawIDs[index], originalText: "  原文 \(index)\n保留 🥤  ", createdAt: created,
                    status: rawStates[index],
                    linkedTransactionIDs: index == 3 ? linkedIDs : (index == 2 ? [missingTransactionID] : []),
                    errorMessage: index == 4 ? "可恢复错误" : nil, updatedAt: modified
                ))
            }
            try writer.save()
        }

        try autoreleasepool {
            let upgraded = try container(at: url)
            let reader = ModelContext(upgraded)
            reader.autosaveEnabled = false
            let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
            let originals = try reader.fetch(FetchDescriptor<RawEntry>())
            #expect(transactions.count == transactionIDs.count)
            #expect(originals.count == rawIDs.count)
            #expect(try reader.fetchCount(FetchDescriptor<SGDAccount>()) == 0)
            #expect(try reader.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
            for index in transactionIDs.indices {
                let transaction = try #require(transactions.first { $0.id == transactionIDs[index] })
                #expect(transaction.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(transaction.type == types[index])
                #expect(transaction.category == categories[index])
                #expect(transaction.transactionDescription == "旧交易 \(index)")
                #expect(transaction.merchantOrLocation == (index == 0 ? nil : "商家 \(index)"))
                #expect(transaction.amountCents == (index == 4 ? -amount : amount))
                #expect(transaction.sourceAccountID == (index == 0 ? nil : source))
                #expect(transaction.destinationAccountID == (index == 1 ? nil : destination))
                #expect(transaction.notes == (index == 0 ? nil : "旧备注 \(index)"))
                #expect(transaction.originalInput == "  旧表单快照 \(index)\n保留  ")
                #expect(transaction.aiProcessingStatus == aiStates[index])
                #expect(transaction.reviewStatus == reviews[index])
                #expect(transaction.settlementStatus == settlements[index])
                #expect(transaction.createdAt == created)
                #expect(transaction.modifiedAt == modified)
                #expect(transaction.sourceRawEntryID == nil)
                #expect(transaction.sourceRawEntryText == nil)
                #expect(transaction.sourceRawEntryCreatedAt == nil)

                let raw = try #require(originals.first { $0.id == rawIDs[index] })
                #expect(raw.originalText == "  原文 \(index)\n保留 🥤  ")
                #expect(raw.createdAt == created)
                #expect(raw.status == rawStates[index])
                #expect(raw.linkedTransactionIDs == (index == 3 ? linkedIDs : (index == 2 ? [missingTransactionID] : [])))
                #expect(raw.errorMessage == (index == 4 ? "可恢复错误" : nil))
                #expect(raw.updatedAt == modified)
            }
            _ = try RawEntryRelationships().link(rawEntryID: rawIDs[3], transactionIDs: linkedIDs, in: upgraded)
        }

        try autoreleasepool {
            let reopened = try container(at: url)
            let reader = ModelContext(reopened)
            reader.autosaveEnabled = false
            let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
            #expect(transactions.count == transactionIDs.count)
            for id in linkedIDs {
                let transaction = try #require(transactions.first { $0.id == id })
                #expect(transaction.sourceRawEntryID == rawIDs[3])
                #expect(transaction.sourceRawEntryText == "  原文 3\n保留 🥤  ")
                #expect(transaction.sourceRawEntryCreatedAt == created)
                #expect(transaction.amountCents == amount)
                #expect(transaction.createdAt == created)
            }
            let originals = try reader.fetch(FetchDescriptor<RawEntry>())
            let raw = try #require(originals.first { $0.id == rawIDs[3] })
            #expect(raw.createdAt == created)
            #expect(raw.status == .succeeded)
            #expect(raw.linkedTransactionIDs == linkedIDs)
            #expect(originals.count == rawIDs.count)
            // A new service instance after reopening must not duplicate either side.
            _ = try RawEntryRelationships().link(rawEntryID: rawIDs[3], transactionIDs: linkedIDs, in: reopened)
            #expect(try ModelContext(reopened).fetchCount(FetchDescriptor<LedgerTransaction>()) == transactionIDs.count)
        }
    }
}

/// Frozen Stage 11 persisted fields from commit 44182f2. Keep the entity names and
/// stored property names unchanged so this creates a real pre-Stage-12 store.
private enum Stage11StoredModels {
    @Model
    final class LedgerTransaction {
        @Attribute(.unique) private(set) var id: UUID
        private var storedTransactionDate: Date
        var type: TransactionType
        var category: TransactionCategory?
        var transactionDescription: String
        var merchantOrLocation: String?
        var amountCents: Int64
        var sourceAccountID: UUID?
        var destinationAccountID: UUID?
        var notes: String?
        private(set) var originalInput: String
        var aiProcessingStatus: AIProcessingStatus
        var reviewStatus: ReviewStatus
        var settlementStatus: SettlementStatus?
        private(set) var createdAt: Date
        var modifiedAt: Date

        init(
            id: UUID, transactionDate: Date, type: TransactionType,
            category: TransactionCategory?, transactionDescription: String,
            merchantOrLocation: String?, amountCents: Int64,
            sourceAccountID: UUID?, destinationAccountID: UUID?, notes: String?,
            originalInput: String, aiProcessingStatus: AIProcessingStatus,
            reviewStatus: ReviewStatus, settlementStatus: SettlementStatus?,
            createdAt: Date, modifiedAt: Date
        ) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
            self.id = id
            self.storedTransactionDate = calendar.startOfDay(for: transactionDate)
            self.type = type
            self.category = category
            self.transactionDescription = transactionDescription
            self.merchantOrLocation = merchantOrLocation
            self.amountCents = amountCents
            self.sourceAccountID = sourceAccountID
            self.destinationAccountID = destinationAccountID
            self.notes = notes
            self.originalInput = originalInput
            self.aiProcessingStatus = aiProcessingStatus
            self.reviewStatus = reviewStatus
            self.settlementStatus = settlementStatus
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class RawEntry {
        @Attribute(.unique) private(set) var id: UUID
        private(set) var originalText: String
        private(set) var createdAt: Date
        var status: RawEntryStatus
        var linkedTransactionIDs: [UUID]
        var errorMessage: String?
        var updatedAt: Date

        init(id: UUID, originalText: String, createdAt: Date, status: RawEntryStatus,
             linkedTransactionIDs: [UUID], errorMessage: String?, updatedAt: Date) {
            self.id = id
            self.originalText = originalText
            self.createdAt = createdAt
            self.status = status
            self.linkedTransactionIDs = linkedTransactionIDs
            self.errorMessage = errorMessage
            self.updatedAt = updatedAt
        }
    }
}
