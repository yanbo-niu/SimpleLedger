import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// All destructive fixtures belong to isolated test stores. Financial expected
/// values are written independently of the selection and deletion code.
@MainActor
struct LedgerBatchDeletionTests {
    private enum InjectedFailure: Error { case save }
    private let day = ISO8601DateFormatter().date(from: "2026-11-04T12:00:00+08:00")!

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func writer(_ store: ModelContainer) -> ModelContext {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return context
    }

    private func row(_ actual: Int64 = -580, on date: Date? = nil,
                     movements: [AccountMovement] = [], payment: PaymentMethod? = nil) throws -> LedgerTransaction {
        let record = LedgerTransaction(transactionDate: date ?? day,
            type: actual < 0 ? .personalExpense : actual > 0 ? .personalIncome : .nonPersonalPayment,
            category: actual < 0 ? .meal : actual > 0 ? .otherIncome : nil,
            transactionDescription: "Stage27 相同内容不同身份", amountCents: 580,
            originalInput: "应保留的手动录入原文", createdAt: day)
        try record.setFinancials(.init(actualAmountCents: actual, movements: movements,
                                      paymentMethod: payment), state: .approved)
        return record
    }

    private func seed(_ store: ModelContainer, count: Int = 3) throws -> [UUID] {
        let context = writer(store)
        let rows = try (0..<count).map { _ in try row() }
        for record in rows { context.insert(record) }
        try context.save()
        return rows.map(\.id)
    }

    private func records(_ store: ModelContainer) throws -> [LedgerTransaction] {
        try writer(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    private func ids(_ store: ModelContainer) throws -> Set<UUID> {
        Set(try records(store).map(\.id))
    }

    private func find(_ id: UUID, in context: ModelContext) throws -> LedgerTransaction {
        try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).first { $0.id == id })
    }

