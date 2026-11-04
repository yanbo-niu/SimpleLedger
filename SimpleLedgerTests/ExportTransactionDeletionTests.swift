import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Destructive operations run only against test-owned stores. Expected amounts
/// below are independent acceptance values, never derived from the deleter.
@MainActor
struct ExportTransactionDeletionTests {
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
            transactionDescription: "Stage26 保留精确原文", amountCents: 580,
            originalInput: "本轮导出不包含的原表单", createdAt: day)
        try record.setFinancials(.init(actualAmountCents: actual, movements: movements,
                                      paymentMethod: payment), state: .approved)
        return record
    }

    private func seed(_ store: ModelContainer, count: Int = 2) throws -> [UUID] {
        let context = writer(store)
        let rows = try (0..<count).map { _ in try row() }
        for record in rows { context.insert(record) }
        try context.save()
        return rows.map(\.id)
    }

    private func snapshot(_ store: ModelContainer) throws -> LedgerCSVSnapshot {
        try LedgerCSVExporter.generate(in: store, startDate: day, endDate: day)
    }

    private func ids(_ store: ModelContainer) throws -> Set<UUID> {
        let context = writer(store)
        return Set(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).map(\.id))
    }

    private func find(_ id: UUID, in context: ModelContext) throws -> LedgerTransaction {
        try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor).first { $0.id == id })
    }

    private func prepare(_ session: ExportDeletionSession, in store: ModelContainer) throws -> ExportDeletionConfirmation {
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        return try session.prepareDeletion(in: store)
    }

    @Test func generatedFileAndSystemCompletionNeverAuthorizeDeletion() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        #expect(session.phase == .exporting)
        #expect(!session.fileSavedConfirmed)
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        session.setFileSavedConfirmed(true) // Cannot attest before completed export.
        #expect(!session.fileSavedConfirmed)
        session.exportCompleted()
        #expect(session.phase == .exported)
        #expect(!session.fileSavedConfirmed)
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: UUID(), in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func savedFileAttestationStillRequiresExactDestructiveConfirmation() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: UUID(), in: store)
        }
        let request = try session.prepareDeletion(in: store)
        #expect(request.count == 2)
        #expect(request.missingCount == 0)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: UUID(), in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func exportCancellationAndLateSuccessKeepAllData() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        session.cancel() // Used by both native failure and cancellation paths.
        session.exportCompleted() // Late success must not revive authority.
        session.setFileSavedConfirmed(true)
        #expect(session.phase == .finished)
        #expect(!session.fileSavedConfirmed)
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        #expect(try ids(store) == Set(original))
    }

    @Test func keepingTransactionsAfterExportInvalidatesFurtherCallbacks() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        session.exportCompleted()
        session.cancel()
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        #expect(try ids(store) == Set(original))
    }

    @Test func cancelingDestructiveConfirmationRequiresBothConfirmationsAgain() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        session.cancelConfirmation()
        #expect(session.phase == .exported)
        #expect(!session.fileSavedConfirmed)
        #expect(session.confirmation == nil)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        session.setFileSavedConfirmed(true)
        let next = try session.prepareDeletion(in: store)
        #expect(next.id != request.id)
        #expect(try ids(store) == Set(original))
    }

    @Test func uncheckingSavedFileRevokesPreparedDestructiveRequest() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        session.setFileSavedConfirmed(false)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func abandonedExportCannotUseNewSessionsConfirmation() throws {
        let store = try container(), original = try seed(store)
        let old = ExportDeletionSession(snapshot: try snapshot(store))
        let obsoleteRequest = try prepare(old, in: store)
        old.cancel() // Navigation away, changed range, or explicitly new export.
        let new = ExportDeletionSession(snapshot: try snapshot(store))
        let newRequest = try prepare(new, in: store)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try old.delete(confirmationID: obsoleteRequest.id, in: store)
        }
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try new.delete(confirmationID: obsoleteRequest.id, in: store)
        }
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try old.delete(confirmationID: newRequest.id, in: store)
        }
        #expect(try ids(store) == Set(original))
    }

    @Test func newTransactionsInsideAndOutsideDateRangeAreNeverSelected() throws {
        let store = try container(), original = try seed(store)
        let exported = try snapshot(store)
        let session = ExportDeletionSession(snapshot: exported)
        let request = try prepare(session, in: store)
        let context = writer(store)
        let addedToday = try row(-777)
        let addedElsewhere = try row(-999, on: day.addingTimeInterval(86_400))
        context.insert(addedToday)
        context.insert(addedElsewhere)
        try context.save()
        let result = try session.delete(confirmationID: request.id, in: store)
        #expect(result == ExportDeletionResult(deletedCount: 2, missingCount: 0))
        #expect(Set(exported.transactionIDs) == Set(original))
        #expect(try ids(store) == [addedToday.id, addedElsewhere.id])
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: day).expenseCents == 777)
    }

    @Test func missingRecordsBeforeConfirmationAreCountedAndSafelySkipped() throws {
        let store = try container(), original = try seed(store, count: 3)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        #expect(try TransactionEditor().delete(id: original[0], in: store))
        let request = try prepare(session, in: store)
        #expect(request.count == 2)
        #expect(request.missingCount == 1)
        let result = try session.delete(confirmationID: request.id, in: store)
        #expect(result == ExportDeletionResult(deletedCount: 2, missingCount: 1))
        #expect(try ids(store).isEmpty)
    }

    @Test func allMissingExportedRecordsNeverSaveOrRecreateAnything() throws {
        let store = try container(), original = try seed(store)
        let exported = try snapshot(store)
        for id in original { #expect(try TransactionEditor().delete(id: id, in: store)) }
        var saves = 0
        let session = ExportDeletionSession(snapshot: exported) { _ in saves += 1 }
        let request = try prepare(session, in: store)
        #expect(request.count == 0)
        #expect(request.missingCount == 2)
        let result = try session.delete(confirmationID: request.id, in: store)
        #expect(result == ExportDeletionResult(deletedCount: 0, missingCount: 2))
        #expect(saves == 0)
        #expect(try ids(store).isEmpty)
    }

    @Test func emptyExportCannotDeleteLaterAddition() throws {
        let store = try container()
        var saves = 0
        let session = ExportDeletionSession(snapshot: try snapshot(store)) { _ in saves += 1 }
        let request = try prepare(session, in: store)
        let later = try seed(store, count: 1)
        let result = try session.delete(confirmationID: request.id, in: store)
        #expect(result == ExportDeletionResult(deletedCount: 0, missingCount: 0))
        #expect(saves == 0)
        #expect(try ids(store) == Set(later))
    }

    @Test func disappearanceAfterDisplayedCountStopsWholeBatch() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        #expect(request.count == 2)
        #expect(try TransactionEditor().delete(id: original[0], in: store))
        #expect(throws: ExportDeletionError.recordsChanged) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == [original[1]])
        #expect(session.phase == .finished)
    }

    @Test func unexportedMetadataEditsWithoutModifiedAtChangeBlockWholeBatch() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let context = writer(store)
        let edited = try find(original[0], in: context)
        let unchangedTimestamp = edited.modifiedAt
        // Source relationship writes intentionally do not update modifiedAt.
        edited.preserveRawEntrySource(.init(id: UUID(), originalText: "新来源全文", createdAt: day))
        try context.save()
        #expect(edited.modifiedAt == unchangedTimestamp)
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        #expect(throws: ExportDeletionError.recordsChanged) { try session.prepareDeletion(in: store) }
        #expect(try ids(store) == Set(original))
    }

    @Test func editsAfterFinalPreviewAreRevalidatedBeforeAnyDeletion() throws {
        let store = try container(), original = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        let context = writer(store)
        let edited = try find(original[1], in: context)
        edited.notes = "已保存文件里没有的新备注"
        try edited.setFinancials(.init(actualAmountCents: -850, movements: [], paymentMethod: .rmb), state: .approved)
        try context.save()
        #expect(throws: ExportDeletionError.recordsChanged) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: day).expenseCents == 1430)
    }

    @Test func duplicateAndReentrantDestructiveCallsSaveExactlyOnce() throws {
        let store = try container()
        _ = try seed(store)
        var saves = 0
        var session: ExportDeletionSession!
        var requestID: UUID!
        session = ExportDeletionSession(snapshot: try snapshot(store)) { context in
            saves += 1
            #expect(throws: ExportDeletionError.confirmationRequired) {
                try session.delete(confirmationID: requestID, in: store)
            }
            try context.save()
        }
        let request = try prepare(session, in: store)
        requestID = request.id
        #expect(try session.delete(confirmationID: request.id, in: store).deletedCount == 2)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: request.id, in: store)
        }
        session.exportCompleted()
        session.setFileSavedConfirmed(true)
        #expect(throws: ExportDeletionError.confirmationRequired) { try session.prepareDeletion(in: store) }
        #expect(saves == 1)
        #expect(try ids(store).isEmpty)
        session = nil // Release the test-only reentrant closure cycle.
    }

    @Test func failedAtomicSaveKeepsEveryRecordAndOtherContextsDrafts() throws {
        let store = try container(), original = try seed(store, count: 3)
        let before = try FinancialLedgerReader.load(in: store)
        let exported = try snapshot(store)
        let other = writer(store)
        let edited = try find(original[0], in: other)
        edited.notes = "另一页面尚未保存的草稿"
        let newDraft = try row(-900)
        other.insert(newDraft)
        var saves = 0
        let session = ExportDeletionSession(snapshot: exported) { context in
            saves += 1
            #expect(context.deletedModelsArray.count == 3)
            throw InjectedFailure.save
        }
        let request = try prepare(session, in: store)
        #expect(throws: ExportDeletionError.persistenceUncertain) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(original))
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try find(original[0], in: writer(store)).notes == nil)
        #expect(edited.notes == "另一页面尚未保存的草稿")
        #expect(other.hasChanges)
        #expect(other.insertedModelsArray.contains { ($0 as? LedgerTransaction)?.id == newDraft.id })
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(saves == 1)
    }

    @Test func commitThenLostReturnRecognizesDurableDeletionAndCannotRepeat() throws {
        let store = try container()
        _ = try seed(store)
        var saves = 0
        let session = ExportDeletionSession(snapshot: try snapshot(store)) { context in
            saves += 1
            try context.save()
            throw InjectedFailure.save
        }
        let request = try prepare(session, in: store)
        let result = try session.delete(confirmationID: request.id, in: store)
        #expect(result == ExportDeletionResult(deletedCount: 2, missingCount: 0))
        #expect(try ids(store).isEmpty)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(saves == 1)
    }

    @Test func deletingOffsettingMovementCannotOverflowRemainingBalance() throws {
        let store = try container(), context = writer(store)
        let account = SGDAccount(name: "极值账户", type: .bank, initialBalanceCents: .max)
        context.insert(account)
        let offset = try row(0, movements: [.init(accountID: account.id, deltaCents: -1)], payment: .sgdAccount)
        let retained = try row(0, on: day.addingTimeInterval(-86_400),
            movements: [.init(accountID: account.id, deltaCents: 1)], payment: .sgdAccount)
        context.insert(offset)
        context.insert(retained)
        try context.save()
        #expect(try FinancialLedgerReader.load(in: store).balances[account.id] == Int64.max)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        #expect(request.count == 1)
        #expect(throws: ExportDeletionError.calculationFailed) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == [offset.id, retained.id])
        #expect(try FinancialLedgerReader.load(in: store).balances[account.id] == Int64.max)
    }

    @Test func remainingInvalidAccountReferencesAbortBeforeMutation() throws {
        let store = try container(), context = writer(store)
        let exported = try seed(store)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let broken = try row(0, on: day.addingTimeInterval(86_400),
            movements: [.init(accountID: UUID(), deltaCents: 1)], payment: .sgdAccount)
        context.insert(broken)
        try context.save()
        let request = try prepare(session, in: store)
        #expect(throws: ExportDeletionError.calculationFailed) {
            try session.delete(confirmationID: request.id, in: store)
        }
        #expect(try ids(store) == Set(exported + [broken.id]))
    }

    @Test func dualAccountAndIndependentActualAmountsRecalculateFromRemainingLedger() throws {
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
        for record in [partial, transfer, rmb, unspecified] { context.insert(record) }
        try context.save()
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        // Added after export, same date: must remain and be the sole post-delete influence.
        let retained = try row(-300, movements: [.init(accountID: bank.id, deltaCents: -400)], payment: .sgdAccount)
        context.insert(retained)
        try context.save()
        let before = try FinancialLedgerReader.load(in: store)
        #expect(before.balances == [bank.id: 7100, cash.id: 2500])
        #expect(before.expenseCents == 2300)
        let request = try prepare(session, in: store)
        #expect(request.count == 4)
        _ = try session.delete(confirmationID: request.id, in: store)
        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.balances == [bank.id: 9600, cash.id: 2000])
        #expect(after.expenseCents == 300)
        #expect(after.incomeCents == 0)
        #expect(after.netCents == -300)
        for period in FinancialSummaryPeriod.allCases {
            let summary = try FinancialSummaryReader.load(in: store, period: period, containing: day)
            #expect(summary.expenseCents == 300)
            #expect(summary.expenseTransactionCount == 1)
        }
        let accounts = try writer(store).fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.first { $0.id == bank.id }?.initialBalanceCents == 10_000)
        #expect(accounts.first { $0.id == cash.id }?.initialBalanceCents == 2_000)
        #expect(try ids(store) == [retained.id])
    }

    @Test func restartDiscardsBothUnfinishedConfirmationsAndDoesNotDelete() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("unfinished-export.store")
        let saved: ([UUID], LedgerCSVSnapshot, UUID) = try autoreleasepool {
            let store = try container(at: url), original = try seed(store)
            let exported = try snapshot(store)
            let session = ExportDeletionSession(snapshot: exported)
            let request = try prepare(session, in: store)
            return (original, exported, request.id)
        }
        let reopened = try container(at: url)
        #expect(try ids(reopened) == Set(saved.0))
        // Even if bytes survive elsewhere, a new session never restores authority.
        let restarted = ExportDeletionSession(snapshot: saved.1)
        #expect(restarted.phase == .exporting)
        #expect(!restarted.fileSavedConfirmed)
        #expect(restarted.confirmation == nil)
        #expect(throws: ExportDeletionError.confirmationRequired) {
            try restarted.delete(confirmationID: saved.2, in: reopened)
        }
        restarted.exportCompleted()
        #expect(throws: ExportDeletionError.confirmationRequired) { try restarted.prepareDeletion(in: reopened) }
        #expect(try ids(reopened) == Set(saved.0))
    }

    @Test func committedDeletionAndRecalculatedBalancesSurviveTwoDiskReopens() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("deleted-export.store")
        let saved: (UUID, UUID, UUID) = try autoreleasepool {
            let store = try container(at: url), context = writer(store)
            let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10_000)
            context.insert(bank)
            let exported = try row(-1000, movements: [.init(accountID: bank.id, deltaCents: -2000)], payment: .sgdAccount)
            let retained = try row(-300, on: day.addingTimeInterval(-86_400),
                movements: [.init(accountID: bank.id, deltaCents: -400)], payment: .sgdAccount)
            context.insert(exported)
            context.insert(retained)
            let raw = RawEntry(originalText: "原始记录必须保留", createdAt: day,
                               status: .succeeded, linkedTransactionIDs: [exported.id])
            context.insert(raw)
            try context.save()
            let session = ExportDeletionSession(snapshot: try snapshot(store))
            let request = try prepare(session, in: store)
            _ = try session.delete(confirmationID: request.id, in: store)
            return (bank.id, retained.id, raw.id)
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                #expect(try ids(reopened) == [saved.1])
                #expect(try FinancialLedgerReader.load(in: reopened).balances[saved.0] == 9600)
                #expect(try FinancialSummaryReader.load(in: reopened, period: .day, containing: day).expenseCents == 0)
                let raws = try writer(reopened).fetch(FetchDescriptor<RawEntry>())
                #expect(raws.count == 1)
                #expect(raws.first?.id == saved.2)
                #expect(raws.first?.originalText == "原始记录必须保留")
                #expect(raws.first?.linkedTransactionIDs.count == 1)
            }
        }
    }

    private func seedCandidate(in store: ModelContainer, text: String) throws -> PendingCandidateSnapshot {
        let context = writer(store)
        let raw = RawEntry(originalText: text, createdAt: day, status: .needsReview)
        let source = RawEntrySourceSnapshot(raw)
        let candidate = ParsedTransactionCandidate(id: UUID(), transactionDate: day,
            type: .personalExpense, category: .meal, transactionDescription: text,
            actualAmountCents: -580, amountBasis: .sgd, paymentMethod: nil, movements: [],
            merchantOrLocation: nil, notes: "保留候选备注", sourceExcerpt: text, ambiguities: [])
        let parsed = ParsedCandidateGroup(id: UUID(), source: source, candidates: [candidate], ambiguities: [])
        context.insert(raw)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: day))
        context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
            sourceRawEntryID: raw.id, position: 0))
        try context.save()
        return try #require(try PendingCandidateReader.load(sourceID: raw.id, in: store))
    }

    @Test func originalsPendingCandidatesAndApprovalReceiptsSurviveDeletionWithoutRepublishing() throws {
        let store = try container()
        let approvedSource = try seedCandidate(in: store, text: "已批准来源")
        let pending = try seedCandidate(in: store, text: "尚待确认的另一来源")
        let review = CandidateReviewStore()
        let approval = try review.prepareApproval(groupID: approvedSource.id,
            expectedRevision: approvedSource.revision, in: store)
        let published = try review.approve(approval, in: store)
        let beforeContext = writer(store)
        let beforeRaw = try #require(try beforeContext.fetch(FetchDescriptor<RawEntry>())
            .first { $0.id == approvedSource.source.id })
        let beforeUpdatedAt = beforeRaw.updatedAt
        let beforeGroup = try #require(try beforeContext.fetch(FetchDescriptor<PendingCandidateGroup>())
            .first { $0.id == approvedSource.id })
        let receipt = (beforeGroup.approvalID, beforeGroup.approvedAt, beforeGroup.revision)
        let session = ExportDeletionSession(snapshot: try snapshot(store))
        let request = try prepare(session, in: store)
        #expect(request.count == 1)
        _ = try session.delete(confirmationID: request.id, in: store)
        #expect(try ids(store).isEmpty)
        let context = writer(store)
        let raws = try context.fetch(FetchDescriptor<RawEntry>())
        #expect(raws.count == 2)
        let raw = try #require(raws.first { $0.id == approvedSource.source.id })
        #expect(raw.originalText == approvedSource.source.originalText)
        #expect(raw.createdAt == approvedSource.source.createdAt)
        #expect(raw.updatedAt == beforeUpdatedAt)
        #expect(raw.status == .succeeded)
        #expect(raw.linkedTransactionIDs == published.transactionIDs)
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
        #expect(untouched.candidates.first?.transactionDescription == "尚待确认的另一来源")
        #expect(untouched.candidates.first?.actualAmountCents == -580)
        #expect(untouched.candidates.first?.notes == "保留候选备注")
        #expect(untouched.candidates.first?.transactionDate == day)
        #expect(untouched.source == pending.source)
        #expect(!untouched.isCompleted)
        #expect(try context.fetch(FetchDescriptor<PendingTransactionCandidate>()).count == 2)
        let replay = try CandidateReviewStore().approve(approval, in: store)
        #expect(replay.wasAlreadyCompleted)
        #expect(replay.transactionIDs == published.transactionIDs)
        #expect(try ids(store).isEmpty)
    }
}
