import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// Creates a real Stage 29 disk store before opening it with the additive schema.
/// No production store, API key or network connection participates in this test.
@MainActor
struct PaymentMemoryMigrationTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)
    private let exactOpeningBalance: Int64 = 9_007_199_254_740_993

    private struct Fixture {
        let bankID: UUID
        let cardID: UUID
        let transactionID: UUID
        let oldApprovalID: UUID
        let approved: ParsedCandidateGroup
        let pending: ParsedCandidateGroup
        let incomplete: ParsedCandidateGroup
    }

    private func container(at url: URL) throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        ])
    }

    private func seedOldStore(at url: URL) throws -> Fixture {
        let bankID = UUID(), cardID = UUID(), transactionID = UUID(), approvalID = UUID()
        let approvedSource = RawEntrySourceSnapshot(id: UUID(), originalText: "  刷卡饮料1.2\n原文保留。  ", createdAt: created)
        let pendingSource = RawEntrySourceSnapshot(id: UUID(), originalText: "今天从学校往返Boon Lay，总共花了3块钱。", createdAt: created)
        let incompleteSource = RawEntrySourceSnapshot(id: UUID(), originalText: "人民币午饭20元，日期没记。", createdAt: created)
        func candidate(source: RawEntrySourceSnapshot, category: TransactionCategory, amount: Int64,
                       description: String) -> ParsedTransactionCandidate {
            ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: created),
                type: .personalExpense, category: category, transactionDescription: description,
                actualAmountCents: amount, amountBasis: .sgd, paymentMethod: .sgdAccount,
                movements: [ParsedAccountMovement(accountID: bankID, deltaCents: amount)],
                merchantOrLocation: "旧地点", notes: "保留旧备注", sourceExcerpt: source.originalText, ambiguities: [])
        }
        let approvedCandidate = candidate(source: approvedSource, category: .drinksAndSnacks,
                                           amount: -120, description: "旧饮料")
        let pendingCandidate = candidate(source: pendingSource, category: .transport,
                                          amount: -300, description: "旧往返交通")
        let unknown = ParsedTransactionCandidate(id: UUID(), transactionDate: nil,
            type: .personalExpense, category: .meal, transactionDescription: "旧缺金额候选",
            actualAmountCents: nil, amountBasis: .missingSGDEquivalent, paymentMethod: .rmb,
            movements: [], merchantOrLocation: nil, notes: "未知金额不是0",
            sourceExcerpt: incompleteSource.originalText, ambiguities: ["缺SGD等值", "日期未知"])
        let approved = ParsedCandidateGroup(id: UUID(), source: approvedSource, candidates: [approvedCandidate], ambiguities: [])
        let pending = ParsedCandidateGroup(id: UUID(), source: pendingSource, candidates: [pendingCandidate], ambiguities: [])
        let incomplete = ParsedCandidateGroup(id: UUID(), source: incompleteSource, candidates: [unknown], ambiguities: ["旧组疑问"])
        let fixture = Fixture(bankID: bankID, cardID: cardID, transactionID: transactionID,
            oldApprovalID: approvalID, approved: approved, pending: pending, incomplete: incomplete)
        try autoreleasepool {
            let schema = Schema([Stage29PaymentStoredModels.Item.self, Stage29PaymentStoredModels.LedgerTransaction.self,
                Stage29PaymentStoredModels.RawEntry.self, Stage29PaymentStoredModels.SGDAccount.self,
                Stage29PaymentStoredModels.PendingCandidateGroup.self, Stage29PaymentStoredModels.PendingTransactionCandidate.self])
            let old = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let context = ModelContext(old)
            context.autosaveEnabled = false
            context.insert(Stage29PaymentStoredModels.Item(timestamp: created))
            context.insert(Stage29PaymentStoredModels.SGDAccount(id: bankID, name: "DBS", type: .bank,
                aliases: ["星展", "工资卡"], initialBalanceCents: 10_000))
            context.insert(Stage29PaymentStoredModels.SGDAccount(id: cardID, name: "Concession Card", type: .transportCard,
                aliases: ["学生交通卡"], initialBalanceCents: exactOpeningBalance))
            let oldTransaction = Stage29PaymentStoredModels.LedgerTransaction(id: transactionID,
                transactionDate: created, type: .personalExpense, category: .drinksAndSnacks,
                transactionDescription: "旧饮料", merchantOrLocation: "旧地点", amountCents: 120,
                sourceAccountID: bankID, notes: "保留旧备注", originalInput: approvedSource.originalText,
                aiProcessingStatus: .succeeded, reviewStatus: .approved, settlementStatus: .unsettled,
                createdAt: created, modifiedAt: created.addingTimeInterval(60.625))
            oldTransaction.preserveRawEntrySource(approvedSource)
            try oldTransaction.setFinancials(TransactionFinancials(actualAmountCents: -120,
                movements: [AccountMovement(accountID: bankID, deltaCents: -120)], paymentMethod: .sgdAccount), state: .approved)
            context.insert(oldTransaction)
            for parsed in [approved, pending, incomplete] {
                let completed = parsed.id == approved.id
                context.insert(Stage29PaymentStoredModels.RawEntry(id: parsed.source.id,
                    originalText: parsed.source.originalText, createdAt: parsed.source.createdAt,
                    status: completed ? .succeeded : .needsReview,
                    linkedTransactionIDs: completed ? [transactionID] : [],
                    updatedAt: created.addingTimeInterval(60.625)))
                let group = Stage29PaymentStoredModels.PendingCandidateGroup(parsed: parsed, createdAt: created)
                group.updatedAt = created.addingTimeInterval(60.625)
                group.revision = completed ? 5 : 3
                group.resolvedAmbiguities = ["旧组已解决疑问"]
                if completed {
                    group.stateRaw = "approved"
                    group.approvalID = approvalID
                    group.approvedAt = created.addingTimeInterval(60.625)
                    group.approvedCandidateIDs = parsed.candidates.map(\.id)
                    group.postedTransactionIDs = [transactionID]
                    #expect(group.hasValidCompletionReceipt)
                }
                context.insert(group)
                for (position, value) in parsed.candidates.enumerated() {
                    let row = Stage29PaymentStoredModels.PendingTransactionCandidate(parsed: value, groupID: parsed.id,
                        sourceRawEntryID: parsed.source.id, position: position)
                    row.resolvedAmbiguities = ["旧单笔已解决疑问"]
                    context.insert(row)
                }
            }
            try context.save()
        }
        return fixture
    }

    private func verifyRetainedData(_ fixture: Fixture, in store: ModelContainer) throws {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let accounts = try context.fetch(FetchDescriptor<SGDAccount>())
        #expect(accounts.count == 2)
        let bank = try #require(accounts.first { $0.id == fixture.bankID })
        #expect(bank.name == "DBS")
        #expect(bank.type == .bank)
        #expect(bank.aliases == ["星展", "工资卡"])
        #expect(bank.initialBalanceCents == 10_000)
        let card = try #require(accounts.first { $0.id == fixture.cardID })
        #expect(card.name == "Concession Card")
        #expect(card.type == .transportCard)
        #expect(card.aliases == ["学生交通卡"])
        #expect(card.initialBalanceCents == exactOpeningBalance)
        #expect(try context.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
        let rawRows = try context.fetch(FetchDescriptor<RawEntry>())
        #expect(rawRows.count == 3)
        for source in [fixture.approved.source, fixture.pending.source, fixture.incomplete.source] {
            let raw = try #require(rawRows.first { $0.id == source.id })
            #expect(raw.originalText == source.originalText)
            #expect(raw.createdAt == source.createdAt)
            #expect(raw.transcriptionAttemptID == nil)
            #expect(raw.errorMessage == nil)
        }
        let approvedRaw = try #require(rawRows.first { $0.id == fixture.approved.source.id })
        #expect(approvedRaw.status == .succeeded)
        #expect(approvedRaw.linkedTransactionIDs == [fixture.transactionID])
        #expect(approvedRaw.updatedAt == created.addingTimeInterval(60.625))
        let transaction = try #require(try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .first { $0.id == fixture.transactionID })
        #expect(transaction.transactionDate == ParsingContract.calendar.startOfDay(for: created))
        #expect(transaction.type == .personalExpense)
        #expect(transaction.category == .drinksAndSnacks)
        #expect(transaction.transactionDescription == "旧饮料")
        #expect(transaction.amountCents == 120)
        #expect(transaction.merchantOrLocation == "旧地点")
        #expect(transaction.notes == "保留旧备注")
        #expect(transaction.originalInput == fixture.approved.source.originalText)
        #expect(transaction.rawEntrySource == fixture.approved.source)
        #expect(transaction.sourceAccountID == fixture.bankID)
        #expect(transaction.destinationAccountID == nil)
        #expect(transaction.aiProcessingStatus == .succeeded)
        #expect(transaction.reviewStatus == .approved)
        #expect(transaction.settlementStatus == .unsettled)
        #expect(transaction.createdAt == created)
        #expect(transaction.modifiedAt == created.addingTimeInterval(60.625))
        #expect(transaction.financialVersion == 1)
        #expect(transaction.financialState == .approved)
        #expect(try transaction.readFinancials() == TransactionFinancials(actualAmountCents: -120,
            movements: [AccountMovement(accountID: fixture.bankID, deltaCents: -120)], paymentMethod: .sgdAccount))
        let groups = try context.fetch(FetchDescriptor<PendingCandidateGroup>())
        #expect(groups.count == 3)
        let approved = try #require(groups.first { $0.id == fixture.approved.id })
        #expect(approved.hasValidCompletionReceipt)
        #expect(approved.approvalID == fixture.oldApprovalID)
        #expect(approved.approvedAt == created.addingTimeInterval(60.625))
        #expect(approved.createdAt == created)
        #expect(approved.updatedAt == created.addingTimeInterval(60.625))
        #expect(approved.revision == 5)
        #expect(approved.approvedCandidateIDs == fixture.approved.candidates.map(\.id))
        #expect(approved.postedTransactionIDs == [fixture.transactionID])
        #expect(approved.resolvedAmbiguities == ["旧组已解决疑问"])
        let retainedRow = try #require(try context.fetch(FetchDescriptor<PendingTransactionCandidate>())
            .first { $0.id == fixture.approved.candidates[0].id })
        #expect(retainedRow.resolvedAmbiguities == ["旧单笔已解决疑问"])
        #expect(retainedRow.originalPaymentSelection == nil)
        #expect(retainedRow.paymentPreferenceData == nil)
        let incomplete = try #require(try PendingCandidateReader.load(sourceID: fixture.incomplete.source.id, in: store))
        #expect(!incomplete.isCompleted)
        #expect(incomplete.revision == 3)
        #expect(incomplete.source == fixture.incomplete.source)
        #expect(incomplete.ambiguities == ["旧组疑问"])
        let unknown = try #require(incomplete.candidates.first)
        #expect(unknown.id == fixture.incomplete.candidates[0].id)
        #expect(unknown.transactionDate == nil)
        #expect(unknown.actualAmountCents == nil)
        #expect(unknown.amountBasis == .missingSGDEquivalent)
        #expect(unknown.paymentMethod == .rmb)
        #expect(unknown.movements.isEmpty)
        #expect(unknown.ambiguities == ["缺SGD等值", "日期未知"])
        #expect(unknown.notes == "未知金额不是0")
    }

    @Test func frozenStage29StoreAddsNilMemoryFieldsPreservesReceiptsAndLearnsOnlyNewExplicitApproval() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("stage29-payment-upgrade.store")
        let suite = "PaymentMemoryMigration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PaymentHabitSettings(defaults: defaults)
        settings.isEnabled = true
        let memory = PaymentPreferenceStore(settings: settings)
        let fixture = try seedOldStore(at: url)
        let postedIDs: [UUID] = try autoreleasepool {
            let upgraded = try container(at: url)
            try verifyRetainedData(fixture, in: upgraded)
            let context = ModelContext(upgraded)
            context.autosaveEnabled = false
            let accounts = try context.fetch(FetchDescriptor<SGDAccount>()).map { ParsingAccount($0) }
            let candidates = try context.fetch(FetchDescriptor<PendingTransactionCandidate>())
            #expect(candidates.count == 3)
            #expect(candidates.allSatisfy { $0.originalPaymentSelection == nil && $0.paymentPreferenceData == nil })
            #expect(try memory.summaries(in: upgraded, accounts: accounts).isEmpty)
            let service = CandidateReviewStore(paymentMemory: memory)
            let oldRequest = CandidateApprovalRequest(groupID: fixture.approved.id, revision: 5,
                candidateIDs: fixture.approved.candidates.map(\.id))
            #expect(try service.approve(oldRequest, in: upgraded).wasAlreadyCompleted)
            #expect(try memory.summaries(in: upgraded, accounts: accounts).isEmpty)
            let pending = try #require(try PendingCandidateReader.load(sourceID: fixture.pending.source.id, in: upgraded))
            #expect(pending.id == fixture.pending.id)
            #expect(pending.revision == 3)
            #expect(pending.candidates[0].movements == fixture.pending.candidates[0].movements)
            var edit = CandidateEditDraft(candidate: pending.candidates[0])
            edit.movementDrafts[0].accountID = fixture.cardID
            try service.saveCandidate(groupID: pending.id, expectedRevision: pending.revision, draft: edit, in: upgraded)
            #expect(try memory.summaries(in: upgraded, accounts: accounts).isEmpty)
            #expect(try FinancialLedgerReader.load(in: upgraded).balances == [fixture.bankID: 9880, fixture.cardID: exactOpeningBalance])
            #expect(try FinancialLedgerReader.load(in: upgraded).expenseCents == 120)
            let request = try service.prepareApproval(groupID: pending.id, expectedRevision: 4, in: upgraded)
            let result = try service.approve(request, in: upgraded)
            #expect(result.transactionIDs.count == 1)
            #expect(!result.wasAlreadyCompleted)
            let summary = try #require(try memory.summaries(in: upgraded, accounts: accounts).first)
            #expect(summary.accountID == fixture.cardID)
            #expect(summary.accountType == .transportCard)
            #expect(summary.category == .transport)
            #expect(summary.correctedCount == 1)
            #expect(summary.approvedCount == 0)
            #expect(try service.approve(request, in: upgraded).transactionIDs == result.transactionIDs)
            return result.transactionIDs
        }
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                try verifyRetainedData(fixture, in: reopened)
                let context = ModelContext(reopened)
                context.autosaveEnabled = false
                let accounts = try context.fetch(FetchDescriptor<SGDAccount>()).map { ParsingAccount($0) }
                #expect(try context.fetchCount(FetchDescriptor<LedgerTransaction>()) == 2)
                #expect(try FinancialLedgerReader.load(in: reopened).balances == [fixture.bankID: 9880, fixture.cardID: exactOpeningBalance - 300])
                #expect(try FinancialLedgerReader.load(in: reopened).expenseCents == 420)
                let posted = try #require(try PendingCandidateReader.load(sourceID: fixture.pending.source.id, in: reopened))
                #expect(posted.isCompleted)
                #expect(posted.postedTransactionIDs == postedIDs)
                #expect(posted.candidates[0].movements == [ParsedAccountMovement(accountID: fixture.cardID, deltaCents: -300)])
                let learned = try memory.summaries(in: reopened, accounts: accounts)
                #expect(learned.count == 1)
                #expect(learned[0].correctedCount == 1)
                #expect(learned[0].accountID == fixture.cardID)
            }
        }
    }
}
