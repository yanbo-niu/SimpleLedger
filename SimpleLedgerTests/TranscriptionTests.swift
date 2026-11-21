import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct TranscriptionTests {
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

    @discardableResult
    private func insert(_ text: String = "  今天午饭5.80\n饮料2元  ",
                        status: RawEntryStatus = .notTranscribed,
                        links: [UUID] = [], in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let entry = RawEntry(originalText: text, createdAt: created, status: status,
                             linkedTransactionIDs: links)
        context.insert(entry)
        try context.save()
        return entry.id
    }

    private func raw(_ id: UUID, in store: ModelContainer) throws -> RawEntry {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func candidate(source: RawEntrySourceSnapshot, amount: Int64? = -580,
                           accountID: UUID? = nil) -> ParsedTransactionCandidate {
        ParsedTransactionCandidate(
            id: UUID(), transactionDate: amount == nil ? nil : ParsingContract.calendar.startOfDay(for: source.createdAt),
            type: .personalExpense, category: .meal, transactionDescription: "午饭",
            actualAmountCents: amount, amountBasis: amount == nil ? .unknown : .sgd,
            paymentMethod: accountID == nil ? nil : .sgdAccount,
            movements: accountID.map { [ParsedAccountMovement(accountID: $0, deltaCents: -2000)] } ?? [],
            merchantOrLocation: "食阁", notes: "保留备注", sourceExcerpt: source.originalText,
            ambiguities: amount == nil ? ["请补充明确金额及日期。"] : []
        )
    }

    private func group(_ source: RawEntrySourceSnapshot, count: Int = 1,
                       accountID: UUID? = nil) -> ParsedCandidateGroup {
        ParsedCandidateGroup(id: UUID(), source: source,
            candidates: (0..<count).map { _ in candidate(source: source, accountID: accountID) },
            ambiguities: [])
    }

    private func transcriber(parse: @escaping RawEntryTranscriber.Parse,
                             persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) -> RawEntryTranscriber {
        RawEntryTranscriber(parse: parse, modelID: { AIProvider.openAI.defaultModel }, persist: persist)
    }

    @Test func singleEntryUsesExactOriginalTimestampAndRealAccountSnapshotOnlyAfterExplicitCall() async throws {
        let store = try container()
        let id = try insert(in: store)
        let text = try raw(id, in: store).originalText
        let writer = ModelContext(store)
        let account = SGDAccount(name: "银行卡", type: .bank, aliases: ["常用卡"], initialBalanceCents: 999_999)
        writer.insert(account)
        try writer.save()
        var calls = 0
        let service = transcriber { source, accounts, model in
            calls += 1
            #expect(source == RawEntrySourceSnapshot(id: id, originalText: text, createdAt: created))
            // 3.0: one entry per account, with its currencies.
            #expect(accounts == [ParsingAccount(id: account.id, name: "银行卡", type: .bank, aliases: ["常用卡"],
                                                currencies: ["SGD"], primaryCurrency: "SGD")])
            #expect(model == AIProvider.openAI.defaultModel)
            let claimed = try raw(id, in: store)
            #expect(claimed.status == .processing)
            #expect(claimed.transcriptionAttemptID != nil)
            return group(source, accountID: account.id)
        }
        #expect(calls == 0)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        await service.transcribe(ids: [id], in: store)
        #expect(calls == 1)
        let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        #expect(saved.source == RawEntrySourceSnapshot(id: id, originalText: text, createdAt: created))
        #expect(saved.candidates.count == 1)
        #expect(saved.candidates.first?.actualAmountCents == -580)
        #expect(saved.candidates.first?.movements == [ParsedAccountMovement(accountID: account.id, deltaCents: -2000)])
        let original = try raw(id, in: store)
        #expect(original.originalText == text)
        #expect(original.createdAt == created)
        #expect(original.status == .needsReview)
        #expect(original.errorMessage == nil)
        #expect(original.transcriptionAttemptID == nil)
        #expect(original.linkedTransactionIDs.isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func batchProcessesOnlySelectedIDsAndPreservesIndependentPartialFailure() async throws {
        let store = try container()
        let first = try insert("第一条午饭", in: store)
        let failure = try insert("第二条断网", in: store)
        let last = try insert("第三条晚饭", in: store)
        let excluded = try insert("未选中私密原文", in: store)
        var seen: [UUID] = []
        let service = transcriber { source, _, _ in
            seen.append(source.id)
            if source.id == failure { throw ParsingError.networkUnavailable }
            return group(source)
        }
        await service.transcribe(ids: [first, failure, last], in: store)
        #expect(Set(seen) == [first, failure, last])
        #expect(seen.count == 3)
        #expect(Set(try PendingCandidateReader.loadAll(in: store).map { $0.source.id }) == [first, last])
        #expect(try raw(failure, in: store).status == .failed)
        #expect(try raw(failure, in: store).errorMessage == ParsingError.networkUnavailable.errorDescription)
        #expect(try raw(excluded, in: store).status == .notTranscribed)
        #expect(try raw(excluded, in: store).updatedAt == created)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        // Reading or recovering local state after connectivity returns never starts the parser.
        _ = try PendingCandidateReader.loadAll(in: store)
        _ = try RawEntryTranscriber.recoverInterrupted(in: store)
        #expect(seen.count == 3)
        await service.transcribe(ids: [first, last], in: store)
        #expect(seen.count == 3)
    }

    @Test func oneSourceProducesSeveralDistinctCandidatesWithStableSourceIdentity() async throws {
        let store = try container()
        let id = try insert(in: store)
        let service = transcriber { source, _, _ in group(source, count: 3) }
        await service.transcribe(ids: [id], in: store)
        let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        #expect(saved.source.id == id)
        #expect(saved.candidates.count == 3)
        #expect(Set(saved.candidates.map(\.id)).count == 3)
        #expect(saved.candidates.allSatisfy { $0.sourceExcerpt == saved.source.originalText })
        let again = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        #expect(again.id == saved.id)
        #expect(again.candidates.map(\.id) == saved.candidates.map(\.id))
    }

    @Test func networkFailureNeverDropsOriginalAndOnlyExplicitRetryCanProduceCandidates() async throws {
        let store = try container()
        let id = try insert(in: store)
        var calls = 0
        let service = transcriber { source, _, _ in
            calls += 1
            if calls == 1 { throw ParsingError.networkUnavailable }
            return group(source)
        }
        await service.transcribe(ids: [id], in: store)
        let failed = try raw(id, in: store)
        #expect(failed.originalText == "  今天午饭5.80\n饮料2元  ")
        #expect(failed.createdAt == created)
        #expect(failed.status == .failed)
        #expect(failed.transcriptionAttemptID == nil)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        _ = try RawEntryHistoryReader.load(in: store)
        _ = try RawEntryTranscriber.recoverInterrupted(in: store)
        #expect(calls == 1)
        await service.transcribe(ids: [id], in: store)
        #expect(calls == 2)
        #expect(try raw(id, in: store).status == .needsReview)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
    }

    @Test func pendingCandidatesSurviveDiskReopenAndRetryCannotReplaceTheirIDs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pending.store")
        func write() async throws -> (UUID, UUID, [UUID]) {
            let store = try container(at: url)
            let id = try insert(in: store)
            let service = transcriber { source, _, _ in group(source, count: 2) }
            await service.transcribe(ids: [id], in: store)
            let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
            return (id, saved.id, saved.candidates.map(\.id))
        }
        let (id, groupID, candidateIDs) = try await write()
        let reopened = try container(at: url)
        let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: reopened))
        #expect(saved.id == groupID)
        #expect(saved.candidates.map(\.id) == candidateIDs)
        #expect(saved.source.createdAt == created)
        #expect(saved.source.originalText == "  今天午饭5.80\n饮料2元  ")
        #expect(saved.candidates.allSatisfy { $0.actualAmountCents == -580 && $0.merchantOrLocation == "食阁" && $0.notes == "保留备注" })
        var calls = 0
        let retry = transcriber { source, _, _ in calls += 1; return group(source) }
        await retry.transcribe(ids: [id], in: reopened)
        #expect(calls == 0)
        #expect(try PendingCandidateReader.load(sourceID: id, in: reopened)?.id == groupID)
        #expect(try raw(id, in: reopened).linkedTransactionIDs.isEmpty)
        #expect(try ModelContext(reopened).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func pendingActualAndAccountSuggestionsNeverChangeFormalLedgerBalanceOrYesterdaySummary() async throws {
        let store = try container()
        let id = try insert(in: store)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        let account = SGDAccount(name: "银行", type: .bank, initialBalanceCents: 10_000)
        writer.insert(account)
        let original = LedgerTransaction(transactionDate: created, type: .personalExpense, category: .meal,
            transactionDescription: "已有正式支出", amountCents: 300, originalInput: "正式原文", createdAt: created)
        try original.setFinancials(TransactionFinancials(actualAmountCents: -300,
            movements: [AccountMovement(accountID: account.id, deltaCents: -300)], paymentMethod: .sgdAccount), state: .approved)
        writer.insert(original)
        try writer.save()
        let before = try FinancialLedgerReader.load(in: store)
        let nextDay = try #require(ParsingContract.calendar.date(byAdding: .day, value: 1, to: created))
        let beforeSummary = try FinancialSummaryReader.previousDay(in: store, relativeTo: nextDay)
        let service = transcriber { source, _, _ in group(source, count: 3, accountID: account.id) }
        await service.transcribe(ids: [id], in: store)
        #expect(try FinancialLedgerReader.load(in: store) == before)
        #expect(try FinancialSummaryReader.previousDay(in: store, relativeTo: nextDay) == beforeSummary)
        #expect(before.balances[account.id] == 9700)
        #expect(before.expenseCents == 300)
        #expect(beforeSummary.expenseTransactionCount == 1)
        let reread = try #require(try ModelContext(store).fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(reread.id == original.id)
        #expect(reread.actualAmountCents == -300)
        #expect(reread.modifiedAt == created)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
        #expect(try ModelContext(store).fetch(FetchDescriptor<SGDAccount>()).first?.initialBalanceCents == 10_000)
    }

    @Test func incompleteSafeCandidateKeepsUnknownAmountsAndDatesAsNil() async throws {
        let store = try container()
        let id = try insert("五六块，日期还不清楚", in: store)
        let service = transcriber { source, _, _ in
            ParsedCandidateGroup(id: UUID(), source: source,
                candidates: [candidate(source: source, amount: nil)], ambiguities: ["需要补充。"])
        }
        await service.transcribe(ids: [id], in: store)
        let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        let row = try #require(saved.candidates.first)
        #expect(row.actualAmountCents == nil)
        #expect(row.transactionDate == nil)
        #expect(row.amountBasis == .unknown)
        #expect(!row.ambiguities.isEmpty)
        #expect(saved.ambiguities == ["需要补充。"])
        #expect(try raw(id, in: store).status == .needsReview)
    }

    @Test func maximumAPIQuestionsPlusLocalReviewReasonsPersistWithoutDroppingAny() async throws {
        let store = try container()
        let id = try insert("这笔金额、日期和账户都不明确", in: store)
        let questions = (1...16).map { "模型问题 \($0)" }
        var expectedCandidateID: UUID?
        var expectedGroupID: UUID?
        var expectedReasons: [String] = []
        let service = transcriber { source, accounts, _ in
            let row: [String: Any] = [
                "transactionDate": NSNull(), "type": NSNull(), "category": NSNull(),
                "description": "待补充", "actualAmount": NSNull(), "amountBasis": "unknown",
                "paymentMethod": NSNull(),
                "movements": [["accountID": NSNull(), "deltaAmount": NSNull()]],
                "merchantOrLocation": NSNull(), "notes": NSNull(),
                "sourceExcerpt": source.originalText, "ambiguities": questions
            ]
            let data = try JSONSerialization.data(withJSONObject: ["candidates": [row], "ambiguities": []])
            let parsed = try ParsingCandidateValidator.decode(data, source: source, accounts: accounts)
            expectedCandidateID = parsed.candidates.first?.id
            expectedGroupID = parsed.id
            expectedReasons = parsed.candidates.first?.ambiguities ?? []
            return parsed
        }
        await service.transcribe(ids: [id], in: store)
        let saved = try #require(try PendingCandidateReader.load(sourceID: id, in: store))
        let row = try #require(saved.candidates.first)
        #expect(saved.id == expectedGroupID)
        #expect(row.id == expectedCandidateID)
        #expect(expectedReasons.count > 16)
        #expect(row.ambiguities == expectedReasons)
        #expect(Set(questions).isSubset(of: Set(row.ambiguities)))
        #expect(row.actualAmountCents == nil)
        #expect(row.transactionDate == nil)
        #expect(row.movements == [ParsedAccountMovement(accountID: nil, deltaCents: nil)])
        #expect(try raw(id, in: store).status == .needsReview)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func failedProcessingClaimMakesNoNetworkCallAndPreservesOtherContextDrafts() async throws {
        enum Failure: Error { case injected }
        let store = try container()
        let id = try insert(in: store)
        let other = ModelContext(store)
        other.autosaveEnabled = false
        other.insert(RawEntry(originalText: "尚未保存的另一页输入"))
        var calls = 0
        let service = transcriber(parse: { source, _, _ in calls += 1; return group(source) },
                                  persist: { _ in throw Failure.injected })
        await service.transcribe(ids: [id], in: store)
        #expect(calls == 0)
        #expect(try raw(id, in: store).status == .notTranscribed)
        #expect(try raw(id, in: store).transcriptionAttemptID == nil)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 1)
        #expect(other.hasChanges)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        other.rollback()
    }

    @Test func candidateSaveFailureRollsBackEntireGroupAndPermitsOneExplicitRetry() async throws {
        enum Failure: Error { case injected }
        let store = try container()
        let id = try insert(in: store)
        var saves = 0
        let service = transcriber(parse: { source, _, _ in group(source, count: 3) }, persist: { context in
            saves += 1
            if saves == 2 { throw Failure.injected }
            try context.save()
        })
        await service.transcribe(ids: [id], in: store)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 0)
        #expect(try raw(id, in: store).status == .failed)
        #expect(try raw(id, in: store).originalText == "  今天午饭5.80\n饮料2元  ")
        await service.transcribe(ids: [id], in: store)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
        #expect(try PendingCandidateReader.load(sourceID: id, in: store)?.candidates.count == 3)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func interruptedProcessingRecoversLocallyWithoutAutomaticRetry() throws {
        let store = try container()
        let id = try insert(status: .processing, in: store)
        let writer = ModelContext(store)
        let row = try #require(try writer.fetch(FetchDescriptor<RawEntry>()).first)
        row.transcriptionAttemptID = UUID()
        try writer.save()
        #expect(try RawEntryTranscriber.recoverInterrupted(in: store) == 1)
        #expect(try RawEntryTranscriber.recoverInterrupted(in: store) == 0)
        let recovered = try raw(id, in: store)
        #expect(recovered.status == .failed)
        #expect(recovered.transcriptionAttemptID == nil)
        #expect(recovered.originalText == "  今天午饭5.80\n饮料2元  ")
        #expect(recovered.createdAt == created)
        #expect(recovered.errorMessage != nil)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func cancellationRejectsLateResponseAndRecoveryCannotStealALiveAttempt() async throws {
        let store = try container()
        let id = try insert(in: store)
        let gate = ParseGate()
        let service = transcriber { source, _, _ in await gate.receive(source) }
        let task = Task { await service.transcribe(ids: [id], in: store) }
        await gate.waitUntilStarted()
        #expect(try RawEntryTranscriber.recoverInterrupted(in: store) == 0)
        #expect(try raw(id, in: store).status == .processing)
        service.cancel()
        let source = try #require(gate.source)
        gate.finish(group(source, count: 2))
        await task.value
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        #expect(try raw(id, in: store).status == .failed)
        #expect(try raw(id, in: store).transcriptionAttemptID == nil)
        #expect(!service.isProcessing)
    }

    @Test func overlappingServiceInstancesCannotRequestOrDuplicateSameOriginal() async throws {
        let store = try container()
        let id = try insert(in: store)
        let gate = ParseGate()
        let first = transcriber { source, _, _ in await gate.receive(source) }
        let task = Task { await first.transcribe(ids: [id], in: store) }
        await gate.waitUntilStarted()
        var secondCalls = 0
        let second = transcriber { source, _, _ in secondCalls += 1; return group(source) }
        await second.transcribe(ids: [id], in: store)
        #expect(secondCalls == 0)
        let source = try #require(gate.source)
        gate.finish(group(source))
        await task.value
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
        await second.transcribe(ids: [id], in: store)
        #expect(secondCalls == 0)
    }

    @Test func legacySucceededReviewAndHistoricalOrReverseLinksNeverBecomeRetranscriptionPermission() async throws {
        let store = try container()
        let success = try insert("旧成功但没有批准凭据", status: .succeeded, in: store)
        let review = try insert("旧待复核", status: .needsReview, in: store)
        let missingLink = try insert("交易已删除仍保留关联", links: [UUID()], in: store)
        let reverseLink = try insert("只有交易端来源", in: store)
        let writer = ModelContext(store)
        let transaction = LedgerTransaction(transactionDate: created, type: .personalExpense,
            category: .meal, transactionDescription: "来源不能再次转录", amountCents: 100, originalInput: "保留")
        transaction.preserveRawEntrySource(RawEntrySourceSnapshot(id: reverseLink, originalText: "只有交易端来源", createdAt: created))
        writer.insert(transaction)
        try writer.save()
        var calls = 0
        let service = transcriber { source, _, _ in calls += 1; return group(source) }
        await service.transcribe(ids: [success, review, missingLink, reverseLink], in: store)
        #expect(calls == 0)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        #expect(try raw(success, in: store).status == .succeeded)
        #expect(try raw(review, in: store).status == .needsReview)
        #expect(try raw(missingLink, in: store).linkedTransactionIDs.count == 1)
    }

    @Test func sourceMismatchIsRejectedRatherThanPersistedUnderWrongOriginal() async throws {
        let store = try container()
        let id = try insert(in: store)
        let service = transcriber { source, _, _ in
            group(RawEntrySourceSnapshot(id: UUID(), originalText: source.originalText, createdAt: source.createdAt))
        }
        await service.transcribe(ids: [id], in: store)
        #expect(try raw(id, in: store).status == .failed)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
    }

    @Test func pendingCandidateDeletionProtectionRejectsWholeSelectedBatch() async throws {
        let store = try container()
        let pending = try insert("候选来源", in: store)
        let untouched = try insert("普通来源", in: store)
        let service = transcriber { source, _, _ in group(source) }
        await service.transcribe(ids: [pending], in: store)
        let rows = try RawEntryHistoryReader.load(in: store)
        let request = RawEntryDeletionRequest(records: rows, selectedIDs: [pending, untouched])
        #expect(throws: RawEntryDeletionError.candidateProtected) {
            try RawEntryBatchDeleter().delete(request, in: store)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<RawEntry>()) == 2)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
    }

    @Test func frozenStage21StoreUpgradesWithoutChangingExistingFinancialOrOriginalFields() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("stage21-upgrade.store")
        let states: [RawEntryStatus] = [.notTranscribed, .processing, .needsReview, .succeeded, .failed]
        let rawIDs = states.map { _ in UUID() }
        let accountID = UUID(), transactionID = UUID(), missingTransactionID = UUID()
        let modified = created.addingTimeInterval(10.625)
        let financials = TransactionFinancials(actualAmountCents: -1000,
            movements: [AccountMovement(accountID: accountID, deltaCents: -2000)], paymentMethod: .sgdAccount)
        try autoreleasepool {
            let schema = Schema([Stage21StoredModels.Item.self, Stage21StoredModels.LedgerTransaction.self,
                                 Stage21StoredModels.RawEntry.self, Stage21StoredModels.SGDAccount.self])
            let old = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let writer = ModelContext(old)
            writer.autosaveEnabled = false
            writer.insert(Stage21StoredModels.Item(timestamp: created))
            writer.insert(Stage21StoredModels.SGDAccount(id: accountID, name: "旧银行卡", type: .bank,
                aliases: ["保留别名"], initialBalanceCents: 9_007_199_254_740_993))
            for index in states.indices {
                writer.insert(Stage21StoredModels.RawEntry(id: rawIDs[index], originalText: "原文 \(index)\n全部保留",
                    createdAt: created, status: states[index],
                    linkedTransactionIDs: index == 3 ? [transactionID, missingTransactionID] : [],
                    errorMessage: "历史错误 \(index)", updatedAt: modified))
            }
            let transaction = Stage21StoredModels.LedgerTransaction(id: transactionID,
                transactionDate: created, type: .personalExpense, category: .meal,
                transactionDescription: "已有正式交易", merchantOrLocation: "食阁", amountCents: 1000,
                sourceAccountID: accountID, notes: "已有备注", originalInput: "原始输入快照",
                aiProcessingStatus: .notRequested, reviewStatus: .approved, settlementStatus: .partiallySettled,
                createdAt: created, modifiedAt: modified)
            transaction.preserveRawEntrySource(RawEntrySourceSnapshot(id: rawIDs[3],
                originalText: "原文 3\n全部保留", createdAt: created))
            try transaction.setFinancials(financials, state: .approved)
            writer.insert(transaction)
            try writer.save()
        }
        func verify(in store: ModelContainer, didTranscribe: Bool) throws {
            let reader = ModelContext(store)
            reader.autosaveEnabled = false
            let originals = try reader.fetch(FetchDescriptor<RawEntry>())
            #expect(originals.count == states.count)
            for index in states.indices {
                let original = try #require(originals.first { $0.id == rawIDs[index] })
                #expect(original.originalText == "原文 \(index)\n全部保留")
                #expect(original.createdAt == created)
                #expect(original.transcriptionAttemptID == nil)
                #expect(original.linkedTransactionIDs == (index == 3 ? [transactionID, missingTransactionID] : []))
                if index == 0 && didTranscribe {
                    #expect(original.status == .needsReview)
                    #expect(original.errorMessage == nil)
                } else {
                    #expect(original.status == states[index])
                    #expect(original.updatedAt == modified)
                    #expect(original.errorMessage == "历史错误 \(index)")
                }
            }
            let transaction = try #require(try reader.fetch(FetchDescriptor<LedgerTransaction>()).first)
            #expect(try reader.fetchCount(FetchDescriptor<LedgerTransaction>()) == 1)
            #expect(transaction.id == transactionID)
            #expect(transaction.transactionDate == ParsingContract.calendar.startOfDay(for: created))
            #expect(transaction.type == .personalExpense)
            #expect(transaction.category == .meal)
            #expect(transaction.transactionDescription == "已有正式交易")
            #expect(transaction.merchantOrLocation == "食阁")
            #expect(transaction.amountCents == 1000)
            #expect(transaction.sourceAccountID == accountID)
            #expect(transaction.destinationAccountID == nil)
            #expect(transaction.notes == "已有备注")
            #expect(transaction.originalInput == "原始输入快照")
            #expect(transaction.rawEntrySource == RawEntrySourceSnapshot(id: rawIDs[3], originalText: "原文 3\n全部保留", createdAt: created))
            #expect(transaction.aiProcessingStatus == .notRequested)
            #expect(transaction.reviewStatus == .approved)
            #expect(transaction.settlementStatus == .partiallySettled)
            #expect(transaction.createdAt == created)
            #expect(transaction.modifiedAt == modified)
            #expect(transaction.financialVersion == 1)
            #expect(transaction.financialState == .approved)
            #expect(transaction.financialReviewReason == nil)
            #expect(try transaction.readFinancials() == financials)
            let account = try #require(try reader.fetch(FetchDescriptor<SGDAccount>()).first)
            #expect(account.id == accountID)
            #expect(account.name == "旧银行卡")
            #expect(account.type == .bank)
            #expect(account.aliases == ["保留别名"])
            #expect(account.initialBalanceCents == 9_007_199_254_740_993)
            #expect(try reader.fetch(FetchDescriptor<Item>()).map(\.timestamp) == [created])
        }
        func upgradeAndTranscribe() async throws -> (UUID, [UUID]) {
            let upgraded = try container(at: url)
            try verify(in: upgraded, didTranscribe: false)
            #expect(try PendingCandidateReader.loadAll(in: upgraded).isEmpty)
            let before = try FinancialLedgerReader.load(in: upgraded)
            let service = transcriber { source, _, _ in group(source, count: 2, accountID: accountID) }
            await service.transcribe(ids: [rawIDs[0]], in: upgraded)
            try verify(in: upgraded, didTranscribe: true)
            #expect(try FinancialLedgerReader.load(in: upgraded) == before)
            let saved = try #require(try PendingCandidateReader.load(sourceID: rawIDs[0], in: upgraded))
            return (saved.id, saved.candidates.map(\.id))
        }
        let (groupID, candidateIDs) = try await upgradeAndTranscribe()
        for _ in 0..<2 {
            try autoreleasepool {
                let reopened = try container(at: url)
                try verify(in: reopened, didTranscribe: true)
                let saved = try #require(try PendingCandidateReader.load(sourceID: rawIDs[0], in: reopened))
                #expect(saved.id == groupID)
                #expect(saved.candidates.map(\.id) == candidateIDs)
                #expect(saved.source.createdAt == created)
            }
        }
    }

    @MainActor
    private final class ParseGate {
        var source: RawEntrySourceSnapshot?
        private var continuation: CheckedContinuation<ParsedCandidateGroup, Never>?
        private var started: CheckedContinuation<Void, Never>?

        func receive(_ source: RawEntrySourceSnapshot) async -> ParsedCandidateGroup {
            self.source = source
            return await withCheckedContinuation { continuation in
                self.continuation = continuation
                started?.resume()
                started = nil
            }
        }

        func waitUntilStarted() async {
            if source != nil { return }
            await withCheckedContinuation { started = $0 }
        }

        func finish(_ result: ParsedCandidateGroup) {
            continuation?.resume(returning: result)
            continuation = nil
        }
    }
}
