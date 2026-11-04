import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryTests {
    private func container(at url: URL? = nil, includesRawEntry: Bool = true) throws -> ModelContainer {
        let schema = includesRawEntry
            ? Schema([Item.self, LedgerTransaction.self, RawEntry.self])
            : Schema([Item.self, Stage11StoredModels.LedgerTransaction.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func withDiskStore(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("raw-entries.store"))
    }

    @Test func newRawEntryPreservesTextAndPreciseCreationTimeWithoutCreatingTransactions() throws {
        let store = try container()
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let text = "  今天中午吃蛋包饭花了5块8\n另买饮料 🥤  "
        let entry = RawEntry(originalText: text, createdAt: created)
        let id = entry.id
        context.insert(entry)
        try context.save()

        let reader = ModelContext(store)
        let saved = try #require(try reader.fetch(FetchDescriptor<RawEntry>()).first)
        #expect(saved.id == id)
        #expect(saved.originalText == text)
        #expect(saved.createdAt == created)
        #expect(saved.createdAt != LedgerTransaction.transactionCalendar.startOfDay(for: created))
        #expect(saved.updatedAt == created)
        #expect(saved.status == .notTranscribed)
        #expect(saved.linkedTransactionIDs.isEmpty)
        #expect(saved.errorMessage == nil)
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func everyStatusAndAllMetadataSurviveDiskReopening() throws {
        let statuses: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]
        #expect(Set(RawEntryStatus.allCases) == Set(statuses))
        let ids = statuses.map { _ in UUID() }
        let linkedIDs = [UUID(), UUID()]
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let updated = created.addingTimeInterval(4 * 24 * 60 * 60 + 0.5)
        try withDiskStore { url in
            try autoreleasepool {
                let store = try container(at: url)
                let context = ModelContext(store)
                context.autosaveEnabled = false
                for index in statuses.indices {
                    context.insert(RawEntry(
                        id: ids[index], originalText: "  原文 \(index)\n保留空白  ", createdAt: created,
                        status: statuses[index], linkedTransactionIDs: linkedIDs,
                        errorMessage: statuses[index] == .failed ? "连接中断，可由用户重试。" : nil,
                        updatedAt: updated
                    ))
                }
                try context.save()
            }
            try autoreleasepool {
                let reopened = try container(at: url)
                let reader = ModelContext(reopened)
                let saved = try reader.fetch(FetchDescriptor<RawEntry>())
                #expect(saved.count == statuses.count)
                for index in statuses.indices {
                    let entry = try #require(saved.first { $0.id == ids[index] })
                    #expect(entry.originalText == "  原文 \(index)\n保留空白  ")
                    #expect(entry.createdAt == created)
                    #expect(entry.updatedAt == updated)
                    #expect(entry.status == statuses[index])
                    #expect(entry.linkedTransactionIDs == linkedIDs)
                    #expect(entry.errorMessage == (statuses[index] == .failed ? "连接中断，可由用户重试。" : nil))
                }
                #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            }
        }
    }

    @Test func metadataUpdatesKeepOriginalIdentityTextAndCreationTime() throws {
        let id = UUID()
        let transactionIDs = [UUID(), UUID()]
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let updated = created.addingTimeInterval(345_600.5)
        try withDiskStore { url in
            try autoreleasepool {
                let store = try container(at: url)
                let context = ModelContext(store)
                context.autosaveEnabled = false
                context.insert(RawEntry(id: id, originalText: "今天午饭5.8", createdAt: created))
                try context.save()
            }
            try autoreleasepool {
                let store = try container(at: url)
                let context = ModelContext(store)
                context.autosaveEnabled = false
                let entry = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first)
                entry.status = .failed
                entry.errorMessage = "请求未完成"
                entry.updatedAt = updated
                try context.save()
                entry.status = .succeeded
                entry.errorMessage = nil
                entry.linkedTransactionIDs = transactionIDs
                entry.updatedAt = updated.addingTimeInterval(1)
                try context.save()
            }
            try autoreleasepool {
                let store = try container(at: url)
                let context = ModelContext(store)
                let entry = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first)
                #expect(entry.id == id)
                #expect(entry.originalText == "今天午饭5.8")
                #expect(entry.createdAt == created)
                #expect(entry.updatedAt == updated.addingTimeInterval(1))
                #expect(entry.status == .succeeded)
                #expect(entry.errorMessage == nil)
                #expect(entry.linkedTransactionIDs == transactionIDs)
                #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
            }
        }
    }

    @Test func rawEntryIDIsUniqueInPersistence() throws {
        let store = try container()
        let id = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        for _ in 0..<2 {
            let context = ModelContext(store)
            context.autosaveEnabled = false
            context.insert(RawEntry(id: id, originalText: "午饭5.8", createdAt: created))
            try context.save()
        }
        let entries = try ModelContext(store).fetch(FetchDescriptor<RawEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.id == id)
    }

    @Test func addingRawEntryToExistingStorePreservesTransactionAndItem() throws {
        let transactionID = UUID()
        let rawEntryID = UUID()
        let source = UUID()
        let destination = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let modified = created.addingTimeInterval(60.5)
        let amount: Int64 = 9_007_199_254_740_993
        let original = "  旧交易原文\n保留  "
        try withDiskStore { url in
            // Reproduce the Stage 07 schema before adding the independent model.
            try autoreleasepool {
                let oldStore = try container(at: url, includesRawEntry: false)
                let context = ModelContext(oldStore)
                context.autosaveEnabled = false
                context.insert(Item(timestamp: created))
                // Stage 07 and Stage 11 have the same transaction fields;
                // reuse the frozen pre-Stage-12 model rather than today's one.
                context.insert(Stage11StoredModels.LedgerTransaction(
                    id: transactionID, transactionDate: created, type: .nonPersonalPayment,
                    category: .meal, transactionDescription: "旧代付", merchantOrLocation: "食阁",
                    amountCents: amount, sourceAccountID: source, destinationAccountID: destination,
                    notes: "等待结清", originalInput: original, aiProcessingStatus: .succeeded,
                    reviewStatus: .approved, settlementStatus: .partiallySettled,
                    createdAt: created, modifiedAt: modified
                ))
                try context.save()
            }
            try autoreleasepool {
                let upgraded = try container(at: url)
                let context = ModelContext(upgraded)
                context.autosaveEnabled = false
                let transaction = try #require(try context.fetch(FetchDescriptor<LedgerTransaction>()).first)
                #expect(transaction.id == transactionID)
                #expect(transaction.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(transaction.type == .nonPersonalPayment)
                #expect(transaction.category == .meal)
                #expect(transaction.transactionDescription == "旧代付")
                #expect(transaction.merchantOrLocation == "食阁")
                #expect(transaction.amountCents == amount)
                #expect(transaction.sourceAccountID == source)
                #expect(transaction.destinationAccountID == destination)
                #expect(transaction.notes == "等待结清")
                #expect(transaction.originalInput == original)
                #expect(transaction.aiProcessingStatus == .succeeded)
                #expect(transaction.reviewStatus == .approved)
                #expect(transaction.settlementStatus == .partiallySettled)
                #expect(transaction.createdAt == created)
                #expect(transaction.modifiedAt == modified)
                #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
                #expect(try context.fetchCount(FetchDescriptor<RawEntry>()) == 0)
                context.insert(RawEntry(id: rawEntryID, originalText: "新原文", createdAt: modified))
                transaction.notes = "升级后仍可编辑"
                try context.save()
            }
            try autoreleasepool {
                let reopened = try container(at: url)
                let reader = ModelContext(reopened)
                let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
                #expect(transactions.count == 1)
                let transaction = try #require(transactions.first)
                #expect(transaction.id == transactionID)
                #expect(transaction.amountCents == amount)
                #expect(transaction.originalInput == original)
                #expect(transaction.notes == "升级后仍可编辑")
                #expect(try reader.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
                let entries = try reader.fetch(FetchDescriptor<RawEntry>())
                #expect(entries.count == 1)
                #expect(entries.first?.id == rawEntryID)
                #expect(entries.first?.createdAt == modified)
                #expect(entries.first?.status == .notTranscribed)
            }
        }
    }
}
