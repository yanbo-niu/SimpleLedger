import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryRecorderTests {
    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test func savesFullTextWithCurrentTimeAndClearsOnlyAfterPersistence() throws {
        let store = try container()
        let text = "  今天中午吃蛋包饭花了5块8\n饮料 🥤  "
        var recorder: RawEntryRecorder!
        recorder = RawEntryRecorder { context in
            #expect(recorder.input == text)
            #expect(recorder.isSaving)
            #expect(!recorder.canSave)
            #expect(!recorder.hasSavedEntry)
            #expect(!context.autosaveEnabled)
            #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
            try context.save()
            #expect(recorder.input == text)
        }
        recorder.input = text
        #expect(recorder.canSave)
        let before = Date.now
        let id = try #require(try recorder.save(in: store))
        let after = Date.now
        #expect(recorder.input.isEmpty)
        #expect(recorder.hasSavedEntry)
        #expect(!recorder.canSave)
        #expect(!recorder.isSaving)
        let reader = ModelContext(store)
        let entry = try #require(try reader.fetch(FetchDescriptor<RawEntry>()).first)
        #expect(entry.id == id)
        #expect(entry.originalText == text)
        #expect(entry.createdAt >= before && entry.createdAt <= after)
        #expect(entry.updatedAt == entry.createdAt)
        #expect(entry.status == .notTranscribed)
        #expect(entry.errorMessage == nil)
        #expect(entry.linkedTransactionIDs.isEmpty)
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        recorder.input = "下一条"
        #expect(!recorder.hasSavedEntry)
    }

    @Test func emptyAndWhitespaceInputNeverWrites() throws {
        let store = try container()
        var writes = 0
        let recorder = RawEntryRecorder { _ in writes += 1 }
        for text in ["", " ", "\t\n\r", "　\n "] {
            recorder.input = text
            #expect(!recorder.canSave)
            #expect(throws: RawEntrySaveError.emptyInput) {
                try recorder.save(in: store)
            }
            #expect(recorder.input == text)
            #expect(!recorder.isSaving)
            #expect(!recorder.hasSavedEntry)
        }
        #expect(writes == 0)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
    }

    @Test func repeatedAndReentrantSavesDoNotDuplicateButNewIdenticalInputCanSave() throws {
        let store = try container()
        var writes = 0
        var recorder: RawEntryRecorder!
        recorder = RawEntryRecorder { context in
            writes += 1
            #expect(try recorder.save(in: store) == nil)
            try context.save()
        }
        recorder.input = "午饭5.8"
        let firstID = try #require(try recorder.save(in: store))
        #expect(throws: RawEntrySaveError.emptyInput) {
            try recorder.save(in: store)
        }
        #expect(writes == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        recorder.input = "午饭5.8"
        let secondID = try #require(try recorder.save(in: store))
        #expect(secondID != firstID)
        #expect(writes == 2)
        let entries = try ModelContext(store).fetch(FetchDescriptor<RawEntry>())
        #expect(entries.count == 2)
        #expect(Set(entries.map(\.id)) == Set([firstID, secondID]))
        #expect(entries.allSatisfy { $0.originalText == "午饭5.8" })
    }

    @Test func failedSaveRollsBackKeepsDraftAndRetriesWithoutTouchingOtherContext() throws {
        struct InjectedFailure: Error {}
        let store = try container()
        let unrelatedContext = ModelContext(store)
        unrelatedContext.autosaveEnabled = false
        let unrelated = RawEntry(originalText: "其他上下文未保存的草稿")
        unrelatedContext.insert(unrelated)
        var attempts = 0
        var failedContext: ModelContext?
        let recorder = RawEntryRecorder { context in
            attempts += 1
            if attempts == 1 {
                failedContext = context
                throw InjectedFailure()
            }
            try context.save()
        }
        let text = "  保存失败仍保留\n原文  "
        recorder.input = text
        #expect(throws: RawEntrySaveError.persistenceFailed) {
            try recorder.save(in: store)
        }
        #expect(recorder.input == text)
        #expect(!recorder.isSaving)
        #expect(!recorder.hasSavedEntry)
        #expect(recorder.canSave)
        #expect(failedContext?.hasChanges == false)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(unrelatedContext.hasChanges)
        #expect(unrelated.originalText == "其他上下文未保存的草稿")
        let id = try #require(try recorder.save(in: store))
        let entries = try ModelContext(store).fetch(FetchDescriptor<RawEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.id == id)
        #expect(entries.first?.originalText == text)
        #expect(recorder.input.isEmpty)
        #expect(recorder.hasSavedEntry)
        #expect(unrelatedContext.hasChanges)
        #expect(attempts == 2)
        unrelatedContext.rollback()
    }

    @Test func diskReopeningPreservesRawEntryWithoutChangingExistingTransactions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("recorded-entries.store")
        let transactionID = UUID()
        let source = UUID()
        let destination = UUID()
        let amount: Int64 = 9_007_199_254_740_993
        var entryID: UUID?
        var createdAt: Date?
        try autoreleasepool {
            let store = try container(at: url)
            let context = ModelContext(store)
            context.autosaveEnabled = false
            context.insert(LedgerTransaction(
                id: transactionID, transactionDate: .now, type: .internalTransfer,
                transactionDescription: "既有交易", amountCents: amount,
                sourceAccountID: source, destinationAccountID: destination, originalInput: "旧输入"
            ))
            try context.save()
            let recorder = RawEntryRecorder()
            recorder.input = "  今天午饭5.8\n  "
            let savedID: UUID = try #require(try recorder.save(in: store))
            entryID = savedID
            createdAt = try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first).createdAt
        }
        try autoreleasepool {
            let store = try container(at: url)
            let context = ModelContext(store)
            let entries = try context.fetch(FetchDescriptor<RawEntry>())
            #expect(entries.count == 1)
            let entry = try #require(entries.first)
            #expect(entry.id == entryID)
            #expect(entry.createdAt == createdAt)
            #expect(entry.originalText == "  今天午饭5.8\n  ")
            #expect(entry.status == .notTranscribed)
            #expect(entry.linkedTransactionIDs.isEmpty)
            let transactions = try context.fetch(FetchDescriptor<LedgerTransaction>())
            #expect(transactions.count == 1)
            let transaction = try #require(transactions.first)
            #expect(transaction.id == transactionID)
            #expect(transaction.amountCents == amount)
            #expect(transaction.sourceAccountID == source)
            #expect(transaction.destinationAccountID == destination)
            #expect(transaction.type == .internalTransfer)
            #expect(transaction.originalInput == "旧输入")
        }
    }
}
