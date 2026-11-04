import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// All records are test-owned. The independent expected balances below are the
/// acceptance contract, not values derived from the approval implementation.
@MainActor
struct CandidateApprovalTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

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

    private func row(source: RawEntrySourceSnapshot, date: Date? = nil,
                     type: TransactionType? = .personalExpense, category: TransactionCategory? = .meal,
                     actual: Int64? = -580, payment: PaymentMethod? = nil,
                     movements: [ParsedAccountMovement] = [], ambiguities: [String] = [],
                     description: String = "午饭候选", basis: CandidateAmountBasis = .sgd) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(id: UUID(), transactionDate: date ?? ParsingContract.calendar.startOfDay(for: created),
            type: type, category: category, transactionDescription: description,
            actualAmountCents: actual, amountBasis: basis, paymentMethod: payment,
            movements: movements, merchantOrLocation: "原商家", notes: "原备注",
            sourceExcerpt: source.originalText, ambiguities: ambiguities)
    }

    @discardableResult
    private func seed(in store: ModelContainer, ambiguities: [String] = [],
                      rows: ((RawEntrySourceSnapshot) -> [ParsedTransactionCandidate])? = nil) throws -> PendingCandidateSnapshot {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "  今天午饭5.8，饮料2元。\n所有来源文字保留。  ",
                              createdAt: created, status: .needsReview)
        let snapshot = RawEntrySourceSnapshot(source)
        let parsed = ParsedCandidateGroup(id: UUID(), source: snapshot,
            candidates: rows?(snapshot) ?? [row(source: snapshot)], ambiguities: ambiguities)
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created.addingTimeInterval(120)))
        for (index, candidate) in parsed.candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                sourceRawEntryID: source.id, position: index))
        }
        try context.save()
        return try load(snapshot.id, in: store)
    }

    private func load(_ sourceID: UUID, in store: ModelContainer) throws -> PendingCandidateSnapshot {
        try #require(try PendingCandidateReader.load(sourceID: sourceID, in: store))
    }

    private func transactions(in store: ModelContainer) throws -> [LedgerTransaction] {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    private func raw(_ sourceID: UUID, in store: ModelContainer) throws -> RawEntry {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == sourceID })
    }

    private func addAccounts(in store: ModelContainer) throws -> (UUID, UUID) {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let bank = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10_000)
        let cash = SGDAccount(name: "现金", type: .cash, initialBalanceCents: 0)
        context.insert(bank)
        context.insert(cash)
        try context.save()
        return (bank.id, cash.id)
    }

    private func approve(_ snapshot: PendingCandidateSnapshot, in store: ModelContainer) throws -> CandidateApprovalResult {
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: store)
        return try service.approve(request, in: store)
    }

    @Test func candidateEditsPreserveIdentityProvenanceAndAllFieldsAfterDiskReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("edited-candidates.store")
        let changedDate = ParsingContract.calendar.startOfDay(for: created.addingTimeInterval(-86_400))
        let saved: (UUID, UUID, UUID, UUID, Int) = try autoreleasepool {
            let store = try container(at: url)
            let (_, cashID) = try addAccounts(in: store)
            let original = try seed(in: store)
            var draft = CandidateEditDraft(candidate: try #require(original.candidates.first))
            draft.date = changedDate
            draft.description = "修改后的部分承担"
            draft.category = .transport
            draft.actualAmountText = "-10.00"
            draft.paymentMethod = .sgdAccount
            draft.movementDrafts = [ManualMovementDraft(accountID: cashID, amountText: "-20.00")]
            draft.merchantOrLocation = "修改后的商家"
            draft.notes = "只承担一半"
            try CandidateReviewStore().saveCandidate(groupID: original.id, expectedRevision: original.revision,
                                                     draft: draft, in: store)
            let edited = try load(original.source.id, in: store)
            #expect(edited.revision > original.revision)
            #expect(try transactions(in: store).isEmpty)
            #expect(try FinancialLedgerReader.load(in: store).balances[cashID] == 0)
            return (original.source.id, original.id, draft.id, cashID, edited.revision)
        }
        let reopened = try container(at: url)
        let result = try load(saved.0, in: reopened)
        let candidate = try #require(result.candidates.first)
        #expect(result.id == saved.1)
        #expect(result.revision == saved.4)
        #expect(!result.isCompleted)
        #expect(result.postedTransactionIDs.isEmpty)
        #expect(candidate.id == saved.2)
        #expect(candidate.transactionDate == changedDate)
        #expect(candidate.transactionDescription == "修改后的部分承担")
        #expect(candidate.category == .transport)
        #expect(candidate.actualAmountCents == -1000)
        #expect(candidate.paymentMethod == .sgdAccount)
        #expect(candidate.movements == [ParsedAccountMovement(accountID: saved.3, deltaCents: -2000)])
        #expect(candidate.merchantOrLocation == "修改后的商家")
        #expect(candidate.notes == "只承担一半")
        #expect(candidate.sourceExcerpt == result.source.originalText)
        #expect(result.source.createdAt == created)
        #expect(try raw(saved.0, in: reopened).createdAt == created)
        #expect(try raw(saved.0, in: reopened).originalText == result.source.originalText)
        #expect(try transactions(in: reopened).isEmpty)
    }

    @Test func discardedDraftAndCanceledApprovalDoNotChangeAnyPersistentOrFinancialState() throws {
        let store = try container()
        let (bankID, _) = try addAccounts(in: store)
        let original = try seed(in: store, rows: { source in
            [row(source: source, payment: .sgdAccount,
                 movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -580)])]
        })
        let before = try FinancialLedgerReader.load(in: store)
        var draft = CandidateEditDraft(candidate: try #require(original.candidates.first))
        draft.description = "未保存的输入"
        draft.actualAmountText = "-999.00"
        // Preparing a confirmation does not grant approval. Discard both values.
        _ = try CandidateReviewStore().prepareApproval(groupID: original.id,
            expectedRevision: original.revision, in: store)
        let reread = try load(original.source.id, in: store)
        #expect(reread.revision == original.revision)
        #expect(reread.candidates.first?.transactionDescription == "午饭候选")
        #expect(reread.candidates.first?.actualAmountCents == -580)
        #expect(!reread.isCompleted)
        #expect(try raw(original.source.id, in: store).status == .needsReview)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func deletionAndManualAdditionOnlyChangeRequestedCandidatesAndPersistAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("candidate-add-delete.store")
        let ids: (UUID, UUID, UUID) = try autoreleasepool {
            let store = try container(at: url)
            let original = try seed(in: store, rows: { source in
                [row(source: source, description: "保留第一笔"), row(source: source, description: "删除错误项")]
            })
            let service = CandidateReviewStore()
            let kept = try #require(original.candidates.first)
            let removed = try #require(original.candidates.last)
            try service.removeCandidate(groupID: original.id, expectedRevision: original.revision,
                                        candidateID: removed.id, in: store)
            let deleted = try load(original.source.id, in: store)
            #expect(deleted.candidates.map(\.id) == [kept.id])
            var addition = CandidateEditDraft(source: original.source)
            addition.date = ParsingContract.calendar.startOfDay(for: created)
            addition.type = .personalIncome
            addition.category = .otherIncome
            addition.description = "手动补充退款"
            addition.actualAmountText = "20.00"
            try service.saveCandidate(groupID: original.id, expectedRevision: deleted.revision,
                                      draft: addition, in: store)
            let added = try load(original.source.id, in: store)
            #expect(added.candidates.map(\.id) == [kept.id, addition.id])
            #expect(try transactions(in: store).isEmpty)
            return (original.source.id, kept.id, addition.id)
        }
        let reopened = try container(at: url)
        let result = try load(ids.0, in: reopened)
        #expect(result.candidates.map(\.id) == [ids.1, ids.2])
        #expect(result.candidates.last?.actualAmountCents == 2000)
        #expect(result.candidates.last?.category == .otherIncome)
        #expect(result.candidates.last?.transactionDescription == "手动补充退款")
        #expect(!result.isCompleted)
        #expect(try transactions(in: reopened).isEmpty)
    }

    @Test func staleEditorCannotOverwriteNewerEditDeleteAnotherRevisionOrApproveOldGroup() throws {
        let store = try container()
        let original = try seed(in: store)
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        var first = CandidateEditDraft(candidate: try #require(original.candidates.first))
        first.actualAmountText = "-8.50"
        try service.saveCandidate(groupID: original.id, expectedRevision: original.revision, draft: first, in: store)
        var stale = first
        stale.actualAmountText = "-99.00"
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().saveCandidate(groupID: original.id,
                expectedRevision: original.revision, draft: stale, in: store)
        }
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().removeCandidate(groupID: original.id,
                expectedRevision: original.revision, candidateID: first.id, in: store)
        }
        #expect(throws: (any Error).self) { try service.approve(request, in: store) }
        #expect(try load(original.source.id, in: store).candidates.first?.actualAmountCents == -850)
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func editingOrDeletingCandidateFromAnotherGroupIsRejected() throws {
        let store = try container()
        let first = try seed(in: store)
        let second = try seed(in: store)
        let foreign = try #require(second.candidates.first)
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().saveCandidate(groupID: first.id, expectedRevision: first.revision,
                                                     draft: CandidateEditDraft(candidate: foreign), in: store)
        }
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().removeCandidate(groupID: first.id, expectedRevision: first.revision,
                                                       candidateID: foreign.id, in: store)
        }
        #expect(try load(first.source.id, in: store).candidates.map(\.id) == first.candidates.map(\.id))
        #expect(try load(second.source.id, in: store).candidates.map(\.id) == second.candidates.map(\.id))
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func candidateAndGroupQuestionsRequireExplicitResolutionAndMissingValuesStillBlockApproval() throws {
        let store = try container()
        let original = try seed(in: store, ambiguities: ["这段还有遗漏吗？"], rows: { source in
            [row(source: source, actual: nil, payment: .rmb,
                 ambiguities: ["仅有人民币金额，请提供 SGD 等值"], basis: .missingSGDEquivalent)]
        })
        let service = CandidateReviewStore()
        #expect(throws: (any Error).self) {
            try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        }
        var draft = CandidateEditDraft(candidate: try #require(original.candidates.first))
        draft.actualAmountText = "-8.00"
        try service.saveCandidate(groupID: original.id, expectedRevision: original.revision, draft: draft, in: store)
        var current = try load(original.source.id, in: store)
        #expect(!current.candidates[0].ambiguities.isEmpty)
        #expect(throws: (any Error).self) {
            try service.prepareApproval(groupID: original.id, expectedRevision: current.revision, in: store)
        }
        draft = CandidateEditDraft(candidate: current.candidates[0])
        draft.resolvesAmbiguities = true
        try service.saveCandidate(groupID: original.id, expectedRevision: current.revision, draft: draft, in: store)
        current = try load(original.source.id, in: store)
        #expect(current.candidates[0].ambiguities.isEmpty)
        #expect(throws: (any Error).self) {
            try service.prepareApproval(groupID: original.id, expectedRevision: current.revision, in: store)
        }
        try service.resolveGroupAmbiguities(groupID: original.id, expectedRevision: current.revision, in: store)
        current = try load(original.source.id, in: store)
        #expect(current.ambiguities.isEmpty)
        let result = try approve(current, in: store)
        #expect(result.transactionIDs.count == 1)
        let transaction = try #require(try transactions(in: store).first)
        #expect(transaction.actualAmountCents == -800)
        #expect(transaction.paymentMethod == .rmb)
        #expect(try transaction.readFinancials().movements.isEmpty)
    }

    @Test func clearingQuestionsCannotInventMissingSGDAmountOrUnknownDate() throws {
        let store = try container()
        let original = try seed(in: store, rows: { source in
            [row(source: source, actual: nil, ambiguities: ["金额未知"], basis: .unknown)]
        })
        var draft = CandidateEditDraft(candidate: try #require(original.candidates.first))
        draft.date = nil
        draft.resolvesAmbiguities = true
        try CandidateReviewStore().saveCandidate(groupID: original.id,
            expectedRevision: original.revision, draft: draft, in: store)
        let saved = try load(original.source.id, in: store)
        #expect(saved.candidates[0].actualAmountCents == nil)
        #expect(saved.candidates[0].transactionDate == nil)
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().prepareApproval(groupID: saved.id, expectedRevision: saved.revision, in: store)
        }
        #expect(try transactions(in: store).isEmpty)
        #expect(try raw(saved.source.id, in: store).status == .needsReview)
    }

    @Test func invalidFinalRowsRejectWholeGroupEvenWhenEarlierCandidateIsValid() throws {
        let store = try container()
        let (bankID, cashID) = try addAccounts(in: store)
        let source = RawEntrySourceSnapshot(id: UUID(), originalText: "校验原文", createdAt: created)
        let invalid = [
            row(source: source, type: nil),
            row(source: source, category: nil),
            row(source: source, actual: nil, basis: .unknown),
            row(source: source, actual: 0),
            row(source: source, actual: Int64.min),
            row(source: source, category: .otherIncome),
            row(source: source, payment: .sgdAccount),
            row(source: source, payment: .sgdAccount, movements: [ParsedAccountMovement(accountID: UUID(), deltaCents: -580)]),
            row(source: source, payment: .sgdAccount, movements: [ParsedAccountMovement(accountID: bankID, deltaCents: nil)]),
            row(source: source, payment: .sgdAccount, movements: [ParsedAccountMovement(accountID: nil, deltaCents: -580)]),
            row(source: source, payment: .sgdAccount, movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -300), ParsedAccountMovement(accountID: bankID, deltaCents: -280)]),
            row(source: source, payment: .rmb, movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -580)], basis: .explicitSGDEquivalent),
            row(source: source, type: .internalTransfer, category: nil, actual: 0, payment: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -500), ParsedAccountMovement(accountID: cashID, deltaCents: 400)]),
            row(source: source, description: "   "),
            row(source: source, ambiguities: ["仍需确认个人承担金额"])
        ]
        for candidate in invalid {
            let group = try seed(in: store, rows: { realSource in
                let bad = ParsedTransactionCandidate(id: candidate.id, transactionDate: candidate.transactionDate,
                    type: candidate.type, category: candidate.category, transactionDescription: candidate.transactionDescription,
                    actualAmountCents: candidate.actualAmountCents, amountBasis: candidate.amountBasis,
                    paymentMethod: candidate.paymentMethod, movements: candidate.movements,
                    merchantOrLocation: candidate.merchantOrLocation, notes: candidate.notes,
                    sourceExcerpt: realSource.originalText, ambiguities: candidate.ambiguities)
                return [row(source: realSource), bad]
            })
            #expect(throws: (any Error).self) { try approve(group, in: store) }
            #expect(try transactions(in: store).isEmpty)
            #expect(try !load(group.source.id, in: store).isCompleted)
            #expect(try raw(group.source.id, in: store).linkedTransactionIDs.isEmpty)
        }
    }

    @Test func saveRejectsInvalidMoneyTextRatherThanRoundingOrSubstitutingZero() throws {
        let store = try container()
        let original = try seed(in: store)
        for text in ["1.001", "1e3", "abc", "92233720368547758.08", "-92233720368547758.09"] {
            var draft = CandidateEditDraft(candidate: original.candidates[0])
            draft.actualAmountText = text
            #expect(throws: (any Error).self) {
                try CandidateReviewStore().saveCandidate(groupID: original.id,
                    expectedRevision: original.revision, draft: draft, in: store)
            }
            #expect(try load(original.source.id, in: store).candidates[0].actualAmountCents == -580)
            #expect(try load(original.source.id, in: store).revision == original.revision)
        }
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func mixedGroupChangesOnlyApprovedFinancialsAndCorrectDateSummaries() throws {
        let store = try container()
        let (bankID, cashID) = try addAccounts(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let existing = LedgerTransaction(transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "已有手动交易", amountCents: 300, originalInput: "保留手动输入", createdAt: created)
        try existing.setFinancials(TransactionFinancials(actualAmountCents: -300,
            movements: [AccountMovement(accountID: bankID, deltaCents: -300)], paymentMethod: .sgdAccount), state: .approved)
        writer.insert(existing)
        try writer.save()
        let original = try seed(in: store, rows: { source in
            [row(source: source, actual: -1000, payment: .sgdAccount,
                 movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -2000)], description: "部分承担"),
             row(source: source, actual: -800, payment: .rmb, description: "人民币等值", basis: .explicitSGDEquivalent),
             row(source: source, actual: -200, description: "未指定账户"),
             row(source: source, type: .internalTransfer, category: nil, actual: 0, payment: .sgdAccount,
                 movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -500), ParsedAccountMovement(accountID: cashID, deltaCents: 500)], description: "取现")]
        })
        let before = try FinancialLedgerReader.load(in: store)
        let tomorrow = created.addingTimeInterval(86_400)
        let beforeYesterday = try FinancialSummaryReader.previousDay(in: store, relativeTo: tomorrow)
        #expect(before.balances == [bankID: 9700, cashID: 0])
        #expect(before.expenseCents == 300)
        #expect(before.incomeCents == 0)
        #expect(beforeYesterday.expenseTransactionCount == 1)
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try FinancialSummaryReader.previousDay(in: store, relativeTo: tomorrow) == beforeYesterday)
        let result = try service.approve(request, in: store)
        #expect(!result.wasAlreadyCompleted)
        #expect(result.transactionIDs.count == 4)
        #expect(Set(result.transactionIDs).count == 4)
        #expect(try transactions(in: store).count == 5)
        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.balances == [bankID: 7200, cashID: 500])
        #expect(after.expenseCents == 2300)
        #expect(after.incomeCents == 0)
        #expect(after.netCents == -2300)
        for period in [FinancialSummaryPeriod.day, .month, .year] {
            let summary = try FinancialSummaryReader.load(in: store, period: period, containing: created)
            #expect(summary.expenseCents == 2300)
            #expect(summary.expenseTransactionCount == 4)
            #expect(summary.incomeCents == 0)
        }
        #expect(try FinancialSummaryReader.previousDay(in: store, relativeTo: tomorrow).expenseCents == 2300)
        let completed = try load(original.source.id, in: store)
        #expect(completed.isCompleted)
        #expect(completed.postedTransactionIDs == result.transactionIDs)
        let entry = try raw(original.source.id, in: store)
        #expect(entry.status == .succeeded)
        #expect(entry.linkedTransactionIDs == result.transactionIDs)
        #expect(entry.createdAt == original.source.createdAt)
        #expect(entry.originalText == original.source.originalText)
        for transaction in try transactions(in: store) where result.transactionIDs.contains(transaction.id) {
            #expect(transaction.rawEntrySource == original.source)
            #expect(transaction.originalInput == original.source.originalText)
            #expect(transaction.aiProcessingStatus == .succeeded)
            #expect(transaction.reviewStatus == .approved)
            #expect(FinancialLedgerReader.isApproved(transaction))
        }
        let history = try #require(try RawEntryHistoryReader.load(in: store).first { $0.id == original.source.id })
        #expect(history.filter == .approved)
        #expect(!history.canTranscribe)
        let old = try #require(try transactions(in: store).first { $0.id == existing.id })
        #expect(old.originalInput == "保留手动输入")
        #expect(old.modifiedAt == created)
        #expect(old.aiProcessingStatus == .notRequested)
    }

    @Test func completeCandidateWithNoOptionalAccountCanBeApproved() throws {
        let store = try container()
        let original = try seed(in: store)
        let result = try approve(original, in: store)
        #expect(result.transactionIDs.count == 1)
        let transaction = try #require(try transactions(in: store).first)
        #expect(transaction.actualAmountCents == -580)
        #expect(try transaction.readFinancials().movements.isEmpty)
        #expect(transaction.paymentMethod == nil)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 580)
    }

    @Test func persistenceFailureRollsBackWholePostingReceiptAndSourceThenExplicitRetryPostsOnce() throws {
        enum Failure: Error { case injected }
        let store = try container()
        let (bankID, _) = try addAccounts(in: store)
        let original = try seed(in: store, rows: { source in
            [row(source: source, payment: .sgdAccount, movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -580)]),
             row(source: source, actual: -200, description: "第二笔")]
        })
        let before = try FinancialLedgerReader.load(in: store)
        let service = CandidateReviewStore(persist: { context in
            #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
            // The save boundary sees the whole group, but other contexts still see no posting.
            #expect(try transactions(in: store).isEmpty)
            throw Failure.injected
        })
        let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        #expect(throws: (any Error).self) { try service.approve(request, in: store) }
        #expect(try transactions(in: store).isEmpty)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        let failed = try load(original.source.id, in: store)
        #expect(!failed.isCompleted)
        #expect(failed.revision == original.revision)
        #expect(failed.postedTransactionIDs.isEmpty)
        #expect(failed.candidates.map(\.id) == original.candidates.map(\.id))
        #expect(try raw(original.source.id, in: store).status == .needsReview)
        #expect(try raw(original.source.id, in: store).linkedTransactionIDs.isEmpty)
        let result = try CandidateReviewStore().approve(request, in: store)
        #expect(result.transactionIDs.count == 2)
        #expect(try transactions(in: store).count == 2)
        #expect(try FinancialLedgerReader.load(in: store).balances[bankID] == 9420)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 780)
    }

    @Test func candidateMutationFailureRollsBackEditsDeletionAdditionAndGroupResolution() throws {
        enum Failure: Error { case injected }
        let store = try container()
        let original = try seed(in: store, ambiguities: ["整组疑问"])
        let service = CandidateReviewStore(persist: { _ in throw Failure.injected })
        var edit = CandidateEditDraft(candidate: original.candidates[0])
        edit.actualAmountText = "-9.00"
        #expect(throws: (any Error).self) {
            try service.saveCandidate(groupID: original.id, expectedRevision: original.revision, draft: edit, in: store)
        }
        #expect(throws: (any Error).self) {
            try service.removeCandidate(groupID: original.id, expectedRevision: original.revision,
                                        candidateID: edit.id, in: store)
        }
        var addition = CandidateEditDraft(source: original.source)
        addition.description = "新候选"
        addition.actualAmountText = "-1.00"
        addition.type = .personalExpense
        addition.category = .meal
        addition.date = created
        #expect(throws: (any Error).self) {
            try service.saveCandidate(groupID: original.id, expectedRevision: original.revision, draft: addition, in: store)
        }
        #expect(throws: (any Error).self) {
            try service.resolveGroupAmbiguities(groupID: original.id, expectedRevision: original.revision, in: store)
        }
        let saved = try load(original.source.id, in: store)
        #expect(saved.revision == original.revision)
        #expect(saved.ambiguities == ["整组疑问"])
        #expect(saved.candidates.map(\.id) == original.candidates.map(\.id))
        #expect(saved.candidates[0].actualAmountCents == -580)
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func approvalDoesNotSaveOrRollbackAnotherContextDrafts() throws {
        let store = try container()
        let original = try seed(in: store)
        let other = ModelContext(store)
        other.autosaveEnabled = false
        other.insert(RawEntry(originalText: "其他页面未提交输入"))
        let unsaved = LedgerTransaction(transactionDate: created, type: .personalExpense,
            category: .meal, transactionDescription: "未提交手动交易", amountCents: 999,
            originalInput: "未提交")
        other.insert(unsaved)
        _ = try approve(original, in: store)
        #expect(other.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        #expect(try transactions(in: store).count == 1)
        #expect(try transactions(in: store).allSatisfy { $0.id != unsaved.id })
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 580)
        other.rollback()
    }

    @Test func approvalReceiptSurvivesDiskReopenAndRepeatedRequestsCannotRecreateDeletedTransactions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("approved.store")
        let saved: (UUID, CandidateApprovalRequest, [UUID]) = try autoreleasepool {
            let store = try container(at: url)
            let original = try seed(in: store, rows: { source in [row(source: source), row(source: source, actual: -200)] })
            let service = CandidateReviewStore()
            let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
            let first = try service.approve(request, in: store)
            let second = try CandidateReviewStore().approve(request, in: store)
            #expect(second.wasAlreadyCompleted)
            #expect(second.transactionIDs == first.transactionIDs)
            #expect(try transactions(in: store).count == 2)
            #expect(try FinancialLedgerReader.load(in: store).expenseCents == 780)
            return (original.source.id, request, first.transactionIDs)
        }
        try autoreleasepool {
            let reopened = try container(at: url)
            let repeated = try CandidateReviewStore().approve(saved.1, in: reopened)
            #expect(repeated.wasAlreadyCompleted)
            #expect(repeated.transactionIDs == saved.2)
            #expect(try load(saved.0, in: reopened).isCompleted)
            _ = try TransactionEditor().delete(id: saved.2[0], in: reopened)
            #expect(try transactions(in: reopened).count == 1)
        }
        let reopened = try container(at: url)
        let result = try CandidateReviewStore().approve(saved.1, in: reopened)
        #expect(result.wasAlreadyCompleted)
        #expect(result.transactionIDs == saved.2)
        #expect(try transactions(in: reopened).count == 1)
        #expect(try transactions(in: reopened).allSatisfy { $0.id != saved.2[0] })
        #expect(try load(saved.0, in: reopened).postedTransactionIDs == saved.2)
        #expect(try raw(saved.0, in: reopened).linkedTransactionIDs == saved.2)
        let history = try #require(try RawEntryHistoryReader.load(in: reopened).first)
        #expect(history.filter == .approved)
        #expect(!history.canTranscribe)
    }

    @Test func completedSourceDeletionKeepsTransactionsSnapshotAndApprovalReceipt() throws {
        let store = try container()
        let original = try seed(in: store)
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        let result = try service.approve(request, in: store)
        let history = try RawEntryHistoryReader.load(in: store)
        let deletion = RawEntryDeletionRequest(records: history, selectedIDs: [original.source.id])
        _ = try RawEntryBatchDeleter().delete(deletion, in: store)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 0)
        #expect(try transactions(in: store).count == 1)
        #expect(try transactions(in: store).first?.rawEntrySource == original.source)
        #expect(try RawEntryRelationships.source(for: result.transactionIDs[0], in: store) == original.source)
        #expect(try load(original.source.id, in: store).isCompleted)
        let repeated = try CandidateReviewStore().approve(request, in: store)
        #expect(repeated.wasAlreadyCompleted)
        #expect(try transactions(in: store).count == 1)
    }

    @Test func emptyGroupNeedsExplicitCompletionAndNeverCreatesZeroAmountTransaction() throws {
        let store = try container()
        let original = try seed(in: store)
        let service = CandidateReviewStore()
        try service.removeCandidate(groupID: original.id, expectedRevision: original.revision,
                                    candidateID: original.candidates[0].id, in: store)
        let empty = try load(original.source.id, in: store)
        #expect(empty.candidates.isEmpty)
        #expect(!empty.isCompleted)
        #expect(try raw(original.source.id, in: store).status == .needsReview)
        let request = try service.prepareApproval(groupID: empty.id, expectedRevision: empty.revision, in: store)
        #expect(request.count == 0)
        #expect(try !load(original.source.id, in: store).isCompleted)
        let result = try service.approve(request, in: store)
        #expect(result.transactionIDs.isEmpty)
        #expect(try load(original.source.id, in: store).isCompleted)
        #expect(try transactions(in: store).isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 0)
        let history = try #require(try RawEntryHistoryReader.load(in: store).first)
        #expect(history.displayStatus.contains("无需入账"))
        #expect(!history.canTranscribe)
        #expect(try CandidateReviewStore().approve(request, in: store).wasAlreadyCompleted)
        #expect(try transactions(in: store).isEmpty)
    }

    @Test func approvedGroupIsImmutableWhileExistingFormalEditorPreservesSourceAndApproval() throws {
        let store = try container()
        let original = try seed(in: store)
        let result = try approve(original, in: store)
        let completed = try load(original.source.id, in: store)
        var draft = CandidateEditDraft(candidate: original.candidates[0])
        draft.actualAmountText = "-9.00"
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().saveCandidate(groupID: completed.id,
                expectedRevision: completed.revision, draft: draft, in: store)
        }
        #expect(throws: (any Error).self) {
            try CandidateReviewStore().removeCandidate(groupID: completed.id,
                expectedRevision: completed.revision, candidateID: draft.id, in: store)
        }
        let record = try #require(try transactions(in: store).first)
        var manual = ManualTransactionDraft(transaction: record)
        manual.description = "通过既有正式交易表单编辑"
        manual.amountText = "8.50"
        _ = try TransactionEditor().update(id: result.transactionIDs[0], draft: manual, in: store)
        let edited = try #require(try transactions(in: store).first)
        #expect(edited.id == result.transactionIDs[0])
        #expect(edited.rawEntrySource == original.source)
        #expect(edited.actualAmountCents == -850)
        #expect(edited.reviewStatus == .approved)
        #expect(edited.aiProcessingStatus == .succeeded)
        #expect(FinancialLedgerReader.isApproved(edited))
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 850)
        #expect(try load(original.source.id, in: store).postedTransactionIDs == result.transactionIDs)
    }

    @Test func nonPersonalUnspecifiedAccountDoesNotBecomePersonalIncomeOrInventAnAccount() throws {
        let store = try container()
        let original = try seed(in: store, rows: { source in
            [row(source: source, type: .nonPersonalPayment, category: nil, actual: 0,
                 description: "非个人收付，未追踪账户")]
        })
        _ = try approve(original, in: store)
        let record = try #require(try transactions(in: store).first)
        #expect(record.actualAmountCents == 0)
        #expect(record.category == nil)
        #expect(record.paymentMethod == nil)
        #expect(try record.readFinancials().movements.isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 0)
        #expect(try FinancialLedgerReader.load(in: store).incomeCents == 0)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 0)
        #expect(try FinancialSummaryReader.load(in: store, period: .day, containing: created).personalTransactionCount == 0)
        var edit = ManualTransactionDraft(transaction: record)
        edit.notes = "通过原有表单补充备注"
        _ = try TransactionEditor().update(id: record.id, draft: edit, in: store)
        let updated = try #require(try transactions(in: store).first)
        #expect(updated.notes == "通过原有表单补充备注")
        #expect(updated.actualAmountCents == 0)
        #expect(try updated.readFinancials().movements.isEmpty)
        #expect(updated.rawEntrySource == original.source)
        #expect(FinancialLedgerReader.isApproved(updated))
        _ = try TransactionEditor().delete(id: updated.id, in: store)
        #expect(try transactions(in: store).isEmpty)
        #expect(try load(original.source.id, in: store).isCompleted)
        #expect(try load(original.source.id, in: store).postedTransactionIDs == [record.id])
    }

    @Test func localReviewRemainsAvailableBeyondNetworkAccountCountLimit() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let accounts = (0..<101).map { SGDAccount(name: "真实账户 \($0)", type: .bank, initialBalanceCents: 1000) }
        for account in accounts { writer.insert(account) }
        try writer.save()
        let last = try #require(accounts.last)
        let original = try seed(in: store)
        var draft = CandidateEditDraft(candidate: original.candidates[0])
        draft.paymentMethod = .sgdAccount
        draft.movementDrafts = [ManualMovementDraft(accountID: last.id, amountText: "-5.80")]
        try CandidateReviewStore().saveCandidate(groupID: original.id, expectedRevision: original.revision,
                                                 draft: draft, in: store)
        _ = try approve(load(original.source.id, in: store), in: store)
        let result = try FinancialLedgerReader.load(in: store)
        #expect(result.balances[last.id] == 420)
        #expect(result.balances.count == 101)
        #expect(result.expenseCents == 580)
    }

    @Test func approvalRechecksAccountAndSourceAfterConfirmationWasPrepared() throws {
        let store = try container()
        let (bankID, _) = try addAccounts(in: store)
        let original = try seed(in: store, rows: { source in
            [row(source: source, payment: .sgdAccount,
                 movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -580)])]
        })
        let service = CandidateReviewStore()
        let request = try service.prepareApproval(groupID: original.id, expectedRevision: original.revision, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let account = try #require(try writer.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == bankID })
        writer.delete(account)
        try writer.save()
        #expect(throws: (any Error).self) { try service.approve(request, in: store) }
        #expect(try transactions(in: store).isEmpty)
        #expect(try !load(original.source.id, in: store).isCompleted)

        let second = try seed(in: store)
        let secondRequest = try service.prepareApproval(groupID: second.id, expectedRevision: second.revision, in: store)
        let source = try #require(try writer.fetch(FetchDescriptor<RawEntry>()).first { $0.id == second.source.id })
        source.linkedTransactionIDs = [UUID()]
        try writer.save()
        #expect(throws: (any Error).self) { try service.approve(secondRequest, in: store) }
        #expect(try transactions(in: store).isEmpty)
        #expect(try !load(second.source.id, in: store).isCompleted)
    }

    @Test func overflowRejectsWholePostingAndKeepsOriginalCandidates() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let account = SGDAccount(name: "极值账户", type: .bank, initialBalanceCents: Int64.max)
        writer.insert(account)
        try writer.save()
        let original = try seed(in: store, rows: { source in
            [row(source: source), row(source: source, type: .personalIncome, category: .otherIncome,
                actual: 1, payment: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: account.id, deltaCents: 1)])]
        })
        #expect(throws: (any Error).self) { try approve(original, in: store) }
        #expect(try transactions(in: store).isEmpty)
        #expect(try !load(original.source.id, in: store).isCompleted)
        #expect(try raw(original.source.id, in: store).linkedTransactionIDs.isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).balances[account.id] == Int64.max)
    }

    @Test func partialReceiptOrForgedMembershipCannotAuthorizePosting() throws {
        let store = try container()
        let original = try seed(in: store)
        let forged = CandidateApprovalRequest(groupID: original.id, revision: original.revision, candidateIDs: [UUID()])
        #expect(throws: (any Error).self) { try CandidateReviewStore().approve(forged, in: store) }
        #expect(try transactions(in: store).isEmpty)
        let valid = try CandidateReviewStore().prepareApproval(groupID: original.id,
            expectedRevision: original.revision, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let group = try #require(try writer.fetch(FetchDescriptor<PendingCandidateGroup>()).first)
        group.approvalID = UUID()
        try writer.save()
        #expect(throws: (any Error).self) { try CandidateReviewStore().approve(valid, in: store) }
        #expect(try transactions(in: store).isEmpty)
        #expect(try raw(original.source.id, in: store).status == .needsReview)
        let history = try #require(try RawEntryHistoryReader.load(in: store).first)
        #expect(history.filter == .pending)
    }

    @Test func frozenStage22StoreKeepsExistingCandidatesAndAddsNilApprovalFieldsBeforeExplicitPosting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage22-upgrade.store")
        let bankID = UUID(), cashID = UUID(), transactionID = UUID(), legacyID = UUID()
        let sourceA = RawEntrySourceSnapshot(id: UUID(), originalText: "旧组A：部分承担和取现\n全文", createdAt: created)
        let sourceB = RawEntrySourceSnapshot(id: UUID(), originalText: "旧组B：人民币缺SGD", createdAt: created)
        let sourceC = RawEntrySourceSnapshot(id: UUID(), originalText: "旧组C：没有消费", createdAt: created)
        let partial = row(source: sourceA, actual: -580, payment: .sgdAccount,
                          movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -2000)])
        let transfer = row(source: sourceA, type: .internalTransfer, category: nil, actual: 0, payment: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: bankID, deltaCents: -500), ParsedAccountMovement(accountID: cashID, deltaCents: 500)],
            description: "旧双账户取现")
        let unknown = ParsedTransactionCandidate(id: UUID(), transactionDate: nil, type: .personalExpense,
            category: .meal, transactionDescription: "旧缺金额候选", actualAmountCents: nil,
            amountBasis: .missingSGDEquivalent, paymentMethod: .rmb, movements: [],
            merchantOrLocation: "旧店铺", notes: "保留原备注", sourceExcerpt: sourceB.originalText,
            ambiguities: ["缺SGD等值", "日期未知"])
        let groups = [
            ParsedCandidateGroup(id: UUID(), source: sourceA, candidates: [partial, transfer], ambiguities: []),
            ParsedCandidateGroup(id: UUID(), source: sourceB, candidates: [unknown], ambiguities: ["整组旧疑问"]),
            ParsedCandidateGroup(id: UUID(), source: sourceC, candidates: [], ambiguities: [])
        ]
        let updated = created.addingTimeInterval(60.625)
        try autoreleasepool {
            let schema = Schema([Stage22StoredModels.Item.self, Stage22StoredModels.LedgerTransaction.self,
                Stage22StoredModels.RawEntry.self, Stage22StoredModels.SGDAccount.self,
                Stage22StoredModels.PendingCandidateGroup.self, Stage22StoredModels.PendingTransactionCandidate.self])
            let old = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let writer = ModelContext(old)
            writer.autosaveEnabled = false
            writer.insert(Stage22StoredModels.Item(timestamp: created))
            writer.insert(Stage22StoredModels.SGDAccount(id: bankID, name: "旧银行", type: .bank,
                aliases: ["旧别名"], initialBalanceCents: 10_000))
            writer.insert(Stage22StoredModels.SGDAccount(id: cashID, name: "旧现金", type: .cash, initialBalanceCents: 0))
            writer.insert(Stage22StoredModels.RawEntry(id: legacyID, originalText: "旧成功来源，无批准凭据", createdAt: created,
                status: .succeeded, linkedTransactionIDs: [transactionID, UUID()], errorMessage: "历史说明", updatedAt: updated))
            let oldTransaction = Stage22StoredModels.LedgerTransaction(id: transactionID, transactionDate: created,
                type: .personalExpense, category: .meal, transactionDescription: "旧正式手动支出", merchantOrLocation: "旧商家",
                amountCents: 300, sourceAccountID: bankID, notes: "旧交易备注", originalInput: "旧原始输入",
                aiProcessingStatus: .notRequested, reviewStatus: .approved, settlementStatus: .partiallySettled,
                createdAt: created, modifiedAt: updated)
            oldTransaction.preserveRawEntrySource(RawEntrySourceSnapshot(id: legacyID,
                originalText: "旧成功来源，无批准凭据", createdAt: created))
            try oldTransaction.setFinancials(TransactionFinancials(actualAmountCents: -300,
                movements: [AccountMovement(accountID: bankID, deltaCents: -300)], paymentMethod: .sgdAccount), state: .approved)
            writer.insert(oldTransaction)
            for parsed in groups {
                writer.insert(Stage22StoredModels.RawEntry(id: parsed.source.id, originalText: parsed.source.originalText,
                    createdAt: parsed.source.createdAt, status: .needsReview, updatedAt: updated))
                let group = Stage22StoredModels.PendingCandidateGroup(parsed: parsed, createdAt: updated)
                writer.insert(group)
                for (position, candidate) in parsed.candidates.enumerated() {
                    writer.insert(Stage22StoredModels.PendingTransactionCandidate(parsed: candidate, groupID: parsed.id,
                        sourceRawEntryID: parsed.source.id, position: position))
                }
            }
            try writer.save()
        }
        func verifyOldData(in store: ModelContainer) throws {
            let context = ModelContext(store)
            context.autosaveEnabled = false
            let old = try #require(try transactions(in: store).first { $0.id == transactionID })
            #expect(old.transactionDate == ParsingContract.calendar.startOfDay(for: created))
            #expect(old.type == .personalExpense)
            #expect(old.category == .meal)
            #expect(old.transactionDescription == "旧正式手动支出")
            #expect(old.merchantOrLocation == "旧商家")
            #expect(old.amountCents == 300)
            #expect(old.sourceAccountID == bankID)
            #expect(old.destinationAccountID == nil)
            #expect(old.notes == "旧交易备注")
            #expect(old.originalInput == "旧原始输入")
            #expect(old.actualAmountCents == -300)
            #expect(old.aiProcessingStatus == .notRequested)
            #expect(old.reviewStatus == .approved)
            #expect(old.settlementStatus == .partiallySettled)
            #expect(old.createdAt == created)
            #expect(old.modifiedAt == updated)
            #expect(old.rawEntrySource == RawEntrySourceSnapshot(id: legacyID,
                originalText: "旧成功来源，无批准凭据", createdAt: created))
            #expect(try old.readFinancials() == TransactionFinancials(actualAmountCents: -300,
                movements: [AccountMovement(accountID: bankID, deltaCents: -300)], paymentMethod: .sgdAccount))
            let bank = try #require(try context.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == bankID })
            #expect(bank.name == "旧银行")
            #expect(bank.type == .bank)
            #expect(bank.aliases == ["旧别名"])
            #expect(bank.initialBalanceCents == 10_000)
            #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
            let legacy = try raw(legacyID, in: store)
            #expect(legacy.status == .succeeded)
            #expect(legacy.errorMessage == "历史说明")
            #expect(legacy.updatedAt == updated)
            #expect(legacy.createdAt == created)
            #expect(legacy.linkedTransactionIDs.count == 2)
            #expect(legacy.transcriptionAttemptID == nil)
            let legacyHistory = try #require(try RawEntryHistoryReader.load(in: store).first { $0.id == legacyID })
            #expect(legacyHistory.filter == .pending)
            #expect(!legacyHistory.canTranscribe)
        }
        let posted: [UUID] = try autoreleasepool {
            let upgraded = try container(at: url)
            try verifyOldData(in: upgraded)
            let context = ModelContext(upgraded)
            context.autosaveEnabled = false
            for group in try context.fetch(FetchDescriptor<PendingCandidateGroup>()) {
                #expect(group.revision == nil)
                #expect(group.approvalID == nil)
                #expect(group.approvedAt == nil)
                #expect(group.approvedCandidateIDs == nil)
                #expect(group.postedTransactionIDs == nil)
                #expect(group.resolvedAmbiguities == nil)
                #expect(group.createdAt == updated)
                #expect(group.updatedAt == updated)
                #expect(!group.hasValidCompletionReceipt)
            }
            #expect(try context.fetch(FetchDescriptor<PendingTransactionCandidate>()).allSatisfy { $0.resolvedAmbiguities == nil })
            let a = try load(sourceA.id, in: upgraded)
            let b = try load(sourceB.id, in: upgraded)
            let c = try load(sourceC.id, in: upgraded)
            #expect(a.id == groups[0].id)
            #expect(a.candidates.map(\.id) == [partial.id, transfer.id])
            #expect(a.candidates[0].actualAmountCents == -580)
            #expect(a.candidates[0].movements == partial.movements)
            #expect(a.candidates[1].movements == transfer.movements)
            #expect(a.source == sourceA)
            #expect(a.revision == 0)
            #expect(b.id == groups[1].id)
            #expect(b.source == sourceB)
            #expect(b.candidates[0].id == unknown.id)
            #expect(b.candidates[0].actualAmountCents == nil)
            #expect(b.candidates[0].transactionDate == nil)
            #expect(b.candidates[0].amountBasis == .missingSGDEquivalent)
            #expect(b.candidates[0].paymentMethod == .rmb)
            #expect(b.candidates[0].merchantOrLocation == "旧店铺")
            #expect(b.candidates[0].notes == "保留原备注")
            #expect(b.candidates[0].ambiguities == ["缺SGD等值", "日期未知"])
            #expect(b.ambiguities == ["整组旧疑问"])
            #expect(c.id == groups[2].id)
            #expect(c.candidates.isEmpty)
            #expect(!c.isCompleted)
            #expect(try transactions(in: upgraded).count == 1)
            #expect(try FinancialLedgerReader.load(in: upgraded).balances[bankID] == 9700)
            var edit = CandidateEditDraft(candidate: a.candidates[0])
            edit.actualAmountText = "-10.00"
            try CandidateReviewStore().saveCandidate(groupID: a.id, expectedRevision: a.revision,
                                                     draft: edit, in: upgraded)
            let afterEdit = try load(sourceA.id, in: upgraded)
            #expect(afterEdit.candidates[0].id == partial.id)
            #expect(try FinancialLedgerReader.load(in: upgraded).expenseCents == 300)
            return try approve(afterEdit, in: upgraded).transactionIDs
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                try verifyOldData(in: reopened)
                let a = try load(sourceA.id, in: reopened)
                #expect(a.isCompleted)
                #expect(a.postedTransactionIDs == posted)
                #expect(a.candidates.map(\.id) == [partial.id, transfer.id])
                #expect(a.candidates[0].actualAmountCents == -1000)
                #expect(a.candidates[0].movements == partial.movements)
                #expect(try !load(sourceB.id, in: reopened).isCompleted)
                #expect(try load(sourceB.id, in: reopened).candidates[0].actualAmountCents == nil)
                #expect(try !load(sourceC.id, in: reopened).isCompleted)
                #expect(try transactions(in: reopened).count == 3)
                #expect(try FinancialLedgerReader.load(in: reopened).balances == [bankID: 7200, cashID: 500])
                #expect(try FinancialLedgerReader.load(in: reopened).expenseCents == 1300)
            }
        }
    }

    @Test func emptyCompletionDoesNotRecalculateUnrelatedExistingOverflow() throws {
        let store = try container()
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        for amount in [Int64.max, 1] {
            let transaction = LedgerTransaction(transactionDate: created, type: .personalIncome,
                category: .otherIncome, transactionDescription: "既有极值收入", amountCents: amount,
                originalInput: "既有数据")
            try transaction.setFinancials(TransactionFinancials(actualAmountCents: amount, movements: []), state: .approved)
            writer.insert(transaction)
        }
        try writer.save()
        let original = try seed(in: store, rows: { _ in [] })
        #expect(throws: FinancialError.overflow) { try FinancialLedgerReader.load(in: store) }
        let result = try approve(original, in: store)
        #expect(result.transactionIDs.isEmpty)
        #expect(try load(original.source.id, in: store).isCompleted)
        #expect(try transactions(in: store).count == 2)
        #expect(Set(try transactions(in: store).compactMap(\.actualAmountCents)) == [Int64.max, 1])
        #expect(throws: FinancialError.overflow) { try FinancialLedgerReader.load(in: store) }
    }

    @Test func inconsistentStoredReviewStatusCannotBeSilentlyApproved() throws {
        for corruptGroup in [true, false] {
            let store = try container()
            let original = try seed(in: store)
            let service = CandidateReviewStore()
            let request = try service.prepareApproval(groupID: original.id,
                expectedRevision: original.revision, in: store)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            if corruptGroup {
                let group = try #require(try writer.fetch(FetchDescriptor<PendingCandidateGroup>()).first)
                group.validationStatusRaw = "needsReview"
            } else {
                let candidate = try #require(try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
                candidate.validationStatusRaw = "needsReview"
            }
            try writer.save()
            #expect(throws: (any Error).self) { try service.approve(request, in: store) }
            #expect(try transactions(in: store).isEmpty)
            #expect(try raw(original.source.id, in: store).status == .needsReview)
            #expect(try raw(original.source.id, in: store).linkedTransactionIDs.isEmpty)
        }
    }
}
