import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct RawEntryBatchDeletionTests {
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

    private func seed(in store: ModelContainer) throws -> [UUID] {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let statuses: [RawEntryStatus] = [.notTranscribed, .failed, .succeeded, .succeeded]
        let ids = statuses.map { _ in UUID() }
        for index in statuses.indices {
            context.insert(RawEntry(id: ids[index], originalText: "同样原文", status: statuses[index]))
        }
        try context.save()
        return ids
    }

    private func request(_ ids: Set<UUID>, in store: ModelContainer) throws -> RawEntryDeletionRequest {
        RawEntryDeletionRequest(records: try RawEntryHistoryReader.load(in: store), selectedIDs: ids)
    }

    private func storedIDs(in store: ModelContainer) throws -> Set<UUID> {
        Set(try RawEntryHistoryReader.load(in: store).map(\.id))
    }

    @Test func selectionUsesIndependentIDsAndClearsOnCancelOrTabChange() throws {
        let store = try container()
        let ids = try seed(in: store)
        var selection = RawEntryHistorySelection()
        #expect(!selection.isSelecting)
        #expect(selection.selectedIDs.isEmpty)
        selection.begin()
        selection.selectedIDs.insert(ids[0])
        selection.selectedIDs.insert(ids[1])
        #expect(selection.isSelecting)
        #expect(selection.selectedIDs.count == 2)
        selection.selectedIDs.remove(ids[0])
        #expect(selection.selectedIDs == [ids[1]])
        // A disappeared/status-changed record leaves the current tab's selection.
        selection.reconcile(visibleIDs: [ids[0], ids[2]])
        #expect(selection.selectedIDs.isEmpty)
        selection.cancel()
        #expect(!selection.isSelecting)
        selection.begin()
        selection.selectedIDs = [ids[2], ids[3]]
        #expect(selection.selectedIDs.count == 2)
        selection.cancel()
        #expect(selection.selectedIDs.isEmpty)
        #expect(!selection.isSelecting)
        #expect(try storedIDs(in: store) == Set(ids))
    }

    @Test func confirmationCapturesOnlySelectedVisibleIDsAndNeverExpands() throws {
        let store = try container()
        let ids = try seed(in: store)
        let visible = RawEntryHistoryPresentation.records(try RawEntryHistoryReader.load(in: store), filter: .untranscribed)
        var selected: Set<UUID> = [ids[0], ids[2], UUID()]
        let confirmation = RawEntryDeletionRequest(records: visible, selectedIDs: selected)
        #expect(confirmation.count == 1)
        #expect(confirmation.statusesByID == [ids[0]: .notTranscribed])
        selected.insert(ids[1])
        let writer = ModelContext(store)
        writer.insert(RawEntry(originalText: "确认后新增，不能被删除"))
        try writer.save()
        #expect(try RawEntryBatchDeleter().delete(confirmation, in: store))
        let remaining = try storedIDs(in: store)
        #expect(remaining.count == 4)
        #expect(remaining.isSuperset(of: [ids[1], ids[2], ids[3]]))
        #expect(!remaining.contains(ids[0]))
    }

    @Test func emptyRequestDoesNotWriteAndCancelledConfirmationPreservesData() throws {
        let store = try container()
        let ids = try seed(in: store)
        var writes = 0
        let deleter = RawEntryBatchDeleter { _ in writes += 1 }
        #expect(try !deleter.delete(request([], in: store), in: store))
        var confirmation: RawEntryDeletionRequest? = try request([ids[0], ids[1]], in: store)
        #expect(confirmation?.count == 2)
        confirmation = nil
        #expect(writes == 0)
        #expect(!deleter.isDeleting)
        #expect(try storedIDs(in: store) == Set(ids))
    }

    @Test func confirmedDeletionPersistsAndPreservesAllTransactionFieldsAndUnselectedMetadata() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("batch-deletion.store")
        let rawIDs = [UUID(), UUID(), UUID()]
        let transactionIDs = [UUID(), UUID()]
        // Unselected history may refer to absent transactions. Conflicting
        // legacy claims are now covered by Stage 12's explicit rejection test.
        let unselectedTransactionIDs = [UUID(), UUID()]
        let source = UUID(), destination = UUID()
        let created = Date(timeIntervalSince1970: 1_793_562_123.125)
        let updated = created.addingTimeInterval(60)
        let amount: Int64 = 9_007_199_254_740_993
        try autoreleasepool {
            let store = try container(at: url)
            let context = ModelContext(store)
            context.autosaveEnabled = false
            context.insert(Item(timestamp: created))
            for id in transactionIDs {
                context.insert(LedgerTransaction(
                    id: id, transactionDate: created, type: .personalExpense, category: .meal,
                    transactionDescription: "关联交易", merchantOrLocation: "商家", amountCents: amount,
                    sourceAccountID: source, destinationAccountID: destination, notes: "保留备注",
                    originalInput: "已转录原文", aiProcessingStatus: .succeeded, reviewStatus: .approved,
                    settlementStatus: .settled, createdAt: created, modifiedAt: updated
                ))
            }
            context.insert(RawEntry(id: rawIDs[0], originalText: "未转录删除"))
            context.insert(RawEntry(id: rawIDs[1], originalText: "已转录原文", status: .succeeded,
                                    linkedTransactionIDs: transactionIDs))
            context.insert(RawEntry(id: rawIDs[2], originalText: "  未选中\n原文  ", createdAt: created,
                                    status: .failed, linkedTransactionIDs: unselectedTransactionIDs,
                                    errorMessage: "保留错误", updatedAt: updated))
            try context.save()
            let confirmation = try request([rawIDs[0], rawIDs[1]], in: store)
            #expect(try RawEntryBatchDeleter().delete(confirmation, in: store))
            #expect(try storedIDs(in: store) == [rawIDs[2]])
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            let reader = ModelContext(reopened)
            let originals = try reader.fetch(FetchDescriptor<RawEntry>())
            #expect(originals.count == 1)
            let retained = try #require(originals.first)
            #expect(retained.id == rawIDs[2])
            #expect(retained.originalText == "  未选中\n原文  ")
            #expect(retained.createdAt == created)
            #expect(retained.status == .failed)
            #expect(retained.linkedTransactionIDs == unselectedTransactionIDs)
            #expect(retained.errorMessage == "保留错误")
            #expect(retained.updatedAt == updated)
            let transactions = try reader.fetch(FetchDescriptor<LedgerTransaction>())
            #expect(Set(transactions.map(\.id)) == Set(transactionIDs))
            #expect(transactions.count == 2)
            for transaction in transactions {
                #expect(transaction.transactionDate == LedgerTransaction.transactionCalendar.startOfDay(for: created))
                #expect(transaction.type == .personalExpense)
                #expect(transaction.category == .meal)
                #expect(transaction.transactionDescription == "关联交易")
                #expect(transaction.merchantOrLocation == "商家")
                #expect(transaction.amountCents == amount)
                #expect(transaction.sourceAccountID == source)
                #expect(transaction.destinationAccountID == destination)
                #expect(transaction.notes == "保留备注")
                #expect(transaction.originalInput == "已转录原文")
                #expect(transaction.aiProcessingStatus == .succeeded)
                #expect(transaction.reviewStatus == .approved)
                #expect(transaction.settlementStatus == .settled)
                #expect(transaction.createdAt == created)
                #expect(transaction.modifiedAt == updated)
            }
            let items = try reader.fetch(FetchDescriptor<Item>())
            #expect(items.count == 1)
            #expect(items.first?.timestamp == created)
        }
    }

    @Test func failedSaveRollsBackAllDeletionsWithoutTouchingOtherContextAndCanRetry() throws {
        struct InjectedFailure: Error {}
        let store = try container()
        let ids = try seed(in: store)
        let unrelated = ModelContext(store)
        unrelated.autosaveEnabled = false
        let draft = RawEntry(originalText: "其他上下文未提交草稿")
        unrelated.insert(draft)
        var attempts = 0
        var failedContext: ModelContext?
        let deleter = RawEntryBatchDeleter { context in
            attempts += 1
            #expect(!context.autosaveEnabled)
            if attempts == 1 {
                failedContext = context
                throw InjectedFailure()
            }
            try context.save()
        }
        let confirmation = try request([ids[0], ids[2]], in: store)
        #expect(throws: RawEntryDeletionError.persistenceFailed) {
            try deleter.delete(confirmation, in: store)
        }
        #expect(!deleter.isDeleting)
        #expect(failedContext?.hasChanges == false)
        #expect(try storedIDs(in: store) == Set(ids))
        #expect(unrelated.hasChanges)
        #expect(draft.originalText == "其他上下文未提交草稿")
        #expect(try deleter.delete(confirmation, in: store))
        #expect(try storedIDs(in: store) == [ids[1], ids[3]])
        #expect(unrelated.hasChanges)
        #expect(attempts == 2)
        unrelated.rollback()
    }

    @Test func repeatedAndReentrantConfirmationOnlySavesOnce() throws {
        let store = try container()
        let ids = try seed(in: store)
        let confirmation = try request([ids[0], ids[1]], in: store)
        var writes = 0
        var deleter: RawEntryBatchDeleter!
        deleter = RawEntryBatchDeleter { context in
            writes += 1
            #expect(deleter.isDeleting)
            #expect(try !deleter.delete(confirmation, in: store))
            try context.save()
        }
        #expect(try deleter.delete(confirmation, in: store))
        #expect(try !deleter.delete(confirmation, in: store))
        #expect(writes == 1)
        #expect(!deleter.isDeleting)
        #expect(try storedIDs(in: store) == [ids[2], ids[3]])
    }

    @Test func missingSelectedRecordRejectsWholeBatchWithoutDeletingSurvivors() throws {
        let store = try container()
        let ids = try seed(in: store)
        let confirmation = try request([ids[0], ids[1]], in: store)
        let writer = ModelContext(store)
        let removed = try #require(try writer.fetch(FetchDescriptor<RawEntry>()).first { $0.id == ids[0] })
        writer.delete(removed)
        try writer.save()
        var writes = 0
        let deleter = RawEntryBatchDeleter { _ in writes += 1 }
        #expect(throws: RawEntryDeletionError.selectionChanged) {
            try deleter.delete(confirmation, in: store)
        }
        #expect(writes == 0)
        #expect(try storedIDs(in: store) == [ids[1], ids[2], ids[3]])
    }

    @Test func changedStatusRejectsSnapshotIncludingRecordsMovingBetweenTabs() throws {
        for changedStatus in [RawEntryStatus.processing, .succeeded] {
            let store = try container()
            let ids = try seed(in: store)
            let confirmation = try request([ids[0], ids[1]], in: store)
            let writer = ModelContext(store)
            let changed = try #require(try writer.fetch(FetchDescriptor<RawEntry>()).first { $0.id == ids[0] })
            changed.status = changedStatus
            try writer.save()
            var writes = 0
            let deleter = RawEntryBatchDeleter { _ in writes += 1 }
            #expect(throws: RawEntryDeletionError.selectionChanged) {
                try deleter.delete(confirmation, in: store)
            }
            #expect(writes == 0)
            #expect(try storedIDs(in: store) == Set(ids))
            let rows = try RawEntryHistoryReader.load(in: store)
            #expect(rows.first { $0.id == ids[0] }?.status == changedStatus)
        }
    }
}
