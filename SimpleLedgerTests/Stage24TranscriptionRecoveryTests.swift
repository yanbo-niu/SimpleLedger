import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

@MainActor
struct Stage24TranscriptionRecoveryTests {
    private enum Failure: Error { case injected }
    private let date = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func container(_ url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Item.self, RawEntry.self, LedgerTransaction.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let config = if let url { ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none) }
        else { ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none) }
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func insert(in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        let row = RawEntry(originalText: "  同一段多笔原文\n午饭5.80、饮料2.00  ", createdAt: date)
        context.insert(row)
        try context.save()
        return RawEntrySourceSnapshot(row)
    }

    private func raw(_ id: UUID, in store: ModelContainer) throws -> RawEntry {
        let context = ModelContext(store)
        context.autosaveEnabled = false
        return try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func group(_ source: RawEntrySourceSnapshot) -> ParsedCandidateGroup {
        ParsedCandidateGroup(id: UUID(), source: source, candidates: [-580, -200].map { cents in
            ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: date),
                type: .personalExpense, category: .meal, transactionDescription: "原始候选",
                actualAmountCents: Int64(cents), amountBasis: .sgd, paymentMethod: nil, movements: [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [])
        }, ambiguities: [])
    }

    private func service(parse: @escaping RawEntryTranscriber.Parse,
                         persist: @escaping (ModelContext) throws -> Void = { try $0.save() }) -> RawEntryTranscriber {
        RawEntryTranscriber(parse: parse, modelID: { SupportedOpenAIModel.mini.rawValue }, persist: persist)
    }

    @Test func orphanCandidateBlocksTranscriptionAndDeletionEvenBeforeRecovery() async throws {
        let store = try container()
        let source = try insert(in: store)
        let parsed = group(source)
        let writer = ModelContext(store)
        writer.autosaveEnabled = false
        writer.insert(PendingTransactionCandidate(parsed: parsed.candidates[0], groupID: parsed.id,
                                                   sourceRawEntryID: source.id, position: 0))
        try writer.save()
        let history = try RawEntryHistoryReader.load(in: store)
        #expect(history.first?.filter == .pending)
        #expect(history.first?.canTranscribe == false)
        #expect(throws: RawEntryDeletionError.candidateProtected) {
            try RawEntryBatchDeleter().delete(RawEntryDeletionRequest(records: history, selectedIDs: [source.id]), in: store)
        }
        var calls = 0
        let transcriber = service { source, _, _ in calls += 1; return group(source) }
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(calls == 0)
        #expect(try raw(source.id, in: store).originalText == source.originalText)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingCandidateGroup>()) == 0)
    }

    @Test func committedCandidateWithLostAcknowledgementIsReportedSavedAndNeverReplaced() async throws {
        let store = try container()
        let source = try insert(in: store)
        let expected = group(source)
        var saves = 0, calls = 0
        let transcriber = service(parse: { _, _, _ in calls += 1; return expected }, persist: { context in
            saves += 1
            try context.save()
            if saves == 2 { throw Failure.injected }
        })
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(transcriber.message?.contains("已保存 1 组待确认候选，失败 0 条") == true)
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(calls == 1)
        let persisted = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        #expect(persisted.id == expected.id)
        #expect(persisted.candidates.map(\.id) == expected.candidates.map(\.id))
        #expect(try raw(source.id, in: store).status == .needsReview)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func lostClaimAcknowledgementMakesNoNetworkCallUntilExplicitRetry() async throws {
        let store = try container()
        let source = try insert(in: store)
        var saves = 0, calls = 0
        let transcriber = service(parse: { source, _, _ in calls += 1; return group(source) }, persist: { context in
            saves += 1
            try context.save()
            if saves == 1 { throw Failure.injected }
        })
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(calls == 0)
        #expect(try raw(source.id, in: store).status == .processing)
        #expect(try RawEntryTranscriber.recoverInterrupted(in: store) == 1)
        #expect(calls == 0)
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(calls == 1)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
    }

    @Test func reentrantLocalRecoveryCannotStealClaimAfterItsCommit() async throws {
        let store = try container()
        let source = try insert(in: store)
        var saves = 0
        let transcriber = service(parse: { source, _, _ in group(source) }, persist: { context in
            saves += 1
            try context.save()
            if saves == 1 {
                #expect(try RawEntryTranscriber.recoverInterrupted(in: store) == 0)
                #expect(try raw(source.id, in: store).status == .processing)
            }
        })
        await transcriber.transcribe(ids: [source.id], in: store)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
    }

    @Test func failedErrorPersistenceRecoversAfterDiskReopenWithoutRestartingRequest() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("interrupted.store")
        var calls = 0
        func interrupt() async throws -> RawEntrySourceSnapshot {
            let store = try container(url)
            let source = try insert(in: store)
            var saves = 0
            let transcriber = service(parse: { _, _, _ in calls += 1; throw ParsingError.networkUnavailable }, persist: { context in
                saves += 1
                if saves > 1 { throw Failure.injected }
                try context.save()
            })
            await transcriber.transcribe(ids: [source.id], in: store)
            #expect(try raw(source.id, in: store).status == .processing)
            return source
        }
        let source = try await interrupt()
        let reopened = try container(url)
        #expect(try RawEntryTranscriber.recoverInterrupted(in: reopened) == 1)
        #expect(try RawEntryTranscriber.recoverInterrupted(in: reopened) == 0)
        #expect(calls == 1)
        #expect(try raw(source.id, in: reopened).status == .failed)
        #expect(try RawEntrySourceSnapshot(raw(source.id, in: reopened)) == source)
        let retry = service { source, _, _ in calls += 1; return group(source) }
        await retry.transcribe(ids: [source.id], in: reopened)
        #expect(calls == 2)
        #expect(try PendingCandidateReader.loadAll(in: reopened).count == 1)
    }

    @Test(arguments: [false, true])
    func cancelledOldResponseCannotChangeNewAttemptOrEditedCandidates(oldFinishesFirst: Bool) async throws {
        let store = try container()
        let source = try insert(in: store)
        let oldGate = Gate(), newGate = Gate()
        var calls = 0
        let transcriber = service { _, _, _ in
            calls += 1
            return await (calls == 1 ? oldGate : newGate).receive()
        }
        let oldTask = Task { await transcriber.transcribe(ids: [source.id], in: store) }
        await oldGate.waitUntilStarted()
        transcriber.cancel()
        let newTask = Task { await transcriber.transcribe(ids: [source.id], in: store) }
        await newGate.waitUntilStarted()
        let newToken = try raw(source.id, in: store).transcriptionAttemptID
        if oldFinishesFirst {
            oldGate.finish(group(source))
            await oldTask.value
            #expect(transcriber.isProcessing)
            #expect(try raw(source.id, in: store).transcriptionAttemptID == newToken)
            #expect(try raw(source.id, in: store).status == .processing)
        }
        let expected = group(source)
        newGate.finish(expected)
        await newTask.value
        let persisted = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        var draft = CandidateEditDraft(candidate: persisted.candidates[0])
        draft.description = "用户已修改，绝不能被旧响应覆盖"
        try CandidateReviewStore().saveCandidate(groupID: persisted.id, expectedRevision: persisted.revision,
                                                 draft: draft, in: store)
        if !oldFinishesFirst {
            oldGate.finish(group(source))
            await oldTask.value
        }
        #expect(calls == 2)
        let final = try #require(try PendingCandidateReader.load(sourceID: source.id, in: store))
        #expect(final.id == expected.id)
        #expect(final.candidates.map(\.id) == expected.candidates.map(\.id))
        #expect(final.candidates[0].transactionDescription == draft.description)
        #expect(try raw(source.id, in: store).status == .needsReview)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func repeatedBatchRetryKeepsSuccessfulUserEditsAndOnlyRequestsFailure() async throws {
        let store = try container()
        let first = try insert(in: store), second = try insert(in: store), third = try insert(in: store)
        var failedOnce = false
        var calls: [UUID] = []
        let transcriber = service { source, _, _ in
            calls.append(source.id)
            if source.id == second.id && !failedOnce {
                failedOnce = true
                throw ParsingError.timedOut
            }
            return group(source)
        }
        let ids: Set<UUID> = [first.id, second.id, third.id]
        await transcriber.transcribe(ids: ids, in: store)
        let saved = try #require(try PendingCandidateReader.load(sourceID: first.id, in: store))
        var draft = CandidateEditDraft(candidate: saved.candidates[0])
        draft.description = "保留批量成功后的用户修改"
        try CandidateReviewStore().saveCandidate(groupID: saved.id, expectedRevision: saved.revision, draft: draft, in: store)
        #expect(try raw(second.id, in: store).status == .failed)
        await transcriber.transcribe(ids: ids, in: store)
        await transcriber.transcribe(ids: ids, in: store)
        #expect(calls.filter { $0 == first.id }.count == 1)
        #expect(calls.filter { $0 == second.id }.count == 2)
        #expect(calls.filter { $0 == third.id }.count == 1)
        #expect(try PendingCandidateReader.load(sourceID: first.id, in: store)?.candidates[0].transactionDescription == draft.description)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 3)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 6)
        for source in [first, second, third] {
            #expect(try RawEntrySourceSnapshot(raw(source.id, in: store)) == source)
        }
    }

    @Test func partialBatchCandidateSaveFailureRollsBackOnlyFailedSourceAndExplicitRetrySkipsSuccesses() async throws {
        let store = try container()
        let sources = try (0..<3).map { _ in try insert(in: store) }.sorted { $0.id.uuidString < $1.id.uuidString }
        let failedID = sources[1].id
        var injected = false
        var calls: [UUID] = []
        let transcriber = service(parse: { source, _, _ in calls.append(source.id); return group(source) }, persist: { context in
            if !injected, try context.fetch(FetchDescriptor<PendingCandidateGroup>()).contains(where: { $0.sourceRawEntryID == failedID }) {
                injected = true
                throw Failure.injected
            }
            try context.save()
        })
        let ids = Set(sources.map(\.id))
        await transcriber.transcribe(ids: ids, in: store)
        #expect(calls == sources.map(\.id))
        #expect(try raw(failedID, in: store).status == .failed)
        #expect(try PendingCandidateReader.load(sourceID: failedID, in: store) == nil)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 4)
        let successful = try PendingCandidateReader.loadAll(in: store).map(\.id)
        await transcriber.transcribe(ids: ids, in: store)
        #expect(calls == sources.map(\.id) + [failedID])
        #expect(Set(successful).isSubset(of: Set(try PendingCandidateReader.loadAll(in: store).map(\.id))))
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 6)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
        for source in sources { #expect(try RawEntrySourceSnapshot(raw(source.id, in: store)) == source) }
    }

    @Test func cancellationInMiddleOfBatchKeepsCommittedGroupAndNeverStartsRemainingSource() async throws {
        let store = try container()
        let sources = try (0..<3).map { _ in try insert(in: store) }.sorted { $0.id.uuidString < $1.id.uuidString }
        let gate = Gate()
        var calls: [UUID] = []
        let transcriber = service { source, _, _ in
            calls.append(source.id)
            if source.id == sources[1].id { return await gate.receive() }
            return group(source)
        }
        let task = Task { await transcriber.transcribe(ids: Set(sources.map(\.id)), in: store) }
        await gate.waitUntilStarted()
        transcriber.cancel()
        gate.finish(group(sources[1]))
        await task.value
        #expect(calls == Array(sources.prefix(2)).map(\.id))
        #expect(try raw(sources[0].id, in: store).status == .needsReview)
        #expect(try raw(sources[1].id, in: store).status == .failed)
        #expect(try raw(sources[2].id, in: store).status == .notTranscribed)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
        _ = try RawEntryTranscriber.recoverInterrupted(in: store)
        #expect(calls.count == 2)
        for source in sources { #expect(try RawEntrySourceSnapshot(raw(source.id, in: store)) == source) }
    }

    private final class Gate {
        private var continuation: CheckedContinuation<ParsedCandidateGroup, Never>?
        private var started: CheckedContinuation<Void, Never>?
        func receive() async -> ParsedCandidateGroup {
            await withCheckedContinuation {
                continuation = $0
                started?.resume()
                started = nil
            }
        }
        func waitUntilStarted() async {
            if continuation != nil { return }
            await withCheckedContinuation { started = $0 }
        }
        func finish(_ group: ParsedCandidateGroup) { continuation?.resume(returning: group); continuation = nil }
    }
}
