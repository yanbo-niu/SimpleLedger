import Foundation
import SwiftData

/// Candidate persistence and approval are separate from legacy transcription status.
enum RawEntryHistoryFilter: String, CaseIterable, Identifiable {
    case untranscribed = "未转录"
    case pending = "待批准"
    case approved = "已入账"

    var id: Self { self }

    /// Display text (2.6: "待批准" shown as "待确认"); rawValue is unchanged.
    var title: String {
        switch self {
        case .untranscribed: String(localized: "未转录")
        case .pending: String(localized: "待确认")
        case .approved: String(localized: "已入账")
        }
    }

    var explanation: String? {
        self == .approved ? String(localized: "也包含已明确处理为无需入账的原文；此类记录不会生成交易。") : nil
    }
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
    var hasValidCompletionReceipt = false
    var completedWithoutPosting = false
    var hasIncompleteCandidateReferences = false
    /// Presentation only: how many formal transactions the receipt posted.
    var postedTransactionCount = 0

    var filter: RawEntryHistoryFilter {
        if hasValidCompletionReceipt { return .approved }
        // Old succeeded/links alone cannot establish complete group approval.
        if candidateGroupID != nil || hasIncompleteCandidateReferences || hasHistoricalLinks || status == .succeeded || status == .needsReview {
            return .pending
        }
        return .untranscribed
    }

    var canTranscribe: Bool {
        !hasValidCompletionReceipt && candidateGroupID == nil && !hasIncompleteCandidateReferences && !hasHistoricalLinks
            && (status == .notTranscribed || status == .failed)
    }

    var displayStatus: String {
        if hasValidCompletionReceipt {
            return completedWithoutPosting ? String(localized: "已处理，无需入账") : String(localized: "已批准入账")
        }
        if hasIncompleteCandidateReferences { return String(localized: "候选来源不完整，已保留待核对") }
        if candidateGroupID != nil { return String(localized: "待确认，尚未入账") }
        if filter == .pending { return String(localized: "待核对（旧转录或来源记录）") }
        // 2.7: a run stopped by closing the app is unfinished, not a failure.
        if status == .failed, errorMessage == WorkflowRecovery.interruptedMessage { return String(localized: "转录未完成") }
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
        let groupsBySource = Dictionary(grouping: groups, by: \.sourceRawEntryID)
        var candidateDescriptor = FetchDescriptor<PendingTransactionCandidate>()
        candidateDescriptor.includePendingChanges = false
        let candidatesBySource = Dictionary(grouping: try context.fetch(candidateDescriptor), by: \.sourceRawEntryID)
        let linkedSources = Set(try context.fetch(LedgerTransaction.ledgerFetchDescriptor)
            .compactMap(\.sourceRawEntryID))
        return try context.fetch(descriptor).map { entry in
            let sourceGroups = groupsBySource[entry.id] ?? []
            let group = sourceGroups.first
            let completed = sourceGroups.count == 1 && group?.hasValidCompletionReceipt == true
                && group?.source == RawEntrySourceSnapshot(entry)
            return RawEntryHistoryRecord(
                id: entry.id, originalText: entry.originalText,
                createdAt: entry.createdAt, status: entry.status,
                errorMessage: entry.errorMessage, candidateGroupID: group?.id,
                hasHistoricalLinks: !entry.linkedTransactionIDs.isEmpty || linkedSources.contains(entry.id),
                hasValidCompletionReceipt: completed,
                completedWithoutPosting: completed && group?.stateRaw == CandidateGroupState.completedWithoutPosting,
                hasIncompleteCandidateReferences: (candidatesBySource[entry.id] ?? []).contains {
                    $0.groupID != group?.id
                },
                postedTransactionCount: completed ? (group?.postedTransactionIDs?.count ?? 0) : 0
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
        formatter.calendar = LedgerTransaction.transactionCalendar
        formatter.timeZone = LedgerTransaction.transactionCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func timestampText(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }

    /// Short card text in Singapore time ("今天 18:20", "11月10日 21:47").
    /// The exact millisecond timestamp stays available as the accessibility value.
    static func friendlyTimeText(_ date: Date, now: Date = .now) -> String {
        let calendar = LedgerTransaction.transactionCalendar
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_SG")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
            return "今天 " + formatter.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            formatter.dateFormat = "HH:mm"
            return "昨天 " + formatter.string(from: date)
        }
        formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    static func statusText(_ status: RawEntryStatus) -> String {
        switch status {
        case .notTranscribed: String(localized: "未转录")
        case .processing: String(localized: "处理中")
        case .needsReview: String(localized: "待复核")
        case .succeeded: String(localized: "已转录")
        case .failed: String(localized: "转录失败")
        }
    }
}
