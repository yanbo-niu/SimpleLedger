import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// 2.7: transcription keeps running through the system background session;
/// results delivered later are saved once and never become formal transactions.
@MainActor
struct Release27BackgroundTranscriptionTests {
    private let date = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, RawEntry.self, LedgerTransaction.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func insert(_ text: String = "今天午饭5.80", in store: ModelContainer) throws -> RawEntrySourceSnapshot {
        let context = ModelContext(store)
        let row = RawEntry(originalText: text, createdAt: date)
        context.insert(row)
        try context.save()
        return RawEntrySourceSnapshot(row)
    }

    private func raw(_ id: UUID, in store: ModelContainer) throws -> RawEntry {
        try #require(try ModelContext(store).fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
    }

    private func group(_ source: RawEntrySourceSnapshot) -> ParsedCandidateGroup {
        ParsedCandidateGroup(id: UUID(), source: source, candidates: [
            ParsedTransactionCandidate(id: UUID(), transactionDate: ParsingContract.calendar.startOfDay(for: date),
                type: .personalExpense, category: .meal, transactionDescription: "午饭",
                actualAmountCents: -580, amountBasis: .sgd, paymentMethod: nil, movements: [],
                merchantOrLocation: nil, notes: nil, sourceExcerpt: source.originalText, ambiguities: [])
        ], ambiguities: [])
    }

    /// Marks the entry as waiting for one system request, as a claim would.
    private func markProcessing(_ id: UUID, in store: ModelContainer) throws -> UUID {
        let context = ModelContext(store)
        let row = try #require(try context.fetch(FetchDescriptor<RawEntry>()).first { $0.id == id })
        let token = UUID()
        row.status = .processing
        row.transcriptionAttemptID = token
        try context.save()
        return token
    }

