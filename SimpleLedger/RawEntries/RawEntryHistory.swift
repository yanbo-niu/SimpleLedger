import Foundation
import SwiftData

/// View-only grouping; the persisted RawEntryStatus remains the source of truth.
enum RawEntryHistoryFilter: String, CaseIterable, Identifiable {
    case untranscribed = "未转录"
    case transcribed = "已转录"

    var id: Self { self }
}

/// Immutable snapshots keep history browsing independent of model mutations.
struct RawEntryHistoryRecord: Identifiable {
    let id: UUID
    let originalText: String
    let createdAt: Date
    let status: RawEntryStatus
}

enum RawEntryHistoryReader {
    static func load(in container: ModelContainer) throws -> [RawEntryHistoryRecord] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = FetchDescriptor<RawEntry>()
        descriptor.includePendingChanges = false
        return try context.fetch(descriptor).map {
            RawEntryHistoryRecord(
                id: $0.id, originalText: $0.originalText,
                createdAt: $0.createdAt, status: $0.status
            )
        }
    }
}

enum RawEntryHistoryPresentation {
    static func records(
        _ entries: [RawEntryHistoryRecord], filter: RawEntryHistoryFilter
    ) -> [RawEntryHistoryRecord] {
        entries.filter {
            filter == .transcribed ? $0.status == .succeeded : $0.status != .succeeded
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
