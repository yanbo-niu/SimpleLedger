import Foundation
import SwiftData

/// Candidate persistence and approval are separate from legacy transcription status.
enum RawEntryHistoryFilter: String, CaseIterable, Identifiable {
    case untranscribed = "未转录"
    case pending = "待确认"
    case approved = "已入账"

    var id: Self { self }
}

/// Immutable snapshots keep history browsing independent of model mutations.
struct RawEntryHistoryRecord: Identifiable {
    let id: UUID
    let originalText: String
    let createdAt: Date
    let status: RawEntryStatus
    var errorMessage: String? = nil
    var candidateGroupID: UUID? = nil
    var hasHistoricalLinks = false

    var filter: RawEntryHistoryFilter {
        // Stage 22 cannot issue an approval receipt. Old succeeded/links alone
        // also cannot establish that the entire original was approved.
        if candidateGroupID != nil || hasHistoricalLinks || status == .succeeded || status == .needsReview {
            return .pending
        }
        return .untranscribed
    }

    var canTranscribe: Bool {
        candidateGroupID == nil && !hasHistoricalLinks
            && (status == .notTranscribed || status == .failed)
    }

    var displayStatus: String {
        if candidateGroupID != nil { return "待确认，尚未入账" }
        if filter == .pending { return "待核对（旧转录或来源记录）" }
        return RawEntryHistoryPresentation.statusText(status)
    }
}

enum RawEntryHistoryReader {
    static func load(in container: ModelContainer) throws -> [RawEntryHistoryRecord] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<RawEntry>()
        descriptor.includePendingChanges = false
        var groupsDescriptor = FetchDescriptor<PendingCandidateGroup>()
        groupsDescriptor.includePendingChanges = false
        let groups = try context.fetch(groupsDescriptor)
        let groupIDs = Dictionary(groups.map { ($0.sourceRawEntryID, $0.id) },
                                  uniquingKeysWith: { first, _ in first })
        let linkedSources = Set(try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .compactMap(\.sourceRawEntryID))
        return try context.fetch(descriptor).map {
            RawEntryHistoryRecord(
                id: $0.id, originalText: $0.originalText,
                createdAt: $0.createdAt, status: $0.status,
                errorMessage: $0.errorMessage, candidateGroupID: groupIDs[$0.id],
                hasHistoricalLinks: !$0.linkedTransactionIDs.isEmpty || linkedSources.contains($0.id)
            )
        }
    }
}

enum RawEntryHistoryPresentation {
    static func records(
        _ entries: [RawEntryHistoryRecord], filter: RawEntryHistoryFilter
    ) -> [RawEntryHistoryRecord] {
        entries.filter {
            $0.filter == filter
        }.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")!
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func timestampText(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }

    static func statusText(_ status: RawEntryStatus) -> String {
        switch status {
        case .notTranscribed: "未转录"
        case .processing: "处理中"
        case .needsReview: "待复核"
        case .succeeded: "已转录"
        case .failed: "转录失败"
        }
    }
}
