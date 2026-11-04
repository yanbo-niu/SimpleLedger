import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct PaymentPreferenceStoreTests {
    private enum Failure: Error { case injected }

    private struct Fixture {
        let sourceID: UUID
        let groupID: UUID
        let candidateIDs: [UUID]
    }

    private func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, RawEntry.self, LedgerTransaction.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func settings() throws -> PaymentHabitSettings {
        PaymentHabitSettings(defaults: try #require(UserDefaults(suiteName: "PaymentMemory.Unit.\(UUID().uuidString)")))
    }

    private func addAccounts(in store: ModelContainer) throws -> [UUID] {
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let accounts = [SGDAccount(name: "DBS", type: .bank, aliases: ["我的银行卡"], initialBalanceCents: 100_000),
                        SGDAccount(name: "Concession Card", type: .transportCard, initialBalanceCents: 10_000),
                        SGDAccount(name: "第二银行", type: .bank, initialBalanceCents: 100_000)]
        for account in accounts { writer.insert(account) }
        try writer.save()
        return accounts.map(\.id)
    }

    private func accounts(in store: ModelContainer) throws -> [ParsingAccount] {
        try ModelContext(store).fetch(FetchDescriptor<SGDAccount>()).map { ParsingAccount($0) }
    }

    private func summaries(_ memory: PaymentPreferenceStore, in store: ModelContainer) throws -> [PaymentPreferenceSummary] {
        try memory.summaries(in: store, accounts: accounts(in: store))
    }

    private func candidate(source: RawEntrySourceSnapshot, accountID: UUID?, category: TransactionCategory? = .transport,
                           type: TransactionType = .personalExpense, actual: Int64 = -300, delta: Int64 = -300,
                           payment: PaymentMethod? = .sgdAccount) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: source.createdAt),
            type: type, category: category, transactionDescription: "仅供隔离测试的候选",
            actualAmountCents: actual, amountBasis: payment == .rmb ? .explicitSGDEquivalent : .sgd,
            paymentMethod: payment,
            movements: accountID.map { [ParsedAccountMovement(accountID: $0, deltaCents: delta)] } ?? [],
            merchantOrLocation: "不会发送的商家", notes: "不会发送的完整金融备注",
            sourceExcerpt: source.originalText, ambiguities: [])
    }

    private func seed(in store: ModelContainer,
                      make: (RawEntrySourceSnapshot) -> [ParsedTransactionCandidate]) throws -> Fixture {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let source = RawEntry(originalText: "私人原文：学校往返 Boon Lay 3 元，不应复制到习惯。", status: .needsReview)
        let snapshot = RawEntrySourceSnapshot(source)
        let candidates = make(snapshot)
        let parsed = ParsedCandidateGroup(id: UUID(), source: snapshot, candidates: candidates, ambiguities: [])
        context.insert(source)
        context.insert(PendingCandidateGroup(parsed: parsed))
        for (position, row) in candidates.enumerated() {
            context.insert(PendingTransactionCandidate(parsed: row, groupID: parsed.id, sourceRawEntryID: source.id, position: position))
        }
        try context.save()
        return Fixture(sourceID: source.id, groupID: parsed.id, candidateIDs: candidates.map(\.id))
    }

    private func load(_ fixture: Fixture, in store: ModelContainer) throws -> PendingCandidateSnapshot {
        try #require(try PendingCandidateReader.load(sourceID: fixture.sourceID, in: store))
    }

    private func rows(in store: ModelContainer) throws -> [PendingTransactionCandidate] {
        try ModelContext(store).fetch(FetchDescriptor<PendingTransactionCandidate>())
    }

    private func ledger(in store: ModelContainer) throws -> [LedgerTransaction] {
        try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
    }

    @discardableResult
    private func approve(_ fixture: Fixture, memory: PaymentPreferenceStore, in store: ModelContainer,
                         persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws -> CandidateApprovalResult {
        let snapshot = try load(fixture, in: store)
        let service = CandidateReviewStore(persist: persist, paymentMemory: memory)
        let request = try service.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: store)
        return try service.approve(request, in: store)
    }

    private func editAccount(_ fixture: Fixture, accountID: UUID, memory: PaymentPreferenceStore,
                             in store: ModelContainer) throws {
        let snapshot = try load(fixture, in: store)
        var draft = CandidateEditDraft(candidate: snapshot.candidates[0])
        draft.paymentMethod = .sgdAccount
        draft.movementDrafts = [ManualMovementDraft(accountID: accountID, amountText: "-3.00")]
        try CandidateReviewStore(paymentMemory: memory).saveCandidate(groupID: snapshot.id,
            expectedRevision: snapshot.revision, draft: draft, in: store)
    }

    @Test func settingDefaultsOnAndSurvivesNewSettingsInstanceWithoutOtherPreferenceWrites() throws {
        let name = "PaymentMemory.Settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = PaymentHabitSettings(defaults: defaults)
        #expect(first.isEnabled)
        #expect(defaults.persistentDomain(forName: name)?.isEmpty != false)
        first.isEnabled = false
        let second = PaymentHabitSettings(defaults: try #require(UserDefaults(suiteName: name)))
        #expect(!second.isEnabled)
        second.isEnabled = true
        #expect(first.isEnabled)
        #expect(Set(defaults.persistentDomain(forName: name)?.keys.map { $0 } ?? []) == [PaymentHabitSettings.preferenceKey])
    }

    @Test func selectionBaselineIgnoresAmountButDetectsAccountChannelAndDirection() {
        let a = UUID(), b = UUID()
        let original = PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: a, deltaCents: -300)])
        #expect(original == PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: a, deltaCents: -999)]))
        #expect(original != PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: b, deltaCents: -300)]))
        #expect(original != PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: a, deltaCents: 300)]))
        #expect(original != PaymentPreferenceStore.selectionSignature(paymentMethod: .rmb, movements: []))
        let pair = [ParsedAccountMovement(accountID: a, deltaCents: -300), ParsedAccountMovement(accountID: b, deltaCents: 300)]
        #expect(PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount, movements: pair)
            == PaymentPreferenceStore.selectionSignature(paymentMethod: .sgdAccount, movements: Array(pair.reversed())))
    }

    @Test func correctedAndApprovedChoiceIsStrongerThanUnchangedAISuggestion() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let corrected = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try editAccount(corrected, accountID: ids[1], memory: memory, in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try FinancialLedgerReader.load(in: store).balances[ids[1]] == 10_000)
        try approve(corrected, memory: memory, in: store)
        let unchanged = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(unchanged, memory: memory, in: store)
        let values = try summaries(memory, in: store)
        let strong = try #require(values.first { $0.accountID == ids[1] })
        let weak = try #require(values.first { $0.accountID == ids[0] })
        #expect(strong.correctedCount == 1 && strong.approvedCount == 0 && strong.score == 4)
        #expect(weak.correctedCount == 0 && weak.approvedCount == 1 && weak.score == 1)
        #expect(strong.category == .transport && strong.accountType == .transportCard && strong.direction == "outflow")
        #expect(try FinancialLedgerReader.load(in: store).balances[ids[1]] == 9700)
        #expect(try ledger(in: store).count == 2)
    }

    @Test func amountAndDescriptionEditsDoNotMasqueradeAsAccountCorrections() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        let snapshot = try load(fixture, in: store)
        var draft = CandidateEditDraft(candidate: snapshot.candidates[0])
        draft.description = "已校正内容"
        draft.actualAmountText = "-6.00"
        draft.movementDrafts[0].amountText = "-6.00"
        try CandidateReviewStore(paymentMemory: memory).saveCandidate(groupID: snapshot.id,
            expectedRevision: snapshot.revision, draft: draft, in: store)
        try approve(fixture, memory: memory, in: store)
        let result = try #require(try summaries(memory, in: store).first)
        #expect(result.correctedCount == 0 && result.approvedCount == 1)
    }

    @Test func changingAccountBackToOriginalDoesNotCreateStrongEvidence() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try editAccount(fixture, accountID: ids[1], memory: memory, in: store)
        try editAccount(fixture, accountID: ids[0], memory: memory, in: store)
        try approve(fixture, memory: memory, in: store)
        let result = try #require(try summaries(memory, in: store).first)
        #expect(result.accountID == ids[0] && result.correctedCount == 0 && result.approvedCount == 1)
    }

    @Test func pendingDeletedAndFailedCandidatesNeverTeachHabits() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try editAccount(fixture, accountID: ids[1], memory: memory, in: store)
        #expect(try rows(in: store).allSatisfy { $0.paymentPreferenceData == nil })
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(throws: CandidateReviewError.persistenceFailed) {
            try approve(fixture, memory: memory, in: store, persist: { _ in throw Failure.injected })
        }
        #expect(try rows(in: store).allSatisfy { $0.paymentPreferenceData == nil })
        #expect(try ledger(in: store).isEmpty)
        let snapshot = try load(fixture, in: store)
        try CandidateReviewStore(paymentMemory: memory).removeCandidate(groupID: snapshot.id,
            expectedRevision: snapshot.revision, candidateID: snapshot.candidates[0].id, in: store)
        try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).isEmpty)
    }

    @Test func newManualCandidateLearnsOnlyAfterExplicitGroupApproval() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { _ in [] }
        let snapshot = try load(fixture, in: store)
        var draft = CandidateEditDraft(source: snapshot.source)
        draft.date = snapshot.source.createdAt
        draft.type = .personalExpense
        draft.category = .transport
        draft.description = "用户补充的交通支出"
        draft.actualAmountText = "-3.00"
        draft.paymentMethod = .sgdAccount
        draft.movementDrafts = [ManualMovementDraft(accountID: ids[1], amountText: "-3.00")]
        try CandidateReviewStore(paymentMemory: memory).saveCandidate(groupID: snapshot.id,
            expectedRevision: snapshot.revision, draft: draft, in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).first?.correctedCount == 1)
    }

    @Test func approvalAcknowledgementLossAndReplayDoNotDuplicateMemoryOrBalances() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try editAccount(fixture, accountID: ids[1], memory: memory, in: store)
        let snapshot = try load(fixture, in: store)
        let service = CandidateReviewStore(persist: { try $0.save(); throw Failure.injected }, paymentMemory: memory)
        let request = try service.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: store)
        let result = try service.approve(request, in: store)
        #expect(result.wasAlreadyCompleted)
        for _ in 0..<3 {
            #expect(try CandidateReviewStore(paymentMemory: memory).approve(request, in: store).transactionIDs == result.transactionIDs)
        }
        #expect(try summaries(memory, in: store).first?.correctedCount == 1)
        #expect(try ledger(in: store).count == 1)
        #expect(try FinancialLedgerReader.load(in: store).balances[ids[1]] == 9700)
    }

    @Test func disablingSuppressesUseAndCollectionWithoutRetroactiveLearningWhenEnabled() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let preference = try settings(), memory = PaymentPreferenceStore(settings: preference)
        let before = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(before, memory: memory, in: store)
        #expect(try summaries(memory, in: store).count == 1)
        preference.isEnabled = false
        #expect(try summaries(memory, in: store).isEmpty)
        let disabled = try seed(in: store) { [candidate(source: $0, accountID: ids[1])] }
        try approve(disabled, memory: memory, in: store)
        #expect(try rows(in: store).first { $0.id == disabled.candidateIDs[0] }?.paymentPreferenceData == nil)
        preference.isEnabled = true
        let remembered = try summaries(memory, in: store)
        #expect(remembered.count == 1 && remembered[0].accountID == ids[0])
        #expect(try ledger(in: store).count == 2)
    }

    @Test func clearingOnlyMemoryPreservesFinancialDataAndReceiptsAndCannotRelearnOnReplay() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        let snapshot = try load(fixture, in: store)
        let service = CandidateReviewStore(paymentMemory: memory)
        let request = try service.prepareApproval(groupID: snapshot.id, expectedRevision: snapshot.revision, in: store)
        let posted = try service.approve(request, in: store)
        let before = try FinancialLedgerReader.load(in: store)
        let source = try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first)
        let sourceText = source.originalText, sourceDate = source.createdAt
        try memory.clear(in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).map(\.id) == posted.transactionIDs)
        #expect(try FinancialLedgerReader.load(in: store).balances == before.balances)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 3)
        #expect(try rows(in: store).count == 1)
        #expect(try load(fixture, in: store).isCompleted)
        #expect(try load(fixture, in: store).source.originalText == sourceText)
        #expect(try load(fixture, in: store).source.createdAt == sourceDate)
        #expect(try service.approve(request, in: store).wasAlreadyCompleted)
        #expect(try summaries(memory, in: store).isEmpty)
    }

    @Test func clearFailureRollsBackAndLostAcknowledgementIsReconciled() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        #expect(throws: (any Error).self) { try memory.clear(in: store, persist: { _ in throw Failure.injected }) }
        #expect(try summaries(memory, in: store).count == 1)
        try memory.clear(in: store, persist: { try $0.save(); throw Failure.injected })
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).count == 1)
    }

    @Test func approvedMemoryAndBaselineSurviveDiskReopenAndSettingsCanStillDisableIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("payment-memory.store")
        let preference = try settings()
        let saved = try autoreleasepool {
            let store = try container(at: url), ids = try addAccounts(in: store)
            let memory = PaymentPreferenceStore(settings: preference)
            let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
            try editAccount(fixture, accountID: ids[1], memory: memory, in: store)
            try approve(fixture, memory: memory, in: store)
            return (ids, fixture, try rows(in: store).first?.originalPaymentSelection)
        }
        let reopened = try container(at: url), memory = PaymentPreferenceStore(settings: preference)
        let result = try #require(try summaries(memory, in: reopened).first)
        #expect(result.accountID == saved.0[1] && result.correctedCount == 1)
        #expect(try rows(in: reopened).first?.originalPaymentSelection == saved.2)
        #expect(try load(saved.1, in: reopened).isCompleted)
        #expect(try FinancialLedgerReader.load(in: reopened).balances[saved.0[1]] == 9700)
        preference.isEnabled = false
        #expect(try summaries(memory, in: reopened).isEmpty)
    }

    @Test func renamedAccountKeepsIdentityWhileDeletedOrRetypedAccountIsExcluded() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let account = try #require(try writer.fetch(FetchDescriptor<SGDAccount>()).first { $0.id == ids[0] })
        account.name = "DBS 改名后"
        account.aliases = ["新别名"]
        try writer.save()
        #expect(try summaries(memory, in: store).first?.accountID == ids[0])
        #expect(try accounts(in: store).first { $0.id == ids[0] }?.name == "DBS 改名后")
        account.type = .cash
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        account.type = .bank
        try writer.save()
        #expect(try summaries(memory, in: store).count == 1)
        writer.delete(account)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).count == 1)
    }

    @Test func deletingOrChangingFormalTransactionStopsUsingItsOldPreference() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        let posted = try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).count == 1)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let transaction = try #require(try writer.fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        try transaction.setFinancials(TransactionFinancials(actualAmountCents: -300,
            movements: [AccountMovement(accountID: ids[2], deltaCents: -300)], paymentMethod: .sgdAccount), state: .approved)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try rows(in: store).first?.paymentPreferenceData != nil)
        writer.delete(transaction)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try load(fixture, in: store).postedTransactionIDs == posted.transactionIDs)
    }

    @Test func rejectedFormalRecordAndCorruptedEvidenceAreIgnoredWithoutRewritingThem() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let transaction = try #require(try writer.fetch(LedgerTransaction.ledgerFetchDescriptor).first)
        transaction.reviewStatus = .rejected
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        transaction.reviewStatus = .approved
        let row = try #require(try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        row.paymentPreferenceData = Data("broken evidence".utf8)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try rows(in: store).first?.paymentPreferenceData == Data("broken evidence".utf8))
    }

    @Test func rmbUnspecifiedAdjustmentsAndTwoAccountTransfersDoNotCreateSingleAccountHabits() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { source in
            let transfer = ParsedTransactionCandidate(id: UUID(), transactionDate: source.createdAt,
                type: .internalTransfer, category: nil, transactionDescription: "充值交通卡", actualAmountCents: 0,
                amountBasis: .sgd, paymentMethod: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: ids[0], deltaCents: -2000),
                            ParsedAccountMovement(accountID: ids[1], deltaCents: 2000)],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [])
            return [candidate(source: source, accountID: nil, payment: .rmb),
                    candidate(source: source, accountID: nil, payment: nil),
                    candidate(source: source, accountID: ids[0], category: nil,
                              type: .balanceAdjustment, actual: 0, delta: 100), transfer]
        }
        try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try rows(in: store).allSatisfy { $0.paymentPreferenceData == nil })
        #expect(try ledger(in: store).count == 4)
    }

    @Test func nonPersonalInflowAndOutflowUseSeparateContextsWithoutBecomingIncome() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { source in
            [candidate(source: source, accountID: ids[0], category: nil, type: .nonPersonalPayment, actual: 0, delta: -1000),
             candidate(source: source, accountID: ids[2], category: nil, type: .nonPersonalPayment, actual: 0, delta: 500)]
        }
        try approve(fixture, memory: memory, in: store)
        let values = try summaries(memory, in: store)
        #expect(values.count == 2)
        #expect(Set(values.map(\.direction)) == ["inflow", "outflow"])
        #expect(values.allSatisfy { $0.transactionType == .nonPersonalPayment && $0.category == nil })
        #expect(try FinancialLedgerReader.load(in: store).incomeCents == 0)
        #expect(try FinancialLedgerReader.load(in: store).expenseCents == 0)
    }

    @Test func repeatedCandidatesInOneOriginalCountOnlyOncePerChoice() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { source in
            (0..<8).map { _ in candidate(source: source, accountID: ids[0]) }
        }
        try approve(fixture, memory: memory, in: store)
        let result = try #require(try summaries(memory, in: store).first)
        #expect(result.approvedCount == 1 && result.score == 1)
        #expect(try ledger(in: store).count == 8)
    }

    @Test func compactEvidenceContainsNoOriginalTextAmountsDescriptionsMerchantsOrAccountNames() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let data = try #require(try rows(in: store).first?.paymentPreferenceData)
        let encoded = String(decoding: data, as: UTF8.self)
        for privateText in ["私人原文", "Boon Lay", "仅供隔离测试的候选", "不会发送的商家", "金融备注", "DBS"] {
            #expect(!encoded.contains(privateText))
        }
        #expect(data.count < 512)
        let keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        #expect(Set(keys) == ["version", "approvalID", "transactionType", "category", "accountID", "accountType", "direction", "corrected"])
    }

    @Test func recentTwelveIndependentGroupsCanReplaceAnOlderCorrectedPreference() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let reference = Date.now.addingTimeInterval(60)
        let memory = PaymentPreferenceStore(settings: try settings(), now: { reference })
        for index in 0..<15 {
            let fixture = try seed(in: store) { [candidate(source: $0, accountID: index < 3 ? ids[0] : ids[2])] }
            if index < 3 { try editAccount(fixture, accountID: ids[1], memory: memory, in: store) }
            try approve(fixture, memory: memory, in: store)
            let writer = ModelContext(store)
            writer.autosaveEnabled = false
            let group = try #require(try writer.fetch(FetchDescriptor<PendingCandidateGroup>()).first { $0.id == fixture.groupID })
            group.approvedAt = reference.addingTimeInterval(Double(index - 20) * 86_400)
            try writer.save()
        }
        let values = try summaries(memory, in: store)
        #expect(values.count == 1 && values[0].accountID == ids[2])
        #expect(values[0].approvedCount == 12 && values[0].correctedCount == 0)
    }

    @Test func oldOrFutureDatedEvidenceIsNotUsedAndReadingDoesNotModifyIt() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let reference = Date.now.addingTimeInterval(60)
        let memory = PaymentPreferenceStore(settings: try settings(), now: { reference })
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let group = try #require(try writer.fetch(FetchDescriptor<PendingCandidateGroup>()).first)
        let evidence = try rows(in: store).first?.paymentPreferenceData
        group.approvedAt = reference.addingTimeInterval(-91 * 86_400)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        group.approvedAt = reference.addingTimeInterval(1)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try rows(in: store).first?.paymentPreferenceData == evidence)
    }

    @Test func legacyCandidateWithoutBaselineIsNotRetroactivelyLearned() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let row = try #require(try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        row.originalPaymentSelection = nil
        try writer.save()
        try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).count == 1)
    }

    @Test func clearingWhileDisabledStillWorksAndDoesNotAffectAnotherUnsavedDraft() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let preference = try settings(), memory = PaymentPreferenceStore(settings: preference)
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let external = ModelContext(store)
        external.autosaveEnabled = false
        let draft = RawEntry(originalText: "尚未保存的其他草稿")
        external.insert(draft)
        preference.isEnabled = false
        try memory.clear(in: store)
        #expect(external.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        preference.isEnabled = true
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).count == 1)
    }

    @Test func summaryLimitKeepsEachContextsCompetingAccountsTogether() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let categories = TransactionCategory.expenseCategories + Array(TransactionCategory.incomeCategories.prefix(3))
        let fixture = try seed(in: store) { source in
            categories.flatMap { category in
                let expense = TransactionCategory.expenseCategories.contains(category)
                return [ids[0], ids[2]].map { id in
                    candidate(source: source, accountID: id, category: category,
                              type: expense ? .personalExpense : .personalIncome,
                              actual: expense ? -300 : 300, delta: expense ? -300 : 300)
                }
            }
        }
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        for row in try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()) where row.firstAccountID == ids[2] {
            row.originalPaymentSelection = "manual"
        }
        try writer.save()
        try approve(fixture, memory: memory, in: store)
        let values = try summaries(memory, in: store)
        #expect(values.count == 24)
        let contexts = Dictionary(grouping: values, by: { $0.transactionType.rawValue + "|" + ($0.category?.rawValue ?? "none") + "|" + $0.direction })
        #expect(contexts.count == 12)
        for choices in contexts.values {
            #expect(choices.count == 2)
            #expect(Set(choices.map(\.accountID)) == [ids[0], ids[2]])
            #expect(choices.first { $0.accountID == ids[2] }?.correctedCount == 1)
        }
    }

    @Test func decodableButInconsistentEvidenceOrMissingBaselineIsExcluded() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { [candidate(source: $0, accountID: ids[0])] }
        try approve(fixture, memory: memory, in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let row = try #require(try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        let original = try #require(row.paymentPreferenceData)
        let baseline = row.originalPaymentSelection
        var encoded = try #require(try JSONSerialization.jsonObject(with: original) as? [String: Any])
        encoded["corrected"] = true
        row.paymentPreferenceData = try JSONSerialization.data(withJSONObject: encoded)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        row.paymentPreferenceData = original
        row.originalPaymentSelection = nil
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        row.originalPaymentSelection = "corrupted baseline"
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        row.originalPaymentSelection = baseline
        try writer.save()
        #expect(try summaries(memory, in: store).count == 1)
        let group = try #require(try writer.fetch(FetchDescriptor<PendingCandidateGroup>()).first)
        group.ambiguities = ["不完整的已批准组"]
        group.validationStatusRaw = "needsReview"
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
    }

    @Test func missingApprovedCandidateMembershipInvalidatesAllEvidenceFromThatGroup() throws {
        let store = try container(), ids = try addAccounts(in: store)
        let memory = PaymentPreferenceStore(settings: try settings())
        let fixture = try seed(in: store) { source in
            [candidate(source: source, accountID: ids[0]), candidate(source: source, accountID: ids[2])]
        }
        try approve(fixture, memory: memory, in: store)
        #expect(try summaries(memory, in: store).count == 2)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let row = try #require(try writer.fetch(FetchDescriptor<PendingTransactionCandidate>()).first)
        writer.delete(row)
        try writer.save()
        #expect(try summaries(memory, in: store).isEmpty)
        #expect(try ledger(in: store).count == 2)
    }
}