    private func openAIResult(for source: RawEntrySourceSnapshot) throws -> (Data, URLResponse) {
        let row: [String: Any] = [
            "transactionDate": "2026-11-01", "type": "personalExpense", "category": "meal",
            "description": "午饭", "actualAmount": "-5.80", "amountBasis": "sgd",
            "paymentMethod": NSNull(), "movements": [[String: Any]](),
            "merchantOrLocation": NSNull(), "notes": NSNull(),
            "sourceExcerpt": source.originalText, "ambiguities": [String](),
            "currency": NSNull(), "currencyText": NSNull()]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: [
            "candidates": [row], "ambiguities": [String]()]), as: UTF8.self)
        let body: [String: Any] = [
            "object": "response", "status": "completed", "error": NSNull(), "incomplete_details": NSNull(),
            "output": [["type": "message", "role": "assistant", "status": "completed",
                        "content": [["type": "output_text", "text": text]]]]]
        return (try JSONSerialization.data(withJSONObject: body),
                HTTPURLResponse(url: AIProvider.openAI.parsingEndpoint()!, statusCode: 200,
                                httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private func tag(_ source: RawEntrySourceSnapshot, token: UUID) -> BackgroundTranscriptionTag {
        BackgroundTranscriptionTag(sourceID: source.id, token: token, provider: AIProvider.openAI.rawValue,
                                   uploadFile: "missing.json")
    }

    @Test func batchOfTwentyFourIsSubmittedAtOnceAndEachSavedOnce() async throws {
        let store = try container()
        let sources = try (0..<24).map { try insert("第\($0)条 午饭5.80", in: store) }
        var inFlight = 0, peak = 0, calls = 0
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in
            calls += 1
            inFlight += 1
            peak = max(peak, inFlight)
            try await Task.sleep(for: .milliseconds(30))
            inFlight -= 1
            return group(source)
        }, modelID: { AIProvider.openAI.defaultModel }, concurrency: 64)
        await transcriber.transcribe(ids: Set(sources.map(\.id)), in: store)
        #expect(calls == 24)
        #expect(peak == 24)
        #expect(transcriber.completedCount == 24)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 24)
        for source in sources {
            let row = try raw(source.id, in: store)
            #expect(row.status == .needsReview)
            #expect(row.createdAt == date)
            #expect(row.originalText == source.originalText)
        }
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func defaultInstanceStillHandlesOneSourceAtATime() async throws {
        let store = try container()
        let sources = try (0..<3).map { try insert("第\($0)条", in: store) }
        var inFlight = 0, peak = 0
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in
            inFlight += 1
            peak = max(peak, inFlight)
            try await Task.sleep(for: .milliseconds(10))
            inFlight -= 1
            return group(source)
        }, modelID: { AIProvider.openAI.defaultModel })
        await transcriber.transcribe(ids: Set(sources.map(\.id)), in: store)
        #expect(peak == 1)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 3)
    }

    @Test func deliveredResultIsSavedOnceEvenWhenRepeated() throws {
        let store = try container()
        let source = try insert(in: store)
        let token = try markProcessing(source.id, in: store)
        let result = try openAIResult(for: source)
        RawEntryTranscriber.completeDelivered(tag(source, token: token), result: .success(result), in: store)
        RawEntryTranscriber.completeDelivered(tag(source, token: token), result: .success(result), in: store)
        #expect(try PendingCandidateReader.loadAll(in: store).count == 1)
        let row = try raw(source.id, in: store)
        #expect(row.status == .needsReview)
        #expect(row.transcriptionAttemptID == nil)
        #expect(row.createdAt == date)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<PendingTransactionCandidate>()) == 1)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<LedgerTransaction>()) == 0)
    }

    @Test func resultForAnOlderAttemptIsIgnored() throws {
        let store = try container()
        let source = try insert(in: store)
        _ = try markProcessing(source.id, in: store)
        RawEntryTranscriber.completeDelivered(tag(source, token: UUID()), result: .success(try openAIResult(for: source)),
                                              in: store)
        #expect(try PendingCandidateReader.loadAll(in: store).isEmpty)
        #expect(try raw(source.id, in: store).status == .processing)
    }

    @Test func systemCancelledRequestBecomesUnfinishedAndIsOfferedToContinue() async throws {
        let store = try container()
        let source = try insert(in: store)
        let token = try markProcessing(source.id, in: store)
        RawEntryTranscriber.completeDelivered(tag(source, token: token), result: .failure(URLError(.cancelled)), in: store)
        let row = try raw(source.id, in: store)
        #expect(row.status == .failed)
        #expect(row.errorMessage == WorkflowRecovery.interruptedMessage)
        #expect(row.transcriptionAttemptID == nil)
        let prompt = TranscriptionResumePrompt()
        await prompt.check(in: store)
        #expect(prompt.pendingIDs == [source.id])
        prompt.dismiss()
        await prompt.check(in: store)
        #expect(prompt.pendingIDs.isEmpty)
    }

    @Test func staleProcessingAfterForceQuitIsRecoveredAndOffered() async throws {
        let store = try container()
        let source = try insert(in: store)
        _ = try markProcessing(source.id, in: store)
        let prompt = TranscriptionResumePrompt()
        await prompt.check(in: store)
        #expect(try raw(source.id, in: store).status == .failed)
        #expect(prompt.pendingIDs == [source.id])
        // Continuing is a normal user-started run and can claim the entry again.
        var calls = 0
        let transcriber = RawEntryTranscriber(parse: { source, _, _ in calls += 1; return group(source) },
                                              modelID: { AIProvider.openAI.defaultModel })
        await transcriber.transcribe(ids: Set(prompt.pendingIDs), in: store)
        #expect(calls == 1)
        #expect(try raw(source.id, in: store).status == .needsReview)
    }

    @Test func deliveredErrorsKeepTheRealReason() throws {
        let store = try container()
        let source = try insert(in: store)
        let token = try markProcessing(source.id, in: store)
        let unauthorized = HTTPURLResponse(url: AIProvider.openAI.parsingEndpoint()!, statusCode: 401,
                                           httpVersion: nil, headerFields: nil)!
        RawEntryTranscriber.completeDelivered(tag(source, token: token), result: .success((Data(), unauthorized)), in: store)
        #expect(try raw(source.id, in: store).errorMessage == ParsingError.authenticationFailed.errorDescription)
        #expect(AITransactionParser.parsingError(from: URLError(.networkConnectionLost)) == .networkUnavailable)
        #expect(AITransactionParser.parsingError(from: URLError(.timedOut)) == .timedOut)
    }

    @Test func tagRoundTripsThroughTaskDescription() throws {
        let value = BackgroundTranscriptionTag(sourceID: UUID(), token: UUID(), provider: "claude", uploadFile: "a.json")
        #expect(BackgroundTranscriptionTag.decode(value.encoded) == value)
        #expect(BackgroundTranscriptionTag.decode("not json") == nil)
        #expect(BackgroundTranscriptionTag.decode(nil) == nil)
    }
}
