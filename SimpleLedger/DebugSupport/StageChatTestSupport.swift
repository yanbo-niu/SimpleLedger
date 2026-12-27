#if DEBUG
import Foundation
import SwiftData

/// "STAGE_CHAT_OLD_NOTES": that many already posted notes, one every 6 hours
/// before now, only in the isolated UI-test store.
enum StageChatTestSupport {
    @MainActor
    static func seed(in container: ModelContainer) throws {
        guard ProcessInfo.processInfo.arguments.contains("-stage14-account-test"),
              let count = ProcessInfo.processInfo.environment["STAGE_CHAT_OLD_NOTES"].flatMap(Int.init) else { return }
        try seedNotes(count, in: container)
    }

    @MainActor
    static func seedNotes(_ count: Int, in container: ModelContainer) throws {
        let context = ModelContext(container)
        guard try context.fetchCount(FetchDescriptor<RawEntry>()) == 0 else { return }
        for number in 1...max(1, count) {
            let created = Date.now.addingTimeInterval(-Double(count - number + 1) * 6 * 3_600)
            let entry = RawEntry(originalText: "旧记录 \(number)", createdAt: created)
            context.insert(entry)
            let record = ParsedTransactionCandidate(
                id: UUID(), transactionDate: LedgerClock.day(of: created), type: .personalExpense, category: .meal,
                transactionDescription: "午饭 \(number)", actualAmountCents: -Int64(500 + number), amountBasis: .sgd,
                paymentMethod: nil, movements: [], merchantOrLocation: nil, notes: nil,
                sourceExcerpt: entry.originalText, ambiguities: [], currency: "SGD")
            let parsed = ParsedCandidateGroup(id: UUID(), source: RawEntrySourceSnapshot(entry), candidates: [record],
                                              ambiguities: [])
            entry.status = .needsReview
            context.insert(PendingCandidateGroup(parsed: parsed, createdAt: created))
            context.insert(PendingTransactionCandidate(parsed: record, groupID: parsed.id,
                                                       sourceRawEntryID: entry.id, position: 0))
        }
        try context.save()
        let store = CandidateReviewStore()
        for group in try PendingCandidateReader.loadAll(in: container) {
            let request = try store.prepareApproval(groupID: group.id, expectedRevision: group.revision, in: container)
            _ = try store.approve(request, in: container)
        }
        // As if each had been agreed to a minute after it was written.
        let approved = ModelContext(container)
        for group in try approved.fetch(FetchDescriptor<PendingCandidateGroup>()) {
            group.approvedAt = group.source.createdAt.addingTimeInterval(60)
        }
        try approved.save()
    }
}
#endif