    private func session(_ store: ModelContainer, selecting ids: Set<UUID>,
                         persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws
        -> LedgerBatchDeletionSession {
        try LedgerBatchDeletionSession(records: records(store), selectedIDs: ids, persist: persist)
    }

    @Test func selectionUsesStableIDsAndReconcilesOnlyEligibleVisibleRows() {
        let first = UUID(), second = UUID(), hidden = UUID()
        var selection = LedgerBatchSelection()
        #expect(!selection.isSelecting)
        #expect(selection.selectedIDs.isEmpty)
        selection.begin()
        selection.selectedIDs = [first, second, first, hidden]
        #expect(selection.isSelecting)
        #expect(selection.selectedIDs.count == 3)
        selection.selectedIDs.remove(second)
        #expect(selection.selectedIDs == [first, hidden])
        selection.reconcile(eligibleIDs: [first, second])
        #expect(selection.selectedIDs == [first])
        selection.cancel()
        #expect(!selection.isSelecting)
        #expect(selection.selectedIDs.isEmpty)
        selection.begin()
        #expect(selection.selectedIDs.isEmpty)
    }

    @Test func choosingAndCancelingNeverWritesTransactions() throws {
        let store = try container(), original = try seed(store)
        let before = try FinancialLedgerReader.load(in: store)
        var selection = LedgerBatchSelection()
        selection.begin()
        selection.selectedIDs = Set(original.prefix(2))
        let pending = try session(store, selecting: selection.selectedIDs) { _ in
            Issue.record("Preparing or canceling a selection must never save.")
        }
        let request = try pending.prepareDeletion(in: store)
        #expect(request.count == 2)
        pending.cancel()
        selection.cancel()
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try pending.delete(confirmationID: request.id, in: store)
        }
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try pending.prepareDeletion(in: store)
        }
        #expect(try ids(store) == Set(original))
        #expect(try FinancialLedgerReader.load(in: store) == before)
    }

    @Test func deletionRequiresThisSessionsExactDestructiveConfirmation() throws {
        let store = try container(), original = try seed(store)
        let first = try session(store, selecting: [original[0]])
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try first.delete(confirmationID: UUID(), in: store)
        }
        let firstRequest = try first.prepareDeletion(in: store)
        let second = try session(store, selecting: [original[1]])
        let secondRequest = try second.prepareDeletion(in: store)
        #expect(firstRequest.id != secondRequest.id)
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try first.delete(confirmationID: secondRequest.id, in: store)
        }
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try second.delete(confirmationID: firstRequest.id, in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func cancellationBeforeConfirmationPermanentlyInvalidatesSession() throws {
        let store = try container(), original = try seed(store)
        let abandoned = try session(store, selecting: Set(original))
        abandoned.cancel()
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try abandoned.prepareDeletion(in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func emptyOrUnseenIDsCannotBecomeADeletionSelection() throws {
        let store = try container(), original = try seed(store)
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try session(store, selecting: [])
        }
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try session(store, selecting: [original[0], UUID()])
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func onlyApprovedFinancialRecordsCanBeSelected() throws {
        let valid = try row()
        #expect(LedgerBatchDeletionSession.isEligible(valid))
        let legacy = LedgerTransaction(transactionDate: day, type: .personalExpense,
            category: .meal, transactionDescription: "尚未核对的旧记录", amountCents: 580,
            originalInput: "保留旧格式")
        var excluded = [legacy]
        let financialReview = try row()
        financialReview.markFinancialReview("待核对")
        excluded.append(financialReview)
        for state in [ReviewStatus.needsReview, .rejected] {
            let record = try row()
            record.reviewStatus = state
            excluded.append(record)
        }
        for state in [AIProcessingStatus.processing, .failed, .pending] {
            let record = try row()
            record.aiProcessingStatus = state
            excluded.append(record)
        }
        for record in excluded {
            #expect(!LedgerBatchDeletionSession.isEligible(record))
            #expect(throws: LedgerBatchDeletionError.recordsChanged) {
                try LedgerBatchDeletionSession(records: [valid, record], selectedIDs: [valid.id, record.id])
            }
        }
        let approvedAI = try row()
        approvedAI.aiProcessingStatus = .succeeded
        approvedAI.reviewStatus = .approved
        #expect(LedgerBatchDeletionSession.isEligible(approvedAI))
    }

    @Test func onlySelectedUUIDsAreDeletedEvenWithIdenticalRowsAndLaterAdditions() throws {
        let store = try container(), original = try seed(store, count: 4)
        let deleting = try session(store, selecting: [original[0], original[2]])
        let request = try deleting.prepareDeletion(in: store)
        #expect(request.count == 2)
        let context = writer(store)
        let sameDay = try row(), otherDay = try row(on: day.addingTimeInterval(86_400))
        context.insert(sameDay)
        context.insert(otherDay)
        let item = Item(timestamp: day)
        context.insert(item)
        try context.save()
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 2)
        #expect(try ids(store) == [original[1], original[3], sameDay.id, otherDay.id])
        #expect(try writer(store).fetch(FetchDescriptor<Item>()).count == 1)
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: day).expenseCents == 1740)
    }

    @Test func missingSelectionBeforeConfirmationRejectsTheWholeBatch() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: [original[0], original[1]])
        #expect(try TransactionEditor().delete(id: original[0], in: store))
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try deleting.prepareDeletion(in: store)
        }
        #expect(try ids(store) == [original[1], original[2]])
    }

    @Test func disappearanceAfterDisplayedCountDoesNotDeleteRemainingSelection() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: [original[0], original[1]])
        let request = try deleting.prepareDeletion(in: store)
        #expect(request.count == 2)
        #expect(try TransactionEditor().delete(id: original[0], in: store))
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == [original[1], original[2]])
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
    }

    @Test func sourceEditsWithoutChangingModifiedAtInvalidateTheSelection() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: Set(original))
        let context = writer(store), edited = try find(original[1], in: context)
        let timestamp = edited.modifiedAt
        edited.preserveRawEntrySource(.init(id: UUID(), originalText: "后来补充的来源", createdAt: day))
        try context.save()
        #expect(edited.modifiedAt == timestamp)
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try deleting.prepareDeletion(in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func editedValuesAfterConfirmationRejectEverySelectedDeletion() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: [original[0], original[1]])
        let request = try deleting.prepareDeletion(in: store)
        let context = writer(store), edited = try find(original[1], in: context)
        edited.notes = "确认期间保存的新备注"
        try edited.setFinancials(.init(actualAmountCents: -850, movements: [], paymentMethod: .rmb), state: .approved)
        try context.save()
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: day).expenseCents == 2010)
    }

    @Test func approvalRevokedAfterConfirmationCannotBeDeleted() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: Set(original))
        let request = try deleting.prepareDeletion(in: store)
        let context = writer(store)
        try find(original[0], in: context).markFinancialReview("重新核对")
        try context.save()
        #expect(throws: LedgerBatchDeletionError.recordsChanged) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func unselectedEditsRemainUntouchedAndDoNotExpandTheConfirmedSet() throws {
        let store = try container(), original = try seed(store)
        let deleting = try session(store, selecting: [original[0]])
        let request = try deleting.prepareDeletion(in: store)
        let context = writer(store), untouched = try find(original[1], in: context)
        untouched.notes = "另一笔新备注"
        try untouched.setFinancials(.init(actualAmountCents: -999, movements: [], paymentMethod: nil), state: .approved)
        try context.save()
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 1)
        #expect(try ids(store) == [original[1], original[2]])
        let reread = try find(original[1], in: writer(store))
        #expect(reread.notes == "另一笔新备注")
        #expect(reread.actualAmountCents == -999)
    }

    @Test func repeatedAndReentrantConfirmationCanSaveOnlyOnce() throws {
        let store = try container(), original = try seed(store)
        var saves = 0
        var deleting: LedgerBatchDeletionSession!
        var requestID: UUID!
        deleting = try session(store, selecting: Set(original.prefix(2))) { context in
            saves += 1
            #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
                try deleting.delete(confirmationID: requestID, in: store)
            }
            try context.save()
        }
        let request = try deleting.prepareDeletion(in: store)
        requestID = request.id
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 2)
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try deleting.prepareDeletion(in: store)
        }
        #expect(saves == 1)
        #expect(try ids(store) == [original[2]])
        deleting = nil // Break the test-only reentrant closure cycle.
    }

    @Test func failedSaveRollsBackWholeSelectionAndPreservesOtherContextsDrafts() throws {
        let store = try container(), original = try seed(store)
        let before = try FinancialLedgerReader.load(in: store)
        let other = writer(store), draft = try find(original[0], in: other)
        draft.notes = "其他页面的未保存草稿"
        let newDraft = try row(-900)
        other.insert(newDraft)
        var saves = 0
        let deleting = try session(store, selecting: [original[0], original[1]]) { context in
            saves += 1
            #expect(context.deletedModelsArray.count == 2)
            throw InjectedFailure.save
        }
        let request = try deleting.prepareDeletion(in: store)
        #expect(throws: LedgerBatchDeletionError.persistenceUncertain) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try find(original[0], in: writer(store)).notes == nil)
        #expect(draft.notes == "其他页面的未保存草稿")
        #expect(other.hasChanges)
        #expect(other.insertedModelsArray.contains { ($0 as? LedgerTransaction)?.id == newDraft.id })
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(saves == 1)
        // Retrying requires a fresh user selection and a new explicit confirmation.
        let retry = try session(store, selecting: [original[1]])
        let next = try retry.prepareDeletion(in: store)
        #expect(next.id != request.id)
        #expect(try retry.delete(confirmationID: next.id, in: store) == 1)
        #expect(try ids(store) == [original[0], original[2]])
        #expect(draft.notes == "其他页面的未保存草稿")
        #expect(other.hasChanges)
    }

    @Test func saveThenLostReturnRecognizesDurableDeletionWithoutRetry() throws {
        let store = try container(), original = try seed(store)
        var saves = 0
        let deleting = try session(store, selecting: Set(original.prefix(2))) { context in
            saves += 1
            try context.save()
            throw InjectedFailure.save
        }
        let request = try deleting.prepareDeletion(in: store)
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 2)
        #expect(try ids(store) == [original[2]])
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(saves == 1)
    }

    @Test func removingOffsettingMovementCannotOverflowRemainingAccountBalance() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "极值银行", type: .bank, initialBalanceCents: .max)
        context.insert(bank)
        let offset = try row(0, movements: [.init(accountID: bank.id, deltaCents: -1)], payment: .sgdAccount)
        let retained = try row(0, movements: [.init(accountID: bank.id, deltaCents: 1)], payment: .sgdAccount)
        context.insert(offset)
        context.insert(retained)
        try context.save()
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == Int64.max)
        let deleting = try session(store, selecting: [offset.id])
        let request = try deleting.prepareDeletion(in: store)
        #expect(throws: LedgerBatchDeletionError.calculationFailed) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == [offset.id, retained.id])
        #expect(try FinancialLedgerReader.load(in: store).balances[bank.id] == Int64.max)
    }

    @Test func invalidRemainingAccountReferenceStopsDeletionBeforeSave() throws {
        let store = try container(), original = try seed(store)
        let context = writer(store)
        let broken = try row(0, movements: [.init(accountID: UUID(), deltaCents: 1)], payment: .sgdAccount)
        context.insert(broken)
        try context.save()
        var saves = 0
        let deleting = try session(store, selecting: Set(original)) { _ in saves += 1 }
        let request = try deleting.prepareDeletion(in: store)
        #expect(throws: LedgerBatchDeletionError.calculationFailed) {
            try deleting.delete(confirmationID: request.id, in: store)
        }
        #expect(saves == 0)
        #expect(try ids(store) == Set(original + [broken.id]))
    }

    @Test func explicitlySelectedApprovedRowWithMissingAccountCanBeRemovedSafely() throws {
        let store = try container(), context = writer(store)
        let broken = try row(0, movements: [.init(accountID: UUID(), deltaCents: -100)], payment: .sgdAccount)
        let retained = try row(-250, payment: .rmb)
        context.insert(broken)
        context.insert(retained)
        try context.save()
        #expect(LedgerBatchDeletionSession.isEligible(broken))
        let deleting = try session(store, selecting: [broken.id])
        let request = try deleting.prepareDeletion(in: store)
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 1)
        #expect(try ids(store) == [retained.id])
        let calculation = try FinancialLedgerReader.load(in: store)
        #expect(calculation.balances.isEmpty)
        #expect(calculation.expenseCents == 250)
    }

    @Test func selectedTwoLayerTransactionsRecalculateBalancesAndEverySummaryRange() throws {
        let store = try container(), context = writer(store)
        let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10_000)
        let cash = SGDAccount(name: "现金", type: .cash, initialBalanceCents: 2_000)
        context.insert(bank)
        context.insert(cash)
        let partial = try row(-1000, movements: [.init(accountID: bank.id, deltaCents: -2000)], payment: .sgdAccount)
        let transfer = try row(0, movements: [.init(accountID: bank.id, deltaCents: -500),
                                             .init(accountID: cash.id, deltaCents: 500)], payment: .sgdAccount)
        transfer.type = .internalTransfer
        let rmb = try row(-800, payment: .rmb)
        let unspecified = try row(-200)
        let income = try row(1500, movements: [.init(accountID: bank.id, deltaCents: 1500)], payment: .sgdAccount)
        for record in [partial, transfer, rmb, unspecified, income] { context.insert(record) }
        try context.save()
        let deleting = try session(store, selecting: [partial.id, transfer.id, rmb.id, income.id])
        let request = try deleting.prepareDeletion(in: store)
        #expect(request.count == 4)
        let later = try row(-300, movements: [.init(accountID: bank.id, deltaCents: -400)], payment: .sgdAccount)
        context.insert(later)
        try context.save()
        let before = try FinancialLedgerReader.load(in: store)
        #expect(before.balances == [bank.id: 8600, cash.id: 2500])
        #expect(before.expenseCents == 2300)
        #expect(before.incomeCents == 1500)
        #expect(before.netCents == -800)
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 4)
        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.balances == [bank.id: 9600, cash.id: 2000])
        #expect(after.expenseCents == 500)
        #expect(after.incomeCents == 0)
        #expect(after.netCents == -500)
        for period in FinancialSummaryPeriod.allCases {
            let summary = try FinancialSummaryReader.load(in: store, period: period, containing: day)
            #expect(summary.expenseCents == 500)
            #expect(summary.incomeCents == 0)
            #expect(summary.netCents == -500)
            #expect(summary.expenseTransactionCount == 2)
            #expect(summary.incomeTransactionCount == 0)
        }
        let custom = try FinancialSummaryReader.load(in: store, startDate: day, endDate: day)
        #expect(custom.expenseCents == 500)
        #expect(custom.expenseTransactionCount == 2)
        let yesterday = try FinancialSummaryReader.previousDay(in: store, relativeTo: day.addingTimeInterval(86_400))
        #expect(yesterday.expenseCents == 500)
        #expect(yesterday.expenseTransactionCount == 2)
        let accounts = try writer(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.first { $0.id == bank.id }?.initialBalanceCents == 10_000)
        #expect(accounts.first { $0.id == cash.id }?.initialBalanceCents == 2_000)
        #expect(try ids(store) == [unspecified.id, later.id])
    }

    @Test func restartBeforeDestructiveConfirmationKeepsTransactionsAndDropsAuthority() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("abandoned-selection.store")
        let saved: ([UUID], UUID) = try autoreleasepool {
            let store = try container(at: url), original = try seed(store)
            let deleting = try session(store, selecting: Set(original.prefix(2)))
            let request = try deleting.prepareDeletion(in: store)
            return (original, request.id)
        }
        let reopened = try container(at: url)
        #expect(try ids(reopened) == Set(saved.0))
        let selection = LedgerBatchSelection()
        #expect(!selection.isSelecting)
        #expect(selection.selectedIDs.isEmpty)
        let restarted = try session(reopened, selecting: Set(saved.0.prefix(2)))
        #expect(throws: LedgerBatchDeletionError.confirmationRequired) {
            try restarted.delete(confirmationID: saved.1, in: reopened)
        }
        #expect(try ids(reopened) == Set(saved.0))
    }

    @Test func committedSelectionDeletionAndSourceHistorySurviveTwoDiskReopens() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("deleted-selection.store")
        let saved: (UUID, UUID, UUID, UUID) = try autoreleasepool {
            let store = try container(at: url), context = writer(store)
            let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10_000)
            context.insert(bank)
            let deleted = try row(-1000, movements: [.init(accountID: bank.id, deltaCents: -2000)], payment: .sgdAccount)
            let retained = try row(-300, movements: [.init(accountID: bank.id, deltaCents: -400)], payment: .sgdAccount)
            context.insert(deleted)
            context.insert(retained)
            let raw = RawEntry(originalText: "原文和历史交易身份应保留", createdAt: day,
                               status: .succeeded, linkedTransactionIDs: [deleted.id, retained.id])
            context.insert(raw)
            deleted.preserveRawEntrySource(RawEntrySourceSnapshot(raw))
            retained.preserveRawEntrySource(RawEntrySourceSnapshot(raw))
            try context.save()
            let deleting = try session(store, selecting: [deleted.id])
            let request = try deleting.prepareDeletion(in: store)
            #expect(try deleting.delete(confirmationID: request.id, in: store) == 1)
            return (bank.id, retained.id, raw.id, deleted.id)
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                #expect(try ids(reopened) == [saved.1])
                #expect(try FinancialLedgerReader.load(in: reopened).balances[saved.0] == 9600)
                let summary = try FinancialSummaryReader.load(in: reopened, period: .day, containing: day)
                #expect(summary.expenseCents == 300)
                #expect(summary.expenseTransactionCount == 1)
                let raws = try writer(reopened).fetch(FetchDescriptor<RawEntry>())
                #expect(raws.count == 1)
                let raw = try #require(raws.first)
                #expect(raw.id == saved.2)
                #expect(raw.originalText == "原文和历史交易身份应保留")
                #expect(raw.createdAt == day)
                #expect(raw.status == .succeeded)
                #expect(raw.linkedTransactionIDs == [saved.3, saved.1])
                #expect(try find(saved.1, in: writer(reopened)).rawEntrySource == RawEntrySourceSnapshot(raw))
            }
        }
    }

    private func seedCandidate(in store: ModelContainer, text: String, count: Int = 1) throws -> PendingCandidateSnapshot {
        let context = writer(store)
        let raw = RawEntry(originalText: text, createdAt: day, status: .needsReview)
        let candidates = (0..<count).map { _ in
            ParsedTransactionCandidate(id: UUID(), transactionDate: day,
                type: .personalExpense, category: .meal, transactionDescription: text,
                actualAmountCents: -580, amountBasis: .sgd, paymentMethod: nil, movements: [],
                merchantOrLocation: nil, notes: "保留候选备注", sourceExcerpt: text, ambiguities: [])
        }
        let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(raw),
                                          candidates: candidates, ambiguities: [])
        context.insert(raw)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: day))
        for (position, candidate) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                sourceRawEntryID: raw.id, position: position))
        }
        try context.save()
        return try #require(try PendingCandidateReader.load(sourceID: raw.id, in: store))
    }

    @Test func selectedPublishedTransactionLeavesSourcesSiblingAndPendingCandidatesIntact() throws {
        let store = try container()
        let approvedSource = try seedCandidate(in: store, text: "一条来源批准两笔", count: 2)
        let pending = try seedCandidate(in: store, text: "另一来源仍待确认")
        let review = CandidateReviewStore()
        let approval = try review.prepareApproval(groupID: approvedSource.id,
            expectedRevision: approvedSource.revision, in: store)
        let published = try review.approve(approval, in: store)
        #expect(published.transactionIDs.count == 2)
        let before = writer(store)
        let beforeRaw = try #require(try before.fetch(FetchDescriptor<RawEntry>())
            .first { $0.id == approvedSource.source.id })
        let updatedAt = beforeRaw.updatedAt
        let beforeGroup = try #require(try before.fetch(FetchDescriptor<PendingCandidateGroup>())
            .first { $0.id == approvedSource.id })
        let receipt = (beforeGroup.approvalID, beforeGroup.approvedAt, beforeGroup.revision)
        let deleting = try session(store, selecting: [published.transactionIDs[0]])
        let request = try deleting.prepareDeletion(in: store)
        #expect(try deleting.delete(confirmationID: request.id, in: store) == 1)
        #expect(try ids(store) == [published.transactionIDs[1]])
        let context = writer(store)
        let raws = try context.fetch(FetchDescriptor<RawEntry>())
        #expect(raws.count == 2)
        let raw = try #require(raws.first { $0.id == approvedSource.source.id })
        #expect(raw.originalText == approvedSource.source.originalText)
        #expect(raw.createdAt == approvedSource.source.createdAt)
        #expect(raw.updatedAt == updatedAt)
        #expect(raw.status == .succeeded)
        #expect(raw.linkedTransactionIDs == published.transactionIDs)
        let sibling = try find(published.transactionIDs[1], in: context)
        #expect(sibling.rawEntrySource == approvedSource.source)
        #expect(sibling.actualAmountCents == -580)
        let group = try #require(try context.fetch(FetchDescriptor<PendingCandidateGroup>())
            .first { $0.id == approvedSource.id })
        #expect(group.hasValidCompletionReceipt)
        #expect(group.approvalID == receipt.0)
        #expect(group.approvedAt == receipt.1)
        #expect(group.revision == receipt.2)
        #expect(group.postedTransactionIDs == published.transactionIDs)
        let untouched = try #require(try PendingCandidateReader.load(sourceID: pending.source.id, in: store))
        #expect(untouched.id == pending.id)
        #expect(untouched.revision == pending.revision)
        #expect(untouched.candidates.map(\.id) == pending.candidates.map(\.id))
        #expect(untouched.candidates.first?.transactionDescription == "另一来源仍待确认")
        #expect(untouched.candidates.first?.actualAmountCents == -580)
        #expect(untouched.candidates.first?.notes == "保留候选备注")
        #expect(untouched.candidates.first?.transactionDate == day)
        #expect(untouched.source == pending.source)
        #expect(!untouched.isCompleted)
        #expect(try context.fetch(FetchDescriptor<PendingTransactionCandidate>()).count == 3)
        let replay = try CandidateReviewStore().approve(approval, in: store)
        #expect(replay.wasAlreadyCompleted)
        #expect(replay.transactionIDs == published.transactionIDs)
        #expect(try ids(store) == [published.transactionIDs[1]])
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: day).expenseCents == 580)
    }
}
