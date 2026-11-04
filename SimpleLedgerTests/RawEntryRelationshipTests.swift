import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryRelationshipTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)
    private let text = "  午饭5.8\n饮料2块 🥤  "

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, PendingCandidateGroup.self, PendingTransactionCandidate.self])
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
        try body(directory.appendingPathComponent("relationships.store"))
    }

    private func transaction(id: UUID) -> LedgerTransaction {
        LedgerTransaction(
            id: id, transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "既有正式交易", amountCents: 9_007_199_254_740_993,
            sourceAccountID: UUID(), notes: "保留备注", originalInput: "独立旧表单快照",
            aiProcessingStatus: .notRequested, reviewStatus: .notRequired,
            createdAt: created, modifiedAt: created
        )
    }

    private func seed(rawID: UUID, transactionIDs: [UUID], in store: ModelContainer,
                      legacyLinks: [UUID] = [], status: RawEntryStatus = .succeeded) throws {
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        writer.insert(RawEntry(id: rawID, originalText: text, createdAt: created,
                               status: status, linkedTransactionIDs: legacyLinks,
                               errorMessage: "旧处理信息", updatedAt: created))
        for id in transactionIDs { writer.insert(transaction(id: id)) }
        writer.insert(Item(timestamp: created))
        try writer.save()
    }

    private func raw(_ id: UUID, in context: ModelContext) throws -> RawEntry {
        try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func deletion(_ ids: Set<UUID>, in store: ModelContainer) throws -> RawEntryDeletionRequest {
        RawEntryDeletionRequest(records: try RawEntryHistoryReader.load(in: store), selectedIDs: ids)
    }

    private func expectedSource(_ id: UUID) -> RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: id, originalText: text, createdAt: created)
    }

    @Test func oneToManyLinksPersistAndRepeatedOperationsDoNotCreateOrApproveTransactions() throws {
        let rawID = UUID(), first = UUID(), second = UUID()
        try withDiskStore { url in
            try autoreleasepool {
                let store = try container(at: url)
                try seed(rawID: rawID, transactionIDs: [first, second], in: store, status: .needsReview)
                let linker = RawEntryRelationships()
                #expect(try !linker.link(rawEntryID: rawID, transactionIDs: [], in: store))
                #expect(try linker.link(rawEntryID: rawID, transactionIDs: [first, first], in: store))
                #expect(try linker.link(rawEntryID: rawID, transactionIDs: [first, second], in: store))
                let updated = try raw(rawID, in: ModelContext(store)).updatedAt
                #expect(try !RawEntryRelationships().link(rawEntryID: rawID,
                                                         transactionIDs: [second, first, second], in: store))
                #expect(try raw(rawID, in: ModelContext(store)).updatedAt == updated)
            }
            try autoreleasepool {
                let store = try container(at: url)
                let reader = ModelContext(store)
                let entry = try raw(rawID, in: reader)
                #expect(entry.id == rawID)
                #expect(entry.originalText == text)
                #expect(entry.createdAt == created)
                #expect(entry.status == .needsReview)
                #expect(entry.errorMessage == "旧处理信息")
                #expect(entry.linkedTransactionIDs == [first, second])
                let references = try RawEntryRelationships.transactions(for: rawID, in: store)
                #expect(Set(references.map(\.id)) == [first, second])
                #expect(references.allSatisfy { $0.isPresent })
                let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
                #expect(transactions.count == 2)
                for record in transactions {
                    #expect(record.rawEntrySource == expectedSource(rawID))
                    #expect(record.sourceRawEntryID == rawID)
                    #expect(record.sourceRawEntryText == text)
                    #expect(record.sourceRawEntryCreatedAt == created)
                    #expect(record.amountCents == 9_007_199_254_740_993)
                    #expect(record.originalInput == "独立旧表单快照")
                    #expect(record.aiProcessingStatus == .notRequested)
                    #expect(record.reviewStatus == .notRequired)
                    #expect(record.modifiedAt == created)
                }
                #expect(try !RawEntryRelationships().link(rawEntryID: rawID,
                                                         transactionIDs: [first, second], in: store))
            }
        }
    }

    @Test func deletingLegacyOriginalPreservesTransactionsAndSourceAfterReopening() throws {
        let rawID = UUID(), otherRawID = UUID(), first = UUID(), second = UUID()
        try withDiskStore { url in
            try autoreleasepool {
                let store = try container(at: url)
                try seed(rawID: rawID, transactionIDs: [first, second], in: store,
                         legacyLinks: [first, second])
                let writer = ModelContext(store)
                writer.insert(RawEntry(id: otherRawID, originalText: "不能删除"))
                try writer.save()
                // Old one-way IDs are resolved conservatively, without changing financial fields.
                #expect(try RawEntryRelationships.source(for: first, in: store) == expectedSource(rawID))
                #expect(try RawEntryBatchDeleter().delete(deletion([rawID], in: store), in: store))
            }
            try autoreleasepool {
                let store = try container(at: url)
                let reader = ModelContext(store)
                #expect(try reader.fetch(FetchDescriptor<RawEntry>()).map(\.id) == [otherRawID])
                let records = try reader.fetch(FetchDescriptor<LedgerTransaction>())
                #expect(Set(records.map(\.id)) == [first, second])
                for record in records {
                    #expect(record.rawEntrySource == expectedSource(rawID))
                    #expect(record.amountCents == 9_007_199_254_740_993)
                    #expect(record.originalInput == "独立旧表单快照")
                    #expect(record.modifiedAt == created)
                }
                #expect(try RawEntryRelationships.source(for: second, in: store) == expectedSource(rawID))
                #expect(Set(try RawEntryRelationships.transactions(for: rawID, in: store).map(\.id)) == [first, second])
                #expect(try reader.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
                #expect(throws: RawEntryRelationshipError.rawEntryNotFound) {
                    try RawEntryRelationships().link(rawEntryID: rawID, transactionIDs: [first], in: store)
                }
            }
        }
    }

    @Test func deletingTransactionKeepsHistoricalIDsAndStateAndNeverRecreatesIt() throws {
        let rawID = UUID(), first = UUID(), second = UUID()
        var linkedAt: Date?
        try withDiskStore { url in
            try autoreleasepool {
                let store = try container(at: url)
                try seed(rawID: rawID, transactionIDs: [first, second], in: store)
                #expect(try RawEntryRelationships().link(rawEntryID: rawID,
                                                        transactionIDs: [first, second], in: store))
                linkedAt = try raw(rawID, in: ModelContext(store)).updatedAt
                let editor = TransactionEditor()
                #expect(try editor.delete(id: first, in: store))
                #expect(try !editor.delete(id: first, in: store))
            }
            try autoreleasepool {
                let store = try container(at: url)
                let reader = ModelContext(store)
                let entry = try raw(rawID, in: reader)
                #expect(entry.linkedTransactionIDs == [first, second])
                #expect(entry.status == .succeeded)
                #expect(entry.createdAt == created)
                #expect(entry.updatedAt == linkedAt)
                #expect(entry.errorMessage == "旧处理信息")
                let references = try RawEntryRelationships.transactions(for: rawID, in: store)
                #expect(references.first { $0.id == first }?.isPresent == false)
                #expect(references.first { $0.id == second }?.isPresent == true)
                #expect(try RawEntryRelationships.source(for: first, in: store) == nil)
                #expect(throws: RawEntryRelationshipError.transactionNotFound) {
                    try RawEntryRelationships().link(rawEntryID: rawID, transactionIDs: [first], in: store)
                }
                #expect(try reader.fetch(FetchDescriptor<LedgerTransaction>()).map(\.id) == [second])
            }
        }
    }

    @Test func missingLegacyReferencesRemainTraceableAndUnrelatedMatchingTextDoesNotInferSource() throws {
        let store = try container()
        let rawID = UUID(), missing = UUID(), existing = UUID()
        try seed(rawID: rawID, transactionIDs: [existing], in: store,
                 legacyLinks: [missing, missing], status: .failed)
        let writer = ModelContext(store)
        writer.insert(RawEntry(originalText: "独立旧表单快照"))
        try writer.save()
        #expect(try RawEntryRelationships.source(for: existing, in: store) == nil)
        #expect(try RawEntryRelationships.source(for: UUID(), in: store) == nil)
        #expect(try RawEntryRelationships.transactions(for: UUID(), in: store).isEmpty)
        let references = try RawEntryRelationships.transactions(for: rawID, in: store)
        #expect(references.count == 1)
        #expect(references.first?.id == missing)
        #expect(references.first?.isPresent == false)
        #expect(try RawEntryRelationships().link(rawEntryID: rawID, transactionIDs: [existing], in: store))
        let entry = try raw(rawID, in: ModelContext(store))
        #expect(Set(entry.linkedTransactionIDs) == [missing, existing])
        #expect(entry.status == .failed)
        #expect(entry.errorMessage == "旧处理信息")
        #expect(try RawEntryBatchDeleter().delete(deletion([rawID], in: store), in: store))
        #expect(try RawEntryRelationships.source(for: existing, in: store) == expectedSource(rawID))
    }

    @Test func missingMemberRejectsWholeLinkBatchBeforeAnyChanges() throws {
        let store = try container()
        let rawID = UUID(), existing = UUID()
        try seed(rawID: rawID, transactionIDs: [existing], in: store)
        var writes = 0
        let linker = RawEntryRelationships { _ in writes += 1 }
        #expect(throws: RawEntryRelationshipError.transactionNotFound) {
            try linker.link(rawEntryID: rawID, transactionIDs: [existing, UUID()], in: store)
        }
        #expect(throws: RawEntryRelationshipError.rawEntryNotFound) {
            try linker.link(rawEntryID: UUID(), transactionIDs: [existing], in: store)
        }
        let reader = ModelContext(store)
        let entry = try raw(rawID, in: reader)
        #expect(entry.linkedTransactionIDs.isEmpty)
        #expect(entry.updatedAt == created)
        #expect(try reader.fetch(FetchDescriptor<LedgerTransaction>()).first?.rawEntrySource == nil)
        #expect(writes == 0)
    }

    @Test func conflictingSourcesRejectRelinkingAndLegacyDeletionWithoutGuessing() throws {
        let store = try container()
        let rawID = UUID(), otherID = UUID(), transactionID = UUID()
        try seed(rawID: rawID, transactionIDs: [transactionID], in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        writer.insert(RawEntry(id: otherID, originalText: "另一条原文"))
        try writer.save()
        #expect(try RawEntryRelationships().link(rawEntryID: rawID, transactionIDs: [transactionID], in: store))
        #expect(throws: RawEntryRelationshipError.sourceConflict) {
            try RawEntryRelationships().link(rawEntryID: otherID, transactionIDs: [transactionID], in: store)
        }
        #expect(try RawEntryRelationships.source(for: transactionID, in: store) == expectedSource(rawID))
        // Simulate inconsistent legacy metadata: another original claims the same transaction.
        let other = try raw(otherID, in: writer)
        other.linkedTransactionIDs = [transactionID]
        try writer.save()
        #expect(throws: RawEntryDeletionError.sourceConflict) {
            try RawEntryBatchDeleter().delete(deletion([rawID, otherID], in: store), in: store)
        }
        let reader = ModelContext(store)
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 2)
        #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try reader.fetch(FetchDescriptor<LedgerTransaction>()).first?.rawEntrySource == expectedSource(rawID))
    }

    @Test func failedLinkRollsBackBothSidesAndPreservesOtherContextDraft() throws {
        struct InjectedFailure: Error {}
        let store = try container()
        let rawID = UUID(), first = UUID(), second = UUID()
        try seed(rawID: rawID, transactionIDs: [first, second], in: store)
        let unrelated = ModelContext(store)
        unrelated.autosaveEnabled = false
        unrelated.insert(RawEntry(originalText: "尚未保存的独立草稿"))
        var attempts = 0
        var failedContext: ModelContext?
        let linker = RawEntryRelationships { context in
            #expect(!context.autosaveEnabled)
            attempts += 1
            if attempts == 1 {
                failedContext = context
                throw InjectedFailure()
            }
            try context.save()
        }
        #expect(throws: RawEntryRelationshipError.persistenceFailed) {
            try linker.link(rawEntryID: rawID, transactionIDs: [first, second], in: store)
        }
        #expect(failedContext?.hasChanges == false)
        #expect(unrelated.hasChanges)
        let reader = ModelContext(store)
        #expect(try raw(rawID, in: reader).linkedTransactionIDs.isEmpty)
        #expect(try reader.fetch(FetchDescriptor<LedgerTransaction>()).allSatisfy { $0.rawEntrySource == nil })
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 1)
        #expect(try linker.link(rawEntryID: rawID, transactionIDs: [first, second], in: store))
        #expect(try !linker.link(rawEntryID: rawID, transactionIDs: [first, second], in: store))
        #expect(attempts == 2)
        #expect(unrelated.hasChanges)
        unrelated.rollback()
    }

    @Test func failedOriginalDeletionRollsBackSourceBackfillAndAllowsRetry() throws {
        struct InjectedFailure: Error {}
        let store = try container()
        let rawID = UUID(), transactionID = UUID()
        try seed(rawID: rawID, transactionIDs: [transactionID], in: store, legacyLinks: [transactionID])
        let request = try deletion([rawID], in: store)
        let failing = RawEntryBatchDeleter { _ in throw InjectedFailure() }
        #expect(throws: RawEntryDeletionError.persistenceFailed) { try failing.delete(request, in: store) }
        let reader = ModelContext(store)
        #expect(try reader.fetchCount(FetchDescriptor<RawEntry>()) == 1)
        #expect(try reader.fetch(FetchDescriptor<LedgerTransaction>()).first?.rawEntrySource == nil)
        #expect(try RawEntryBatchDeleter().delete(request, in: store))
        #expect(try RawEntryRelationships.source(for: transactionID, in: store) == expectedSource(rawID))
    }

    @Test func manualEditingPreservesCapturedSourceAndOriginalIdentity() throws {
        let store = try container()
        let rawID = UUID(), transactionID = UUID()
        try seed(rawID: rawID, transactionIDs: [transactionID], in: store)
        #expect(try RawEntryRelationships().link(rawEntryID: rawID, transactionIDs: [transactionID], in: store))
        let before = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        var draft = ManualTransactionDraft(transaction: before)
        draft.amountText = "8.50"
        draft.description = "修改内容"
        #expect(try TransactionEditor().update(id: transactionID, draft: draft, in: store))
        let after = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(after.id == transactionID)
        #expect(after.rawEntrySource == expectedSource(rawID))
        #expect(after.originalInput == "独立旧表单快照")
        #expect(after.amountCents == 850)
        #expect(try raw(rawID, in: ModelContext(store)).linkedTransactionIDs == [transactionID])
    }
}
