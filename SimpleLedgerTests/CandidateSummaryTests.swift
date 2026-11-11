import Foundation
import SwiftData
import Testing
@testable import SimpleLedger

/// The temporary "AI 理解" text: parsed from the response, kept outside SwiftData
/// only while pending, and discarded once the group is approved.
@MainActor
struct CandidateSummaryTests {
    private let created = Date(timeIntervalSince1970: 1_793_562_123.125)

    private func summaryStore() -> CandidateSummaryStore {
        CandidateSummaryStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("CandidateSummaryTests-\(UUID().uuidString)/summaries.json"))
    }

    private func container() throws -> ModelContainer {
        let schema = Schema([Item.self, LedgerTransaction.self, RawEntry.self, SGDAccount.self,
                             PendingCandidateGroup.self, PendingTransactionCandidate.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func response(summary: Any?) throws -> Data {
        var root: [String: Any] = [
            "candidates": [["transactionDate": "2026-11-01", "type": "personalExpense", "category": "meal",
                            "description": "午饭", "actualAmount": "-12.50", "amountBasis": "sgd",
                            "paymentMethod": NSNull(), "movements": [], "merchantOrLocation": NSNull(),
                            "notes": NSNull(), "sourceExcerpt": "午饭12.5", "ambiguities": []]],
            "ambiguities": []
        ]
        if let summary { root["summary"] = summary }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private var source: RawEntrySourceSnapshot {
        RawEntrySourceSnapshot(id: UUID(), originalText: "今天午饭12.5", createdAt: created)
    }

    @Test func responseSummaryIsParsedAndOptional() throws {
        let text = "识别为一笔支出：午饭 12.5 新币，分类填正餐，时间为今天。账户未识别，留空。"
        let parsed = try ParsingCandidateValidator.decode(try response(summary: text), source: source, accounts: [])
        #expect(parsed.summary == text)
        #expect(try ParsingCandidateValidator.decode(try response(summary: nil), source: source, accounts: []).summary == nil)
        #expect(try ParsingCandidateValidator.decode(try response(summary: NSNull()), source: source, accounts: []).summary == nil)
        #expect(throws: ParsingError.self) {
            _ = try ParsingCandidateValidator.decode(try response(summary: 3), source: source, accounts: [])
        }
        // The API is asked for the field; local candidate validation is unchanged.
        let required = try #require(ParsingContract.responseSchema["required"] as? [String])
        #expect(required.contains("summary"))
        #expect(ParsingContract.instructions.contains("不写分析过程"))
    }

    @Test func transcriptionStoresSummaryAndApprovalDiscardsIt() async throws {
        let store = try container()
        let summaries = summaryStore()
        let context = ModelContext(store)
        let entry = RawEntry(originalText: "今天午饭12.5", createdAt: created, status: .notTranscribed)
        context.insert(entry)
        try context.save()
        let transcriber = RawEntryTranscriber(
            parse: { source, accounts, _ in
                var group = try ParsingCandidateValidator.decode(
                    try response(summary: "识别为一笔支出：午饭 12.5 新币。"), source: source, accounts: accounts)
                group.summary = "识别为一笔支出：午饭 12.5 新币。"
                return group
            },
            modelID: { SupportedOpenAIModel.mini.rawValue }, summaries: summaries)
        await transcriber.transcribe(ids: [entry.id], in: store)

        let pending = try #require(try PendingCandidateReader.load(sourceID: entry.id, in: store))
        let review = CandidateReviewStore(summaries: summaries)
        #expect(review.summary(for: pending) == "识别为一笔支出：午饭 12.5 新币。")

        let request = try review.prepareApproval(groupID: pending.id, expectedRevision: pending.revision, in: store)
        _ = try review.approve(request, in: store)
        let completed = try #require(try PendingCandidateReader.load(sourceID: entry.id, in: store))
        #expect(completed.isCompleted)
        #expect(summaries.summary(for: pending.id) == nil)
        #expect(review.summary(for: completed) == nil)
        let posted = try ModelContext(store).fetch(LedgerTransaction.ledgerFetchDescriptor)
        #expect(posted.count == 1)
        #expect(posted.allSatisfy { !($0.notes ?? "").contains("识别为") })
    }

    @Test func legacyGroupWithoutSummaryShowsNothing() throws {
        let summaries = summaryStore()
        let snapshot = source
        let parsed = ParsedCandidateGroup(id: UUID(), source: snapshot, candidates: [], ambiguities: [])
        let store = try container()
        let context = ModelContext(store)
        context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
        try context.save()
        let pending = try #require(try PendingCandidateReader.load(sourceID: snapshot.id, in: store))
        #expect(CandidateReviewStore(summaries: summaries).summary(for: pending) == nil)
        // A damaged side file is ignored rather than surfacing an error.
        try FileManager.default.createDirectory(at: summaries.url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: summaries.url)
        #expect(summaries.summary(for: pending.id) == nil)
        summaries.remove(pending.id)
    }
}
