import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct PaymentInferenceWorkflowTests {
    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        ])
    }

    private func candidate(_ source: RawEntrySourceSnapshot, account: UUID, amount: Int64,
                           actual: Int64? = nil, category: TransactionCategory? = .transport,
                           type: TransactionType = .personalExpense) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(id: UUID(), transactionDate: source.createdAt, type: type,
            category: category, transactionDescription: category?.displayName ?? "替舍友转账",
            actualAmountCents: actual ?? amount, amountBasis: .sgd, paymentMethod: .sgdAccount,
            movements: [ParsedAccountMovement(accountID: account, deltaCents: amount)],
            merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [])
    }

    private func approve(_ source: UUID, store: ModelContainer, memory: PaymentPreferenceStore) throws -> CandidateApprovalRequest {
        let pending = try #require(try PendingCandidateReader.load(sourceID: source, in: store))
        let service = CandidateReviewStore(paymentMemory: memory)
        let request = try service.prepareApproval(groupID: pending.id, expectedRevision: pending.revision, in: store)
        _ = try service.approve(request, in: store)
        return request
    }

    @Test func reportedExamplesStayPendingThenPostExactlyThreeIndependentMovements() async throws {
        let store = try container()
        let suite = "PaymentWorkflow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = PaymentPreferenceStore(settings: PaymentHabitSettings(defaults: defaults))
        let writer = ModelContext(store)
        let bank = SGDAccount(name: "DBS", type: .bank, initialBalanceCents: 10_000)
        let card = SGDAccount(name: "Concession Card", type: .transportCard, initialBalanceCents: 2_000)
        let a = RawEntry(originalText: "今天从学校往返Boon Lay，总共花了3块钱。")
        let b = RawEntry(originalText: "今天刷卡买饮料花了一块二，然后帮舍友给别人转了10块钱。")
        writer.insert(bank); writer.insert(card); writer.insert(a); writer.insert(b)
        try writer.save()
        var calls = 0
        let service = RawEntryTranscriber(parse: { source, accounts, _ in
            calls += 1
            #expect(Set(accounts.map(\.id)) == [bank.id, card.id])
            let rows = source.id == a.id
                ? [candidate(source, account: card.id, amount: -300)]
                : [candidate(source, account: bank.id, amount: -120, category: .drinksAndSnacks),
                   candidate(source, account: bank.id, amount: -1000, actual: 0, category: nil, type: .nonPersonalPayment)]
            return ParsedCandidateGroup(id: UUID(), source: source, candidates: rows, ambiguities: [])
        }, modelID: { SupportedOpenAIModel.mini.rawValue }, paymentMemory: memory)
        await service.transcribe(ids: [a.id, b.id], in: store)
        #expect(calls == 2)
        let before = try FinancialLedgerReader.load(in: store)
        #expect(before.expenseCents == 0)
        #expect(before.balances[bank.id] == 10_000)
        #expect(before.balances[card.id] == 2_000)
        #expect(try memory.summaries(in: store, accounts: [ParsingAccount(bank), ParsingAccount(card)]).isEmpty)
        let pendingB = try #require(try PendingCandidateReader.load(sourceID: b.id, in: store))
        #expect(pendingB.candidates.count == 2)
        #expect(pendingB.candidates[1].actualAmountCents == 0)
        #expect(pendingB.candidates[1].notes == nil)
        let requestA = try approve(a.id, store: store, memory: memory)
        let requestB = try approve(b.id, store: store, memory: memory)
        for request in [requestA, requestB, requestA, requestB] {
            #expect(try CandidateReviewStore(paymentMemory: memory).approve(request, in: store).wasAlreadyCompleted)
        }
        await service.transcribe(ids: [a.id, b.id], in: store)
        #expect(calls == 2)
        let after = try FinancialLedgerReader.load(in: store)
        #expect(after.expenseCents == 420)
        #expect(after.incomeCents == 0)
        #expect(after.balances[bank.id] == 8_880)
        #expect(after.balances[card.id] == 1_700)
        let rows = try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>())
        #expect(rows.count == 3)
        #expect(try rows.reduce(0) { $0 + (try $1.readFinancials().movements.count) } == 3)
        #expect(Set(rows.map(\.id)).count == 3)
        #expect(rows.allSatisfy { $0.settlementStatus == nil })
    }

    @Test func correctedApprovedChoiceReachesOnlyExplicitFutureTranscriptionAndDisableClearTakeEffect() async throws {
        let store = try container()
        let suite = "PaymentWorkflow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PaymentHabitSettings(defaults: defaults)
        let memory = PaymentPreferenceStore(settings: settings)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let bank = SGDAccount(name: "DBS", type: .bank, aliases: ["日常卡"], initialBalanceCents: 10_000)
        let card = SGDAccount(name: "Concession Card", type: .transportCard, initialBalanceCents: 2_000)
        writer.insert(bank); writer.insert(card)
        let sources = (0..<4).map { RawEntry(originalText: "第\($0)次公交2新币") }
        sources.forEach { writer.insert($0) }
        try writer.save()
        var received: [[PaymentPreferenceSummary]] = []
        let transcriber = RawEntryTranscriber(modelID: { SupportedOpenAIModel.mini.rawValue },
            paymentMemory: memory, parseWithPreferences: { source, accounts, _, preferences in
                received.append(preferences)
                #expect(accounts.first { $0.id == bank.id }?.aliases == ["日常卡"])
                return ParsedCandidateGroup(id: UUID(), source: source,
                    candidates: [candidate(source, account: bank.id, amount: -200)], ambiguities: [])
            })
        #expect(received.isEmpty)
        await transcriber.transcribe(ids: [sources[0].id], in: store)
        let pending = try #require(try PendingCandidateReader.load(sourceID: sources[0].id, in: store))
        var edit = CandidateEditDraft(candidate: pending.candidates[0])
        edit.movementDrafts[0].accountID = card.id
        let review = CandidateReviewStore(paymentMemory: memory)
        try review.saveCandidate(groupID: pending.id, expectedRevision: pending.revision, draft: edit, in: store)
        #expect(try memory.summaries(in: store, accounts: [ParsingAccount(bank), ParsingAccount(card)]).isEmpty)
        let approval = try approve(sources[0].id, store: store, memory: memory)
        let financials = try FinancialLedgerReader.load(in: store)
        _ = try RawEntryTranscriber.recoverInterrupted(in: store)
        #expect(received.count == 1)
        await transcriber.transcribe(ids: [sources[1].id], in: store)
        #expect(received[0].isEmpty)
        #expect(received[1].count == 1)
        #expect(received[1].first?.accountID == card.id)
        #expect(received[1].first?.correctedCount == 1)
        #expect(received[1].first?.approvedCount == 0)
        settings.isEnabled = false
        await transcriber.transcribe(ids: [sources[2].id], in: store)
        #expect(received[2].isEmpty)
        // Clearing while disabled does not change finance or retained approval.
        try memory.clear(in: store)
        settings.isEnabled = true
        #expect(try review.approve(approval, in: store).wasAlreadyCompleted)
        await transcriber.transcribe(ids: [sources[3].id], in: store)
        #expect(received[3].isEmpty)
        #expect(try FinancialLedgerReader.load(in: store) == financials)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<SGDAccount>()) == 2)
    }
}
